# WinForge Core Engine - Logging, Temp Workspace, Runspaces, Restore Point, Config Export/Import, Telemetry

function Get-WinForgeTempDir {
    <# Ensures and returns the central temporary workspace under %TEMP%\WinForge. #>
    param([string]$SubFolder = "")
    $dir = Join-Path $env:TEMP "WinForge"
    if (-not [string]::IsNullOrWhiteSpace($SubFolder)) {
        $dir = Join-Path $dir $SubFolder
    }
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    return $dir
}

function Invoke-WinForgeWithLogMutex {
    <# Executes a scriptblock while safely holding the cross-thread log mutex. #>
    param([Parameter(Mandatory = $true)][scriptblock]$Action)

    $mutex = $null
    $acquired = $false
    try {
        $mutex = New-Object System.Threading.Mutex($false, "WinForgeLogMutex")
        try {
            $acquired = $mutex.WaitOne(1000)
        } catch [System.Threading.AbandonedMutexException] {
            $acquired = $true
        }
        if (-not $acquired) { return $null }
        return (& $Action)
    } finally {
        if ($mutex) {
            if ($acquired) {
                try { $mutex.ReleaseMutex() } catch { }
            }
            $mutex.Dispose()
        }
    }
}

function Invoke-WinForgeLogRotation {
    <# Rotates active winforge.log to winforge.prev.log when file size reaches the configured threshold (default 2 MB). #>
    param(
        [string]$LogPath = "",
        [int64]$MaxBytes = 2097152
    )
    if ([string]::IsNullOrWhiteSpace($LogPath) -and $sync) { $LogPath = [string]$sync["LogPath"]; if (-not $LogPath) { $LogPath = [string]$sync["LogFile"] } }
    if ([string]::IsNullOrWhiteSpace($LogPath) -or (-not (Test-Path -LiteralPath $LogPath))) { return $false }
    try {
        $info = Get-Item -LiteralPath $LogPath -ErrorAction Stop
        if ($info.Length -ge $MaxBytes) {
            Move-Item -LiteralPath $LogPath -Destination "$LogPath.prev.log" -Force -ErrorAction Stop
            return $true
        }
    } catch { }
    return $false
}

function Write-WinForgeLog {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [ValidateSet("INFO", "WARN", "ERROR", "OK")]
        [string]$Level = "INFO",
        [string]$Component = "Core"
    )

    $timestamp = Get-Date -Format "HH:mm:ss"
    $line = "[$timestamp][$Level][$Component] $Message"

    if ($sync -and $sync["LogFile"]) {
        try {
            $null = Invoke-WinForgeWithLogMutex -Action {
                $null = Invoke-WinForgeLogRotation -LogPath $sync["LogFile"]
                [System.IO.File]::AppendAllText($sync["LogFile"], ($line + [Environment]::NewLine), [System.Text.Encoding]::UTF8)
            }
        } catch { }
    }

    try {
        $prevColor = [Console]::ForegroundColor
        $color = switch ($Level) {
            "OK"    { [ConsoleColor]::Green }
            "WARN"  { [ConsoleColor]::Yellow }
            "ERROR" { [ConsoleColor]::Red }
            default { [ConsoleColor]::Gray }
        }
        [Console]::ForegroundColor = $color
        try {
            [Console]::WriteLine($line)
        } finally {
            [Console]::ForegroundColor = $prevColor
        }
    } catch {
        Write-Host $line
    }

    if ($sync -and $sync["Form"] -and $sync["LogBox"]) {
        if ($sync["Form"].Dispatcher.CheckAccess()) {
            try {
                $sync["LogBox"].AppendText($line + [Environment]::NewLine)
                $sync["LogBox"].ScrollToEnd()
            } catch { }
        } else {
            if (-not $sync["PendingLogQueue"]) {
                $sync["PendingLogQueue"] = [System.Collections.Concurrent.ConcurrentQueue[hashtable]]::new()
            }
            $sync["PendingLogQueue"].Enqueue(@{ Line = $line })
        }
    }
}

function Set-WinForgeRegistryValue {
    <# Creates parent key if needed and writes a registry property or default value. #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]$Value,
        [string]$Type = "DWord"
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -Path $Path -Force -ErrorAction Stop | Out-Null
    }
    if ($Name -eq "(Default)") {
        Set-Item -LiteralPath $Path -Value $Value -Force -ErrorAction Stop
    } else {
        Set-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -Type $Type -Force -ErrorAction Stop
    }
}

function Resolve-WinForgePreset {
    <# Resolves a setup preset and recursively inherits Apps, Tweaks, ServiceModes, and cleanup defaults via Extends. #>
    param(
        [Parameter(Mandatory = $true)][string]$PresetKey,
        [string[]]$Visited = @()
    )

    if (-not ($sync["configs"] -and $sync["configs"]["presets"] -and $sync["configs"]["presets"].PSObject.Properties[$PresetKey])) {
        return $null
    }
    if ($Visited -contains $PresetKey) {
        throw "Circular preset inheritance detected at '$PresetKey'."
    }

    $raw = $sync["configs"]["presets"].PSObject.Properties[$PresetKey].Value
    $appsList = New-Object System.Collections.Generic.List[string]
    $tweaksList = New-Object System.Collections.Generic.List[string]
    $seenApps = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $seenTweaks = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $svcModes = @{}
    $debloatSafe = [bool]($raw.PSObject.Properties["DebloatDefaultSafe"] -and $raw.DebloatDefaultSafe)

    if ($raw.PSObject.Properties["Extends"] -and -not [string]::IsNullOrWhiteSpace($raw.Extends)) {
        $parent = Resolve-WinForgePreset -PresetKey ([string]$raw.Extends) -Visited ($Visited + $PresetKey)
        if ($parent) {
            foreach ($pa in $parent.Apps) { if ($seenApps.Add($pa)) { $appsList.Add($pa) } }
            foreach ($pt in $parent.Tweaks) { if ($seenTweaks.Add($pt)) { $tweaksList.Add($pt) } }
            if ($parent.PSObject.Properties["ServiceModes"] -and $parent.ServiceModes) {
                foreach ($pk in $parent.ServiceModes.Keys) {
                    $svcModes[[string]$pk] = [string]$parent.ServiceModes[$pk]
                }
            }
            $debloatSafe = ($debloatSafe -or [bool]$parent.DebloatDefaultSafe)
        }
    }

    if ($raw.PSObject.Properties["Apps"] -and $raw.Apps) { foreach ($a in $raw.Apps) { if ($a -and $seenApps.Add($a)) { $appsList.Add($a) } } }
    if ($raw.PSObject.Properties["Tweaks"] -and $raw.Tweaks) { foreach ($t in $raw.Tweaks) { if ($t -and $seenTweaks.Add($t)) { $tweaksList.Add($t) } } }
    if ($raw.PSObject.Properties["ServiceModes"] -and $raw.ServiceModes) {
        foreach ($sp in $raw.ServiceModes.PSObject.Properties) {
            if ($sp.Value -in @("Automatic", "Manual", "Disabled")) {
                $svcModes[[string]$sp.Name] = [string]$sp.Value
            }
        }
    }

    return [PSCustomObject]@{
        Key                = $PresetKey
        Name               = if ($raw.PSObject.Properties["Name"]) { [string]$raw.Name } else { $PresetKey }
        Description        = if ($raw.PSObject.Properties["Description"]) { [string]$raw.Description } else { "" }
        Extends            = if ($raw.PSObject.Properties["Extends"]) { [string]$raw.Extends } else { "" }
        Apps               = @($appsList)
        Tweaks             = @($tweaksList)
        ServiceModes       = $svcModes
        DebloatDefaultSafe = $debloatSafe
    }
}

function Test-WinForgeAdmin {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Initialize-WinForgeRunspacePool {
    if ($sync.RunspacePool) { return $sync.RunspacePool }

    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $iss.Variables.Add((New-Object System.Management.Automation.Runspaces.SessionStateVariableEntry("sync", $sync, "Shared state")))

    # Export all WinForge functions into worker runspaces so background jobs can call them directly
    $funcs = Get-ChildItem Function:\ | Where-Object { $_.Name -like "*-WinForge*" }
    foreach ($f in $funcs) {
        $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry($f.Name, $f.Definition)))
    }

    if (-not $sync.PendingLogQueue) {
        $sync.PendingLogQueue = [System.Collections.Concurrent.ConcurrentQueue[hashtable]]::new()
    }
    $pool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1, 4, $iss, $Host)
    $pool.ApartmentState = [System.Threading.ApartmentState]::STA
    $pool.Open()
    $sync.RunspacePool = $pool
    $sync.ActiveJobs = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
    return $pool
}

function Start-WinForgeJob {
    param(
        [Parameter(Mandatory = $true)]
        [scriptblock]$ScriptBlock,
        [hashtable]$Parameters = @{},
        [string]$JobName = "BackgroundTask",
        [scriptblock]$OnComplete
    )

    $pool = Initialize-WinForgeRunspacePool
    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.RunspacePool = $pool
    $null = $ps.AddScript($ScriptBlock)
    foreach ($key in $Parameters.Keys) {
        $null = $ps.AddParameter($key, $Parameters[$key])
    }

    Set-WinForgeBusyState -IsBusy $true -Label $JobName
    $handle = $ps.BeginInvoke()

    $jobRecord = [PSCustomObject]@{
        Name       = $JobName
        PowerShell = $ps
        Handle     = $handle
        OnComplete = $OnComplete
    }
    $null = $sync.ActiveJobs.Add($jobRecord)
    return $jobRecord
}

function Set-WinForgeProgressUiDirect {
    <# Applies ProgressBar and StatusText changes directly on the owning WPF UI thread. #>
    param(
        [bool]$IsDeterminate,
        [bool]$IsBusy = $false,
        [int]$Current = 0,
        [int]$Total = 1,
        [string]$Label = ""
    )
    if ($sync.ProgressBar) {
        if ($IsDeterminate) {
            $safeTotal = [Math]::Max(1, $Total)
            $safeCur = [Math]::Max(0, [Math]::Min($safeTotal, $Current))
            $sync.ProgressBar.IsIndeterminate = $false
            $sync.ProgressBar.Minimum = 0
            $sync.ProgressBar.Maximum = $safeTotal
            $sync.ProgressBar.Value = $safeCur
            $sync.ProgressBar.Visibility = "Visible"
        } elseif ($IsBusy) {
            $sync.ProgressBar.IsIndeterminate = $true
            $sync.ProgressBar.Visibility = "Visible"
        } else {
            $sync.ProgressBar.IsIndeterminate = $true
            $sync.ProgressBar.Value = 0
            $sync.ProgressBar.Visibility = "Collapsed"
        }
    }
    if ($sync.StatusText -and $Label) {
        $sync.StatusText.Text = $Label
    }
    if ($sync.Controls -and $sync.Controls["PbReviewLive"]) {
        if ($IsDeterminate) {
            $safeTotal = [Math]::Max(1, $Total)
            $safeCur = [Math]::Max(0, [Math]::Min($safeTotal, $Current))
            $pct = [int][Math]::Round(($safeCur * 100.0) / $safeTotal)
            $sync.Controls["PbReviewLive"].IsIndeterminate = $false
            $sync.Controls["PbReviewLive"].Minimum = 0
            $sync.Controls["PbReviewLive"].Maximum = $safeTotal
            $sync.Controls["PbReviewLive"].Value = $safeCur
            if ($sync.Controls["TxtReviewLivePct"]) { $sync.Controls["TxtReviewLivePct"].Text = "$pct%" }
            if ($sync.Controls["TxtReviewLiveStep"] -and $Label) { $sync.Controls["TxtReviewLiveStep"].Text = $Label }
        } elseif ($IsBusy) {
            $sync.Controls["PbReviewLive"].IsIndeterminate = $true
            if ($sync.Controls["TxtReviewLivePct"]) { $sync.Controls["TxtReviewLivePct"].Text = "" }
            if ($sync.Controls["TxtReviewLiveStep"] -and $Label) { $sync.Controls["TxtReviewLiveStep"].Text = $Label }
        }
    }
    if ($sync.Controls -and $sync.Controls["StagePill1"]) {
        $activeStage = if ($null -ne $sync["ActiveSetupStage"]) { [int]$sync["ActiveSetupStage"] } else { 0 }
        $bc = [System.Windows.Media.BrushConverter]::new()
        $bDoneBg = $bc.ConvertFromString("#12261F"); $bDoneBd = $bc.ConvertFromString("#3DB58A"); $bDoneFg = $bc.ConvertFromString("#86EFAC")
        $bActBg  = $bc.ConvertFromString("#172B47"); $bActBd  = $bc.ConvertFromString("#4F90E6"); $bActFg  = $bc.ConvertFromString("#E0F2FE")
        $bIdleBg = $bc.ConvertFromString("#0E1525"); $bIdleBd = $bc.ConvertFromString("#212F44"); $bIdleFg = $bc.ConvertFromString("#64748B")
        for ($st = 1; $st -le 4; $st++) {
            $pill = $sync.Controls["StagePill$st"]
            $stTxt = $sync.Controls["StageText$st"]
            if (-not $pill -or -not $stTxt) { continue }
            if ($activeStage -gt $st) {
                $pill.Background = $bDoneBg; $pill.BorderBrush = $bDoneBd; $stTxt.Foreground = $bDoneFg
            } elseif ($activeStage -eq $st) {
                $pill.Background = $bActBg; $pill.BorderBrush = $bActBd; $stTxt.Foreground = $bActFg
            } else {
                $pill.Background = $bIdleBg; $pill.BorderBrush = $bIdleBd; $stTxt.Foreground = $bIdleFg
            }
        }
    }
}

function Set-WinForgeBusyState {
    param(
        [bool]$IsBusy,
        [string]$Label = ""
    )
    if (-not $sync -or -not $sync["Form"]) { return }
    try {
        if ($sync.Form.Dispatcher.CheckAccess()) {
            Set-WinForgeProgressUiDirect -IsDeterminate $false -IsBusy $IsBusy -Label $Label
        } else {
            $sync.PendingProgressState = @{
                IsDeterminate = $false
                IsBusy        = $IsBusy
                Current       = 0
                Total         = 1
                Label         = $Label
                Dirty         = $true
            }
        }
    } catch { }
}

function Set-WinForgeProgress {
    <# Updates determinate ProgressBar percentage and step status text safely across Runspaces. #>
    param(
        [int]$Current,
        [int]$Total,
        [string]$Message = ""
    )
    if (-not $sync -or -not $sync["Form"]) { return }
    try {
        $safeTotal = [Math]::Max(1, $Total)
        $safeCur = [Math]::Max(0, [Math]::Min($safeTotal, $Current))
        $lbl = if ($Message) { "[$safeCur/$safeTotal] $Message" } else { "" }
        if ($sync.Form.Dispatcher.CheckAccess()) {
            Set-WinForgeProgressUiDirect -IsDeterminate $true -Current $safeCur -Total $safeTotal -Label $lbl
        } else {
            $sync.PendingProgressState = @{
                IsDeterminate = $true
                IsBusy        = $true
                Current       = $safeCur
                Total         = $safeTotal
                Label         = $lbl
                Dirty         = $true
            }
        }
    } catch { }
}

function Invoke-WinForgeUiPump {
    <# Drains queued logs, progress updates, DNS benchmark UI refreshes, and completed DNS runspace on the UI thread. #>
    if ($sync.PendingLogQueue) {
        $sb = New-Object System.Text.StringBuilder
        $entry = $null
        while ($sync.PendingLogQueue.TryDequeue([ref]$entry)) {
            if ($entry -and $entry.Line) {
                $null = $sb.AppendLine([string]$entry.Line)
            }
        }
        if ($sb.Length -gt 0 -and $sync.LogBox) {
            $sync.LogBox.AppendText($sb.ToString())
            $sync.LogBox.ScrollToEnd()
        }
    }

    $ps = $sync.PendingProgressState
    if ($ps -and $ps.Dirty) {
        $ps.Dirty = $false
        Set-WinForgeProgressUiDirect -IsDeterminate ([bool]$ps.IsDeterminate) -IsBusy ([bool]$ps.IsBusy) -Current ([int]$ps.Current) -Total ([int]$ps.Total) -Label ([string]$ps.Label)
    }

    if ($sync.DnsBenchmarkUiDirty) {
        $sync.DnsBenchmarkUiDirty = $false
        if (Get-Command Update-WinForgeDnsBenchmarkUi -ErrorAction SilentlyContinue) {
            Update-WinForgeDnsBenchmarkUi
        }
    }

    if ($sync.DnsBenchmarkTask -and $sync.DnsBenchmark -and $sync.DnsBenchmark.Completed -and $sync.DnsBenchmarkTask.Handle.IsCompleted) {
        try { $null = $sync.DnsBenchmarkTask.PowerShell.EndInvoke($sync.DnsBenchmarkTask.Handle) } catch { }
        try { $sync.DnsBenchmarkTask.PowerShell.Dispose() } catch { }
        try { $sync.DnsBenchmarkTask.Runspace.Close(); $sync.DnsBenchmarkTask.Runspace.Dispose() } catch { }
        $sync.DnsBenchmarkTask = $null
    }
}

function Close-WinForgeRunspacePool {
    try {
        $sync.CancelDnsBenchmark = $true
        $sync.DnsBenchmarkUiDirty = $false
        if ($sync.JobTimer) { $sync.JobTimer.Stop() }
        $sync.PendingProgressState = $null
        if ($sync.PendingLogQueue) {
            $discard = $null
            while ($sync.PendingLogQueue.TryDequeue([ref]$discard)) { }
        }
        if ($sync.DnsBenchmarkTask) {
            try { $null = $sync.DnsBenchmarkTask.PowerShell.BeginStop($null, $null) } catch { }
            try { $null = $sync.DnsBenchmarkTask.Runspace.BeginClose($null, $null) } catch { }
            $sync.DnsBenchmarkTask = $null
        }
        if ($sync.ActiveJobs) {
            foreach ($j in @($sync.ActiveJobs)) {
                try { $null = $j.PowerShell.BeginStop($null, $null) } catch { }
            }
            $sync.ActiveJobs.Clear()
        }
        if ($sync.RunspacePool) {
            try { $null = $sync.RunspacePool.BeginClose($null, $null) } catch { }
            $sync.RunspacePool = $null
        }
    } catch { }
}

function New-WinForgeRestorePoint {
    param([string]$Description = "WinForge Pre-Configuration Checkpoint")

    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "RestorePoint" -Message "Administrator rights are required to create a System Restore Point."
        return $false
    }

    try {
        Write-WinForgeLog -Component "RestorePoint" -Message "Enabling System Restore on system drive and creating checkpoint..."
        if (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore") {
            Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore" -Name "SystemRestorePointCreationFrequency" -Value 0 -Type "DWord"
        }

        if (Get-Command Checkpoint-Computer -ErrorAction SilentlyContinue) {
            Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
            Checkpoint-Computer -Description $Description -RestorePointType "MODIFY_SETTINGS" -ErrorAction Stop
        } else {
            # PowerShell 7+ lacks Checkpoint-Computer; invoke native WMI SystemRestore directly first
            $cimOk = $false
            try {
                $cimRes = Invoke-CimMethod -Namespace "root\default" -ClassName "SystemRestore" -MethodName "CreateRestorePoint" -Arguments @{
                    Description      = $Description
                    RestorePointType = [uint32]12
                    EventType        = [uint32]100
                } -ErrorAction Stop
                if ($cimRes -and [uint32]$cimRes.ReturnValue -eq 0) { $cimOk = $true }
            } catch { }
            if (-not $cimOk) {
                $safeDesc = $Description -replace "'", "''"
                $psArgs = @("-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", "Enable-ComputerRestore -Drive '$env:SystemDrive\' -ErrorAction SilentlyContinue; Checkpoint-Computer -Description '$safeDesc' -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop")
                $rpProc = Start-Process -FilePath "powershell.exe" -ArgumentList $psArgs -Wait -PassThru -NoNewWindow
                if ($rpProc.ExitCode -ne 0) {
                    throw "Windows PowerShell checkpoint exited with code $($rpProc.ExitCode)."
                }
            }
        }
        Write-WinForgeLog -Level "OK" -Component "RestorePoint" -Message "Restore point created: $Description"
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "RestorePoint" -Message "Failed to create restore point: $($_.Exception.Message)"
        return $false
    }
}

function Test-WinForgeInternetConnection {
    <# Performs a fast non-blocking connectivity check (HTTP/80 with HTTPS/443 fallback) before online downloads. #>
    try {
        if (-not [System.Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable()) {
            return $false
        }
        foreach ($probe in @(
            @{ Host = "www.msftconnecttest.com"; Port = 80;  TimeoutMs = 1500 },
            @{ Host = "www.microsoft.com";       Port = 443; TimeoutMs = 1800 },
            @{ Host = "1.1.1.1";                 Port = 443; TimeoutMs = 1500 }
        )) {
            $tcp = $null
            try {
                $tcp = New-Object System.Net.Sockets.TcpClient
                $ar = $tcp.BeginConnect($probe.Host, $probe.Port, $null, $null)
                $ok = $ar.AsyncWaitHandle.WaitOne($probe.TimeoutMs, $false)
                if ($ok -and $tcp.Connected) {
                    $tcp.EndConnect($ar)
                    return $true
                }
            } catch { }
            finally {
                if ($tcp) { try { $tcp.Close() } catch { } }
            }
        }
        return $false
    } catch {
        return $false
    }
}

function Test-WinForgeWinget {
    $cmd = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $cmd) { return $false }
    try {
        $ver = & winget.exe --version 2>$null
        $verText = ($ver -join " ").Trim()
        return ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($verText))
    } catch {
        return $false
    }
}

function Repair-WinForgeWinget {
    Write-WinForgeLog -Component "Winget" -Message "Bootstrapping / repairing Windows Package Manager (winget)..."
    try {
        # Ensure Appx module compatibility (including PowerShell 7+) and AppInstaller registration
        if (Get-Command Initialize-WinForgeAppxModule -ErrorAction SilentlyContinue) {
            $null = Initialize-WinForgeAppxModule
        }
        $appx = Get-AppxPackage -Name "Microsoft.DesktopAppInstaller" -AllUsers -ErrorAction SilentlyContinue
        if ($appx) {
            Add-AppxPackage -DisableDevelopmentMode -Register "$($appx.InstallLocation)\AppXManifest.xml" -ErrorAction SilentlyContinue
        }

        if (-not (Test-WinForgeWinget)) {
            $tmpDir = Get-WinForgeTempDir -SubFolder "winget"
            $msixPath = Join-Path $tmpDir "Microsoft.DesktopAppInstaller.msixbundle"
            Write-WinForgeLog -Component "Winget" -Message "Downloading latest Microsoft.DesktopAppInstaller release & dependencies from GitHub..."
            $prevProgress = $ProgressPreference
            try {
                $ProgressPreference = "SilentlyContinue"
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/microsoft/winget-cli/releases/latest" -UseBasicParsing -TimeoutSec 20
                $asset = $rel.assets | Where-Object { $_.name -like "*.msixbundle" } | Select-Object -First 1
                $depAsset = $rel.assets | Where-Object { $_.name -like "*Dependencies*.zip" } | Select-Object -First 1
                $depPaths = @()
                if ($depAsset) {
                    try {
                        $depZip = Join-Path $tmpDir "deps.zip"
                        $depDir = Join-Path $tmpDir "deps"
                        Invoke-WebRequest -Uri $depAsset.browser_download_url -OutFile $depZip -UseBasicParsing -TimeoutSec 60
                        Expand-Archive -Path $depZip -DestinationPath $depDir -Force
                        $arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64" -or $env:PROCESSOR_ARCHITEW6432 -eq "ARM64") { "arm64" } elseif ([Environment]::Is64BitOperatingSystem) { "x64" } else { "x86" }
                        $depPaths = @(Get-ChildItem -LiteralPath $depDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
                            $_.Extension -in @(".appx", ".msix") -and ($_.FullName -match "\\$arch\\" -or $_.Name -match "_$arch")
                        } | ForEach-Object { $_.FullName })
                    } catch {
                        Write-WinForgeLog -Level "WARN" -Component "Winget" -Message "Winget dependency download/extract skipped: $($_.Exception.Message)"
                    }
                }
                if ($asset) {
                    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $msixPath -UseBasicParsing -TimeoutSec 60
                    if ($depPaths.Count -gt 0) {
                        Add-AppxPackage -Path $msixPath -DependencyPath $depPaths -ErrorAction Stop
                    } else {
                        Add-AppxPackage -Path $msixPath -ErrorAction Stop
                    }
                }
            } finally {
                $ProgressPreference = $prevProgress
                if (Test-Path -LiteralPath $tmpDir) {
                    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
        }

        if (Test-WinForgeWinget) {
            & winget.exe source update --disable-interactivity 2>$null | Out-Null
            Write-WinForgeLog -Level "OK" -Component "Winget" -Message "Winget is operational."
            return $true
        }
        Write-WinForgeLog -Level "WARN" -Component "Winget" -Message "Winget repair finished, but winget.exe is still unavailable."
        return $false
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Winget" -Message "Winget repair failed: $($_.Exception.Message)"
        return $false
    }
}

function Get-WinForgeSystemTelemetry {
    param([switch]$ForceRefresh)
    try {
        $hw = if ((-not $ForceRefresh) -and $sync -and $sync.StaticHardwareCache) { $sync.StaticHardwareCache } else { $null }
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction SilentlyContinue
        if (-not $hw) {
            $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
            $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
            $ramGb = if ($cs -and $cs.TotalPhysicalMemory) { [math]::Round($cs.TotalPhysicalMemory / 1GB, 1) } else { 0 }
            $totalGb = if ($disk -and $disk.Size) { [math]::Round($disk.Size / 1GB, 1) } else { 0 }
            $hasBattery = [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
            $osCaption = if ($os -and $os.Caption) { ($os.Caption -replace 'Microsoft ', '').Trim() } else { "Windows" }
            $osBuild = if ($os) { "$($os.Version) (Build $($os.BuildNumber))" } else { [string][Environment]::OSVersion.Version }
            $cpuName = if ($cpu -and $cpu.Name) { ($cpu.Name -replace '\s+', ' ').Trim() } else { "CPU" }
            $secBoot = "N/A"
            try {
                if (Get-Command Confirm-SecureBootUEFI -ErrorAction SilentlyContinue) {
                    $sb = Confirm-SecureBootUEFI -ErrorAction Stop
                    $secBoot = if ($sb) { "ON" } else { "OFF" }
                }
            } catch { }
            $tpmReady = $false
            try {
                if (Get-Command Get-Tpm -ErrorAction SilentlyContinue) {
                    $tpm = Get-Tpm -ErrorAction SilentlyContinue
                    if ($tpm) { $tpmReady = [bool]($tpm.TpmPresent -and $tpm.TpmReady) }
                }
            } catch { }
            $hw = [PSCustomObject]@{
                OSCaption       = $osCaption
                OSBuild         = $osBuild
                CPUName         = $cpuName
                RAMTotalGB      = $ramGb
                DiskTotalGB     = $totalGb
                HasBattery      = $hasBattery
                SecureBootState = $secBoot
                TpmReady        = $tpmReady
            }
            if ($sync) { $sync.StaticHardwareCache = $hw }
        }

        $freeGb = if ($disk -and $disk.FreeSpace) { [math]::Round($disk.FreeSpace / 1GB, 1) } else { 0 }
        $uptime = if ($os -and $os.LastBootUpTime) { (Get-Date) - $os.LastBootUpTime } else { [TimeSpan]::Zero }

        return [PSCustomObject]@{
            ComputerName    = $env:COMPUTERNAME
            OSCaption       = $hw.OSCaption
            OSBuild         = $hw.OSBuild
            CPUName         = $hw.CPUName
            RAMTotalGB      = $hw.RAMTotalGB
            DiskDrive       = $env:SystemDrive
            DiskFreeGB      = $freeGb
            DiskTotalGB     = $hw.DiskTotalGB
            UptimeText      = "{0}d {1}h {2}m" -f [int]$uptime.TotalDays, $uptime.Hours, $uptime.Minutes
            HasBattery      = $hw.HasBattery
            SecureBootState = $hw.SecureBootState
            TpmReady        = $hw.TpmReady
            IsAdmin         = Test-WinForgeAdmin
            WingetReady     = Test-WinForgeWinget
            PSVersion       = "$($PSVersionTable.PSVersion)"
            OSCulture       = [System.Globalization.CultureInfo]::CurrentUICulture.Name
        }
    } catch {
        return $null
    }
}

function Set-WinForgeLastProfilePath {
    <# Remembers the last user-exported or loaded profile path inside central temp workspace. #>
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return }
    try {
        $tmpRoot = (Get-WinForgeTempDir).TrimEnd('\')
        if ($FilePath.StartsWith($tmpRoot, [StringComparison]::OrdinalIgnoreCase)) { return }
        if ($sync) { $sync.LastProfilePath = $FilePath }
        $marker = Join-Path $tmpRoot "last_profile.path"
        [System.IO.File]::WriteAllText($marker, $FilePath, [System.Text.UTF8Encoding]::new($false))
    } catch { }
}

function Get-WinForgeLastProfilePath {
    <# Returns the last remembered user profile JSON path if it still exists on disk. #>
    try {
        if ($sync -and $sync["LastProfilePath"] -and (Test-Path -LiteralPath $sync["LastProfilePath"])) {
            return [string]$sync["LastProfilePath"]
        }
        $marker = Join-Path (Get-WinForgeTempDir) "last_profile.path"
        if (Test-Path -LiteralPath $marker) {
            $p = ([System.IO.File]::ReadAllText($marker, [System.Text.Encoding]::UTF8)).Trim()
            if ($p -and (Test-Path -LiteralPath $p)) { return $p }
        }
    } catch { }
    return ""
}

function Export-WinForgeConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath
    )
    try {
        $hasUi = [bool]($sync["Form"] -and $sync["Controls"])
        $appsOut = if ($sync["AppItems"]) { @($sync["AppItems"] | Where-Object { $_.IsSelected } | ForEach-Object { $_.Id }) } else { @($sync["SelectedAppIds"]) }
        $catalogIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if ($sync["configs"] -and $sync["configs"]["applications"]) {
            foreach ($ca in $sync["configs"]["applications"]) { if ($ca.Id) { $null = $catalogIds.Add([string]$ca.Id) } }
        }
        $customAppsOut = @()
        if ($sync["AppItems"]) {
            foreach ($ap in $sync["AppItems"]) {
                $isCustom = ($ap.PSObject.Properties["CustomWingetDescId"] -and $ap.CustomWingetDescId) -or (-not $catalogIds.Contains([string]$ap.Id))
                if ($isCustom -and $ap.IsSelected) {
                    $customAppsOut += [PSCustomObject]@{ Id = [string]$ap.Id; Name = [string]$ap.Name; WingetId = [string]$ap.WingetId; Category = [string]$ap.Category }
                }
            }
        }
        $runtimesOut = if ($sync["RuntimeItems"]) { @($sync["RuntimeItems"] | Where-Object { $_.IsSelected } | ForEach-Object { [string]$_.Id }) } else { @() }
        $tweaksOut = if ($sync["TweakItems"]) { @($sync["TweakItems"] | Where-Object { $_.IsSelected } | ForEach-Object { $_.Id }) } else { @($sync["SelectedTweakIds"]) }
        $debloatOut = if ($sync["DebloatItems"]) { @($sync["DebloatItems"] | Where-Object { $_.IsSelected } | ForEach-Object { $_.PackageId }) } else { @($sync["SelectedDebloatIds"]) }
        $oneDriveOut   = if ($hasUi -and $sync["Controls"]["ChkQueueOneDrive"]) { [bool]$sync["Controls"]["ChkQueueOneDrive"].IsChecked } else { [bool]$sync["SelectedOneDrive"] }
        $edgeOut       = if ($hasUi -and $sync["Controls"]["ChkQueueRemoveEdge"]) { [bool]$sync["Controls"]["ChkQueueRemoveEdge"].IsChecked } else { [bool]$sync["SelectedRemoveEdge"] }
        $defenderOut   = if ($hasUi -and $sync["Controls"]["ChkQueueDisableDefender"]) { [bool]$sync["Controls"]["ChkQueueDisableDefender"].IsChecked } else { [bool]$sync["SelectedDisableDefender"] }
        $xboxOut       = if ($hasUi -and $sync["Controls"]["ChkQueueRemoveXbox"]) { [bool]$sync["Controls"]["ChkQueueRemoveXbox"].IsChecked } else { [bool]$sync["SelectedRemoveXbox"] }
        $cleanCacheOut = if ($hasUi -and $sync["Controls"]["ChkPostCleanup"]) { [bool]$sync["Controls"]["ChkPostCleanup"].IsChecked } else { [bool]$sync["SelectedCleanCache"] }
        $disNewStartOut = if ($hasUi -and $sync["Controls"]["ChkPostDisableNewStartup"]) { [bool]$sync["Controls"]["ChkPostDisableNewStartup"].IsChecked } else { [bool]$sync["SelectedDisableNewStartup"] }
        $cleanShortOut  = if ($hasUi -and $sync["Controls"]["ChkPostCleanShortcuts"]) { [bool]$sync["Controls"]["ChkPostCleanShortcuts"].IsChecked } else { [bool]$sync["SelectedCleanNewShortcuts"] }
        $compNameOut    = if ($hasUi -and $sync["Controls"]["TxtComputerName"]) { [string]$sync["Controls"]["TxtComputerName"].Text.Trim() } elseif ($sync["SelectedComputerName"]) { [string]$sync["SelectedComputerName"] } else { "" }
        if ([string]::Equals($compNameOut, $env:COMPUTERNAME, [StringComparison]::OrdinalIgnoreCase)) { $compNameOut = "" }
        $wizardStepOut = if ($hasUi -and $null -ne $sync["CurrentWizardStep"]) { [int]$sync["CurrentWizardStep"] } else { 0 }
        $wingetScopeOut = if ($hasUi -and $sync["Controls"]["CmbWingetScope"] -and $sync["Controls"]["CmbWingetScope"].SelectedItem) {
            [string]$sync["Controls"]["CmbWingetScope"].SelectedItem.RawKey
        } elseif ($sync["WingetScope"]) { [string]$sync["WingetScope"] } else { "" }
        $updatePolicyOut = if ($hasUi -and $sync["Controls"]["CmbUpdatePolicy"] -and $sync["Controls"]["CmbUpdatePolicy"].SelectedItem) {
            [string]$sync["Controls"]["CmbUpdatePolicy"].SelectedItem.RawKey
        } elseif ($sync["SelectedUpdatePolicy"]) { [string]$sync["SelectedUpdatePolicy"] } else { "Keep" }
        $powerPlanOut = if ($hasUi -and $sync["Controls"]["CmbPowerPlan"] -and $sync["Controls"]["CmbPowerPlan"].SelectedItem) {
            [string]$sync["Controls"]["CmbPowerPlan"].SelectedItem.RawKey
        } elseif ($sync["SelectedPowerPlanGuid"]) { [string]$sync["SelectedPowerPlanGuid"] } else { "" }
        $hiberOut = if ($null -ne $sync["SelectedHibernation"]) { [bool]$sync["SelectedHibernation"] } else { $null }
        $hostsGuardOut = if ($null -ne $sync["SelectedHostsGuard"]) { [bool]$sync["SelectedHostsGuard"] } else { $null }
        $svcModesOut = [ordered]@{}
        if ($sync["ServiceItems"]) {
            foreach ($sv in $sync["ServiceItems"]) {
                if ($sv.Name -and $sv.StartMode -in @("Automatic", "Manual", "Disabled")) {
                    $svcModesOut[[string]$sv.Name] = [string]$sv.StartMode
                }
            }
        } elseif ($sync["SelectedServiceModes"]) {
            $svcModesOut = $sync["SelectedServiceModes"]
        }
        $dnsOut = if ($hasUi -and $sync["Controls"]["CmbDnsProvider"] -and $sync["Controls"]["CmbDnsProvider"].SelectedItem) {
            [string]$sync["Controls"]["CmbDnsProvider"].SelectedItem.RawKey
        } elseif ($sync["SelectedDns"]) {
            [string]$sync["SelectedDns"]
        } else {
            "__KEEP__"
        }
        $gpuToolOut = $false
        $gpuDduOut = $false
        if ($sync["GpuCardsModel"]) {
            $gpuToolOut = @($sync["GpuCardsModel"] | Where-Object { $_.QueuePrimaryTool }).Count -gt 0
            $gpuDduOut = @($sync["GpuCardsModel"] | Where-Object { $_.QueueDdu }).Count -gt 0
        }
        $payload = [ordered]@{
            ExportedAt      = (Get-Date).ToString("o")
            Locale          = $sync["CurrentLocale"]
            Profile         = if ($sync["SelectedHomeProfile"]) { $sync["SelectedHomeProfile"] } else { "EssentialFresh" }
            WizardStep      = $wizardStepOut
            Apps            = @($appsOut | Where-Object { $_ })
            CustomApps      = @($customAppsOut | Where-Object { $_ })
            RuntimeIds      = @($runtimesOut | Where-Object { $_ })
            WingetScope     = $wingetScopeOut
            Tweaks          = @($tweaksOut | Where-Object { $_ })
            Debloat         = @($debloatOut | Where-Object { $_ })
            OneDrive        = $oneDriveOut
            RemoveEdge      = $edgeOut
            DisableDefender = $defenderOut
            RemoveXbox      = $xboxOut
            CleanCache        = $cleanCacheOut
            DisableNewStartup = $disNewStartOut
            CleanNewShortcuts = $cleanShortOut
            ComputerName      = $compNameOut
            Dns               = $dnsOut
            UpdatePolicy    = $updatePolicyOut
            PowerPlanGuid     = $powerPlanOut
            Hibernation       = $hiberOut
            HostsGuard        = $hostsGuardOut
            SmartMaintenance  = [bool]$sync["SelectedSmartMaintenance"]
            AutoApply         = [bool]$sync["PendingAutoApplyAfterElevate"]
            ServiceModes      = $svcModesOut
            GpuPrimaryTool  = $gpuToolOut
            GpuDdu          = $gpuDduOut
        }
        $json = $payload | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($FilePath, $json, [System.Text.UTF8Encoding]::new($false))
        Set-WinForgeLastProfilePath -FilePath $FilePath
        Write-WinForgeLog -Level "OK" -Component "Config" -Message "Exported configuration to $FilePath"
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Config" -Message "Export failed: $($_.Exception.Message)"
        return $false
    }
}

function Export-WinForgeProfileCode {
    <# Serializes current WinForge selections into a single-line portable WF1: Base64-gzip profile share code. #>
    $tmp = Join-Path (Get-WinForgeTempDir) ("share_" + [Guid]::NewGuid().ToString("N") + ".json")
    try {
        if (-not (Export-WinForgeConfig -FilePath $tmp)) { return "" }
        $raw = [System.IO.File]::ReadAllText($tmp, [System.Text.Encoding]::UTF8)
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($raw)
        $ms = New-Object System.IO.MemoryStream
        $gz = New-Object System.IO.Compression.GZipStream ($ms, [System.IO.Compression.CompressionLevel]::Optimal, $true)
        $gz.Write($bytes, 0, $bytes.Length)
        $gz.Dispose()
        $b64 = [Convert]::ToBase64String($ms.ToArray())
        $ms.Dispose()
        return "WF1:$b64"
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Config" -Message "Failed to export profile share code: $($_.Exception.Message)"
        return ""
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

function Import-WinForgeProfileCode {
    <# Imports a single-line WF1: Base64-gzip profile share code using standard config validation and UI sync. #>
    param([Parameter(Mandatory = $true)][string]$Code)
    $trimmed = $Code.Trim()
    if (-not $trimmed.StartsWith("WF1:")) { return $false }
    $tmp = Join-Path (Get-WinForgeTempDir) ("import_" + [Guid]::NewGuid().ToString("N") + ".json")
    try {
        $bytes = [Convert]::FromBase64String($trimmed.Substring(4))
        $ms = New-Object System.IO.MemoryStream (,$bytes)
        try {
            $gz = New-Object System.IO.Compression.GZipStream ($ms, [System.IO.Compression.CompressionMode]::Decompress)
            try {
                $sr = New-Object System.IO.StreamReader ($gz, [System.Text.Encoding]::UTF8)
                try { $json = $sr.ReadToEnd() } finally { $sr.Dispose() }
            } finally { $gz.Dispose() }
        } finally { $ms.Dispose() }
        [System.IO.File]::WriteAllText($tmp, $json, [System.Text.UTF8Encoding]::new($false))
        return [bool](Import-WinForgeConfig -FilePath $tmp)
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Config" -Message "Invalid profile share code: $($_.Exception.Message)"
        return $false
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

function Import-WinForgeConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath
    )
    try {
        if (-not (Test-Path -LiteralPath $FilePath)) {
            throw "Configuration file not found: $FilePath"
        }
        $cfg = [System.IO.File]::ReadAllText($FilePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $appSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $twSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $debSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if ($cfg.PSObject.Properties["Apps"] -and $cfg.Apps)       { foreach ($a in $cfg.Apps) { if ($a) { $null = $appSet.Add([string]$a) } } }
        if ($cfg.PSObject.Properties["Tweaks"] -and $cfg.Tweaks)   { foreach ($t in $cfg.Tweaks) { if ($t) { $null = $twSet.Add([string]$t) } } }
        if ($cfg.PSObject.Properties["Debloat"] -and $cfg.Debloat) { foreach ($d in $cfg.Debloat) { if ($d) { $null = $debSet.Add([string]$d) } } }

        $sync.SelectedAppIds     = $appSet
        $sync.SelectedTweakIds   = $twSet
        $sync.SelectedDebloatIds = $debSet
        $sync.SelectedOneDrive        = [bool]($cfg.PSObject.Properties["OneDrive"] -and $cfg.OneDrive)
        $sync.SelectedRemoveEdge      = [bool]($cfg.PSObject.Properties["RemoveEdge"] -and $cfg.RemoveEdge)
        $sync.SelectedDisableDefender = [bool]($cfg.PSObject.Properties["DisableDefender"] -and $cfg.DisableDefender)
        $sync.SelectedRemoveXbox      = [bool]($cfg.PSObject.Properties["RemoveXbox"] -and $cfg.RemoveXbox)
        $sync.SelectedCleanCache        = [bool]($cfg.PSObject.Properties["CleanCache"] -and $cfg.CleanCache)
        $sync.SelectedDisableNewStartup = [bool]($cfg.PSObject.Properties["DisableNewStartup"] -and $cfg.DisableNewStartup)
        $sync.SelectedCleanNewShortcuts = [bool]($cfg.PSObject.Properties["CleanNewShortcuts"] -and $cfg.CleanNewShortcuts)
        $sync.SelectedComputerName      = if ($cfg.PSObject.Properties["ComputerName"] -and $cfg.ComputerName) { [string]$cfg.ComputerName } else { "" }
        $sync.ImportedWizardStep      = if ($cfg.PSObject.Properties["WizardStep"]) { [Math]::Max(0, [Math]::Min(5, [int]$cfg.WizardStep)) } else { $null }
        $sync.SelectedDns             = if ($cfg.PSObject.Properties["Dns"] -and $cfg.Dns) { [string]$cfg.Dns } else { "__KEEP__" }
        $sync.WingetScope             = if ($cfg.PSObject.Properties["WingetScope"] -and $cfg.WingetScope) { [string]$cfg.WingetScope } else { "" }
        $sync.SelectedUpdatePolicy    = if ($cfg.PSObject.Properties["UpdatePolicy"] -and $cfg.UpdatePolicy) { [string]$cfg.UpdatePolicy } else { "Keep" }
        $rawRt = if ($cfg.PSObject.Properties["RuntimeIds"] -and $cfg.RuntimeIds -and ($cfg.RuntimeIds -is [System.Collections.IEnumerable]) -and -not ($cfg.RuntimeIds -is [string])) { @($cfg.RuntimeIds | Where-Object { $_ } | ForEach-Object { [string]$_ }) } else { @() }
        $rawCust = if ($cfg.PSObject.Properties["CustomApps"] -and $cfg.CustomApps -and (($cfg.CustomApps -is [System.Collections.IEnumerable]) -or $cfg.CustomApps.PSObject.Properties["WingetId"])) { @($cfg.CustomApps | Where-Object { $_ -and ($_.WingetId -or $_.Id) }) } else { @() }
        $sync.SelectedRuntimeIds      = $rawRt
        $sync.SelectedCustomApps      = $rawCust
        $sync.SelectedPowerPlanGuid   = if ($cfg.PSObject.Properties["PowerPlanGuid"] -and $cfg.PowerPlanGuid) { [string]$cfg.PowerPlanGuid } else { "" }
        $sync.SelectedHibernation     = if ($cfg.PSObject.Properties["Hibernation"] -and $null -ne $cfg.Hibernation) { [bool]$cfg.Hibernation } else { $null }
        $sync.SelectedHostsGuard      = if ($cfg.PSObject.Properties["HostsGuard"] -and $null -ne $cfg.HostsGuard) { [bool]$cfg.HostsGuard } else { $null }
        $sync.SelectedSmartMaintenance = [bool]($cfg.PSObject.Properties["SmartMaintenance"] -and $cfg.SmartMaintenance)
        $sync.ImportedAutoApply        = [bool]($cfg.PSObject.Properties["AutoApply"] -and $cfg.AutoApply)
        $svcMapIn = @{}
        if ($cfg.PSObject.Properties["ServiceModes"] -and $cfg.ServiceModes) {
            foreach ($sp in $cfg.ServiceModes.PSObject.Properties) {
                if ($sp.Value -in @("Automatic", "Manual", "Disabled")) { $svcMapIn[$sp.Name] = [string]$sp.Value }
            }
        }
        $sync.SelectedServiceModes = $svcMapIn

        $hasUi = [bool]($sync["Form"] -and $sync["Controls"])
        if ($hasUi -and $sync["Controls"]["CmbWingetScope"] -and $sync["WingetScopeItems"]) {
            for ($si = 0; $si -lt $sync.WingetScopeItems.Count; $si++) {
                if ($sync.WingetScopeItems[$si].RawKey -eq $sync.WingetScope) {
                    $sync.Controls["CmbWingetScope"].SelectedIndex = $si; break
                }
            }
        }
        if ($hasUi -and $sync.Controls["CmbUpdatePolicy"] -and $sync.UpdatePolicyItems) {
            for ($ui = 0; $ui -lt $sync.UpdatePolicyItems.Count; $ui++) {
                if ($sync.UpdatePolicyItems[$ui].RawKey -eq $sync.SelectedUpdatePolicy) {
                    $sync.Controls["CmbUpdatePolicy"].SelectedIndex = $ui; break
                }
            }
        }
        if ($hasUi -and $sync.Controls["CmbPowerPlan"] -and $sync.PowerPlanItems -and $sync.SelectedPowerPlanGuid) {
            for ($pi = 0; $pi -lt $sync.PowerPlanItems.Count; $pi++) {
                if ($sync.PowerPlanItems[$pi].RawKey -ieq $sync.SelectedPowerPlanGuid) {
                    $sync.Controls["CmbPowerPlan"].SelectedIndex = $pi; break
                }
            }
        }
        if ($hasUi -and $sync.Controls["ChkQueueOneDrive"] -and $cfg.PSObject.Properties["OneDrive"]) {
            $sync.Controls["ChkQueueOneDrive"].IsChecked = $sync.SelectedOneDrive
        }
        if ($hasUi -and $sync.Controls["ChkQueueRemoveEdge"] -and $cfg.PSObject.Properties["RemoveEdge"]) {
            $sync.Controls["ChkQueueRemoveEdge"].IsChecked = $sync.SelectedRemoveEdge
        }
        if ($hasUi -and $sync.Controls["ChkQueueDisableDefender"] -and $cfg.PSObject.Properties["DisableDefender"]) {
            $sync.Controls["ChkQueueDisableDefender"].IsChecked = $sync.SelectedDisableDefender
        }
        if ($hasUi -and $sync.Controls["ChkQueueRemoveXbox"] -and $cfg.PSObject.Properties["RemoveXbox"]) {
            $sync.Controls["ChkQueueRemoveXbox"].IsChecked = $sync.SelectedRemoveXbox
        }
        if ($hasUi -and $sync.Controls["ChkPostCleanup"] -and $cfg.PSObject.Properties["CleanCache"]) {
            $sync.Controls["ChkPostCleanup"].IsChecked = $sync.SelectedCleanCache
        }
        if ($hasUi -and $sync.Controls["ChkPostDisableNewStartup"] -and $cfg.PSObject.Properties["DisableNewStartup"]) {
            $sync.Controls["ChkPostDisableNewStartup"].IsChecked = $sync.SelectedDisableNewStartup
        }
        if ($hasUi -and $sync.Controls["ChkPostCleanShortcuts"] -and $cfg.PSObject.Properties["CleanNewShortcuts"]) {
            $sync.Controls["ChkPostCleanShortcuts"].IsChecked = $sync.SelectedCleanNewShortcuts
        }
        if ($hasUi -and $sync.Controls["TxtComputerName"] -and $cfg.PSObject.Properties["ComputerName"]) {
            $sync.Controls["TxtComputerName"].Text = if ($sync.SelectedComputerName) { $sync.SelectedComputerName } else { $env:COMPUTERNAME }
        }
        if ($hasUi -and $sync.Controls["ChkPowerHibernate"] -and $null -ne $sync.SelectedHibernation) {
            $sync.UpdatingHiber = $true
            try { $sync.Controls["ChkPowerHibernate"].IsChecked = [bool]$sync.SelectedHibernation } finally { $sync.UpdatingHiber = $false }
        }
        if ($hasUi -and $sync.Controls["ChkHostsGuard"] -and $null -ne $sync.SelectedHostsGuard) {
            $sync.UpdatingHostsGuard = $true
            try { $sync.Controls["ChkHostsGuard"].IsChecked = [bool]$sync.SelectedHostsGuard } finally { $sync.UpdatingHostsGuard = $false }
        }
        if ($hasUi -and $sync.Controls["CmbDnsProvider"] -and $sync.DnsItems -and $cfg.PSObject.Properties["Dns"]) {
            for ($di = 0; $di -lt $sync.DnsItems.Count; $di++) {
                if ($sync.DnsItems[$di].RawKey -eq $sync.SelectedDns) {
                    $sync.Controls["CmbDnsProvider"].SelectedIndex = $di
                    break
                }
            }
        }

        if ($sync["AppItems"] -or $sync["TweakItems"] -or $sync["DebloatItems"]) {
            $sync.UserOverrodeSelections = $true
            $sync.UserTouchedApps = $true
            if ($sync["AppItems"]) {
                $knownAppIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($a in $sync["AppItems"]) {
                    $a.IsSelected = $appSet.Contains($a.Id) -or ($a.WingetId -and $appSet.Contains($a.WingetId))
                    $null = $knownAppIds.Add($a.Id)
                    if ($a.WingetId) { $null = $knownAppIds.Add($a.WingetId) }
                }
                if (Get-Command Add-WinForgeCustomAppItem -ErrorAction SilentlyContinue) {
                    foreach ($ca in $sync["SelectedCustomApps"]) {
                        $cWid = if ($ca.PSObject.Properties["WingetId"] -and $ca.WingetId) { [string]$ca.WingetId } else { [string]$ca.Id }
                        if ($cWid -and -not $knownAppIds.Contains($cWid)) {
                            $addedC = Add-WinForgeCustomAppItem -WingetId $cWid -Silent
                            if ($addedC -and $ca.PSObject.Properties["Name"] -and $ca.Name) { $addedC.Name = [string]$ca.Name }
                            $null = $knownAppIds.Add($cWid)
                        }
                    }
                    foreach ($reqId in $appSet) {
                        if (-not $knownAppIds.Contains($reqId)) {
                            $null = Add-WinForgeCustomAppItem -WingetId $reqId -Silent
                        }
                    }
                }
                if ($sync["RuntimeItems"] -and ($cfg.PSObject.Properties["RuntimeIds"] -or $sync["SelectedRuntimeIds"].Count -gt 0)) {
                    foreach ($rt in $sync["RuntimeItems"]) {
                        $rt.IsSelected = ($sync["SelectedRuntimeIds"] -contains $rt.Id)
                    }
                }
                if (Get-Command Sync-WinForgeRuntimeSelection -ErrorAction SilentlyContinue) {
                    Sync-WinForgeRuntimeSelection -FromApps
                }
                Update-WinForgeAppsView
            }
            if ($sync["TweakItems"]) {
                foreach ($t in $sync["TweakItems"]) { $t.IsSelected = $twSet.Contains($t.Id) }
                Update-WinForgeTweaksView
                Sync-WinForgeDriverGuardCheckbox
            }
            if ($sync["DebloatItems"]) {
                foreach ($d in $sync["DebloatItems"]) { $d.IsSelected = $debSet.Contains($d.PackageId) }
                Update-WinForgeDebloatView
            }
        }
        $presetNames = if ($sync["configs"] -and $sync["configs"]["presets"]) { @($sync["configs"]["presets"].PSObject.Properties.Name) } else { @("EssentialFresh", "DeveloperWorkstation", "GamingLowLatency", "MinimalPrivacy") }
        if ($cfg.PSObject.Properties["Profile"] -and ($presetNames -contains [string]$cfg.Profile)) {
            $sync.SelectedHomeProfile = [string]$cfg.Profile
            if ($hasUi -and (Get-Command New-WinForgeHomeProfiles -ErrorAction SilentlyContinue)) { New-WinForgeHomeProfiles }
        }
        if ($sync["GpuCardsModel"] -and ($cfg.PSObject.Properties["GpuPrimaryTool"] -or $cfg.PSObject.Properties["GpuDdu"])) {
            foreach ($gc in $sync["GpuCardsModel"]) {
                if ($cfg.PSObject.Properties["GpuPrimaryTool"]) { $gc.QueuePrimaryTool = [bool]$cfg.GpuPrimaryTool }
                if ($cfg.PSObject.Properties["GpuDdu"]) { $gc.QueueDdu = [bool]$cfg.GpuDdu }
            }
            if ($hasUi -and $sync["Controls"]["LstGpus"]) { $sync["Controls"]["LstGpus"].Items.Refresh() }
        }
        if ($cfg.PSObject.Properties["Locale"] -and $cfg.Locale -and $sync["configs"]["locales"].PSObject.Properties.Name -contains $cfg.Locale) {
            $locRes = Set-WinForgeLocale -LocaleCode $cfg.Locale
            if ($hasUi -and $sync["Controls"]["CmbLocale"]) {
                $sync["Controls"]["CmbLocale"].SelectedValue = $locRes
            }
        }
        if ($hasUi -and $sync["CurrentWizardStep"] -eq 5 -and (Get-Command Update-WinForgeReviewSummary -ErrorAction SilentlyContinue)) {
            Update-WinForgeReviewSummary
        }
        Write-WinForgeLog -Level "OK" -Component "Config" -Message "Imported configuration from $FilePath"
        Set-WinForgeLastProfilePath -FilePath $FilePath
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Config" -Message "Import failed: $($_.Exception.Message)"
        return $false
    }
}

function Export-WinForgeWingetJsonPackages {
    <# Exports selected Step 1 applications in official winget export JSON schema 2.0 format. #>
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$WingetIds = @()
    )
    try {
        $ids = @($WingetIds | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
        if ($ids.Count -eq 0 -and $sync -and $sync["AppItems"]) {
            $ids = @($sync["AppItems"] | Where-Object { $_.IsSelected -and $_.WingetId } | ForEach-Object { [string]$_.WingetId } | Select-Object -Unique)
        }
        $pkgs = @()
        foreach ($wid in $ids) {
            $t = Resolve-WinForgeWingetTarget -RawId $wid
            if ($t.PackageId) { $pkgs += [ordered]@{ PackageIdentifier = $t.PackageId } }
        }
        $doc = [ordered]@{
            '$schema'      = "https://aka.ms/winget-packages.schema.2.0.json"
            CreationDate   = (Get-Date).ToString("o")
            Sources        = @(
                [ordered]@{
                    Packages      = $pkgs
                    SourceDetails = [ordered]@{ Name = "winget"; Type = "Microsoft.PreIndexed.Package" }
                }
            )
        }
        [System.IO.File]::WriteAllText($FilePath, ($doc | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
        Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Exported $($pkgs.Count) Winget packages -> $FilePath"
        return $pkgs.Count
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Winget JSON export failed: $($_.Exception.Message)"
        return -1
    }
}

function Import-WinForgeWingetJsonPackages {
    <# Reads package identifiers from an official winget export JSON file cleanly. #>
    param([Parameter(Mandatory = $true)][string]$FilePath)
    $ids = New-Object System.Collections.Generic.List[string]
    try {
        if (-not (Test-Path -LiteralPath $FilePath)) { return @() }
        $doc = [System.IO.File]::ReadAllText($FilePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($doc -and $doc.Sources) {
            foreach ($src in $doc.Sources) {
                if ($src -and $src.Packages) {
                    foreach ($p in $src.Packages) {
                        if ($p -and $p.PackageIdentifier -and (-not $ids.Contains([string]$p.PackageIdentifier))) {
                            $ids.Add([string]$p.PackageIdentifier)
                        }
                    }
                }
            }
        }
    } catch { }
    return @($ids)
}

function Test-WinForgeComputerName {
    <# Validates a Windows NetBIOS computer name (1..15 chars, A-Z/0-9/hyphen, no leading/trailing hyphen, not all digits). #>
    param([string]$Name = "")
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    $trimmed = $Name.Trim()
    if ($trimmed.Length -lt 1 -or $trimmed.Length -gt 15) { return $false }
    if ($trimmed -cnotmatch '^[A-Za-z0-9-]+$') { return $false }
    if ($trimmed.StartsWith('-', [StringComparison]::Ordinal) -or $trimmed.EndsWith('-', [StringComparison]::Ordinal)) { return $false }
    if ($trimmed -match '^\d+$') { return $false }
    return $true
}

function Set-WinForgeComputerName {
    <# Validates and applies a new Windows computer name cleanly with DryRun and same-name support. #>
    param(
        [string]$NewName = "",
        [switch]$DryRun
    )
    $trimmed = if ($null -ne $NewName) { $NewName.Trim() } else { "" }
    if (-not (Test-WinForgeComputerName -Name $trimmed)) {
        Write-WinForgeLog -Level "ERROR" -Component "System" -Message "Invalid computer name '$trimmed' (must be 1-15 alphanumeric/hyphen chars, no leading/trailing hyphen, not all digits)."
        return [PSCustomObject]@{ Success = $false; Changed = $false; RebootRequired = $false; CurrentName = $env:COMPUTERNAME; NewName = $trimmed; DryRun = [bool]$DryRun }
    }
    if ([string]::Equals($trimmed, $env:COMPUTERNAME, [StringComparison]::OrdinalIgnoreCase)) {
        Write-WinForgeLog -Level "INFO" -Component "System" -Message "Computer name is already '$trimmed'."
        return [PSCustomObject]@{ Success = $true; Changed = $false; RebootRequired = $false; CurrentName = $env:COMPUTERNAME; NewName = $trimmed; DryRun = [bool]$DryRun }
    }
    if ($DryRun) {
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [ComputerName] Rename-Computer -NewName '$trimmed' (reboot required)"
        return [PSCustomObject]@{ Success = $true; Changed = $false; RebootRequired = $true; CurrentName = $env:COMPUTERNAME; NewName = $trimmed; DryRun = $true }
    }
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "System" -Message "Administrator rights required to rename computer to '$trimmed'."
        return [PSCustomObject]@{ Success = $false; Changed = $false; RebootRequired = $false; CurrentName = $env:COMPUTERNAME; NewName = $trimmed; DryRun = $false }
    }
    try {
        Rename-Computer -NewName $trimmed -Force -ErrorAction Stop | Out-Null
        Write-WinForgeLog -Level "OK" -Component "System" -Message "Renamed computer '$env:COMPUTERNAME' -> '$trimmed' (reboot required to take full effect)."
        return [PSCustomObject]@{ Success = $true; Changed = $true; RebootRequired = $true; CurrentName = $env:COMPUTERNAME; NewName = $trimmed; DryRun = $false }
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "System" -Message "Failed to rename computer to '$trimmed': $($_.Exception.Message)"
        return [PSCustomObject]@{ Success = $false; Changed = $false; RebootRequired = $false; CurrentName = $env:COMPUTERNAME; NewName = $trimmed; DryRun = $false }
    }
}

function ConvertTo-WinForgeHtmlEncoded {
    <# Escapes untrusted text safely for single-file HTML report generation across PS 5.1 and PS 7+. #>
    param([AllowNull()]$Text)
    if ($null -eq $Text) { return "" }
    return [System.Net.WebUtility]::HtmlEncode([string]$Text)
}

function Export-WinForgeHtmlReport {
    <# Generates a standalone dark-themed HTML setup report with HTML-escaped app, tweak, error, and system details. #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$ReportModel
    )
    try {
        $parent = Split-Path -Path $Path -Parent
        if ($parent -and (-not (Test-Path -LiteralPath $parent))) {
            New-Item -ItemType Directory -Force -Path $parent | Out-Null
        }

        $getProp = {
            param($obj, [string]$name, $defaultVal)
            if ($null -eq $obj) { return $defaultVal }
            if ($obj -is [System.Collections.IDictionary]) {
                if ($obj.Contains($name)) { return $obj[$name] }
                return $defaultVal
            }
            if ($obj.PSObject.Properties[$name]) { return $obj.$name }
            return $defaultVal
        }

        $tel = if ($sync -and $sync["LastTelemetry"]) { $sync["LastTelemetry"] } else { $null }
        $compName   = [string](& $getProp $ReportModel "ComputerName" $(if ($tel) { $tel.ComputerName } else { $env:COMPUTERNAME }))
        $osCap      = [string](& $getProp $ReportModel "OSCaption" $(if ($tel) { $tel.OSCaption } else { [Environment]::OSVersion.VersionString }))
        $osBuild    = [string](& $getProp $ReportModel "OSBuild" $(if ($tel) { $tel.OSBuild } else { "Build $([Environment]::OSVersion.Version.Build)" }))
        $psVer      = [string](& $getProp $ReportModel "PSVersion" "$($PSVersionTable.PSVersion)")
        $generated  = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        $elapsed    = [string](& $getProp $ReportModel "ElapsedSeconds" 0)
        $cancelled  = [bool](& $getProp $ReportModel "Cancelled" $false)
        $needReboot = [bool](& $getProp $ReportModel "NeedReboot" $false)
        $rpFailed   = [bool](& $getProp $ReportModel "RestorePointFailed" $false)
        $snapPath   = [string](& $getProp $ReportModel "SnapshotPath" "")

        $appsOk     = [int](& $getProp $ReportModel "AppsInstalled" 0)
        $appsSkip   = [int](& $getProp $ReportModel "AppsSkipped" 0)
        $appsFail   = [int](& $getProp $ReportModel "AppsFailed" 0)
        $twOk       = [int](& $getProp $ReportModel "TweaksApplied" 0)
        $twFail     = [int](& $getProp $ReportModel "TweaksFailed" 0)
        $debRemoved = [int](& $getProp $ReportModel "DebloatRemoved" 0)
        $otherFail  = [int](& $getProp $ReportModel "OtherFailed" 0)
        $dnsText    = [string](& $getProp $ReportModel "Dns" "")
        $powerText  = [string](& $getProp $ReportModel "PowerPlan" "")
        $shortcutsN = [int](& $getProp $ReportModel "ShortcutsRemoved" 0)
        $startupN   = [int](& $getProp $ReportModel "StartupDisabled" 0)
        $newHost    = [string](& $getProp $ReportModel "RenamedComputer" "")

        $instNames  = @(& $getProp $ReportModel "InstalledAppNames" @() | Where-Object { $_ })
        $skipNames  = @(& $getProp $ReportModel "SkippedAppNames" @() | Where-Object { $_ })
        $failNames  = @(& $getProp $ReportModel "FailedAppNames" @() | Where-Object { $_ })
        $failDetails = @(& $getProp $ReportModel "FailureDetails" @() | Where-Object { $_ })
        $twTitles   = @(& $getProp $ReportModel "AppliedTweakTitles" @() | Where-Object { $_ })

        $sb = New-Object System.Text.StringBuilder
        $null = $sb.AppendLine("<!DOCTYPE html>")
        $null = $sb.AppendLine("<html lang=`"en`">")
        $null = $sb.AppendLine("<head>")
        $null = $sb.AppendLine("<meta charset=`"utf-8`">")
        $null = $sb.AppendLine("<meta name=`"viewport`" content=`"width=device-width, initial-scale=1`">")
        $null = $sb.AppendLine("<title>WinForge Setup Report - $(ConvertTo-WinForgeHtmlEncoded $compName)</title>")
        $null = $sb.AppendLine("<style>")
        $null = $sb.AppendLine(":root{--bg:#0B0E14;--card:#151B23;--card2:#11161F;--border:#242E3F;--text:#F4F4F5;--muted:#94A3B8;--accent:#38BDF8;--ok:#4ADE80;--warn:#FBBF24;--err:#F87171;}")
        $null = $sb.AppendLine("*{box-sizing:border-box}body{margin:0;padding:28px;background:var(--bg);color:var(--text);font-family:'Segoe UI',system-ui,-apple-system,sans-serif;line-height:1.5}")
        $null = $sb.AppendLine(".wrap{max-width:1040px;margin:0 auto}.hdr{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:12px;background:var(--card);border:1px solid var(--border);border-radius:14px;padding:20px 24px;margin-bottom:18px}")
        $null = $sb.AppendLine("h1{margin:0;font-size:22px;font-weight:700;color:var(--text)}h2{margin:0 0 12px;font-size:15px;font-weight:600;color:var(--accent)}")
        $null = $sb.AppendLine(".meta{color:var(--muted);font-size:13px}.badges{display:flex;flex-wrap:wrap;gap:8px}.badge{padding:4px 10px;border-radius:999px;font-size:12px;font-weight:600;background:#1E2633;border:1px solid var(--border)}")
        $null = $sb.AppendLine(".ok{color:var(--ok);border-color:#235334;background:#12261C}.warn{color:var(--warn);border-color:#784F16;background:#2A1F12}.err{color:var(--err);border-color:#7F1D1D;background:#2C1619}")
        $null = $sb.AppendLine(".grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px;margin-bottom:18px}")
        $null = $sb.AppendLine(".kpi{background:var(--card);border:1px solid var(--border);border-radius:12px;padding:14px 16px}.kpi .v{font-size:24px;font-weight:700}.kpi .l{font-size:12px;color:var(--muted)}")
        $null = $sb.AppendLine(".sec{background:var(--card);border:1px solid var(--border);border-radius:14px;padding:18px 22px;margin-bottom:16px}")
        $null = $sb.AppendLine(".chips{display:flex;flex-wrap:wrap;gap:7px}.chip{background:var(--card2);border:1px solid var(--border);border-radius:8px;padding:4px 10px;font-size:12.5px}")
        $null = $sb.AppendLine("table{width:100%;border-collapse:collapse;font-size:13px}th,td{text-align:left;padding:9px 10px;border-bottom:1px solid var(--border)}th{color:var(--muted);font-weight:600}code{font-family:Consolas,monospace;color:var(--accent);font-size:12px}")
        $null = $sb.AppendLine("</style>")
        $null = $sb.AppendLine("</head>")
        $null = $sb.AppendLine("<body><div class=`"wrap`">")

        $null = $sb.AppendLine("<div class=`"hdr`"><div><h1>WinForge Setup Report</h1><div class=`"meta`">$(ConvertTo-WinForgeHtmlEncoded $compName) &#183; $(ConvertTo-WinForgeHtmlEncoded $osCap) &#183; $(ConvertTo-WinForgeHtmlEncoded $osBuild) &#183; PS $(ConvertTo-WinForgeHtmlEncoded $psVer) &#183; $(ConvertTo-WinForgeHtmlEncoded $generated)</div></div>")
        $null = $sb.AppendLine("<div class=`"badges`"><span class=`"badge`">Duration: $(ConvertTo-WinForgeHtmlEncoded $elapsed)s</span>")
        if ($cancelled) { $null = $sb.AppendLine("<span class=`"badge warn`">Cancelled</span>") }
        if ($needReboot) { $null = $sb.AppendLine("<span class=`"badge warn`">Reboot Recommended</span>") }
        if (($appsFail + $twFail + $otherFail) -eq 0 -and -not $cancelled) { $null = $sb.AppendLine("<span class=`"badge ok`">Completed Cleanly</span>") } else { $null = $sb.AppendLine("<span class=`"badge err`">Warnings / Failures</span>") }
        $null = $sb.AppendLine("</div></div>")

        $null = $sb.AppendLine("<div class=`"grid`">")
        $null = $sb.AppendLine("<div class=`"kpi`"><div class=`"v ok`">$appsOk</div><div class=`"l`">Apps Installed</div></div>")
        $null = $sb.AppendLine("<div class=`"kpi`"><div class=`"v`">$appsSkip</div><div class=`"l`">Apps Skipped</div></div>")
        $null = $sb.AppendLine("<div class=`"kpi`"><div class=`"v $(if ($appsFail -gt 0) { 'err' })`">$appsFail</div><div class=`"l`">Apps Failed</div></div>")
        $null = $sb.AppendLine("<div class=`"kpi`"><div class=`"v ok`">$twOk</div><div class=`"l`">Tweaks Applied</div></div>")
        $null = $sb.AppendLine("<div class=`"kpi`"><div class=`"v`">$debRemoved</div><div class=`"l`">Cleanup Removed</div></div>")
        $null = $sb.AppendLine("<div class=`"kpi`"><div class=`"v`">$($twFail + $otherFail)</div><div class=`"l`">Other Failures</div></div>")
        $null = $sb.AppendLine("</div>")

        if ($instNames.Count -gt 0 -or $skipNames.Count -gt 0) {
            $null = $sb.AppendLine("<div class=`"sec`"><h2>Applications</h2>")
            if ($instNames.Count -gt 0) {
                $null = $sb.AppendLine("<div class=`"meta`" style=`"margin-bottom:6px`">Installed ($($instNames.Count)):</div><div class=`"chips`" style=`"margin-bottom:12px`">")
                foreach ($n in $instNames) { $null = $sb.AppendLine("<span class=`"chip`">$(ConvertTo-WinForgeHtmlEncoded $n)</span>") }
                $null = $sb.AppendLine("</div>")
            }
            if ($skipNames.Count -gt 0) {
                $null = $sb.AppendLine("<div class=`"meta`" style=`"margin-bottom:6px`">Already Installed / Skipped ($($skipNames.Count)):</div><div class=`"chips`">")
                foreach ($n in $skipNames) { $null = $sb.AppendLine("<span class=`"chip`">$(ConvertTo-WinForgeHtmlEncoded $n)</span>") }
                $null = $sb.AppendLine("</div>")
            }
            $null = $sb.AppendLine("</div>")
        }

        if ($failDetails.Count -gt 0 -or $failNames.Count -gt 0) {
            $null = $sb.AppendLine("<div class=`"sec`"><h2 style=`"color:var(--err)`">Application Failure Diagnostics</h2><table><thead><tr><th>Application</th><th>Winget ID</th><th>Exit Code</th><th>Reason</th></tr></thead><tbody>")
            if ($failDetails.Count -gt 0) {
                foreach ($fd in $failDetails) {
                    $fn = ConvertTo-WinForgeHtmlEncoded (& $getProp $fd "Name" "")
                    $fw = ConvertTo-WinForgeHtmlEncoded (& $getProp $fd "WingetId" "")
                    $fc = ConvertTo-WinForgeHtmlEncoded (& $getProp $fd "ExitCode" "")
                    $fr = ConvertTo-WinForgeHtmlEncoded (& $getProp $fd "Reason" "")
                    $null = $sb.AppendLine("<tr><td>$fn</td><td><code>$fw</code></td><td><code>$fc</code></td><td>$fr</td></tr>")
                }
            } else {
                foreach ($fnRaw in $failNames) {
                    $null = $sb.AppendLine("<tr><td>$(ConvertTo-WinForgeHtmlEncoded $fnRaw)</td><td>-</td><td>-</td><td>Install failed</td></tr>")
                }
            }
            $null = $sb.AppendLine("</tbody></table></div>")
        }

        if ($twTitles.Count -gt 0) {
            $null = $sb.AppendLine("<div class=`"sec`"><h2>Applied Tweaks ($($twTitles.Count))</h2><div class=`"chips`">")
            foreach ($tt in $twTitles) { $null = $sb.AppendLine("<span class=`"chip`">$(ConvertTo-WinForgeHtmlEncoded $tt)</span>") }
            $null = $sb.AppendLine("</div></div>")
        }

        $null = $sb.AppendLine("<div class=`"sec`"><h2>System &amp; Post-Setup Actions</h2><table><tbody>")
        $null = $sb.AppendLine("<tr><th>Restore Point</th><td>$(if ($rpFailed) { 'Skipped / Failed' } else { 'Created or Bypassed' })</td></tr>")
        if ($snapPath)   { $null = $sb.AppendLine("<tr><th>Registry Snapshot</th><td><code>$(ConvertTo-WinForgeHtmlEncoded $snapPath)</code></td></tr>") }
        if ($newHost)    { $null = $sb.AppendLine("<tr><th>Computer Name</th><td><code>$(ConvertTo-WinForgeHtmlEncoded $newHost)</code></td></tr>") }
        if ($dnsText)    { $null = $sb.AppendLine("<tr><th>DNS Profile</th><td>$(ConvertTo-WinForgeHtmlEncoded $dnsText)</td></tr>") }
        if ($powerText)  { $null = $sb.AppendLine("<tr><th>Power Plan</th><td>$(ConvertTo-WinForgeHtmlEncoded $powerText)</td></tr>") }
        $null = $sb.AppendLine("<tr><th>Post-Setup Cleanup</th><td>New startup disabled: $startupN &#183; New desktop shortcuts removed: $shortcutsN</td></tr>")
        $null = $sb.AppendLine("</tbody></table></div>")

        $null = $sb.AppendLine("</div></body></html>")
        [System.IO.File]::WriteAllText($Path, $sb.ToString(), [System.Text.UTF8Encoding]::new($false))
        Write-WinForgeLog -Level "OK" -Component "Report" -Message "Saved HTML setup report -> $Path"
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Report" -Message "Failed exporting HTML report: $($_.Exception.Message)"
        return $false
    }
}
