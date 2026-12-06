<#
.SYNOPSIS
    WinForge - Post-Install Windows Workstation Setup & Optimization Suite
.DESCRIPTION
    Unified Windows post-installation workstation setup, batch Winget application installer,
    hardware-aware GPU driver advisor, Appx app cleanup, reversible registry tweaks,
    DoH DNS configuration, and 50-language localized WPF interface.
.PARAMETER Config
    Path to an exported JSON profile file to apply headlessly.
.PARAMETER Preset
    Built-in setup profile key to apply headlessly (EssentialFresh or DeveloperWorkstation).
.PARAMETER Locale
    Preferred UI/log locale code (for example, en-US, tr-TR, de-DE, ja-JP).
.PARAMETER NoElevation
    Skips automatic UAC elevation and runs in the current privilege context.
.PARAMETER Headless
    Runs setup actions without launching the graphical WPF wizard.
.PARAMETER DryRun
    Previews planned headless actions safely without modifying Windows.
.PARAMETER Revert
    Reverts tweaks defined in the target preset or JSON configuration in headless mode.
.PARAMETER SkipRestorePoint
    Skips automatic System Restore Point creation during headless execution.
.PARAMETER ListPresets
    Lists built-in setup presets with application and tweak counts, then exits.
.PARAMETER Help
    Displays concise CLI usage instructions and exits cleanly.
.EXAMPLE
    .\WinForge.ps1
    Launches the interactive WPF setup wizard.
.EXAMPLE
    .\WinForge.ps1 -Headless -Preset DeveloperWorkstation -DryRun
    Previews all Developer preset applications, cleanup targets, and tweaks without changing Windows.
.EXAMPLE
    .\WinForge.ps1 -Headless -Config .\winforge-profile.json -SkipRestorePoint
    Applies a custom exported profile JSON headlessly without creating a restore point.
.LINK
    https://github.com/Tetron12/WinForge
#>
[CmdletBinding()]
param(
    [string]$Config = "",
    [ValidateSet("", "EssentialFresh", "DeveloperWorkstation")]
    [string]$Preset = "",
    [string]$Locale = "",
    [switch]$NoElevation,
    [switch]$Headless,
    [switch]$DryRun,
    [switch]$Revert,
    [switch]$SkipRestorePoint,
    [switch]$ListPresets,
    [switch]$Help
)

function Test-WinForgeOwnsFileProcess {
    param(
        [string]$ScriptPath = $PSCommandPath,
        [string[]]$CommandLineArgs = [Environment]::GetCommandLineArgs()
    )

    if ([string]::IsNullOrWhiteSpace($ScriptPath)) { return $false }

    $hostOptionKinds = [ordered]@{
        Command = "Command"; EncodedCommand = "Command"; CommandWithArgs = "Command"; File = "File"
        ConfigurationFile = "Value"; ConfigurationName = "Value"; CustomPipeName = "Value"; ExecutionPolicy = "Value"
        InputFormat = "Value"; Interactive = "Switch"; Login = "Switch"; MTA = "Switch"; NoLogo = "Switch"
        NonInteractive = "Switch"; NoProfile = "Switch"; NoProfileLoadTime = "Switch"; OutputFormat = "Value"
        PSConsoleFile = "Value"; SettingsFile = "Value"; SSHServerMode = "Switch"; STA = "Switch"
        Version = "Value"; WindowStyle = "Value"; WorkingDirectory = "Value"; NoExit = "NoExit"
    }
    $hostOptionAliases = @{
        c = "Command"; cwa = "Command"; e = "Command"; ec = "Command"; f = "File"; noe = "NoExit"
        config = "Value"; ConfigName = "Value"; CustomPipe = "Value"; ep = "Value"; ex = "Value"
        i = "Switch"; Input = "Value"; In = "Value"; if = "Value"; Output = "Value"; Out = "Value"; of = "Value"
        Settings = "Value"; Window = "Value"; w = "Value"; Working = "Value"; wd = "Value"
    }

    for ($index = 1; $index -lt $CommandLineArgs.Count; $index++) {
        $arg = $CommandLineArgs[$index]
        $optionKind = $null
        if (-not [string]::IsNullOrWhiteSpace($arg) -and $arg.StartsWith("-")) {
            $optName = $arg.TrimStart("-")
            if ($hostOptionAliases.ContainsKey($optName)) {
                $optionKind = $hostOptionAliases[$optName]
            } else {
                $matches = @($hostOptionKinds.Keys | Where-Object { $_.StartsWith($optName, [StringComparison]::OrdinalIgnoreCase) })
                $kinds = @($matches | ForEach-Object { $hostOptionKinds[$_] } | Select-Object -Unique)
                if ($kinds.Count -eq 1) { $optionKind = $kinds[0] }
            }
        }
        switch ($optionKind) {
            "Command" { return $false }
            "NoExit"  { return $false }
            "Switch"  { continue }
            "File"    {
                if ($index + 1 -ge $CommandLineArgs.Count) { return $false }
                $fileTarget = $CommandLineArgs[$index + 1]
                if ([string]::IsNullOrWhiteSpace($fileTarget) -or $fileTarget -eq "-") { return $false }
                return [string]::Equals([IO.Path]::GetFullPath($fileTarget), [IO.Path]::GetFullPath($ScriptPath), [StringComparison]::OrdinalIgnoreCase)
            }
            "Value"   { $index++; continue }
        }
        if ($arg.StartsWith("-")) { continue }
        return [string]::Equals([IO.Path]::GetFullPath($arg), [IO.Path]::GetFullPath($ScriptPath), [StringComparison]::OrdinalIgnoreCase)
    }
    return $false
}

$script:WinForgeIsFileProcess = Test-WinForgeOwnsFileProcess

if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    Write-Host "WinForge cannot run because PowerShell LanguageMode is restricted by security policies." -ForegroundColor Red
    $global:LASTEXITCODE = 1
    if ($env:WINFORGE_HEADLESS_CHILD -eq "1" -or $script:WinForgeIsFileProcess) { exit 1 }
    return 1
}

function New-WinForgeElevationCommand {
    param(
        [string]$ScriptPath,
        [hashtable]$Parameters = @{},
        [switch]$HeadlessMode
    )

    $launchData = @{
        ScriptPath = $ScriptPath
        Parameters = $Parameters
        Headless   = [bool]$HeadlessMode
    }
    $serialized = [System.Management.Automation.PSSerializer]::Serialize($launchData)
    $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($serialized))

    $bootstrap = @"
`$launchXml = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$payload'))
`$launch = [System.Management.Automation.PSSerializer]::Deserialize(`$launchXml)
`$invokeParameters = `$launch.Parameters
if (`$launch.Headless) { `$env:WINFORGE_HEADLESS_CHILD = '1' }
if (`$launch.ScriptPath -and (Test-Path -LiteralPath `$launch.ScriptPath)) {
    & `$launch.ScriptPath @invokeParameters
}
"@
    return [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($bootstrap))
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $Help -and -not $ListPresets -and -not $NoElevation -and -not $isAdmin -and $PSCommandPath) {
    $elevParams = @{}
    foreach ($p in $PSBoundParameters.GetEnumerator()) {
        $elevParams[$p.Key] = if ($p.Value -is [switch]) { [bool]$p.Value } else { $p.Value }
    }
    $psCmd = if ($PSVersionTable.PSEdition -eq 'Core') { "pwsh.exe" } else { "powershell.exe" }

    if ($Headless -or $Config -or $Preset -or $DryRun -or $Revert) {
        try {
            $enc = New-WinForgeElevationCommand -ScriptPath $PSCommandPath -Parameters $elevParams -HeadlessMode
            $elevProc = Start-Process -FilePath $psCmd -ArgumentList @("-ExecutionPolicy", "Bypass", "-NoProfile", "-EncodedCommand", $enc) -Verb RunAs -Wait -PassThru -ErrorAction Stop
            $global:LASTEXITCODE = $elevProc.ExitCode
            if ($script:WinForgeIsFileProcess) { exit $elevProc.ExitCode }
            return $elevProc.ExitCode
        } catch {
            Write-Host "Elevation declined or failed: $($_.Exception.Message)" -ForegroundColor Red
            $global:LASTEXITCODE = 1
            if ($script:WinForgeIsFileProcess) { exit 1 }
            return 1
        }
    }

    try {
        $enc = New-WinForgeElevationCommand -ScriptPath $PSCommandPath -Parameters $elevParams
        Start-Process -FilePath $psCmd -ArgumentList @("-ExecutionPolicy", "Bypass", "-NoProfile", "-EncodedCommand", $enc) -Verb RunAs -ErrorAction Stop
        if ($script:WinForgeIsFileProcess) { exit 0 }
        return
    } catch {
        # UAC declined; continue gracefully in Standard User mode
    }
}

$ErrorActionPreference = "Continue"

if (-not $sync) {
    $sync = [Hashtable]::Synchronized(@{})
}
$sync.RequestedLocale = $Locale
$sync.EntryScriptPath = $PSCommandPath

$logDir = Join-Path $env:TEMP "WinForge"
if (-not (Test-Path -LiteralPath $logDir)) {
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
}
$sync.LogFile = Join-Path $logDir "winforge.log"

try {
    $Host.UI.RawUI.WindowTitle = "WinForge"
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
} catch { }

if (-not $sync.configs) {
    $sync.configs = @{}
}

$sync.IsCompiled = $true
# === Module: Apps.ps1 ===
# WinForge App Suite - Unattended Batch Installer & Winget Engine

function Resolve-WinForgeWingetTarget {
    <# Normalizes Winget package IDs, separating msstore: prefixes into explicit --source msstore arguments. #>
    param([string]$RawId)

    if ([string]::IsNullOrWhiteSpace($RawId)) {
        return [PSCustomObject]@{ PackageId = ""; SourceArgs = @(); LookupId = "" }
    }
    $trimmed = $RawId.Trim()
    if ($trimmed -match '^msstore:(.+)$') {
        $storeId = $Matches[1].Trim()
        return [PSCustomObject]@{ PackageId = $storeId; SourceArgs = @("--source", "msstore"); LookupId = $storeId }
    }
    return [PSCustomObject]@{ PackageId = $trimmed; SourceArgs = @("--source", "winget"); LookupId = $trimmed }
}

function Get-WinForgeInstalledWingetIds {
    $installed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not (Test-WinForgeWinget)) { return $installed }

    try {
        $raw = & winget.exe list --accept-source-agreements --disable-interactivity 2>$null
        foreach ($line in $raw) {
            # Match Vendor.PackageName tokens OR Microsoft Store alphanumeric product IDs (e.g. 9NKSQGP7F2NH)
            if ($line -match '\s([A-Za-z0-9_+-]+\.[A-Za-z0-9_.+-]+)\s') {
                $null = $installed.Add($Matches[1])
            } elseif ($line -match '\s(9[A-Z0-9]{11})\s') {
                $null = $installed.Add($Matches[1])
            }
        }
    } catch { }
    return $installed
}

function Test-WinForgeWingetSuccessCode {
    <# Checks whether Winget exit code represents success, already-installed (0x8A15002B), or reboot-required (3010). #>
    param([int]$ExitCode)
    return ($ExitCode -eq 0 -or $ExitCode -eq -1978335189 -or $ExitCode -eq 3010)
}

function Invoke-WinForgeWingetCommand {
    <# Runs winget.exe without buffer deadlocks and forwards meaningful output lines into WinForge logging. #>
    param(
        [Parameter(Mandatory = $true)][string[]]$ArgumentList,
        [string]$Label = "Winget",
        [switch]$LogSummary
    )

    $tmpDir = Join-Path $env:TEMP "WinForge"
    if (-not (Test-Path -LiteralPath $tmpDir)) { New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null }
    $uid = [Guid]::NewGuid().ToString("N")
    $outPath = Join-Path $tmpDir "winget_out_$uid.txt"
    $errPath = Join-Path $tmpDir "winget_err_$uid.txt"

    try {
        $proc = Start-Process -FilePath "winget.exe" -ArgumentList $ArgumentList -Wait -PassThru -NoNewWindow -RedirectStandardOutput $outPath -RedirectStandardError $errPath
        $code = [int]$proc.ExitCode
        $captured = @()
        foreach ($p in @($outPath, $errPath)) {
            if (Test-Path -LiteralPath $p) {
                $raw = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
                foreach ($seg in ($raw -split "[\r\n]+")) {
                    $clean = $seg.Trim()
                    if ([string]::IsNullOrWhiteSpace($clean)) { continue }
                    if ($clean -match '^[-\\|/]+$' -or $clean -match '^\s*\d+(\.\d+)?\s*(KB|MB|GB|B)\s*/\s*\d+' -or $clean -match '^\s*\d+%\s*$') { continue }
                    $captured += $clean
                }
            }
        }
        $isOkCode = Test-WinForgeWingetSuccessCode -ExitCode $code
        if ($captured.Count -gt 0 -and ($LogSummary -or (-not $isOkCode))) {
            $lvl = if ($isOkCode) { "INFO" } else { "WARN" }
            $tail = @($captured | Select-Object -Last 4)
            foreach ($line in $tail) {
                Write-WinForgeLog -Level $lvl -Component "Winget" -Message "[$Label] $line"
            }
        }
        return $code
    } finally {
        Remove-Item -LiteralPath $outPath, $errPath -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-WinForgeWingetInstallById {
    <# Installs a single normalized Winget ID (handling msstore: sources cleanly). Returns Winget exit code. #>
    param(
        [Parameter(Mandatory = $true)][string]$RawId,
        [string]$DisplayName = ""
    )

    $target = Resolve-WinForgeWingetTarget -RawId $RawId
    if (-not $target.PackageId) { return -1 }

    $label = if ($DisplayName) { $DisplayName } else { $target.PackageId }
    $args = @("install", "--id", $target.PackageId, "--exact") + $target.SourceArgs + @(
        "--silent", "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity"
    )
    Write-WinForgeLog -Component "Apps" -Message "Installing '$label' via Winget ($($target.PackageId))..."
    return (Invoke-WinForgeWingetCommand -ArgumentList $args -Label $label)
}

function Install-WinForgeApps {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$AppIds,
        [int]$ProgressOffset = 0,
        [int]$ProgressTotal = 0
    )

    if (-not $AppIds -or $AppIds.Count -eq 0) {
        Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "No applications selected."
        return [PSCustomObject]@{ Installed = 0; Skipped = 0; Failed = 0 }
    }

    if (-not (Test-WinForgeWinget)) {
        Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "Winget is not ready. Attempting automatic repair..."
        if (-not (Repair-WinForgeWinget)) {
            Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Cannot install via Winget because winget.exe is unavailable."
            return [PSCustomObject]@{ Installed = 0; Skipped = 0; Failed = $AppIds.Count }
        }
    }

    Write-WinForgeLog -Component "Apps" -Message "Scanning installed packages to skip existing apps..."
    $installedSet = Get-WinForgeInstalledWingetIds

    $catalog = @{}
    foreach ($a in $sync.configs.applications) { $catalog[$a.Id] = $a }

    $okCount = 0
    $skipCount = 0
    $failCount = 0
    $rebootNeed = $false
    $stepIdx = 0

    foreach ($id in $AppIds) {
        if ($sync.CancelSetupRequested) {
            Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "App installation batch cancelled by user."
            break
        }
        $stepIdx++
        $app = $catalog[$id]
        $curProg = $ProgressOffset + $stepIdx
        if ($ProgressTotal -gt 0 -and $app) {
            $progMsg = Get-WinForgeText -Key "ProgressInstallingApp" -FormatArgs @($app.Name)
            Set-WinForgeProgress -Current $curProg -Total $ProgressTotal -Message $progMsg
        }
        if (-not $app -or -not $app.WingetId) {
            Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "Unknown or unsupported app ID '$id' skipped."
            $skipCount++
            continue
        }

        $target = Resolve-WinForgeWingetTarget -RawId $app.WingetId
        if ($target.LookupId -and $installedSet.Contains($target.LookupId)) {
            Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Skipped '$($app.Name)' ($($target.PackageId)) - already installed."
            $skipCount++
            continue
        }

        $code = Invoke-WinForgeWingetInstallById -RawId $app.WingetId -DisplayName $app.Name
        if (Test-WinForgeWingetSuccessCode -ExitCode $code) {
            if ($code -eq 3010) { $rebootNeed = $true }
            Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Completed '$($app.Name)'."
            $okCount++
        } else {
            Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Failed '$($app.Name)' (ExitCode: $code)."
            $failCount++
        }
    }

    Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Batch complete: $okCount installed, $skipCount skipped (up-to-date), $failCount failed."
    return [PSCustomObject]@{ Installed = $okCount; Skipped = $skipCount; Failed = $failCount; RebootRequired = $rebootNeed }
}

function Invoke-WinForgeUpgradeAll {
    if (-not (Test-WinForgeWinget)) {
        Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Winget is not available."
        return $false
    }
    Write-WinForgeLog -Component "Apps" -Message "Upgrading all eligible installed packages via Winget..."
    $upCode = Invoke-WinForgeWingetCommand -ArgumentList @("upgrade", "--all", "--silent", "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity") -Label "UpgradeAll" -LogSummary
    Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Winget upgrade finished (ExitCode: $upCode)."
    return ($upCode -eq 0)
}

# === Module: Core.ps1 ===
# WinForge Core Engine - Logging, Runspaces, Restore Point, Config Export/Import, Telemetry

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

function Initialize-WinForgeLogRotation {
    <# Archives winforge.log to .bak once it exceeds MaxBytes so temp logs stay bounded cleanly. #>
    param(
        [string]$LogPath = $(if ($sync) { [string]$sync.LogFile } else { "" }),
        [long]$MaxBytes = 2097152
    )

    if ([string]::IsNullOrWhiteSpace($LogPath) -or (-not (Test-Path -LiteralPath $LogPath))) { return $false }
    try {
        $info = Get-Item -LiteralPath $LogPath -ErrorAction Stop
        if ($info.Length -lt $MaxBytes) { return $false }
        $rotated = Invoke-WinForgeWithLogMutex -Action {
            $bak = "$LogPath.bak"
            if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue }
            Move-Item -LiteralPath $LogPath -Destination $bak -Force -ErrorAction Stop
            return $true
        }
        return ($rotated -eq $true)
    } catch {
        return $false
    }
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

    if ($sync -and $sync.LogFile) {
        try {
            $null = Invoke-WinForgeWithLogMutex -Action {
                [System.IO.File]::AppendAllText($sync.LogFile, ($line + [Environment]::NewLine), [System.Text.Encoding]::UTF8)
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
        [Console]::WriteLine($line)
        [Console]::ForegroundColor = $prevColor
    } catch {
        Write-Host $line
    }

    if ($sync -and $sync.Form -and $sync.LogBox) {
        try {
            $sync.Form.Dispatcher.Invoke([Action]{
                if ($sync.LogBox) {
                    $sync.LogBox.AppendText($line + [Environment]::NewLine)
                    $sync.LogBox.ScrollToEnd()
                }
                if ($sync.StatusText) {
                    $sync.StatusText.Text = $Message
                }
            }, [System.Windows.Threading.DispatcherPriority]::Background)
        } catch { }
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
        New-Item -Path $Path -Force | Out-Null
    }
    if ($Name -eq "(Default)") {
        Set-Item -LiteralPath $Path -Value $Value -Force
    } else {
        Set-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -Type $Type -Force
    }
}

function Resolve-WinForgePreset {
    <# Resolves a setup preset and recursively inherits Apps, Tweaks, and cleanup defaults via Extends. #>
    param(
        [Parameter(Mandatory = $true)][string]$PresetKey,
        [string[]]$Visited = @()
    )

    if (-not ($sync.configs.presets -and $sync.configs.presets.PSObject.Properties[$PresetKey])) {
        return $null
    }
    if ($Visited -contains $PresetKey) {
        throw "Circular preset inheritance detected at '$PresetKey'."
    }

    $raw = $sync.configs.presets.PSObject.Properties[$PresetKey].Value
    $appsList = New-Object System.Collections.Generic.List[string]
    $tweaksList = New-Object System.Collections.Generic.List[string]
    $seenApps = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $seenTweaks = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $debloatSafe = [bool]$raw.DebloatDefaultSafe

    if ($raw.PSObject.Properties["Extends"] -and -not [string]::IsNullOrWhiteSpace($raw.Extends)) {
        $parent = Resolve-WinForgePreset -PresetKey ([string]$raw.Extends) -Visited ($Visited + $PresetKey)
        if ($parent) {
            foreach ($pa in $parent.Apps) { if ($seenApps.Add($pa)) { $appsList.Add($pa) } }
            foreach ($pt in $parent.Tweaks) { if ($seenTweaks.Add($pt)) { $tweaksList.Add($pt) } }
            $debloatSafe = ($debloatSafe -or [bool]$parent.DebloatDefaultSafe)
        }
    }

    if ($raw.Apps) { foreach ($a in $raw.Apps) { if ($a -and $seenApps.Add($a)) { $appsList.Add($a) } } }
    if ($raw.Tweaks) { foreach ($t in $raw.Tweaks) { if ($t -and $seenTweaks.Add($t)) { $tweaksList.Add($t) } } }

    return [PSCustomObject]@{
        Key                = $PresetKey
        Name               = [string]$raw.Name
        Description        = [string]$raw.Description
        Extends            = if ($raw.PSObject.Properties["Extends"]) { [string]$raw.Extends } else { "" }
        Apps               = @($appsList)
        Tweaks             = @($tweaksList)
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

function Set-WinForgeBusyState {
    param(
        [bool]$IsBusy,
        [string]$Label = ""
    )
    if (-not $sync.Form) { return }
    try {
        $sync.Form.Dispatcher.Invoke([Action]{
            if ($sync.ProgressBar) {
                if ($IsBusy) {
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
        }, [System.Windows.Threading.DispatcherPriority]::Background)
    } catch { }
}

function Set-WinForgeProgress {
    <# Updates determinate ProgressBar percentage and step status text from background workers. #>
    param(
        [int]$Current,
        [int]$Total,
        [string]$Message = ""
    )
    if (-not $sync.Form) { return }
    try {
        $safeTotal = [Math]::Max(1, $Total)
        $safeCur = [Math]::Max(0, [Math]::Min($safeTotal, $Current))
        $sync.Form.Dispatcher.Invoke([Action]{
            if ($sync.ProgressBar) {
                $sync.ProgressBar.IsIndeterminate = $false
                $sync.ProgressBar.Minimum = 0
                $sync.ProgressBar.Maximum = $safeTotal
                $sync.ProgressBar.Value = $safeCur
                $sync.ProgressBar.Visibility = "Visible"
            }
            if ($sync.StatusText -and $Message) {
                $sync.StatusText.Text = "[$safeCur/$safeTotal] $Message"
            }
        }, [System.Windows.Threading.DispatcherPriority]::Background)
    } catch { }
}

function Close-WinForgeRunspacePool {
    try {
        if ($sync.JobTimer) { $sync.JobTimer.Stop() }
        if ($sync.ActiveJobs) {
            foreach ($j in @($sync.ActiveJobs)) {
                try { $j.PowerShell.Stop(); $j.PowerShell.Dispose() } catch { }
            }
            $sync.ActiveJobs.Clear()
        }
        if ($sync.RunspacePool) {
            $sync.RunspacePool.Close()
            $sync.RunspacePool.Dispose()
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
    <# Performs a fast non-blocking connectivity check before starting online package downloads. #>
    try {
        if (-not [System.Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable()) {
            return $false
        }
        $tcp = New-Object System.Net.Sockets.TcpClient
        $ar = $tcp.BeginConnect("www.msftconnecttest.com", 80, $null, $null)
        $ok = $ar.AsyncWaitHandle.WaitOne(1800, $false)
        if ($ok -and $tcp.Connected) {
            $tcp.EndConnect($ar)
            $tcp.Close()
            return $true
        }
        $tcp.Close()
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
        return ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($ver))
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
            $tmpDir = Join-Path $env:TEMP "WinForge\winget"
            New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
            $msixPath = Join-Path $tmpDir "Microsoft.DesktopAppInstaller.msixbundle"
            Write-WinForgeLog -Component "Winget" -Message "Downloading latest Microsoft.DesktopAppInstaller release from GitHub..."
            $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/microsoft/winget-cli/releases/latest" -UseBasicParsing -TimeoutSec 20
            $asset = $rel.assets | Where-Object { $_.name -like "*.msixbundle" } | Select-Object -First 1
            if ($asset) {
                Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $msixPath -UseBasicParsing -TimeoutSec 60
                Add-AppxPackage -Path $msixPath -ErrorAction Stop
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
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
        $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction SilentlyContinue

        $ramGb = if ($cs.TotalPhysicalMemory) { [math]::Round($cs.TotalPhysicalMemory / 1GB, 1) } else { 0 }
        $freeGb = if ($disk.FreeSpace) { [math]::Round($disk.FreeSpace / 1GB, 1) } else { 0 }
        $totalGb = if ($disk.Size) { [math]::Round($disk.Size / 1GB, 1) } else { 0 }
        $uptime = if ($os.LastBootUpTime) { (Get-Date) - $os.LastBootUpTime } else { [TimeSpan]::Zero }
        $hasBattery = [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)

        return [PSCustomObject]@{
            ComputerName  = $env:COMPUTERNAME
            OSCaption     = ($os.Caption -replace 'Microsoft ', '').Trim()
            OSBuild       = "$($os.Version) (Build $($os.BuildNumber))"
            CPUName       = ($cpu.Name -replace '\s+', ' ').Trim()
            RAMTotalGB    = $ramGb
            DiskDrive     = $env:SystemDrive
            DiskFreeGB    = $freeGb
            DiskTotalGB   = $totalGb
            UptimeText    = "{0}d {1}h {2}m" -f [int]$uptime.TotalDays, $uptime.Hours, $uptime.Minutes
            HasBattery    = $hasBattery
            IsAdmin       = Test-WinForgeAdmin
            WingetReady   = Test-WinForgeWinget
            PSVersion     = "$($PSVersionTable.PSVersion)"
            OSCulture     = [System.Globalization.CultureInfo]::CurrentUICulture.Name
        }
    } catch {
        return $null
    }
}

function Export-WinForgeConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath
    )
    try {
        $hasUi = ($sync.Form -and $sync.Controls)
        $appsOut = if ($sync.AppItems) { @($sync.AppItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Id }) } else { @($sync.SelectedAppIds) }
        $tweaksOut = if ($sync.TweakItems) { @($sync.TweakItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Id }) } else { @($sync.SelectedTweakIds) }
        $debloatOut = if ($sync.DebloatItems) { @($sync.DebloatItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.PackageId }) } else { @($sync.SelectedDebloatIds) }
        $oneDriveOut = if ($hasUi -and $sync.Controls["ChkQueueOneDrive"]) { [bool]$sync.Controls["ChkQueueOneDrive"].IsChecked } else { [bool]$sync.SelectedOneDrive }
        $dnsOut = if ($hasUi -and $sync.Controls["CmbDnsProvider"] -and $sync.Controls["CmbDnsProvider"].SelectedItem) {
            [string]$sync.Controls["CmbDnsProvider"].SelectedItem.RawKey
        } elseif ($sync.SelectedDns) {
            [string]$sync.SelectedDns
        } else {
            "__KEEP__"
        }
        $payload = [ordered]@{
            ExportedAt = (Get-Date).ToString("o")
            Locale     = $sync.CurrentLocale
            Apps       = $appsOut
            Tweaks     = $tweaksOut
            Debloat    = $debloatOut
            OneDrive   = $oneDriveOut
            Dns        = $dnsOut
        }
        $json = $payload | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($FilePath, $json, [System.Text.UTF8Encoding]::new($false))
        Write-WinForgeLog -Level "OK" -Component "Config" -Message "Exported configuration to $FilePath"
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Config" -Message "Export failed: $($_.Exception.Message)"
        return $false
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
        if ($cfg.Apps)    { foreach ($a in $cfg.Apps) { if ($a) { $null = $appSet.Add([string]$a) } } }
        if ($cfg.Tweaks)  { foreach ($t in $cfg.Tweaks) { if ($t) { $null = $twSet.Add([string]$t) } } }
        if ($cfg.Debloat) { foreach ($d in $cfg.Debloat) { if ($d) { $null = $debSet.Add([string]$d) } } }

        $sync.SelectedAppIds     = $appSet
        $sync.SelectedTweakIds   = $twSet
        $sync.SelectedDebloatIds = $debSet
        $sync.SelectedOneDrive   = [bool]($cfg.PSObject.Properties["OneDrive"] -and $cfg.OneDrive)
        $sync.SelectedDns        = if ($cfg.PSObject.Properties["Dns"] -and $cfg.Dns) { [string]$cfg.Dns } else { "__KEEP__" }

        $hasUi = ($sync.Form -and $sync.Controls)
        if ($hasUi -and $sync.Controls["ChkQueueOneDrive"] -and $cfg.PSObject.Properties["OneDrive"]) {
            $sync.Controls["ChkQueueOneDrive"].IsChecked = $sync.SelectedOneDrive
        }
        if ($hasUi -and $sync.Controls["CmbDnsProvider"] -and $sync.DnsItems -and $cfg.PSObject.Properties["Dns"]) {
            for ($di = 0; $di -lt $sync.DnsItems.Count; $di++) {
                if ($sync.DnsItems[$di].RawKey -eq $sync.SelectedDns) {
                    $sync.Controls["CmbDnsProvider"].SelectedIndex = $di
                    break
                }
            }
        }

        if ($sync.AppItems -or $sync.TweakItems -or $sync.DebloatItems) {
            $sync.UserOverrodeSelections = $true
            $sync.UserTouchedApps = $true
            if ($sync.AppItems) {
                foreach ($a in $sync.AppItems) { $a.IsSelected = $appSet.Contains($a.Id) }
                if (Get-Command Sync-WinForgeRuntimeSelection -ErrorAction SilentlyContinue) {
                    Sync-WinForgeRuntimeSelection -FromApps
                }
                Update-WinForgeAppsView
            }
            if ($sync.TweakItems) {
                foreach ($t in $sync.TweakItems) { $t.IsSelected = $twSet.Contains($t.Id) }
                Update-WinForgeTweaksView
                Sync-WinForgeDriverGuardCheckbox
            }
            if ($sync.DebloatItems) {
                foreach ($d in $sync.DebloatItems) { $d.IsSelected = $debSet.Contains($d.PackageId) }
                Update-WinForgeDebloatView
            }
        }
        if ($cfg.Locale -and $sync.configs.locales.PSObject.Properties.Name -contains $cfg.Locale) {
            $locRes = Set-WinForgeLocale -LocaleCode $cfg.Locale
            if ($hasUi -and $sync.Controls["CmbLocale"]) {
                $sync.Controls["CmbLocale"].SelectedValue = $locRes
            }
        }
        if ($hasUi -and $sync.CurrentWizardStep -eq 5 -and (Get-Command Update-WinForgeReviewSummary -ErrorAction SilentlyContinue)) {
            Update-WinForgeReviewSummary
        }
        Write-WinForgeLog -Level "OK" -Component "Config" -Message "Imported configuration from $FilePath"
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Config" -Message "Import failed: $($_.Exception.Message)"
        return $false
    }
}

# === Module: Debloat.ps1 ===
# WinForge Debloat & AI Control - Appx Removal, Provisioned Cleanup, OneDrive & Windows AI Purge

function Initialize-WinForgeAppxModule {
    <# Ensures Windows Appx cmdlets are loaded under both Windows PowerShell 5.1 and PowerShell 7+. #>
    if (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue) { return $true }
    if ($PSVersionTable.PSEdition -eq 'Core') {
        try {
            Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue -ErrorAction Stop
            return ($null -ne (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue))
        } catch { }
    }
    return $false
}

function Get-WinForgeInstalledAppxSet {
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try {
        if (Initialize-WinForgeAppxModule) {
            Get-AppxPackage -ErrorAction SilentlyContinue | ForEach-Object { $null = $set.Add($_.Name) }
            if (Test-WinForgeAdmin) {
                try {
                    if (-not (Get-Command Get-AppxProvisionedPackage -ErrorAction SilentlyContinue) -and $PSVersionTable.PSEdition -eq 'Core') {
                        Import-Module Dism -UseWindowsPowerShell -WarningAction SilentlyContinue -ErrorAction SilentlyContinue
                    }
                    Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | ForEach-Object { $null = $set.Add($_.DisplayName) }
                } catch { }
            }
        } elseif ($PSVersionTable.PSEdition -eq 'Core') {
            $names = & powershell.exe -NoProfile -NonInteractive -Command "Get-AppxPackage -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name" 2>$null
            foreach ($n in $names) { if (-not [string]::IsNullOrWhiteSpace($n)) { $null = $set.Add($n.Trim()) } }
        }
    } catch { }
    return $set
}

function Remove-WinForgeAppxPackages {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$PackageIds
    )

    if (-not $PackageIds -or $PackageIds.Count -eq 0) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "No Appx packages selected."
        return 0
    }

    $isAdmin = Test-WinForgeAdmin
    $hasNativeAppx = Initialize-WinForgeAppxModule
    $removed = 0

    foreach ($pkgId in $PackageIds) {
        try {
            Write-WinForgeLog -Component "Debloat" -Message "Removing Appx package: $pkgId"
            if (-not $hasNativeAppx -and $PSVersionTable.PSEdition -eq 'Core') {
                $safePkg = $pkgId -replace "'", "''"
                $allFlag = if ($isAdmin) { "-AllUsers" } else { "" }
                $cmdText = "Get-AppxPackage -Name '$safePkg' $allFlag -ErrorAction SilentlyContinue | Remove-AppxPackage $allFlag -ErrorAction SilentlyContinue"
                & powershell.exe -NoProfile -NonInteractive -Command $cmdText 2>$null | Out-Null
                $removed++
                continue
            }
            $userPkgs = if ($isAdmin) {
                Get-AppxPackage -Name $pkgId -AllUsers -ErrorAction SilentlyContinue
            } else {
                Get-AppxPackage -Name $pkgId -ErrorAction SilentlyContinue
            }
            foreach ($p in $userPkgs) {
                if ($isAdmin) {
                    $p | Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
                } else {
                    $p | Remove-AppxPackage -ErrorAction SilentlyContinue
                }
                $removed++
            }

            if ($isAdmin) {
                $prov = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -eq $pkgId }
                foreach ($pv in $prov) {
                    $pv | Remove-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Out-Null
                }
            }
        } catch {
            Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Could not fully remove $pkgId`: $($_.Exception.Message)"
        }
    }

    Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Debloat pass complete. Processed $($PackageIds.Count) targets ($removed package instances removed)."
    return $removed
}

function Test-WinForgeOneDrivePresent {
    <# Checks whether Microsoft OneDrive client is active/installed rather than removed/blocked by policy. #>
    try {
        $pol = Get-ItemProperty "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive" -ErrorAction SilentlyContinue
        if ($pol -and $pol.DisableFileSyncNGSC -eq 1) { return $false }
        if (Get-Process -Name "OneDrive" -ErrorAction SilentlyContinue) { return $true }
        foreach ($exe in @(
            (Join-Path $env:LOCALAPPDATA "Microsoft\OneDrive\OneDrive.exe"),
            (Join-Path $env:ProgramFiles "Microsoft OneDrive\OneDrive.exe"),
            (Join-Path ${env:ProgramFiles(x86)} "Microsoft OneDrive\OneDrive.exe")
        )) {
            if ($exe -and (Test-Path -LiteralPath $exe)) { return $true }
        }
        $hkcu = Get-ItemProperty "HKCU:\Software\Microsoft\OneDrive" -ErrorAction SilentlyContinue
        if ($hkcu -and ($hkcu.Version -or $hkcu.CurrentVersionPath -or $hkcu.UserFolder)) { return $true }
    } catch { }
    return $false
}

function Invoke-WinForgeOneDriveUninstall {
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Administrator rights required to uninstall OneDrive cleanly."
        return $false
    }

    try {
        Write-WinForgeLog -Component "Debloat" -Message "Stopping OneDrive and running uninstaller..."
        Get-Process -Name "OneDrive" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        $setup64 = Join-Path $env:SystemRoot "SysWOW64\OneDriveSetup.exe"
        $setup32 = Join-Path $env:SystemRoot "System32\OneDriveSetup.exe"
        $uninstaller = if (Test-Path $setup64) { $setup64 } elseif (Test-Path $setup32) { $setup32 } else { "" }

        if ($uninstaller) {
            Start-Process -FilePath $uninstaller -ArgumentList "/uninstall" -Wait -NoNewWindow
        }

        # Prevent OneDrive from auto-reinstalling and hide from Explorer sidebar
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive" -Name "DisableFileSyncNGSC" -Value 1 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}" -Name "System.IsPinnedToNameSpaceTree" -Value 0 -Type "DWord"

        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "OneDrive removed and disabled via policy."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "OneDrive removal failed: $($_.Exception.Message)"
        return $false
    }
}

# === Module: GpuAdvisor.ps1 ===
# WinForge GPU & Driver Advisor - Automatic Multi-GPU Detection & Best Driver Recommendation

function Convert-WinForgeNvidiaVersion {
    param([string]$WindowsDriverVersion)
    if ([string]::IsNullOrWhiteSpace($WindowsDriverVersion)) { return "" }
    $digits = ($WindowsDriverVersion -replace '[^0-9]', '')
    if ($digits.Length -ge 5) {
        $tail = $digits.Substring($digits.Length - 5)
        return "{0}.{1}" -f $tail.Substring(0, 3), $tail.Substring(3, 2)
    }
    return $WindowsDriverVersion
}

function Get-WinForgeGpuVramMB {
    <# Reads 64-bit GPU VRAM (qwMemorySize) when present, bypassing the 4 GB Win32_VideoController cap. #>
    param(
        [string]$VendorId,
        [string]$DeviceId,
        [string]$AdapterName,
        $FallbackBytes = 0
    )

    try {
        $classRoot = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}"
        if (Test-Path -LiteralPath $classRoot) {
            foreach ($sub in (Get-ChildItem -LiteralPath $classRoot -ErrorAction SilentlyContinue)) {
                if ($sub.PSChildName -notmatch '^\d{4}$') { continue }
                $props = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
                if (-not $props) { continue }
                $matchDev = ($VendorId -and $DeviceId -and ([string]$props.MatchingDeviceId -match "VEN_$VendorId.*DEV_$DeviceId"))
                $matchName = ($AdapterName -and ([string]$props.DriverDesc -eq $AdapterName))
                if (-not ($matchDev -or $matchName)) { continue }

                $qw = $props.'HardwareInformation.qwMemorySize'
                if ($null -ne $qw) {
                    $bytes = [uint64]0
                    if ($qw -is [byte[]] -and $qw.Length -ge 8) {
                        $bytes = [BitConverter]::ToUInt64($qw, 0)
                    } elseif ($qw -is [byte[]] -and $qw.Length -eq 4) {
                        $bytes = [uint64][BitConverter]::ToUInt32($qw, 0)
                    } else {
                        $bytes = [uint64]$qw
                    }
                    if ($bytes -gt 0) {
                        return [math]::Round($bytes / 1MB, 0)
                    }
                }
            }
        }
    } catch { }

    if ($FallbackBytes -and [uint64]$FallbackBytes -gt 0) {
        return [math]::Round([uint64]$FallbackBytes / 1MB, 0)
    }
    return 0
}

function Get-WinForgeWindowsUpdateGpuOffers {
    param([int]$TimeoutSeconds = 8)
    $offers = @()
    try {
        $session = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        $searcher.Online = $true
        $job = $searcher.BeginSearch("IsInstalled=0 and Type='Driver'", $null, $null)
        $waited = 0
        while (-not $job.IsCompleted -and $waited -lt ($TimeoutSeconds * 10)) {
            Start-Sleep -Milliseconds 100
            $waited++
        }
        if ($job.IsCompleted) {
            $res = $searcher.EndSearch($job)
            foreach ($u in $res.Updates) {
                $title = [string]$u.Title
                if ($title -match 'NVIDIA|AMD|Radeon|Intel.*Graphics|Display|Video|Arc|Iris|GeForce') {
                    $offers += $title
                }
            }
        }
    } catch { }
    return $offers
}

function Get-WinForgeOnlineNvidiaLatest {
    try {
        $url = "https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&osID=57&languageCode=1033&isWHQL=1&sort1=0&numberOfResults=2"
        $resp = Invoke-RestMethod -Uri $url -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop
        if ($resp -and $resp.IDS -and $resp.IDS.Count -gt 0) {
            $d = $resp.IDS[0].downloadInfo
            return [PSCustomObject]@{
                Version = [string]$d.Version
            }
        }
    } catch { }
    return $null
}

function Get-WinForgeGpuDiagnostics {
    param([switch]$CheckWindowsUpdate)

    $gpus = @()
    $controllers = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue
    $pnpDrivers = Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='DISPLAY'" -ErrorAction SilentlyContinue

    $wuDrivers = @()
    if ($CheckWindowsUpdate) {
        $wuDrivers = @(Get-WinForgeWindowsUpdateGpuOffers -TimeoutSeconds 6)
    }

    $nvLatest = $null
    $vendorsSeen = @{}

    foreach ($ctrl in $controllers) {
        $pnpId = [string]$ctrl.PNPDeviceID
        $name = [string]$ctrl.Name
        $rawVer = [string]$ctrl.DriverVersion
        $driverDate = $ctrl.DriverDate

        $venId = ""
        $devId = ""
        if ($pnpId -match 'VEN_([0-9A-Fa-f]{4})') { $venId = $Matches[1].ToUpperInvariant() }
        if ($pnpId -match 'DEV_([0-9A-Fa-f]{4})') { $devId = $Matches[1].ToUpperInvariant() }

        $matchedPnp = $pnpDrivers | Where-Object { $_.DeviceID -eq $pnpId } | Select-Object -First 1
        $infName = if ($matchedPnp) { [string]$matchedPnp.InfName } else { "" }
        $signer = if ($matchedPnp) { [string]$matchedPnp.Signer } else { "" }

        $ageDays = -1
        $dateText = "Unknown"
        if ($driverDate) {
            $ageDays = [int]((Get-Date) - $driverDate).TotalDays
            $dateText = $driverDate.ToString("yyyy-MM-dd")
        }

        $vramMB = Get-WinForgeGpuVramMB -VendorId $venId -DeviceId $devId -AdapterName $name -FallbackBytes $ctrl.AdapterRAM

        $vendorName = "Display"
        $friendlyVer = $rawVer
        $statusKey = "StatusGpuOk"
        $recKey = "GpuRecIntelArc"
        $recArgs = @($rawVer, $dateText)
        $portalUrl = ""
        $primaryTool = "TechPowerUp.GPU-Z"

        switch ($venId) {
            "10DE" {
                $vendorName = "NVIDIA"
                $friendlyVer = Convert-WinForgeNvidiaVersion -WindowsDriverVersion $rawVer
                $portalUrl = "https://www.nvidia.com/Download/index.aspx"
                $primaryTool = "TechPowerUp.NVCleanstall"
                if (-not $vendorsSeen["10DE"]) {
                    $vendorsSeen["10DE"] = $true
                    $nvLatest = Get-WinForgeOnlineNvidiaLatest
                }
                $recKey = "GpuRecNvidia"
                $verDisplay = if ($nvLatest -and $nvLatest.Version) { "$friendlyVer (Latest: $($nvLatest.Version))" } else { $friendlyVer }
                $recArgs = @($verDisplay, $dateText)
                if (($nvLatest -and $nvLatest.Version -and $friendlyVer -ne $nvLatest.Version) -or $ageDays -gt 120 -or $ageDays -lt 0) {
                    $statusKey = "StatusGpuUpdate"
                }
            }
            "1002" {
                $vendorName = "AMD Radeon"
                $portalUrl = "https://www.amd.com/en/support/download/drivers.html"
                $primaryTool = "TechPowerUp.GPU-Z"
                $recKey = "GpuRecAmd"
                $recArgs = @($rawVer, $dateText)
                if ($ageDays -gt 120 -or $signer -match 'Microsoft Windows Hardware Compatibility') {
                    $statusKey = "StatusGpuUpdate"
                }
            }
            "8086" {
                $vendorName = "Intel Graphics"
                $primaryTool = "Intel.IntelDriverAndSupportAssistant"
                $isLegacyUhd = ($name -match 'UHD|HD Graphics' -and $name -notmatch 'Arc|Iris Xe') -or ($devId -match '^(19|59|3E|9B|8A|4E)')
                if ($isLegacyUhd) {
                    $portalUrl = "https://www.intel.com/content/www/us/en/download/776137/intel-7th-10th-gen-processor-graphics-windows.html"
                    $recKey = "GpuRecIntelLegacy"
                } else {
                    $portalUrl = "https://www.intel.com/content/www/us/en/download/785597/intel-arc-iris-xe-graphics-windows.html"
                    $recKey = "GpuRecIntelArc"
                }
                $recArgs = @($rawVer, $dateText)
                if ($ageDays -gt 180 -or $ageDays -lt 0) {
                    $statusKey = "StatusGpuUpdate"
                }
            }
            default {
                if ($name -match 'Microsoft Basic Display') {
                    $vendorName = "Microsoft Basic Display"
                    $statusKey = "StatusGpuMissing"
                    $portalUrl = "https://www.catalog.update.microsoft.com/"
                    $recKey = "GpuRecBasic"
                } else {
                    $portalUrl = "https://www.catalog.update.microsoft.com/"
                    $recKey = "GpuRecIntelArc"
                }
            }
        }

        $wuKey = "GpuWuNotChecked"
        $wuArgs = @()
        if ($CheckWindowsUpdate) {
            if ($wuDrivers.Count -gt 0) {
                $wuKey = "GpuWuFound"
                $wuArgs = @(($wuDrivers -join "; "))
            } else {
                $wuKey = "GpuWuNone"
            }
        }

        $recFallback = switch ($recKey) {
            "GpuRecNvidia"      { "NVIDIA branch $($recArgs[0]) ($($recArgs[1])). Prefer WHQL Game Ready or Studio via NVCleanstall / official portal." }
            "GpuRecAmd"         { "AMD Radeon ($($recArgs[0]), $($recArgs[1])). Prefer direct AMD Adrenalin WHQL installer." }
            "GpuRecIntelLegacy" { "Intel 7th-10th Gen UHD ($($recArgs[0]), $($recArgs[1])). Prefer Intel 7th-10th Gen WHQL or Intel DSA." }
            "GpuRecBasic"       { "CRITICAL: Microsoft Basic Display Adapter active. Install vendor GPU driver." }
            default             { "Intel Arc / Iris Xe ($($recArgs[0]), $($recArgs[1])). Install unified Intel Arc & Iris Xe WHQL driver." }
        }

        $gpus += [PSCustomObject]@{
            Name              = $name
            VendorName        = $vendorName
            VendorId          = $venId
            DeviceId          = $devId
            DriverVersion     = $rawVer
            FriendlyVersion   = $friendlyVer
            DriverDate        = $dateText
            DriverAgeDays     = $ageDays
            InfName           = $infName
            VRAMMB            = $vramMB
            StatusKey         = $statusKey
            RecKey            = $recKey
            RecArgs           = $recArgs
            Recommendation    = $recFallback
            WuKey             = $wuKey
            WuArgs            = $wuArgs
            PortalUrl         = $portalUrl
            PrimaryTool       = $primaryTool
        }
    }

    return $gpus
}

# === Module: Localization.ps1 ===
# WinForge Localization Engine - 50 Languages with Automatic OS Culture Detection

function Get-WinForgeAvailableLocales {
    $list = @()
    if (-not $sync.configs.locales) { return $list }
    foreach ($prop in $sync.configs.locales.PSObject.Properties) {
        $meta = $prop.Value._meta
        $list += [PSCustomObject]@{
            Code        = $prop.Name
            NativeName  = if ($meta.NativeName) { $meta.NativeName } else { $prop.Name }
            EnglishName = if ($meta.EnglishName) { $meta.EnglishName } else { $prop.Name }
            Display     = if ($meta.NativeName) { $meta.NativeName } else { $prop.Name }
        }
    }
    return ($list | Sort-Object EnglishName)
}

function Resolve-WinForgeLocale {
    param([string]$RequestedLocale = "")

    $available = @()
    if ($sync.configs.locales) {
        $available = @($sync.configs.locales.PSObject.Properties.Name)
    }
    if ($available.Count -eq 0) { return "en-US" }

    $candidates = @()
    if (-not [string]::IsNullOrWhiteSpace($RequestedLocale)) {
        $candidates += $RequestedLocale.Trim()
    }

    try {
        $uiCulture = [System.Globalization.CultureInfo]::CurrentUICulture
        if ($uiCulture) {
            $candidates += $uiCulture.Name
            if ($uiCulture.Parent -and $uiCulture.Parent.Name) {
                $candidates += $uiCulture.Parent.Name
            }
            $candidates += $uiCulture.TwoLetterISOLanguageName
        }
        $sysCulture = [System.Globalization.CultureInfo]::InstalledUICulture
        if ($sysCulture) {
            $candidates += $sysCulture.Name
            $candidates += $sysCulture.TwoLetterISOLanguageName
        }
    } catch { }

    $aliasMap = @{
        "tr" = "tr-TR"; "en" = "en-US"; "de" = "de-DE"; "fr" = "fr-FR"; "es" = "es-ES";
        "it" = "it-IT"; "pt" = "pt-BR"; "ru" = "ru-RU"; "uk" = "uk-UA"; "pl" = "pl-PL";
        "nl" = "nl-NL"; "ja" = "ja-JP"; "ko" = "ko-KR"; "zh-Hans" = "zh-CN"; "zh-SG" = "zh-CN";
        "zh-Hant" = "zh-TW"; "zh-HK" = "zh-TW"; "zh" = "zh-CN"; "ar" = "ar-SA"; "hi" = "hi-IN";
        "id" = "id-ID"; "vi" = "vi-VN"; "th" = "th-TH"; "sv" = "sv-SE"; "nb" = "nb-NO";
        "nn" = "nb-NO"; "no" = "nb-NO"; "da" = "da-DK"; "fi" = "fi-FI"; "cs" = "cs-CZ";
        "sk" = "sk-SK"; "hu" = "hu-HU"; "ro" = "ro-RO"; "bg" = "bg-BG"; "el" = "el-GR";
        "he" = "he-IL"; "iw" = "he-IL"; "fa" = "fa-IR"; "ms" = "ms-MY"; "tl" = "tl-PH";
        "fil" = "tl-PH"; "bn" = "bn-BD"; "ur" = "ur-PK"; "az" = "az-Latn-AZ"; "kk" = "kk-KZ";
        "uz" = "uz-Latn-UZ"; "sr" = "sr-Latn-RS"; "hr" = "hr-HR"; "sl" = "sl-SI"; "lt" = "lt-LT";
        "lv" = "lv-LV"; "et" = "et-EE"; "ca" = "ca-ES"; "eu" = "eu-ES"; "gl" = "gl-ES"; "af" = "af-ZA"
    }

    foreach ($cand in $candidates) {
        if ([string]::IsNullOrWhiteSpace($cand)) { continue }
        $exact = $available | Where-Object { $_ -ieq $cand } | Select-Object -First 1
        if ($exact) { return $exact }

        if ($aliasMap.ContainsKey($cand)) {
            $mapped = $aliasMap[$cand]
            if ($available -contains $mapped) { return $mapped }
        }
        $prefix = ($cand -split '-')[0]
        if ($aliasMap.ContainsKey($prefix)) {
            $mapped2 = $aliasMap[$prefix]
            if ($available -contains $mapped2) { return $mapped2 }
        }
        $starts = $available | Where-Object { $_ -like "$prefix-*" } | Select-Object -First 1
        if ($starts) { return $starts }
    }

    return "en-US"
}

function Get-WinForgeText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Key,
        [string]$LocaleCode = "",
        [object[]]$FormatArgs = @()
    )

    $code = if ($LocaleCode) { $LocaleCode } elseif ($sync.CurrentLocale) { $sync.CurrentLocale } else { "en-US" }
    $locales = $sync.configs.locales
    if (-not $locales) { return $Key }

    $val = ""
    $pack = $locales.PSObject.Properties[$code].Value
    if ($pack -and $pack.PSObject.Properties[$Key]) {
        $val = [string]$pack.PSObject.Properties[$Key].Value
    }
    if ([string]::IsNullOrWhiteSpace($val)) {
        $fallback = $locales.PSObject.Properties["en-US"].Value
        if ($fallback -and $fallback.PSObject.Properties[$Key]) {
            $val = [string]$fallback.PSObject.Properties[$Key].Value
        } else {
            $val = $Key
        }
    }

    if ($null -ne $FormatArgs -and $FormatArgs.Count -gt 0) {
        try { return ($val -f $FormatArgs) } catch { return $val }
    }
    return $val
}

function Get-WinForgeCategoryText {
    param(
        [string]$RawCategory,
        [string]$LocaleCode
    )

    if ([string]::IsNullOrWhiteSpace($RawCategory)) { return $RawCategory }

    $catMap = @{
        "Ads"                        = "Cat_Ads"
        "AI"                         = "Cat_AI"
        "Appearance"                 = "Cat_Appearance"
        "Edge"                       = "Cat_Edge"
        "Explorer"                   = "Cat_Explorer"
        "Gaming"                     = "Cat_Gaming"
        "Performance"                = "Cat_Performance"
        "Privacy"                    = "Cat_Privacy"
        "System"                     = "Cat_System"
        "Taskbar"                    = "Cat_Taskbar"
        "Updates"                    = "Cat_Updates"
        "Built-in & Sponsored Apps"  = "Cat_BuiltInSponsored"
        "Microsoft Apps"             = "Cat_MicrosoftApps"
        "Bing & Web Services"        = "Cat_BingWeb"
        "Xbox & Gaming"              = "Cat_XboxGaming"
        "Utilities & Productivity"   = "Cat_UtilitiesProd"
        "AI & Assistants"            = "Cat_AI_Assistants"
        "Browsers"                   = "Cat_Browsers"
        "Utilities"                  = "Cat_Utilities"
        "Development"                = "Cat_Development"
        "Document"                   = "Cat_Document"
        "Multimedia Tools"           = "Cat_MultimediaTools"
        "Games"                      = "Cat_Games"
        "Communications"             = "Cat_Communications"
        "Pro Tools"                  = "Cat_ProTools"
        "Microsoft Tools"            = "Cat_MicrosoftTools"
        "Developer Tools"            = "Cat_DeveloperTools"
        "Microsoft Ecosystem"        = "Cat_MicrosoftEcosystem"
    }

    if ($catMap.ContainsKey($RawCategory)) {
        $locKey = $catMap[$RawCategory]
        $resolved = Get-WinForgeText -Key $locKey -LocaleCode $LocaleCode
        if ($resolved -and $resolved -ne $locKey) {
            return $resolved
        }
    }
    return $RawCategory
}

function Set-WinForgeLocale {
    param([Parameter(Mandatory = $true)][string]$LocaleCode)

    $resolved = Resolve-WinForgeLocale -RequestedLocale $LocaleCode
    $sync.CurrentLocale = $resolved

    if (-not $sync.Form) { return $resolved }

    $applyUi = {
        $visited = New-Object 'System.Collections.Generic.HashSet[int]'
        $queue = New-Object System.Collections.Queue
        $queue.Enqueue($sync.Form)
        while ($queue.Count -gt 0) {
            $node = $queue.Dequeue()
            if ($null -eq $node) { continue }
            $hash = [System.Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($node)
            if (-not $visited.Add($hash)) { continue }

            if ($node -is [System.Windows.FrameworkElement] -and $node.Tag -is [string]) {
                if ($node.Tag.StartsWith("loc:")) {
                    $locKey = $node.Tag.Substring(4)
                    $text = Get-WinForgeText -Key $locKey -LocaleCode $resolved
                    if ($node -is [System.Windows.Controls.ContentControl]) {
                        $node.Content = $text
                    } elseif ($node -is [System.Windows.Controls.TextBlock]) {
                        $node.Text = $text
                    }
                } elseif ($node.Tag.StartsWith("tip:")) {
                    $tipKey = $node.Tag.Substring(4)
                    $node.ToolTip = Get-WinForgeText -Key $tipKey -LocaleCode $resolved
                }
            }

            if ($node -is [System.Windows.DependencyObject]) {
                foreach ($child in [System.Windows.LogicalTreeHelper]::GetChildren($node)) {
                    if ($child -is [System.Windows.DependencyObject]) { $queue.Enqueue($child) }
                }
                if ($node -is [System.Windows.Media.Visual] -or $node -is [System.Windows.Media.Media3D.Visual3D]) {
                    $vc = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($node)
                    for ($i = 0; $i -lt $vc; $i++) {
                        $vchild = [System.Windows.Media.VisualTreeHelper]::GetChild($node, $i)
                        if ($vchild -is [System.Windows.DependencyObject]) { $queue.Enqueue($vchild) }
                    }
                }
            }
        }

        $rtlCultures = @("ar-SA", "he-IL", "fa-IR", "ur-PK")
        if ($rtlCultures -contains $resolved) {
            $sync.Form.FlowDirection = [System.Windows.FlowDirection]::RightToLeft
        } else {
            $sync.Form.FlowDirection = [System.Windows.FlowDirection]::LeftToRight
        }

        if ($sync.RefreshLocalizedLists) {
            & $sync.RefreshLocalizedLists
        }
    }

    if ($sync.Form.Dispatcher.CheckAccess()) {
        & $applyUi
    } else {
        $sync.Form.Dispatcher.Invoke([Action]$applyUi)
    }

    return $resolved
}

# === Module: Tweaks.ps1 ===
# WinForge Tweaks & DNS Engine - Live Registry Scanner, Reversible Apply/Revert, DNS Switcher

function Initialize-WinForgeRegistryHive {
    <# Mounts HKCR: PSDrive when registry rules target HKEY_CLASSES_ROOT. #>
    param([string]$Path)
    if ($Path -like 'HKCR:*' -and -not (Test-Path -LiteralPath 'HKCR:\')) {
        $null = New-PSDrive -Name 'HKCR' -PSProvider Registry -Root 'HKEY_CLASSES_ROOT' -Scope Global -ErrorAction SilentlyContinue
    }
}

function Get-WinForgeHideTokens {
    param([string]$RawText)
    if ($RawText -match '^hide:(.+)$') {
        return @($Matches[1] -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim().ToLowerInvariant() })
    }
    return @()
}

function Convert-WinForgeRegValue {
    param(
        [string]$ValueText,
        [string]$ValueType
    )

    $t = if ($ValueType) { $ValueType.ToLowerInvariant() } else { "dword" }
    switch ($t) {
        "dword" {
            if ($ValueText -match '^0x([0-9A-Fa-f]+)$') {
                return [BitConverter]::ToInt32([BitConverter]::GetBytes([Convert]::ToUInt32($Matches[1], 16)), 0)
            }
            $u32 = [uint32]0
            if ([uint32]::TryParse($ValueText, [ref]$u32)) {
                return [BitConverter]::ToInt32([BitConverter]::GetBytes($u32), 0)
            }
            return [int]$ValueText
        }
        "qword" {
            if ($ValueText -match '^0x([0-9A-Fa-f]+)$') {
                return [long][Convert]::ToInt64($Matches[1], 16)
            }
            return [long]$ValueText
        }
        "binary" {
            $parts = ($ValueText -split '[\s,]+') | Where-Object { $_ -ne "" }
            $bytes = New-Object byte[] $parts.Count
            for ($i = 0; $i -lt $parts.Count; $i++) {
                $bytes[$i] = [Convert]::ToByte($parts[$i], 16)
            }
            return ,$bytes
        }
        default {
            return [string]$ValueText
        }
    }
}

function Get-WinForgePsRegType {
    param([string]$ValueType)
    $t = if ($ValueType) { $ValueType.ToLowerInvariant() } else { "dword" }
    switch ($t) {
        "dword"        { return "DWord" }
        "qword"        { return "QWord" }
        "string"       { return "String" }
        "expandstring" { return "ExpandString" }
        "binary"       { return "Binary" }
        default        { return "DWord" }
    }
}

function Test-WinForgeTweakState {
    param([Parameter(Mandatory = $true)]$Tweak)

    if (-not $Tweak.Registry -or $Tweak.Registry.Count -eq 0) {
        return "Custom"
    }

    $allMatch = $true
    foreach ($r in $Tweak.Registry) {
        $path = [string]$r.Path
        $name = [string]$r.Name
        $applyRaw = [string]$r.ApplyValue
        if (-not $path) {
            $allMatch = $false
            break
        }
        Initialize-WinForgeRegistryHive -Path $path
        $exists = Test-Path -LiteralPath $path
        if ($applyRaw -eq "<delete>") {
            if ($exists) { $allMatch = $false; break }
            continue
        }
        if ($applyRaw -eq "<deletevalue>" -or $applyRaw -eq "<RemoveEntry>") {
            if (-not $exists) { continue }
            try {
                $item = Get-ItemProperty -LiteralPath $path -ErrorAction Stop
                $propName = if ($name -eq "(Default)") { "(default)" } else { $name }
                if ($item.PSObject.Properties[$propName]) { $allMatch = $false; break }
                continue
            } catch {
                continue
            }
        }
        if (-not $exists) {
            $allMatch = $false
            break
        }
        try {
            $item = Get-ItemProperty -LiteralPath $path -ErrorAction Stop
            $propName = if ($name -eq "(Default)") { "(default)" } else { $name }
            $prop = $item.PSObject.Properties[$propName]
            if (-not $prop) {
                $allMatch = $false
                break
            }
            $expected = Convert-WinForgeRegValue -ValueText $applyRaw -ValueType ([string]$r.Type)
            $actual = $prop.Value
            if ($name -eq "SettingsPageVisibility" -and $applyRaw -match '^hide:') {
                $reqTokens = Get-WinForgeHideTokens -RawText $applyRaw
                $curTokens = Get-WinForgeHideTokens -RawText "$actual"
                foreach ($tk in $reqTokens) {
                    if ($curTokens -notcontains $tk) { $allMatch = $false; break }
                }
                if (-not $allMatch) { break }
            } elseif ($expected -is [byte[]]) {
                if (-not ($actual -is [byte[]]) -or ([BitConverter]::ToString($actual) -ne [BitConverter]::ToString($expected))) {
                    $allMatch = $false
                    break
                }
            } else {
                if ("$actual" -ne "$expected") {
                    $allMatch = $false
                    break
                }
            }
        } catch {
            $allMatch = $false
            break
        }
    }

    if ($allMatch) { return "Applied" }
    return "Default"
}

function Invoke-WinForgeTweak {
    param(
        [Parameter(Mandatory = $true)]$Tweak,
        [ValidateSet("Apply", "Revert")]
        [string]$Action = "Apply"
    )

    $isAdmin = Test-WinForgeAdmin
    $needsAdmin = $false
    if ($Tweak.Registry) {
        foreach ($r in $Tweak.Registry) {
            if ($r.Path -match '^HKLM:|^HKCR:|\\Policies\\') { $needsAdmin = $true; break }
        }
    }
    $scriptCheckList = if ($Action -eq "Apply") { $Tweak.ApplyScript } else { $Tweak.UndoScript }
    if (-not $needsAdmin -and $scriptCheckList) {
        $joined = ($scriptCheckList -join "`n")
        if ($joined -match 'Set-MpPreference|Set-Service|Disable-WindowsOptionalFeature|Disable-NetAdapterBinding|powercfg|\x27Machine\x27|Remove-AppxPackage\s+-AllUsers|\bsc(?:\.exe)?\s+(?:config|stop|delete)|\bbcdedit(?:\.exe)?\b|\bschtasks(?:\.exe)?\b|\breg(?:\.exe)?\s+(?:add|delete)\s+HK(?:LM|CR)|\bDISM(?:\.exe)?\b') {
            $needsAdmin = $true
        }
    }

    if ($needsAdmin -and -not $isAdmin) {
        Write-WinForgeLog -Level "WARN" -Component "Tweaks" -Message "Skipped '$($Tweak.Title)' (Administrator rights required)."
        return $false
    }

    try {
        if ($Tweak.Registry) {
            foreach ($r in $Tweak.Registry) {
                $path = [string]$r.Path
                $name = [string]$r.Name
                $targetRaw = if ($Action -eq "Apply") { [string]$r.ApplyValue } else { [string]$r.DefaultValue }

                if ([string]::IsNullOrWhiteSpace($path) -or [string]::IsNullOrWhiteSpace($name)) { continue }
                Initialize-WinForgeRegistryHive -Path $path

                if ($name -eq "SettingsPageVisibility") {
                    $ownTokens = Get-WinForgeHideTokens -RawText ([string]$r.ApplyValue)
                    $curRaw = if (Test-Path -LiteralPath $path) { (Get-ItemProperty -LiteralPath $path -Name $name -ErrorAction SilentlyContinue).$name } else { "" }
                    $curList = New-Object System.Collections.Generic.List[string]
                    foreach ($ct in (Get-WinForgeHideTokens -RawText "$curRaw")) { if (-not $curList.Contains($ct)) { $curList.Add($ct) } }
                    if ($Action -eq "Apply") {
                        foreach ($ot in $ownTokens) { if (-not $curList.Contains($ot)) { $curList.Add($ot) } }
                        Set-WinForgeRegistryValue -Path $path -Name $name -Value ("hide:" + ($curList -join ';')) -Type "String"
                    } else {
                        $rem = @($curList | Where-Object { $ownTokens -notcontains $_ })
                        if ($rem.Count -gt 0) {
                            Set-WinForgeRegistryValue -Path $path -Name $name -Value ("hide:" + ($rem -join ';')) -Type "String"
                        } elseif (Test-Path -LiteralPath $path) {
                            Remove-ItemProperty -LiteralPath $path -Name $name -Force -ErrorAction SilentlyContinue
                        }
                    }
                    continue
                }

                if ($targetRaw -eq "<delete>") {
                    if (Test-Path -LiteralPath $path) {
                        Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
                    }
                    continue
                }
                if ($targetRaw -eq "<deletevalue>" -or $targetRaw -eq "<RemoveEntry>") {
                    if (Test-Path -LiteralPath $path) {
                        Remove-ItemProperty -LiteralPath $path -Name $name -Force -ErrorAction SilentlyContinue
                    }
                    continue
                }

                $typedVal = Convert-WinForgeRegValue -ValueText $targetRaw -ValueType ([string]$r.Type)
                $regType = Get-WinForgePsRegType -ValueType ([string]$r.Type)
                Set-WinForgeRegistryValue -Path $path -Name $name -Value $typedVal -Type $regType
            }
        }

        $scripts = if ($Action -eq "Apply") { $Tweak.ApplyScript } else { $Tweak.UndoScript }
        if ($scripts) {
            foreach ($code in $scripts) {
                if (-not [string]::IsNullOrWhiteSpace($code)) {
                    $sb = [scriptblock]::Create($code)
                    & $sb
                }
            }
        }

        Write-WinForgeLog -Level "OK" -Component "Tweaks" -Message "$Action succeeded: $($Tweak.Title)"
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Tweaks" -Message "$Action failed for '$($Tweak.Title)': $($_.Exception.Message)"
        return $false
    }
}

function Invoke-WinForgePhysicalAdaptersDns {
    <# Applies a named DNS profile or resets active physical network adapters back to DHCP. #>
    param(
        [string]$ProviderName = "",
        [switch]$Reset
    )

    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "DNS" -Message "Administrator rights required to modify network adapter DNS."
        return $false
    }

    $dnsCfg = $null
    if (-not $Reset) {
        $dnsCfg = $sync.configs.dns.PSObject.Properties[$ProviderName].Value
        if (-not $dnsCfg) {
            Write-WinForgeLog -Level "ERROR" -Component "DNS" -Message "Unknown DNS provider: $ProviderName"
            return $false
        }
    }

    try {
        $adapters = Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq "Up" -and -not $_.Virtual }
        if (-not $adapters) {
            Write-WinForgeLog -Level "WARN" -Component "DNS" -Message "No active physical network adapters found."
            return $false
        }
        foreach ($ad in $adapters) {
            if ($Reset) {
                Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ResetServerAddresses -ErrorAction SilentlyContinue
                Write-WinForgeLog -Level "OK" -Component "DNS" -Message "Reset DNS to DHCP on '$($ad.Name)'."
            } else {
                $addrs4 = @($dnsCfg.Primary, $dnsCfg.Secondary) | Where-Object { $_ }
                $addrs6 = @($dnsCfg.Primary6, $dnsCfg.Secondary6) | Where-Object { $_ }
                $appliedAddrs = @($addrs4) + @($addrs6)
                if ($appliedAddrs.Count -gt 0) {
                    $dnsApplied = $false
                    try {
                        Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ServerAddresses $appliedAddrs -ErrorAction Stop
                        $dnsApplied = $true
                    } catch {
                        # Fallback to IPv4-only when IPv6 is disabled on the adapter
                        if ($addrs4.Count -gt 0) {
                            try {
                                Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ServerAddresses $addrs4 -ErrorAction Stop
                                $appliedAddrs = @($addrs4)
                                $dnsApplied = $true
                            } catch { }
                        }
                    }
                    if ($dnsApplied -and $dnsCfg.DohTemplate -and (Get-Command Add-DnsClientDohServerAddress -ErrorAction SilentlyContinue)) {
                        foreach ($dAddr in $appliedAddrs) {
                            try {
                                $existingDoh = Get-DnsClientDohServerAddress -ServerAddress $dAddr -ErrorAction SilentlyContinue
                                if ($existingDoh) {
                                    Set-DnsClientDohServerAddress -ServerAddress $dAddr -DohTemplate $dnsCfg.DohTemplate -AllowFallbackToUdp $true -AutoUpgrade $true -ErrorAction SilentlyContinue | Out-Null
                                } else {
                                    Add-DnsClientDohServerAddress -ServerAddress $dAddr -DohTemplate $dnsCfg.DohTemplate -AllowFallbackToUdp $true -AutoUpgrade $true -ErrorAction SilentlyContinue | Out-Null
                                }
                            } catch { }
                        }
                    }
                }
                Write-WinForgeLog -Level "OK" -Component "DNS" -Message "Applied $ProviderName DNS ($($addrs4 -join ', ')) on '$($ad.Name)'."
            }
        }
        Clear-DnsClientCache -ErrorAction SilentlyContinue
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "DNS" -Message "DNS operation failed: $($_.Exception.Message)"
        return $false
    }
}

function Send-WinForgeShellSettingChange {
    try {
        if (-not ('WinForge.ShellNotify' -as [type])) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace WinForge {
    public static class ShellNotify {
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, IntPtr wParam, string lParam, uint flags, uint timeout, out IntPtr result);
    }
}
"@ -ErrorAction SilentlyContinue
        }
        $res = [IntPtr]::Zero
        $null = [WinForge.ShellNotify]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [IntPtr]::Zero, "ImmersiveColorSet", 2, 100, [ref]$res)
    } catch { }
}

function Restart-WinForgeExplorer {
    try {
        Write-WinForgeLog -Component "Shell" -Message "Restarting Windows Explorer..."
        Get-Process -Name "explorer" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 500
        if (-not (Get-Process -Name "explorer" -ErrorAction SilentlyContinue)) {
            Start-Process "explorer.exe"
        }
        Write-WinForgeLog -Level "OK" -Component "Shell" -Message "Explorer restarted."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Shell" -Message "Failed to restart Explorer: $($_.Exception.Message)"
        return $false
    }
}

# === Module: UI.Apps.ps1 ===
# WinForge App Installer UI Module - Semantic App Icons, Filtering, Selection & Catalog View

function Get-WinForgeAppVisual {
    <# Maps each app ID and category to a semantic Segoe MDL2 glyph and brand-accented icon badge. #>
    param(
        [Parameter(Mandatory = $true)][string]$AppId,
        [Parameter(Mandatory = $true)][string]$Category
    )

    $palettes = @{
        "blue"   = @{ Bg = "#172536"; Border = "#284B73"; Fg = "#60A5FA" }
        "cyan"   = @{ Bg = "#142933"; Border = "#24546B"; Fg = "#4CC2FF" }
        "violet" = @{ Bg = "#221C35"; Border = "#483978"; Fg = "#A78BFA" }
        "green"  = @{ Bg = "#15291E"; Border = "#26593C"; Fg = "#4ADE80" }
        "amber"  = @{ Bg = "#2B2114"; Border = "#6E4B18"; Fg = "#FBBF24" }
        "rose"   = @{ Bg = "#2D1922"; Border = "#6E2B46"; Fg = "#FB7185" }
        "slate"  = @{ Bg = "#23232A"; Border = "#3D3D4A"; Fg = "#D4D4D8" }
    }

    $appRules = @{
        "firefox"              = @{ Code = 0xE774; Pal = "amber" }
        "brave"                = @{ Code = 0xE774; Pal = "rose" }
        "chrome"               = @{ Code = 0xE774; Pal = "amber" }
        "edge"                 = @{ Code = 0xE774; Pal = "cyan" }
        "librewolf"            = @{ Code = 0xE774; Pal = "blue" }
        "vivaldi"              = @{ Code = 0xE774; Pal = "rose" }
        "ZenBrowser"           = @{ Code = 0xE774; Pal = "violet" }
        "whatsapp"             = @{ Code = 0xE8BD; Pal = "green" }
        "thunderbird"          = @{ Code = 0xE715; Pal = "blue" }
        "zoom"                 = @{ Code = 0xE714; Pal = "blue" }
        "discord"              = @{ Code = 0xE8BD; Pal = "violet" }
        "slack"                = @{ Code = 0xE8BD; Pal = "amber" }
        "telegram"             = @{ Code = 0xE8BD; Pal = "cyan" }
        "fxsound"              = @{ Code = 0xE767; Pal = "violet" }
        "audacity"             = @{ Code = 0xE767; Pal = "blue" }
        "eartrumpet"           = @{ Code = 0xE767; Pal = "cyan" }
        "vlc"                  = @{ Code = 0xE714; Pal = "amber" }
        "obs"                  = @{ Code = 0xE714; Pal = "slate" }
        "kdenlive"             = @{ Code = 0xE714; Pal = "blue" }
        "ffmpeg"               = @{ Code = 0xE756; Pal = "green" }
        "ytdlp"                = @{ Code = 0xE896; Pal = "rose" }
        "handbrake"            = @{ Code = 0xE714; Pal = "amber" }
        "klite"                = @{ Code = 0xE714; Pal = "cyan" }
        "blender"              = @{ Code = 0xEB9F; Pal = "amber" }
        "gimp"                 = @{ Code = 0xEB9F; Pal = "violet" }
        "Paintdotnet"          = @{ Code = 0xEB9F; Pal = "blue" }
        "imageglass"           = @{ Code = 0xEB9F; Pal = "cyan" }
        "sharex"               = @{ Code = 0xEB9F; Pal = "slate" }
        "greenshot"            = @{ Code = 0xEB9F; Pal = "green" }
        "terminal"             = @{ Code = 0xE756; Pal = "slate" }
        "powershell"           = @{ Code = 0xE756; Pal = "blue" }
        "git"                  = @{ Code = 0xE943; Pal = "rose" }
        "githubcli"            = @{ Code = 0xE756; Pal = "slate" }
        "githubdesktop"        = @{ Code = 0xE943; Pal = "violet" }
        "uv"                   = @{ Code = 0xE756; Pal = "violet" }
        "dockerdesktop"        = @{ Code = 0xE968; Pal = "blue" }
        "bitwarden"            = @{ Code = 0xE72E; Pal = "blue" }
        "1password"            = @{ Code = 0xE72E; Pal = "cyan" }
        "keepassxc"            = @{ Code = 0xE72E; Pal = "green" }
        "7zip"                 = @{ Code = 0xE8B7; Pal = "slate" }
        "nanazip"              = @{ Code = 0xE8B7; Pal = "cyan" }
        "winrar"               = @{ Code = 0xE8B7; Pal = "violet" }
        "fileconverter"        = @{ Code = 0xE8B7; Pal = "amber" }
        "everything"           = @{ Code = 0xE721; Pal = "amber" }
        "flowlauncher"         = @{ Code = 0xE721; Pal = "cyan" }
        "quicklook"            = @{ Code = 0xE721; Pal = "blue" }
        "wiztree"              = @{ Code = 0xEDA2; Pal = "amber" }
        "crystaldiskinfo"      = @{ Code = 0xEDA2; Pal = "cyan" }
        "crystaldiskmark"      = @{ Code = 0xEDA2; Pal = "green" }
        "rufus"                = @{ Code = 0xEDA2; Pal = "blue" }
        "ventoy"               = @{ Code = 0xEDA2; Pal = "green" }
        "bleachbit"            = @{ Code = 0xE74D; Pal = "rose" }
        "bulkcrapuninstaller"  = @{ Code = 0xE74D; Pal = "amber" }
        "revo"                 = @{ Code = 0xE74D; Pal = "blue" }
        "nilesoftshell"        = @{ Code = 0xE90F; Pal = "violet" }
        "powertoys"            = @{ Code = 0xE90F; Pal = "cyan" }
        "obsidian"             = @{ Code = 0xE8A5; Pal = "violet" }
        "adobe"                = @{ Code = 0xE8A5; Pal = "rose" }
        "sumatra"              = @{ Code = 0xE8A5; Pal = "amber" }
        "dropbox"              = @{ Code = 0xE753; Pal = "blue" }
        "googledrive"          = @{ Code = 0xE753; Pal = "green" }
        "localsend"            = @{ Code = 0xE8BD; Pal = "green" }
        "qbittorrent"          = @{ Code = 0xE896; Pal = "blue" }
    }

    $catDefaults = @{
        "Browsers"         = @{ Code = 0xE774; Pal = "cyan" }
        "Communications"   = @{ Code = 0xE8BD; Pal = "blue" }
        "Development"      = @{ Code = 0xE943; Pal = "cyan" }
        "Document"         = @{ Code = 0xE8A5; Pal = "blue" }
        "Games"            = @{ Code = 0xE7FC; Pal = "violet" }
        "Microsoft Tools"  = @{ Code = 0xE90F; Pal = "cyan" }
        "Multimedia Tools" = @{ Code = 0xE714; Pal = "violet" }
        "Pro Tools"        = @{ Code = 0xE968; Pal = "amber" }
        "Utilities"        = @{ Code = 0xE71D; Pal = "slate" }
    }

    $spec = if ($appRules.ContainsKey($AppId)) {
        $appRules[$AppId]
    } elseif ($catDefaults.ContainsKey($Category)) {
        $catDefaults[$Category]
    } else {
        @{ Code = 0xE71D; Pal = "slate" }
    }

    $pal = $palettes[$spec.Pal]
    return [PSCustomObject]@{
        Glyph  = [string][char]$spec.Code
        Bg     = $pal.Bg
        Border = $pal.Border
        Fg     = $pal.Fg
    }
}

function Initialize-WinForgeAppsCatalog {
    <# Builds localized Step 1 application models with semantic icons and sorted category filter options. #>
    $palNeutral = Get-WinForgeStatusPalette "neutral"
    $appItems = @()
    $appCats = [System.Collections.Generic.HashSet[string]]::new()

    foreach ($a in ($sync.configs.applications | Sort-Object Category, Name)) {
        $null = $appCats.Add($a.Category)
        $vis = Get-WinForgeAppVisual -AppId $a.Id -Category $a.Category
        $appItems += [PSCustomObject]@{
            Id              = $a.Id
            Name            = $a.Name
            Category        = $a.Category
            CategoryDisplay = Get-WinForgeCategoryText -RawCategory $a.Category
            WingetId        = $a.WingetId
            Description     = $a.Description
            IconGlyph       = $vis.Glyph
            IconBg          = $vis.Bg
            IconBorder      = $vis.Border
            IconFg          = $vis.Fg
            IsSelected      = $false
            StatusKey       = "StatusAvailable"
            StatusLabel     = Get-WinForgeText -Key "StatusAvailable"
            StatusBg        = $palNeutral.Bg
            StatusDot       = $palNeutral.Dot
            StatusFg        = $palNeutral.Fg
        }
    }

    $sync.AppItems = $appItems
    $sync.AppCatItems = New-WinForgeCategoryFilterList -RawCategories $appCats
}

function Sync-WinForgeRuntimeSelection {
    <# Keeps shared runtime checkboxes (VC++, .NET) synchronized between Step 1 Apps and Step 2 Core Runtimes. #>
    param([switch]$FromApps, [switch]$FromRuntimes)

    if (-not ($sync.AppItems -and $sync.RuntimeItems)) { return }
    $rtByWid = @{}
    foreach ($r in $sync.RuntimeItems) {
        if ($r.WingetId) { $rtByWid[$r.WingetId] = $r }
    }
    if ($FromApps) {
        foreach ($a in $sync.AppItems) {
            if ($a.WingetId -and $rtByWid.ContainsKey($a.WingetId)) {
                $r = $rtByWid[$a.WingetId]
                $r.IsSelected = ([bool]$a.IsSelected -and ($r.StatusKey -ne "StatusInstalled"))
            }
        }
        if ($sync.Controls -and $sync.Controls["LstRuntimes"]) { $sync.Controls["LstRuntimes"].Items.Refresh() }
    } elseif ($FromRuntimes) {
        $sync.UserTouchedApps = $true
        foreach ($a in $sync.AppItems) {
            if ($a.WingetId -and $rtByWid.ContainsKey($a.WingetId)) {
                $r = $rtByWid[$a.WingetId]
                $a.IsSelected = ([bool]$r.IsSelected -and ($a.StatusKey -ne "StatusInstalled"))
            }
        }
        Update-WinForgeAppsView
    }
}

function Update-WinForgeAppSelectionCount {
    if (-not $sync.AppItems -or -not $sync.Controls) { return }
    $count = @($sync.AppItems | Where-Object { $_.IsSelected }).Count
    Update-WinForgeSelectionCounter -ControlName "TxtAppSelectionCount" -Count $count
}

function Update-WinForgeAppsView {
    if (-not $sync.AppItems) { return }
    if (-not ($sync.Controls -and $sync.Controls["LstApps"])) { return }
    $st = Get-WinForgeSearchFilterState -TextBoxName "TxtAppSearch" -HintName "HintAppSearch" -ComboName "CmbAppCategory"
    $q = $st.Search
    $ck = $st.CategoryKey
    $hideInst = [bool]($sync.Controls["ChkAppsHideInstalled"] -and $sync.Controls["ChkAppsHideInstalled"].IsChecked)
    $selOnly = [bool]($sync.Controls["ChkAppsSelectedOnly"] -and $sync.Controls["ChkAppsSelectedOnly"].IsChecked)

    $filtered = @($sync.AppItems | Where-Object {
        (-not $hideInst -or $_.StatusKey -ne "StatusInstalled") -and
        (-not $selOnly -or $_.IsSelected) -and
        ($ck -eq "__ALL__" -or $_.Category -eq $ck) -and
        ([string]::IsNullOrWhiteSpace($q) -or $_.Name -like "*$q*" -or $_.WingetId -like "*$q*" -or $_.Description -like "*$q*")
    })
    $sync.Controls["LstApps"].ItemsSource = $filtered
    Update-WinForgeAppSelectionCount
}

function Register-WinForgeAppsEvents {
    <# Wires all Step 1 App Installer filters, actions, and row selection interactions. #>
    $sync.Controls["CmbAppCategory"].ItemsSource = $sync.AppCatItems
    $sync.Controls["CmbAppCategory"].SelectedIndex = 0
    $sync.Controls["TxtAppSearch"].Add_TextChanged({ Update-WinForgeAppsView })
    $sync.Controls["CmbAppCategory"].Add_SelectionChanged({ Update-WinForgeAppsView })

    foreach ($chkName in @("ChkAppsHideInstalled", "ChkAppsSelectedOnly")) {
        if ($sync.Controls[$chkName]) {
            $sync.Controls[$chkName].Add_Click({ Update-WinForgeAppsView })
        }
    }

    $sync.Controls["LstApps"].AddHandler(
        [System.Windows.Controls.CheckBox]::ClickEvent,
        [System.Windows.RoutedEventHandler]{
            $sync.UserTouchedApps = $true
            Sync-WinForgeRuntimeSelection -FromApps
            Update-WinForgeAppSelectionCount
        }
    )
    Register-WinForgeListRowDoubleClick -ListName "LstApps" -OnChanged {
        $sync.UserTouchedApps = $true
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppSelectionCount
    }

    if ($sync.Controls["BtnAppsSelectVisible"]) {
        $sync.Controls["BtnAppsSelectVisible"].Add_Click({
            $sync.UserTouchedApps = $true
            $visible = $sync.Controls["LstApps"].ItemsSource
            if ($visible) {
                foreach ($item in $visible) {
                    if ($item.StatusKey -ne "StatusInstalled") { $item.IsSelected = $true }
                }
            }
            Sync-WinForgeRuntimeSelection -FromApps
            Update-WinForgeAppsView
        })
    }
    $sync.Controls["BtnAppsClear"].Add_Click({
        $sync.UserTouchedApps = $true
        foreach ($item in $sync.AppItems) { $item.IsSelected = $false }
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppsView
    })
    $sync.Controls["BtnAppsScanInstalled"].Add_Click({ Start-WinForgeAutoAppsScan })
    $sync.Controls["BtnAppsUpgradeAll"].Add_Click({
        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
            Invoke-WinForgeUpgradeAll
        } -OnComplete { Start-WinForgeAutoAppsScan }
    })
}

# === Module: UI.Chrome.ps1 ===
# WinForge UI Chrome & Telemetry - DWM Dark Titlebar, Image Helpers, Palette & Telemetry Strip

function Set-WinForgeWindowChrome {
    param([Parameter(Mandatory = $true)][System.Windows.Window]$Window)
    try {
        $wa = [System.Windows.SystemParameters]::WorkArea
        if ($wa.Width -gt 0 -and $wa.Height -gt 0) {
            if ($Window.Width -gt ($wa.Width - 24)) { $Window.Width = [Math]::Max(640, ($wa.Width - 24)) }
            if ($Window.Height -gt ($wa.Height - 24)) { $Window.Height = [Math]::Max(460, ($wa.Height - 24)) }
            if ($Window.MinHeight -gt $Window.Height) { $Window.MinHeight = $Window.Height }
            if ($Window.MinWidth -gt $Window.Width) { $Window.MinWidth = $Window.Width }
        }
    } catch { }
    $Window.Add_SourceInitialized({
        try {
            if (-not ('WinForge.DwmNative' -as [type])) {
                Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace WinForge {
    public static class DwmNative {
        [DllImport("dwmapi.dll")]
        public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
    }
}
"@ -ErrorAction SilentlyContinue
            }
            $helper = New-Object System.Windows.Interop.WindowInteropHelper($this)
            $hwnd = $helper.Handle
            if ($hwnd -ne [IntPtr]::Zero) {
                $dark = 1
                # DWMWA_USE_IMMUTABLE_DARK_MODE (20 on Win10 2004+/Win11, 19 on older Win10)
                $null = [WinForge.DwmNative]::DwmSetWindowAttribute($hwnd, 20, [ref]$dark, 4)
                $null = [WinForge.DwmNative]::DwmSetWindowAttribute($hwnd, 19, [ref]$dark, 4)
                # DWMWA_WINDOW_CORNER_PREFERENCE (33) -> DWMWCP_ROUND (2) on Win11
                $round = 2
                $null = [WinForge.DwmNative]::DwmSetWindowAttribute($hwnd, 33, [ref]$round, 4)
            }
        } catch { }
    })
}

function ConvertFrom-WinForgeBase64Image {
    param([string]$Base64Text)
    if ([string]::IsNullOrWhiteSpace($Base64Text)) { return $null }
    try {
        $bytes = [Convert]::FromBase64String($Base64Text)
        $ms = New-Object System.IO.MemoryStream(, $bytes)
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bmp.StreamSource = $ms
        $bmp.EndInit()
        $bmp.Freeze()
        $ms.Dispose()
        return $bmp
    } catch {
        return $null
    }
}

function Get-WinForgeStatusPalette {
    param([string]$StatusKind)
    switch ($StatusKind) {
        "positive" { return @{ Bg = "#16261D"; Dot = "#4ADE80"; Fg = "#86EFAC" } }
        "warn"     { return @{ Bg = "#2A2013"; Dot = "#FBBF24"; Fg = "#FDE68A" } }
        "danger"   { return @{ Bg = "#2A1719"; Dot = "#F87171"; Fg = "#FCA5A5" } }
        "info"     { return @{ Bg = "#182538"; Dot = "#60A5FA"; Fg = "#93C5FD" } }
        default    { return @{ Bg = "#26262C"; Dot = "#71717A"; Fg = "#A1A1AA" } }
    }
}

function Set-WinForgeAdminHeaderUi {
    <# Updates header admin badge and elevation button state from an admin boolean without blocking calls. #>
    param([bool]$IsAdmin)

    $bc = [System.Windows.Media.BrushConverter]::new()
    $badge = $sync.Controls["BadgeAdmin"]
    $txtAdmin = $sync.Controls["TxtAdminBadge"]
    if ($txtAdmin -and $badge) {
        if ($IsAdmin) {
            $txtAdmin.Text = Get-WinForgeText -Key "BadgeAdmin"
            $txtAdmin.Foreground = $bc.ConvertFromString("#4ADE80")
            $badge.Background = $bc.ConvertFromString("#172A1E")
            $badge.BorderBrush = $bc.ConvertFromString("#235334")
        } else {
            $txtAdmin.Text = Get-WinForgeText -Key "BadgeStandardUser"
            $txtAdmin.Foreground = $bc.ConvertFromString("#FBBF24")
            $badge.Background = $bc.ConvertFromString("#2A2013")
            $badge.BorderBrush = $bc.ConvertFromString("#784F16")
        }
    }
    $btnElev = $sync.Controls["BtnElevateAdmin"]
    if ($btnElev) {
        $canElev = (-not $IsAdmin) -and $sync.EntryScriptPath -and (Test-Path -LiteralPath $sync.EntryScriptPath)
        $btnElev.Visibility = if ($canElev) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
}

function Set-WinForgeTelemetryView {
    <# Binds a telemetry snapshot to Home diagnostic cards without performing additional probes. #>
    param([Parameter(Mandatory = $true)]$Telemetry)

    $sync.LastTelemetry = $Telemetry
    $sep = [char]0x00B7
    $sync.Controls["TelOS"].Text = $Telemetry.OSCaption
    $sync.Controls["TelBuild"].Text = $Telemetry.OSBuild
    $sync.Controls["TelCPU"].Text = $Telemetry.CPUName
    $sync.Controls["TelHost"].Text = "$($Telemetry.ComputerName)  $sep  $($Telemetry.UptimeText)"
    $sync.Controls["TelRAM"].Text = "$($Telemetry.RAMTotalGB) GB RAM"
    $sync.Controls["TelDisk"].Text = "$($Telemetry.DiskDrive) $($Telemetry.DiskFreeGB) / $($Telemetry.DiskTotalGB) GB"
    $sync.Controls["TelWinget"].Text = if ($Telemetry.WingetReady) { Get-WinForgeText -Key "TelWingetReady" } else { Get-WinForgeText -Key "TelWingetMissing" }
    $sync.Controls["TelWinget"].Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($(if ($Telemetry.WingetReady) { "#4ADE80" } else { "#FBBF24" }))
    $sync.Controls["TelPS"].Text = "PS $($Telemetry.PSVersion)"

    Set-WinForgeAdminHeaderUi -IsAdmin ([bool]$Telemetry.IsAdmin)
}

function Update-WinForgeTelemetry {
    param([switch]$Async)

    if ($Async) {
        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
            Get-WinForgeSystemTelemetry
        } -OnComplete {
            param($t)
            if (-not $t) { return }
            Set-WinForgeTelemetryView -Telemetry $t
            if ((-not $sync.UserOverrodeSelections) -and $sync.SelectedHomeProfile -eq "DeveloperWorkstation" -and (-not $t.HasBattery) -and $sync.TweakItems) {
                $tw = $sync.TweakItems | Where-Object { $_.Id -eq "WinForge_UltimatePerformance" } | Select-Object -First 1
                if ($tw -and $tw.StateKey -ne "StatusApplied") {
                    $tw.IsSelected = $true
                    Update-WinForgeTweaksView
                }
            }
            if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        }
        return
    }

    $t = Get-WinForgeSystemTelemetry
    if ($t) { Set-WinForgeTelemetryView -Telemetry $t }
}

function Invoke-WinForgeElevate {
    <# Relaunches WinForge with UAC elevation using the active locale when started from a script file. #>
    if (-not $sync.EntryScriptPath -or -not (Test-Path -LiteralPath $sync.EntryScriptPath)) {
        Write-WinForgeLog -Level "WARN" -Component "Elevation" -Message "Restart as Administrator is only available when running from a script file."
        return $false
    }
    try {
        $psCmd = if ($PSVersionTable.PSEdition -eq 'Core') { "pwsh.exe" } else { "powershell.exe" }
        $locArg = if ($sync.CurrentLocale) { $sync.CurrentLocale } else { "en-US" }
        $safeScript = $sync.EntryScriptPath -replace "'", "''"
        $safeLoc = $locArg -replace "'", "''"
        $encCmd = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes("& '$safeScript' -Locale '$safeLoc'"))
        $args = @("-ExecutionPolicy", "Bypass", "-NoProfile", "-EncodedCommand", $encCmd)
        $null = Start-Process -FilePath $psCmd -ArgumentList $args -Verb RunAs -ErrorAction Stop
        if ($sync.Form) { $sync.Form.Close() }
        return $true
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Elevation" -Message "Elevation cancelled or failed: $($_.Exception.Message)"
        return $false
    }
}

# === Module: UI.ps1 ===
# WinForge WPF UI Controller - Window Initialization, Control Binding & Event Dispatch

function Register-WinForgeListRowDoubleClick {
    <# Toggles item checkbox selection when double-clicking anywhere on a list row outside the checkbox. #>
    param(
        [Parameter(Mandatory = $true)][string]$ListName,
        [Parameter(Mandatory = $true)][scriptblock]$OnChanged
    )
    $lb = $sync.Controls[$ListName]
    if (-not $lb) { return }
    $lb.Tag = $OnChanged
    $lb.Add_MouseDoubleClick({
        param($sender, $e)
        $cur = $e.OriginalSource
        while ($cur -is [System.Windows.DependencyObject]) {
            if ($cur -is [System.Windows.Controls.CheckBox]) { return }
            $cur = [System.Windows.Media.VisualTreeHelper]::GetParent($cur)
        }
        $item = $sender.SelectedItem
        if ($item -and $null -ne $item.PSObject.Properties["IsSelected"]) {
            $item.IsSelected = (-not [bool]$item.IsSelected)
            $sender.Items.Refresh()
            if ($sender.Tag) { & $sender.Tag }
        }
    })
}

function Show-WinForgeUI {
    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase
    Add-Type -AssemblyName System.Windows.Forms

    $reader = New-Object System.Xml.XmlNodeReader ([xml]$sync.XamlText)
    $window = [System.Windows.Markup.XamlReader]::Load($reader)
    Set-WinForgeWindowChrome -Window $window
    $sync.Form = $window
    $sync.Controls = @{}

    $queue = New-Object System.Collections.Queue
    $queue.Enqueue($window)
    while ($queue.Count -gt 0) {
        $el = $queue.Dequeue()
        if ($el -is [System.Windows.FrameworkElement] -and -not [string]::IsNullOrWhiteSpace($el.Name)) {
            $sync.Controls[$el.Name] = $el
        }
        if ($el -is [System.Windows.DependencyObject]) {
            foreach ($child in [System.Windows.LogicalTreeHelper]::GetChildren($el)) {
                if ($child -is [System.Windows.DependencyObject]) { $queue.Enqueue($child) }
            }
        }
    }

    $sync.LogBox = $sync.Controls["LogBox"]
    $sync.StatusText = $sync.Controls["StatusText"]
    $sync.ProgressBar = $sync.Controls["ProgressBar"]

    if ($sync.configs.assets) {
        if ($sync.configs.assets.LogoPng) {
            $logoImg = ConvertFrom-WinForgeBase64Image $sync.configs.assets.LogoPng
            if ($logoImg) { $sync.Controls["ImgLogo"].Source = $logoImg }
        }
        if ($sync.configs.assets.HeaderJpg) {
            $hdrImg = ConvertFrom-WinForgeBase64Image $sync.configs.assets.HeaderJpg
            if ($hdrImg) { $sync.Controls["ImgHeaderBg"].Source = $hdrImg }
        }
        if ($sync.configs.assets.LogoIco) {
            $icoImg = ConvertFrom-WinForgeBase64Image $sync.configs.assets.LogoIco
            if ($icoImg) { $window.Icon = $icoImg }
        }
    }

    $sync.RefreshLocalizedLists = { Update-WinForgeLocalizedDynamicContent }

    $locales = Get-WinForgeAvailableLocales
    $sync.Controls["CmbLocale"].ItemsSource = $locales
    $detected = Resolve-WinForgeLocale -RequestedLocale $sync.RequestedLocale
    $sync.CurrentLocale = $detected
    $sync.Controls["CmbLocale"].SelectedValue = $detected

    $sync.Controls["CmbLocale"].Add_SelectionChanged({
        $sel = [string]$sync.Controls["CmbLocale"].SelectedValue
        if ($sel) {
            $null = Set-WinForgeLocale -LocaleCode $sel
            $sync.StatusText.Text = Get-WinForgeText -Key "StatusReady"
        }
    })

    $sync.Controls["BtnToggleLogs"].Add_Click({
        $lc = $sync.Controls["BorderLogContainer"]
        if ($lc.Visibility -eq [System.Windows.Visibility]::Visible) {
            $lc.Visibility = [System.Windows.Visibility]::Collapsed
            $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnShowLogs"
        } else {
            $lc.Visibility = [System.Windows.Visibility]::Visible
            $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnHideLogs"
        }
    })
    if ($sync.Controls["BtnCopyLogs"]) {
        $sync.Controls["BtnCopyLogs"].Add_Click({
            if ($sync.LogBox -and -not [string]::IsNullOrEmpty($sync.LogBox.Text)) {
                try {
                    [System.Windows.Clipboard]::SetText($sync.LogBox.Text)
                    if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgLogsCopied" }
                } catch { }
            }
        })
    }
    if ($sync.Controls["BtnClearLogs"]) {
        $sync.Controls["BtnClearLogs"].Add_Click({
            if ($sync.LogBox) { $sync.LogBox.Clear() }
        })
    }
    if ($sync.Controls["BtnOpenLogFile"]) {
        $sync.Controls["BtnOpenLogFile"].Add_Click({
            if ($sync.LogFile -and (Test-Path -LiteralPath $sync.LogFile)) {
                try { Start-Process -FilePath "notepad.exe" -ArgumentList @($sync.LogFile) } catch { }
            }
        })
    }
    if ($sync.Controls["BtnCancelSetup"]) {
        $sync.Controls["BtnCancelSetup"].Add_Click({
            $sync.CancelSetupRequested = $true
            $sync.Controls["BtnCancelSetup"].IsEnabled = $false
            Write-WinForgeLog -Level "WARN" -Component "WinForge" -Message "Cancellation requested; finishing current step..."
        })
    }

    $sync.UserOverrodeSelections = $false
    $sync.UserTouchedApps = $false
    $sync.UserTouchedRestartExplorer = $false
    $sync.SelectedHomeProfile = "EssentialFresh"
    $sync.StepScanning = @{ 1 = $true; 2 = $true; 3 = $true; 4 = $true }
    New-WinForgeHomeProfiles
    Set-WinForgeWizardStep 0

    if ($sync.Controls["TelHost"]) { $sync.Controls["TelHost"].Text = $env:COMPUTERNAME }
    if ($sync.Controls["TelPS"]) { $sync.Controls["TelPS"].Text = "PS $($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor)" }
    Set-WinForgeAdminHeaderUi -IsAdmin (Test-WinForgeAdmin)

    $sync.Controls["HomeProfileItems"].AddHandler(
        [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
        [System.Windows.RoutedEventHandler]{
            param($sender, $e)
            $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
            if ($btn -and $btn.Tag) { Select-WinForgeHomeProfile -ProfileKey ([string]$btn.Tag) }
        }
    )

    $sync.Controls["BtnHomeStartWizard"].Add_Click({
        if (-not (Test-WinForgeStepReady -StepIndex 1)) {
            if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgStepScanningWait" }
            return
        }
        $prof = if ($sync.SelectedHomeProfile) { $sync.SelectedHomeProfile } else { "EssentialFresh" }
        Set-WinForgePresetSelections -ProfileKey $prof
        Set-WinForgeWizardStep 1
    })
    $sync.Controls["BtnHomeQuickApply"].Add_Click({
        if (-not (Test-WinForgeStepReady -StepIndex 5)) {
            if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgStepScanningWait" }
            return
        }
        $prof = if ($sync.SelectedHomeProfile) { $sync.SelectedHomeProfile } else { "EssentialFresh" }
        if (Confirm-WinForgeHomeQuickApply -ProfileKey $prof) {
            Set-WinForgePresetSelections -ProfileKey $prof
            Set-WinForgeWizardStep 5
            Invoke-WinForgeQueuedSetup -SkipConfirm
        }
    })

    $sync.Controls["BtnWizardBack"].Add_Click({
        $cur = if ($null -ne $sync.CurrentWizardStep) { [int]$sync.CurrentWizardStep } else { 0 }
        Set-WinForgeWizardStep ([Math]::Max(0, $cur - 1))
    })
    $sync.Controls["BtnWizardNext"].Add_Click({
        $cur = if ($null -ne $sync.CurrentWizardStep) { [int]$sync.CurrentWizardStep } else { 0 }
        Set-WinForgeWizardStep ([Math]::Min(5, $cur + 1))
    })
    $sync.Controls["BtnWizardHome"].Add_Click({ Set-WinForgeWizardStep 0 })
    for ($dotIdx = 1; $dotIdx -le 5; $dotIdx++) {
        $dCtrl = $sync.Controls["StepDot$dotIdx"]
        if ($dCtrl) {
            $dCtrl.Tag = $dotIdx
            $dCtrl.Add_MouseLeftButtonUp({
                param($sender, $e)
                if ($sender.Tag) { Set-WinForgeWizardStep ([int]$sender.Tag) }
            })
        }
    }
    $sync.Controls["BtnApplyAllSetup"].Add_Click({ Invoke-WinForgeQueuedSetup })
    if ($sync.Controls["BtnElevateAdmin"]) {
        $sync.Controls["BtnElevateAdmin"].Add_Click({ $null = Invoke-WinForgeElevate })
    }
    if ($sync.Controls["BtnReviewElevate"]) {
        $sync.Controls["BtnReviewElevate"].Add_Click({ $null = Invoke-WinForgeElevate })
    }
    if ($sync.Controls["BtnReviewCopySummary"]) {
        $sync.Controls["BtnReviewCopySummary"].Add_Click({
            try {
                [System.Windows.Clipboard]::SetText((Get-WinForgeDiagnosticSummary))
                if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgLogsCopied" }
            } catch { }
        })
    }
    if ($sync.Controls["BtnReviewSaveCfg"]) {
        $sync.Controls["BtnReviewSaveCfg"].Add_Click({
            $dlg = New-Object System.Windows.Forms.SaveFileDialog
            $dlg.Filter = "JSON Files (*.json)|*.json"
            $dlg.FileName = "winforge-profile.json"
            if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $null = Export-WinForgeConfig -FilePath $dlg.FileName
            }
        })
    }
    if ($sync.Controls["BtnReviewLoadCfg"]) {
        $sync.Controls["BtnReviewLoadCfg"].Add_Click({
            $dlg = New-Object System.Windows.Forms.OpenFileDialog
            $dlg.Filter = "JSON Files (*.json)|*.json"
            if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $null = Import-WinForgeConfig -FilePath $dlg.FileName
            }
        })
    }
    if ($sync.Controls["ChkRestartExplorer"]) {
        $sync.Controls["ChkRestartExplorer"].Add_Click({ $sync.UserTouchedRestartExplorer = $true })
    }
    if ($sync.Controls["ChkBlockWuDrivers"]) {
        $sync.Controls["ChkBlockWuDrivers"].Add_Click({
            $sync.UserOverrodeSelections = $true
            $tw = $sync.TweakItems | Where-Object { $_.Id -eq "FC_DoNotncludeDriversinUpdates" } | Select-Object -First 1
            if ($tw) {
                $tw.IsSelected = [bool]$sync.Controls["ChkBlockWuDrivers"].IsChecked
                Update-WinForgeTweaksView
            }
        })
    }

    $sync.Controls["BtnGpuScanOnline"].Add_Click({ Update-WinForgeGpuCards -CheckWindowsUpdate })
    if ($sync.Controls["LstRuntimes"]) {
        $sync.Controls["LstRuntimes"].AddHandler(
            [System.Windows.Controls.CheckBox]::ClickEvent,
            [System.Windows.RoutedEventHandler]{ Sync-WinForgeRuntimeSelection -FromRuntimes }
        )
    }
    $sync.Controls["LstGpus"].AddHandler(
        [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
        [System.Windows.RoutedEventHandler]{
            param($sender, $e)
            $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
            if ($btn -and $btn.Name -eq "BtnGpuPortal" -and $btn.Tag) { Start-Process ([string]$btn.Tag) }
        }
    )

    $sync.Controls["TxtDebloatSearch"].Add_TextChanged({ Update-WinForgeDebloatView })
    if ($sync.Controls["ChkDebloatInstalledOnly"]) {
        $sync.Controls["ChkDebloatInstalledOnly"].Add_Click({ Update-WinForgeDebloatView })
    }
    if ($sync.Controls["ChkDebloatSelectedOnly"]) {
        $sync.Controls["ChkDebloatSelectedOnly"].Add_Click({ Update-WinForgeDebloatView })
    }
    if ($sync.Controls["ChkQueueOneDrive"]) {
        $sync.Controls["ChkQueueOneDrive"].Add_Click({ Update-WinForgeDebloatSelectionCount })
    }
    $sync.Controls["LstDebloat"].AddHandler(
        [System.Windows.Controls.CheckBox]::ClickEvent,
        [System.Windows.RoutedEventHandler]{ Update-WinForgeDebloatSelectionCount }
    )
    if ($sync.Controls["BtnDebloatSelectVisible"]) {
        $sync.Controls["BtnDebloatSelectVisible"].Add_Click({
            $sync.UserOverrodeSelections = $true
            $visible = $sync.Controls["LstDebloat"].ItemsSource
            if ($visible) {
                foreach ($d in $visible) {
                    if ($d.StatusKey -ne "StatusAbsent") { $d.IsSelected = $true }
                }
            }
            Update-WinForgeDebloatView
        })
    }
    $sync.Controls["BtnDebloatRec"].Add_Click({
        $sync.UserOverrodeSelections = $true
        foreach ($d in $sync.DebloatItems) {
            $isPres = if ($sync.InstalledAppxSet) { $sync.InstalledAppxSet.Contains($d.PackageId) } else { $true }
            $d.IsSelected = ($d.SelectedByDefault -and $isPres)
        }
        Update-WinForgeDebloatView
    })
    $sync.Controls["BtnDebloatClear"].Add_Click({
        $sync.UserOverrodeSelections = $true
        foreach ($d in $sync.DebloatItems) { $d.IsSelected = $false }
        Update-WinForgeDebloatView
    })
    $sync.Controls["BtnDebloatScan"].Add_Click({ Start-WinForgeAutoDebloatScan })

    $sync.Controls["TxtTweakSearch"].Add_TextChanged({ Update-WinForgeTweaksView })
    $sync.Controls["CmbTweakCategory"].Add_SelectionChanged({ Update-WinForgeTweaksView })
    if ($sync.Controls["ChkTweaksSelectedOnly"]) {
        $sync.Controls["ChkTweaksSelectedOnly"].Add_Click({ Update-WinForgeTweaksView })
    }
    $sync.Controls["LstTweaks"].AddHandler(
        [System.Windows.Controls.CheckBox]::ClickEvent,
        [System.Windows.RoutedEventHandler]{
            Sync-WinForgeDriverGuardCheckbox
            Update-WinForgeTweakSelectionCount
        }
    )
    if ($sync.Controls["BtnTweaksSelectVisible"]) {
        $sync.Controls["BtnTweaksSelectVisible"].Add_Click({
            $sync.UserOverrodeSelections = $true
            $visible = $sync.Controls["LstTweaks"].ItemsSource
            if ($visible) {
                foreach ($t in $visible) {
                    if ($t.StateKey -ne "StatusApplied") { $t.IsSelected = $true }
                }
            }
            Update-WinForgeTweaksView
            Sync-WinForgeDriverGuardCheckbox
        })
    }
    $sync.Controls["BtnTweaksRec"].Add_Click({
        $sync.UserOverrodeSelections = $true
        foreach ($t in $sync.TweakItems) { $t.IsSelected = ($t.DefaultSelected -and ($t.StateKey -ne "StatusApplied")) }
        Update-WinForgeTweaksView
        Sync-WinForgeDriverGuardCheckbox
    })
    $sync.Controls["BtnTweaksClear"].Add_Click({
        $sync.UserOverrodeSelections = $true
        foreach ($t in $sync.TweakItems) { $t.IsSelected = $false }
        Update-WinForgeTweaksView
        Sync-WinForgeDriverGuardCheckbox
    })
    $sync.Controls["BtnTweaksScan"].Add_Click({ Start-WinForgeAutoTweaksScan })
    $sync.Controls["BtnTweaksRevert"].Add_Click({
        $selected = @($sync.TweakItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Raw })
        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ List = $selected } -ScriptBlock {
            param($List)
            foreach ($tw in $List) { $null = Invoke-WinForgeTweak -Tweak $tw -Action "Revert" }
            Send-WinForgeShellSettingChange
        } -OnComplete { Start-WinForgeAutoTweaksScan }
    })

    $dnsModels = @([PSCustomObject]@{ RawKey = "__KEEP__"; Display = (Get-WinForgeText -Key "DnsKeepCurrent") })
    foreach ($dn in $sync.configs.dns.PSObject.Properties.Name) {
        $dnsModels += [PSCustomObject]@{ RawKey = $dn; Display = $dn }
    }
    $dnsModels += [PSCustomObject]@{ RawKey = "__DHCP__"; Display = (Get-WinForgeText -Key "DnsResetDhcp") }
    $sync.DnsItems = $dnsModels
    $sync.Controls["CmbDnsProvider"].ItemsSource = $dnsModels
    $sync.Controls["CmbDnsProvider"].SelectedIndex = 0

    $sync.Controls["BtnResetDns"].Add_Click({
        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock { Invoke-WinForgePhysicalAdaptersDns -Reset }
    })
    $sync.Controls["BtnRestartExplorer"].Add_Click({ Restart-WinForgeExplorer })
    $sync.Controls["BtnOvRestartExplorer"].Add_Click({ Restart-WinForgeExplorer })
    $sync.Controls["BtnOvRepairWinget"].Add_Click({
        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
            Repair-WinForgeWinget
        } -OnComplete {
            Update-WinForgeTelemetry -Async
            Start-WinForgeAutoAppsScan -SmartSelect
        }
    })

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(250)
    $timer.Add_Tick({
        if (-not $sync.ActiveJobs -or $sync.ActiveJobs.Count -eq 0) { return }
        $done = @()
        foreach ($j in @($sync.ActiveJobs)) {
            if ($j.Handle.IsCompleted) {
                $done += $j
                try {
                    $result = $j.PowerShell.EndInvoke($j.Handle)
                    if ($j.OnComplete) { & $j.OnComplete $result }
                } catch {
                    Write-WinForgeLog -Level "ERROR" -Component "Job" -Message "Task error: $($_.Exception.Message)"
                } finally {
                    $j.PowerShell.Dispose()
                }
            }
        }
        foreach ($d in $done) { $sync.ActiveJobs.Remove($d) }
        if ($sync.ActiveJobs.Count -eq 0) {
            if ($sync.StepScanning) {
                foreach ($k in @($sync.StepScanning.Keys)) { $sync.StepScanning[$k] = $false }
            }
            if ($sync.IsApplyingSetup) { Set-WinForgeApplyButtonsEnabled -Enabled $true }
            Set-WinForgeBusyState -IsBusy $false -Label (Get-WinForgeText -Key "StatusReady")
        }
    })
    $timer.Start()
    $sync.JobTimer = $timer

    $null = Set-WinForgeLocale -LocaleCode $detected
    $sync.StatusText.Text = Get-WinForgeText -Key "StatusReady"

    $sync.ContentRenderedDone = $false
    $window.Add_ContentRendered({
        if ($sync.ContentRenderedDone) { return }
        $sync.ContentRenderedDone = $true

        Initialize-WinForgeCatalogModels
        Register-WinForgeAppsEvents
        if ($sync.Controls["CmbTweakCategory"] -and $sync.TweakCatItems) {
            $sync.Controls["CmbTweakCategory"].ItemsSource = $sync.TweakCatItems
            $sync.Controls["CmbTweakCategory"].SelectedIndex = 0
        }
        New-WinForgeLocalizedRuntimes
        Select-WinForgeHomeProfile -ProfileKey $sync.SelectedHomeProfile -InitialSync

        Update-WinForgeTelemetry -Async
        Update-WinForgeGpuCards
        Start-WinForgeAutoTweaksScan -SmartSelect
        Start-WinForgeAutoDebloatScan -SmartSelect
        Start-WinForgeAutoAppsScan -SmartSelect

        $initMsg = Get-WinForgeText -Key "MsgInitialized" -FormatArgs @($sync.CurrentLocale, [System.Globalization.CultureInfo]::CurrentUICulture.Name)
        Write-WinForgeLog -Level "OK" -Component "WinForge" -Message $initMsg
    })

    Register-WinForgeListRowDoubleClick -ListName "LstDebloat" -OnChanged { Update-WinForgeDebloatSelectionCount }
    Register-WinForgeListRowDoubleClick -ListName "LstTweaks" -OnChanged {
        Sync-WinForgeDriverGuardCheckbox
        Update-WinForgeTweakSelectionCount
    }

    $window.Add_PreviewKeyDown({
        param($sender, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::F -and (([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -eq [System.Windows.Input.ModifierKeys]::Control)) {
            $map = @{ 1 = "TxtAppSearch"; 3 = "TxtDebloatSearch"; 4 = "TxtTweakSearch" }
            $step = [int]$sync.CurrentWizardStep
            if ($map.ContainsKey($step) -and $sync.Controls[$map[$step]]) {
                $null = $sync.Controls[$map[$step]].Focus()
                $e.Handled = $true
            }
        }
    })

    $window.Add_Closing({
        param($sender, $e)
        if ($sync.IsApplyingSetup) {
            $closeMsg = Get-WinForgeText -Key "MsgConfirmCloseBusy"
            $ans = [System.Windows.MessageBox]::Show($sender, $closeMsg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
            if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { $e.Cancel = $true }
        }
    })
    $window.Add_Closed({ Close-WinForgeRunspacePool })
    $null = $window.ShowDialog()
}

# === Module: UI.Scanners.ps1 ===
# WinForge UI Scanners & Catalog Views - Model Builders, Filters & Concurrent Auto-Scanners

function New-WinForgeCategoryFilterList {
    param([System.Collections.Generic.HashSet[string]]$RawCategories)
    $list = @([PSCustomObject]@{ RawKey = "__ALL__"; Display = (Get-WinForgeText -Key "LblAllCategories") })
    foreach ($c in ($RawCategories | Sort-Object)) {
        $list += [PSCustomObject]@{ RawKey = $c; Display = (Get-WinForgeCategoryText -RawCategory $c) }
    }
    return $list
}

function Get-WinForgeSearchFilterState {
    param([string]$TextBoxName, [string]$HintName, [string]$ComboName = "")
    $search = if ($sync.Controls[$TextBoxName]) { $sync.Controls[$TextBoxName].Text.Trim() } else { "" }
    if ($sync.Controls[$HintName]) {
        $sync.Controls[$HintName].Visibility = if ([string]::IsNullOrEmpty($search)) { "Visible" } else { "Collapsed" }
    }
    $catKey = "__ALL__"
    if ($ComboName -and $sync.Controls[$ComboName] -and $sync.Controls[$ComboName].SelectedItem -and $sync.Controls[$ComboName].SelectedItem.RawKey) {
        $catKey = $sync.Controls[$ComboName].SelectedItem.RawKey
    }
    return [PSCustomObject]@{ Search = $search; CategoryKey = $catKey }
}

function Initialize-WinForgeCatalogModels {
    $palNeutral = Get-WinForgeStatusPalette "neutral"
    $palWarn = Get-WinForgeStatusPalette "warn"

    Initialize-WinForgeAppsCatalog

    $debItems = @()
    foreach ($d in $sync.configs.appx_debloat) {
        $sKey = if ($d.Recommendation -eq "caution") { "StatusCaution" } else { "StatusSafe" }
        $pal = if ($d.Recommendation -eq "caution") { $palWarn } else { $palNeutral }
        $rawPreId = $null
        $descDisplay = $d.Description
        if ($d.Description -match '^Windows built-in or pre-installed package \((.+)\)\.$') {
            $rawPreId = $Matches[1]
            $descDisplay = Get-WinForgeText -Key "DescPreinstalledApp" -FormatArgs @($rawPreId)
        }
        $debItems += [PSCustomObject]@{
            PackageId          = $d.PackageId
            Name               = $d.Name
            Category           = $d.Category
            CategoryDisplay    = Get-WinForgeCategoryText -RawCategory $d.Category
            Description        = $d.Description
            DescriptionDisplay = $descDisplay
            RawPreinstalledId  = $rawPreId
            Recommendation     = $d.Recommendation
            SelectedByDefault  = [bool]$d.SelectedByDefault
            IsSelected         = [bool]$d.SelectedByDefault
            StatusKey          = $sKey
            StatusLabel        = Get-WinForgeText -Key $sKey
            StatusBg           = $pal.Bg
            StatusDot          = $pal.Dot
            StatusFg           = $pal.Fg
        }
    }
    $sync.DebloatItems = $debItems

    $tweakItems = @()
    $twCats = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($tw in $sync.configs.tweaks) {
        $null = $twCats.Add($tw.Category)
        $tweakItems += [PSCustomObject]@{
            Id              = $tw.Id
            Title           = $tw.Title
            Category        = $tw.Category
            CategoryDisplay = Get-WinForgeCategoryText -RawCategory $tw.Category
            Description     = $tw.Description
            DefaultSelected = [bool]$tw.DefaultSelected
            IsSelected      = [bool]$tw.DefaultSelected
            StateKey        = "StatusUnchecked"
            StateLabel      = Get-WinForgeText -Key "StatusUnchecked"
            StateBg         = $palNeutral.Bg
            StateDot        = $palNeutral.Dot
            StateFg         = $palNeutral.Fg
            Raw             = $tw
        }
    }
    $sync.TweakItems = $tweakItems
    $sync.TweakCatItems = New-WinForgeCategoryFilterList -RawCategories $twCats
}

function Update-WinForgeSelectionCounter {
    <# Updates a header selection counter TextBlock using the localized LblSelectedCount format. #>
    param([string]$ControlName, [int]$Count)
    if ($sync.Controls[$ControlName]) {
        $sync.Controls[$ControlName].Text = Get-WinForgeText -Key "LblSelectedCount" -FormatArgs @($Count)
    }
}

function Update-WinForgeDebloatSelectionCount {
    if (-not $sync.DebloatItems) { return }
    $odExtra = if ($sync.Controls["ChkQueueOneDrive"] -and $sync.Controls["ChkQueueOneDrive"].IsChecked) { 1 } else { 0 }
    $count = @($sync.DebloatItems | Where-Object { $_.IsSelected }).Count + $odExtra
    Update-WinForgeSelectionCounter -ControlName "TxtDebloatSelectionCount" -Count $count
}

function Update-WinForgeTweakSelectionCount {
    if (-not $sync.TweakItems) { return }
    $count = @($sync.TweakItems | Where-Object { $_.IsSelected }).Count
    Update-WinForgeSelectionCounter -ControlName "TxtTweakSelectionCount" -Count $count
}

function Sync-WinForgeOneDriveBadge {
    if (-not ($sync.Controls["BadgeOneDriveState"] -and $sync.Controls["TxtOneDriveState"])) { return }
    $hasOd = [bool]$sync.OneDrivePresent
    $key = if ($hasOd) { "StatusInstalled" } else { "StatusAbsent" }
    $pal = if ($hasOd) { Get-WinForgeStatusPalette "info" } else { Get-WinForgeStatusPalette "neutral" }
    $bc = [System.Windows.Media.BrushConverter]::new()
    $sync.Controls["BadgeOneDriveState"].Background = $bc.ConvertFromString($pal.Bg)
    $sync.Controls["TxtOneDriveState"].Foreground = $bc.ConvertFromString($pal.Fg)
    $sync.Controls["TxtOneDriveState"].Text = Get-WinForgeText -Key $key
}

function Update-WinForgeDebloatView {
    if (-not $sync.DebloatItems) { return }
    if (-not ($sync.Controls -and $sync.Controls["LstDebloat"])) { return }
    $q = (Get-WinForgeSearchFilterState -TextBoxName "TxtDebloatSearch" -HintName "HintDebloatSearch").Search
    $instOnly = [bool]($sync.Controls["ChkDebloatInstalledOnly"] -and $sync.Controls["ChkDebloatInstalledOnly"].IsChecked)
    $selOnly = [bool]($sync.Controls["ChkDebloatSelectedOnly"] -and $sync.Controls["ChkDebloatSelectedOnly"].IsChecked)

    $filtered = @($sync.DebloatItems | Where-Object {
        (-not $instOnly -or $_.StatusKey -eq "StatusInstalled") -and
        (-not $selOnly -or $_.IsSelected) -and
        ([string]::IsNullOrWhiteSpace($q) -or $_.Name -like "*$q*" -or $_.PackageId -like "*$q*" -or $_.Category -like "*$q*" -or $_.CategoryDisplay -like "*$q*" -or $_.DescriptionDisplay -like "*$q*")
    })
    $sync.Controls["LstDebloat"].ItemsSource = $filtered
    Update-WinForgeDebloatSelectionCount
}

function Update-WinForgeTweaksView {
    if (-not $sync.TweakItems) { return }
    if (-not ($sync.Controls -and $sync.Controls["LstTweaks"])) { return }
    $st = Get-WinForgeSearchFilterState -TextBoxName "TxtTweakSearch" -HintName "HintTweakSearch" -ComboName "CmbTweakCategory"
    $q = $st.Search; $ck = $st.CategoryKey
    $selOnly = [bool]($sync.Controls["ChkTweaksSelectedOnly"] -and $sync.Controls["ChkTweaksSelectedOnly"].IsChecked)

    $filtered = @($sync.TweakItems | Where-Object {
        (-not $selOnly -or $_.IsSelected) -and
        ($ck -eq "__ALL__" -or $_.Category -eq $ck) -and
        ([string]::IsNullOrWhiteSpace($q) -or $_.Title -like "*$q*" -or $_.Description -like "*$q*")
    })
    $sync.Controls["LstTweaks"].ItemsSource = $filtered
    Update-WinForgeTweakSelectionCount
}

function Set-WinForgeStepScanning {
    <# Tracks active background scans per wizard step (1..4) to prevent entering scanning steps early. #>
    param([int]$StepIndex, [bool]$IsScanning)
    if (-not $sync.StepScanning) { $sync.StepScanning = @{} }
    $sync.StepScanning[$StepIndex] = $IsScanning
}

function Start-WinForgeAutoAppsScan {
    param([switch]$SmartSelect)
    Set-WinForgeStepScanning -StepIndex 1 -IsScanning $true
    $doSmart = [bool]$SmartSelect
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ DoSmart = $doSmart } -ScriptBlock {
        param([bool]$DoSmart)
        $wSet = Get-WinForgeInstalledWingetIds
        $extra = @{}
        try {
            $dxVer = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\DirectX" -ErrorAction SilentlyContinue).Version
            if ($dxVer) { $extra["directx"] = $true }
            foreach ($archPath in @(
                @{ Ids = @("vc2015_64", "vcredist14");     Paths = @("HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64") },
                @{ Ids = @("vc2015_32", "vcredist14_x86"); Paths = @("HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x86", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x86") }
            )) {
                foreach ($p in $archPath.Paths) {
                    $vc = Get-ItemProperty $p -ErrorAction SilentlyContinue
                    if ($vc -and $vc.Installed -eq 1) {
                        foreach ($k in $archPath.Ids) { $extra[$k] = $true }
                        break
                    }
                }
            }
            $dnBase = Join-Path $env:ProgramFiles "dotnet\shared\Microsoft.WindowsDesktop.App"
            if (Test-Path -LiteralPath $dnBase) {
                $dnDirs = Get-ChildItem -LiteralPath $dnBase -Directory -ErrorAction SilentlyContinue
                if ($dnDirs | Where-Object { $_.Name -match '^8\.' }) { $extra["dotnet8"] = $true }
                if ($dnDirs | Where-Object { $_.Name -match '^9\.' }) { $extra["dotnet9"] = $true }
            }
        } catch { }
        return @{ WingetSet = $wSet; ExtraInstalled = $extra; Smart = $DoSmart }
    } -OnComplete {
        param($res)
        Set-WinForgeStepScanning -StepIndex 1 -IsScanning $false
        $installedSet = $res.WingetSet
        $extraMap = if ($res.ExtraInstalled) { $res.ExtraInstalled } else { @{} }
        $doS = [bool]$res.Smart
        $pOk = Get-WinForgeStatusPalette "positive"
        $pNeu = Get-WinForgeStatusPalette "neutral"
        $pWarn = Get-WinForgeStatusPalette "warn"

        foreach ($item in $sync.AppItems) {
            $lookup = (Resolve-WinForgeWingetTarget -RawId $item.WingetId).LookupId
            $isInst = ($lookup -and $installedSet.Contains($lookup)) -or [bool]$extraMap[$item.Id]
            if ($isInst) {
                $item.StatusKey = "StatusInstalled"
                $item.StatusLabel = Get-WinForgeText -Key "StatusInstalled"
                $item.StatusBg = $pOk.Bg; $item.StatusDot = $pOk.Dot; $item.StatusFg = $pOk.Fg
                if ($doS -and (-not $sync.UserTouchedApps)) { $item.IsSelected = $false }
            } else {
                $item.StatusKey = "StatusAvailable"
                $item.StatusLabel = Get-WinForgeText -Key "StatusAvailable"
                $item.StatusBg = $pNeu.Bg; $item.StatusDot = $pNeu.Dot; $item.StatusFg = $pNeu.Fg
            }
        }
        Update-WinForgeAppsView

        if ($sync.RuntimeItems) {
            foreach ($r in $sync.RuntimeItems) {
                $lookupRt = (Resolve-WinForgeWingetTarget -RawId $r.WingetId).LookupId
                $isRtInst = ($lookupRt -and $installedSet.Contains($lookupRt)) -or [bool]$extraMap[$r.Id]
                if ($isRtInst) {
                    $r.StatusKey = "StatusInstalled"
                    $r.StatusLabel = Get-WinForgeText -Key "StatusInstalled"
                    $r.StatusBg = $pOk.Bg; $r.StatusDot = $pOk.Dot; $r.StatusFg = $pOk.Fg
                } else {
                    $r.StatusKey = "StatusRecommended"
                    $r.StatusLabel = Get-WinForgeText -Key "StatusRecommended"
                    $r.StatusBg = $pWarn.Bg; $r.StatusDot = $pWarn.Dot; $r.StatusFg = $pWarn.Fg
                }
            }
            if ($sync.Controls["LstRuntimes"]) { $sync.Controls["LstRuntimes"].Items.Refresh() }
        }
        Sync-WinForgeRuntimeSelection -FromApps
        New-WinForgeHomeProfiles
        if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Auto-detected $($installedSet.Count) installed Winget packages."
    }
}

function Start-WinForgeAutoDebloatScan {
    param([switch]$SmartSelect)
    Set-WinForgeStepScanning -StepIndex 3 -IsScanning $true
    $doSmart = [bool]$SmartSelect
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ DoSmart = $doSmart } -ScriptBlock {
        param([bool]$DoSmart)
        return @{ Set = (Get-WinForgeInstalledAppxSet); HasOneDrive = (Test-WinForgeOneDrivePresent); Smart = $DoSmart }
    } -OnComplete {
        param($res)
        Set-WinForgeStepScanning -StepIndex 3 -IsScanning $false
        $set = $res.Set
        $sync.InstalledAppxSet = $set
        $sync.OneDrivePresent = [bool]$res.HasOneDrive
        Sync-WinForgeOneDriveBadge
        $doS = $res.Smart
        $pInfo = Get-WinForgeStatusPalette "info"
        $pW = Get-WinForgeStatusPalette "warn"
        $pNeu = Get-WinForgeStatusPalette "neutral"
        $presentCount = 0
        foreach ($d in $sync.DebloatItems) {
            $isPresent = $set.Contains($d.PackageId)
            if ($isPresent) {
                $presentCount++
                $d.StatusKey = "StatusInstalled"
                $d.StatusLabel = Get-WinForgeText -Key "StatusInstalled"
                $pal = if ($d.Recommendation -eq "caution") { $pW } else { $pInfo }
                $d.StatusBg = $pal.Bg; $d.StatusDot = $pal.Dot; $d.StatusFg = $pal.Fg
            } else {
                $d.StatusKey = "StatusAbsent"
                $d.StatusLabel = Get-WinForgeText -Key "StatusAbsent"
                $d.StatusBg = $pNeu.Bg; $d.StatusDot = $pNeu.Dot; $d.StatusFg = $pNeu.Fg
            }
            if ($doS -and (-not $sync.UserOverrodeSelections)) {
                $d.IsSelected = ($isPresent -and $d.SelectedByDefault)
            } elseif (-not $isPresent) {
                $d.IsSelected = $false
            }
        }
        Update-WinForgeDebloatView
        if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Auto-scanned Appx packages ($presentCount catalog matches present)."
    }
}

function Start-WinForgeAutoTweaksScan {
    param([switch]$SmartSelect)
    Set-WinForgeStepScanning -StepIndex 4 -IsScanning $true
    $doSmart = [bool]$SmartSelect
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ DoSmart = $doSmart } -ScriptBlock {
        param([bool]$DoSmart)
        $map = @{}
        foreach ($tw in $sync.configs.tweaks) { $map[$tw.Id] = Test-WinForgeTweakState -Tweak $tw }
        return @{ Map = $map; Smart = $DoSmart }
    } -OnComplete {
        param($res)
        Set-WinForgeStepScanning -StepIndex 4 -IsScanning $false
        $stateMap = $res.Map
        $doS = $res.Smart
        $pOk = Get-WinForgeStatusPalette "positive"
        $pNeu = Get-WinForgeStatusPalette "neutral"
        $appliedCount = 0
        foreach ($t in $sync.TweakItems) {
            $st = $stateMap[$t.Id]
            $isApp = ($st -eq "Applied")
            if ($isApp) { $appliedCount++ }
            $sk = if ($isApp) { "StatusApplied" } else { "StatusDefault" }
            $pal = if ($isApp) { $pOk } else { $pNeu }
            $t.StateKey = $sk
            $t.StateLabel = Get-WinForgeText -Key $sk
            $t.StateBg = $pal.Bg; $t.StateDot = $pal.Dot; $t.StateFg = $pal.Fg
        }
        if ($doS -and (-not $sync.UserOverrodeSelections) -and $sync.SelectedHomeProfile) {
            Set-WinForgePresetSelections -ProfileKey $sync.SelectedHomeProfile -InitialSync
        } else {
            if ($doS) {
                foreach ($t in $sync.TweakItems) {
                    if ($t.StateKey -eq "StatusApplied") { $t.IsSelected = $false }
                }
            }
            Update-WinForgeTweaksView
            Sync-WinForgeDriverGuardCheckbox
        }
        New-WinForgeHomeProfiles
        if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        Write-WinForgeLog -Level "OK" -Component "Tweaks" -Message "Auto-scanned $($sync.TweakItems.Count) registry tweaks ($appliedCount already applied)."
    }
}

function Update-WinForgeGpuCards {
    param([switch]$CheckWindowsUpdate)

    Set-WinForgeStepScanning -StepIndex 2 -IsScanning $true
    $jobName = Get-WinForgeText -Key "StatusWorking"
    $null = Start-WinForgeJob -JobName $jobName -Parameters @{ DoWU = [bool]$CheckWindowsUpdate } -ScriptBlock {
        param([bool]$DoWU)
        Get-WinForgeGpuDiagnostics -CheckWindowsUpdate:$DoWU
    } -OnComplete {
        param($gpus)
        Set-WinForgeStepScanning -StepIndex 2 -IsScanning $false
        $sync.LastGpuList = @($gpus)
        New-WinForgeLocalizedGpuCards
    }
}

# === Module: UI.Wizard.ps1 ===
# WinForge UI Wizard & Orchestration - Step Navigation, Home Profiles, Localization Sync, Review & Apply

function Test-WinForgeStepReady {
    <# Returns whether a wizard step's background scan has finished (Home is always ready; Step 2 includes Apps/Runtime scan; Step 5 waits for Steps 1..4). #>
    param([int]$StepIndex)

    if (-not $sync.StepScanning -or $StepIndex -le 0) { return $true }
    if ($StepIndex -ge 5) {
        foreach ($k in @(1, 2, 3, 4)) {
            if ($sync.StepScanning[$k]) { return $false }
        }
        return $true
    }
    if ($StepIndex -eq 2) {
        return (-not ([bool]$sync.StepScanning[2] -or [bool]$sync.StepScanning[1]))
    }
    return (-not [bool]$sync.StepScanning[$StepIndex])
}

function Set-WinForgeWizardStep {
    param([int]$StepIndex)

    $clamped = [Math]::Max(0, [Math]::Min(5, $StepIndex))
    if (-not (Test-WinForgeStepReady -StepIndex $clamped)) {
        if ($sync.StatusText) {
            $sync.StatusText.Text = Get-WinForgeText -Key "MsgStepScanningWait"
        }
        return
    }
    $sync.CurrentWizardStep = $clamped

    if ($sync.Controls["MainTabs"]) {
        $sync.Controls["MainTabs"].SelectedIndex = $clamped
    }
    if ($sync.Controls["WizardNavBar"]) {
        $sync.Controls["WizardNavBar"].Visibility = if ($clamped -eq 0) {
            [System.Windows.Visibility]::Collapsed
        } else {
            [System.Windows.Visibility]::Visible
        }
    }
    if ($sync.Controls["BtnWizardNext"]) {
        $sync.Controls["BtnWizardNext"].Visibility = if ($clamped -ge 5) {
            [System.Windows.Visibility]::Collapsed
        } else {
            [System.Windows.Visibility]::Visible
        }
    }

    if ($clamped -ge 1) {
        $bc = [System.Windows.Media.BrushConverter]::new()
        $bActive = $bc.ConvertFromString("#4CC2FF")
        $bDone = $bc.ConvertFromString("#2563EB")
        $bIdle = $bc.ConvertFromString("#3B3B45")
        for ($i = 1; $i -le 5; $i++) {
            $dot = $sync.Controls["StepDot$i"]
            if ($dot) {
                $dot.Fill = if ($i -eq $clamped) { $bActive } elseif ($i -lt $clamped) { $bDone } else { $bIdle }
            }
        }
        $stepKeyMap = @{
            1 = "StepAppsTitle"
            2 = "StepGpuTitle"
            3 = "StepCleanupTitle"
            4 = "StepTweaksTitle"
            5 = "StepReviewTitle"
        }
        if ($sync.Controls["TxtWizardStepLabel"]) {
            $sTitle = Get-WinForgeText -Key $stepKeyMap[$clamped]
            $sync.Controls["TxtWizardStepLabel"].Text = Get-WinForgeText -Key "LblWizardStep" -FormatArgs @($clamped, 5, $sTitle)
        }
        if ($clamped -eq 5) {
            Update-WinForgeReviewSummary
        }
    }
}

function Set-WinForgePresetSelections {
    param(
        [string]$ProfileKey,
        [switch]$InitialSync
    )

    if ([string]::IsNullOrWhiteSpace($ProfileKey) -or $ProfileKey -eq "Custom") { return }
    $preset = Resolve-WinForgePreset -PresetKey $ProfileKey
    if (-not $preset) { return }
    if (-not $InitialSync) { $sync.UserOverrodeSelections = $true }

    if ($sync.AppItems -and (-not ($InitialSync -and $sync.UserTouchedApps))) {
        foreach ($a in $sync.AppItems) {
            $a.IsSelected = (($preset.Apps -contains $a.Id) -and ($a.StatusKey -ne "StatusInstalled"))
        }
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppsView
    }
    if ($sync.TweakItems) {
        $isDesktop = ($sync.LastTelemetry -and (-not $sync.LastTelemetry.HasBattery))
        foreach ($t in $sync.TweakItems) {
            $want = ($preset.Tweaks -contains $t.Id)
            if ($ProfileKey -eq "DeveloperWorkstation" -and $t.Id -eq "WinForge_UltimatePerformance" -and $isDesktop) {
                $want = $true
            }
            $t.IsSelected = ($want -and ($t.StateKey -ne "StatusApplied"))
        }
        Update-WinForgeTweaksView
        Sync-WinForgeDriverGuardCheckbox
    }
    if ($sync.DebloatItems) {
        foreach ($d in $sync.DebloatItems) {
            $isPres = if ($sync.InstalledAppxSet) { $sync.InstalledAppxSet.Contains($d.PackageId) } else { $true }
            $d.IsSelected = ($preset.DebloatDefaultSafe -and $d.SelectedByDefault -and $isPres)
        }
        Update-WinForgeDebloatView
    }
    Write-WinForgeLog -Level "OK" -Component "Profile" -Message "Selected profile '$($preset.Name)'."
}

function New-WinForgeHomeProfiles {
    $metaMap = [ordered]@{
        "EssentialFresh"       = @{ Keys = @("PresetEssentialTitle", "PresetEssentialDesc", "PresetStandardBadge"); Icon = [char]0xE71D; Accent = "#4CC2FF"; Bg = "#162436"; Border = "#264873" }
        "DeveloperWorkstation" = @{ Keys = @("PresetDevTitle", "PresetDevDesc", "PresetDevBadge");             Icon = [char]0xE943; Accent = "#A78BFA"; Bg = "#221C35"; Border = "#443670" }
    }
    if (-not $sync.SelectedHomeProfile -or -not $metaMap.Contains($sync.SelectedHomeProfile)) {
        $sync.SelectedHomeProfile = "EssentialFresh"
    }

    $models = @()
    foreach ($k in $metaMap.Keys) {
        $v = Resolve-WinForgePreset -PresetKey $k
        if (-not $v) { continue }
        $m = $metaMap[$k]
        $isSel = ($sync.SelectedHomeProfile -eq $k)
        $appCnt = $v.Apps.Count
        if ($sync.AppItems -and (-not ($sync.StepScanning -and $sync.StepScanning[1]))) {
            $appCnt = @($sync.AppItems | Where-Object { ($v.Apps -contains $_.Id) -and ($_.StatusKey -ne "StatusInstalled") }).Count
        }
        $twCnt = $v.Tweaks.Count
        if ($sync.TweakItems -and (-not ($sync.StepScanning -and $sync.StepScanning[4]))) {
            $twCnt = @($sync.TweakItems | Where-Object { ($v.Tweaks -contains $_.Id) -and ($_.StateKey -ne "StatusApplied") }).Count
        }
        $models += [PSCustomObject]@{
            Key           = $k
            Name          = Get-WinForgeText -Key $m.Keys[0]
            Description   = Get-WinForgeText -Key $m.Keys[1]
            RoleBadge     = Get-WinForgeText -Key $m.Keys[2]
            Summary       = Get-WinForgeText -Key "LblPresetMeta" -FormatArgs @($appCnt, $twCnt)
            IconGlyph     = [string]$m.Icon
            AccentColor   = $m.Accent
            BadgeBg       = $m.Bg
            BadgeBorder   = $m.Border
            CardBg        = if ($isSel) { "#1D2430" } else { "#1F1F23" }
            CardBorder    = if ($isSel) { "#4CC2FF" } else { "#2C2C33" }
            RingBrush     = if ($isSel) { "#4CC2FF" } else { "#4C4C58" }
            DotVisibility = if ($isSel) { "Visible" } else { "Collapsed" }
        }
    }

    if ($sync.Controls["HomeProfileItems"]) {
        $sync.Controls["HomeProfileItems"].ItemsSource = $models
    }
}

function Select-WinForgeHomeProfile {
    param(
        [Parameter(Mandatory = $true)][string]$ProfileKey,
        [switch]$InitialSync
    )
    $sync.SelectedHomeProfile = $ProfileKey
    New-WinForgeHomeProfiles
    Set-WinForgePresetSelections -ProfileKey $ProfileKey -InitialSync:$InitialSync
}

function New-WinForgeLocalizedGpuCards {
    if (-not $sync.LastGpuList) { return }
    $prevTools = @{}
    $prevDdu = @{}
    if ($sync.GpuCardsModel) {
        foreach ($old in $sync.GpuCardsModel) {
            $prevTools[$old.Name] = [bool]$old.QueuePrimaryTool
            $prevDdu[$old.Name] = [bool]$old.QueueDdu
        }
    }

    $cards = @()
    $lblVer = Get-WinForgeText -Key "GpuDriverVer"
    $lblDate = Get-WinForgeText -Key "GpuDriverDate"
    $lblInf = Get-WinForgeText -Key "GpuInfVram"
    $lblWu = Get-WinForgeText -Key "GpuWinUpdate"
    $btnPortal = Get-WinForgeText -Key "BtnOpenDriverPortal"
    $btnTool = Get-WinForgeText -Key "BtnInstallDriverTool"
    $btnDdu = Get-WinForgeText -Key "BtnInstallDdu"
    $daysShort = Get-WinForgeText -Key "LblDaysShort"

    foreach ($g in $sync.LastGpuList) {
        $pal = switch ($g.StatusKey) {
            "StatusGpuOk"      { Get-WinForgeStatusPalette "positive" }
            "StatusGpuUpdate"  { Get-WinForgeStatusPalette "warn" }
            "StatusGpuMissing" { Get-WinForgeStatusPalette "danger" }
            default            { Get-WinForgeStatusPalette "neutral" }
        }
        $primaryTool = if ($g.PrimaryTool) { $g.PrimaryTool } else { "TechPowerUp.GPU-Z" }
        $cards += [PSCustomObject]@{
            Name              = $g.Name
            VendorTag         = if ($g.VendorId) { "VEN_$($g.VendorId) / DEV_$($g.DeviceId)" } else { $g.VendorName }
            DriverDisplay     = if ($g.FriendlyVersion -ne $g.DriverVersion) { "$($g.FriendlyVersion) ($($g.DriverVersion))" } else { $g.DriverVersion }
            DriverDateDisplay = if ($g.DriverAgeDays -ge 0) { "$($g.DriverDate) ($($g.DriverAgeDays)$daysShort)" } else { $g.DriverDate }
            InfAndVram        = "{0} / {1} MB" -f $(if ($g.InfName) { $g.InfName } else { "N/A" }), $g.VRAMMB
            WindowsUpdateInfo = Get-WinForgeText -Key $g.WuKey -FormatArgs $g.WuArgs
            Recommendation    = Get-WinForgeText -Key $g.RecKey -FormatArgs $g.RecArgs
            PortalUrl         = $g.PortalUrl
            PrimaryToolId     = $primaryTool
            QueuePrimaryTool  = if ($prevTools.ContainsKey($g.Name)) { $prevTools[$g.Name] } else { $false }
            QueueDdu          = if ($prevDdu.ContainsKey($g.Name)) { $prevDdu[$g.Name] } else { $false }
            StatusBadge       = Get-WinForgeText -Key $g.StatusKey
            BadgeBg           = $pal.Bg; BadgeBorder = $pal.Dot; BadgeDot = $pal.Dot; BadgeFg = $pal.Fg
            LblDriverVer      = $lblVer; LblDriverDate = $lblDate; LblInfVram = $lblInf; LblWinUpdate = $lblWu
            BtnPortalText     = $btnPortal; BtnToolText = $btnTool; BtnDduText = $btnDdu
        }
    }
    $sync.GpuCardsModel = $cards
    $sync.Controls["LstGpus"].ItemsSource = $cards
}

function Sync-WinForgeDriverGuardCheckbox {
    $chk = $sync.Controls["ChkBlockWuDrivers"]
    if (-not $chk -or -not $sync.TweakItems) { return }
    $tw = $sync.TweakItems | Where-Object { $_.Id -eq "FC_DoNotncludeDriversinUpdates" } | Select-Object -First 1
    if ($tw) {
        $chk.IsChecked = ($tw.IsSelected -or $tw.StateKey -eq "StatusApplied")
        $chk.IsEnabled = ($tw.StateKey -ne "StatusApplied")
    }
}

function New-WinForgeLocalizedRuntimes {
    if (-not ($sync.configs.gpu_drivers -and $sync.configs.gpu_drivers.CoreRuntimes)) { return }
    $pWarn = Get-WinForgeStatusPalette "warn"
    if (-not $sync.RuntimeItems) {
        $rtItems = @()
        foreach ($r in $sync.configs.gpu_drivers.CoreRuntimes) {
            $rtItems += [PSCustomObject]@{
                Id          = $r.Id
                Name        = $r.Name
                WingetId    = $r.WingetId
                RequiredFor = $r.RequiredFor
                IsSelected  = $false
                StatusKey   = "StatusRecommended"
                StatusLabel = Get-WinForgeText -Key "StatusRecommended"
                StatusBg    = $pWarn.Bg; StatusDot = $pWarn.Dot; StatusFg = $pWarn.Fg
            }
        }
        $sync.RuntimeItems = $rtItems
    } else {
        foreach ($r in $sync.RuntimeItems) { $r.StatusLabel = Get-WinForgeText -Key $r.StatusKey }
    }
    $sync.Controls["LstRuntimes"].ItemsSource = $sync.RuntimeItems
    $sync.Controls["LstRuntimes"].Items.Refresh()
}

function Update-WinForgeCategoryComboDisplay {
    param([string]$ComboName, [object[]]$CatItems)
    if (-not ($sync.Controls[$ComboName] -and $CatItems)) { return }
    $selIdx = [Math]::Max(0, $sync.Controls[$ComboName].SelectedIndex)
    $CatItems[0].Display = Get-WinForgeText -Key "LblAllCategories"
    for ($i = 1; $i -lt $CatItems.Count; $i++) {
        $CatItems[$i].Display = Get-WinForgeCategoryText -RawCategory $CatItems[$i].RawKey
    }
    $sync.Controls[$ComboName].Items.Refresh()
    $sync.Controls[$ComboName].SelectedIndex = $selIdx
}

function Update-WinForgeLocalizedDynamicContent {
    New-WinForgeHomeProfiles
    New-WinForgeLocalizedGpuCards
    New-WinForgeLocalizedRuntimes

    if ($sync.Controls["CmbDnsProvider"] -and $sync.DnsItems) {
        $selIdx = [Math]::Max(0, $sync.Controls["CmbDnsProvider"].SelectedIndex)
        foreach ($dItem in $sync.DnsItems) {
            if ($dItem.RawKey -eq "__KEEP__") { $dItem.Display = Get-WinForgeText -Key "DnsKeepCurrent" }
            elseif ($dItem.RawKey -eq "__DHCP__") { $dItem.Display = Get-WinForgeText -Key "DnsResetDhcp" }
        }
        $sync.Controls["CmbDnsProvider"].Items.Refresh()
        $sync.Controls["CmbDnsProvider"].SelectedIndex = $selIdx
    }

    Update-WinForgeCategoryComboDisplay -ComboName "CmbAppCategory" -CatItems $sync.AppCatItems
    Update-WinForgeCategoryComboDisplay -ComboName "CmbTweakCategory" -CatItems $sync.TweakCatItems

    if ($sync.AppItems) {
        foreach ($a in $sync.AppItems) {
            $a.StatusLabel = Get-WinForgeText -Key $a.StatusKey
            $a.CategoryDisplay = Get-WinForgeCategoryText -RawCategory $a.Category
        }
        Update-WinForgeAppsView
    }
    if ($sync.DebloatItems) {
        foreach ($d in $sync.DebloatItems) {
            $d.StatusLabel = Get-WinForgeText -Key $d.StatusKey
            $d.CategoryDisplay = Get-WinForgeCategoryText -RawCategory $d.Category
            if ($d.RawPreinstalledId) {
                $d.DescriptionDisplay = Get-WinForgeText -Key "DescPreinstalledApp" -FormatArgs @($d.RawPreinstalledId)
            }
        }
        Update-WinForgeDebloatView
    }
    if ($sync.TweakItems) {
        foreach ($t in $sync.TweakItems) {
            $t.StateLabel = Get-WinForgeText -Key $t.StateKey
            $t.CategoryDisplay = Get-WinForgeCategoryText -RawCategory $t.Category
        }
        Update-WinForgeTweaksView
    }

    if ($sync.LastTelemetry) {
        $sync.Controls["TxtAdminBadge"].Text = if ($sync.LastTelemetry.IsAdmin) { Get-WinForgeText -Key "BadgeAdmin" } else { Get-WinForgeText -Key "BadgeStandardUser" }
        $sync.Controls["TelWinget"].Text = if ($sync.LastTelemetry.WingetReady) { Get-WinForgeText -Key "TelWingetReady" } else { Get-WinForgeText -Key "TelWingetMissing" }
    }
    Sync-WinForgeOneDriveBadge
    if ($sync.Controls["BorderLogContainer"] -and $sync.Controls["BtnToggleLogs"]) {
        $isVis = ($sync.Controls["BorderLogContainer"].Visibility -eq [System.Windows.Visibility]::Visible)
        $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key $(if ($isVis) { "BtnHideLogs" } else { "BtnShowLogs" })
    }
    if ($null -ne $sync.CurrentWizardStep) {
        Set-WinForgeWizardStep $sync.CurrentWizardStep
    }
}

function Set-WinForgeReviewCard {
    param(
        [string]$CountCtrl,
        [string]$ListCtrl,
        [string[]]$Labels,
        [int]$MaxPreview = 6,
        [string]$NoneText
    )
    $count = if ($Labels) { $Labels.Count } else { 0 }
    if ($sync.Controls[$CountCtrl]) {
        $sync.Controls[$CountCtrl].Text = Get-WinForgeText -Key "LblQueuedCount" -FormatArgs @($count)
    }
    if ($sync.Controls[$ListCtrl]) {
        if ($count -eq 0) {
            $sync.Controls[$ListCtrl].Text = $NoneText
        } else {
            $text = (@($Labels | Select-Object -First $MaxPreview) -join ", ")
            if ($count -gt $MaxPreview) { $text += " (+$($count - $MaxPreview))" }
            $sync.Controls[$ListCtrl].Text = $text
        }
    }
}

function Get-WinForgeQueuedRuntimeItems {
    <# Returns selected Step 2 runtimes excluding packages already queued in Step 1 Apps. #>
    param([object[]]$SelectedApps = @())
    if (-not $sync.RuntimeItems) { return @() }
    $selPkgIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($sa in $SelectedApps) {
        $lk = (Resolve-WinForgeWingetTarget -RawId $sa.WingetId).PackageId
        if ($lk) { $null = $selPkgIds.Add($lk) }
    }
    $result = @()
    foreach ($r in $sync.RuntimeItems) {
        $rtPkg = (Resolve-WinForgeWingetTarget -RawId $r.WingetId).PackageId
        if ($r.IsSelected -and (-not $rtPkg -or -not $selPkgIds.Contains($rtPkg))) { $result += $r }
    }
    return $result
}

function Update-WinForgeReviewSummary {
    $noneTxt = Get-WinForgeText -Key "LblNoneQueued"

    $selApps = @($sync.AppItems | Where-Object { $_.IsSelected })
    $newApps = @($selApps | Where-Object { $_.StatusKey -ne "StatusInstalled" })
    $existingAppsCount = $selApps.Count - $newApps.Count
    $appLabels = @($selApps | ForEach-Object { $_.Name })
    Set-WinForgeReviewCard -CountCtrl "TxtReviewAppsCount" -ListCtrl "TxtReviewAppsList" -Labels $appLabels -MaxPreview 8 -NoneText $noneTxt
    if ($existingAppsCount -gt 0 -and $sync.Controls["TxtReviewAppsCount"]) {
        $sync.Controls["TxtReviewAppsCount"].Text = Get-WinForgeText -Key "LblAppsSummaryMixed" -FormatArgs @($newApps.Count, $existingAppsCount)
    }

    $gpuLabels = @()
    if ($sync.GpuCardsModel) {
        foreach ($g in $sync.GpuCardsModel) {
            if ($g.QueuePrimaryTool -and $g.PrimaryToolId) { $gpuLabels += $g.PrimaryToolId }
            if ($g.QueueDdu) { $gpuLabels += "DDU (Display Driver Uninstaller)" }
        }
    }
    foreach ($rt in (Get-WinForgeQueuedRuntimeItems -SelectedApps $selApps)) {
        $gpuLabels += $rt.Name
    }
    Set-WinForgeReviewCard -CountCtrl "TxtReviewGpuCount" -ListCtrl "TxtReviewGpuList" -Labels $gpuLabels -MaxPreview 6 -NoneText $noneTxt

    $cleanupLabels = @()
    if ($sync.Controls["ChkQueueOneDrive"] -and $sync.Controls["ChkQueueOneDrive"].IsChecked) {
        $cleanupLabels += "Microsoft OneDrive"
    }
    $cleanupLabels += @($sync.DebloatItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Name })
    Set-WinForgeReviewCard -CountCtrl "TxtReviewCleanupCount" -ListCtrl "TxtReviewCleanupList" -Labels $cleanupLabels -MaxPreview 6 -NoneText $noneTxt

    $selectedTweakItems = @($sync.TweakItems | Where-Object { $_.IsSelected })
    $tweakLabels = @($selectedTweakItems | ForEach-Object { $_.Title })
    $dnsSel = if ($sync.Controls["CmbDnsProvider"] -and $sync.Controls["CmbDnsProvider"].SelectedItem) { $sync.Controls["CmbDnsProvider"].SelectedItem } else { $null }
    if ($dnsSel -and $dnsSel.RawKey -and $dnsSel.RawKey -ne "__KEEP__") { $tweakLabels += "DNS: $($dnsSel.Display)" }
    Set-WinForgeReviewCard -CountCtrl "TxtReviewTweaksCount" -ListCtrl "TxtReviewTweaksList" -Labels $tweakLabels -MaxPreview 5 -NoneText $noneTxt

    if (-not $sync.UserTouchedRestartExplorer -and $sync.Controls["ChkRestartExplorer"]) {
        $hasShellTweak = @($selectedTweakItems | Where-Object { $_.Category -in @("Explorer", "Taskbar", "Appearance") }).Count -gt 0
        $sync.Controls["ChkRestartExplorer"].IsChecked = $hasShellTweak
    }

    $totalActions = $newApps.Count + $gpuLabels.Count + $cleanupLabels.Count + $tweakLabels.Count
    if ($sync.Controls["BtnApplyAllSetup"]) {
        $sync.Controls["BtnApplyAllSetup"].Content = Get-WinForgeText -Key "BtnApplyAllSetup" -FormatArgs @($totalActions)
        if (-not $sync.IsApplyingSetup) {
            $sync.Controls["BtnApplyAllSetup"].IsEnabled = ($totalActions -gt 0)
        }
    }
    if ($sync.Controls["BorderReviewAdminWarn"]) {
        $isAdm = if ($sync.LastTelemetry) { [bool]$sync.LastTelemetry.IsAdmin } else { Test-WinForgeAdmin }
        $sync.Controls["BorderReviewAdminWarn"].Visibility = if ($isAdm) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
        if ($sync.Controls["BtnReviewElevate"]) {
            $canElev = (-not $isAdm) -and $sync.EntryScriptPath -and (Test-Path -LiteralPath $sync.EntryScriptPath)
            $sync.Controls["BtnReviewElevate"].Visibility = if ($canElev) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
    }
}

function Get-WinForgeDiagnosticSummary {
    <# Builds a concise system hardware, profile, and queued-action summary for clipboard export. #>
    $tel = if ($sync.LastTelemetry) { $sync.LastTelemetry } else { Get-WinForgeSystemTelemetry }
    $osText = if ($tel) { "$($tel.OSCaption) ($($tel.OSBuild))" } else { "Windows" }
    $cpuText = if ($tel) { $tel.CPUName } else { "Unknown CPU" }
    $ramText = if ($tel) { "$($tel.RAMTotalGB) GB" } else { "-" }
    $psText = if ($tel) { "PS $($tel.PSVersion)" } else { "PS $($PSVersionTable.PSVersion)" }
    $prof = if ($sync.SelectedHomeProfile) { $sync.SelectedHomeProfile } else { "Custom" }

    $apps = @($sync.AppItems | Where-Object { $_.IsSelected -and $_.StatusKey -ne "StatusInstalled" } | ForEach-Object { $_.Name })
    $deb = @($sync.DebloatItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Name })
    $tw = @($sync.TweakItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Title })

    $lines = @(
        "=== WinForge Summary ===",
        "System : $osText | $cpuText | RAM: $ramText | $psText",
        "Profile: $prof | Locale: $($sync.CurrentLocale)",
        "Apps ($($apps.Count)): $(if ($apps.Count -gt 0) { $apps -join ', ' } else { 'None' })",
        "Cleanup ($($deb.Count)): $(if ($deb.Count -gt 0) { $deb -join ', ' } else { 'None' })",
        "Tweaks ($($tw.Count)): $(if ($tw.Count -gt 0) { $tw -join ', ' } else { 'None' })"
    )
    if ($sync.Controls -and $sync.Controls["TxtReviewResultDetail"] -and $sync.Controls["BorderReviewResult"] -and $sync.Controls["BorderReviewResult"].Visibility -eq [System.Windows.Visibility]::Visible) {
        $lines += "Result : $($sync.Controls['TxtReviewResultDetail'].Text)"
    }
    return ($lines -join [Environment]::NewLine)
}

function Set-WinForgeApplyButtonsEnabled {
    <# Prevents duplicate setup runs and toggles the inline Cancel button while a job is active. #>
    param([bool]$Enabled)
    $sync.IsApplyingSetup = (-not $Enabled)
    if ($Enabled) { $sync.CancelSetupRequested = $false }
    foreach ($btnName in @("BtnApplyAllSetup", "BtnHomeQuickApply")) {
        if ($sync.Controls[$btnName]) { $sync.Controls[$btnName].IsEnabled = $Enabled }
    }
    if ($sync.Controls["BtnCancelSetup"]) {
        $sync.Controls["BtnCancelSetup"].Visibility = if ($Enabled) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
        $sync.Controls["BtnCancelSetup"].IsEnabled = (-not $Enabled)
    }
}

function Confirm-WinForgeHomeQuickApply {
    <# Prompts with exact profile counts before overwriting current wizard selections. #>
    param([Parameter(Mandatory = $true)][string]$ProfileKey)
    $preset = Resolve-WinForgePreset -PresetKey $ProfileKey
    if (-not $preset) { return $false }

    $newApps = 0
    if ($sync.AppItems) {
        $newApps = @($sync.AppItems | Where-Object { ($preset.Apps -contains $_.Id) -and ($_.StatusKey -ne "StatusInstalled") }).Count
    } else {
        $newApps = $preset.Apps.Count
    }
    $cleanCnt = if ($sync.DebloatItems) {
        @($sync.DebloatItems | Where-Object {
            $isPres = if ($sync.InstalledAppxSet) { $sync.InstalledAppxSet.Contains($_.PackageId) } else { $true }
            ($preset.DebloatDefaultSafe -and $_.SelectedByDefault -and $isPres)
        }).Count
    } else { 0 }
    $twCnt = if ($sync.TweakItems) {
        $isDesktop = ($sync.LastTelemetry -and (-not $sync.LastTelemetry.HasBattery))
        @($sync.TweakItems | Where-Object {
            $w = ($preset.Tweaks -contains $_.Id) -or ($ProfileKey -eq "DeveloperWorkstation" -and $_.Id -eq "WinForge_UltimatePerformance" -and $isDesktop)
            $w -and ($_.StateKey -ne "StatusApplied")
        }).Count
    } else { $preset.Tweaks.Count }

    if (($newApps + $cleanCnt + $twCnt) -le 0) { return $false }
    if (-not $sync.Form) { return $true }
    $msg = Get-WinForgeText -Key "MsgConfirmApply" -FormatArgs @($newApps, 0, $cleanCnt, $twCnt)
    return ([System.Windows.MessageBox]::Show($sync.Form, $msg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -eq [System.Windows.MessageBoxResult]::Yes)
}

function Invoke-WinForgeQueuedSetup {
    param([switch]$SkipConfirm)

    if ($sync.IsApplyingSetup) { return }

    $selectedApps = @($sync.AppItems | Where-Object { $_.IsSelected })
    $appIds = @($selectedApps | ForEach-Object { $_.Id })
    $gpuWingetIds = @()
    if ($sync.GpuCardsModel) {
        foreach ($g in $sync.GpuCardsModel) {
            if ($g.QueuePrimaryTool -and $g.PrimaryToolId -and ($gpuWingetIds -notcontains $g.PrimaryToolId)) { $gpuWingetIds += $g.PrimaryToolId }
            if ($g.QueueDdu -and ($gpuWingetIds -notcontains "Guru3D.DisplayDriverUninstaller")) { $gpuWingetIds += "Guru3D.DisplayDriverUninstaller" }
        }
    }
    foreach ($r in (Get-WinForgeQueuedRuntimeItems -SelectedApps $selectedApps)) {
        if ($r.WingetId -and ($gpuWingetIds -notcontains $r.WingetId)) { $gpuWingetIds += $r.WingetId }
    }
    $debloatIds = @($sync.DebloatItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.PackageId })
    $tweakList = @($sync.TweakItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Raw })
    $removeOneDrive = [bool]($sync.Controls["ChkQueueOneDrive"] -and $sync.Controls["ChkQueueOneDrive"].IsChecked)
    $createRestore = [bool]($sync.Controls["ChkRestorePoint"] -and $sync.Controls["ChkRestorePoint"].IsChecked)
    $restartExp = [bool]($sync.Controls["ChkRestartExplorer"] -and $sync.Controls["ChkRestartExplorer"].IsChecked)
    $dnsSel = if ($sync.Controls["CmbDnsProvider"] -and $sync.Controls["CmbDnsProvider"].SelectedItem) { $sync.Controls["CmbDnsProvider"].SelectedItem.RawKey } else { "__KEEP__" }

    $newAppCnt = @($selectedApps | Where-Object { $_.StatusKey -ne "StatusInstalled" }).Count
    $cleanCnt = $debloatIds.Count + $(if ($removeOneDrive) { 1 } else { 0 })
    $tweakCnt = $tweakList.Count + $(if ($dnsSel -and $dnsSel -ne "__KEEP__") { 1 } else { 0 })
    if (($newAppCnt + $gpuWingetIds.Count + $cleanCnt + $tweakCnt) -le 0) { return }

    if (-not $SkipConfirm -and $sync.Form) {
        $confirmMsg = Get-WinForgeText -Key "MsgConfirmApply" -FormatArgs @($newAppCnt, $gpuWingetIds.Count, $cleanCnt, $tweakCnt)
        $ans = [System.Windows.MessageBox]::Show(
            $sync.Form,
            $confirmMsg,
            "WinForge",
            [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Question
        )
        if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }
    }

    $sync.CancelSetupRequested = $false
    Set-WinForgeApplyButtonsEnabled -Enabled $false

    if ($sync.Controls["BorderReviewResult"]) {
        $sync.Controls["BorderReviewResult"].Visibility = [System.Windows.Visibility]::Collapsed
    }

    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{
        AppIds = $appIds; GpuIds = $gpuWingetIds; DebloatIds = $debloatIds; Tweaks = $tweakList
        RemoveOneDrive = $removeOneDrive; CreateRestore = $createRestore; RestartExp = $restartExp; DnsMode = $dnsSel
    } -ScriptBlock {
        param($AppIds, $GpuIds, $DebloatIds, $Tweaks, $RemoveOneDrive, $CreateRestore, $RestartExp, $DnsMode)
        $appsOk = 0; $appsSkip = 0; $appsFail = 0; $twOk = 0; $twFail = 0; $debCount = 0; $otherFail = 0; $dnsChanged = $false; $offlineSkip = $false; $wingetReboot = $false

        $progTotal = @($Tweaks).Count + @($AppIds).Count + @($GpuIds).Count + $(if ($DnsMode -and $DnsMode -ne "__KEEP__") { 1 } else { 0 }) + $(if ($DebloatIds -and $DebloatIds.Count -gt 0) { 1 } else { 0 }) + $(if ($RemoveOneDrive) { 1 } else { 0 })
        $progCur = 0

        if ($CreateRestore) {
            if (-not (New-WinForgeRestorePoint)) { $otherFail++ }
        }
        if ($Tweaks -and $Tweaks.Count -gt 0 -and -not $sync.CancelSetupRequested) {
            $twMsg = Get-WinForgeText -Key "ProgressApplyingTweaks"
            foreach ($tw in $Tweaks) {
                if ($sync.CancelSetupRequested) {
                    Write-WinForgeLog -Level "WARN" -Component "Tweaks" -Message "Tweak application cancelled by user."
                    break
                }
                $progCur++
                Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "$twMsg ($($tw.Title))"
                if (Invoke-WinForgeTweak -Tweak $tw -Action "Apply") { $twOk++ } else { $twFail++ }
            }
        }
        if (-not $sync.CancelSetupRequested) {
            if ($DnsMode -eq "__DHCP__") {
                $progCur++
                Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "DNS -> DHCP"
                if (Invoke-WinForgePhysicalAdaptersDns -Reset) { $dnsChanged = $true } else { $otherFail++ }
            } elseif ($DnsMode -and $DnsMode -ne "__KEEP__") {
                $progCur++
                Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "DNS -> $DnsMode"
                if (Invoke-WinForgePhysicalAdaptersDns -ProviderName $DnsMode) { $dnsChanged = $true } else { $otherFail++ }
            }
        }
        if ($DebloatIds -and $DebloatIds.Count -gt 0 -and -not $sync.CancelSetupRequested) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message (Get-WinForgeText -Key "ProgressApplyingCleanup")
            $debCount = [int](Remove-WinForgeAppxPackages -PackageIds $DebloatIds)
        }
        if ($RemoveOneDrive -and -not $sync.CancelSetupRequested) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "OneDrive"
            if (Invoke-WinForgeOneDriveUninstall) { $debCount++ } else { $otherFail++ }
        }

        $needOnline = (($GpuIds -and $GpuIds.Count -gt 0) -or ($AppIds -and $AppIds.Count -gt 0))
        $hasNet = if ($needOnline -and -not $sync.CancelSetupRequested) { Test-WinForgeInternetConnection } else { $true }
        if ($sync.CancelSetupRequested) {
            $appsSkip += $AppIds.Count + $GpuIds.Count
        } elseif ($needOnline -and -not $hasNet) {
            $offlineSkip = $true
            $appsSkip += $AppIds.Count + $GpuIds.Count
            Write-WinForgeLog -Level "WARN" -Component "Network" -Message "No internet connection detected. Skipped online package downloads; local tweaks & cleanup finished."
        } else {
            if ($GpuIds -and $GpuIds.Count -gt 0) {
                if (-not (Test-WinForgeWinget)) { $null = Repair-WinForgeWinget }
                $gpuInstalled = Get-WinForgeInstalledWingetIds
                foreach ($pkg in $GpuIds) {
                    if ($sync.CancelSetupRequested) { break }
                    $progCur++
                    $norm = Resolve-WinForgeWingetTarget -RawId $pkg
                    Set-WinForgeProgress -Current $progCur -Total $progTotal -Message (Get-WinForgeText -Key "ProgressInstallingApp" -FormatArgs @($norm.PackageId))
                    if ($norm.LookupId -and $gpuInstalled.Contains($norm.LookupId)) {
                        Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Skipped '$($norm.PackageId)' - already installed."
                        $appsSkip++
                        continue
                    }
                    $code = Invoke-WinForgeWingetInstallById -RawId $pkg
                    if (Test-WinForgeWingetSuccessCode -ExitCode $code) {
                        if ($code -eq 3010) { $wingetReboot = $true }
                        $appsOk++
                    } else {
                        $appsFail++
                    }
                }
            }
            if ($AppIds -and $AppIds.Count -gt 0 -and -not $sync.CancelSetupRequested) {
                $appRes = Install-WinForgeApps -AppIds $AppIds -ProgressOffset $progCur -ProgressTotal $progTotal
                $progCur += $AppIds.Count
                if ($appRes) {
                    $appsOk += $appRes.Installed
                    $appsSkip += $appRes.Skipped
                    $appsFail += $appRes.Failed
                    if ($appRes.RebootRequired) { $wingetReboot = $true }
                }
            }
        }

        Send-WinForgeShellSettingChange
        if ($RestartExp -and -not $sync.CancelSetupRequested) { Restart-WinForgeExplorer }
        $wasCancelled = [bool]$sync.CancelSetupRequested
        if ($wasCancelled) {
            Write-WinForgeLog -Level "WARN" -Component "WinForge" -Message "Setup stopped after user cancellation request."
        } else {
            Write-WinForgeLog -Level "OK" -Component "WinForge" -Message "Queued workstation setup complete."
        }
        return [PSCustomObject]@{
            AppsInstalled  = $appsOk
            AppsSkipped    = $appsSkip
            AppsFailed     = $appsFail
            TweaksApplied  = $twOk
            TweaksFailed   = $twFail
            OtherFailed    = $otherFail
            DebloatRemoved = $debCount
            OfflineSkipped = $offlineSkip
            Cancelled      = $wasCancelled
            NeedReboot     = ($twOk -gt 0 -or $debCount -gt 0 -or $dnsChanged -or $wingetReboot)
        }
    } -OnComplete {
        param($res)
        Set-WinForgeApplyButtonsEnabled -Enabled $true
        if ($res -and $sync.Controls["BorderReviewResult"]) {
            $totalFail = $res.AppsFailed + $res.TweaksFailed + $res.OtherFailed
            $hasWarn = ($totalFail -gt 0 -or $res.OfflineSkipped -or $res.Cancelled)
            $pal = if ($hasWarn) { Get-WinForgeStatusPalette "warn" } else { Get-WinForgeStatusPalette "positive" }
            $bc = [System.Windows.Media.BrushConverter]::new()
            $sync.Controls["BorderReviewResult"].Background = $bc.ConvertFromString($pal.Bg)
            $sync.Controls["BorderReviewResult"].BorderBrush = $bc.ConvertFromString($pal.Dot)
            $sync.Controls["TxtReviewResultTitle"].Foreground = $bc.ConvertFromString($pal.Fg)
            $sync.Controls["TxtReviewResultTitle"].Text = Get-WinForgeText -Key $(if ($hasWarn) { "ReviewResultTitleWarn" } else { "ReviewResultTitleOk" })
            $body = Get-WinForgeText -Key "ReviewResultBody" -FormatArgs @($res.AppsInstalled, $res.AppsSkipped, $totalFail, $res.TweaksApplied, $res.DebloatRemoved)
            if ($res.Cancelled) { $body += "  |  " + (Get-WinForgeText -Key "ReviewCancelledNote") }
            if ($res.OfflineSkipped) { $body += "  |  " + (Get-WinForgeText -Key "ReviewOfflineNote") }
            if ($res.NeedReboot) { $body += "  |  " + (Get-WinForgeText -Key "ReviewRebootNote") }
            $sync.Controls["TxtReviewResultDetail"].Text = $body
            $sync.Controls["BorderReviewResult"].Visibility = [System.Windows.Visibility]::Visible

            if ($totalFail -gt 0) {
                if ($sync.Controls["BorderLogContainer"]) { $sync.Controls["BorderLogContainer"].Visibility = [System.Windows.Visibility]::Visible }
                if ($sync.Controls["BtnToggleLogs"]) { $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnHideLogs" }
            }
        }
        $sync.UserTouchedApps = $false
        Start-WinForgeAutoAppsScan -SmartSelect
        Start-WinForgeAutoDebloatScan
        Start-WinForgeAutoTweaksScan
    }
}

$sync.configs.applications = @'
[
  {
    "Id": "brave",
    "Name": "Brave",
    "Category": "Browsers",
    "Description": "Brave is a privacy-focused web browser that blocks ads and trackers, offering a faster and safer browsing experience.",
    "WingetId": "Brave.Brave"
  },
  {
    "Id": "chrome",
    "Name": "Chrome",
    "Category": "Browsers",
    "Description": "Google Chrome is a widely used web browser known for its speed, simplicity, and seamless integration with Google services.",
    "WingetId": "Google.Chrome"
  },
  {
    "Id": "edge",
    "Name": "Edge",
    "Category": "Browsers",
    "Description": "Microsoft Edge is a modern web browser built on Chromium, offering performance, security, and integration with Microsoft services.",
    "WingetId": "Microsoft.Edge"
  },
  {
    "Id": "firefox",
    "Name": "Firefox",
    "Category": "Browsers",
    "Description": "Mozilla Firefox is an open-source web browser known for its customization options, privacy features, and extensions.",
    "WingetId": "Mozilla.Firefox"
  },
  {
    "Id": "librewolf",
    "Name": "LibreWolf",
    "Category": "Browsers",
    "Description": "LibreWolf is a privacy-focused web browser based on Firefox, with additional privacy and security enhancements.",
    "WingetId": "LibreWolf.LibreWolf"
  },
  {
    "Id": "vivaldi",
    "Name": "Vivaldi",
    "Category": "Browsers",
    "Description": "Vivaldi is a highly customizable web browser with a focus on user personalization and productivity features.",
    "WingetId": "Vivaldi.Vivaldi"
  },
  {
    "Id": "ZenBrowser",
    "Name": "Zen Browser",
    "Category": "Browsers",
    "Description": "The modern, privacy-focused, performance-driven browser built on Firefox.",
    "WingetId": "Zen-Team.Zen-Browser"
  },
  {
    "Id": "discord",
    "Name": "Discord",
    "Category": "Communications",
    "Description": "Discord is a popular communication platform with voice, video, and text chat, designed for gamers but used by a wide range of communities.",
    "WingetId": "Discord.Discord"
  },
  {
    "Id": "slack",
    "Name": "Slack",
    "Category": "Communications",
    "Description": "Slack is a collaboration hub that connects teams and facilitates communication through channels, messaging, and file sharing.",
    "WingetId": "SlackTechnologies.Slack"
  },
  {
    "Id": "teams",
    "Name": "Teams",
    "Category": "Communications",
    "Description": "Microsoft Teams is a collaboration platform that integrates with Office 365 and offers chat, video conferencing, file sharing, and more.",
    "WingetId": "Microsoft.Teams"
  },
  {
    "Id": "telegram",
    "Name": "Telegram",
    "Category": "Communications",
    "Description": "Telegram is a cloud-based instant messaging app known for its security features, speed, and simplicity.",
    "WingetId": "Telegram.TelegramDesktop"
  },
  {
    "Id": "thunderbird",
    "Name": "Thunderbird",
    "Category": "Communications",
    "Description": "Mozilla Thunderbird is a free and open-source email client, news client, and chat client with advanced features.",
    "WingetId": "Mozilla.Thunderbird"
  },
  {
    "Id": "whatsapp",
    "Name": "WhatsApp Desktop",
    "Category": "Communications",
    "Description": "WhatsApp Desktop is the official Windows desktop messaging app from Meta, distributed through the Microsoft Store.",
    "WingetId": "msstore:9NKSQGP7F2NH"
  },
  {
    "Id": "zoom",
    "Name": "Zoom",
    "Category": "Communications",
    "Description": "Zoom is a popular video conferencing and web conferencing service for online meetings, webinars, and collaborative projects.",
    "WingetId": "Zoom.Zoom"
  },
  {
    "Id": "java21",
    "Name": "Amazon Corretto 21 (LTS)",
    "Category": "Development",
    "Description": "Amazon Corretto is a no-cost, multiplatform, production-ready distribution of the Open Java Development Kit (OpenJDK).",
    "WingetId": "Amazon.Corretto.21.JDK"
  },
  {
    "Id": "cursor",
    "Name": "Cursor",
    "Category": "Development",
    "Description": "AI-powered code editor (VS Code-based) with agentic coding features and integrated AI assistance for development workflows.",
    "WingetId": "Anysphere.Cursor"
  },
  {
    "Id": "dockerdesktop",
    "Name": "Docker Desktop",
    "Category": "Development",
    "Description": "Docker Desktop provides a local environment for building, running, and testing containerized applications on Windows.",
    "WingetId": "Docker.DockerDesktop"
  },
  {
    "Id": "git",
    "Name": "Git",
    "Category": "Development",
    "Description": "Git is a distributed version control system widely used for tracking changes in source code during software development.",
    "WingetId": "Git.Git"
  },
  {
    "Id": "githubcli",
    "Name": "GitHub CLI",
    "Category": "Development",
    "Description": "GitHub CLI brings pull requests, issues, releases, and other GitHub workflows to the terminal.",
    "WingetId": "GitHub.cli"
  },
  {
    "Id": "githubdesktop",
    "Name": "GitHub Desktop",
    "Category": "Development",
    "Description": "GitHub Desktop is a visual Git client that simplifies collaboration on GitHub repositories with an easy-to-use interface.",
    "WingetId": "GitHub.GitHubDesktop"
  },
  {
    "Id": "golang",
    "Name": "Go",
    "Category": "Development",
    "Description": "Go (or Golang) is a statically typed, compiled programming language designed for simplicity, reliability, and efficiency.",
    "WingetId": "GoLang.Go"
  },
  {
    "Id": "jetbrains",
    "Name": "Jetbrains Toolbox",
    "Category": "Development",
    "Description": "Jetbrains Toolbox is a platform for easy installation and management of JetBrains developer tools.",
    "WingetId": "JetBrains.Toolbox"
  },
  {
    "Id": "nodejslts",
    "Name": "NodeJS LTS",
    "Category": "Development",
    "Description": "NodeJS LTS provides Long-Term Support releases for stable and reliable server-side JavaScript development.",
    "WingetId": "OpenJS.NodeJS.LTS"
  },
  {
    "Id": "notepadplus",
    "Name": "Notepad++",
    "Category": "Development",
    "Description": "Notepad++ is a free, open-source code editor and Notepad replacement with support for multiple languages.",
    "WingetId": "Notepad++.Notepad++"
  },
  {
    "Id": "postman",
    "Name": "Postman",
    "Category": "Development",
    "Description": "Postman is an API platform and desktop client for designing, testing, documenting, and collaborating on APIs.",
    "WingetId": "Postman.Postman"
  },
  {
    "Id": "python3",
    "Name": "Python3",
    "Category": "Development",
    "Description": "Python is a versatile programming language used for web development, data analysis, artificial intelligence, and more.",
    "WingetId": "Python.Python.3.14"
  },
  {
    "Id": "rustlang",
    "Name": "Rust",
    "Category": "Development",
    "Description": "Rust is a programming language designed for safety and performance, particularly focused on systems programming.",
    "WingetId": "Rustlang.Rust.MSVC"
  },
  {
    "Id": "sublimetext",
    "Name": "Sublime Text",
    "Category": "Development",
    "Description": "Sublime Text is a sophisticated text editor for code, markup, and prose.",
    "WingetId": "SublimeHQ.SublimeText.4"
  },
  {
    "Id": "uv",
    "Name": "uv",
    "Category": "Development",
    "Description": "uv is a fast Python package and project manager written in Rust.",
    "WingetId": "astral-sh.uv"
  },
  {
    "Id": "visualstudio2022",
    "Name": "Visual Studio 2022",
    "Category": "Development",
    "Description": "Visual Studio 2022 is an integrated development environment (IDE) for building, debugging, and deploying applications.",
    "WingetId": "Microsoft.VisualStudio.2022.Community"
  },
  {
    "Id": "vscode",
    "Name": "VS Code",
    "Category": "Development",
    "Description": "Visual Studio Code is a free, open-source code editor with support for multiple programming languages.",
    "WingetId": "Microsoft.VisualStudioCode"
  },
  {
    "Id": "adobe",
    "Name": "Adobe Acrobat Reader",
    "Category": "Document",
    "Description": "Adobe Acrobat Reader is a free PDF viewer with essential features for viewing, printing, and annotating PDF documents.",
    "WingetId": "Adobe.Acrobat.Reader.64-bit"
  },
  {
    "Id": "libreoffice",
    "Name": "LibreOffice",
    "Category": "Document",
    "Description": "LibreOffice is a powerful and free office suite, compatible with other major office suites.",
    "WingetId": "TheDocumentFoundation.LibreOffice"
  },
  {
    "Id": "obsidian",
    "Name": "Obsidian",
    "Category": "Document",
    "Description": "Obsidian is a powerful note-taking and knowledge management application.",
    "WingetId": "Obsidian.Obsidian"
  },
  {
    "Id": "onlyoffice",
    "Name": "ONLYOFFICE Desktop",
    "Category": "Document",
    "Description": "ONLYOFFICE Desktop is a comprehensive office suite for document editing and collaboration.",
    "WingetId": "ONLYOFFICE.DesktopEditors"
  },
  {
    "Id": "pdfgear",
    "Name": "PDFgear",
    "Category": "Document",
    "Description": "PDFgear is a piece of full-featured PDF management software for Windows, macOS, and mobile, and it's completely free to use.",
    "WingetId": "PDFgear.PDFgear"
  },
  {
    "Id": "sumatra",
    "Name": "Sumatra PDF",
    "Category": "Document",
    "Description": "Sumatra PDF is a lightweight and fast PDF viewer with minimalistic design.",
    "WingetId": "SumatraPDF.SumatraPDF"
  },
  {
    "Id": "battlenet",
    "Name": "Battle.net",
    "Category": "Games",
    "Description": "Battle.net is a launcher for games created and developed by Activision Blizzard",
    "WingetId": "Blizzard.BattleNet"
  },
  {
    "Id": "eaapp",
    "Name": "EA App",
    "Category": "Games",
    "Description": "EA App is a platform for accessing and playing Electronic Arts games.",
    "WingetId": "ElectronicArts.EADesktop"
  },
  {
    "Id": "epicgames",
    "Name": "Epic Games Launcher",
    "Category": "Games",
    "Description": "Epic Games Launcher is the client for accessing and playing games from the Epic Games Store.",
    "WingetId": "EpicGames.EpicGamesLauncher"
  },
  {
    "Id": "gog",
    "Name": "GOG Galaxy",
    "Category": "Games",
    "Description": "GOG Galaxy is a gaming client that offers DRM-free games, additional content, and more.",
    "WingetId": "GOG.Galaxy"
  },
  {
    "Id": "steam",
    "Name": "Steam",
    "Category": "Games",
    "Description": "Steam is a digital distribution platform for purchasing and playing video games, offering multiplayer gaming, video streaming, and more.",
    "WingetId": "Valve.Steam"
  },
  {
    "Id": "ubisoft",
    "Name": "Ubisoft Connect",
    "Category": "Games",
    "Description": "Ubisoft Connect is Ubisoft's digital distribution and online gaming service, providing access to Ubisoft's games and services.",
    "WingetId": "Ubisoft.Connect"
  },
  {
    "Id": "dotnet8",
    "Name": ".NET Desktop Runtime 8",
    "Category": "Microsoft Tools",
    "Description": ".NET Desktop Runtime 8 is a runtime environment required for running applications developed with .NET 8.",
    "WingetId": "Microsoft.DotNet.DesktopRuntime.8"
  },
  {
    "Id": "dotnet9",
    "Name": ".NET Desktop Runtime 9",
    "Category": "Microsoft Tools",
    "Description": ".NET Desktop Runtime 9 is a runtime environment required for running applications developed with .NET 9.",
    "WingetId": "Microsoft.DotNet.DesktopRuntime.9"
  },
  {
    "Id": "autoruns",
    "Name": "Autoruns",
    "Category": "Microsoft Tools",
    "Description": "This utility shows you what programs are configured to run during system bootup or login.",
    "WingetId": "Microsoft.Sysinternals.Autoruns"
  },
  {
    "Id": "powershell",
    "Name": "PowerShell",
    "Category": "Microsoft Tools",
    "Description": "PowerShell is a task automation framework and scripting language designed for system administrators, offering powerful command-line capabilities.",
    "WingetId": "Microsoft.PowerShell"
  },
  {
    "Id": "powertoys",
    "Name": "PowerToys",
    "Category": "Microsoft Tools",
    "Description": "PowerToys is a set of utilities for power users to enhance productivity, featuring tools like FancyZones, PowerRename, and more.",
    "WingetId": "Microsoft.PowerToys"
  },
  {
    "Id": "processexplorer",
    "Name": "Process Explorer",
    "Category": "Microsoft Tools",
    "Description": "Process Explorer is a task manager and system monitor.",
    "WingetId": "Microsoft.Sysinternals.ProcessExplorer"
  },
  {
    "Id": "vc2015_32",
    "Name": "Visual C++ 2015-2022 32-bit",
    "Category": "Microsoft Tools",
    "Description": "Visual C++ 2015-2022 32-bit redistributable package installs runtime components of Visual C++ libraries required to run 32-bit applications.",
    "WingetId": "Microsoft.VCRedist.2015+.x86"
  },
  {
    "Id": "vc2015_64",
    "Name": "Visual C++ 2015-2022 64-bit",
    "Category": "Microsoft Tools",
    "Description": "Visual C++ 2015-2022 64-bit redistributable package installs runtime components of Visual C++ libraries required to run 64-bit applications.",
    "WingetId": "Microsoft.VCRedist.2015+.x64"
  },
  {
    "Id": "terminal",
    "Name": "Windows Terminal",
    "Category": "Microsoft Tools",
    "Description": "Windows Terminal is a modern, fast, and efficient terminal application for command-line users, supporting multiple tabs, panes, and more.",
    "WingetId": "Microsoft.WindowsTerminal"
  },
  {
    "Id": "audacity",
    "Name": "Audacity",
    "Category": "Multimedia Tools",
    "Description": "Audacity is a free and open-source audio editing software known for its powerful recording and editing capabilities.",
    "WingetId": "Audacity.Audacity"
  },
  {
    "Id": "blender",
    "Name": "Blender (3D Graphics)",
    "Category": "Multimedia Tools",
    "Description": "Blender is a powerful open-source 3D creation suite, offering modeling, sculpting, animation, and rendering tools.",
    "WingetId": "BlenderFoundation.Blender"
  },
  {
    "Id": "eartrumpet",
    "Name": "EarTrumpet (Audio)",
    "Category": "Multimedia Tools",
    "Description": "EarTrumpet is an audio control app for Windows, providing a simple and intuitive interface for managing sound settings.",
    "WingetId": "File-New-Project.EarTrumpet"
  },
  {
    "Id": "gimp",
    "Name": "GIMP (Image Editor)",
    "Category": "Multimedia Tools",
    "Description": "GIMP is a versatile open-source raster graphics editor used for tasks such as photo retouching, image editing, and image composition.",
    "WingetId": "GIMP.GIMP.3"
  },
  {
    "Id": "handbrake",
    "Name": "HandBrake",
    "Category": "Multimedia Tools",
    "Description": "HandBrake is an open-source video transcoder, allowing you to convert video from nearly any format to a selection of widely supported codecs.",
    "WingetId": "HandBrake.HandBrake"
  },
  {
    "Id": "klite",
    "Name": "K-Lite Codec Standard",
    "Category": "Multimedia Tools",
    "Description": "K-Lite Codec Pack Standard is a collection of audio and video codecs and related tools, providing essential components for media playback.",
    "WingetId": "CodecGuide.K-LiteCodecPack.Standard"
  },
  {
    "Id": "obs",
    "Name": "OBS Studio",
    "Category": "Multimedia Tools",
    "Description": "OBS Studio is a free and open-source software for video recording and live streaming. It supports real-time video/audio capturing and mixing, making it popular among content creators.",
    "WingetId": "OBSProject.OBSStudio"
  },
  {
    "Id": "Paintdotnet",
    "Name": "Paint.NET",
    "Category": "Multimedia Tools",
    "Description": "Paint.NET is a free image and photo editing software for Windows. It features an intuitive user interface and supports a wide range of powerful editing tools.",
    "WingetId": "dotPDN.PaintDotNet"
  },
  {
    "Id": "sharex",
    "Name": "ShareX (Screenshots)",
    "Category": "Multimedia Tools",
    "Description": "ShareX is a free and open-source screen capture and file sharing tool. It supports various capture methods and offers advanced features for editing and sharing screenshots.",
    "WingetId": "ShareX.ShareX"
  },
  {
    "Id": "vlc",
    "Name": "VLC (Video Player)",
    "Category": "Multimedia Tools",
    "Description": "VLC Media Player is a free and open-source multimedia player that supports a wide range of audio and video formats. It is known for its versatility and cross-platform compatibility.",
    "WingetId": "VideoLAN.VLC"
  },
  {
    "Id": "cpuz",
    "Name": "CPU-Z",
    "Category": "Pro Tools",
    "Description": "CPU-Z is a system monitoring and diagnostic tool for Windows. It provides detailed information about the computer's hardware components, including the CPU, memory, and motherboard.",
    "WingetId": "CPUID.CPU-Z"
  },
  {
    "Id": "gpuz",
    "Name": "GPU-Z",
    "Category": "Pro Tools",
    "Description": "GPU-Z provides detailed information about your graphics card and GPU.",
    "WingetId": "TechPowerUp.GPU-Z"
  },
  {
    "Id": "hwinfo",
    "Name": "HWiNFO",
    "Category": "Pro Tools",
    "Description": "HWiNFO provides comprehensive hardware information and diagnostics for Windows.",
    "WingetId": "REALiX.HWiNFO"
  },
  {
    "Id": "msiafterburner",
    "Name": "MSI Afterburner",
    "Category": "Pro Tools",
    "Description": "MSI Afterburner is a graphics card overclocking utility with advanced features.",
    "WingetId": "Guru3D.Afterburner"
  },
  {
    "Id": "putty",
    "Name": "PuTTY",
    "Category": "Pro Tools",
    "Description": "PuTTY is a free and open-source terminal emulator, serial console, and network file transfer application. It supports various network protocols such as SSH, Telnet, and SCP.",
    "WingetId": "PuTTY.PuTTY"
  },
  {
    "Id": "rufus",
    "Name": "Rufus Imager",
    "Category": "Pro Tools",
    "Description": "Rufus is a utility that helps format and create bootable USB drives, such as USB keys or pen drives.",
    "WingetId": "Rufus.Rufus"
  },
  {
    "Id": "ventoy",
    "Name": "Ventoy",
    "Category": "Pro Tools",
    "Description": "Ventoy is an open-source tool for creating bootable USB drives. It supports multiple ISO files on a single USB drive, making it a versatile solution for installing operating systems.",
    "WingetId": "Ventoy.Ventoy"
  },
  {
    "Id": "winscp",
    "Name": "WinSCP",
    "Category": "Pro Tools",
    "Description": "WinSCP is a popular open-source SFTP, FTP, and SCP client for Windows. It allows secure file transfers between a local and a remote computer.",
    "WingetId": "WinSCP.WinSCP"
  },
  {
    "Id": "wireshark",
    "Name": "Wireshark",
    "Category": "Pro Tools",
    "Description": "Wireshark is a widely-used open-source network protocol analyzer. It allows users to capture and analyze network traffic in real-time, providing detailed insights into network activities.",
    "WingetId": "WiresharkFoundation.Wireshark"
  },
  {
    "Id": "1password",
    "Name": "1Password",
    "Category": "Utilities",
    "Description": "1Password is a password manager that allows you to store and manage your passwords securely.",
    "WingetId": "AgileBits.1Password"
  },
  {
    "Id": "7zip",
    "Name": "7-Zip",
    "Category": "Utilities",
    "Description": "7-Zip is a free and open-source file archiver utility. It supports several compression formats and provides a high compression ratio, making it a popular choice for file compression.",
    "WingetId": "7zip.7zip"
  },
  {
    "Id": "anydesk",
    "Name": "AnyDesk",
    "Category": "Utilities",
    "Description": "AnyDesk is a remote desktop software that enables users to access and control computers remotely. It is known for its fast connection and low latency.",
    "WingetId": "AnyDesk.AnyDesk"
  },
  {
    "Id": "autohotkey",
    "Name": "AutoHotkey",
    "Category": "Utilities",
    "Description": "AutoHotkey is a scripting language for Windows that allows users to create custom automation scripts and macros. It is often used for automating repetitive tasks and customizing keyboard shortcuts.",
    "WingetId": "AutoHotkey.AutoHotkey"
  },
  {
    "Id": "bitwarden",
    "Name": "Bitwarden",
    "Category": "Utilities",
    "Description": "Bitwarden is an open-source password management solution. It allows users to store and manage their passwords in a secure and encrypted vault, accessible across multiple devices.",
    "WingetId": "Bitwarden.Bitwarden"
  },
  {
    "Id": "bulkcrapuninstaller",
    "Name": "Bulk Crap Uninstaller",
    "Category": "Utilities",
    "Description": "Bulk Crap Uninstaller is a free and open-source uninstaller utility for Windows. It helps users remove unwanted programs and clean up their system by uninstalling multiple applications at once.",
    "WingetId": "Klocman.BulkCrapUninstaller"
  },
  {
    "Id": "crystaldiskinfo",
    "Name": "Crystal Disk Info",
    "Category": "Utilities",
    "Description": "Crystal Disk Info is a disk health monitoring tool that provides information about the status and performance of hard drives. It helps users anticipate potential issues and monitor drive health.",
    "WingetId": "CrystalDewWorld.CrystalDiskInfo"
  },
  {
    "Id": "crystaldiskmark",
    "Name": "Crystal Disk Mark",
    "Category": "Utilities",
    "Description": "Crystal Disk Mark is a disk benchmarking tool that measures the read and write speeds of storage devices. It helps users assess the performance of their hard drives and SSDs.",
    "WingetId": "CrystalDewWorld.CrystalDiskMark"
  },
  {
    "Id": "dropbox",
    "Name": "Dropbox",
    "Category": "Utilities",
    "Description": "Dropbox is a cloud storage client for syncing files, sharing content, and keeping documents available across devices.",
    "WingetId": "Dropbox.Dropbox"
  },
  {
    "Id": "everything",
    "Name": "Everything",
    "Category": "Utilities",
    "Description": "Everything is a search engine that locates files and folders by filename instantly for Windows. Unlike Windows search Everything initially displays every file and folder on your computer (hence the name Everything). You type in a search filter to limit what files and folders are displayed.",
    "WingetId": "voidtools.Everything"
  },
  {
    "Id": "googledrive",
    "Name": "Google Drive",
    "Category": "Utilities",
    "Description": "File syncing across devices all tied to your Google account.",
    "WingetId": "Google.GoogleDrive"
  },
  {
    "Id": "keepassxc",
    "Name": "KeePassXC",
    "Category": "Utilities",
    "Description": "KeePassXC is a modern, secure, and open-source password manager that stores and manages your most sensitive information. You can run KeePassXC on Windows, macOS, and Linux systems. KeePassXC is for people with extremely high demands of secure personal data management. It saves many different types of information, such as usernames, passwords, URLs, attachments, and notes in an offline, encrypted file that can be stored in any location, including private and public cloud solutions. For easy identification and management, user-defined titles and icons can be specified for entries. In addition, entries are sorted into customizable groups. An integrated search function allows you to use advanced patterns to easily find any entry in your database. A customizable, fast, and easy-to-use password generator utility allows you to create passwords with any combination of characters or easy to remember passphrases.",
    "WingetId": "KeePassXCTeam.KeePassXC"
  },
  {
    "Id": "localsend",
    "Name": "LocalSend",
    "Category": "Utilities",
    "Description": "An open-source cross-platform alternative to AirDrop.",
    "WingetId": "LocalSend.LocalSend"
  },
  {
    "Id": "nanazip",
    "Name": "NanaZip",
    "Category": "Utilities",
    "Description": "NanaZip is a fast and efficient file compression and decompression tool.",
    "WingetId": "M2Team.NanaZip"
  },
  {
    "Id": "OVirtualBox",
    "Name": "Oracle VirtualBox",
    "Category": "Utilities",
    "Description": "Oracle VirtualBox is a powerful and free open-source virtualization tool for x86 and AMD64/Intel64 architectures.",
    "WingetId": "Oracle.VirtualBox"
  },
  {
    "Id": "qbittorrent",
    "Name": "qBittorrent",
    "Category": "Utilities",
    "Description": "qBittorrent is a free and open-source BitTorrent client that aims to provide a feature-rich and lightweight alternative to other torrent clients.",
    "WingetId": "qBittorrent.qBittorrent"
  },
  {
    "Id": "revo",
    "Name": "Revo Uninstaller",
    "Category": "Utilities",
    "Description": "Revo Uninstaller is an advanced uninstaller tool that helps you remove unwanted software and clean up your system.",
    "WingetId": "RevoUninstaller.RevoUninstaller"
  },
  {
    "Id": "teamviewer",
    "Name": "TeamViewer",
    "Category": "Utilities",
    "Description": "TeamViewer is a popular remote access and support software that allows you to connect to and control remote devices.",
    "WingetId": "TeamViewer.TeamViewer"
  },
  {
    "Id": "winrar",
    "Name": "WinRAR",
    "Category": "Utilities",
    "Description": "WinRAR is a powerful archive manager that allows you to create, manage, and extract compressed files.",
    "WingetId": "RARLab.WinRAR"
  },
  {
    "Id": "wiztree",
    "Name": "WizTree",
    "Category": "Utilities",
    "Description": "WizTree is a fast disk space analyzer that helps you quickly find the files and folders consuming the most space on your hard drive.",
    "WingetId": "AntibodySoftware.WizTree"
  },
  {
    "Id": "fxsound",
    "Name": "FxSound",
    "Category": "Multimedia Tools",
    "WingetId": "FxSound.FxSound",
    "Description": "Open-source audio enhancer with custom equalizer, bass boost, clarity, and presets."
  },
  {
    "Id": "ffmpeg",
    "Name": "FFmpeg",
    "Category": "Multimedia Tools",
    "WingetId": "Gyan.FFmpeg",
    "Description": "Open-source command-line toolkit for recording, converting, and streaming audio and video."
  },
  {
    "Id": "kdenlive",
    "Name": "Kdenlive",
    "Category": "Multimedia Tools",
    "WingetId": "KDE.Kdenlive",
    "Description": "Open-source multi-track non-linear video editor with timeline effects and proxy editing."
  },
  {
    "Id": "ytdlp",
    "Name": "yt-dlp",
    "Category": "Multimedia Tools",
    "WingetId": "yt-dlp.yt-dlp",
    "Description": "Open-source command-line media downloader with format selection and metadata embedding."
  },
  {
    "Id": "imageglass",
    "Name": "ImageGlass",
    "Category": "Multimedia Tools",
    "WingetId": "DuongDieuPhap.ImageGlass",
    "Description": "Lightweight open-source image viewer supporting RAW, SVG, WebP, HEIC, and 80+ formats."
  },
  {
    "Id": "greenshot",
    "Name": "Greenshot",
    "Category": "Multimedia Tools",
    "WingetId": "Greenshot.Greenshot",
    "Description": "Lightweight open-source screenshot capture tool with quick arrow, blur, and box markup."
  },
  {
    "Id": "bleachbit",
    "Name": "BleachBit",
    "Category": "Utilities",
    "WingetId": "BleachBit.BleachBit",
    "Description": "Open-source disk cleaner that frees space and clears system, browser, and app traces."
  },
  {
    "Id": "flowlauncher",
    "Name": "Flow Launcher",
    "Category": "Utilities",
    "WingetId": "Flow-Launcher.Flow-Launcher",
    "Description": "Open-source quick launcher for instant file search, app launch, calculator, and plugins."
  },
  {
    "Id": "quicklook",
    "Name": "QuickLook",
    "Category": "Utilities",
    "WingetId": "QL-Win.QuickLook",
    "Description": "Open-source instant file previewer for Windows Explorer triggered with Spacebar."
  },
  {
    "Id": "fileconverter",
    "Name": "File Converter",
    "Category": "Utilities",
    "WingetId": "AdrienAllard.FileConverter",
    "Description": "Open-source Explorer context-menu tool to batch convert images, audio, video, and documents."
  },
  {
    "Id": "nilesoftshell",
    "Name": "Nilesoft Shell",
    "Category": "Utilities",
    "WingetId": "Nilesoft.Shell",
    "Description": "Open-source modern Windows File Explorer context-menu enhancer with compact layout."
  }
]
'@ | ConvertFrom-Json
$sync.configs.appx_debloat = @'
[
  {
    "PackageId": "Microsoft.SurfaceHub",
    "Name": "Surface Hub",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.SurfaceHub).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.RemoteDesktop",
    "Name": "Remote Desktop",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.RemoteDesktop).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.Whiteboard",
    "Name": "Whiteboard",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.Whiteboard).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.WindowsStore",
    "Name": "Windows Store",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.WindowsStore).",
    "Recommendation": "unsafe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.windowscommunicationsapps",
    "Name": "Mail and Calendar",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.windowscommunicationsapps).",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.MSPaint",
    "Name": "MS Paint",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.MSPaint).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.M365Companions",
    "Name": "M365 Companions",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.M365Companions).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.OneDrive",
    "Name": "One Drive",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.OneDrive).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "MicrosoftCorporationII.Windows365",
    "Name": "Windows365",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (MicrosoftCorporationII.Windows365).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.People",
    "Name": "People",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.People).",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "B9ECED6F.ASUSPCAssistant",
    "Name": "ASUSPC Assistant",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (B9ECED6F.ASUSPCAssistant).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AcerIncorporated.AcerCareCenterS",
    "Name": "Acer Care Center S",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AcerIncorporated.AcerCareCenterS).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "B9ECED6F.Glidex",
    "Name": "Glidex",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (B9ECED6F.Glidex).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "9426MICRO-STARINTERNATION.MSICenter",
    "Name": "MSI Center",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (9426MICRO-STARINTERNATION.MSICenter).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCoLtd.SamsungQuickShare",
    "Name": "Samsung Quick Share",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCoLtd.SamsungQuickShare).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.XboxGameOverlay",
    "Name": "Xbox Game Overlay",
    "Category": "Xbox & Gaming",
    "Description": "Windows built-in or pre-installed package (Microsoft.XboxGameOverlay).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.WindowsTerminal",
    "Name": "Windows Terminal",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.WindowsTerminal).",
    "Recommendation": "unsafe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "MicrosoftWindows.Client.WebExperience",
    "Name": "Web Experience",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (MicrosoftWindows.Client.WebExperience).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.OMENCommandCenter",
    "Name": "OMEN Command Center",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.OMENCommandCenter).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.WidgetsPlatformRuntime",
    "Name": "Widgets Platform Runtime",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.WidgetsPlatformRuntime).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "NYTCrossword",
    "Name": "NYT Crossword",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (NYTCrossword).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "4DF9E0F8.Netflix",
    "Name": "Netflix",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (4DF9E0F8.Netflix).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "OneCalendar",
    "Name": "One Calendar",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (OneCalendar).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "PhototasticCollage",
    "Name": "Phototastic Collage",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (PhototasticCollage).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "PandoraMediaInc",
    "Name": "Pandora Media Inc",
    "Category": "AI & Assistants",
    "Description": "Windows built-in or pre-installed package (PandoraMediaInc).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "king.com.CandyCrushSaga",
    "Name": "Candy Crush Saga",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (king.com.CandyCrushSaga).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "king.com.BubbleWitch3Saga",
    "Name": "Bubble Witch3 Saga",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (king.com.BubbleWitch3Saga).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "king.com.CandyCrushSodaSaga",
    "Name": "Candy Crush Soda Saga",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (king.com.CandyCrushSodaSaga).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "MarchofEmpires",
    "Name": "Marchof Empires",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (MarchofEmpires).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "LinkedInforWindows",
    "Name": "Linked Infor Windows",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (LinkedInforWindows).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "BytedancePte.Ltd.TikTok",
    "Name": "Tik Tok",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (BytedancePte.Ltd.TikTok).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "SpotifyAB.SpotifyMusic",
    "Name": "Spotify Music",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SpotifyAB.SpotifyMusic).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "TuneInRadio",
    "Name": "Tune In Radio",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (TuneInRadio).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.MicrosoftEdge",
    "Name": "Microsoft Edge",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.MicrosoftEdge).",
    "Recommendation": "unsafe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "WinZipUniversal",
    "Name": "Win Zip Universal",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (WinZipUniversal).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "PolarrPhotoEditorAcademicEdition",
    "Name": "Polarr Photo Editor Academic Edition",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (PolarrPhotoEditorAcademicEdition).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "PicsArt-PhotoStudio",
    "Name": "Pics Art-Photo Studio",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (PicsArt-PhotoStudio).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "flaregamesGmbH.RoyalRevolt",
    "Name": "Royal Revolt",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (flaregamesGmbH.RoyalRevolt).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "SlingTV",
    "Name": "Sling TV",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SlingTV).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Sidia.LiveWallpaper",
    "Name": "Live Wallpaper",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Sidia.LiveWallpaper).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCO.LTD.PCGallery",
    "Name": "PC Gallery",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCO.LTD.PCGallery).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPQuickDrop",
    "Name": "HP Quick Drop",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPQuickDrop).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPPrivacySettings",
    "Name": "HP Privacy Settings",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPPrivacySettings).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPQuickTouch",
    "Name": "HP Quick Touch",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPQuickTouch).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPSupportAssistant",
    "Name": "HP Support Assistant",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPSupportAssistant).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPRegistration",
    "Name": "HP Registration",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPRegistration).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPJumpStarts",
    "Name": "HP Jump Starts",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPJumpStarts).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPFileViewer",
    "Name": "HP File Viewer",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPFileViewer).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPPCHardwareDiagnosticsWindows",
    "Name": "HPPC Hardware Diagnostics Windows",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPPCHardwareDiagnosticsWindows).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPPrinterControl",
    "Name": "HP Printer Control",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPPrinterControl).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPPowerManager",
    "Name": "HP Power Manager",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPPowerManager).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "LenovoCompanyLimited.LenovoVantageService",
    "Name": "Lenovo Vantage Service",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (LenovoCompanyLimited.LenovoVantageService).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "E046963F.LenovoCompanion",
    "Name": "Lenovo Companion",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (E046963F.LenovoCompanion).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "DellInc.DellSupportAssistforPCs",
    "Name": "Dell Support Assistfor P Cs",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (DellInc.DellSupportAssistforPCs).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "DellInc.DellMobileConnect",
    "Name": "Dell Mobile Connect",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (DellInc.DellMobileConnect).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "DellInc.DellDigitalDelivery",
    "Name": "Dell Digital Delivery",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (DellInc.DellDigitalDelivery).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPSystemInformation",
    "Name": "HP System Information",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPSystemInformation).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPSureShieldAI",
    "Name": "HP Sure Shield AI",
    "Category": "AI & Assistants",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPSureShieldAI).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPWelcome",
    "Name": "HP Welcome",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPWelcome).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.myHP",
    "Name": "My HP",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.myHP).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPWorkWell",
    "Name": "HP Work Well",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPWorkWell).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCO.LTD.SamsungWelcome",
    "Name": "Samsung Welcome",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCO.LTD.SamsungWelcome).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCO.LTD.Bixby",
    "Name": "Bixby",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCO.LTD.Bixby).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCO.LTD.SmartThingsWindows",
    "Name": "Smart Things Windows",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCO.LTD.SmartThingsWindows).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCoLtd.SecondScreen",
    "Name": "Second Screen",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCoLtd.SecondScreen).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCoLtd.MultiControl",
    "Name": "Multi Control",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCoLtd.MultiControl).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCoLtd.SamsungNotes",
    "Name": "Samsung Notes",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCoLtd.SamsungNotes).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCoLtd.SamsungFlux",
    "Name": "Samsung Flux",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCoLtd.SamsungFlux).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "B9ECED6F.ScreenPadMaster",
    "Name": "Screen Pad Master",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (B9ECED6F.ScreenPadMaster).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCO.LTD.SamsungScreenRecording",
    "Name": "Samsung Screen Recording",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCO.LTD.SamsungScreenRecording).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCO.LTD.SamsungStudio",
    "Name": "Samsung Studio",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCO.LTD.SamsungStudio).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPConnectedMusic",
    "Name": "HP Connected Music",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPConnectedMusic).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPAIExperienceCenter",
    "Name": "HPAI Experience Center",
    "Category": "AI & Assistants",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPAIExperienceCenter).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPConnectedPhotopoweredbySnapfish",
    "Name": "HP Connected Photopoweredby Snapfish",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPConnectedPhotopoweredbySnapfish).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPEasyClean",
    "Name": "HP Easy Clean",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPEasyClean).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AD2F1837.HPDesktopSupportUtilities",
    "Name": "HP Desktop Support Utilities",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AD2F1837.HPDesktopSupportUtilities).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "9426MICRO-STARINTERNATION.BusinessCenter",
    "Name": "Business Center",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (9426MICRO-STARINTERNATION.BusinessCenter).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "SAMSUNGELECTRONICSCO.LTD.PENUP",
    "Name": "PENUP",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (SAMSUNGELECTRONICSCO.LTD.PENUP).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "AcerIncorporated.AcerRegistration",
    "Name": "Acer Registration",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AcerIncorporated.AcerRegistration).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "LGElectronics.LGMonitorApp",
    "Name": "LG Monitor App",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (LGElectronics.LGMonitorApp).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "E0469640.SmartAppearance",
    "Name": "Smart Appearance",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (E0469640.SmartAppearance).",
    "Recommendation": "optional",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Facebook.Instagram",
    "Name": "Instagram",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Facebook.Instagram).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.GamingApp",
    "Name": "Xbox App",
    "Category": "Xbox & Gaming",
    "Description": "Serves as the primary gaming library manager, social community interface, and PC Game Pass dashboard.",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.BingWeather",
    "Name": "Weather",
    "Category": "Bing & Web Services",
    "Description": "Displays local real-time weather tracking, radar maps, and historical meteorological forecasts.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.XboxGamingOverlay",
    "Name": "Xbox Game Bar",
    "Category": "Xbox & Gaming",
    "Description": "Provides customizable in-game status widgets, audio balancing sliders, system monitoring tools, and gameplay recording.",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.XboxSpeechToTextOverlay",
    "Name": "Xbox Speech To Text Overlay",
    "Category": "Xbox & Gaming",
    "Description": "Provides system-level live accessibility captions and voice-to-text translation for gaming chat networks.",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.XboxIdentityProvider",
    "Name": "Xbox Identity Provider",
    "Category": "Xbox & Gaming",
    "Description": "Manages Xbox network user authentication and background account validation for connected titles. Warning: removing this may break Microsoft account sign-in for non-Xbox games and apps that rely on this authentication pipeline.",
    "Recommendation": "caution",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.WindowsCalculator",
    "Name": "Calculator",
    "Category": "Utilities & Productivity",
    "Description": "Performs standard arithmetic, scientific operations, programming calculations, and unit conversions.",
    "Recommendation": "caution",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.Copilot",
    "Name": "Copilot",
    "Category": "Bing & Web Services",
    "Description": "Launches the Microsoft AI companion for contextual answers, creative writing assistance, and intelligent web search.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.WindowsCamera",
    "Name": "Camera",
    "Category": "Utilities & Productivity",
    "Description": "Captures photographs and records video files via connected webcams or imaging hardware.",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.BingNews",
    "Name": "News",
    "Category": "Bing & Web Services",
    "Description": "Aggregates breaking news headlines, personalized article feeds, and world current events.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.Windows.Photos",
    "Name": "Photos",
    "Category": "Utilities & Productivity",
    "Description": "Organizes, views, and crops local images with basic color adjustment and album creation tools.",
    "Recommendation": "caution",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.BingFinance",
    "Name": "Bing Finance",
    "Category": "Bing & Web Services",
    "Description": "Windows built-in or pre-installed package (Microsoft.BingFinance).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.549981C3F5F10",
    "Name": "Cortana",
    "Category": "AI & Assistants",
    "Description": "Windows built-in or pre-installed package (Microsoft.549981C3F5F10).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.BingFoodAndDrink",
    "Name": "Bing Food And Drink",
    "Category": "Bing & Web Services",
    "Description": "Windows built-in or pre-installed package (Microsoft.BingFoodAndDrink).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.BingSports",
    "Name": "Bing Sports",
    "Category": "Bing & Web Services",
    "Description": "Windows built-in or pre-installed package (Microsoft.BingSports).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.BingHealthAndFitness",
    "Name": "Bing Health And Fitness",
    "Category": "Bing & Web Services",
    "Description": "Windows built-in or pre-installed package (Microsoft.BingHealthAndFitness).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.StartExperiencesApp",
    "Name": "Start Experiences App",
    "Category": "Bing & Web Services",
    "Description": "Powers the Windows Widgets board, delivering a personalized feed of news, weather, sports, and finance content.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.Xbox.TCUI",
    "Name": "Xbox TCUI",
    "Category": "Xbox & Gaming",
    "Description": "Provides core account connection UI modules for single sign-on flows within game titles. Warning: removing this may break Microsoft account authentication in games and apps that do not otherwise require the Xbox app.",
    "Recommendation": "caution",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.MicrosoftSolitaireCollection",
    "Name": "Solitaire Collection",
    "Category": "Xbox & Gaming",
    "Description": "Bundles built-in card game modes including Klondike, Spider, FreeCell, Pyramid, and TriPeaks alongside daily challenges.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.3DBuilder",
    "Name": "3 D Builder",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.3DBuilder).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.ZuneVideo",
    "Name": "Movies & TV",
    "Category": "Utilities & Productivity",
    "Description": "The default video player and storefront for purchasing or renting media.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.ZuneMusic",
    "Name": "Media Player",
    "Category": "Utilities & Productivity",
    "Description": "Plays local audio and video files with modern playlist management and casting capabilities.",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.MicrosoftOfficeHub",
    "Name": "Microsoft 365",
    "Category": "Microsoft Apps",
    "Description": "Serves as a centralized launcher and dashboard for accessing cloud-based Microsoft 365 apps and recent documents.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.BingSearch",
    "Name": "Bing Search",
    "Category": "Bing & Web Services",
    "Description": "Integrates Microsoft Bing search capabilities and web services directly into the operating system.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.Windows.DevHome",
    "Name": "Dev Home",
    "Category": "Developer Tools",
    "Description": "Provides a specialized dashboard for software developer environment setups, repository syncing, and hardware widgets.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "MicrosoftCorporationII.QuickAssist",
    "Name": "Quick Assist",
    "Category": "Utilities & Productivity",
    "Description": "Enables secure remote technical support and screen sharing over an internet connection.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.GetHelp",
    "Name": "Get Help",
    "Category": "Microsoft Apps",
    "Description": "Provides access to automated troubleshooting guides, support documentation, and direct Microsoft customer assistance.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.WindowsFeedbackHub",
    "Name": "Feedback Hub",
    "Category": "Microsoft Apps",
    "Description": "Allows users to submit bug reports, feature suggestions, and diagnostic data directly to Microsoft.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.OutlookForWindows",
    "Name": "Outlook For Windows",
    "Category": "Microsoft Apps",
    "Description": "Provides modern email management, calendar scheduling, and contact organization features.",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Clipchamp.Clipchamp",
    "Name": "Clipchamp",
    "Category": "Utilities & Productivity",
    "Description": "Provides a user-friendly video editor with built-in templates, effects, and timeline editing tools.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "MSTeams",
    "Name": "Microsoft Teams",
    "Category": "Microsoft Apps",
    "Description": "Facilitates instant messaging, video conferencing, file sharing, and workspace collaboration.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.WindowsAlarms",
    "Name": "Clock",
    "Category": "Utilities & Productivity",
    "Description": "Features world clocks, alarms, countdown timers, stopwatches, and dedicated focus session tracking.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.WindowsSoundRecorder",
    "Name": "Sound Recorder",
    "Category": "Utilities & Productivity",
    "Description": "Records and trims live audio inputs with simple microphone adjustment controls.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.Paint",
    "Name": "Paint",
    "Category": "Utilities & Productivity",
    "Description": "Provides built-in digital sketching, basic image editing, and pixel-level graphic manipulation tools.",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.ScreenSketch",
    "Name": "Snipping Tool",
    "Category": "Utilities & Productivity",
    "Description": "Captures screenshots or screen recordings with built-in markup, image cropping, and optical character recognition (OCR).",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.WindowsNotepad",
    "Name": "Notepad",
    "Category": "Utilities & Productivity",
    "Description": "Provides a lightweight text editor with multi-tab support for plain text files and code snippets.",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.Todos",
    "Name": "To Do",
    "Category": "Utilities & Productivity",
    "Description": "Creates, tracks, and synchronizes personal tasks, smart lists, and daily reminders.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "MicrosoftWindows.CrossDevice",
    "Name": "Mobile Devices",
    "Category": "Microsoft Ecosystem",
    "Description": "Manages system-level background connectivity with paired mobile devices. Removing this may disable cross-device features such as phone screen mirroring, file transfer, and mobile hotspot handoff integrated into Windows Settings.",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.PowerAutomateDesktop",
    "Name": "Power Automate",
    "Category": "Developer Tools",
    "Description": "Automates repetitive workflows and desktop tasks using low-code visual scripting.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.MicrosoftStickyNotes",
    "Name": "Sticky Notes",
    "Category": "Utilities & Productivity",
    "Description": "Creates quick, floating text notes on the desktop that automatically sync across devices.",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.YourPhone",
    "Name": "Phone Link",
    "Category": "Microsoft Ecosystem",
    "Description": "Synchronizes text messages, phone notifications, photos, and calls from a mobile device to the desktop.",
    "Recommendation": "safe",
    "SelectedByDefault": false
  },
  {
    "PackageId": "Microsoft.BingTranslator",
    "Name": "Bing Translator",
    "Category": "Bing & Web Services",
    "Description": "Windows built-in or pre-installed package (Microsoft.BingTranslator).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "AutodeskSketchBook",
    "Name": "Autodesk Sketch Book",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AutodeskSketchBook).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Asphalt8Airborne",
    "Name": "Asphalt8 Airborne",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Asphalt8Airborne).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "CaesarsSlotsFreeCasino",
    "Name": "Caesars Slots Free Casino",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (CaesarsSlotsFreeCasino).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "CyberLinkMediaSuiteEssentials",
    "Name": "Cyber Link Media Suite Essentials",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (CyberLinkMediaSuiteEssentials).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "COOKINGFEVER",
    "Name": "COOKINGFEVER",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (COOKINGFEVER).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "ActiproSoftwareLLC",
    "Name": "Actipro Software LLC",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (ActiproSoftwareLLC).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "ACGMediaPlayer",
    "Name": "ACG Media Player",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (ACGMediaPlayer).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "AdobeSystemsIncorporated.AdobePhotoshopExpress",
    "Name": "Adobe Photoshop Express",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AdobeSystemsIncorporated.AdobePhotoshopExpress).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "AmazonVideo.PrimeVideo",
    "Name": "Prime Video",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (AmazonVideo.PrimeVideo).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Amazon.com.Amazon",
    "Name": "Amazon",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Amazon.com.Amazon).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Flipboard",
    "Name": "Flipboard",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Flipboard).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "FarmVille2CountryEscape",
    "Name": "Farm Ville2 Country Escape",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (FarmVille2CountryEscape).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "HiddenCity",
    "Name": "Hidden City",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (HiddenCity).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "iHeartRadio",
    "Name": "İ Heart Radio",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (iHeartRadio).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "HULULLC.HULUPLUS",
    "Name": "HULUPLUS",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (HULULLC.HULUPLUS).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Disney.37853FC22B2CE",
    "Name": "37853F C22B2C E",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Disney.37853FC22B2CE).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "DisneyMagicKingdoms",
    "Name": "Disney Magic Kingdoms",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (DisneyMagicKingdoms).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "DrawboardPDF",
    "Name": "Drawboard PDF",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (DrawboardPDF).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "FACEBOOK.FACEBOOK",
    "Name": "FACEBOOK",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (FACEBOOK.FACEBOOK).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Duolingo-LearnLanguagesforFree",
    "Name": "Duolingo-Learn Languagesfor Free",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Duolingo-LearnLanguagesforFree).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.Microsoft3DViewer",
    "Name": "Microsoft 3D Viewer",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.Microsoft3DViewer).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.Messaging",
    "Name": "Messaging",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.Messaging).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.MicrosoftJournal",
    "Name": "Microsoft Journal",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.MicrosoftJournal).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.MixedReality.Portal",
    "Name": "Portal",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.MixedReality.Portal).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.MicrosoftPowerBIForWindows",
    "Name": "Microsoft Power BI For Windows",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.MicrosoftPowerBIForWindows).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "XP9CXNGPPJ97XX",
    "Name": "X P9C XN GP PJ97X X",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (XP9CXNGPPJ97XX).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.BingTravel",
    "Name": "Bing Travel",
    "Category": "Bing & Web Services",
    "Description": "Windows built-in or pre-installed package (Microsoft.BingTravel).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.Windows.AIHub",
    "Name": "AIH ub",
    "Category": "AI & Assistants",
    "Description": "Windows built-in or pre-installed package (Microsoft.Windows.AIHub).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.Getstarted",
    "Name": "Getstarted",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.Getstarted).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.MicrosoftPCManager",
    "Name": "Microsoft PC Manager",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.PCManager Microsoft.MicrosoftPCManager).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.WindowsMaps",
    "Name": "Windows Maps",
    "Category": "Bing & Web Services",
    "Description": "Windows built-in or pre-installed package (Microsoft.WindowsMaps).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.SkypeApp",
    "Name": "Skype App",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.SkypeApp).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.XboxApp",
    "Name": "Xbox App",
    "Category": "Xbox & Gaming",
    "Description": "Windows built-in or pre-installed package (Microsoft.XboxApp).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "MicrosoftTeams",
    "Name": "Microsoft Teams",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (MicrosoftTeams).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "MicrosoftCorporationII.MicrosoftFamily",
    "Name": "Microsoft Family",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (MicrosoftCorporationII.MicrosoftFamily).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.Office.OneNote",
    "Name": "One Note",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.Office.OneNote).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.NetworkSpeedTest",
    "Name": "Network Speed Test",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.NetworkSpeedTest).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.Office.Sway",
    "Name": "Sway",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.Office.Sway).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.Print3D",
    "Name": "Print3 D",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.Print3D).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  },
  {
    "PackageId": "Microsoft.OneConnect",
    "Name": "One Connect",
    "Category": "Built-in & Sponsored Apps",
    "Description": "Windows built-in or pre-installed package (Microsoft.OneConnect).",
    "Recommendation": "safe",
    "SelectedByDefault": true
  }
]
'@ | ConvertFrom-Json
$sync.configs.dns = @'
{
    "Google":{
        "Primary": "8.8.8.8",
        "Secondary": "8.8.4.4",
        "Primary6": "2001:4860:4860::8888",
        "Secondary6": "2001:4860:4860::8844",
        "DohTemplate": "https://dns.google/dns-query"
    },
    "Cloudflare":{
        "Primary": "1.1.1.1",
        "Secondary": "1.0.0.1",
        "Primary6": "2606:4700:4700::1111",
        "Secondary6": "2606:4700:4700::1001",
        "DohTemplate": "https://cloudflare-dns.com/dns-query"
    },
    "Cloudflare_Malware":{
        "Primary": "1.1.1.2",
        "Secondary": "1.0.0.2",
        "Primary6": "2606:4700:4700::1112",
        "Secondary6": "2606:4700:4700::1002",
        "DohTemplate": "https://security.cloudflare-dns.com/dns-query"
    },
    "Cloudflare_Malware_Adult":{
        "Primary": "1.1.1.3",
        "Secondary": "1.0.0.3",
        "Primary6": "2606:4700:4700::1113",
        "Secondary6": "2606:4700:4700::1003",
        "DohTemplate": "https://family.cloudflare-dns.com/dns-query"
    },
    "Open_DNS":{
        "Primary": "208.67.222.222",
        "Secondary": "208.67.220.220",
        "Primary6": "2620:119:35::35",
        "Secondary6": "2620:119:53::53",
        "DohTemplate": "https://doh.opendns.com/dns-query"
    },
    "Quad9":{
        "Primary": "9.9.9.9",
        "Secondary": "149.112.112.112",
        "Primary6": "2620:fe::fe",
        "Secondary6": "2620:fe::9",
        "DohTemplate": "https://dns.quad9.net/dns-query"
    },
    "AdGuard_Ads_Trackers":{
        "Primary": "94.140.14.14",
        "Secondary": "94.140.15.15",
        "Primary6": "2a10:50c0::ad1:ff",
        "Secondary6": "2a10:50c0::ad2:ff",
        "DohTemplate": "https://dns.adguard-dns.com/dns-query"
    },
    "AdGuard_Ads_Trackers_Malware_Adult":{
        "Primary": "94.140.14.15",
        "Secondary": "94.140.15.16",
        "Primary6": "2a10:50c0::bad1:ff",
        "Secondary6": "2a10:50c0::bad2:ff",
        "DohTemplate": "https://family.adguard-dns.com/dns-query"
    }
}

'@ | ConvertFrom-Json
$sync.configs.gpu_drivers = @'
{
  "CoreRuntimes": [
    {
      "Id": "vcredist14",
      "Name": "Microsoft Visual C++ 2015-2022 Redistributable (x64)",
      "WingetId": "Microsoft.VCRedist.2015+.x64",
      "RequiredFor": "Almost all PC games, creative apps, and native runtimes"
    },
    {
      "Id": "vcredist14_x86",
      "Name": "Microsoft Visual C++ 2015-2022 Redistributable (x86)",
      "WingetId": "Microsoft.VCRedist.2015+.x86",
      "RequiredFor": "32-bit game launchers, plugins, and legacy utilities"
    },
    {
      "Id": "directx",
      "Name": "Microsoft DirectX End-User Runtime",
      "WingetId": "Microsoft.DirectX",
      "RequiredFor": "DirectX 9/10/11 legacy shader & audio DLLs (d3dx9, xinput)"
    },
    {
      "Id": "dotnet8",
      "Name": ".NET 8.0 Desktop Runtime",
      "WingetId": "Microsoft.DotNet.DesktopRuntime.8",
      "RequiredFor": "Modern WPF/WinUI desktop utilities"
    },
    {
      "Id": "dotnet9",
      "Name": ".NET 9.0 Desktop Runtime",
      "WingetId": "Microsoft.DotNet.DesktopRuntime.9",
      "RequiredFor": "Latest .NET 9 WPF and Windows desktop applications"
    }
  ]
}

'@ | ConvertFrom-Json
$sync.configs.locales = @'
{
  "en-US": {
    "_meta": {
      "Code": "en-US",
      "NativeName": "English",
      "EnglishName": "English"
    },
    "AppSubtitle": "Post-Install Windows Setup & Optimization Suite",
    "HeaderLanguage": "Language",
    "BtnRevertSelected": "Revert Selected",
    "BtnClearSelection": "Clear",
    "BtnSelectRecommended": "Recommended",
    "BtnUpgradeAll": "Upgrade All",
    "BtnDetectGpu": "Re-Scan GPU",
    "BtnOpenDriverPortal": "Driver Portal",
    "BtnResetDns": "Reset DHCP",
    "BtnRestartExplorer": "Restart Explorer",
    "BtnRepairWinget": "Repair Winget",
    "LblSearchPlaceholder": "Search...",
    "LblCoreRuntimes": "Core Runtimes",
    "LblDnsTitle": "DNS & Network",
    "StatusReady": "Ready",
    "StatusWorking": "Working...",
    "StatusApplied": "Applied",
    "StatusDefault": "Default",
    "StatusInstalled": "Installed",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard",
    "PresetEssentialDesc": "Essential everyday apps, ad & telemetry cleanup, AI controls, and comfortable Windows defaults.",
    "PresetDevTitle": "Developer",
    "PresetDevDesc": "Everything in Standard plus Python, Node.js, Git, VS Code, Terminal, PowerShell 7, Long Paths & dev tweaks.",
    "LblPresetMeta": "{0} Apps  ·  {1} Settings  ·  Cleanup",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Install Driver Tool",
    "BtnInstallDdu": "Install DDU Cleaner",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "How would you like to set up this PC?",
    "HomeWelcomeSubtitle": "Choose Standard or Developer to pre-load selections, or walk through every step individually to customize.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Customize Step by Step",
    "BtnHomeQuickApply": "Quick Apply Profile",
    "BtnWizardBack": "Back",
    "BtnWizardNext": "Next",
    "BtnWizardHome": "Home",
    "LblWizardStep": "Step {0} of {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Apply Setup ({0} actions)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} new ({1} already installed)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Recommended",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Installed only",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Hide installed",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Apply {0} apps, {1} GPU/runtime tools, {2} cleanup targets, and {3} system/DNS tweaks to Windows?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Background scan for this step is still running. Please wait a moment.",
    "BtnSelectVisible": "Select Visible",
    "TipRescan": "Re-scan current system status",
    "BtnOpenLogFile": "Open Log File",
    "Cat_DeveloperTools": "Developer Tools",
    "Cat_MicrosoftEcosystem": "Microsoft Ecosystem",
    "BtnCopySummary": "Copy Summary"
  },
  "tr-TR": {
    "_meta": {
      "Code": "tr-TR",
      "NativeName": "Türkçe",
      "EnglishName": "Turkish"
    },
    "AppSubtitle": "Kurulum Sonrası Windows Yapılandırma ve Optimizasyon",
    "HeaderLanguage": "Dil",
    "BtnRevertSelected": "Varsayılana Döndür",
    "BtnClearSelection": "Temizle",
    "BtnSelectRecommended": "Önerilenler",
    "BtnUpgradeAll": "Tümünü Güncelle",
    "BtnDetectGpu": "GPU Yeniden Tara",
    "BtnOpenDriverPortal": "Resmi Sürücü Sitesi",
    "BtnResetDns": "DHCP Sıfırla",
    "BtnRestartExplorer": "Explorer'ı Yeniden Başlat",
    "BtnRepairWinget": "Winget Onar",
    "LblSearchPlaceholder": "Ara...",
    "LblCoreRuntimes": "Temel Çalışma Zamanları",
    "LblDnsTitle": "DNS ve Ağ Ayarları",
    "StatusReady": "Hazır",
    "StatusWorking": "İşlem yapılıyor...",
    "StatusApplied": "Uygulandı",
    "StatusDefault": "Varsayılan",
    "StatusInstalled": "Kurulu",
    "BadgeAdmin": "YÖNETİCİ",
    "BadgeStandardUser": "STANDART",
    "BtnShowLogs": "Kayıtlar",
    "BtnHideLogs": "Kayıtları Gizle",
    "TelOsLabel": "İŞLETİM SİSTEMİ",
    "TelCpuLabel": "İŞLEMCİ",
    "TelRamLabel": "BELLEK VE DİSK",
    "TelToolingLabel": "PAKET YÖNETİCİSİ",
    "TelWingetReady": "Winget Hazır",
    "TelWingetMissing": "Winget Eksik",
    "PresetEssentialTitle": "Standart",
    "PresetEssentialDesc": "Temel günlük uygulamalar, reklam/telemetri temizliği, AI kontrolleri ve rahat Windows ayarları.",
    "PresetDevTitle": "Developer",
    "PresetDevDesc": "Standart paketteki her şeye ek olarak Python, Node.js, Git, VS Code, Terminal, PowerShell 7, uzun yol ve geliştirici ayarları.",
    "LblPresetMeta": "{0} Uygulama  ·  {1} Ayar  ·  Temizlik",
    "LblAllCategories": "Tüm Kategoriler",
    "LblSelectedCount": "{0} seçili",
    "StatusAvailable": "Kurulabilir",
    "GpuDriverVer": "SÜRÜCÜ SÜRÜMÜ",
    "GpuDriverDate": "SÜRÜCÜ TARİHİ",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Sürücü Aracı Kur",
    "BtnInstallDdu": "Sürücü Temizleyici (DDU)",
    "StatusGpuOk": "Güncel",
    "StatusGpuUpdate": "Güncelleme Önerilir",
    "StatusGpuMissing": "Sürücü Eksik",
    "GpuWuNotChecked": "Windows Update kontrolü için 'GPU Yeniden Tara'ya tıklayın.",
    "GpuWuNone": "Windows Update üzerinde daha yeni ekran sürücüsü bulunamadı.",
    "GpuWuFound": "Windows Update teklifi: {0}",
    "GpuRecNvidia": "Kurulu NVIDIA sürümü {0} ({1}). Windows Update'te görünmüyorsa NVCleanstall veya resmi portal üzerinden WHQL Game Ready (ya da stabilite için Studio) önerilir.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Windows Update paketleri kontrol paneli uyumsuzluğu yaratabilir; doğrudan AMD Adrenalin WHQL kurulumu önerilir.",
    "GpuRecIntelLegacy": "Intel 7.–10. Nesil UHD ({0}, {1}). Windows Update eski nesil sürücüleri durdurur; resmi Intel 7.–10. Nesil WHQL veya Intel DSA önerilir.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Tam DirectX 12 ve Vulkan desteği için birleşik Intel Arc & Iris Xe WHQL sürücüsü önerilir.",
    "GpuRecBasic": "KRİTİK: Standart Microsoft Görüntü Bağdaştırıcısı aktif! Resmi portaldan ekran kartı sürücüsünü hemen kurun.",
    "StatusSafe": "Güvenli",
    "StatusCaution": "Dikkat",
    "StatusAbsent": "Kurulu Değil",
    "StatusUnchecked": "Taranmadı",
    "MsgInitialized": "Hazır. Etkin dil: {0} (Sistem: {1}).",
    "ColName": "AD",
    "ColCategory": "KATEGORİ",
    "ColPackage": "PAKET KİMLİĞİ",
    "ColDescription": "AÇIKLAMA",
    "ColStatus": "DURUM",
    "Cat_Ads": "Reklam ve Öneriler",
    "Cat_AI": "Yapay Zeka ve Copilot",
    "Cat_Appearance": "Görünüm",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "Dosya Gezgini",
    "Cat_Gaming": "Oyun",
    "Cat_Performance": "Performans",
    "Cat_Privacy": "Gizlilik ve Telemetri",
    "Cat_System": "Sistem",
    "Cat_Taskbar": "Görev Çubuğu",
    "Cat_Updates": "Windows Güncelleme",
    "Cat_BuiltInSponsored": "Yerleşik ve Sponsorlu",
    "Cat_MicrosoftApps": "Microsoft Uygulamaları",
    "Cat_BingWeb": "Bing ve Web Servisleri",
    "Cat_XboxGaming": "Xbox ve Oyun",
    "Cat_UtilitiesProd": "Araçlar ve Verimlilik",
    "Cat_AI_Assistants": "Yapay Zeka ve Asistanlar",
    "Cat_Browsers": "Tarayıcılar",
    "Cat_Utilities": "Yardımcı Araçlar",
    "Cat_Development": "Geliştirme",
    "Cat_Document": "Belge ve PDF",
    "Cat_MultimediaTools": "Medya ve Ses",
    "Cat_Games": "Oyunlar",
    "Cat_Communications": "İletişim",
    "Cat_ProTools": "Gelişmiş Araçlar",
    "Cat_MicrosoftTools": "Microsoft Araçları",
    "DescPreinstalledApp": "Windows ile gelen ön yüklü uygulama ({0}).",
    "HomeWelcomeTitle": "Bu bilgisayarı nasıl kurmak istersiniz?",
    "HomeWelcomeSubtitle": "Standart veya Developer profilini seçip tek tıkla kurun ya da her adımı tek tek seçerek özelleştirin.",
    "PresetStandardBadge": "STANDART",
    "PresetDevBadge": "GELİŞTİRİCİ",
    "BtnHomeStepByStep": "Tek Tek Seçerek İlerle",
    "BtnHomeQuickApply": "Profili Hemen Uygula",
    "BtnWizardBack": "Geri",
    "BtnWizardNext": "İleri",
    "BtnWizardHome": "Ana Ekran",
    "LblWizardStep": "Adım {0} / {1} — {2}",
    "StepAppsTitle": "Uygulamalar ve Paketler",
    "StepGpuTitle": "Ekran Kartı ve Bileşenler",
    "StepCleanupTitle": "Gereksiz Uygulamalar ve AI",
    "StepTweaksTitle": "Sistem Ayarları ve DNS",
    "StepReviewTitle": "Özet ve Uygula",
    "LblStep1Title": "Adım 1: Kurulacak Uygulamaları Seçin",
    "LblStep2Title": "Adım 2: Ekran Kartı Durumu ve Temel Bileşenler",
    "LblStep3Title": "Adım 3: Ön Yüklü Uygulama ve AI Temizliği",
    "LblStep4Title": "Adım 4: Sistem Ayarları ve DNS Yapılandırması",
    "ReviewSubtitle": "Değişiklikler Windows'a uygulanmadan önce her adımda seçtiklerinizi son kez kontrol edin.",
    "ReviewAppsHeader": "Kurulacak Uygulamalar",
    "ReviewGpuHeader": "Ekran Kartı Araçları ve Bileşenler",
    "ReviewCleanupHeader": "Kaldırılacak Uygulamalar",
    "ReviewTweaksHeader": "Sistem Ayarları ve DNS",
    "OptCreateRestorePoint": "Değişikliklerden önce Sistem Geri Yükleme Noktası oluştur (Önerilen)",
    "OptRestartExplorer": "Sistem ayarları uygulandıktan sonra Windows Gezgini'ni yeniden başlat",
    "ChkQueueOneDrive": "OneDrive'ı da kaldır ve devre dışı bırak",
    "DnsKeepCurrent": "Mevcut DNS'i Koru (Değişiklik Yok)",
    "DnsResetDhcp": "Otomatik DNS'e Sıfırla (DHCP)",
    "BtnApplyAllSetup": "Kurulumu Uygula ({0} işlem)",
    "LblQueuedCount": "{0} seçili",
    "LblNoneQueued": "Seçim yok",
    "LblAppsSummaryMixed": "{0} yeni ({1} zaten kurulu)",
    "BtnBlockWuDrivers": "Windows Update'in ekran kartı sürücülerini güncellemesini engelle",
    "ReviewResultTitleOk": "Kurulum Tamamlandı",
    "ReviewResultTitleWarn": "Bazı Uyarılarla Tamamlandı",
    "ReviewResultBody": "{0} uygulama kuruldu, {1} atlandı, {2} hata | {3} ayar uygulandı, {4} paket kaldırıldı",
    "ReviewOfflineNote": "İnternet algılanmadı: çevrimiçi uygulama indirmeleri atlandı.",
    "StatusRecommended": "Önerilen",
    "BtnRestartAsAdmin": "Yönetici Olarak Başlat",
    "BtnSaveConfig": "Profili Kaydet",
    "BtnLoadConfig": "Profil Yükle",
    "ChkDebloatInstalledOnly": "Yalnızca kurulu olanlar",
    "LblDaysShort": "g",
    "BtnCopyLogs": "Kopyala",
    "BtnClearLogs": "Temizle",
    "ReviewRebootNote": "Tüm sistem ayarlarının ve politikaların tam devreye girmesi için bilgisayarı yeniden başlatmanız önerilir.",
    "ChkAppsHideInstalled": "Kurulu olanları gizle",
    "ReviewAdminWarnText": "Yönetici yetkisi olmadan çalışıyor. Sistem ayarları, OneDrive kaldırma, DNS ve Geri Yükleme Noktası için yönetici izni gerekir.",
    "ProgressApplyingTweaks": "Ayar uygulanıyor",
    "ProgressApplyingCleanup": "Ön yüklü uygulamalar temizleniyor...",
    "ProgressInstallingApp": "Kuruluyor: {0}...",
    "MsgConfirmApply": "{0} yeni uygulama, {1} GPU/bileşen, {2} temizlik hedefi ve {3} sistem/DNS ayarı Windows'a uygulanacak. Devam edilsin mi?",
    "MsgConfirmCloseBusy": "Arka planda kurulum işlemleri devam ediyor. WinForge'u kapatmak istediğinizden emin misiniz?",
    "BtnCancelSetup": "İptal Et",
    "MsgLogsCopied": "Kayıtlar panoya kopyalandı.",
    "ReviewCancelledNote": "İşlem kullanıcı isteğiyle yarıda durduruldu.",
    "ChkAppsSelectedOnly": "Yalnızca seçililer",
    "MsgStepScanningWait": "Bu aşama için arka plan taraması hâlâ devam ediyor. Lütfen bekleyin.",
    "BtnSelectVisible": "Görünenleri Seç",
    "TipRescan": "Mevcut sistem durumunu yeniden tara",
    "BtnOpenLogFile": "Log Dosyasını Aç",
    "Cat_DeveloperTools": "Geliştirici Araçları",
    "Cat_MicrosoftEcosystem": "Microsoft Ekosistemi",
    "BtnCopySummary": "Özeti Kopyala"
  },
  "de-DE": {
    "_meta": {
      "Code": "de-DE",
      "NativeName": "Deutsch",
      "EnglishName": "German"
    },
    "AppSubtitle": "Windows-Ersteinrichtungs- und Optimierungssuite",
    "HeaderLanguage": "Sprache",
    "BtnRevertSelected": "Zurücksetzen",
    "BtnClearSelection": "Leeren",
    "BtnSelectRecommended": "Empfohlen",
    "BtnUpgradeAll": "Alle aktualisieren",
    "BtnDetectGpu": "GPU neu scannen",
    "BtnOpenDriverPortal": "Treiberportal",
    "BtnResetDns": "DHCP zurücksetzen",
    "BtnRestartExplorer": "Explorer neu starten",
    "BtnRepairWinget": "Winget reparieren",
    "LblSearchPlaceholder": "Suchen...",
    "LblCoreRuntimes": "Basis-Laufzeiten",
    "LblDnsTitle": "DNS & Netzwerk",
    "StatusReady": "Bereit",
    "StatusWorking": "Wird ausgeführt...",
    "StatusApplied": "Angewendet",
    "StatusDefault": "Standard",
    "StatusInstalled": "Installiert",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Protokoll",
    "BtnHideLogs": "Ausblenden",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROZESSOR",
    "TelRamLabel": "SPEICHER",
    "TelToolingLabel": "PAKETE",
    "TelWingetReady": "Winget Bereit",
    "TelWingetMissing": "Winget Fehlt",
    "PresetEssentialTitle": "Standard-Einrichtung",
    "PresetEssentialDesc": "Wichtige Alltags-Apps, Datenschutz- & Werbe-Bereinigung und klassische UI-Optimierung.",
    "PresetDevTitle": "Entwickler-Arbeitsplatz",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, lange Pfade und klassisches Kontextmenü.",
    "LblPresetMeta": "{0} Apps  ·  {1} Einstellungen  ·  Bereinigung",
    "LblAllCategories": "Alle Kategorien",
    "LblSelectedCount": "{0} ausgewählt",
    "StatusAvailable": "Verfügbar",
    "GpuDriverVer": "TREIBERVERSION",
    "GpuDriverDate": "TREIBERDATUM",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Treiber-Tool",
    "BtnInstallDdu": "DDU installieren",
    "StatusGpuOk": "Aktuell",
    "StatusGpuUpdate": "Update empfohlen",
    "StatusGpuMissing": "Treiber fehlt",
    "GpuWuNotChecked": "Klicken Sie auf GPU neu scannen für Windows Update.",
    "GpuWuNone": "Kein neuerer Grafiktreiber in Windows Update.",
    "GpuWuFound": "Windows Update bietet: {0}",
    "GpuRecNvidia": "Installierter NVIDIA-Zweig {0} ({1}). WHQL Game Ready oder Studio über NVCleanstall / NVIDIA-Portal empfohlen.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Direktes AMD Adrenalin WHQL-Paket empfohlen.",
    "GpuRecIntelLegacy": "Intel 7.–10. Gen UHD ({0}, {1}). Intel Legacy WHQL oder Intel DSA empfohlen.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Einheitlicher Intel Arc & Iris Xe WHQL-Treiber empfohlen.",
    "GpuRecBasic": "KRITISCH: Microsoft Basic Display Adapter aktiv! Bitte Hersteller-Treiber installieren.",
    "StatusSafe": "Sicher",
    "StatusCaution": "Vorsicht",
    "StatusAbsent": "Nicht vorhanden",
    "StatusUnchecked": "Ungeprüft",
    "MsgInitialized": "Bereit. Aktive Sprache: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "KATEGORIE",
    "ColPackage": "PAKET-ID",
    "ColDescription": "BESCHREIBUNG",
    "ColStatus": "STATUS",
    "Cat_Ads": "Werbung & Vorschläge",
    "Cat_AI": "KI & Copilot",
    "Cat_Appearance": "Darstellung",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "Datei-Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Leistung",
    "Cat_Privacy": "Datenschutz & Telemetrie",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskleiste",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Integriert & Gesponsert",
    "Cat_MicrosoftApps": "Microsoft-Apps",
    "Cat_BingWeb": "Bing & Webdienste",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Werkzeuge & Produktivität",
    "Cat_AI_Assistants": "KI & Assistenten",
    "Cat_Browsers": "Browser",
    "Cat_Utilities": "Werkzeuge",
    "Cat_Development": "Entwicklung",
    "Cat_Document": "Dokumente & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Spiele",
    "Cat_Communications": "Kommunikation",
    "Cat_ProTools": "Profi-Tools",
    "Cat_MicrosoftTools": "Microsoft-Tools",
    "DescPreinstalledApp": "Vorinstallierte Windows-App ({0}).",
    "HomeWelcomeTitle": "Wie möchten Sie diesen PC einrichten?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "ENTWICKLER",
    "BtnHomeStepByStep": "Schritt für Schritt anpassen",
    "BtnHomeQuickApply": "Profil schnell anwenden",
    "BtnWizardBack": "Zurück",
    "BtnWizardNext": "Weiter",
    "BtnWizardHome": "Start",
    "LblWizardStep": "Schritt {0} von {1} — {2}",
    "StepAppsTitle": "Anwendungen & Pakete",
    "StepGpuTitle": "GPU & Laufzeiten",
    "StepCleanupTitle": "App-Bereinigung & KI",
    "StepTweaksTitle": "System & DNS",
    "StepReviewTitle": "Überprüfen & Anwenden",
    "LblStep1Title": "Schritt 1: Anwendungen zur Installation auswählen",
    "LblStep2Title": "Schritt 2: GPU-Diagnose & Kern-Laufzeiten",
    "LblStep3Title": "Schritt 3: Bereinigung vorinstallierter Apps & KI",
    "LblStep4Title": "Schritt 4: Systemoptimierungen & DNS-Konfiguration",
    "ReviewSubtitle": "Überprüfen Sie alle ausgewählten Schritte vor dem Anwenden auf Windows.",
    "ReviewAppsHeader": "Zu installierende Anwendungen",
    "ReviewGpuHeader": "GPU-Tools & Laufzeiten",
    "ReviewCleanupHeader": "Zu entfernende Apps",
    "ReviewTweaksHeader": "Systemoptimierungen & DNS",
    "OptCreateRestorePoint": "Vor Änderungen einen Systemwiederherstellungspunkt erstellen (Empfohlen)",
    "OptRestartExplorer": "Windows-Explorer nach dem Anwenden neu starten",
    "ChkQueueOneDrive": "Microsoft OneDrive entfernen & deaktivieren",
    "DnsKeepCurrent": "Aktuelles DNS beibehalten",
    "DnsResetDhcp": "Auf Automatisch zurücksetzen (DHCP)",
    "BtnApplyAllSetup": "Setup anwenden ({0} Aktionen)",
    "LblQueuedCount": "{0} ausgewählt",
    "LblNoneQueued": "Keine Auswahl",
    "LblAppsSummaryMixed": "{0} neu ({1} bereits installiert)",
    "BtnBlockWuDrivers": "Windows Update daran hindern, GPU-Treiber zu überschreiben",
    "ReviewResultTitleOk": "Einrichtung abgeschlossen",
    "ReviewResultTitleWarn": "Mit Hinweisen abgeschlossen",
    "ReviewResultBody": "{0} Apps installiert, {1} übersprungen, {2} fehlgeschlagen | {3} Optimierungen, {4} entfernt",
    "ReviewOfflineNote": "Keine Internetverbindung: Online-Downloads wurden übersprungen.",
    "StatusRecommended": "Empfohlen",
    "BtnRestartAsAdmin": "Als Admin neu starten",
    "BtnSaveConfig": "Profil speichern",
    "BtnLoadConfig": "Profil laden",
    "ChkDebloatInstalledOnly": "Nur installierte",
    "LblDaysShort": "T",
    "BtnCopyLogs": "Kopieren",
    "BtnClearLogs": "Leeren",
    "ReviewRebootNote": "Starten Sie den PC neu, damit alle Systemrichtlinien vollständig wirksam werden.",
    "ChkAppsHideInstalled": "Installierte ausblenden",
    "ReviewAdminWarnText": "Ohne Administratorrechte gestartet. Systemrichtlinien, OneDrive-Entfernung, DNS und Wiederherstellungspunkte erfordern erhöhte Rechte.",
    "ProgressApplyingTweaks": "Optimierung wird angewendet",
    "ProgressApplyingCleanup": "Vorinstallierte Apps werden bereinigt...",
    "ProgressInstallingApp": "Installiere {0}...",
    "MsgConfirmApply": "{0} Apps, {1} GPU-/Laufzeit-Tools, {2} Bereinigungsziele und {3} System-/DNS-Optimierungen anwenden?",
    "MsgConfirmCloseBusy": "Im Hintergrund laufen noch Installationsaufgaben. WinForge wirklich schließen?",
    "BtnCancelSetup": "Abbrechen",
    "MsgLogsCopied": "Protokolle in die Zwischenablage kopiert.",
    "ReviewCancelledNote": "Vorgang durch Benutzerabbruch vorzeitig beendet.",
    "ChkAppsSelectedOnly": "Nur ausgewählte",
    "MsgStepScanningWait": "Der Hintergrundscan für diesen Schritt läuft noch. Bitte warten Sie einen Moment.",
    "BtnSelectVisible": "Sichtbare wählen",
    "TipRescan": "Aktuellen Systemstatus neu scannen",
    "BtnOpenLogFile": "Logdatei öffnen",
    "Cat_DeveloperTools": "Entwicklertools",
    "Cat_MicrosoftEcosystem": "Microsoft-Ökosystem",
    "BtnCopySummary": "Übersicht kopieren"
  },
  "fr-FR": {
    "_meta": {
      "Code": "fr-FR",
      "NativeName": "Français",
      "EnglishName": "French"
    },
    "AppSubtitle": "Suite de configuration et d'optimisation post-installation",
    "HeaderLanguage": "Langue",
    "BtnRevertSelected": "Rétablir",
    "BtnClearSelection": "Effacer",
    "BtnSelectRecommended": "Recommandé",
    "BtnUpgradeAll": "Tout mettre à jour",
    "BtnDetectGpu": "Réanalyser le GPU",
    "BtnOpenDriverPortal": "Portail pilotes",
    "BtnResetDns": "Réinitialiser DHCP",
    "BtnRestartExplorer": "Redémarrer Explorer",
    "BtnRepairWinget": "Réparer Winget",
    "LblSearchPlaceholder": "Rechercher...",
    "LblCoreRuntimes": "Runtimes essentiels",
    "LblDnsTitle": "DNS & Réseau",
    "StatusReady": "Prêt",
    "StatusWorking": "En cours...",
    "StatusApplied": "Appliqué",
    "StatusDefault": "Par défaut",
    "StatusInstalled": "Installé",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Journaux",
    "BtnHideLogs": "Masquer",
    "TelOsLabel": "SYSTÈME",
    "TelCpuLabel": "PROCESSEUR",
    "TelRamLabel": "MÉMOIRE & DISQUE",
    "TelToolingLabel": "PAQUETS",
    "TelWingetReady": "Winget Prêt",
    "TelWingetMissing": "Winget Absent",
    "PresetEssentialTitle": "Configuration Standard",
    "PresetEssentialDesc": "Applications courantes, suppression télémétrie/pubs et ergonomie Windows classique.",
    "PresetDevTitle": "Poste Développeur",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, chemins longs et menu classique.",
    "LblPresetMeta": "{0} Apps  ·  {1} Réglages  ·  Nettoyage",
    "LblAllCategories": "Toutes catégories",
    "LblSelectedCount": "{0} sélectionné(s)",
    "StatusAvailable": "Disponible",
    "GpuDriverVer": "VERSION DU PILOTE",
    "GpuDriverDate": "DATE DU PILOTE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Outil Pilote",
    "BtnInstallDdu": "Installer DDU",
    "StatusGpuOk": "À jour",
    "StatusGpuUpdate": "Mise à jour conseillée",
    "StatusGpuMissing": "Pilote manquant",
    "GpuWuNotChecked": "Cliquez sur Réanalyser le GPU pour vérifier Windows Update.",
    "GpuWuNone": "Aucun pilote plus récent dans Windows Update.",
    "GpuWuFound": "Windows Update propose : {0}",
    "GpuRecNvidia": "Branche NVIDIA {0} ({1}). Pilote WHQL Game Ready ou Studio via NVCleanstall recommandé.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Installeur officiel AMD Adrenalin WHQL recommandé.",
    "GpuRecIntelLegacy": "Intel UHD 7e–10e gén. ({0}, {1}). Pilote Intel WHQL ou Intel DSA recommandé.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Pilote unifié Intel Arc & Iris Xe WHQL recommandé.",
    "GpuRecBasic": "CRITIQUE : Carte vidéo de base Microsoft active ! Installez le pilote constructeur.",
    "StatusSafe": "Sûr",
    "StatusCaution": "Prudence",
    "StatusAbsent": "Absent",
    "StatusUnchecked": "Non vérifié",
    "MsgInitialized": "Prêt. Langue : {0} (Système : {1}).",
    "ColName": "NOM",
    "ColCategory": "CATÉGORIE",
    "ColPackage": "ID DU PAQUET",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUT",
    "Cat_Ads": "Publicités & Suggestions",
    "Cat_AI": "IA & Copilot",
    "Cat_Appearance": "Apparence",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "Explorateur de fichiers",
    "Cat_Gaming": "Jeux vidéo",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Confidentialité & Télémétrie",
    "Cat_System": "Système",
    "Cat_Taskbar": "Barre des tâches",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Intégrées & Sponsorisées",
    "Cat_MicrosoftApps": "Apps Microsoft",
    "Cat_BingWeb": "Bing & Services Web",
    "Cat_XboxGaming": "Xbox & Jeux",
    "Cat_UtilitiesProd": "Utilitaires & Productivité",
    "Cat_AI_Assistants": "IA & Assistants",
    "Cat_Browsers": "Navigateurs",
    "Cat_Utilities": "Utilitaires",
    "Cat_Development": "Développement",
    "Cat_Document": "Documents & PDF",
    "Cat_MultimediaTools": "Multimédia",
    "Cat_Games": "Jeux",
    "Cat_Communications": "Communication",
    "Cat_ProTools": "Outils Pro",
    "Cat_MicrosoftTools": "Outils Microsoft",
    "DescPreinstalledApp": "Application Windows préinstallée ({0}).",
    "HomeWelcomeTitle": "Comment souhaitez-vous configurer ce PC ?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DÉVELOPPEUR",
    "BtnHomeStepByStep": "Personnaliser étape par étape",
    "BtnHomeQuickApply": "Appliquer le profil",
    "BtnWizardBack": "Retour",
    "BtnWizardNext": "Suivant",
    "BtnWizardHome": "Accueil",
    "LblWizardStep": "Étape {0} sur {1} — {2}",
    "StepAppsTitle": "Applications & Paquets",
    "StepGpuTitle": "GPU & Bibliothèques",
    "StepCleanupTitle": "Nettoyage & IA",
    "StepTweaksTitle": "Système & DNS",
    "StepReviewTitle": "Vérifier & Appliquer",
    "LblStep1Title": "Étape 1 : Sélectionner les applications à installer",
    "LblStep2Title": "Étape 2 : Diagnostic GPU & Bibliothèques système",
    "LblStep3Title": "Étape 3 : Nettoyage des applications & IA",
    "LblStep4Title": "Étape 4 : Réglages système & Configuration DNS",
    "ReviewSubtitle": "Vérifiez vos choix avant d'appliquer les modifications à Windows.",
    "ReviewAppsHeader": "Applications à installer",
    "ReviewGpuHeader": "Outils GPU & Runtimes",
    "ReviewCleanupHeader": "Applications à supprimer",
    "ReviewTweaksHeader": "Réglages système & DNS",
    "OptCreateRestorePoint": "Créer un point de restauration système avant modifications (Recommandé)",
    "OptRestartExplorer": "Redémarrer l'Explorateur Windows après les réglages",
    "ChkQueueOneDrive": "Supprimer et désactiver Microsoft OneDrive",
    "DnsKeepCurrent": "Conserver le DNS actuel",
    "DnsResetDhcp": "Réinitialiser en automatique (DHCP)",
    "BtnApplyAllSetup": "Appliquer ({0} actions)",
    "LblQueuedCount": "{0} en attente",
    "LblNoneQueued": "Aucune sélection",
    "LblAppsSummaryMixed": "{0} nouvelles ({1} déjà installées)",
    "BtnBlockWuDrivers": "Empêcher Windows Update d'écraser les pilotes GPU",
    "ReviewResultTitleOk": "Configuration terminée",
    "ReviewResultTitleWarn": "Terminé avec avertissements",
    "ReviewResultBody": "{0} installées, {1} ignorées, {2} échouées | {3} réglages, {4} supprimées",
    "ReviewOfflineNote": "Aucune connexion Internet : téléchargements en ligne ignorés.",
    "StatusRecommended": "Recommandé",
    "BtnRestartAsAdmin": "Relancer en admin",
    "BtnSaveConfig": "Enregistrer le profil",
    "BtnLoadConfig": "Charger un profil",
    "ChkDebloatInstalledOnly": "Installés uniquement",
    "LblDaysShort": "j",
    "BtnCopyLogs": "Copier",
    "BtnClearLogs": "Effacer",
    "ReviewRebootNote": "Redémarrez votre PC pour que tous les réglages système prennent pleinement effet.",
    "ChkAppsHideInstalled": "Masquer installés",
    "ReviewAdminWarnText": "Exécution sans droits administrateur. Les stratégies système, OneDrive, DNS et points de restauration exigent une élévation.",
    "ProgressApplyingTweaks": "Application du réglage",
    "ProgressApplyingCleanup": "Nettoyage des applications préinstallées...",
    "ProgressInstallingApp": "Installation de {0}...",
    "MsgConfirmApply": "Appliquer {0} applications, {1} outils GPU/runtimes, {2} nettoyages et {3} réglages système/DNS ?",
    "MsgConfirmCloseBusy": "Des tâches d'installation sont en cours en arrière-plan. Voulez-vous vraiment fermer WinForge ?",
    "BtnCancelSetup": "Annuler",
    "MsgLogsCopied": "Journaux copiés dans le presse-papiers.",
    "ReviewCancelledNote": "Opération interrompue à la demande de l'utilisateur.",
    "ChkAppsSelectedOnly": "Sélectionnés uniquement",
    "MsgStepScanningWait": "L’analyse en arrière-plan de cette étape est toujours en cours. Veuillez patienter.",
    "BtnSelectVisible": "Tout cocher",
    "TipRescan": "Réanalyser l’état actuel du système",
    "BtnOpenLogFile": "Ouvrir le journal",
    "Cat_DeveloperTools": "Outils de développement",
    "Cat_MicrosoftEcosystem": "Écosystème Microsoft",
    "BtnCopySummary": "Copier le résumé"
  },
  "es-ES": {
    "_meta": {
      "Code": "es-ES",
      "NativeName": "Español",
      "EnglishName": "Spanish"
    },
    "AppSubtitle": "Suite de configuración y optimización post-instalación",
    "HeaderLanguage": "Idioma",
    "BtnRevertSelected": "Revertir selección",
    "BtnClearSelection": "Limpiar",
    "BtnSelectRecommended": "Recomendado",
    "BtnUpgradeAll": "Actualizar todo",
    "BtnDetectGpu": "Reescanear GPU",
    "BtnOpenDriverPortal": "Portal de drivers",
    "BtnResetDns": "Restablecer DHCP",
    "BtnRestartExplorer": "Reiniciar Explorador",
    "BtnRepairWinget": "Reparar Winget",
    "LblSearchPlaceholder": "Buscar...",
    "LblCoreRuntimes": "Runtimes esenciales",
    "LblDnsTitle": "DNS y Red",
    "StatusReady": "Listo",
    "StatusWorking": "Procesando...",
    "StatusApplied": "Aplicado",
    "StatusDefault": "Predeterminado",
    "StatusInstalled": "Instalado",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "ESTÁNDAR",
    "BtnShowLogs": "Registros",
    "BtnHideLogs": "Ocultar",
    "TelOsLabel": "SISTEMA",
    "TelCpuLabel": "PROCESADOR",
    "TelRamLabel": "MEMORIA Y DISCO",
    "TelToolingLabel": "PAQUETES",
    "TelWingetReady": "Winget Listo",
    "TelWingetMissing": "Falta Winget",
    "PresetEssentialTitle": "Configuración Estándar",
    "PresetEssentialDesc": "Apps básicas, eliminación de telemetría/anuncios y ergonomía clásica de Windows.",
    "PresetDevTitle": "Estación de Desarrollo",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, rutas largas y menú clásico.",
    "LblPresetMeta": "{0} Apps  ·  {1} Ajustes  ·  Limpieza",
    "LblAllCategories": "Todas las categorías",
    "LblSelectedCount": "{0} seleccionados",
    "StatusAvailable": "Disponible",
    "GpuDriverVer": "VERSIÓN DRIVER",
    "GpuDriverDate": "FECHA DRIVER",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Herramienta Driver",
    "BtnInstallDdu": "Instalar DDU",
    "StatusGpuOk": "Saludable",
    "StatusGpuUpdate": "Actualización sugerida",
    "StatusGpuMissing": "Sin controlador",
    "GpuWuNotChecked": "Pulse Reescanear GPU para consultar Windows Update.",
    "GpuWuNone": "Sin controlador gráfico más reciente en Windows Update.",
    "GpuWuFound": "Windows Update ofrece: {0}",
    "GpuRecNvidia": "Rama NVIDIA {0} ({1}). Se recomienda WHQL Game Ready o Studio vía NVCleanstall o portal oficial.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Se recomienda el instalador oficial AMD Adrenalin WHQL.",
    "GpuRecIntelLegacy": "Intel UHD 7.ª–10.ª Gen ({0}, {1}). Use Intel Legacy WHQL o Intel DSA.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Se recomienda el controlador unificado Intel Arc & Iris Xe WHQL.",
    "GpuRecBasic": "CRÍTICO: Adaptador de pantalla básico de Microsoft activo. Instale el controlador oficial.",
    "StatusSafe": "Seguro",
    "StatusCaution": "Precaución",
    "StatusAbsent": "Ausente",
    "StatusUnchecked": "Sin revisar",
    "MsgInitialized": "Listo. Idioma activo: {0} (Sistema: {1}).",
    "ColName": "NOMBRE",
    "ColCategory": "CATEGORÍA",
    "ColPackage": "ID DE PAQUETE",
    "ColDescription": "DESCRIPCIÓN",
    "ColStatus": "ESTADO",
    "Cat_Ads": "Anuncios y Sugerencias",
    "Cat_AI": "IA y Copilot",
    "Cat_Appearance": "Apariencia",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "Explorador de archivos",
    "Cat_Gaming": "Juegos y Rendimiento",
    "Cat_Performance": "Rendimiento",
    "Cat_Privacy": "Privacidad y Telemetría",
    "Cat_System": "Sistema",
    "Cat_Taskbar": "Barra de tareas",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Integradas y Patrocinadas",
    "Cat_MicrosoftApps": "Apps de Microsoft",
    "Cat_BingWeb": "Bing y Servicios Web",
    "Cat_XboxGaming": "Xbox y Juegos",
    "Cat_UtilitiesProd": "Utilidades y Productividad",
    "Cat_AI_Assistants": "IA y Asistentes",
    "Cat_Browsers": "Navegadores",
    "Cat_Utilities": "Utilidades",
    "Cat_Development": "Desarrollo",
    "Cat_Document": "Documentos y PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Juegos",
    "Cat_Communications": "Comunicación",
    "Cat_ProTools": "Herramientas Pro",
    "Cat_MicrosoftTools": "Herramientas Microsoft",
    "DescPreinstalledApp": "Aplicación preinstalada de Windows ({0}).",
    "HomeWelcomeTitle": "¿Cómo desea configurar este equipo?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "ESTÁNDAR",
    "PresetDevBadge": "DESARROLLADOR",
    "BtnHomeStepByStep": "Personalizar paso a paso",
    "BtnHomeQuickApply": "Aplicar perfil rápido",
    "BtnWizardBack": "Atrás",
    "BtnWizardNext": "Siguiente",
    "BtnWizardHome": "Inicio",
    "LblWizardStep": "Paso {0} de {1} — {2}",
    "StepAppsTitle": "Aplicaciones",
    "StepGpuTitle": "GPU y Runtimes",
    "StepCleanupTitle": "Limpieza e IA",
    "StepTweaksTitle": "Sistema y DNS",
    "StepReviewTitle": "Revisar y Aplicar",
    "LblStep1Title": "Paso 1: Seleccionar aplicaciones a instalar",
    "LblStep2Title": "Paso 2: Diagnóstico de GPU y componentes base",
    "LblStep3Title": "Paso 3: Limpieza de apps preinstaladas e IA",
    "LblStep4Title": "Paso 4: Ajustes del sistema y configuración DNS",
    "ReviewSubtitle": "Revise cada paso antes de aplicar los cambios en Windows.",
    "ReviewAppsHeader": "Aplicaciones a instalar",
    "ReviewGpuHeader": "Herramientas GPU y Runtimes",
    "ReviewCleanupHeader": "Aplicaciones a eliminar",
    "ReviewTweaksHeader": "Ajustes del sistema y DNS",
    "OptCreateRestorePoint": "Crear un punto de restauración del sistema antes de aplicar (Recomendado)",
    "OptRestartExplorer": "Reiniciar el Explorador de Windows tras aplicar ajustes",
    "ChkQueueOneDrive": "Eliminar y desactivar Microsoft OneDrive",
    "DnsKeepCurrent": "Mantener DNS actual (Sin cambios)",
    "DnsResetDhcp": "Restablecer a automático (DHCP)",
    "BtnApplyAllSetup": "Aplicar ({0} acciones)",
    "LblQueuedCount": "{0} en cola",
    "LblNoneQueued": "Nada seleccionado",
    "LblAppsSummaryMixed": "{0} nuevas ({1} ya instaladas)",
    "BtnBlockWuDrivers": "Evitar que Windows Update sobrescriba los controladores GPU",
    "ReviewResultTitleOk": "Configuración completada",
    "ReviewResultTitleWarn": "Completado con avisos",
    "ReviewResultBody": "{0} instaladas, {1} omitidas, {2} con error | {3} ajustes, {4} eliminadas",
    "ReviewOfflineNote": "Sin conexión a Internet: se omitieron las descargas en línea.",
    "StatusRecommended": "Recomendado",
    "BtnRestartAsAdmin": "Reiniciar como admin",
    "BtnSaveConfig": "Guardar perfil",
    "BtnLoadConfig": "Cargar perfil",
    "ChkDebloatInstalledOnly": "Solo instaladas",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copiar",
    "BtnClearLogs": "Limpiar",
    "ReviewRebootNote": "Reinicie su PC para que todas las políticas y ajustes surtan efecto por completo.",
    "ChkAppsHideInstalled": "Ocultar instaladas",
    "ReviewAdminWarnText": "Ejecutando sin privilegios de administrador. Políticas del sistema, OneDrive, DNS y puntos de restauración requieren elevación.",
    "ProgressApplyingTweaks": "Aplicando ajuste",
    "ProgressApplyingCleanup": "Limpiando aplicaciones preinstaladas...",
    "ProgressInstallingApp": "Instalando {0}...",
    "MsgConfirmApply": "¿Aplicar {0} apps, {1} herramientas GPU/runtimes, {2} limpiezas y {3} ajustes de sistema/DNS?",
    "MsgConfirmCloseBusy": "Hay tareas de configuración ejecutándose en segundo plano. ¿Seguro que desea cerrar WinForge?",
    "BtnCancelSetup": "Cancelar",
    "MsgLogsCopied": "Registros copiados al portapapeles.",
    "ReviewCancelledNote": "Operación detenida antes de finalizar por cancelación del usuario.",
    "ChkAppsSelectedOnly": "Solo seleccionados",
    "MsgStepScanningWait": "El análisis en segundo plano de este paso sigue en curso. Espere un momento.",
    "BtnSelectVisible": "Sel. visibles",
    "TipRescan": "Volver a escanear el estado del sistema",
    "BtnOpenLogFile": "Abrir registro",
    "Cat_DeveloperTools": "Herramientas dev",
    "Cat_MicrosoftEcosystem": "Ecosistema Microsoft",
    "BtnCopySummary": "Copiar resumen"
  },
  "it-IT": {
    "_meta": {
      "Code": "it-IT",
      "NativeName": "Italiano",
      "EnglishName": "Italian"
    },
    "AppSubtitle": "Suite di configurazione e ottimizzazione post-installazione",
    "HeaderLanguage": "Lingua",
    "BtnRevertSelected": "Ripristina",
    "BtnClearSelection": "Cancella",
    "BtnSelectRecommended": "Consigliati",
    "BtnUpgradeAll": "Aggiorna tutto",
    "BtnDetectGpu": "Riscansiona GPU",
    "BtnOpenDriverPortal": "Portale driver",
    "BtnResetDns": "Ripristina DHCP",
    "BtnRestartExplorer": "Riavvia Explorer",
    "BtnRepairWinget": "Ripara Winget",
    "LblSearchPlaceholder": "Cerca...",
    "LblCoreRuntimes": "Runtime essenziali",
    "LblDnsTitle": "DNS e Rete",
    "StatusReady": "Pronto",
    "StatusWorking": "In corso...",
    "StatusApplied": "Applicato",
    "StatusDefault": "Predefinito",
    "StatusInstalled": "Installato",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Log",
    "BtnHideLogs": "Nascondi",
    "TelOsLabel": "SISTEMA",
    "TelCpuLabel": "PROCESSORE",
    "TelRamLabel": "MEMORIA E DISCO",
    "TelToolingLabel": "PACCHETTI",
    "TelWingetReady": "Winget Pronto",
    "TelWingetMissing": "Winget Assente",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} App  ·  {1} Impostazioni  ·  Pulizia",
    "LblAllCategories": "Tutte le categorie",
    "LblSelectedCount": "{0} selezionati",
    "StatusAvailable": "Disponibile",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Installa DDU",
    "StatusGpuOk": "Aggiornato",
    "StatusGpuUpdate": "Aggiornamento consigliato",
    "StatusGpuMissing": "Driver mancante",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Sicuro",
    "StatusCaution": "Attenzione",
    "StatusAbsent": "Assente",
    "StatusUnchecked": "Non verificato",
    "MsgInitialized": "Pronto. Lingua attiva: {0} (Sistema: {1}).",
    "ColName": "NOME",
    "ColCategory": "CATEGORIA",
    "ColPackage": "ID PACCHETTO",
    "ColDescription": "DESCRIZIONE",
    "ColStatus": "STATO",
    "Cat_Ads": "Annunci e Suggerimenti",
    "Cat_AI": "IA e Copilot",
    "Cat_Appearance": "Aspetto",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "Esplora file",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Prestazioni",
    "Cat_Privacy": "Privacy e Telemetria",
    "Cat_System": "Sistema",
    "Cat_Taskbar": "Barra delle applicazioni",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Preinstallate e Sponsorizzate",
    "Cat_MicrosoftApps": "App Microsoft",
    "Cat_BingWeb": "Bing e Servizi Web",
    "Cat_XboxGaming": "Xbox e Giochi",
    "Cat_UtilitiesProd": "Utilità e Produttività",
    "Cat_AI_Assistants": "IA e Assistenti",
    "Cat_Browsers": "Browser",
    "Cat_Utilities": "Utilità",
    "Cat_Development": "Sviluppo",
    "Cat_Document": "Documenti e PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Giochi",
    "Cat_Communications": "Comunicazione",
    "Cat_ProTools": "Strumenti Pro",
    "Cat_MicrosoftTools": "Strumenti Microsoft",
    "DescPreinstalledApp": "App Windows preinstallata ({0}).",
    "HomeWelcomeTitle": "Come desideri configurare questo PC?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "SVILUPPATORE",
    "BtnHomeStepByStep": "Personalizza passo dopo passo",
    "BtnHomeQuickApply": "Applica profilo rapido",
    "BtnWizardBack": "Indietro",
    "BtnWizardNext": "Avanti",
    "BtnWizardHome": "Home",
    "LblWizardStep": "Passaggio {0} di {1} — {2}",
    "StepAppsTitle": "Applicazioni",
    "StepGpuTitle": "GPU e Runtime",
    "StepCleanupTitle": "Pulizia e IA",
    "StepTweaksTitle": "Sistema e DNS",
    "StepReviewTitle": "Rivedi e Applica",
    "LblStep1Title": "Passaggio 1: Seleziona applicazioni da installare",
    "LblStep2Title": "Passaggio 2: Diagnostica GPU e componenti base",
    "LblStep3Title": "Passaggio 3: Pulizia app preinstallate e IA",
    "LblStep4Title": "Passaggio 4: Impostazioni di sistema e DNS",
    "ReviewSubtitle": "Controlla le selezioni prima di applicare le modifiche a Windows.",
    "ReviewAppsHeader": "Applicazioni da installare",
    "ReviewGpuHeader": "Strumenti GPU e Runtime",
    "ReviewCleanupHeader": "App da rimuovere",
    "ReviewTweaksHeader": "Impostazioni di sistema e DNS",
    "OptCreateRestorePoint": "Crea un punto di ripristino di sistema prima delle modifiche (Consigliato)",
    "OptRestartExplorer": "Riavvia Esplora risorse dopo le modifiche di sistema",
    "ChkQueueOneDrive": "Rimuovi e disattiva Microsoft OneDrive",
    "DnsKeepCurrent": "Mantieni DNS attuale",
    "DnsResetDhcp": "Ripristina automatico (DHCP)",
    "BtnApplyAllSetup": "Applica ({0} azioni)",
    "LblQueuedCount": "{0} in coda",
    "LblNoneQueued": "Nessuna selezione",
    "LblAppsSummaryMixed": "{0} nuove ({1} già installate)",
    "BtnBlockWuDrivers": "Impedisci a Windows Update di sovrascrivere i driver GPU",
    "ReviewResultTitleOk": "Configurazione completata",
    "ReviewResultTitleWarn": "Completata con avvisi",
    "ReviewResultBody": "{0} installate, {1} saltate, {2} errori | {3} ottimizzazioni, {4} rimosse",
    "ReviewOfflineNote": "Nessuna connessione Internet: download online saltati.",
    "StatusRecommended": "Consigliato",
    "BtnRestartAsAdmin": "Riavvia come Admin",
    "BtnSaveConfig": "Salva profilo",
    "BtnLoadConfig": "Carica profilo",
    "ChkDebloatInstalledOnly": "Solo installate",
    "LblDaysShort": "g",
    "BtnCopyLogs": "Copia",
    "BtnClearLogs": "Pulisci",
    "ReviewRebootNote": "Riavvia il PC affinché tutte le modifiche di sistema abbiano pieno effetto.",
    "ChkAppsHideInstalled": "Nascondi installate",
    "ReviewAdminWarnText": "Esecuzione senza privilegi di amministratore. Criteri di sistema, rimozione OneDrive, DNS e punti di ripristino richiedono elevazione.",
    "ProgressApplyingTweaks": "Applicazione regolazione",
    "ProgressApplyingCleanup": "Pulizia app preinstallate...",
    "ProgressInstallingApp": "Installazione di {0}...",
    "MsgConfirmApply": "Applicare {0} app, {1} strumenti GPU/runtime, {2} pulizie e {3} regolazioni sistema/DNS?",
    "MsgConfirmCloseBusy": "Le attività di configurazione sono in esecuzione. Chiudere davvero WinForge?",
    "BtnCancelSetup": "Annulla",
    "MsgLogsCopied": "Log copiati negli appunti.",
    "ReviewCancelledNote": "Operazione interrotta anticipatamente dall'utente.",
    "ChkAppsSelectedOnly": "Solo selezionati",
    "MsgStepScanningWait": "La scansione in background per questo passaggio è ancora in corso. Attendi un momento.",
    "BtnSelectVisible": "Selez. visibili",
    "TipRescan": "Ripeti scansione stato sistema",
    "BtnOpenLogFile": "Apri file log",
    "Cat_DeveloperTools": "Strumenti sviluppo",
    "Cat_MicrosoftEcosystem": "Ecosistema Microsoft",
    "BtnCopySummary": "Copia riepilogo"
  },
  "pt-BR": {
    "_meta": {
      "Code": "pt-BR",
      "NativeName": "Português (Brasil)",
      "EnglishName": "Portuguese (Brazil)"
    },
    "AppSubtitle": "Suíte de Configuração e Otimização Pós-Instalação",
    "HeaderLanguage": "Idioma",
    "BtnRevertSelected": "Reverter Seleção",
    "BtnClearSelection": "Limpar",
    "BtnSelectRecommended": "Recomendado",
    "BtnUpgradeAll": "Atualizar Tudo",
    "BtnDetectGpu": "Reescanear GPU",
    "BtnOpenDriverPortal": "Portal de Drivers",
    "BtnResetDns": "Redefinir DHCP",
    "BtnRestartExplorer": "Reiniciar Explorer",
    "BtnRepairWinget": "Reparar Winget",
    "LblSearchPlaceholder": "Pesquisar...",
    "LblCoreRuntimes": "Runtimes Essenciais",
    "LblDnsTitle": "DNS e Rede",
    "StatusReady": "Pronto",
    "StatusWorking": "Executando...",
    "StatusApplied": "Aplicado",
    "StatusDefault": "Padrão",
    "StatusInstalled": "Instalado",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "PADRÃO",
    "BtnShowLogs": "Registros",
    "BtnHideLogs": "Ocultar",
    "TelOsLabel": "SISTEMA",
    "TelCpuLabel": "PROCESSADOR",
    "TelRamLabel": "MEMÓRIA E DISCO",
    "TelToolingLabel": "PACOTES",
    "TelWingetReady": "Winget Pronto",
    "TelWingetMissing": "Winget Ausente",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} Apps  ·  {1} Ajustes  ·  Limpeza",
    "LblAllCategories": "Todas categorias",
    "LblSelectedCount": "{0} selecionados",
    "StatusAvailable": "Disponível",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Instalar DDU",
    "StatusGpuOk": "Atualizado",
    "StatusGpuUpdate": "Atualização recomendada",
    "StatusGpuMissing": "Driver ausente",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Seguro",
    "StatusCaution": "Cuidado",
    "StatusAbsent": "Ausente",
    "StatusUnchecked": "Não verificado",
    "MsgInitialized": "Pronto. Idioma ativo: {0} (Sistema: {1}).",
    "ColName": "NOME",
    "ColCategory": "CATEGORIA",
    "ColPackage": "ID DO PACOTE",
    "ColDescription": "DESCRIÇÃO",
    "ColStatus": "STATUS",
    "Cat_Ads": "Anúncios e Sugestões",
    "Cat_AI": "IA e Copilot",
    "Cat_Appearance": "Aparência",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "Explorador de Arquivos",
    "Cat_Gaming": "Jogos e Desempenho",
    "Cat_Performance": "Desempenho",
    "Cat_Privacy": "Privacidade e Telemetria",
    "Cat_System": "Sistema",
    "Cat_Taskbar": "Barra de Tarefas",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Integrados e Patrocinados",
    "Cat_MicrosoftApps": "Apps Microsoft",
    "Cat_BingWeb": "Bing e Serviços Web",
    "Cat_XboxGaming": "Xbox e Jogos",
    "Cat_UtilitiesProd": "Utilitários e Produtividade",
    "Cat_AI_Assistants": "IA e Assistentes",
    "Cat_Browsers": "Navegadores",
    "Cat_Utilities": "Utilitários",
    "Cat_Development": "Desenvolvimento",
    "Cat_Document": "Documentos e PDF",
    "Cat_MultimediaTools": "Multimídia",
    "Cat_Games": "Jogos",
    "Cat_Communications": "Comunicação",
    "Cat_ProTools": "Ferramentas Pro",
    "Cat_MicrosoftTools": "Ferramentas Microsoft",
    "DescPreinstalledApp": "Aplicativo pré-instalado do Windows ({0}).",
    "HomeWelcomeTitle": "Como você gostaria de configurar este PC?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "PADRÃO",
    "PresetDevBadge": "DESENVOLVEDOR",
    "BtnHomeStepByStep": "Personalizar passo a passo",
    "BtnHomeQuickApply": "Aplicar perfil rápido",
    "BtnWizardBack": "Voltar",
    "BtnWizardNext": "Avançar",
    "BtnWizardHome": "Início",
    "LblWizardStep": "Passo {0} de {1} — {2}",
    "StepAppsTitle": "Aplicativos",
    "StepGpuTitle": "GPU e Runtimes",
    "StepCleanupTitle": "Limpeza e IA",
    "StepTweaksTitle": "Sistema e DNS",
    "StepReviewTitle": "Revisar e Aplicar",
    "LblStep1Title": "Passo 1: Selecionar aplicativos para instalar",
    "LblStep2Title": "Passo 2: Diagnóstico de GPU e Runtimes",
    "LblStep3Title": "Passo 3: Limpeza de apps pré-instalados e IA",
    "LblStep4Title": "Passo 4: Ajustes do sistema e DNS",
    "ReviewSubtitle": "Revise tudo o que foi selecionado antes de aplicar no Windows.",
    "ReviewAppsHeader": "Aplicativos para instalar",
    "ReviewGpuHeader": "Ferramentas GPU e Runtimes",
    "ReviewCleanupHeader": "Aplicativos para remover",
    "ReviewTweaksHeader": "Ajustes do sistema e DNS",
    "OptCreateRestorePoint": "Criar um Ponto de Restauração antes das alterações (Recomendado)",
    "OptRestartExplorer": "Reiniciar o Windows Explorer após aplicar os ajustes",
    "ChkQueueOneDrive": "Remover e desativar o Microsoft OneDrive",
    "DnsKeepCurrent": "Manter DNS atual (Sem alterações)",
    "DnsResetDhcp": "Redefinir para automático (DHCP)",
    "BtnApplyAllSetup": "Aplicar ({0} ações)",
    "LblQueuedCount": "{0} na fila",
    "LblNoneQueued": "Nenhum selecionado",
    "LblAppsSummaryMixed": "{0} novos ({1} já instalados)",
    "BtnBlockWuDrivers": "Impedir que o Windows Update sobrescreva drivers de GPU",
    "ReviewResultTitleOk": "Configuração concluída",
    "ReviewResultTitleWarn": "Concluído com avisos",
    "ReviewResultBody": "{0} instalados, {1} ignorados, {2} falharam | {3} ajustes, {4} removidos",
    "ReviewOfflineNote": "Sem internet: downloads on-line foram ignorados.",
    "StatusRecommended": "Recomendado",
    "BtnRestartAsAdmin": "Reiniciar como Admin",
    "BtnSaveConfig": "Salvar perfil",
    "BtnLoadConfig": "Carregar perfil",
    "ChkDebloatInstalledOnly": "Somente instalados",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copiar",
    "BtnClearLogs": "Limpar",
    "ReviewRebootNote": "Reinicie o PC para garantir que todas as configurações entrem em vigor.",
    "ChkAppsHideInstalled": "Ocultar instalados",
    "ReviewAdminWarnText": "Executando sem privilégios de administrador. Políticas do sistema, remoção do OneDrive, DNS e pontos de restauração exigem elevação.",
    "ProgressApplyingTweaks": "Aplicando ajuste",
    "ProgressApplyingCleanup": "Limpando aplicativos pré-instalados...",
    "ProgressInstallingApp": "Instalando {0}...",
    "MsgConfirmApply": "Aplicar {0} aplicativos, {1} ferramentas GPU/runtimes, {2} limpezas e {3} ajustes de sistema/DNS?",
    "MsgConfirmCloseBusy": "As tarefas de configuração estão em andamento. Deseja realmente fechar o WinForge?",
    "BtnCancelSetup": "Cancelar",
    "MsgLogsCopied": "Logs copiados para a área de transferência.",
    "ReviewCancelledNote": "Operação interrompida pelo usuário.",
    "ChkAppsSelectedOnly": "Somente selecionados",
    "MsgStepScanningWait": "A verificação em segundo plano desta etapa ainda está em andamento. Aguarde um momento.",
    "BtnSelectVisible": "Sel. visíveis",
    "TipRescan": "Verificar status do sistema novamente",
    "BtnOpenLogFile": "Abrir arquivo de log",
    "Cat_DeveloperTools": "Ferramentas Dev",
    "Cat_MicrosoftEcosystem": "Ecossistema Microsoft",
    "BtnCopySummary": "Copiar resumo"
  },
  "pt-PT": {
    "_meta": {
      "Code": "pt-PT",
      "NativeName": "Português (Portugal)",
      "EnglishName": "Portuguese (Portugal)"
    },
    "AppSubtitle": "Suite de Configuração e Otimização Pós-Instalação",
    "HeaderLanguage": "Idioma",
    "BtnRevertSelected": "Reverter Seleção",
    "BtnClearSelection": "Limpar",
    "BtnSelectRecommended": "Recomendado",
    "BtnUpgradeAll": "Atualizar Tudo",
    "BtnDetectGpu": "Reanalisar GPU",
    "BtnOpenDriverPortal": "Portal de Drivers",
    "BtnResetDns": "Repor DHCP",
    "BtnRestartExplorer": "Reiniciar Explorador",
    "BtnRepairWinget": "Reparar Winget",
    "LblSearchPlaceholder": "Pesquisar...",
    "LblCoreRuntimes": "Runtimes Essenciais",
    "LblDnsTitle": "DNS e Rede",
    "StatusReady": "Pronto",
    "StatusWorking": "A processar...",
    "StatusApplied": "Aplicado",
    "StatusDefault": "Predefinido",
    "StatusInstalled": "Instalado",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "PADRÃO",
    "BtnShowLogs": "Registos",
    "BtnHideLogs": "Ocultar",
    "TelOsLabel": "SISTEMA",
    "TelCpuLabel": "PROCESSADOR",
    "TelRamLabel": "MEMÓRIA E DISCO",
    "TelToolingLabel": "PACOTES",
    "TelWingetReady": "Winget Pronto",
    "TelWingetMissing": "Winget Em Falta",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} Apps  ·  {1} Ajustes  ·  Limpeza",
    "LblAllCategories": "Todas categorias",
    "LblSelectedCount": "{0} selecionados",
    "StatusAvailable": "Disponível",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Instalar DDU",
    "StatusGpuOk": "Atualizado",
    "StatusGpuUpdate": "Atualização recomendada",
    "StatusGpuMissing": "Controlador em falta",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Seguro",
    "StatusCaution": "Atenção",
    "StatusAbsent": "Ausente",
    "StatusUnchecked": "Não verificado",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Como pretende configurar este PC?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "PADRÃO",
    "PresetDevBadge": "PROGRAMADOR",
    "BtnHomeStepByStep": "Personalizar passo a passo",
    "BtnHomeQuickApply": "Aplicar perfil rapidamente",
    "BtnWizardBack": "Anterior",
    "BtnWizardNext": "Seguinte",
    "BtnWizardHome": "Início",
    "LblWizardStep": "Passo {0} de {1} — {2}",
    "StepAppsTitle": "Aplicações",
    "StepGpuTitle": "GPU e Runtimes",
    "StepCleanupTitle": "Limpeza e IA",
    "StepTweaksTitle": "Sistema e DNS",
    "StepReviewTitle": "Rever e Aplicar",
    "LblStep1Title": "Passo 1: Selecionar aplicações a instalar",
    "LblStep2Title": "Passo 2: Diagnóstico GPU e componentes base",
    "LblStep3Title": "Passo 3: Limpeza de aplicações e IA",
    "LblStep4Title": "Passo 4: Definições do sistema e DNS",
    "ReviewSubtitle": "Reveja todas as seleções antes de aplicar alterações no Windows.",
    "ReviewAppsHeader": "Aplicações a instalar",
    "ReviewGpuHeader": "Ferramentas GPU e Runtimes",
    "ReviewCleanupHeader": "Aplicações a remover",
    "ReviewTweaksHeader": "Sistema e DNS",
    "OptCreateRestorePoint": "Criar ponto de restauro antes das alterações (Recomendado)",
    "OptRestartExplorer": "Reiniciar Explorador do Windows após os ajustes",
    "ChkQueueOneDrive": "Remover e desativar o Microsoft OneDrive",
    "DnsKeepCurrent": "Manter DNS atual",
    "DnsResetDhcp": "Repor automático (DHCP)",
    "BtnApplyAllSetup": "Aplicar ({0} ações)",
    "LblQueuedCount": "{0} em fila",
    "LblNoneQueued": "Nenhuma seleção",
    "LblAppsSummaryMixed": "{0} novas ({1} já instaladas)",
    "BtnBlockWuDrivers": "Impedir o Windows Update de substituir controladores GPU",
    "ReviewResultTitleOk": "Configuração concluída",
    "ReviewResultTitleWarn": "Concluído com avisos",
    "ReviewResultBody": "{0} instaladas, {1} ignoradas, {2} falharam | {3} ajustes, {4} removidas",
    "ReviewOfflineNote": "Sem ligação à Internet: transferências ignoradas.",
    "StatusRecommended": "Recomendado",
    "BtnRestartAsAdmin": "Reiniciar como Admin",
    "BtnSaveConfig": "Guardar perfil",
    "BtnLoadConfig": "Carregar perfil",
    "ChkDebloatInstalledOnly": "Apenas instaladas",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copiar",
    "BtnClearLogs": "Limpar",
    "ReviewRebootNote": "Reinicie o PC para que todas as políticas entrem em vigor.",
    "ChkAppsHideInstalled": "Ocultar instaladas",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Aplicar {0} apps, {1} ferramentas GPU, {2} limpezas e {3} ajustes de sistema/DNS?",
    "MsgConfirmCloseBusy": "Existem tarefas de configuração em curso. Pretende mesmo fechar o WinForge?",
    "BtnCancelSetup": "Cancelar",
    "MsgLogsCopied": "Registos copiados para a área de transferência.",
    "ReviewCancelledNote": "Operação interrompida pelo utilizador.",
    "ChkAppsSelectedOnly": "Apenas selecionados",
    "MsgStepScanningWait": "A verificação em segundo plano deste passo ainda está em curso. Aguarde um momento.",
    "BtnSelectVisible": "Sel. visíveis",
    "TipRescan": "Verificar estado do sistema novamente",
    "BtnOpenLogFile": "Abrir ficheiro de log",
    "Cat_DeveloperTools": "Ferramentas Dev",
    "Cat_MicrosoftEcosystem": "Ecossistema Microsoft",
    "BtnCopySummary": "Copiar resumo"
  },
  "ru-RU": {
    "_meta": {
      "Code": "ru-RU",
      "NativeName": "Русский",
      "EnglishName": "Russian"
    },
    "AppSubtitle": "Комплект настройки и оптимизации Windows после установки",
    "HeaderLanguage": "Язык",
    "BtnRevertSelected": "Сбросить",
    "BtnClearSelection": "Очистить",
    "BtnSelectRecommended": "Рекомендуемые",
    "BtnUpgradeAll": "Обновить все",
    "BtnDetectGpu": "Пересканировать GPU",
    "BtnOpenDriverPortal": "Портал драйверов",
    "BtnResetDns": "Сброс DHCP",
    "BtnRestartExplorer": "Перезапуск Explorer",
    "BtnRepairWinget": "Восстановить Winget",
    "LblSearchPlaceholder": "Поиск...",
    "LblCoreRuntimes": "Базовые среды выполнения",
    "LblDnsTitle": "DNS и Сеть",
    "StatusReady": "Готово",
    "StatusWorking": "Выполняется...",
    "StatusApplied": "Применено",
    "StatusDefault": "По умолчанию",
    "StatusInstalled": "Установлено",
    "BadgeAdmin": "АДМИН",
    "BadgeStandardUser": "ОБЫЧНЫЙ",
    "BtnShowLogs": "Журнал",
    "BtnHideLogs": "Скрыть",
    "TelOsLabel": "СИСТЕМА",
    "TelCpuLabel": "ПРОЦЕССОР",
    "TelRamLabel": "ПАМЯТЬ И ДИСК",
    "TelToolingLabel": "ПАКЕТЫ",
    "TelWingetReady": "Winget Готов",
    "TelWingetMissing": "Winget Нет",
    "PresetEssentialTitle": "Стандартная настройка",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} прил.  ·  {1} настр.  ·  Очистка",
    "LblAllCategories": "Все категории",
    "LblSelectedCount": "Выбрано: {0}",
    "StatusAvailable": "Доступно",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Установить DDU",
    "StatusGpuOk": "Актуально",
    "StatusGpuUpdate": "Рекомендуется обновить",
    "StatusGpuMissing": "Нет драйвера",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Безопасно",
    "StatusCaution": "Осторожно",
    "StatusAbsent": "Отсутствует",
    "StatusUnchecked": "Не проверено",
    "MsgInitialized": "Готово. Активный язык: {0} (ОС: {1}).",
    "ColName": "ИМЯ",
    "ColCategory": "КАТЕГОРИЯ",
    "ColPackage": "ID ПАКЕТА",
    "ColDescription": "ОПИСАНИЕ",
    "ColStatus": "СТАТУС",
    "Cat_Ads": "Реклама и советы",
    "Cat_AI": "ИИ и Copilot",
    "Cat_Appearance": "Внешний вид",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "Проводник",
    "Cat_Gaming": "Игры и производительность",
    "Cat_Performance": "Производительность",
    "Cat_Privacy": "Конфиденциальность и телеметрия",
    "Cat_System": "Система",
    "Cat_Taskbar": "Панель задач",
    "Cat_Updates": "Центр обновлений",
    "Cat_BuiltInSponsored": "Встроенные и рекламные",
    "Cat_MicrosoftApps": "Приложения Microsoft",
    "Cat_BingWeb": "Bing и веб-службы",
    "Cat_XboxGaming": "Xbox и игры",
    "Cat_UtilitiesProd": "Утилиты и продуктивность",
    "Cat_AI_Assistants": "ИИ и ассистенты",
    "Cat_Browsers": "Браузеры",
    "Cat_Utilities": "Утилиты",
    "Cat_Development": "Разработка",
    "Cat_Document": "Документы и PDF",
    "Cat_MultimediaTools": "Мультимедиа",
    "Cat_Games": "Игры",
    "Cat_Communications": "Связь",
    "Cat_ProTools": "Проф. инструменты",
    "Cat_MicrosoftTools": "Средства Microsoft",
    "DescPreinstalledApp": "Предустановленное приложение Windows ({0}).",
    "HomeWelcomeTitle": "Как вы хотите настроить этот ПК?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "СТАНДАРТ",
    "PresetDevBadge": "РАЗРАБОТЧИК",
    "BtnHomeStepByStep": "Настроить по шагам",
    "BtnHomeQuickApply": "Применить профиль сразу",
    "BtnWizardBack": "Назад",
    "BtnWizardNext": "Далее",
    "BtnWizardHome": "Главная",
    "LblWizardStep": "Шаг {0} из {1} — {2}",
    "StepAppsTitle": "Приложения",
    "StepGpuTitle": "GPU и компоненты",
    "StepCleanupTitle": "Очистка и ИИ",
    "StepTweaksTitle": "Система и DNS",
    "StepReviewTitle": "Обзор и запуск",
    "LblStep1Title": "Шаг 1: Выберите приложения для установки",
    "LblStep2Title": "Шаг 2: Диагностика GPU и базовые компоненты",
    "LblStep3Title": "Шаг 3: Очистка встроенных приложений и ИИ",
    "LblStep4Title": "Шаг 4: Настройки системы и DNS",
    "ReviewSubtitle": "Проверьте выбранные параметры перед применением к Windows.",
    "ReviewAppsHeader": "Приложения к установке",
    "ReviewGpuHeader": "Средства GPU и компоненты",
    "ReviewCleanupHeader": "Удаляемые приложения",
    "ReviewTweaksHeader": "Настройки системы и DNS",
    "OptCreateRestorePoint": "Создать точку восстановления системы перед изменениями (Рекомендуется)",
    "OptRestartExplorer": "Перезапустить Проводник Windows после применения настроек",
    "ChkQueueOneDrive": "Удалить и отключить Microsoft OneDrive",
    "DnsKeepCurrent": "Оставить текущий DNS",
    "DnsResetDhcp": "Сбросить на автоматический (DHCP)",
    "BtnApplyAllSetup": "Применить ({0} действий)",
    "LblQueuedCount": "{0} выбрано",
    "LblNoneQueued": "Ничего не выбрано",
    "LblAppsSummaryMixed": "{0} новых ({1} уже установлено)",
    "BtnBlockWuDrivers": "Запретить Windows Update обновлять драйверы видеокарты",
    "ReviewResultTitleOk": "Настройка завершена",
    "ReviewResultTitleWarn": "Завершено с предупреждениями",
    "ReviewResultBody": "{0} установлено, {1} пропущено, {2} ошибок | {3} настроек, {4} удалено",
    "ReviewOfflineNote": "Нет подключения к сети: загрузка пакетов пропущена.",
    "StatusRecommended": "Рекомендуется",
    "BtnRestartAsAdmin": "Запуск от админа",
    "BtnSaveConfig": "Сохранить профиль",
    "BtnLoadConfig": "Загрузить профиль",
    "ChkDebloatInstalledOnly": "Только установленные",
    "LblDaysShort": "д",
    "BtnCopyLogs": "Копировать",
    "BtnClearLogs": "Очистить",
    "ReviewRebootNote": "Перезагрузите ПК, чтобы все системные параметры и политики вступили в силу.",
    "ChkAppsHideInstalled": "Скрыть установленные",
    "ReviewAdminWarnText": "Запущено без прав администратора. Системные политики, удаление OneDrive, DNS и точки восстановления требуют повышения прав.",
    "ProgressApplyingTweaks": "Применение настройки",
    "ProgressApplyingCleanup": "Очистка предустановленных приложений...",
    "ProgressInstallingApp": "Установка {0}...",
    "MsgConfirmApply": "Применить {0} приложений, {1} компонентов GPU, {2} очисток и {3} настроек системы/DNS?",
    "MsgConfirmCloseBusy": "Задачи настройки всё ещё выполняются в фоне. Вы уверены, что хотите закрыть WinForge?",
    "BtnCancelSetup": "Отмена",
    "MsgLogsCopied": "Журнал скопирован в буфер обмена.",
    "ReviewCancelledNote": "Операция остановлена пользователем.",
    "ChkAppsSelectedOnly": "Только выбранные",
    "MsgStepScanningWait": "Фоновая проверка для этого шага ещё выполняется. Подождите немного.",
    "BtnSelectVisible": "Выбрать видимые",
    "TipRescan": "Повторно проверить состояние системы",
    "BtnOpenLogFile": "Открыть лог",
    "Cat_DeveloperTools": "Для разработчиков",
    "Cat_MicrosoftEcosystem": "Экосистема Microsoft",
    "BtnCopySummary": "Копировать сводку"
  },
  "uk-UA": {
    "_meta": {
      "Code": "uk-UA",
      "NativeName": "Українська",
      "EnglishName": "Ukrainian"
    },
    "AppSubtitle": "Набір налаштування та оптимізації Windows після встановлення",
    "HeaderLanguage": "Мова",
    "BtnRevertSelected": "Відновити",
    "BtnClearSelection": "Очистити",
    "BtnSelectRecommended": "Рекомендовані",
    "BtnUpgradeAll": "Оновити все",
    "BtnDetectGpu": "Пересканувати GPU",
    "BtnOpenDriverPortal": "Портал драйверів",
    "BtnResetDns": "Скинути DHCP",
    "BtnRestartExplorer": "Перезапуск Explorer",
    "BtnRepairWinget": "Відновити Winget",
    "LblSearchPlaceholder": "Пошук...",
    "LblCoreRuntimes": "Базові середовища",
    "LblDnsTitle": "DNS і Мережа",
    "StatusReady": "Готово",
    "StatusWorking": "Виконується...",
    "StatusApplied": "Застосовано",
    "StatusDefault": "Типово",
    "StatusInstalled": "Встановлено",
    "BadgeAdmin": "АДМІН",
    "BadgeStandardUser": "ЗВИЧАЙНИЙ",
    "BtnShowLogs": "Журнал",
    "BtnHideLogs": "Сховати",
    "TelOsLabel": "СИСТЕМА",
    "TelCpuLabel": "ПРОЦЕСОР",
    "TelRamLabel": "ПАМ'ЯТЬ І ДИСК",
    "TelToolingLabel": "ПАКЕТИ",
    "TelWingetReady": "Winget Готовий",
    "TelWingetMissing": "Winget Відсутній",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} прогр.  ·  {1} налашт.  ·  Очищення",
    "LblAllCategories": "Усі категорії",
    "LblSelectedCount": "Вибрано: {0}",
    "StatusAvailable": "Доступно",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Встановити DDU",
    "StatusGpuOk": "Актуально",
    "StatusGpuUpdate": "Бажано оновити",
    "StatusGpuMissing": "Немає драйвера",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Безпечно",
    "StatusCaution": "Обережно",
    "StatusAbsent": "Відсутній",
    "StatusUnchecked": "Не перевірено",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Приватність і телеметрія",
    "Cat_System": "Система",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Вбудовані та рекламні",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Попередньо встановлена програма Windows ({0}).",
    "HomeWelcomeTitle": "Як ви хочете налаштувати цей ПК?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "СТАНДАРТ",
    "PresetDevBadge": "РОЗРОБНИК",
    "BtnHomeStepByStep": "Налаштувати покроково",
    "BtnHomeQuickApply": "Швидко застосувати профіль",
    "BtnWizardBack": "Назад",
    "BtnWizardNext": "Далі",
    "BtnWizardHome": "Головна",
    "LblWizardStep": "Крок {0} з {1} — {2}",
    "StepAppsTitle": "Програми",
    "StepGpuTitle": "GPU та компоненти",
    "StepCleanupTitle": "Очищення та ШІ",
    "StepTweaksTitle": "Система та DNS",
    "StepReviewTitle": "Огляд і запуск",
    "LblStep1Title": "Крок 1: Виберіть програми для встановлення",
    "LblStep2Title": "Крок 2: Діагностика GPU та базові компоненти",
    "LblStep3Title": "Крок 3: Очищення вбудованих програм та ШІ",
    "LblStep4Title": "Крок 4: Системні налаштування та DNS",
    "ReviewSubtitle": "Перевірте вибрані параметри перед застосуванням змін.",
    "ReviewAppsHeader": "Програми для встановлення",
    "ReviewGpuHeader": "Інструменти GPU та компоненти",
    "ReviewCleanupHeader": "Програми для видалення",
    "ReviewTweaksHeader": "Системні налаштування та DNS",
    "OptCreateRestorePoint": "Створити точку відновлення системи перед змінами (Рекомендовано)",
    "OptRestartExplorer": "Перезапустити Провідник Windows після застосування налаштувань",
    "ChkQueueOneDrive": "Видалити та вимкнути Microsoft OneDrive",
    "DnsKeepCurrent": "Залишити поточний DNS",
    "DnsResetDhcp": "Скинути на автоматичний (DHCP)",
    "BtnApplyAllSetup": "Застосувати ({0} дій)",
    "LblQueuedCount": "{0} вибрано",
    "LblNoneQueued": "Нічого не вибрано",
    "LblAppsSummaryMixed": "{0} нових ({1} вже встановлено)",
    "BtnBlockWuDrivers": "Заборонити Windows Update перезаписувати драйвери GPU",
    "ReviewResultTitleOk": "Налаштування завершено",
    "ReviewResultTitleWarn": "Завершено із зауваженнями",
    "ReviewResultBody": "{0} встановлено, {1} пропущено, {2} помилок | {3} налаштувань, {4} видалено",
    "ReviewOfflineNote": "Немає інтернету: завантаження онлайн-пакетів пропущено.",
    "StatusRecommended": "Рекомендовано",
    "BtnRestartAsAdmin": "Запуск від адміна",
    "BtnSaveConfig": "Зберегти профіль",
    "BtnLoadConfig": "Завантажити профіль",
    "ChkDebloatInstalledOnly": "Лише встановлені",
    "LblDaysShort": "д",
    "BtnCopyLogs": "Копіювати",
    "BtnClearLogs": "Очистити",
    "ReviewRebootNote": "Перезавантажте ПК, щоб усі системні параметри та політики набули чинності.",
    "ChkAppsHideInstalled": "Приховати встановлені",
    "ReviewAdminWarnText": "Запущено без прав адміністратора. Системні політики, видалення OneDrive, DNS і точки відновлення потребують підвищення прав.",
    "ProgressApplyingTweaks": "Застосування налаштування",
    "ProgressApplyingCleanup": "Очищення попередньо встановлених програм...",
    "ProgressInstallingApp": "Встановлення {0}...",
    "MsgConfirmApply": "Застосувати {0} програм, {1} компонентів GPU, {2} очищень і {3} системних/DNS налаштувань?",
    "MsgConfirmCloseBusy": "Завдання налаштування ще виконуються у фоні. Ви впевнені, що хочете закрити WinForge?",
    "BtnCancelSetup": "Скасувати",
    "MsgLogsCopied": "Журнал скопійовано до буфера обміну.",
    "ReviewCancelledNote": "Операцію зупинено користувачем.",
    "ChkAppsSelectedOnly": "Лише вибрані",
    "MsgStepScanningWait": "Фонова перевірка для цього кроку ще триває. Будь ласка, зачекайте.",
    "BtnSelectVisible": "Вибрати видимі",
    "TipRescan": "Повторно перевірити стан системи",
    "BtnOpenLogFile": "Відкрити лог",
    "Cat_DeveloperTools": "Для розробників",
    "Cat_MicrosoftEcosystem": "Екосистема Microsoft",
    "BtnCopySummary": "Копіювати підсумок"
  },
  "pl-PL": {
    "_meta": {
      "Code": "pl-PL",
      "NativeName": "Polski",
      "EnglishName": "Polish"
    },
    "AppSubtitle": "Pakiet konfiguracji i optymalizacji po instalacji Windows",
    "HeaderLanguage": "Język",
    "BtnRevertSelected": "Przywróć",
    "BtnClearSelection": "Wyczyść",
    "BtnSelectRecommended": "Zalecane",
    "BtnUpgradeAll": "Aktualizuj wszystko",
    "BtnDetectGpu": "Skanuj GPU ponownie",
    "BtnOpenDriverPortal": "Portal sterowników",
    "BtnResetDns": "Resetuj DHCP",
    "BtnRestartExplorer": "Uruchom ponownie Explorer",
    "BtnRepairWinget": "Napraw Winget",
    "LblSearchPlaceholder": "Szukaj...",
    "LblCoreRuntimes": "Środowiska uruchomieniowe",
    "LblDnsTitle": "DNS i Sieć",
    "StatusReady": "Gotowy",
    "StatusWorking": "Przetwarzanie...",
    "StatusApplied": "Zastosowano",
    "StatusDefault": "Domyślne",
    "StatusInstalled": "Zainstalowano",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Dziennik",
    "BtnHideLogs": "Ukryj",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESOR",
    "TelRamLabel": "PAMIĘĆ I DYSK",
    "TelToolingLabel": "PAKIETY",
    "TelWingetReady": "Winget Gotowy",
    "TelWingetMissing": "Brak Winget",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} aplikacji  ·  {1} opcji  ·  Czyszczenie",
    "LblAllCategories": "Wszystkie kategorie",
    "LblSelectedCount": "Wybrano: {0}",
    "StatusAvailable": "Dostępne",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Zainstaluj DDU",
    "StatusGpuOk": "Aktualny",
    "StatusGpuUpdate": "Zalecana aktualizacja",
    "StatusGpuMissing": "Brak sterownika",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Bezpieczne",
    "StatusCaution": "Ostrożnie",
    "StatusAbsent": "Brak",
    "StatusUnchecked": "Niesprawdzone",
    "MsgInitialized": "Gotowe. Aktywny język: {0} (System: {1}).",
    "ColName": "NAZWA",
    "ColCategory": "KATEGORIA",
    "ColPackage": "ID PAKIETU",
    "ColDescription": "OPIS",
    "ColStatus": "STATUS",
    "Cat_Ads": "Reklamy i sugestie",
    "Cat_AI": "AI i Copilot",
    "Cat_Appearance": "Wygląd",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "Eksplorator plików",
    "Cat_Gaming": "Gry i wydajność",
    "Cat_Performance": "Wydajność",
    "Cat_Privacy": "Prywatność i telemetria",
    "Cat_System": "System",
    "Cat_Taskbar": "Pasek zadań",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Wbudowane i sponsorowane",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Narzędzia i produktywność",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Przeglądarki",
    "Cat_Utilities": "Narzędzia",
    "Cat_Development": "Programowanie",
    "Cat_Document": "Dokumenty i PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Gry",
    "Cat_Communications": "Komunikacja",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Preinstalowana aplikacja Windows ({0}).",
    "HomeWelcomeTitle": "Jak chcesz skonfigurować ten komputer?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEWELOPER",
    "BtnHomeStepByStep": "Dostosuj krok po kroku",
    "BtnHomeQuickApply": "Zastosuj profil szybko",
    "BtnWizardBack": "Wstecz",
    "BtnWizardNext": "Dalej",
    "BtnWizardHome": "Start",
    "LblWizardStep": "Krok {0} z {1} — {2}",
    "StepAppsTitle": "Aplikacje",
    "StepGpuTitle": "GPU i biblioteki",
    "StepCleanupTitle": "Czyszczenie i AI",
    "StepTweaksTitle": "System i DNS",
    "StepReviewTitle": "Podsumowanie",
    "LblStep1Title": "Krok 1: Wybierz aplikacje do zainstalowania",
    "LblStep2Title": "Krok 2: Diagnostyka GPU i biblioteki",
    "LblStep3Title": "Krok 3: Czyszczenie aplikacji i funkcji AI",
    "LblStep4Title": "Krok 4: Ustawienia systemowe i DNS",
    "ReviewSubtitle": "Sprawdź wybrane opcje w każdym kroku przed zastosowaniem zmian.",
    "ReviewAppsHeader": "Aplikacje do instalacji",
    "ReviewGpuHeader": "Narzędzia GPU i biblioteki",
    "ReviewCleanupHeader": "Aplikacje do usunięcia",
    "ReviewTweaksHeader": "Ustawienia systemowe i DNS",
    "OptCreateRestorePoint": "Utwórz punkt przywracania systemu przed zmianami (Zalecane)",
    "OptRestartExplorer": "Uruchom ponownie Eksplorator Windows po zmianach",
    "ChkQueueOneDrive": "Usuń i wyłącz Microsoft OneDrive",
    "DnsKeepCurrent": "Zachowaj obecny DNS",
    "DnsResetDhcp": "Przywróć automatyczny (DHCP)",
    "BtnApplyAllSetup": "Zastosuj ({0} akcji)",
    "LblQueuedCount": "{0} w kolejce",
    "LblNoneQueued": "Brak wybranych",
    "LblAppsSummaryMixed": "{0} nowych ({1} już zainstalowanych)",
    "BtnBlockWuDrivers": "Zablokuj nadpisywanie sterowników GPU przez Windows Update",
    "ReviewResultTitleOk": "Konfiguracja zakończona",
    "ReviewResultTitleWarn": "Zakończono z uwagami",
    "ReviewResultBody": "{0} zainstalowano, {1} pominięto, {2} błędów | {3} ustawień, {4} usunięto",
    "ReviewOfflineNote": "Brak internetu: pominięto pobieranie pakietów online.",
    "StatusRecommended": "Zalecane",
    "BtnRestartAsAdmin": "Uruchom jako admin",
    "BtnSaveConfig": "Zapisz profil",
    "BtnLoadConfig": "Wczytaj profil",
    "ChkDebloatInstalledOnly": "Tylko zainstalowane",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Kopiuj",
    "BtnClearLogs": "Wyczyść",
    "ReviewRebootNote": "Uruchom ponownie komputer, aby wszystkie ustawienia systemowe zaczęły w pełni działać.",
    "ChkAppsHideInstalled": "Ukryj zainstalowane",
    "ReviewAdminWarnText": "Uruchomiono bez uprawnień administratora. Zasady systemowe, usuwanie OneDrive, DNS i punkty przywracania wymagają podniesienia uprawnień.",
    "ProgressApplyingTweaks": "Stosowanie ustawienia",
    "ProgressApplyingCleanup": "Czyszczenie preinstalowanych aplikacji...",
    "ProgressInstallingApp": "Instalowanie {0}...",
    "MsgConfirmApply": "Zastosować {0} aplikacji, {1} narzędzi GPU/bibliotek, {2} elementów czyszczenia i {3} ustawień systemu/DNS?",
    "MsgConfirmCloseBusy": "Zadania instalacyjne wciąż działają w tle. Czy na pewno chcesz zamknąć WinForge?",
    "BtnCancelSetup": "Anuluj",
    "MsgLogsCopied": "Dzienniki skopiowane do schowka.",
    "ReviewCancelledNote": "Operacja przerwana przez użytkownika.",
    "ChkAppsSelectedOnly": "Tylko wybrane",
    "MsgStepScanningWait": "Skanowanie w tle dla tego kroku nadal trwa. Proszę chwilę poczekać.",
    "BtnSelectVisible": "Zaznacz widoczne",
    "TipRescan": "Skanuj ponownie stan systemu",
    "BtnOpenLogFile": "Otwórz plik logu",
    "Cat_DeveloperTools": "Narzędzia dev",
    "Cat_MicrosoftEcosystem": "Ekosystem Microsoft",
    "BtnCopySummary": "Kopiuj podsumowanie"
  },
  "nl-NL": {
    "_meta": {
      "Code": "nl-NL",
      "NativeName": "Nederlands",
      "EnglishName": "Dutch"
    },
    "AppSubtitle": "Windows-installatie- en optimalisatiesuite",
    "HeaderLanguage": "Taal",
    "BtnRevertSelected": "Terugzetten",
    "BtnClearSelection": "Wissen",
    "BtnSelectRecommended": "Aanbevolen",
    "BtnUpgradeAll": "Alles bijwerken",
    "BtnDetectGpu": "GPU opnieuw scannen",
    "BtnOpenDriverPortal": "Driverportaal",
    "BtnResetDns": "DHCP resetten",
    "BtnRestartExplorer": "Explorer herstarten",
    "BtnRepairWinget": "Winget herstellen",
    "LblSearchPlaceholder": "Zoeken...",
    "LblCoreRuntimes": "Essentiële runtimes",
    "LblDnsTitle": "DNS & Netwerk",
    "StatusReady": "Gereed",
    "StatusWorking": "Bezig...",
    "StatusApplied": "Toegepast",
    "StatusDefault": "Standaard",
    "StatusInstalled": "Geïnstalleerd",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDAARD",
    "BtnShowLogs": "Logboek",
    "BtnHideLogs": "Verbergen",
    "TelOsLabel": "SYSTEEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "GEHEUGEN & SCHIJF",
    "TelToolingLabel": "PAKKETTEN",
    "TelWingetReady": "Winget Gereed",
    "TelWingetMissing": "Winget Ontbreekt",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} apps  ·  {1} opties  ·  Opruiming",
    "LblAllCategories": "Alle categorieën",
    "LblSelectedCount": "{0} geselecteerd",
    "StatusAvailable": "Beschikbaar",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "DDU installeren",
    "StatusGpuOk": "Actueel",
    "StatusGpuUpdate": "Update aanbevolen",
    "StatusGpuMissing": "Driver ontbreekt",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Veilig",
    "StatusCaution": "Voorzichtig",
    "StatusAbsent": "Afwezig",
    "StatusUnchecked": "Niet gecontroleerd",
    "MsgInitialized": "Gereed. Actieve taal: {0} (OS: {1}).",
    "ColName": "NAAM",
    "ColCategory": "CATEGORIE",
    "ColPackage": "PAKKET-ID",
    "ColDescription": "BESCHRIJVING",
    "ColStatus": "STATUS",
    "Cat_Ads": "Advertenties & Suggesties",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Uiterlijk",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "Verkenner",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Prestaties",
    "Cat_Privacy": "Privacy & Telemetrie",
    "Cat_System": "Systeem",
    "Cat_Taskbar": "Taakbalk",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Ingebouwd & Gesponsord",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Hulpprogramma's & Productiviteit",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Hulpprogramma's",
    "Cat_Development": "Ontwikkeling",
    "Cat_Document": "Documenten & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Spellen",
    "Cat_Communications": "Communicatie",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Vooraf geïnstalleerde Windows-app ({0}).",
    "HomeWelcomeTitle": "Hoe wilt u deze pc instellen?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDAARD",
    "PresetDevBadge": "ONTWIKKELAAR",
    "BtnHomeStepByStep": "Stap voor stap aanpassen",
    "BtnHomeQuickApply": "Profiel direct toepassen",
    "BtnWizardBack": "Terug",
    "BtnWizardNext": "Volgende",
    "BtnWizardHome": "Start",
    "LblWizardStep": "Stap {0} van {1} — {2}",
    "StepAppsTitle": "Applicaties",
    "StepGpuTitle": "GPU & Runtimes",
    "StepCleanupTitle": "Apps & AI opschonen",
    "StepTweaksTitle": "Systeem & DNS",
    "StepReviewTitle": "Controleren & Toepassen",
    "LblStep1Title": "Stap 1: Selecteer apps om te installeren",
    "LblStep2Title": "Stap 2: GPU-diagnose & Core Runtimes",
    "LblStep3Title": "Stap 3: Vooraf geïnstalleerde apps & AI opschonen",
    "LblStep4Title": "Stap 4: Systeeminstellingen & DNS",
    "ReviewSubtitle": "Controleer alle gekozen stappen voordat u wijzigingen toepast op Windows.",
    "ReviewAppsHeader": "Te installeren apps",
    "ReviewGpuHeader": "GPU-tools & Runtimes",
    "ReviewCleanupHeader": "Te verwijderen apps",
    "ReviewTweaksHeader": "Systeeminstellingen & DNS",
    "OptCreateRestorePoint": "Systeemherstelpunt maken vóór wijzigingen (Aanbevolen)",
    "OptRestartExplorer": "Windows Verkenner opnieuw starten na systeeminstellingen",
    "ChkQueueOneDrive": "Microsoft OneDrive verwijderen en uitschakelen",
    "DnsKeepCurrent": "Huidige DNS behouden",
    "DnsResetDhcp": "Herstellen naar automatisch (DHCP)",
    "BtnApplyAllSetup": "Toepassen ({0} acties)",
    "LblQueuedCount": "{0} in wachtrij",
    "LblNoneQueued": "Niets geselecteerd",
    "LblAppsSummaryMixed": "{0} nieuw ({1} al geïnstalleerd)",
    "BtnBlockWuDrivers": "Voorkom dat Windows Update GPU-stuurprogramma's overschrijft",
    "ReviewResultTitleOk": "Installatie voltooid",
    "ReviewResultTitleWarn": "Voltooid met meldingen",
    "ReviewResultBody": "{0} geïnstalleerd, {1} overgeslagen, {2} mislukt | {3} aanpassingen, {4} verwijderd",
    "ReviewOfflineNote": "Geen internet: online downloads zijn overgeslagen.",
    "StatusRecommended": "Aanbevolen",
    "BtnRestartAsAdmin": "Als admin herstarten",
    "BtnSaveConfig": "Profiel opslaan",
    "BtnLoadConfig": "Profiel laden",
    "ChkDebloatInstalledOnly": "Alleen geïnstalleerd",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Kopiëren",
    "BtnClearLogs": "Wissen",
    "ReviewRebootNote": "Start uw pc opnieuw op om alle systeeminstellingen volledig door te voeren.",
    "ChkAppsHideInstalled": "Geïnstalleerd verbergen",
    "ReviewAdminWarnText": "Gestart zonder beheerdersrechten. Systeembeleid, OneDrive-verwijdering, DNS en herstelpunten vereisen verhoging.",
    "ProgressApplyingTweaks": "Instelling toepassen",
    "ProgressApplyingCleanup": "Voorgeïnstalleerde apps opschonen...",
    "ProgressInstallingApp": "{0} installeren...",
    "MsgConfirmApply": "{0} apps, {1} GPU-/runtime-tools, {2} opschoonacties en {3} systeem-/DNS-aanpassingen toepassen?",
    "MsgConfirmCloseBusy": "Installatietaken worden nog op de achtergrond uitgevoerd. Weet u zeker dat u WinForge wilt sluiten?",
    "BtnCancelSetup": "Annuleren",
    "MsgLogsCopied": "Logboeken naar klembord gekopieerd.",
    "ReviewCancelledNote": "Bewerking voortijdig gestopt door gebruiker.",
    "ChkAppsSelectedOnly": "Alleen geselecteerde",
    "MsgStepScanningWait": "De achtergrondscan voor deze stap loopt nog. Even geduld.",
    "BtnSelectVisible": "Selecteer zichtbare",
    "TipRescan": "Systeemstatus opnieuw scannen",
    "BtnOpenLogFile": "Logbestand openen",
    "Cat_DeveloperTools": "Ontwikkelaarstools",
    "Cat_MicrosoftEcosystem": "Microsoft-ecosysteem",
    "BtnCopySummary": "Samenvatting kopiëren"
  },
  "ja-JP": {
    "_meta": {
      "Code": "ja-JP",
      "NativeName": "日本語",
      "EnglishName": "Japanese"
    },
    "AppSubtitle": "Windows 初期セットアップ＆最適化スイート",
    "HeaderLanguage": "言語",
    "BtnRevertSelected": "元に戻す",
    "BtnClearSelection": "クリア",
    "BtnSelectRecommended": "推奨",
    "BtnUpgradeAll": "すべて更新",
    "BtnDetectGpu": "GPU再スキャン",
    "BtnOpenDriverPortal": "公式ドライバー",
    "BtnResetDns": "DHCPリセット",
    "BtnRestartExplorer": "Explorer再起動",
    "BtnRepairWinget": "Winget修復",
    "LblSearchPlaceholder": "検索...",
    "LblCoreRuntimes": "必須ランタイム",
    "LblDnsTitle": "DNS＆ネットワーク",
    "StatusReady": "準備完了",
    "StatusWorking": "実行中...",
    "StatusApplied": "適用済み",
    "StatusDefault": "既定",
    "StatusInstalled": "インストール済み",
    "BadgeAdmin": "管理者",
    "BadgeStandardUser": "標準",
    "BtnShowLogs": "ログ",
    "BtnHideLogs": "非表示",
    "TelOsLabel": "システム",
    "TelCpuLabel": "プロセッサ",
    "TelRamLabel": "メモリとディスク",
    "TelToolingLabel": "パッケージ",
    "TelWingetReady": "Winget 利用可",
    "TelWingetMissing": "Winget 未検出",
    "PresetEssentialTitle": "標準セットアップ",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} アプリ  ·  {1} 設定  ·  整理",
    "LblAllCategories": "すべてのカテゴリ",
    "LblSelectedCount": "{0} 件選択",
    "StatusAvailable": "利用可能",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "DDU 導入",
    "StatusGpuOk": "正常",
    "StatusGpuUpdate": "更新推奨",
    "StatusGpuMissing": "ドライバ未導入",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "安全",
    "StatusCaution": "注意",
    "StatusAbsent": "未導入",
    "StatusUnchecked": "未確認",
    "MsgInitialized": "準備完了。言語: {0} (OS: {1})。",
    "ColName": "名前",
    "ColCategory": "カテゴリ",
    "ColPackage": "パッケージID",
    "ColDescription": "説明",
    "ColStatus": "状態",
    "Cat_Ads": "広告とおすすめ",
    "Cat_AI": "AI と Copilot",
    "Cat_Appearance": "外観",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "エクスプローラー",
    "Cat_Gaming": "ゲーム",
    "Cat_Performance": "パフォーマンス",
    "Cat_Privacy": "プライバシー・テレメトリ",
    "Cat_System": "システム",
    "Cat_Taskbar": "タスクバー",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "プリインストール・スポンサー",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "ブラウザー",
    "Cat_Utilities": "ユーティリティ",
    "Cat_Development": "開発",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "ゲーム",
    "Cat_Communications": "コミュニケーション",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Windows 標準・プリインストールアプリ ({0})。",
    "HomeWelcomeTitle": "このPCをどのようにセットアップしますか？",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "標準",
    "PresetDevBadge": "開発者",
    "BtnHomeStepByStep": "ステップごとに設定",
    "BtnHomeQuickApply": "今すぐプロファイルを適用",
    "BtnWizardBack": "戻る",
    "BtnWizardNext": "次へ",
    "BtnWizardHome": "ホーム",
    "LblWizardStep": "ステップ {0} / {1} — {2}",
    "StepAppsTitle": "アプリ選択",
    "StepGpuTitle": "GPU とランタイム",
    "StepCleanupTitle": "アプリ整理と AI",
    "StepTweaksTitle": "システムと DNS",
    "StepReviewTitle": "確認して適用",
    "LblStep1Title": "ステップ 1: インストールするアプリの選択",
    "LblStep2Title": "ステップ 2: GPU 診断と必須ランタイム",
    "LblStep3Title": "ステップ 3: プリインストールアプリと AI の整理",
    "LblStep4Title": "ステップ 4: システム設定と DNS 構成",
    "ReviewSubtitle": "Windows に適用する前に各ステップの設定を確認してください。",
    "ReviewAppsHeader": "インストール対象アプリ",
    "ReviewGpuHeader": "GPU ツールとランタイム",
    "ReviewCleanupHeader": "削除対象アプリ",
    "ReviewTweaksHeader": "システム設定と DNS",
    "OptCreateRestorePoint": "変更前にシステムの復元ポイントを作成する（推奨）",
    "OptRestartExplorer": "システム設定の適用後にエクスプローラーを再起動する",
    "ChkQueueOneDrive": "Microsoft OneDrive をアンインストール・無効化",
    "DnsKeepCurrent": "現在の DNS を維持",
    "DnsResetDhcp": "自動取得にリセット (DHCP)",
    "BtnApplyAllSetup": "設定を適用 ({0} 件)",
    "LblQueuedCount": "{0} 件選択中",
    "LblNoneQueued": "選択なし",
    "LblAppsSummaryMixed": "{0} 件新規 ({1} 件導入済み)",
    "BtnBlockWuDrivers": "Windows Update による GPU ドライバーの自動上書きを防ぐ",
    "ReviewResultTitleOk": "セットアップ完了",
    "ReviewResultTitleWarn": "注意付きで完了",
    "ReviewResultBody": "導入 {0} 件・スキップ {1} 件・失敗 {2} 件 | 設定 {3} 件・削除 {4} 件",
    "ReviewOfflineNote": "インターネット未接続のためオンライン取得をスキップしました。",
    "StatusRecommended": "推奨",
    "BtnRestartAsAdmin": "管理者として再起動",
    "BtnSaveConfig": "プロファイル保存",
    "BtnLoadConfig": "プロファイル読込",
    "ChkDebloatInstalledOnly": "インストール済みのみ",
    "LblDaysShort": "日",
    "BtnCopyLogs": "コピー",
    "BtnClearLogs": "クリア",
    "ReviewRebootNote": "すべてのシステム設定を完全に反映させるため、PCの再起動をおすすめします。",
    "ChkAppsHideInstalled": "インストール済みを隠す",
    "ReviewAdminWarnText": "管理者権限なしで実行中です。システムポリシー、OneDrive削除、DNS変更、復元ポイント作成には昇格が必要です。",
    "ProgressApplyingTweaks": "設定を適用中",
    "ProgressApplyingCleanup": "プリインストールアプリを削除中...",
    "ProgressInstallingApp": "{0} をインストール中...",
    "MsgConfirmApply": "{0} 件のアプリ、{1} 件の GPU/ランタイム、{2} 件の削除、{3} 件のシステム/DNS 設定を適用しますか？",
    "MsgConfirmCloseBusy": "セットアップ作業がバックグラウンドで実行中です。WinForge を閉じてもよろしいですか？",
    "BtnCancelSetup": "中止",
    "MsgLogsCopied": "ログをクリップボードにコピーしました。",
    "ReviewCancelledNote": "ユーザーのキャンセルにより処理が中断されました。",
    "ChkAppsSelectedOnly": "選択済みのみ",
    "MsgStepScanningWait": "このステップのバックグラウンドスキャンを実行中です。しばらくお待ちください。",
    "BtnSelectVisible": "表示項目を選択",
    "TipRescan": "現在のシステム状態を再スキャン",
    "BtnOpenLogFile": "ログファイルを開く",
    "Cat_DeveloperTools": "開発ツール",
    "Cat_MicrosoftEcosystem": "Microsoft エコシステム",
    "BtnCopySummary": "概要をコピー"
  },
  "ko-KR": {
    "_meta": {
      "Code": "ko-KR",
      "NativeName": "한국어",
      "EnglishName": "Korean"
    },
    "AppSubtitle": "Windows 초기 설정 및 최적화 통합 도구",
    "HeaderLanguage": "언어",
    "BtnRevertSelected": "기본값으로 되돌리기",
    "BtnClearSelection": "지우기",
    "BtnSelectRecommended": "권장",
    "BtnUpgradeAll": "모두 업데이트",
    "BtnDetectGpu": "GPU 다시 스캔",
    "BtnOpenDriverPortal": "공식 드라이버 포털",
    "BtnResetDns": "DHCP 초기화",
    "BtnRestartExplorer": "탐색기 재시작",
    "BtnRepairWinget": "Winget 복구",
    "LblSearchPlaceholder": "검색...",
    "LblCoreRuntimes": "필수 런타임",
    "LblDnsTitle": "DNS 및 네트워크",
    "StatusReady": "준비됨",
    "StatusWorking": "작업 중...",
    "StatusApplied": "적용됨",
    "StatusDefault": "기본값",
    "StatusInstalled": "설치됨",
    "BadgeAdmin": "관리자",
    "BadgeStandardUser": "표준",
    "BtnShowLogs": "로그",
    "BtnHideLogs": "숨기기",
    "TelOsLabel": "시스템",
    "TelCpuLabel": "프로세서",
    "TelRamLabel": "메모리 및 디스크",
    "TelToolingLabel": "패키지",
    "TelWingetReady": "Winget 준비됨",
    "TelWingetMissing": "Winget 없음",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} 앱  ·  {1} 설정  ·  정리",
    "LblAllCategories": "모든 범주",
    "LblSelectedCount": "{0}개 선택됨",
    "StatusAvailable": "사용 가능",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "DDU 설치",
    "StatusGpuOk": "양호",
    "StatusGpuUpdate": "업데이트 권장",
    "StatusGpuMissing": "드라이버 없음",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "안전",
    "StatusCaution": "주의",
    "StatusAbsent": "없음",
    "StatusUnchecked": "미확인",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Windows 기본 설치 앱 ({0}).",
    "HomeWelcomeTitle": "How would you like to set up this PC?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "표준",
    "PresetDevBadge": "개발자",
    "BtnHomeStepByStep": "단계별 사용자 지정",
    "BtnHomeQuickApply": "프로필 빠른 적용",
    "BtnWizardBack": "이전",
    "BtnWizardNext": "다음",
    "BtnWizardHome": "홈",
    "LblWizardStep": "{0} / {1}단계 — {2}",
    "StepAppsTitle": "애플리케이션",
    "StepGpuTitle": "GPU 및 런타임",
    "StepCleanupTitle": "앱 정리 및 AI",
    "StepTweaksTitle": "시스템 및 DNS",
    "StepReviewTitle": "검토 및 적용",
    "LblStep1Title": "1단계: 설치할 애플리케이션 선택",
    "LblStep2Title": "2단계: GPU 드라이버 진단 및 필수 런타임",
    "LblStep3Title": "3단계: 기본 설치 앱 및 AI 정리",
    "LblStep4Title": "4단계: 시스템 설정 및 DNS 구성",
    "ReviewSubtitle": "Windows에 변경 사항을 적용하기 전에 각 단계의 선택 항목을 확인하세요.",
    "ReviewAppsHeader": "설치할 애플리케이션",
    "ReviewGpuHeader": "GPU 도구 및 런타임",
    "ReviewCleanupHeader": "제거할 앱",
    "ReviewTweaksHeader": "시스템 설정 및 DNS",
    "OptCreateRestorePoint": "변경 전에 시스템 복원 지점 만들기 (권장)",
    "OptRestartExplorer": "시스템 설정 적용 후 Windows 탐색기 다시 시작",
    "ChkQueueOneDrive": "Microsoft OneDrive 제거 및 비활성화",
    "DnsKeepCurrent": "현재 DNS 유지",
    "DnsResetDhcp": "자동으로 재설정 (DHCP)",
    "BtnApplyAllSetup": "설정 적용 ({0}개 작업)",
    "LblQueuedCount": "{0}개 대기 중",
    "LblNoneQueued": "선택 없음",
    "LblAppsSummaryMixed": "새로 {0}개 ({1}개 이미 설치됨)",
    "BtnBlockWuDrivers": "Windows 업데이트가 GPU 드라이버를 덮어쓰지 않도록 방지",
    "ReviewResultTitleOk": "설정 완료",
    "ReviewResultTitleWarn": "주의 사항과 함께 완료됨",
    "ReviewResultBody": "설치 {0} · 건너뜀 {1} · 실패 {2} | 설정 적용 {3} · 제거 {4}",
    "ReviewOfflineNote": "인터넷 연결 없음: 온라인 패키지 다운로드를 건너뛰었습니다.",
    "StatusRecommended": "권장",
    "BtnRestartAsAdmin": "관리자로 다시 시작",
    "BtnSaveConfig": "프로필 저장",
    "BtnLoadConfig": "프로필 불러오기",
    "ChkDebloatInstalledOnly": "설치됨만 표시",
    "LblDaysShort": "일",
    "BtnCopyLogs": "복사",
    "BtnClearLogs": "지우기",
    "ReviewRebootNote": "모든 시스템 정책과 설정이 완전히 적용되도록 PC를 다시 시작하세요.",
    "ChkAppsHideInstalled": "설치된 항목 숨기기",
    "ReviewAdminWarnText": "관리자 권한 없이 실행 중입니다. 시스템 정책, OneDrive 제거, DNS 변경 및 복원 지점 생성에는 권한 상승이 필요합니다.",
    "ProgressApplyingTweaks": "설정 적용 중",
    "ProgressApplyingCleanup": "기본 설치 앱 정리 중...",
    "ProgressInstallingApp": "{0} 설치 중...",
    "MsgConfirmApply": "앱 {0}개, GPU/런타임 {1}개, 정리 {2}개, 시스템/DNS 설정 {3}개를 적용하시겠습니까?",
    "MsgConfirmCloseBusy": "백그라운드에서 설정 작업이 아직 실행 중입니다. WinForge를 닫으시겠습니까?",
    "BtnCancelSetup": "취소",
    "MsgLogsCopied": "로그가 클립보드에 복사되었습니다.",
    "ReviewCancelledNote": "사용자 요청으로 작업이 중지되었습니다.",
    "ChkAppsSelectedOnly": "선택 항목만",
    "MsgStepScanningWait": "이 단계의 백그라운드 검사가 아직 진행 중입니다. 잠시만 기다려 주세요.",
    "BtnSelectVisible": "표시 항목 선택",
    "TipRescan": "현재 시스템 상태 다시 검사",
    "BtnOpenLogFile": "로그 파일 열기",
    "Cat_DeveloperTools": "개발자 도구",
    "Cat_MicrosoftEcosystem": "Microsoft 생태계",
    "BtnCopySummary": "요약 복사"
  },
  "zh-CN": {
    "_meta": {
      "Code": "zh-CN",
      "NativeName": "简体中文",
      "EnglishName": "Chinese (Simplified)"
    },
    "AppSubtitle": "Windows 装机初始化与系统优化套件",
    "HeaderLanguage": "语言",
    "BtnRevertSelected": "恢复默认",
    "BtnClearSelection": "清除",
    "BtnSelectRecommended": "推荐选择",
    "BtnUpgradeAll": "全部更新",
    "BtnDetectGpu": "重新检测 GPU",
    "BtnOpenDriverPortal": "官方驱动页面",
    "BtnResetDns": "重置 DHCP",
    "BtnRestartExplorer": "重启资源管理器",
    "BtnRepairWinget": "修复 Winget",
    "LblSearchPlaceholder": "搜索...",
    "LblCoreRuntimes": "核心运行库",
    "LblDnsTitle": "DNS 与网络",
    "StatusReady": "就绪",
    "StatusWorking": "正在处理...",
    "StatusApplied": "已应用",
    "StatusDefault": "默认",
    "StatusInstalled": "已安装",
    "BadgeAdmin": "管理员",
    "BadgeStandardUser": "标准用户",
    "BtnShowLogs": "日志",
    "BtnHideLogs": "隐藏日志",
    "TelOsLabel": "操作系统",
    "TelCpuLabel": "处理器",
    "TelRamLabel": "内存与磁盘",
    "TelToolingLabel": "软件包",
    "TelWingetReady": "Winget 就绪",
    "TelWingetMissing": "缺少 Winget",
    "PresetEssentialTitle": "标准配置",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} 应用  ·  {1} 设置  ·  清理",
    "LblAllCategories": "全部分类",
    "LblSelectedCount": "已选 {0} 项",
    "StatusAvailable": "可用",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "安装 DDU",
    "StatusGpuOk": "正常",
    "StatusGpuUpdate": "建议更新",
    "StatusGpuMissing": "缺少驱动",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "安全",
    "StatusCaution": "注意",
    "StatusAbsent": "未安装",
    "StatusUnchecked": "未检查",
    "MsgInitialized": "就绪。当前语言：{0}（系统：{1}）。",
    "ColName": "名称",
    "ColCategory": "分类",
    "ColPackage": "软件包 ID",
    "ColDescription": "描述",
    "ColStatus": "状态",
    "Cat_Ads": "广告与推荐",
    "Cat_AI": "AI 与 Copilot",
    "Cat_Appearance": "外观",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "文件资源管理器",
    "Cat_Gaming": "游戏",
    "Cat_Performance": "性能",
    "Cat_Privacy": "隐私与遥测",
    "Cat_System": "系统",
    "Cat_Taskbar": "任务栏",
    "Cat_Updates": "Windows 更新",
    "Cat_BuiltInSponsored": "内置与推广应用",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "浏览器",
    "Cat_Utilities": "实用工具",
    "Cat_Development": "开发工具",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "游戏",
    "Cat_Communications": "通讯",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Windows 预装应用 ({0})。",
    "HomeWelcomeTitle": "您希望如何配置这台电脑？",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "标准版",
    "PresetDevBadge": "开发者",
    "BtnHomeStepByStep": "逐步自定义",
    "BtnHomeQuickApply": "立即应用配置",
    "BtnWizardBack": "上一步",
    "BtnWizardNext": "下一步",
    "BtnWizardHome": "主页",
    "LblWizardStep": "第 {0} / {1} 步 — {2}",
    "StepAppsTitle": "应用程序",
    "StepGpuTitle": "显卡与运行库",
    "StepCleanupTitle": "应用清理与 AI",
    "StepTweaksTitle": "系统与 DNS",
    "StepReviewTitle": "检查并应用",
    "LblStep1Title": "第 1 步：选择要安装的应用程序",
    "LblStep2Title": "第 2 步：显卡驱动诊断与核心运行库",
    "LblStep3Title": "第 3 步：预装应用与 AI 清理",
    "LblStep4Title": "第 4 步：系统优化与 DNS 配置",
    "ReviewSubtitle": "在应用更改到 Windows 之前，请核对每一步的待执行项。",
    "ReviewAppsHeader": "要安装的应用",
    "ReviewGpuHeader": "显卡工具与运行库",
    "ReviewCleanupHeader": "要移除的应用",
    "ReviewTweaksHeader": "系统优化与 DNS",
    "OptCreateRestorePoint": "更改前创建系统还原点（推荐）",
    "OptRestartExplorer": "应用系统优化后重启 Windows 资源管理器",
    "ChkQueueOneDrive": "卸载并禁用 Microsoft OneDrive",
    "DnsKeepCurrent": "保留当前 DNS（不更改）",
    "DnsResetDhcp": "重置为自动获取 (DHCP)",
    "BtnApplyAllSetup": "应用设置 ({0} 项)",
    "LblQueuedCount": "已选 {0} 项",
    "LblNoneQueued": "未选择",
    "LblAppsSummaryMixed": "{0} 个新装（{1} 个已安装）",
    "BtnBlockWuDrivers": "阻止 Windows 更新覆盖显卡驱动程序",
    "ReviewResultTitleOk": "配置已完成",
    "ReviewResultTitleWarn": "已完成（含提醒）",
    "ReviewResultBody": "已安装 {0}、已跳过 {1}、失败 {2} | 已优化 {3}、已移除 {4}",
    "ReviewOfflineNote": "未检测到网络：已跳过在线软件包下载。",
    "StatusRecommended": "推荐",
    "BtnRestartAsAdmin": "以管理员重启",
    "BtnSaveConfig": "保存配置",
    "BtnLoadConfig": "加载配置",
    "ChkDebloatInstalledOnly": "仅显示已安装",
    "LblDaysShort": "天",
    "BtnCopyLogs": "复制",
    "BtnClearLogs": "清空",
    "ReviewRebootNote": "建议重启电脑，以确保所有系统策略和优化完全生效。",
    "ChkAppsHideInstalled": "隐藏已安装",
    "ReviewAdminWarnText": "当前以非管理员权限运行。系统策略、OneDrive 移除、DNS 修改及还原点创建需要提升权限。",
    "ProgressApplyingTweaks": "正在应用优化",
    "ProgressApplyingCleanup": "正在清理预装应用...",
    "ProgressInstallingApp": "正在安装 {0}...",
    "MsgConfirmApply": "确定应用 {0} 个应用、{1} 个显卡/运行库、{2} 项清理和 {3} 项系统/DNS 优化吗？",
    "MsgConfirmCloseBusy": "后台仍有配置任务正在运行。确定要关闭 WinForge 吗？",
    "BtnCancelSetup": "取消",
    "MsgLogsCopied": "日志已复制到剪贴板。",
    "ReviewCancelledNote": "操作已被用户提前取消。",
    "ChkAppsSelectedOnly": "仅显示已选",
    "MsgStepScanningWait": "此步骤的后台扫描仍在进行中，请稍候。",
    "BtnSelectVisible": "全选可见项",
    "TipRescan": "重新扫描当前系统状态",
    "BtnOpenLogFile": "打开日志文件",
    "Cat_DeveloperTools": "开发工具",
    "Cat_MicrosoftEcosystem": "Microsoft 生态",
    "BtnCopySummary": "复制摘要"
  },
  "zh-TW": {
    "_meta": {
      "Code": "zh-TW",
      "NativeName": "繁體中文",
      "EnglishName": "Chinese (Traditional)"
    },
    "AppSubtitle": "Windows 裝機初始化與最佳化套件",
    "HeaderLanguage": "語言",
    "BtnRevertSelected": "還原預設",
    "BtnClearSelection": "清除",
    "BtnSelectRecommended": "推薦項目",
    "BtnUpgradeAll": "全部更新",
    "BtnDetectGpu": "重新掃描 GPU",
    "BtnOpenDriverPortal": "官方驅動入口",
    "BtnResetDns": "重設 DHCP",
    "BtnRestartExplorer": "重新啟動檔案總管",
    "BtnRepairWinget": "修復 Winget",
    "LblSearchPlaceholder": "搜尋...",
    "LblCoreRuntimes": "核心執行階段",
    "LblDnsTitle": "DNS 與網路",
    "StatusReady": "就緒",
    "StatusWorking": "執行中...",
    "StatusApplied": "已套用",
    "StatusDefault": "預設",
    "StatusInstalled": "已安裝",
    "BadgeAdmin": "系統管理員",
    "BadgeStandardUser": "標準使用者",
    "BtnShowLogs": "記錄",
    "BtnHideLogs": "隱藏記錄",
    "TelOsLabel": "作業系統",
    "TelCpuLabel": "處理器",
    "TelRamLabel": "記憶體與磁碟",
    "TelToolingLabel": "套件",
    "TelWingetReady": "Winget 就緒",
    "TelWingetMissing": "缺少 Winget",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} 應用  ·  {1} 設定  ·  清理",
    "LblAllCategories": "所有分類",
    "LblSelectedCount": "已選 {0} 項",
    "StatusAvailable": "可用",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "安裝 DDU",
    "StatusGpuOk": "正常",
    "StatusGpuUpdate": "建議更新",
    "StatusGpuMissing": "缺少驅動",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "安全",
    "StatusCaution": "注意",
    "StatusAbsent": "未安裝",
    "StatusUnchecked": "未檢查",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Windows 預先安裝應用程式 ({0})。",
    "HomeWelcomeTitle": "How would you like to set up this PC?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "標準版",
    "PresetDevBadge": "開發人員",
    "BtnHomeStepByStep": "逐步自訂",
    "BtnHomeQuickApply": "立即套用設定檔",
    "BtnWizardBack": "上一步",
    "BtnWizardNext": "下一步",
    "BtnWizardHome": "首頁",
    "LblWizardStep": "第 {0} / {1} 步 — {2}",
    "StepAppsTitle": "應用程式",
    "StepGpuTitle": "GPU 與執行階段",
    "StepCleanupTitle": "應用清理與 AI",
    "StepTweaksTitle": "系統與 DNS",
    "StepReviewTitle": "檢查並套用",
    "LblStep1Title": "步驟 1：選擇要安裝的應用程式",
    "LblStep2Title": "步驟 2：GPU 診斷與核心執行階段",
    "LblStep3Title": "步驟 3：預載應用程式與 AI 清理",
    "LblStep4Title": "步驟 4：系統調整與 DNS 設定",
    "ReviewSubtitle": "套用變更至 Windows 前，請確認所有已排程項目。",
    "ReviewAppsHeader": "要安裝的應用程式",
    "ReviewGpuHeader": "GPU 工具與執行階段",
    "ReviewCleanupHeader": "要移除的應用程式",
    "ReviewTweaksHeader": "系統調整與 DNS",
    "OptCreateRestorePoint": "變更前建立系統還原點（建議）",
    "OptRestartExplorer": "套用系統調整後重新啟動 Windows 檔案總管",
    "ChkQueueOneDrive": "移除並停用 Microsoft OneDrive",
    "DnsKeepCurrent": "保留目前 DNS",
    "DnsResetDhcp": "重設為自動取得 (DHCP)",
    "BtnApplyAllSetup": "套用設定 ({0} 項)",
    "LblQueuedCount": "已選 {0} 項",
    "LblNoneQueued": "未選取",
    "LblAppsSummaryMixed": "{0} 項新安裝（{1} 項已安裝）",
    "BtnBlockWuDrivers": "防止 Windows Update 覆寫 GPU 驅動程式",
    "ReviewResultTitleOk": "設定完成",
    "ReviewResultTitleWarn": "已完成（含提示）",
    "ReviewResultBody": "已安裝 {0}、已略過 {1}、失敗 {2} | 已調整 {3}、已移除 {4}",
    "ReviewOfflineNote": "未偵測到網際網路：已略過線上套件下載。",
    "StatusRecommended": "建議",
    "BtnRestartAsAdmin": "以管理員重啟",
    "BtnSaveConfig": "儲存設定",
    "BtnLoadConfig": "載入設定",
    "ChkDebloatInstalledOnly": "僅顯示已安裝",
    "LblDaysShort": "天",
    "BtnCopyLogs": "複製",
    "BtnClearLogs": "清空",
    "ReviewRebootNote": "建議重新啟動電腦，以確保所有系統原則與調整完全生效。",
    "ChkAppsHideInstalled": "隱藏已安裝",
    "ReviewAdminWarnText": "目前以非系統管理員權限執行。系統原則、OneDrive 移除、DNS 修改與還原點建立需要提升權限。",
    "ProgressApplyingTweaks": "正在套用調整",
    "ProgressApplyingCleanup": "正在清理預先安裝的應用程式...",
    "ProgressInstallingApp": "正在安裝 {0}...",
    "MsgConfirmApply": "確定套用 {0} 個應用程式、{1} 個 GPU/執行階段、{2} 項清理與 {3} 項系統/DNS 調整嗎？",
    "MsgConfirmCloseBusy": "背景仍有設定工作正在執行。確定要關閉 WinForge 嗎？",
    "BtnCancelSetup": "取消",
    "MsgLogsCopied": "記錄已複製到剪貼簿。",
    "ReviewCancelledNote": "操作已被使用者提前取消。",
    "ChkAppsSelectedOnly": "僅顯示已選",
    "MsgStepScanningWait": "此步驟的背景掃描仍在進行中，請稍候。",
    "BtnSelectVisible": "全選可見項目",
    "TipRescan": "重新掃描目前系統狀態",
    "BtnOpenLogFile": "開啟記錄檔",
    "Cat_DeveloperTools": "開發工具",
    "Cat_MicrosoftEcosystem": "Microsoft 生態系",
    "BtnCopySummary": "複製摘要"
  },
  "ar-SA": {
    "_meta": {
      "Code": "ar-SA",
      "NativeName": "العربية",
      "EnglishName": "Arabic"
    },
    "AppSubtitle": "مجموعة إعداد وتحسين ويندوز بعد التثبيت",
    "HeaderLanguage": "اللغة",
    "BtnRevertSelected": "استرجاع الافتراضي",
    "BtnClearSelection": "مسح",
    "BtnSelectRecommended": "الموصى به",
    "BtnUpgradeAll": "تحديث الكل",
    "BtnDetectGpu": "إعادة فحص GPU",
    "BtnOpenDriverPortal": "بوابة التعريفات",
    "BtnResetDns": "إعادة DHCP",
    "BtnRestartExplorer": "إعادة تشغيل Explorer",
    "BtnRepairWinget": "إصلاح Winget",
    "LblSearchPlaceholder": "بحث...",
    "LblCoreRuntimes": "مكتبات التشغيل الأساسية",
    "LblDnsTitle": "DNS والشبكة",
    "StatusReady": "جاهز",
    "StatusWorking": "جارٍ التنفيذ...",
    "StatusApplied": "مُطبّق",
    "StatusDefault": "افتراضي",
    "StatusInstalled": "مثبّت",
    "BadgeAdmin": "مسؤول",
    "BadgeStandardUser": "قياسي",
    "BtnShowLogs": "السجل",
    "BtnHideLogs": "إخفاء",
    "TelOsLabel": "النظام",
    "TelCpuLabel": "المعالج",
    "TelRamLabel": "الذاكرة والقرص",
    "TelToolingLabel": "الحزم",
    "TelWingetReady": "Winget جاهز",
    "TelWingetMissing": "Winget مفقود",
    "PresetEssentialTitle": "الإعداد القياسي",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} تطبيقات  ·  {1} إعدادات  ·  تنظيف",
    "LblAllCategories": "كل الفئات",
    "LblSelectedCount": "تم تحديد {0}",
    "StatusAvailable": "متاح",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "تثبيت DDU",
    "StatusGpuOk": "جيد",
    "StatusGpuUpdate": "يُنصح بالتحديث",
    "StatusGpuMissing": "التعريف مفقود",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "آمن",
    "StatusCaution": "تنبيه",
    "StatusAbsent": "غير موجود",
    "StatusUnchecked": "غير مفحوص",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "تطبيق Windows المثبت مسبقًا ({0}).",
    "HomeWelcomeTitle": "كيف تريد إعداد هذا الكمبيوتر؟",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "قياسي",
    "PresetDevBadge": "مطور",
    "BtnHomeStepByStep": "تخصيص خطوة بخطوة",
    "BtnHomeQuickApply": "تطبيق سريع",
    "BtnWizardBack": "رجوع",
    "BtnWizardNext": "التالي",
    "BtnWizardHome": "الرئيسية",
    "LblWizardStep": "الخطوة {0} من {1} — {2}",
    "StepAppsTitle": "التطبيقات",
    "StepGpuTitle": "الشاشة وبيئات التشغيل",
    "StepCleanupTitle": "التنظيف والذكاء الاصطناعي",
    "StepTweaksTitle": "النظام و DNS",
    "StepReviewTitle": "المراجعة والتطبيق",
    "LblStep1Title": "الخطوة 1: اختر التطبيقات المراد تثبيتها",
    "LblStep2Title": "الخطوة 2: فحص كرت الشاشة وبيئات التشغيل",
    "LblStep3Title": "الخطوة 3: تنظيف التطبيقات المثبتة والذكاء الاصطناعي",
    "LblStep4Title": "الخطوة 4: إعدادات النظام و DNS",
    "ReviewSubtitle": "راجع كافة الخيارات المحددة قبل تطبيق التغييرات على Windows.",
    "ReviewAppsHeader": "التطبيقات المراد تثبيتها",
    "ReviewGpuHeader": "أدوات كرت الشاشة وبيئات التشغيل",
    "ReviewCleanupHeader": "التطبيقات المراد إزالتها",
    "ReviewTweaksHeader": "إعدادات النظام و DNS",
    "OptCreateRestorePoint": "إنشاء نقطة استعادة للنظام قبل التعديلات (موصى به)",
    "OptRestartExplorer": "إعادة تشغيل مستكشف Windows بعد تطبيق التعديلات",
    "ChkQueueOneDrive": "إزالة وتعطيل Microsoft OneDrive",
    "DnsKeepCurrent": "الإبقاء على DNS الحالي",
    "DnsResetDhcp": "إعادة التعيين تلقائيًا (DHCP)",
    "BtnApplyAllSetup": "تطبيق ({0} إجراء)",
    "LblQueuedCount": "{0} محدد",
    "LblNoneQueued": "لا يوجد تحديد",
    "LblAppsSummaryMixed": "{0} جديد ({1} مثبت مسبقًا)",
    "BtnBlockWuDrivers": "منع Windows Update من استبدال تعريفات كرت الشاشة",
    "ReviewResultTitleOk": "اكتمل الإعداد",
    "ReviewResultTitleWarn": "اكتمل مع ملاحظات",
    "ReviewResultBody": "تم تثبيت {0} · تخطي {1} · فشل {2} | تطبيق {3} ضبط · إزالة {4}",
    "ReviewOfflineNote": "لا يوجد اتصال بالإنترنت: تم تخطي التنزيلات عبر الشبكة.",
    "StatusRecommended": "موصى به",
    "BtnRestartAsAdmin": "إعادة التشغيل كمسؤول",
    "BtnSaveConfig": "حفظ الملف",
    "BtnLoadConfig": "تحميل ملف",
    "ChkDebloatInstalledOnly": "المثبتة فقط",
    "LblDaysShort": "ي",
    "BtnCopyLogs": "نسخ",
    "BtnClearLogs": "مسح",
    "ReviewRebootNote": "يُوصى بإعادة تشغيل الكمبيوتر لتطبيق جميع سياسات النظام بالكامل.",
    "ChkAppsHideInstalled": "إخفاء المثبتة",
    "ReviewAdminWarnText": "يعمل بدون صلاحيات المسؤول. تتطلب سياسات النظام وإزالة OneDrive وتحديثات DNS ونقاط الاستعادة صلاحيات إدارية.",
    "ProgressApplyingTweaks": "جارٍ تطبيق الضبط",
    "ProgressApplyingCleanup": "جارٍ تنظيف التطبيقات المثبتة مسبقًا...",
    "ProgressInstallingApp": "جارٍ تثبيت {0}...",
    "MsgConfirmApply": "هل تريد تطبيق {0} تطبيقات، و{1} أدوات شاشة، و{2} عناصر تنظيف، و{3} إعدادات نظام/DNS؟",
    "MsgConfirmCloseBusy": "مهام الإعداد ما زالت قيد التشغيل في الخلفية. هل أنت متأكد من إغلاق WinForge؟",
    "BtnCancelSetup": "إلغاء",
    "MsgLogsCopied": "تم نسخ السجل إلى الحافظة.",
    "ReviewCancelledNote": "تم إيقاف العملية مبكرًا بناءً على طلب المستخدم.",
    "ChkAppsSelectedOnly": "المحددة فقط",
    "MsgStepScanningWait": "لا يزال الفحص في الخلفية لهذه الخطوة قيد التشغيل. يُرجى الانتظار لحظة.",
    "BtnSelectVisible": "تحديد الظاهر",
    "TipRescan": "إعادة فحص حالة النظام الحالية",
    "BtnOpenLogFile": "فتح ملف السجل",
    "Cat_DeveloperTools": "أدوات المطورين",
    "Cat_MicrosoftEcosystem": "منظومة Microsoft",
    "BtnCopySummary": "نسخ الملخص"
  },
  "hi-IN": {
    "_meta": {
      "Code": "hi-IN",
      "NativeName": "हिन्दी",
      "EnglishName": "Hindi"
    },
    "AppSubtitle": "पोस्ट-इंस्टॉल विंडोज़ सेटअप और ऑप्टिमाइज़ेशन सुइट",
    "HeaderLanguage": "भाषा",
    "BtnRevertSelected": "डिफ़ॉल्ट पर वापस जाएं",
    "BtnClearSelection": "साफ़ करें",
    "BtnSelectRecommended": "अनुशंसित",
    "BtnUpgradeAll": "सभी अपडेट करें",
    "BtnDetectGpu": "GPU पुनः स्कैन",
    "BtnOpenDriverPortal": "आधिकारिक ड्राइवर पोर्टल",
    "BtnResetDns": "DHCP रीसेट करें",
    "BtnRestartExplorer": "Explorer रीस्टार्ट करें",
    "BtnRepairWinget": "Winget सुधारें",
    "LblSearchPlaceholder": "खोजें...",
    "LblCoreRuntimes": "मुख्य रनटाइम",
    "LblDnsTitle": "DNS और नेटवर्क",
    "StatusReady": "तैयार",
    "StatusWorking": "कार्य प्रगति पर...",
    "StatusApplied": "लागू",
    "StatusDefault": "डिफ़ॉल्ट",
    "StatusInstalled": "इंस्टॉल है",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} ऐप्स  ·  {1} सेटिंग्स  ·  सफाई",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "आप इस पीसी को कैसे सेटअप करना चाहते हैं?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "चरण-दर-चरण चुनें",
    "BtnHomeQuickApply": "त्वरित प्रोफ़ाइल लागू करें",
    "BtnWizardBack": "पीछे",
    "BtnWizardNext": "आगे",
    "BtnWizardHome": "होम",
    "LblWizardStep": "चरण {0} / {1} — {2}",
    "StepAppsTitle": "ऐप्स",
    "StepGpuTitle": "GPU और रनटाइम",
    "StepCleanupTitle": "ऐप क्लीनअप व AI",
    "StepTweaksTitle": "सिस्टम और DNS",
    "StepReviewTitle": "समीक्षा और लागू करें",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Microsoft OneDrive हटाएँ और अक्षम करें",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "लागू करें ({0} कार्य)",
    "LblQueuedCount": "{0} चयनित",
    "LblNoneQueued": "कोई चयन नहीं",
    "LblAppsSummaryMixed": "{0} नए ({1} पहले से इंस्टॉल)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "अनुशंसित",
    "BtnRestartAsAdmin": "एडमिन के रूप में चलाएँ",
    "BtnSaveConfig": "प्रोफ़ाइल सहेजें",
    "BtnLoadConfig": "प्रोफ़ाइल लोड करें",
    "ChkDebloatInstalledOnly": "केवल इंस्टॉल किए गए",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "इंस्टॉल छिपाएँ",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "क्या {0} ऐप्स, {1} GPU/रनटाइम, {2} क्लीनअप और {3} सिस्टम/DNS सेटिंग्स लागू करें?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "इस चरण के लिए बैकग्राउंड स्कैन अभी चल रहा है। कृपया प्रतीक्षा करें।",
    "BtnSelectVisible": "दिखने वाले चुनें",
    "TipRescan": "वर्तमान सिस्टम स्थिति फिर से स्कैन करें",
    "BtnOpenLogFile": "लॉग फ़ाइल खोलें",
    "Cat_DeveloperTools": "डेवलपर टूल्स",
    "Cat_MicrosoftEcosystem": "Microsoft पारिस्थितिकी",
    "BtnCopySummary": "सारांश कॉपी करें"
  },
  "id-ID": {
    "_meta": {
      "Code": "id-ID",
      "NativeName": "Bahasa Indonesia",
      "EnglishName": "Indonesian"
    },
    "AppSubtitle": "Paket Pengaturan & Optimasi Windows Pasca-Instalasi",
    "HeaderLanguage": "Bahasa",
    "BtnRevertSelected": "Kembalikan",
    "BtnClearSelection": "Bersihkan",
    "BtnSelectRecommended": "Direkomendasikan",
    "BtnUpgradeAll": "Perbarui Semua",
    "BtnDetectGpu": "Pindai Ulang GPU",
    "BtnOpenDriverPortal": "Portal Driver",
    "BtnResetDns": "Reset DHCP",
    "BtnRestartExplorer": "Mulai Ulang Explorer",
    "BtnRepairWinget": "Perbaiki Winget",
    "LblSearchPlaceholder": "Cari...",
    "LblCoreRuntimes": "Runtime Inti",
    "LblDnsTitle": "DNS & Jaringan",
    "StatusReady": "Siap",
    "StatusWorking": "Memproses...",
    "StatusApplied": "Diterapkan",
    "StatusDefault": "Bawaan",
    "StatusInstalled": "Terinstal",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} Aplikasi  ·  {1} Setelan  ·  Pembersihan",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Bagaimana Anda ingin mengatur PC ini?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Atur Langkah demi Langkah",
    "BtnHomeQuickApply": "Terapkan Profil Cepat",
    "BtnWizardBack": "Kembali",
    "BtnWizardNext": "Lanjut",
    "BtnWizardHome": "Beranda",
    "LblWizardStep": "Langkah {0} dari {1} — {2}",
    "StepAppsTitle": "Aplikasi",
    "StepGpuTitle": "GPU & Runtime",
    "StepCleanupTitle": "Pembersihan & AI",
    "StepTweaksTitle": "Sistem & DNS",
    "StepReviewTitle": "Tinjau & Terapkan",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Hapus dan nonaktifkan Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Terapkan ({0} aksi)",
    "LblQueuedCount": "{0} antrean",
    "LblNoneQueued": "Tidak ada pilihan",
    "LblAppsSummaryMixed": "{0} baru ({1} sudah terpasang)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Disarankan",
    "BtnRestartAsAdmin": "Jalankan sebagai Admin",
    "BtnSaveConfig": "Simpan Profil",
    "BtnLoadConfig": "Muat Profil",
    "ChkDebloatInstalledOnly": "Hanya yang terpasang",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Sembunyikan terpasang",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Terapkan {0} aplikasi, {1} alat GPU/runtime, {2} pembersihan, dan {3} pengaturan sistem/DNS?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Pemindaian latar belakang untuk langkah ini masih berjalan. Harap tunggu sebentar.",
    "BtnSelectVisible": "Pilih Terlihat",
    "TipRescan": "Pindai ulang status sistem saat ini",
    "BtnOpenLogFile": "Buka File Log",
    "Cat_DeveloperTools": "Alat Pengembang",
    "Cat_MicrosoftEcosystem": "Ekosistem Microsoft",
    "BtnCopySummary": "Salin Ringkasan"
  },
  "vi-VN": {
    "_meta": {
      "Code": "vi-VN",
      "NativeName": "Tiếng Việt",
      "EnglishName": "Vietnamese"
    },
    "AppSubtitle": "Bộ Thiết Lập & Tối Ưu Hóa Windows Sau Cài Đặt",
    "HeaderLanguage": "Ngôn ngữ",
    "BtnRevertSelected": "Khôi phục mặc định",
    "BtnClearSelection": "Xóa chọn",
    "BtnSelectRecommended": "Khuyên dùng",
    "BtnUpgradeAll": "Cập nhật tất cả",
    "BtnDetectGpu": "Quét lại GPU",
    "BtnOpenDriverPortal": "Trang tải Driver",
    "BtnResetDns": "Đặt lại DHCP",
    "BtnRestartExplorer": "Khởi động lại Explorer",
    "BtnRepairWinget": "Sửa Winget",
    "LblSearchPlaceholder": "Tìm kiếm...",
    "LblCoreRuntimes": "Thư viện cốt lõi",
    "LblDnsTitle": "DNS & Mạng",
    "StatusReady": "Sẵn sàng",
    "StatusWorking": "Đang xử lý...",
    "StatusApplied": "Đã áp dụng",
    "StatusDefault": "Mặc định",
    "StatusInstalled": "Đã cài đặt",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} Ứng dụng  ·  {1} Tùy chỉnh  ·  Dọn dẹp",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Bạn muốn thiết lập máy tính này như thế nào?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Tùy chỉnh từng bước",
    "BtnHomeQuickApply": "Áp dụng nhanh hồ sơ",
    "BtnWizardBack": "Quay lại",
    "BtnWizardNext": "Tiếp tục",
    "BtnWizardHome": "Trang chủ",
    "LblWizardStep": "Bước {0} / {1} — {2}",
    "StepAppsTitle": "Ứng dụng",
    "StepGpuTitle": "GPU & Runtime",
    "StepCleanupTitle": "Dọn dẹp & AI",
    "StepTweaksTitle": "Hệ thống & DNS",
    "StepReviewTitle": "Xem lại & Áp dụng",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Gỡ và vô hiệu hóa Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Áp dụng ({0} tác vụ)",
    "LblQueuedCount": "Đã chọn {0}",
    "LblNoneQueued": "Chưa chọn",
    "LblAppsSummaryMixed": "{0} mới ({1} đã cài)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Khuyên dùng",
    "BtnRestartAsAdmin": "Chạy quyền Admin",
    "BtnSaveConfig": "Lưu hồ sơ",
    "BtnLoadConfig": "Tải hồ sơ",
    "ChkDebloatInstalledOnly": "Chỉ mục đã cài",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Ẩn mục đã cài",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Áp dụng {0} ứng dụng, {1} công cụ GPU, {2} mục dọn dẹp và {3} tùy chỉnh hệ thống/DNS?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Quá trình quét nền cho bước này vẫn đang chạy. Vui lòng đợi một chút.",
    "BtnSelectVisible": "Chọn mục hiện",
    "TipRescan": "Quét lại trạng thái hệ thống hiện tại",
    "BtnOpenLogFile": "Mở tệp nhật ký",
    "Cat_DeveloperTools": "Công cụ lập trình",
    "Cat_MicrosoftEcosystem": "Hệ sinh thái Microsoft",
    "BtnCopySummary": "Sao chép tóm tắt"
  },
  "th-TH": {
    "_meta": {
      "Code": "th-TH",
      "NativeName": "ไทย",
      "EnglishName": "Thai"
    },
    "AppSubtitle": "ชุดเครื่องมือตั้งค่าและปรับแต่ง Windows หลังติดตั้ง",
    "HeaderLanguage": "ภาษา",
    "BtnRevertSelected": "คืนค่าเริ่มต้น",
    "BtnClearSelection": "ล้าง",
    "BtnSelectRecommended": "แนะนำ",
    "BtnUpgradeAll": "อัปเดตทั้งหมด",
    "BtnDetectGpu": "สแกน GPU ใหม่",
    "BtnOpenDriverPortal": "พอร์ทัลไดรเวอร์",
    "BtnResetDns": "รีเซ็ต DHCP",
    "BtnRestartExplorer": "รีสตาร์ท Explorer",
    "BtnRepairWinget": "ซ่อมแซม Winget",
    "LblSearchPlaceholder": "ค้นหา...",
    "LblCoreRuntimes": "รันไทม์พื้นฐาน",
    "LblDnsTitle": "DNS และเครือข่าย",
    "StatusReady": "พร้อมใช้งาน",
    "StatusWorking": "กำลังดำเนินการ...",
    "StatusApplied": "ใช้งานแล้ว",
    "StatusDefault": "ค่าเริ่มต้น",
    "StatusInstalled": "ติดตั้งแล้ว",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} แอป  ·  {1} การตั้งค่า  ·  ล้างแอป",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "คุณต้องการตั้งค่าคอมพิวเตอร์นี้อย่างไร?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "ปรับแต่งทีละขั้นตอน",
    "BtnHomeQuickApply": "ใช้โปรไฟล์ทันที",
    "BtnWizardBack": "ย้อนกลับ",
    "BtnWizardNext": "ถัดไป",
    "BtnWizardHome": "หน้าหลัก",
    "LblWizardStep": "ขั้นตอนที่ {0} จาก {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "ถอนการติดตั้งและปิดใช้งาน Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "นำไปใช้ ({0} รายการ)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} ใหม่ ({1} ติดตั้งแล้ว)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "แนะนำ",
    "BtnRestartAsAdmin": "เปิดแบบผู้ดูแลระบบ",
    "BtnSaveConfig": "บันทึกโปรไฟล์",
    "BtnLoadConfig": "โหลดโปรไฟล์",
    "ChkDebloatInstalledOnly": "เฉพาะที่ติดตั้งแล้ว",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "ซ่อนที่ติดตั้งแล้ว",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "ต้องการใช้ {0} แอป, {1} เครื่องมือ GPU, {2} การลบ และ {3} การตั้งค่าระบบ/DNS หรือไม่?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "การสแกนพื้นหลังสำหรับขั้นตอนนี้ยังคงทำงานอยู่ กรุณารอสักครู่",
    "BtnSelectVisible": "เลือกที่แสดง",
    "TipRescan": "สแกนสถานะระบบปัจจุบันอีกครั้ง",
    "BtnOpenLogFile": "เปิดไฟล์บันทึก",
    "Cat_DeveloperTools": "เครื่องมือนักพัฒนา",
    "Cat_MicrosoftEcosystem": "ระบบนิเวศ Microsoft",
    "BtnCopySummary": "คัดลอกสรุป"
  },
  "sv-SE": {
    "_meta": {
      "Code": "sv-SE",
      "NativeName": "Svenska",
      "EnglishName": "Swedish"
    },
    "AppSubtitle": "Windows efterinstallations- och optimeringssvit",
    "HeaderLanguage": "Språk",
    "BtnRevertSelected": "Återställ",
    "BtnClearSelection": "Rensa",
    "BtnSelectRecommended": "Rekommenderad",
    "BtnUpgradeAll": "Uppdatera alla",
    "BtnDetectGpu": "Skanna om GPU",
    "BtnOpenDriverPortal": "Drivrutinsportal",
    "BtnResetDns": "Återställ DHCP",
    "BtnRestartExplorer": "Starta om Explorer",
    "BtnRepairWinget": "Reparera Winget",
    "LblSearchPlaceholder": "Sök...",
    "LblCoreRuntimes": "Kärnkörningar",
    "LblDnsTitle": "DNS & Nätverk",
    "StatusReady": "Redo",
    "StatusWorking": "Arbetar...",
    "StatusApplied": "Tillämpad",
    "StatusDefault": "Standard",
    "StatusInstalled": "Installerad",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} appar  ·  {1} inställningar  ·  Rensning",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Hur vill du konfigurera den här datorn?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "UTVECKLARE",
    "BtnHomeStepByStep": "Anpassa steg för steg",
    "BtnHomeQuickApply": "Tillämpa profil direkt",
    "BtnWizardBack": "Tillbaka",
    "BtnWizardNext": "Nästa",
    "BtnWizardHome": "Hem",
    "LblWizardStep": "Steg {0} av {1} — {2}",
    "StepAppsTitle": "Applikationer",
    "StepGpuTitle": "GPU & Runtimes",
    "StepCleanupTitle": "Apprensning & AI",
    "StepTweaksTitle": "System & DNS",
    "StepReviewTitle": "Granska & Tillämpa",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Appar att installera",
    "ReviewGpuHeader": "GPU-verktyg & Runtimes",
    "ReviewCleanupHeader": "Appar att ta bort",
    "ReviewTweaksHeader": "Systeminställningar & DNS",
    "OptCreateRestorePoint": "Skapa en systemåterställningspunkt före ändringar (Rekommenderas)",
    "OptRestartExplorer": "Starta om Utforskaren efter systeminställningar",
    "ChkQueueOneDrive": "Ta bort och inaktivera Microsoft OneDrive",
    "DnsKeepCurrent": "Behåll nuvarande DNS",
    "DnsResetDhcp": "Återställ till automatisk (DHCP)",
    "BtnApplyAllSetup": "Tillämpa ({0} åtgärder)",
    "LblQueuedCount": "{0} i kö",
    "LblNoneQueued": "Inget valt",
    "LblAppsSummaryMixed": "{0} nya ({1} redan installerade)",
    "BtnBlockWuDrivers": "Hindra Windows Update från att skriva över GPU-drivrutiner",
    "ReviewResultTitleOk": "Installationen är klar",
    "ReviewResultTitleWarn": "Klar med meddelanden",
    "ReviewResultBody": "{0} installerade, {1} hoppades över, {2} misslyckades | {3} inställningar, {4} borttagna",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Rekommenderas",
    "BtnRestartAsAdmin": "Starta om som admin",
    "BtnSaveConfig": "Spara profil",
    "BtnLoadConfig": "Ladda profil",
    "ChkDebloatInstalledOnly": "Endast installerade",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Kopiera",
    "BtnClearLogs": "Rensa",
    "ReviewRebootNote": "Starta om datorn så att alla systeminställningar träder i kraft.",
    "ChkAppsHideInstalled": "Dölj installerade",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Tillämpa {0} appar, {1} GPU-verktyg, {2} rensningar och {3} system-/DNS-inställningar?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Bakgrundsskanningen för det här steget pågår fortfarande. Vänta ett ögonblick.",
    "BtnSelectVisible": "Välj synliga",
    "TipRescan": "Skanna aktuell systemstatus igen",
    "BtnOpenLogFile": "Öppna loggfil",
    "Cat_DeveloperTools": "Utvecklarverktyg",
    "Cat_MicrosoftEcosystem": "Microsofts ekosystem",
    "BtnCopySummary": "Kopiera sammanfattning"
  },
  "nb-NO": {
    "_meta": {
      "Code": "nb-NO",
      "NativeName": "Norsk Bokmål",
      "EnglishName": "Norwegian Bokmål"
    },
    "AppSubtitle": "Windows-oppsett og optimalisering etter installasjon",
    "HeaderLanguage": "Språk",
    "BtnRevertSelected": "Tilbakestill",
    "BtnClearSelection": "Tøm",
    "BtnSelectRecommended": "Anbefalt",
    "BtnUpgradeAll": "Oppdater alle",
    "BtnDetectGpu": "Skann GPU på nytt",
    "BtnOpenDriverPortal": "Driverportal",
    "BtnResetDns": "Tilbakestill DHCP",
    "BtnRestartExplorer": "Start Explorer på nytt",
    "BtnRepairWinget": "Reparer Winget",
    "LblSearchPlaceholder": "Søk...",
    "LblCoreRuntimes": "Kjernekjøretider",
    "LblDnsTitle": "DNS & Nettverk",
    "StatusReady": "Klar",
    "StatusWorking": "Arbeider...",
    "StatusApplied": "Brukt",
    "StatusDefault": "Standard",
    "StatusInstalled": "Installert",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} apper  ·  {1} valg  ·  Opprydding",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Hvordan vil du sette opp denne PC-en?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "UTVIKLER",
    "BtnHomeStepByStep": "Tilpass trinn for trinn",
    "BtnHomeQuickApply": "Bruk profil raskt",
    "BtnWizardBack": "Tilbake",
    "BtnWizardNext": "Neste",
    "BtnWizardHome": "Hjem",
    "LblWizardStep": "Trinn {0} av {1} — {2}",
    "StepAppsTitle": "Applikasjoner",
    "StepGpuTitle": "GPU & Runtimes",
    "StepCleanupTitle": "App-rydding & AI",
    "StepTweaksTitle": "System & DNS",
    "StepReviewTitle": "Se over & Bruk",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Apper å installere",
    "ReviewGpuHeader": "GPU-verktøy & Runtimes",
    "ReviewCleanupHeader": "Apper å fjerne",
    "ReviewTweaksHeader": "System & DNS",
    "OptCreateRestorePoint": "Opprett systemgjenopprettingspunkt før endringer (Anbefales)",
    "OptRestartExplorer": "Start Windows Utforsker på nytt etter justeringer",
    "ChkQueueOneDrive": "Fjern og deaktiver Microsoft OneDrive",
    "DnsKeepCurrent": "Behold gjeldende DNS",
    "DnsResetDhcp": "Tilbakestill til automatisk (DHCP)",
    "BtnApplyAllSetup": "Bruk ({0} handlinger)",
    "LblQueuedCount": "{0} i kø",
    "LblNoneQueued": "Ingen valgt",
    "LblAppsSummaryMixed": "{0} nye ({1} allerede installert)",
    "BtnBlockWuDrivers": "Hindre Windows Update i å overskrive GPU-drivere",
    "ReviewResultTitleOk": "Oppsett fullført",
    "ReviewResultTitleWarn": "Fullført med merknader",
    "ReviewResultBody": "{0} installert, {1} hoppet over, {2} feilet | {3} justeringer, {4} fjernet",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Anbefalt",
    "BtnRestartAsAdmin": "Start på nytt som admin",
    "BtnSaveConfig": "Lagre profil",
    "BtnLoadConfig": "Last inn profil",
    "ChkDebloatInstalledOnly": "Kun installerte",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Kopier",
    "BtnClearLogs": "Tøm",
    "ReviewRebootNote": "Start PC-en på nytt for at alle systeminnstillinger skal tre i kraft.",
    "ChkAppsHideInstalled": "Skjul installerte",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Bruk {0} apper, {1} GPU-verktøy, {2} opprydninger og {3} system-/DNS-valg?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Bakgrunnsskanningen for dette trinnet kjører fortsatt. Vent et øyeblikk.",
    "BtnSelectVisible": "Velg synlige",
    "TipRescan": "Skann gjeldende systemstatus på nytt",
    "BtnOpenLogFile": "Åpne loggfil",
    "Cat_DeveloperTools": "Utviklerverktøy",
    "Cat_MicrosoftEcosystem": "Microsoft-økosystem",
    "BtnCopySummary": "Kopier sammendrag"
  },
  "da-DK": {
    "_meta": {
      "Code": "da-DK",
      "NativeName": "Dansk",
      "EnglishName": "Danish"
    },
    "AppSubtitle": "Windows opsætnings- og optimeringspakke",
    "HeaderLanguage": "Sprog",
    "BtnRevertSelected": "Nulstil",
    "BtnClearSelection": "Ryd",
    "BtnSelectRecommended": "Anbefalet",
    "BtnUpgradeAll": "Opdater alle",
    "BtnDetectGpu": "Scan GPU igen",
    "BtnOpenDriverPortal": "Driverportal",
    "BtnResetDns": "Nulstil DHCP",
    "BtnRestartExplorer": "Genstart Explorer",
    "BtnRepairWinget": "Reparer Winget",
    "LblSearchPlaceholder": "Søg...",
    "LblCoreRuntimes": "Kerne-runtimes",
    "LblDnsTitle": "DNS & Netværk",
    "StatusReady": "Klar",
    "StatusWorking": "Arbejder...",
    "StatusApplied": "Anvendt",
    "StatusDefault": "Standard",
    "StatusInstalled": "Installeret",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} apps  ·  {1} valg  ·  Oprydning",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Hvordan vil du opsætte denne pc?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "UDVIKLER",
    "BtnHomeStepByStep": "Tilpas trin for trin",
    "BtnHomeQuickApply": "Anvend profil hurtigt",
    "BtnWizardBack": "Tilbage",
    "BtnWizardNext": "Næste",
    "BtnWizardHome": "Hjem",
    "LblWizardStep": "Trin {0} af {1} — {2}",
    "StepAppsTitle": "Programmer",
    "StepGpuTitle": "GPU & Runtimes",
    "StepCleanupTitle": "App-oprydning & AI",
    "StepTweaksTitle": "System & DNS",
    "StepReviewTitle": "Gennemse & Anvend",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Apps der installeres",
    "ReviewGpuHeader": "GPU-værktøjer & Runtimes",
    "ReviewCleanupHeader": "Apps der fjernes",
    "ReviewTweaksHeader": "System & DNS",
    "OptCreateRestorePoint": "Opret systemgendannelsespunkt før ændringer (Anbefalet)",
    "OptRestartExplorer": "Genstart Windows Stifinder efter systemjusteringer",
    "ChkQueueOneDrive": "Fjern og deaktiver Microsoft OneDrive",
    "DnsKeepCurrent": "Behold nuværende DNS",
    "DnsResetDhcp": "Nulstil til automatisk (DHCP)",
    "BtnApplyAllSetup": "Anvend ({0} handlinger)",
    "LblQueuedCount": "{0} i kø",
    "LblNoneQueued": "Intet valgt",
    "LblAppsSummaryMixed": "{0} nye ({1} allerede installeret)",
    "BtnBlockWuDrivers": "Forhindr Windows Update i at overskrive GPU-drivere",
    "ReviewResultTitleOk": "Opsætning fuldført",
    "ReviewResultTitleWarn": "Fuldført med advarsler",
    "ReviewResultBody": "{0} installeret, {1} sprunget over, {2} fejlet | {3} justeringer, {4} fjernet",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Anbefalet",
    "BtnRestartAsAdmin": "Genstart som admin",
    "BtnSaveConfig": "Gem profil",
    "BtnLoadConfig": "Indlæs profil",
    "ChkDebloatInstalledOnly": "Kun installerede",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Kopiér",
    "BtnClearLogs": "Ryd",
    "ReviewRebootNote": "Genstart pc'en for at alle systemindstillinger træder fuldt i kraft.",
    "ChkAppsHideInstalled": "Skjul installerede",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Anvend {0} apps, {1} GPU-værktøjer, {2} oprydninger og {3} system-/DNS-valg?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Baggrundsscanningen for dette trin kører stadig. Vent et øjeblik.",
    "BtnSelectVisible": "Vælg synlige",
    "TipRescan": "Scan aktuel systemstatus igen",
    "BtnOpenLogFile": "Åbn logfil",
    "Cat_DeveloperTools": "Udviklerværktøjer",
    "Cat_MicrosoftEcosystem": "Microsoft-økosystem",
    "BtnCopySummary": "Kopiér oversigt"
  },
  "fi-FI": {
    "_meta": {
      "Code": "fi-FI",
      "NativeName": "Suomi",
      "EnglishName": "Finnish"
    },
    "AppSubtitle": "Windowsin asennuksen jälkeinen määritys- ja optimointipaketti",
    "HeaderLanguage": "Kieli",
    "BtnRevertSelected": "Palauta",
    "BtnClearSelection": "Tyhjennä",
    "BtnSelectRecommended": "Suositellut",
    "BtnUpgradeAll": "Päivitä kaikki",
    "BtnDetectGpu": "Skannaa GPU uudelleen",
    "BtnOpenDriverPortal": "Ajuriportaali",
    "BtnResetDns": "Palauta DHCP",
    "BtnRestartExplorer": "Käynnistä Explorer uudelleen",
    "BtnRepairWinget": "Korjaa Winget",
    "LblSearchPlaceholder": "Haku...",
    "LblCoreRuntimes": "Perusajoympäristöt",
    "LblDnsTitle": "DNS ja Verkko",
    "StatusReady": "Valmis",
    "StatusWorking": "Suoritetaan...",
    "StatusApplied": "Käytössä",
    "StatusDefault": "Oletus",
    "StatusInstalled": "Asennettu",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} sovellusta  ·  {1} asetusta  ·  Siivous",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Miten haluat määrittää tämän tietokoneen?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "PERUS",
    "PresetDevBadge": "KEHITTÄJÄ",
    "BtnHomeStepByStep": "Mukauta vaihe vaiheelta",
    "BtnHomeQuickApply": "Käytä profiili nopeasti",
    "BtnWizardBack": "Takaisin",
    "BtnWizardNext": "Seuraava",
    "BtnWizardHome": "Etusivu",
    "LblWizardStep": "Vaihe {0} / {1} — {2}",
    "StepAppsTitle": "Sovellukset",
    "StepGpuTitle": "GPU & Runtimes",
    "StepCleanupTitle": "Sovellussiivous & AI",
    "StepTweaksTitle": "Järjestelmä & DNS",
    "StepReviewTitle": "Tarkista & Käytä",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Luo järjestelmän palautuspiste ennen muutoksia (Suositeltu)",
    "OptRestartExplorer": "Käynnistä Resurssienhallinta uudelleen asetusten jälkeen",
    "ChkQueueOneDrive": "Poista ja poista käytöstä Microsoft OneDrive",
    "DnsKeepCurrent": "Säilytä nykyinen DNS",
    "DnsResetDhcp": "Palauta automaattiseksi (DHCP)",
    "BtnApplyAllSetup": "Käytä ({0} toimintoa)",
    "LblQueuedCount": "{0} jonossa",
    "LblNoneQueued": "Ei valintoja",
    "LblAppsSummaryMixed": "{0} uutta ({1} jo asennettu)",
    "BtnBlockWuDrivers": "Estä Windows Updatea korvaamasta GPU-ajureita",
    "ReviewResultTitleOk": "Määritys valmis",
    "ReviewResultTitleWarn": "Valmis huomautuksin",
    "ReviewResultBody": "{0} asennettu, {1} ohitettu, {2} epäonnistui | {3} asetusta, {4} poistettu",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Suositeltu",
    "BtnRestartAsAdmin": "Käynnistä uudelleen järjestelmänvalvojana",
    "BtnSaveConfig": "Tallenna profiili",
    "BtnLoadConfig": "Lataa profiili",
    "ChkDebloatInstalledOnly": "Vain asennetut",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Kopioi",
    "BtnClearLogs": "Tyhjennä",
    "ReviewRebootNote": "Käynnistä tietokone uudelleen, jotta kaikki järjestelmäkäytännöt tulevat voimaan.",
    "ChkAppsHideInstalled": "Piilota asennetut",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Käytetäänkö {0} sovellusta, {1} GPU-työkalua, {2} siivousta ja {3} järjestelmä/DNS-asetusta?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Tämän vaiheen taustaskannaus on vielä käynnissä. Odota hetki.",
    "BtnSelectVisible": "Valitse näkyvät",
    "TipRescan": "Skannaa järjestelmän tila uudelleen",
    "BtnOpenLogFile": "Avaa lokitiedosto",
    "Cat_DeveloperTools": "Kehittäjätyökalut",
    "Cat_MicrosoftEcosystem": "Microsoft-ekosysteemi",
    "BtnCopySummary": "Kopioi yhteenveto"
  },
  "cs-CZ": {
    "_meta": {
      "Code": "cs-CZ",
      "NativeName": "Čeština",
      "EnglishName": "Czech"
    },
    "AppSubtitle": "Sada pro nastavení a optimalizaci Windows po instalaci",
    "HeaderLanguage": "Jazyk",
    "BtnRevertSelected": "Obnovit výchozí",
    "BtnClearSelection": "Vymazat",
    "BtnSelectRecommended": "Doporučené",
    "BtnUpgradeAll": "Aktualizovat vše",
    "BtnDetectGpu": "Znovu skenovat GPU",
    "BtnOpenDriverPortal": "Portál ovladačů",
    "BtnResetDns": "Resetovat DHCP",
    "BtnRestartExplorer": "Restartovat Explorer",
    "BtnRepairWinget": "Opravit Winget",
    "LblSearchPlaceholder": "Hledat...",
    "LblCoreRuntimes": "Základní runtime",
    "LblDnsTitle": "DNS a Síť",
    "StatusReady": "Připraveno",
    "StatusWorking": "Zpracovává se...",
    "StatusApplied": "Použito",
    "StatusDefault": "Výchozí",
    "StatusInstalled": "Nainstalováno",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} aplikací  ·  {1} úprav  ·  Čištění",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Jak chcete tento počítač nastavit?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "VÝVOJÁŘ",
    "BtnHomeStepByStep": "Upravit krok za krokem",
    "BtnHomeQuickApply": "Rychle použít profil",
    "BtnWizardBack": "Zpět",
    "BtnWizardNext": "Další",
    "BtnWizardHome": "Domů",
    "LblWizardStep": "Krok {0} z {1} — {2}",
    "StepAppsTitle": "Aplikace",
    "StepGpuTitle": "GPU & Knihovny",
    "StepCleanupTitle": "Čištění aplikací & AI",
    "StepTweaksTitle": "Systém & DNS",
    "StepReviewTitle": "Kontrola a použití",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Před změnami vytvořit bod obnovení systému (Doporučeno)",
    "OptRestartExplorer": "Restartovat Průzkumníka Windows po úpravách",
    "ChkQueueOneDrive": "Odebrat a zakázat Microsoft OneDrive",
    "DnsKeepCurrent": "Ponechat aktuální DNS",
    "DnsResetDhcp": "Obnovit automaticky (DHCP)",
    "BtnApplyAllSetup": "Použít ({0} akcí)",
    "LblQueuedCount": "{0} ve frontě",
    "LblNoneQueued": "Nic nevybráno",
    "LblAppsSummaryMixed": "{0} nových ({1} již nainstalováno)",
    "BtnBlockWuDrivers": "Zabránit Windows Update v přepisování ovladačů GPU",
    "ReviewResultTitleOk": "Nastavení dokončeno",
    "ReviewResultTitleWarn": "Dokončeno s upozorněním",
    "ReviewResultBody": "{0} nainstalováno, {1} přeskočeno, {2} chyb | {3} úprav, {4} odebráno",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Doporučeno",
    "BtnRestartAsAdmin": "Spustit jako správce",
    "BtnSaveConfig": "Uložit profil",
    "BtnLoadConfig": "Načíst profil",
    "ChkDebloatInstalledOnly": "Pouze nainstalované",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Kopírovat",
    "BtnClearLogs": "Vymazat",
    "ReviewRebootNote": "Restartujte počítač, aby se všechny systémové zásady plně projevily.",
    "ChkAppsHideInstalled": "Skrýt nainstalované",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Použít {0} aplikací, {1} nástrojů GPU, {2} odebrání a {3} nastavení systému/DNS?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Kontrola na pozadí pro tento krok stále probíhá. Počkejte prosím chvíli.",
    "BtnSelectVisible": "Vybrat viditelné",
    "TipRescan": "Znovu zkontrolovat stav systému",
    "BtnOpenLogFile": "Otevřít soubor protokolu",
    "Cat_DeveloperTools": "Vývojářské nástroje",
    "Cat_MicrosoftEcosystem": "Ekosystém Microsoft",
    "BtnCopySummary": "Kopírovat souhrn"
  },
  "sk-SK": {
    "_meta": {
      "Code": "sk-SK",
      "NativeName": "Slovenčina",
      "EnglishName": "Slovak"
    },
    "AppSubtitle": "Súprava na nastavenie a optimalizáciu Windows po inštalácii",
    "HeaderLanguage": "Jazyk",
    "BtnRevertSelected": "Obnoviť predvolené",
    "BtnClearSelection": "Vymazať",
    "BtnSelectRecommended": "Odporúčané",
    "BtnUpgradeAll": "Aktualizovať všetko",
    "BtnDetectGpu": "Znova skenovať GPU",
    "BtnOpenDriverPortal": "Portál ovládačov",
    "BtnResetDns": "Resetovať DHCP",
    "BtnRestartExplorer": "Reštartovať Explorer",
    "BtnRepairWinget": "Opraviť Winget",
    "LblSearchPlaceholder": "Hľadať...",
    "LblCoreRuntimes": "Základné runtime",
    "LblDnsTitle": "DNS a Sieť",
    "StatusReady": "Pripravené",
    "StatusWorking": "Spracúva sa...",
    "StatusApplied": "Použité",
    "StatusDefault": "Predvolené",
    "StatusInstalled": "Nainštalované",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} aplikácií  ·  {1} úprav  ·  Čistenie",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Ako chcete nastaviť tento počítač?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "ŠTANDARD",
    "PresetDevBadge": "VÝVOJÁR",
    "BtnHomeStepByStep": "Upraviť krok za krokom",
    "BtnHomeQuickApply": "Rýchlo použiť profil",
    "BtnWizardBack": "Späť",
    "BtnWizardNext": "Ďalej",
    "BtnWizardHome": "Domov",
    "LblWizardStep": "Krok {0} z {1} — {2}",
    "StepAppsTitle": "Aplikácie",
    "StepGpuTitle": "GPU & Knižnice",
    "StepCleanupTitle": "Čistenie aplikácií & AI",
    "StepTweaksTitle": "Systém & DNS",
    "StepReviewTitle": "Kontrola a použitie",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Pred zmenami vytvoriť bod obnovenia systému (Odporúčané)",
    "OptRestartExplorer": "Reštartovať Prieskumníka Windows po úpravách",
    "ChkQueueOneDrive": "Odstrániť a zakázať Microsoft OneDrive",
    "DnsKeepCurrent": "Ponechať aktuálne DNS",
    "DnsResetDhcp": "Obnoviť automaticky (DHCP)",
    "BtnApplyAllSetup": "Použiť ({0} akcií)",
    "LblQueuedCount": "{0} v rade",
    "LblNoneQueued": "Nič nevybraté",
    "LblAppsSummaryMixed": "{0} nových ({1} už nainštalovaných)",
    "BtnBlockWuDrivers": "Zabrániť Windows Update prepisovať ovládače GPU",
    "ReviewResultTitleOk": "Nastavenie dokončené",
    "ReviewResultTitleWarn": "Dokončené s upozorneniami",
    "ReviewResultBody": "{0} nainštalovaných, {1} preskočených, {2} chýb | {3} úprav, {4} odstránených",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Odporúčané",
    "BtnRestartAsAdmin": "Spustiť ako správca",
    "BtnSaveConfig": "Uložiť profil",
    "BtnLoadConfig": "Načítať profil",
    "ChkDebloatInstalledOnly": "Iba nainštalované",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Kopírovať",
    "BtnClearLogs": "Vymazať",
    "ReviewRebootNote": "Reštartujte počítač, aby sa všetky systémové zásady naplno prejavili.",
    "ChkAppsHideInstalled": "Skryť nainštalované",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Použiť {0} aplikácií, {1} nástrojov GPU, {2} odstránení a {3} nastavení systému/DNS?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Kontrola na pozadí pre tento krok stále prebieha. Chvíľu počkajte.",
    "BtnSelectVisible": "Vybrať viditeľné",
    "TipRescan": "Znova skontrolovať stav systému",
    "BtnOpenLogFile": "Otvoriť súbor denníka",
    "Cat_DeveloperTools": "Vývojárske nástroje",
    "Cat_MicrosoftEcosystem": "Ekosystém Microsoft",
    "BtnCopySummary": "Kopírovať súhrn"
  },
  "hu-HU": {
    "_meta": {
      "Code": "hu-HU",
      "NativeName": "Magyar",
      "EnglishName": "Hungarian"
    },
    "AppSubtitle": "Telepítés utáni Windows-beállító és optimalizáló csomag",
    "HeaderLanguage": "Nyelv",
    "BtnRevertSelected": "Visszaállítás",
    "BtnClearSelection": "Törlés",
    "BtnSelectRecommended": "Ajánlott",
    "BtnUpgradeAll": "Összes frissítése",
    "BtnDetectGpu": "GPU újraolvasása",
    "BtnOpenDriverPortal": "Illesztőportál",
    "BtnResetDns": "DHCP alaphelyzet",
    "BtnRestartExplorer": "Explorer újraindítása",
    "BtnRepairWinget": "Winget javítása",
    "LblSearchPlaceholder": "Keresés...",
    "LblCoreRuntimes": "Alap futtatókörnyezetek",
    "LblDnsTitle": "DNS és Hálózat",
    "StatusReady": "Kész",
    "StatusWorking": "Folyamatban...",
    "StatusApplied": "Alkalmazva",
    "StatusDefault": "Alapértelmezett",
    "StatusInstalled": "Telepítve",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} app  ·  {1} beállítás  ·  Tisztítás",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Hogyan szeretné beállítani ezt a számítógépet?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "SZTENDERD",
    "PresetDevBadge": "FEJLESZTŐ",
    "BtnHomeStepByStep": "Testreszabás lépésről lépésre",
    "BtnHomeQuickApply": "Profil azonnali alkalmazása",
    "BtnWizardBack": "Vissza",
    "BtnWizardNext": "Tovább",
    "BtnWizardHome": "Kezdőlap",
    "LblWizardStep": "{0}. / {1} lépés — {2}",
    "StepAppsTitle": "Alkalmazások",
    "StepGpuTitle": "GPU & Futtatókörnyezet",
    "StepCleanupTitle": "Alkalmazástisztítás & AI",
    "StepTweaksTitle": "Rendszer & DNS",
    "StepReviewTitle": "Áttekintés",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Rendszer-visszaállítási pont létrehozása módosítások előtt (Ajánlott)",
    "OptRestartExplorer": "Windows Intéző újraindítása a beállítások után",
    "ChkQueueOneDrive": "Microsoft OneDrive eltávolítása és tiltása",
    "DnsKeepCurrent": "Jelenlegi DNS megtartása",
    "DnsResetDhcp": "Visszaállítás automatikusra (DHCP)",
    "BtnApplyAllSetup": "Alkalmazás ({0} művelet)",
    "LblQueuedCount": "{0} várólistán",
    "LblNoneQueued": "Nincs kiválasztva",
    "LblAppsSummaryMixed": "{0} új ({1} már telepítve)",
    "BtnBlockWuDrivers": "Windows Update GPU-illesztő felülírásának tiltása",
    "ReviewResultTitleOk": "Beállítás kész",
    "ReviewResultTitleWarn": "Figyelmeztetésekkel kész",
    "ReviewResultBody": "{0} telepítve, {1} kihagyva, {2} sikertelen | {3} módosítás, {4} eltávolítva",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Ajánlott",
    "BtnRestartAsAdmin": "Újraindítás rendszergazdaként",
    "BtnSaveConfig": "Profil mentése",
    "BtnLoadConfig": "Profil betöltése",
    "ChkDebloatInstalledOnly": "Csak a telepítettek",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Másolás",
    "BtnClearLogs": "Törlés",
    "ReviewRebootNote": "Indítsa újra a számítógépet, hogy minden rendszerbeállítás érvénybe lépjen.",
    "ChkAppsHideInstalled": "Telepítettek elrejtése",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Alkalmazza a(z) {0} alkalmazást, {1} GPU-elemet, {2} eltávolítást és {3} rendszer/DNS beállítást?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Ennek a lépésnek a háttérvizsgálata még folyamatban van. Kérjük, várjon.",
    "BtnSelectVisible": "Láthatók kijelölése",
    "TipRescan": "Rendszerállapot újbóli ellenőrzése",
    "BtnOpenLogFile": "Naplófájl megnyitása",
    "Cat_DeveloperTools": "Fejlesztői eszközök",
    "Cat_MicrosoftEcosystem": "Microsoft ökoszisztéma",
    "BtnCopySummary": "Összegzés másolása"
  },
  "ro-RO": {
    "_meta": {
      "Code": "ro-RO",
      "NativeName": "Română",
      "EnglishName": "Romanian"
    },
    "AppSubtitle": "Suită de configurare și optimizare Windows post-instalare",
    "HeaderLanguage": "Limbă",
    "BtnRevertSelected": "Revino la implicit",
    "BtnClearSelection": "Șterge",
    "BtnSelectRecommended": "Recomandat",
    "BtnUpgradeAll": "Actualizează tot",
    "BtnDetectGpu": "Rescanează GPU",
    "BtnOpenDriverPortal": "Portal drivere",
    "BtnResetDns": "Resetează DHCP",
    "BtnRestartExplorer": "Repornește Explorer",
    "BtnRepairWinget": "Repară Winget",
    "LblSearchPlaceholder": "Caută...",
    "LblCoreRuntimes": "Runtime-uri de bază",
    "LblDnsTitle": "DNS și Rețea",
    "StatusReady": "Pregătit",
    "StatusWorking": "Se procesează...",
    "StatusApplied": "Aplicat",
    "StatusDefault": "Implicit",
    "StatusInstalled": "Instalat",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} aplicații  ·  {1} setări  ·  Curățare",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Cum doriți să configurați acest PC?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEZVOLTATOR",
    "BtnHomeStepByStep": "Personalizează pas cu pas",
    "BtnHomeQuickApply": "Aplică profilul rapid",
    "BtnWizardBack": "Înapoi",
    "BtnWizardNext": "Înainte",
    "BtnWizardHome": "Acasă",
    "LblWizardStep": "Pasul {0} din {1} — {2}",
    "StepAppsTitle": "Aplicații",
    "StepGpuTitle": "GPU & Runtimes",
    "StepCleanupTitle": "Curățare & AI",
    "StepTweaksTitle": "Sistem și DNS",
    "StepReviewTitle": "Revizuire și Aplicare",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Creează punct de restaurare sistem înainte de modificări (Recomandat)",
    "OptRestartExplorer": "Repornește Windows Explorer după modificări",
    "ChkQueueOneDrive": "Elimină și dezactivează Microsoft OneDrive",
    "DnsKeepCurrent": "Păstrează DNS actual",
    "DnsResetDhcp": "Resetează automat (DHCP)",
    "BtnApplyAllSetup": "Aplică ({0} acțiuni)",
    "LblQueuedCount": "{0} în coadă",
    "LblNoneQueued": "Nimic selectat",
    "LblAppsSummaryMixed": "{0} noi ({1} deja instalate)",
    "BtnBlockWuDrivers": "Blochează suprascrierea driverelor GPU de către Windows Update",
    "ReviewResultTitleOk": "Configurare finalizată",
    "ReviewResultTitleWarn": "Finalizat cu atenționări",
    "ReviewResultBody": "{0} instalate, {1} omise, {2} eșuate | {3} setări, {4} eliminate",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Recomandat",
    "BtnRestartAsAdmin": "Repornește ca Admin",
    "BtnSaveConfig": "Salvează profil",
    "BtnLoadConfig": "Încarcă profil",
    "ChkDebloatInstalledOnly": "Doar instalate",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copiază",
    "BtnClearLogs": "Golește",
    "ReviewRebootNote": "Reporniți PC-ul pentru ca toate politicile de sistem să aibă efect complet.",
    "ChkAppsHideInstalled": "Ascunde instalate",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Aplicați {0} aplicații, {1} instrumente GPU, {2} curățări și {3} setări sistem/DNS?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Scanarea în fundal pentru acest pas este încă în desfășurare. Vă rugăm să așteptați.",
    "BtnSelectVisible": "Select. vizibile",
    "TipRescan": "Rescanează starea curentă a sistemului",
    "BtnOpenLogFile": "Deschide jurnalul",
    "Cat_DeveloperTools": "Unelte dezvoltare",
    "Cat_MicrosoftEcosystem": "Ecosistem Microsoft",
    "BtnCopySummary": "Copiază rezumatul"
  },
  "bg-BG": {
    "_meta": {
      "Code": "bg-BG",
      "NativeName": "Български",
      "EnglishName": "Bulgarian"
    },
    "AppSubtitle": "Пакет за настройка и оптимизация на Windows след инсталация",
    "HeaderLanguage": "Език",
    "BtnRevertSelected": "Върни по подразбиране",
    "BtnClearSelection": "Изчисти",
    "BtnSelectRecommended": "Препоръчани",
    "BtnUpgradeAll": "Обнови всички",
    "BtnDetectGpu": "Сканирай GPU отново",
    "BtnOpenDriverPortal": "Портал за драйвери",
    "BtnResetDns": "Нулирай DHCP",
    "BtnRestartExplorer": "Рестартирай Explorer",
    "BtnRepairWinget": "Поправи Winget",
    "LblSearchPlaceholder": "Търсене...",
    "LblCoreRuntimes": "Основни библиотеки",
    "LblDnsTitle": "DNS и Мрежа",
    "StatusReady": "Готово",
    "StatusWorking": "Работи...",
    "StatusApplied": "Приложено",
    "StatusDefault": "По подразбиране",
    "StatusInstalled": "Инсталирано",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} прил.  ·  {1} настр.  ·  Почистване",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Как искате да настроите този компютър?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "СТАНДАРТ",
    "PresetDevBadge": "РАЗРАБОТЧИК",
    "BtnHomeStepByStep": "Настрой стъпка по стъпка",
    "BtnHomeQuickApply": "Бързо прилагане",
    "BtnWizardBack": "Назад",
    "BtnWizardNext": "Напред",
    "BtnWizardHome": "Начало",
    "LblWizardStep": "Стъпка {0} от {1} — {2}",
    "StepAppsTitle": "Приложения",
    "StepGpuTitle": "GPU & Компоненти",
    "StepCleanupTitle": "Почистване & AI",
    "StepTweaksTitle": "Система и DNS",
    "StepReviewTitle": "Преглед и прилагане",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Премахни и забрани Microsoft OneDrive",
    "DnsKeepCurrent": "Запази текущия DNS",
    "DnsResetDhcp": "Автоматично (DHCP)",
    "BtnApplyAllSetup": "Приложи ({0} действия)",
    "LblQueuedCount": "{0} на опашка",
    "LblNoneQueued": "Няма избрани",
    "LblAppsSummaryMixed": "{0} нови ({1} вече инсталирани)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Настройката завърши",
    "ReviewResultTitleWarn": "Завърши със забележки",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Препоръчано",
    "BtnRestartAsAdmin": "Стартирай като админ",
    "BtnSaveConfig": "Запази профил",
    "BtnLoadConfig": "Зареди профил",
    "ChkDebloatInstalledOnly": "Само инсталирани",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Копирай",
    "BtnClearLogs": "Изчисти",
    "ReviewRebootNote": "Рестартирайте компютъра, за да влязат в сила всички системни политики.",
    "ChkAppsHideInstalled": "Скрий инсталираните",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Да се приложат ли {0} приложения, {1} GPU инструмента, {2} почиствания и {3} системни/DNS настройки?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Фоновото сканиране за тази стъпка все още продължава. Моля, изчакайте.",
    "BtnSelectVisible": "Избери видимите",
    "TipRescan": "Повторно сканиране на състоянието на системата",
    "BtnOpenLogFile": "Отвори лог файла",
    "Cat_DeveloperTools": "За разработчици",
    "Cat_MicrosoftEcosystem": "Екосистема на Microsoft",
    "BtnCopySummary": "Копирай обобщението"
  },
  "el-GR": {
    "_meta": {
      "Code": "el-GR",
      "NativeName": "Ελληνικά",
      "EnglishName": "Greek"
    },
    "AppSubtitle": "Σουίτα Ρύθμισης & Βελτιστοποίησης Windows μετά την Εγκατάσταση",
    "HeaderLanguage": "Γλώσσα",
    "BtnRevertSelected": "Επαναφορά",
    "BtnClearSelection": "Εκκαθάριση",
    "BtnSelectRecommended": "Προτεινόμενα",
    "BtnUpgradeAll": "Ενημέρωση όλων",
    "BtnDetectGpu": "Επανασάρωση GPU",
    "BtnOpenDriverPortal": "Πύλη drivers",
    "BtnResetDns": "Επαναφορά DHCP",
    "BtnRestartExplorer": "Επανεκκίνηση Explorer",
    "BtnRepairWinget": "Επισκευή Winget",
    "LblSearchPlaceholder": "Αναζήτηση...",
    "LblCoreRuntimes": "Βασικά Runtimes",
    "LblDnsTitle": "DNS & Δίκτυο",
    "StatusReady": "Έτοιμο",
    "StatusWorking": "Εκτέλεση...",
    "StatusApplied": "Εφαρμόστηκε",
    "StatusDefault": "Προεπιλογή",
    "StatusInstalled": "Εγκατεστημένο",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} εφαρμ.  ·  {1} ρυθμ.  ·  Εκκαθάριση",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Πώς θέλετε να ρυθμίσετε αυτόν τον υπολογιστή;",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "ΤΥΠΙΚΟ",
    "PresetDevBadge": "ΠΡΟΓΡΑΜΜΑΤΙΣΤΗΣ",
    "BtnHomeStepByStep": "Προσαρμογή βήμα-βήμα",
    "BtnHomeQuickApply": "Γρήγορη εφαρμογή προφίλ",
    "BtnWizardBack": "Πίσω",
    "BtnWizardNext": "Επόμενο",
    "BtnWizardHome": "Αρχική",
    "LblWizardStep": "Βήμα {0} από {1} — {2}",
    "StepAppsTitle": "Εφαρμογές",
    "StepGpuTitle": "GPU & Βιβλιοθήκες",
    "StepCleanupTitle": "Εκκαθάριση & AI",
    "StepTweaksTitle": "Σύστημα & DNS",
    "StepReviewTitle": "Επισκόπηση & Εφαρμογή",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Απεγκατάσταση & απενεργοποίηση Microsoft OneDrive",
    "DnsKeepCurrent": "Διατήρηση τρέχοντος DNS",
    "DnsResetDhcp": "Επαναφορά σε αυτόματο (DHCP)",
    "BtnApplyAllSetup": "Εφαρμογή ({0} ενέργειες)",
    "LblQueuedCount": "{0} στην ουρά",
    "LblNoneQueued": "Καμία επιλογή",
    "LblAppsSummaryMixed": "{0} νέες ({1} ήδη εγκατεστημένες)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Η ρύθμιση ολοκληρώθηκε",
    "ReviewResultTitleWarn": "Ολοκληρώθηκε με ειδοποιήσεις",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Προτεινόμενο",
    "BtnRestartAsAdmin": "Εκτέλεση ως Διαχειριστής",
    "BtnSaveConfig": "Αποθήκευση προφίλ",
    "BtnLoadConfig": "Φόρτωση προφίλ",
    "ChkDebloatInstalledOnly": "Μόνο εγκατεστημένα",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Αντιγραφή",
    "BtnClearLogs": "Εκκαθάριση",
    "ReviewRebootNote": "Επανεκκινήστε τον υπολογιστή για πλήρη εφαρμογή όλων των πολιτικών.",
    "ChkAppsHideInstalled": "Απόκρυψη εγκατεστημένων",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Να εφαρμοστούν {0} εφαρμογές, {1} εργαλεία GPU, {2} αφαιρέσεις και {3} ρυθμίσεις συστήματος/DNS;",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Η σάρωση στο παρασκήνιο για αυτό το βήμα εκτελείται ακόμη. Παρακαλώ περιμένετε.",
    "BtnSelectVisible": "Επιλογή ορατών",
    "TipRescan": "Επανάληψη σάρωσης κατάστασης συστήματος",
    "BtnOpenLogFile": "Άνοιγμα αρχείου καταγραφής",
    "Cat_DeveloperTools": "Εργαλεία προγραμματιστών",
    "Cat_MicrosoftEcosystem": "Οικοσύστημα Microsoft",
    "BtnCopySummary": "Αντιγραφή σύνοψης"
  },
  "he-IL": {
    "_meta": {
      "Code": "he-IL",
      "NativeName": "עברית",
      "EnglishName": "Hebrew"
    },
    "AppSubtitle": "חבילת הגדרה ומיטוב ל-Windows לאחר התקנה",
    "HeaderLanguage": "שפה",
    "BtnRevertSelected": "שחזר ברירת מחדל",
    "BtnClearSelection": "נקה",
    "BtnSelectRecommended": "מומלץ",
    "BtnUpgradeAll": "עדכן הכל",
    "BtnDetectGpu": "סרוק GPU מחדש",
    "BtnOpenDriverPortal": "פורטל דרייברים",
    "BtnResetDns": "אפס DHCP",
    "BtnRestartExplorer": "הפעל Explorer מחדש",
    "BtnRepairWinget": "תקן Winget",
    "LblSearchPlaceholder": "חיפוש...",
    "LblCoreRuntimes": "סביבות ריצה חיוניות",
    "LblDnsTitle": "DNS ורשת",
    "StatusReady": "מוכן",
    "StatusWorking": "מעבד...",
    "StatusApplied": "הוחל",
    "StatusDefault": "ברירת מחדל",
    "StatusInstalled": "מותקן",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} אפליקציות  ·  {1} הגדרות  ·  ניקוי",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "כיצד תרצה להגדיר מחשב זה?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "רגיל",
    "PresetDevBadge": "מפתח",
    "BtnHomeStepByStep": "התאמה שלב אחר שלב",
    "BtnHomeQuickApply": "החלה מהירה של פרופיל",
    "BtnWizardBack": "חזרה",
    "BtnWizardNext": "הבא",
    "BtnWizardHome": "בית",
    "LblWizardStep": "שלב {0} מתוך {1} — {2}",
    "StepAppsTitle": "אפליקציות",
    "StepGpuTitle": "כרטיס מסך",
    "StepCleanupTitle": "ניקוי ו-AI",
    "StepTweaksTitle": "מערכת ו-DNS",
    "StepReviewTitle": "סיכום והחלה",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "הסר והשבת את Microsoft OneDrive",
    "DnsKeepCurrent": "שמור DNS נוכחי",
    "DnsResetDhcp": "אפס לאוטומטי (DHCP)",
    "BtnApplyAllSetup": "החל הגדרות ({0} פעולות)",
    "LblQueuedCount": "{0} ממתינות",
    "LblNoneQueued": "לא נבחר דבר",
    "LblAppsSummaryMixed": "{0} חדשות ({1} כבר מותקנות)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "ההגדרה הושלמה",
    "ReviewResultTitleWarn": "הושלם עם התראות",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "מומלץ",
    "BtnRestartAsAdmin": "הפעל כמנהל מערכת",
    "BtnSaveConfig": "שמור פרופיל",
    "BtnLoadConfig": "טען פרופיל",
    "ChkDebloatInstalledOnly": "מותקנות בלבד",
    "LblDaysShort": "d",
    "BtnCopyLogs": "העתק",
    "BtnClearLogs": "נקה",
    "ReviewRebootNote": "הפעל מחדש את המחשב להחלת כל מדיניות המערכת.",
    "ChkAppsHideInstalled": "הסתר מותקנות",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "להחיל {0} אפליקציות, {1} כלי GPU, {2} הסרות ו-{3} התאמות מערכת/DNS?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "הסריקה ברקע עבור שלב זה עדיין פועלת. אנא המתן רגע.",
    "BtnSelectVisible": "בחר גלויים",
    "TipRescan": "סרוק מחדש את מצב המערכת",
    "BtnOpenLogFile": "פתח קובץ יומן",
    "Cat_DeveloperTools": "כלי מפתחים",
    "Cat_MicrosoftEcosystem": "מערכת Microsoft",
    "BtnCopySummary": "העתק סיכום"
  },
  "fa-IR": {
    "_meta": {
      "Code": "fa-IR",
      "NativeName": "فارسی",
      "EnglishName": "Persian"
    },
    "AppSubtitle": "مجموعه تنظیم و بهینه‌سازی ویندوز پس از نصب",
    "HeaderLanguage": "زبان",
    "BtnRevertSelected": "بازگردانی پیش‌فرض",
    "BtnClearSelection": "پاک کردن",
    "BtnSelectRecommended": "پیشنهادی",
    "BtnUpgradeAll": "به‌روزرسانی همه",
    "BtnDetectGpu": "اسکن مجدد GPU",
    "BtnOpenDriverPortal": "سایت رسمی درایور",
    "BtnResetDns": "بازنشانی DHCP",
    "BtnRestartExplorer": "راه‌اندازی مجدد Explorer",
    "BtnRepairWinget": "تعمیر Winget",
    "LblSearchPlaceholder": "جستجو...",
    "LblCoreRuntimes": "پیش‌نیازهای اجرایی",
    "LblDnsTitle": "DNS و شبکه",
    "StatusReady": "آماده",
    "StatusWorking": "در حال انجام...",
    "StatusApplied": "اعمال شد",
    "StatusDefault": "پیش‌فرض",
    "StatusInstalled": "نصب شده",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} برنامه  ·  {1} تنظیم  ·  پاکسازی",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "چگونه می‌خواهید این رایانه را راه‌اندازی کنید؟",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "استاندارد",
    "PresetDevBadge": "توسعه‌دهنده",
    "BtnHomeStepByStep": "شخصی‌سازی گام‌به‌گام",
    "BtnHomeQuickApply": "اعمال سریع پروفایل",
    "BtnWizardBack": "بازگشت",
    "BtnWizardNext": "بعدی",
    "BtnWizardHome": "خانه",
    "LblWizardStep": "گام {0} از {1} — {2}",
    "StepAppsTitle": "برنامه‌ها",
    "StepGpuTitle": "گرافیک و پیش‌نیازها",
    "StepCleanupTitle": "پاک‌سازی و AI",
    "StepTweaksTitle": "سیستم و DNS",
    "StepReviewTitle": "بازبینی و اجرا",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "حذف و غیرفعال‌سازی Microsoft OneDrive",
    "DnsKeepCurrent": "حفظ DNS فعلی",
    "DnsResetDhcp": "تنظیم خودکار (DHCP)",
    "BtnApplyAllSetup": "اعمال ({0} مورد)",
    "LblQueuedCount": "{0} انتخاب شده",
    "LblNoneQueued": "انتخابی وجود ندارد",
    "LblAppsSummaryMixed": "{0} جدید ({1} نصب‌شده قبلی)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "پیکربندی تکمیل شد",
    "ReviewResultTitleWarn": "تکمیل شد با هشدار",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "توصیه‌شده",
    "BtnRestartAsAdmin": "اجرا به عنوان مدیر",
    "BtnSaveConfig": "ذخیره پروفایل",
    "BtnLoadConfig": "بارگذاری پروفایل",
    "ChkDebloatInstalledOnly": "فقط نصب‌شده‌ها",
    "LblDaysShort": "d",
    "BtnCopyLogs": "کپی",
    "BtnClearLogs": "پاک کردن",
    "ReviewRebootNote": "برای اعمال کامل تنظیمات سیستمی رایانه را مجدداً راه‌اندازی کنید.",
    "ChkAppsHideInstalled": "پنهان کردن نصب‌شده‌ها",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "آیا {0} برنامه، {1} ابزار گرافیک، {2} مورد پاک‌سازی و {3} تنظیم سیستم/DNS اعمال شود؟",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "اسکن پس‌زمینه برای این مرحله هنوز در حال اجراست. لطفاً کمی صبر کنید.",
    "BtnSelectVisible": "انتخاب نمایان‌ها",
    "TipRescan": "اسکن مجدد وضعیت فعلی سیستم",
    "BtnOpenLogFile": "باز کردن فایل گزارش",
    "Cat_DeveloperTools": "ابزارهای توسعه",
    "Cat_MicrosoftEcosystem": "اکوسیستم مایکروسافت",
    "BtnCopySummary": "کپی خلاصه"
  },
  "ms-MY": {
    "_meta": {
      "Code": "ms-MY",
      "NativeName": "Bahasa Melayu",
      "EnglishName": "Malay"
    },
    "AppSubtitle": "Suite Persediaan & Pengoptimuman Windows Selepas Pemasangan",
    "HeaderLanguage": "Bahasa",
    "BtnRevertSelected": "Pulihkan Lalai",
    "BtnClearSelection": "Kosongkan",
    "BtnSelectRecommended": "Disyorkan",
    "BtnUpgradeAll": "Kemas Kini Semua",
    "BtnDetectGpu": "Imbas Semula GPU",
    "BtnOpenDriverPortal": "Portal Pemacu",
    "BtnResetDns": "Tetap Semula DHCP",
    "BtnRestartExplorer": "Mulakan Semula Explorer",
    "BtnRepairWinget": "Baiki Winget",
    "LblSearchPlaceholder": "Cari...",
    "LblCoreRuntimes": "Masa Jalan Teras",
    "LblDnsTitle": "DNS & Rangkaian",
    "StatusReady": "Sedia",
    "StatusWorking": "Sedang berjalan...",
    "StatusApplied": "Digunakan",
    "StatusDefault": "Lalai",
    "StatusInstalled": "Dipasang",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} Aplikasi  ·  {1} Tetapan  ·  Pembersihan",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Bagaimana anda ingin menyediakan PC ini?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Ubah Suai Langkah demi Langkah",
    "BtnHomeQuickApply": "Guna Profil Segera",
    "BtnWizardBack": "Kembali",
    "BtnWizardNext": "Seterusnya",
    "BtnWizardHome": "Utama",
    "LblWizardStep": "Langkah {0} daripada {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Semak & Guna",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Buang dan lumpuhkan Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Laksanakan ({0} tindakan)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} baharu ({1} sudah dipasang)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Disyorkan",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Dipasang sahaja",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Sembunyi dipasang",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Laksanakan {0} aplikasi, {1} alat GPU, {2} pembersihan dan {3} tetapan sistem/DNS?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Imbasan latar belakang untuk langkah ini masih berjalan. Sila tunggu sebentar.",
    "BtnSelectVisible": "Pilih Kelihatan",
    "TipRescan": "Imbas semula status sistem semasa",
    "BtnOpenLogFile": "Buka Fail Log",
    "Cat_DeveloperTools": "Alat Pembangun",
    "Cat_MicrosoftEcosystem": "Ekosistem Microsoft",
    "BtnCopySummary": "Salin Ringkasan"
  },
  "tl-PH": {
    "_meta": {
      "Code": "tl-PH",
      "NativeName": "Filipino",
      "EnglishName": "Filipino"
    },
    "AppSubtitle": "Post-Install Windows Setup at Optimization Suite",
    "HeaderLanguage": "Wika",
    "BtnRevertSelected": "Ibalik sa Default",
    "BtnClearSelection": "I-clear",
    "BtnSelectRecommended": "Inirerekomenda",
    "BtnUpgradeAll": "I-update Lahat",
    "BtnDetectGpu": "I-scan Muli ang GPU",
    "BtnOpenDriverPortal": "Driver Portal",
    "BtnResetDns": "I-reset ang DHCP",
    "BtnRestartExplorer": "I-restart ang Explorer",
    "BtnRepairWinget": "Ayusin ang Winget",
    "LblSearchPlaceholder": "Maghanap...",
    "LblCoreRuntimes": "Mga Pangunahing Runtime",
    "LblDnsTitle": "DNS at Network",
    "StatusReady": "Handa",
    "StatusWorking": "Pinoproseso...",
    "StatusApplied": "Nailapat",
    "StatusDefault": "Default",
    "StatusInstalled": "Naka-install",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} App  ·  {1} Setting  ·  Paglinis",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Paano mo gustong i-setup ang PC na ito?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "I-customize nang Paisa-isa",
    "BtnHomeQuickApply": "Agarang Ilapat ang Profile",
    "BtnWizardBack": "Bumalik",
    "BtnWizardNext": "Susunod",
    "BtnWizardHome": "Home",
    "LblWizardStep": "Hakbang {0} ng {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Alisin at i-disable ang Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Ilapat ({0} gawain)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} bago ({1} naka-install na)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Inirerekomenda",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Naka-install lamang",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Itago ang naka-install",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Ilapat ang {0} apps, {1} GPU tools, {2} paglilinis, at {3} system/DNS tweaks?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Tumatakbo pa ang background scan para sa hakbang na ito. Maghintay sandali.",
    "BtnSelectVisible": "Piliin ang Nakikita",
    "TipRescan": "I-scan muli ang status ng system",
    "BtnOpenLogFile": "Buksan ang Log File",
    "Cat_DeveloperTools": "Mga Tool ng Dev",
    "Cat_MicrosoftEcosystem": "Ecosystem ng Microsoft",
    "BtnCopySummary": "Kopyahin ang Buod"
  },
  "bn-BD": {
    "_meta": {
      "Code": "bn-BD",
      "NativeName": "বাংলা",
      "EnglishName": "Bengali"
    },
    "AppSubtitle": "উইন্ডোজ পোস্ট-ইনস্টল সেটআপ এবং অপ্টিমাইজেশন স্যুট",
    "HeaderLanguage": "ভাষা",
    "BtnRevertSelected": "পূর্বাবস্থায় ফেরান",
    "BtnClearSelection": "মুছুন",
    "BtnSelectRecommended": "প্রস্তাবিত",
    "BtnUpgradeAll": "সব আপডেট করুন",
    "BtnDetectGpu": "GPU পুনরায় স্ক্যান",
    "BtnOpenDriverPortal": "অফিসিয়াল ড্রাইভার",
    "BtnResetDns": "DHCP রিসেট",
    "BtnRestartExplorer": "Explorer রিস্টার্ট",
    "BtnRepairWinget": "Winget মেরামত",
    "LblSearchPlaceholder": "অনুসন্ধান...",
    "LblCoreRuntimes": "মূল রানটাইম",
    "LblDnsTitle": "DNS এবং নেটওয়ার্ক",
    "StatusReady": "প্রস্তুত",
    "StatusWorking": "কাজ চলছে...",
    "StatusApplied": "প্রয়োগকৃত",
    "StatusDefault": "ডিফল্ট",
    "StatusInstalled": "ইনস্টল করা আছে",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} অ্যাপ  ·  {1} সেটিংস  ·  পরিষ্কার",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "আপনি কীভাবে এই পিসি সেটআপ করতে চান?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "ধাপে ধাপে সেটআপ",
    "BtnHomeQuickApply": "দ্রুত প্রোফাইল প্রয়োগ",
    "BtnWizardBack": "পিছনে",
    "BtnWizardNext": "পরবর্তী",
    "BtnWizardHome": "হোম",
    "LblWizardStep": "ধাপ {0} / {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "প্রয়োগ করুন ({0}টি কাজ)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0}টি নতুন ({1}টি ইনস্টল আছে)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "সুপারিশকৃত",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "শুধু ইনস্টল করা",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "ইনস্টল করা লুকান",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "{0}টি অ্যাপ, {1}টি GPU টুল, {2}টি ক্লিনআপ ও {3}টি সিস্টেম/DNS সেটিং প্রয়োগ করবেন?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "এই ধাপের ব্যাকগ্রাউন্ড স্ক্যান এখনও চলছে। অনুগ্রহ করে একটু অপেক্ষা করুন।",
    "BtnSelectVisible": "দৃশ্যমান নির্বাচন",
    "TipRescan": "বর্তমান সিস্টেমের অবস্থা আবার স্ক্যান করুন",
    "BtnOpenLogFile": "লগ ফাইল খুলুন",
    "Cat_DeveloperTools": "ডেভেলপার টুলস",
    "Cat_MicrosoftEcosystem": "Microsoft ইকোসিস্টেম",
    "BtnCopySummary": "সারাংশ কপি করুন"
  },
  "ur-PK": {
    "_meta": {
      "Code": "ur-PK",
      "NativeName": "اردو",
      "EnglishName": "Urdu"
    },
    "AppSubtitle": "ونڈوز پوسٹ انسٹال سیٹ اپ اور آپٹیمائزیشن سوٹ",
    "HeaderLanguage": "زبان",
    "BtnRevertSelected": "ڈیفالٹ پر واپس",
    "BtnClearSelection": "صاف کریں",
    "BtnSelectRecommended": "تجویز کردہ",
    "BtnUpgradeAll": "سب اپڈیٹ کریں",
    "BtnDetectGpu": "GPU دوبارہ اسکین",
    "BtnOpenDriverPortal": "ڈرائیور پورٹل",
    "BtnResetDns": "DHCP ری سیٹ",
    "BtnRestartExplorer": "Explorer دوبارہ شروع",
    "BtnRepairWinget": "Winget مرمت",
    "LblSearchPlaceholder": "تلاش کریں...",
    "LblCoreRuntimes": "بنیادی رن ٹائمز",
    "LblDnsTitle": "DNS اور نیٹ ورک",
    "StatusReady": "تیار",
    "StatusWorking": "کام جاری ہے...",
    "StatusApplied": "لاگو ہو گیا",
    "StatusDefault": "ڈیفالٹ",
    "StatusInstalled": "انسٹال ہے",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} ایپس  ·  {1} سیٹنگز  ·  صفائی",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "آپ اس پی سی کو کیسے سیٹ اپ کرنا چاہتے ہیں؟",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "مرحلہ وار ترتیب دیں",
    "BtnHomeQuickApply": "فوری پروفائل لاگو کریں",
    "BtnWizardBack": "واپس",
    "BtnWizardNext": "اگلا",
    "BtnWizardHome": "ہوم",
    "LblWizardStep": "مرحلہ {0} از {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "لاگو کریں ({0} اقدامات)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} نئی ({1} پہلے سے انسٹال)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "تجویز کردہ",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "صرف انسٹال شدہ",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "انسٹال شدہ چھپائیں",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "کیا {0} ایپس، {1} GPU ٹولز، {2} کلین اپ اور {3} سسٹم/DNS ترتیبات لاگو کریں؟",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "اس مرحلے کے لیے بیک گراؤنڈ اسکین ابھی جاری ہے۔ براہ کرم تھوڑا انتظار کریں۔",
    "BtnSelectVisible": "نظر آنے والے منتخب",
    "TipRescan": "موجودہ سسٹم کی صورتحال دوبارہ اسکین کریں",
    "BtnOpenLogFile": "لاگ فائل کھولیں",
    "Cat_DeveloperTools": "ڈویلپر ٹولز",
    "Cat_MicrosoftEcosystem": "مائیکروسافٹ ماحولیات",
    "BtnCopySummary": "خلاصہ کاپی کریں"
  },
  "az-Latn-AZ": {
    "_meta": {
      "Code": "az-Latn-AZ",
      "NativeName": "Azərbaycan dili",
      "EnglishName": "Azerbaijani"
    },
    "AppSubtitle": "Quraşdırmadan Sonra Windows Tənzimləmə və Optimallaşdırma Dəsti",
    "HeaderLanguage": "Dil",
    "BtnRevertSelected": "Sıfırla",
    "BtnClearSelection": "Təmizlə",
    "BtnSelectRecommended": "Tövsiyə edilən",
    "BtnUpgradeAll": "Hamısını Yenilə",
    "BtnDetectGpu": "GPU Yenidən Skan",
    "BtnOpenDriverPortal": "Rəsmi Sürücü Portalı",
    "BtnResetDns": "DHCP Sıfırla",
    "BtnRestartExplorer": "Explorer-i Yenidən Başlat",
    "BtnRepairWinget": "Winget Bərpa Et",
    "LblSearchPlaceholder": "Axtar...",
    "LblCoreRuntimes": "Əsas Runtime-lar",
    "LblDnsTitle": "DNS və Şəbəkə",
    "StatusReady": "Hazır",
    "StatusWorking": "İcra olunur...",
    "StatusApplied": "Tətbiq edildi",
    "StatusDefault": "Susmaya görə",
    "StatusInstalled": "Quraşdırılıb",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} Tətbiq  ·  {1} Ayar  ·  Təmizlik",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Bu kompüteri necə qurmaq istəyirsiniz?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDART",
    "PresetDevBadge": "TƏRTİBATÇI",
    "BtnHomeStepByStep": "Addım-addım Seçərək İrəlilə",
    "BtnHomeQuickApply": "Profili Dərhal Tətbiq Et",
    "BtnWizardBack": "Geri",
    "BtnWizardNext": "İrəli",
    "BtnWizardHome": "Ana Ekran",
    "LblWizardStep": "Addım {0} / {1} — {2}",
    "StepAppsTitle": "Tətbiqlər",
    "StepGpuTitle": "GPU və Kitabxanalar",
    "StepCleanupTitle": "Təmizlik və AI",
    "StepTweaksTitle": "Sistem və DNS",
    "StepReviewTitle": "Yekun və Tətbiq",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Dəyişikliklərdən əvvəl Bərpa Nöqtəsi yarat (Tövsiyə olunur)",
    "OptRestartExplorer": "Tənzimləmələrdən sonra Explorer-i yenidən başlat",
    "ChkQueueOneDrive": "Microsoft OneDrive-ı sil və söndür",
    "DnsKeepCurrent": "Cari DNS-i saxla",
    "DnsResetDhcp": "Avtomatikaya sıfırla (DHCP)",
    "BtnApplyAllSetup": "Tətbiq et ({0} əməliyyat)",
    "LblQueuedCount": "{0} seçili",
    "LblNoneQueued": "Seçim yoxdur",
    "LblAppsSummaryMixed": "{0} yeni ({1} artıq quruludur)",
    "BtnBlockWuDrivers": "Windows Update-in GPU drayverlərini yeniləməsini əngəllə",
    "ReviewResultTitleOk": "Quraşdırma Tamamlandı",
    "ReviewResultTitleWarn": "Xəbərdarlıqlarla Tamamlandı",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Tövsiyə olunan",
    "BtnRestartAsAdmin": "Administrator Kimi Başlat",
    "BtnSaveConfig": "Profili Saxla",
    "BtnLoadConfig": "Profili Yüklə",
    "ChkDebloatInstalledOnly": "Yalnız quraşdırılanlar",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Bütün sistem siyasətlərinin qüvvəyə minməsi üçün kompüteri yenidən başladın.",
    "ChkAppsHideInstalled": "Quraşdırılanları gizlət",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "{0} yeni tətbiq, {1} GPU vasitəsi, {2} təmizlik və {3} sistem/DNS ayarı tətbiq olunsun?",
    "MsgConfirmCloseBusy": "Arxa planda quraşdırma əməliyyatları davam edir. WinForge-u bağlamaq istədiyinizə əminsiniz?",
    "BtnCancelSetup": "Ləğv et",
    "MsgLogsCopied": "Jurnal buferə kopyalandı.",
    "ReviewCancelledNote": "Əməliyyat istifadəçi tərəfindən yarıda dayandırıldı.",
    "ChkAppsSelectedOnly": "Yalnız seçilənlər",
    "MsgStepScanningWait": "Bu addım üçün arxa plan taraması hələ davam edir. Zəhmət olmasa gözləyin.",
    "BtnSelectVisible": "Görünənləri seç",
    "TipRescan": "Mövcud sistem vəziyyətini yenidən skan et",
    "BtnOpenLogFile": "Log faylını aç",
    "Cat_DeveloperTools": "Tərtibatçı alətləri",
    "Cat_MicrosoftEcosystem": "Microsoft ekosistemi",
    "BtnCopySummary": "Xülasəni kopyala"
  },
  "kk-KZ": {
    "_meta": {
      "Code": "kk-KZ",
      "NativeName": "Қазақша",
      "EnglishName": "Kazakh"
    },
    "AppSubtitle": "Windows орнатудан кейінгі баптау және оңтайландыру жинағы",
    "HeaderLanguage": "Тіл",
    "BtnRevertSelected": "Қалпына келтіру",
    "BtnClearSelection": "Тазарту",
    "BtnSelectRecommended": "Ұсынылған",
    "BtnUpgradeAll": "Барлығын жаңарту",
    "BtnDetectGpu": "GPU қайта сканерлеу",
    "BtnOpenDriverPortal": "Драйвер порталы",
    "BtnResetDns": "DHCP қалпына келтіру",
    "BtnRestartExplorer": "Explorer қайта қосу",
    "BtnRepairWinget": "Winget жөндеу",
    "LblSearchPlaceholder": "Іздеу...",
    "LblCoreRuntimes": "Негізгі орталар",
    "LblDnsTitle": "DNS және Желі",
    "StatusReady": "Дайын",
    "StatusWorking": "Орындалуда...",
    "StatusApplied": "Қолданылды",
    "StatusDefault": "Әдепкі",
    "StatusInstalled": "Орнатылған",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} қос.  ·  {1} бапт.  ·  Тазарту",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Бұл компьютерді қалай баптағыңыз келеді?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Қадамдап баптау",
    "BtnHomeQuickApply": "Профильді жылдам қолдану",
    "BtnWizardBack": "Артқа",
    "BtnWizardNext": "Келесі",
    "BtnWizardHome": "Басты бет",
    "LblWizardStep": "{0} / {1} қадам — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Қолдану ({0} әрекет)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} жаңа ({1} орнатылған)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Ұсынылады",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Тек орнатылғандар",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Орнатылғандарды жасыру",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "{0} қолданба, {1} GPU құралы, {2} тазалау және {3} жүйе/DNS параметрін қолдану керек пе?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Бұл қадамға арналған фондық тексеру әлі жалғасуда. Сәл күте тұрыңыз.",
    "BtnSelectVisible": "Көрінетінін таңдау",
    "TipRescan": "Жүйенің ағымдағы күйін қайта тексеру",
    "BtnOpenLogFile": "Журнал файлын ашу",
    "Cat_DeveloperTools": "Әзірлеуші құралдары",
    "Cat_MicrosoftEcosystem": "Microsoft экожүйесі",
    "BtnCopySummary": "Қорытындыны көшіру"
  },
  "uz-Latn-UZ": {
    "_meta": {
      "Code": "uz-Latn-UZ",
      "NativeName": "Oʻzbekcha",
      "EnglishName": "Uzbek"
    },
    "AppSubtitle": "Windows o'rnatishdan keyingi sozlash va optimallashtirish to'plami",
    "HeaderLanguage": "Til",
    "BtnRevertSelected": "Asliga qaytarish",
    "BtnClearSelection": "Tozalash",
    "BtnSelectRecommended": "Tavsiya etilgan",
    "BtnUpgradeAll": "Hammasini yangilash",
    "BtnDetectGpu": "GPU qayta skanerlash",
    "BtnOpenDriverPortal": "Rasmiy drayver portali",
    "BtnResetDns": "DHCP tiklash",
    "BtnRestartExplorer": "Explorer-ni qayta ishga tushirish",
    "BtnRepairWinget": "Winget ta'mirlash",
    "LblSearchPlaceholder": "Qidirish...",
    "LblCoreRuntimes": "Asosiy kutubxonalar",
    "LblDnsTitle": "DNS va Tarmoq",
    "StatusReady": "Tayyor",
    "StatusWorking": "Bajarilmoqda...",
    "StatusApplied": "Qo'llanildi",
    "StatusDefault": "Standart",
    "StatusInstalled": "O'rnatilgan",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} ilova  ·  {1} sozlama  ·  Tozalash",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Ushbu kompyuterni qanday sozlamoqchisiz?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Bosqichma-bosqich tanlash",
    "BtnHomeQuickApply": "Profilni tezkor qo'llash",
    "BtnWizardBack": "Orqaga",
    "BtnWizardNext": "Keyingi",
    "BtnWizardHome": "Bosh sahifa",
    "LblWizardStep": "{0} / {1}-qadam — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Qo'llash ({0} amal)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} yangi ({1} o'rnatilgan)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Tavsiya etilgan",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Faqat o'rnatilganlar",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "O'rnatilganlarni yashirish",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "{0} ta ilova, {1} ta GPU vositasi, {2} ta tozalash va {3} ta tizim/DNS sozlamasi qo'llansinmi?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Ushbu bosqich uchun fon tekshiruvi hali davom etmoqda. Iltimos, kuting.",
    "BtnSelectVisible": "Ko‘ringanlarni tanlash",
    "TipRescan": "Joriy tizim holatini qayta tekshirish",
    "BtnOpenLogFile": "Jurnal faylini ochish",
    "Cat_DeveloperTools": "Dasturchi vositalari",
    "Cat_MicrosoftEcosystem": "Microsoft ekotizimi",
    "BtnCopySummary": "Xulosani nusxalash"
  },
  "sr-Latn-RS": {
    "_meta": {
      "Code": "sr-Latn-RS",
      "NativeName": "Srpski (latinica)",
      "EnglishName": "Serbian (Latin)"
    },
    "AppSubtitle": "Paket za podešavanje i optimizaciju Windows-a nakon instalacije",
    "HeaderLanguage": "Jezik",
    "BtnRevertSelected": "Vrati podrazumevano",
    "BtnClearSelection": "Obriši",
    "BtnSelectRecommended": "Preporučeno",
    "BtnUpgradeAll": "Ažuriraj sve",
    "BtnDetectGpu": "Ponovo skeniraj GPU",
    "BtnOpenDriverPortal": "Portal drajvera",
    "BtnResetDns": "Resetuj DHCP",
    "BtnRestartExplorer": "Restartuj Explorer",
    "BtnRepairWinget": "Popravi Winget",
    "LblSearchPlaceholder": "Pretraga...",
    "LblCoreRuntimes": "Osnovni runtime paketi",
    "LblDnsTitle": "DNS i Mreža",
    "StatusReady": "Spremno",
    "StatusWorking": "U toku...",
    "StatusApplied": "Primenjeno",
    "StatusDefault": "Podrazumevano",
    "StatusInstalled": "Instalirano",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} aplikacija  ·  {1} opcija  ·  Čišćenje",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Kako želite da podesite ovaj računar?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Prilagodi korak po korak",
    "BtnHomeQuickApply": "Brzo primeni profil",
    "BtnWizardBack": "Nazad",
    "BtnWizardNext": "Dalje",
    "BtnWizardHome": "Početna",
    "LblWizardStep": "Korak {0} od {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Primeni ({0} akcija)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} novih ({1} već instalirano)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Preporučeno",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Samo instalirane",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Sakrij instalirane",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Primeniti {0} aplikacija, {1} GPU alata, {2} čišćenja i {3} sistemskih/DNS podešavanja?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Pozadinsko skeniranje za ovaj korak još traje. Sačekajte trenutak.",
    "BtnSelectVisible": "Izaberi vidljivo",
    "TipRescan": "Ponovo skeniraj stanje sistema",
    "BtnOpenLogFile": "Otvori log datoteku",
    "Cat_DeveloperTools": "Alati za programere",
    "Cat_MicrosoftEcosystem": "Microsoft ekosistem",
    "BtnCopySummary": "Kopiraj sažetak"
  },
  "hr-HR": {
    "_meta": {
      "Code": "hr-HR",
      "NativeName": "Hrvatski",
      "EnglishName": "Croatian"
    },
    "AppSubtitle": "Paket za postavljanje i optimizaciju Windowsa nakon instalacije",
    "HeaderLanguage": "Jezik",
    "BtnRevertSelected": "Vrati zadano",
    "BtnClearSelection": "Očisti",
    "BtnSelectRecommended": "Preporučeno",
    "BtnUpgradeAll": "Ažuriraj sve",
    "BtnDetectGpu": "Ponovno skeniraj GPU",
    "BtnOpenDriverPortal": "Portal upravljačkih programa",
    "BtnResetDns": "Resetiraj DHCP",
    "BtnRestartExplorer": "Ponovno pokreni Explorer",
    "BtnRepairWinget": "Popravi Winget",
    "LblSearchPlaceholder": "Pretraži...",
    "LblCoreRuntimes": "Osnovni runtime paketi",
    "LblDnsTitle": "DNS i Mreža",
    "StatusReady": "Spremno",
    "StatusWorking": "Obrada...",
    "StatusApplied": "Primijenjeno",
    "StatusDefault": "Zadano",
    "StatusInstalled": "Instalirano",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} aplikacija  ·  {1} opcija  ·  Čišćenje",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Kako želite postaviti ovo računalo?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Prilagodi korak po korak",
    "BtnHomeQuickApply": "Brzo primijeni profil",
    "BtnWizardBack": "Natrag",
    "BtnWizardNext": "Dalje",
    "BtnWizardHome": "Početna",
    "LblWizardStep": "Korak {0} od {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Primijeni ({0} radnji)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} novih ({1} već instalirano)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Preporučeno",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Samo instalirane",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Sakrij instalirane",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Primijeniti {0} aplikacija, {1} GPU alata, {2} čišćenja i {3} postavki sustava/DNS-a?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Pozadinsko skeniranje za ovaj korak još traje. Pričekajte trenutak.",
    "BtnSelectVisible": "Odaberi vidljivo",
    "TipRescan": "Ponovno skeniraj stanje sustava",
    "BtnOpenLogFile": "Otvori datoteku zapisa",
    "Cat_DeveloperTools": "Razvojni alati",
    "Cat_MicrosoftEcosystem": "Microsoft ekosustav",
    "BtnCopySummary": "Kopiraj sažetak"
  },
  "sl-SI": {
    "_meta": {
      "Code": "sl-SI",
      "NativeName": "Slovenščina",
      "EnglishName": "Slovenian"
    },
    "AppSubtitle": "Zbirka za nastavitev in optimizacijo sistema Windows po namestitvi",
    "HeaderLanguage": "Jezik",
    "BtnRevertSelected": "Povrni privzeto",
    "BtnClearSelection": "Počisti",
    "BtnSelectRecommended": "Priporočeno",
    "BtnUpgradeAll": "Posodobi vse",
    "BtnDetectGpu": "Znova preglej GPU",
    "BtnOpenDriverPortal": "Portal gonilnikov",
    "BtnResetDns": "Ponastavi DHCP",
    "BtnRestartExplorer": "Znova zaženi Explorer",
    "BtnRepairWinget": "Popravi Winget",
    "LblSearchPlaceholder": "Iskanje...",
    "LblCoreRuntimes": "Osnovna izvajalna okolja",
    "LblDnsTitle": "DNS in Omrežje",
    "StatusReady": "Pripravljeno",
    "StatusWorking": "V teku...",
    "StatusApplied": "Uporabljeno",
    "StatusDefault": "Privzeto",
    "StatusInstalled": "Nameščeno",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} aplikacij  ·  {1} nastavitev  ·  Čiščenje",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Kako želite nastaviti ta računalnik?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Prilagodi po korakih",
    "BtnHomeQuickApply": "Hitro uporabi profil",
    "BtnWizardBack": "Nazaj",
    "BtnWizardNext": "Naprej",
    "BtnWizardHome": "Domov",
    "LblWizardStep": "Korak {0} od {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Uporabi ({0} dejanj)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} novih ({1} že nameščenih)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Priporočeno",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Samo nameščene",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Skrij nameščene",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Uporabim {0} aplikacij, {1} orodij GPU, {2} čiščenj in {3} sistemskih/DNS nastavitev?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Preverjanje v ozadju za ta korak še poteka. Počakajte trenutek.",
    "BtnSelectVisible": "Izberi vidne",
    "TipRescan": "Ponovno preišči stanje sistema",
    "BtnOpenLogFile": "Odpri dnevnik",
    "Cat_DeveloperTools": "Razvijalska orodja",
    "Cat_MicrosoftEcosystem": "Microsoftov ekosistem",
    "BtnCopySummary": "Kopiraj povzetek"
  },
  "lt-LT": {
    "_meta": {
      "Code": "lt-LT",
      "NativeName": "Lietuvių",
      "EnglishName": "Lithuanian"
    },
    "AppSubtitle": "Windows sąrankos ir optimizavimo paketas po įdiegimo",
    "HeaderLanguage": "Kalba",
    "BtnRevertSelected": "Atstatyti",
    "BtnClearSelection": "Išvalyti",
    "BtnSelectRecommended": "Rekomenduojama",
    "BtnUpgradeAll": "Atnaujinti viską",
    "BtnDetectGpu": "Iš naujo nuskaityti GPU",
    "BtnOpenDriverPortal": "Tvarkyklių portalas",
    "BtnResetDns": "Atstatyti DHCP",
    "BtnRestartExplorer": "Paleisti Explorer iš naujo",
    "BtnRepairWinget": "Taisyti Winget",
    "LblSearchPlaceholder": "Ieškoti...",
    "LblCoreRuntimes": "Pagrindinės vykdymo aplinkos",
    "LblDnsTitle": "DNS ir Tinklas",
    "StatusReady": "Paruošta",
    "StatusWorking": "Vykdoma...",
    "StatusApplied": "Pritaikyta",
    "StatusDefault": "Numatyta",
    "StatusInstalled": "Įdiegta",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} progr.  ·  {1} nustat.  ·  Valymas",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Kaip norite sukonfigūruoti šį kompiuterį?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Derinti žingsnis po žingsnio",
    "BtnHomeQuickApply": "Greitai taikyti profilį",
    "BtnWizardBack": "Atgal",
    "BtnWizardNext": "Toliau",
    "BtnWizardHome": "Pradžia",
    "LblWizardStep": "{0} žingsnis iš {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Taikyti ({0} veiksm.)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} naujų ({1} jau įdiegta)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Rekomenduojama",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Tik įdiegtos",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Slėpti įdiegtas",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Taikyti {0} programų, {1} GPU įrankių, {2} šalinimų ir {3} sistemos/DNS nustatymų?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Šio veiksmo foninis nuskaitymas vis dar vyksta. Palaukite.",
    "BtnSelectVisible": "Žymėti matomus",
    "TipRescan": "Iš naujo nuskaityti sistemos būseną",
    "BtnOpenLogFile": "Atidaryti žurnalo failą",
    "Cat_DeveloperTools": "Kūrėjų įrankiai",
    "Cat_MicrosoftEcosystem": "„Microsoft“ ekosistema",
    "BtnCopySummary": "Kopijuoti suvestinę"
  },
  "lv-LV": {
    "_meta": {
      "Code": "lv-LV",
      "NativeName": "Latviešu",
      "EnglishName": "Latvian"
    },
    "AppSubtitle": "Windows pēcastādīšanas iestatīšanas un optimizācijas komplekts",
    "HeaderLanguage": "Valoda",
    "BtnRevertSelected": "Atiestatīt",
    "BtnClearSelection": "Notīrīt",
    "BtnSelectRecommended": "Ieteicams",
    "BtnUpgradeAll": "Atjaunināt visu",
    "BtnDetectGpu": "Atkārtoti skenēt GPU",
    "BtnOpenDriverPortal": "Draiveru portāls",
    "BtnResetDns": "Atiestatīt DHCP",
    "BtnRestartExplorer": "Restartēt Explorer",
    "BtnRepairWinget": "Salabot Winget",
    "LblSearchPlaceholder": "Meklēt...",
    "LblCoreRuntimes": "Pamata izpildlaiki",
    "LblDnsTitle": "DNS un Tīkls",
    "StatusReady": "Gatavs",
    "StatusWorking": "Darbojas...",
    "StatusApplied": "Lietots",
    "StatusDefault": "Noklusējums",
    "StatusInstalled": "Instalēts",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} lietotnes  ·  {1} opcijas  ·  Tīrīšana",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Kā vēlaties iestatīt šo datoru?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Pielāgot soli pa solim",
    "BtnHomeQuickApply": "Ātri lietot profilu",
    "BtnWizardBack": "Atpakaļ",
    "BtnWizardNext": "Tālāk",
    "BtnWizardHome": "Sākums",
    "LblWizardStep": "{0}. solis no {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Lietot ({0} darbības)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} jaunas ({1} jau instalētas)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Ieteicams",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Tikai instalētās",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Slēpt instalētās",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Lietot {0} lietotnes, {1} GPU rīkus, {2} tīrīšanas un {3} sistēmas/DNS iestatījumus?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Šī soļa fona skenēšana joprojām turpinās. Lūdzu, uzgaidiet.",
    "BtnSelectVisible": "Atlasīt redzamos",
    "TipRescan": "Atkārtoti skenēt sistēmas statusu",
    "BtnOpenLogFile": "Atvērt žurnāla failu",
    "Cat_DeveloperTools": "Izstrādātāja rīki",
    "Cat_MicrosoftEcosystem": "Microsoft ekosistēma",
    "BtnCopySummary": "Kopēt kopsavilkumu"
  },
  "et-EE": {
    "_meta": {
      "Code": "et-EE",
      "NativeName": "Eesti",
      "EnglishName": "Estonian"
    },
    "AppSubtitle": "Windowsi installijärgne seadistus- ja optimeerimiskomplekt",
    "HeaderLanguage": "Keel",
    "BtnRevertSelected": "Taasta vaikeväärtus",
    "BtnClearSelection": "Tühjenda",
    "BtnSelectRecommended": "Soovitatav",
    "BtnUpgradeAll": "Uuenda kõik",
    "BtnDetectGpu": "Skanni GPU uuesti",
    "BtnOpenDriverPortal": "Draiverite portaal",
    "BtnResetDns": "Lähtesta DHCP",
    "BtnRestartExplorer": "Taaskäivita Explorer",
    "BtnRepairWinget": "Paranda Winget",
    "LblSearchPlaceholder": "Otsi...",
    "LblCoreRuntimes": "Põhilised käituskeskkonnad",
    "LblDnsTitle": "DNS ja Võrk",
    "StatusReady": "Valmis",
    "StatusWorking": "Töötlemisel...",
    "StatusApplied": "Rakendatud",
    "StatusDefault": "Vaikeväärtus",
    "StatusInstalled": "Installitud",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} rakendust  ·  {1} sätet  ·  Puhastus",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Kuidas soovite selle arvuti seadistada?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Kohanda samm-sammult",
    "BtnHomeQuickApply": "Rakenda profiil kohe",
    "BtnWizardBack": "Tagasi",
    "BtnWizardNext": "Edasi",
    "BtnWizardHome": "Avaleht",
    "LblWizardStep": "Samm {0} / {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Rakenda ({0} toimingut)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} uut ({1} juba installitud)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Soovitatav",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Ainult installitud",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Peida installitud",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Kas rakendada {0} rakendust, {1} GPU tööriista, {2} puhastust ja {3} süsteemi/DNS sätet?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Selle sammu taustakontroll veel kestab. Palun oodake.",
    "BtnSelectVisible": "Vali nähtavad",
    "TipRescan": "Kontrolli süsteemi olekut uuesti",
    "BtnOpenLogFile": "Ava logifail",
    "Cat_DeveloperTools": "Arendustööriistad",
    "Cat_MicrosoftEcosystem": "Microsofti ökosüsteem",
    "BtnCopySummary": "Kopeeri kokkuvõte"
  },
  "ca-ES": {
    "_meta": {
      "Code": "ca-ES",
      "NativeName": "Català",
      "EnglishName": "Catalan"
    },
    "AppSubtitle": "Conjunt de configuració i optimització post-instal·lació de Windows",
    "HeaderLanguage": "Idioma",
    "BtnRevertSelected": "Reverteix",
    "BtnClearSelection": "Neteja",
    "BtnSelectRecommended": "Recomanat",
    "BtnUpgradeAll": "Actualitza-ho tot",
    "BtnDetectGpu": "Torna a escanejar GPU",
    "BtnOpenDriverPortal": "Portal de controladors",
    "BtnResetDns": "Reinicia DHCP",
    "BtnRestartExplorer": "Reinicia Explorer",
    "BtnRepairWinget": "Repara Winget",
    "LblSearchPlaceholder": "Cerca...",
    "LblCoreRuntimes": "Entorns essencials",
    "LblDnsTitle": "DNS i Xarxa",
    "StatusReady": "Llest",
    "StatusWorking": "Processant...",
    "StatusApplied": "Aplicat",
    "StatusDefault": "Per defecte",
    "StatusInstalled": "Instal·lat",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} apps  ·  {1} ajustos  ·  Neteja",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Com voleu configurar aquest PC?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Personalitza pas a pas",
    "BtnHomeQuickApply": "Aplica el perfil ràpid",
    "BtnWizardBack": "Enrere",
    "BtnWizardNext": "Següent",
    "BtnWizardHome": "Inici",
    "LblWizardStep": "Pas {0} de {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Aplica ({0} accions)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} noves ({1} ja instal·lades)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Recomanat",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Només instal·lades",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Oculta instal·lades",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Voleu aplicar {0} aplicacions, {1} eines GPU, {2} neteges i {3} ajustos de sistema/DNS?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "L’anàlisi en segon pla d’aquest pas encara s’està executant. Espereu un moment.",
    "BtnSelectVisible": "Sel. visibles",
    "TipRescan": "Torna a analitzar l’estat del sistema",
    "BtnOpenLogFile": "Obre el fitxer de registre",
    "Cat_DeveloperTools": "Eines de desenvolupament",
    "Cat_MicrosoftEcosystem": "Ecosistema Microsoft",
    "BtnCopySummary": "Copia el resum"
  },
  "eu-ES": {
    "_meta": {
      "Code": "eu-ES",
      "NativeName": "Euskara",
      "EnglishName": "Basque"
    },
    "AppSubtitle": "Instalazio osteko Windows konfigurazio eta optimizazio suitea",
    "HeaderLanguage": "Hizkuntza",
    "BtnRevertSelected": "Leheneratu",
    "BtnClearSelection": "Garbitu",
    "BtnSelectRecommended": "Gomendatua",
    "BtnUpgradeAll": "Eguneratu dena",
    "BtnDetectGpu": "Berreskaneatu GPU",
    "BtnOpenDriverPortal": "Kontrolatzaile ataria",
    "BtnResetDns": "Berrezarri DHCP",
    "BtnRestartExplorer": "Berrabiarazi Explorer",
    "BtnRepairWinget": "Konpondu Winget",
    "LblSearchPlaceholder": "Bilatu...",
    "LblCoreRuntimes": "Oinarrizko exekuzio-inguruneak",
    "LblDnsTitle": "DNS eta Sarea",
    "StatusReady": "Prest",
    "StatusWorking": "Lanean...",
    "StatusApplied": "Aplikatuta",
    "StatusDefault": "Lehenetsia",
    "StatusInstalled": "Instalatuta",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} aplikazio  ·  {1} ezarpen  ·  Garbiketa",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Nola konfiguratu nahi duzu ordenagailu hau?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Pertsonalizatu urratsez urrats",
    "BtnHomeQuickApply": "Aplikatu profila azkar",
    "BtnWizardBack": "Atzera",
    "BtnWizardNext": "Hurrengoa",
    "BtnWizardHome": "Hasiera",
    "LblWizardStep": "{0}. / {1} urratsa — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Aplikatu ({0} ekintza)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} berri ({1} instalatuta)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Gomendatua",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Instalatutakoak soilik",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Ezkutatu instalatuak",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Aplikatu {0} aplikazio, {1} GPU tresna, {2} garbiketa eta {3} sistema/DNS doikuntza?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Urrats honetarako atzeko planoko azterketa martxan dago oraindik. Itxaron une bat.",
    "BtnSelectVisible": "Hautatu ikusgaiak",
    "TipRescan": "Berriz eskaneatu sistemaren egoera",
    "BtnOpenLogFile": "Ireki erregistro-fitxategia",
    "Cat_DeveloperTools": "Garatzaile tresnak",
    "Cat_MicrosoftEcosystem": "Microsoft ekosistema",
    "BtnCopySummary": "Kopiatu laburpena"
  },
  "gl-ES": {
    "_meta": {
      "Code": "gl-ES",
      "NativeName": "Galego",
      "EnglishName": "Galician"
    },
    "AppSubtitle": "Suite de configuración e optimización post-instalación de Windows",
    "HeaderLanguage": "Idioma",
    "BtnRevertSelected": "Reverter",
    "BtnClearSelection": "Limpar",
    "BtnSelectRecommended": "Recomendado",
    "BtnUpgradeAll": "Actualizar todo",
    "BtnDetectGpu": "Reescanear GPU",
    "BtnOpenDriverPortal": "Portal de drivers",
    "BtnResetDns": "Restablecer DHCP",
    "BtnRestartExplorer": "Reiniciar Explorer",
    "BtnRepairWinget": "Reparar Winget",
    "LblSearchPlaceholder": "Buscar...",
    "LblCoreRuntimes": "Runtimes esenciais",
    "LblDnsTitle": "DNS e Rede",
    "StatusReady": "Listo",
    "StatusWorking": "Procesando...",
    "StatusApplied": "Aplicado",
    "StatusDefault": "Predeterminado",
    "StatusInstalled": "Instalado",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} apps  ·  {1} axustes  ·  Limpeza",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Como quere configurar este PC?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Personalizar paso a paso",
    "BtnHomeQuickApply": "Aplicar perfil rápido",
    "BtnWizardBack": "Atrás",
    "BtnWizardNext": "Seguinte",
    "BtnWizardHome": "Inicio",
    "LblWizardStep": "Paso {0} de {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Aplicar ({0} accións)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} novas ({1} xa instaladas)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Recomendado",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Só instaladas",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Ocultar instaladas",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Aplicar {0} aplicacións, {1} ferramentas GPU, {2} limpezas e {3} axustes de sistema/DNS?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "A análise en segundo plano deste paso aínda está en curso. Agarde un momento.",
    "BtnSelectVisible": "Sel. visibles",
    "TipRescan": "Volver analizar o estado do sistema",
    "BtnOpenLogFile": "Abrir ficheiro de rexistro",
    "Cat_DeveloperTools": "Ferramentas dev",
    "Cat_MicrosoftEcosystem": "Ecosistema Microsoft",
    "BtnCopySummary": "Copiar resumo"
  },
  "af-ZA": {
    "_meta": {
      "Code": "af-ZA",
      "NativeName": "Afrikaans",
      "EnglishName": "Afrikaans"
    },
    "AppSubtitle": "Na-installasie Windows Opstelling & Optimalisasie-suite",
    "HeaderLanguage": "Taal",
    "BtnRevertSelected": "Stel terug",
    "BtnClearSelection": "Maak skoon",
    "BtnSelectRecommended": "Aanbeveel",
    "BtnUpgradeAll": "Dateer alles op",
    "BtnDetectGpu": "Herskandeer GPU",
    "BtnOpenDriverPortal": "Bestuurderportaal",
    "BtnResetDns": "Stel DHCP terug",
    "BtnRestartExplorer": "Herbegin Explorer",
    "BtnRepairWinget": "Herstel Winget",
    "LblSearchPlaceholder": "Soek...",
    "LblCoreRuntimes": "Kern-looptye",
    "LblDnsTitle": "DNS & Netwerk",
    "StatusReady": "Gereed",
    "StatusWorking": "Besig...",
    "StatusApplied": "Toegepas",
    "StatusDefault": "Verstek",
    "StatusInstalled": "Geïnstalleer",
    "BadgeAdmin": "ADMIN",
    "BadgeStandardUser": "STANDARD",
    "BtnShowLogs": "Logs",
    "BtnHideLogs": "Hide Logs",
    "TelOsLabel": "SYSTEM",
    "TelCpuLabel": "PROCESSOR",
    "TelRamLabel": "MEMORY & DISK",
    "TelToolingLabel": "PACKAGES",
    "TelWingetReady": "Winget Ready",
    "TelWingetMissing": "Winget Missing",
    "PresetEssentialTitle": "Standard Setup",
    "PresetEssentialDesc": "Core everyday apps, privacy & ad cleanup, classic UI ergonomics, and safe temp clean.",
    "PresetDevTitle": "Developer Workstation",
    "PresetDevDesc": "Git, VS Code, Terminal, PowerShell 7, Python, Node.js, long paths, and classic context menu.",
    "LblPresetMeta": "{0} toeps  ·  {1} verstellings  ·  Opruiming",
    "LblAllCategories": "All Categories",
    "LblSelectedCount": "{0} selected",
    "StatusAvailable": "Available",
    "GpuDriverVer": "DRIVER VERSION",
    "GpuDriverDate": "DRIVER DATE",
    "GpuInfVram": "INF / VRAM",
    "GpuWinUpdate": "WINDOWS UPDATE",
    "BtnInstallDriverTool": "Driver Tool",
    "BtnInstallDdu": "Install DDU",
    "StatusGpuOk": "Healthy",
    "StatusGpuUpdate": "Update Advised",
    "StatusGpuMissing": "Missing Driver",
    "GpuWuNotChecked": "Click Re-Scan GPU to query Windows Update.",
    "GpuWuNone": "No newer display driver offered in Windows Update.",
    "GpuWuFound": "Windows Update offers: {0}",
    "GpuRecNvidia": "Installed NVIDIA branch {0} ({1}). Prefer WHQL Game Ready (or Studio for creative stability) via NVCleanstall or official portal if absent from Windows Update.",
    "GpuRecAmd": "AMD Radeon ({0}, {1}). Prefer official AMD Adrenalin WHQL installer over generic Windows Update packages to prevent control panel mismatches.",
    "GpuRecIntelLegacy": "Intel 7th-10th Gen UHD ({0}, {1}). Windows Update freezes older branches; use Intel 7th-10th Gen WHQL or Intel Driver & Support Assistant.",
    "GpuRecIntelArc": "Intel Arc / Iris Xe ({0}, {1}). Install unified Intel Arc & Iris Xe WHQL driver for full DirectX 12 & Vulkan support.",
    "GpuRecBasic": "CRITICAL: Generic Microsoft Basic Display Adapter active. Install your vendor GPU driver from the portal or run Windows Update.",
    "StatusSafe": "Safe",
    "StatusCaution": "Caution",
    "StatusAbsent": "Not Present",
    "StatusUnchecked": "Unchecked",
    "MsgInitialized": "Ready. Language: {0} (OS: {1}).",
    "ColName": "NAME",
    "ColCategory": "CATEGORY",
    "ColPackage": "PACKAGE ID",
    "ColDescription": "DESCRIPTION",
    "ColStatus": "STATUS",
    "Cat_Ads": "Ads & Suggestions",
    "Cat_AI": "AI & Copilot",
    "Cat_Appearance": "Appearance",
    "Cat_Edge": "Microsoft Edge",
    "Cat_Explorer": "File Explorer",
    "Cat_Gaming": "Gaming",
    "Cat_Performance": "Performance",
    "Cat_Privacy": "Privacy & Telemetry",
    "Cat_System": "System",
    "Cat_Taskbar": "Taskbar",
    "Cat_Updates": "Windows Update",
    "Cat_BuiltInSponsored": "Built-in & Sponsored",
    "Cat_MicrosoftApps": "Microsoft Apps",
    "Cat_BingWeb": "Bing & Web Services",
    "Cat_XboxGaming": "Xbox & Gaming",
    "Cat_UtilitiesProd": "Utilities & Productivity",
    "Cat_AI_Assistants": "AI & Assistants",
    "Cat_Browsers": "Browsers",
    "Cat_Utilities": "Utilities",
    "Cat_Development": "Development",
    "Cat_Document": "Document & PDF",
    "Cat_MultimediaTools": "Multimedia",
    "Cat_Games": "Games",
    "Cat_Communications": "Communications",
    "Cat_ProTools": "Pro Tools",
    "Cat_MicrosoftTools": "Microsoft Tools",
    "DescPreinstalledApp": "Pre-installed Windows app ({0}).",
    "HomeWelcomeTitle": "Hoe wil u hierdie rekenaar opstel?",
    "HomeWelcomeSubtitle": "Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step.",
    "PresetStandardBadge": "STANDARD",
    "PresetDevBadge": "DEVELOPER",
    "BtnHomeStepByStep": "Pasmaak stap vir stap",
    "BtnHomeQuickApply": "Pas profiel vinnig toe",
    "BtnWizardBack": "Terug",
    "BtnWizardNext": "Volgende",
    "BtnWizardHome": "Tuis",
    "LblWizardStep": "Stap {0} van {1} — {2}",
    "StepAppsTitle": "Applications & Bundles",
    "StepGpuTitle": "GPU & Core Runtimes",
    "StepCleanupTitle": "App Cleanup & AI",
    "StepTweaksTitle": "System Tweaks & DNS",
    "StepReviewTitle": "Review & Apply",
    "LblStep1Title": "Step 1: Select Applications to Install",
    "LblStep2Title": "Step 2: GPU Driver Diagnostics & Core Runtimes",
    "LblStep3Title": "Step 3: Pre-Installed App & AI Cleanup",
    "LblStep4Title": "Step 4: System Tweaks & DNS Configuration",
    "ReviewSubtitle": "Review everything queued across each step before applying changes to Windows.",
    "ReviewAppsHeader": "Applications to Install",
    "ReviewGpuHeader": "GPU Tools & Runtimes",
    "ReviewCleanupHeader": "Apps to Remove",
    "ReviewTweaksHeader": "System Tweaks & DNS",
    "OptCreateRestorePoint": "Create a System Restore Point before making changes (Recommended)",
    "OptRestartExplorer": "Restart Windows Explorer after applying system tweaks",
    "ChkQueueOneDrive": "Remove & disable Microsoft OneDrive",
    "DnsKeepCurrent": "Keep Current DNS (No Change)",
    "DnsResetDhcp": "Reset to Automatic (DHCP)",
    "BtnApplyAllSetup": "Pas toe ({0} aksies)",
    "LblQueuedCount": "{0} queued",
    "LblNoneQueued": "None selected",
    "LblAppsSummaryMixed": "{0} nuwes ({1} reeds geïnstalleer)",
    "BtnBlockWuDrivers": "Prevent Windows Update from overwriting GPU drivers",
    "ReviewResultTitleOk": "Setup Completed",
    "ReviewResultTitleWarn": "Completed With Notices",
    "ReviewResultBody": "{0} apps installed, {1} skipped, {2} failed | {3} tweaks applied, {4} packages removed",
    "ReviewOfflineNote": "No internet detected: online package downloads were skipped.",
    "StatusRecommended": "Aanbeveel",
    "BtnRestartAsAdmin": "Restart as Admin",
    "BtnSaveConfig": "Save Profile",
    "BtnLoadConfig": "Load Profile",
    "ChkDebloatInstalledOnly": "Slegs geïnstalleerdes",
    "LblDaysShort": "d",
    "BtnCopyLogs": "Copy",
    "BtnClearLogs": "Clear",
    "ReviewRebootNote": "Restart your PC to ensure all system policies and tweaks take full effect.",
    "ChkAppsHideInstalled": "Versteek geïnstalleerdes",
    "ReviewAdminWarnText": "Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation.",
    "ProgressApplyingTweaks": "Applying tweak",
    "ProgressApplyingCleanup": "Cleaning pre-installed apps...",
    "ProgressInstallingApp": "Installing {0}...",
    "MsgConfirmApply": "Pas {0} toepassings, {1} GPU-nutsgoed, {2} skoonmaakaksies en {3} stelsel-/DNS-instellings toe?",
    "MsgConfirmCloseBusy": "Setup tasks are currently running in the background. Are you sure you want to close WinForge?",
    "BtnCancelSetup": "Cancel",
    "MsgLogsCopied": "Logs copied to clipboard.",
    "ReviewCancelledNote": "Operation stopped early by user cancellation.",
    "ChkAppsSelectedOnly": "Selected only",
    "MsgStepScanningWait": "Agtergrondskandering vir hierdie stap loop nog. Wag asseblief ’n oomblik.",
    "BtnSelectVisible": "Kies sigbares",
    "TipRescan": "Skandeer huidige stelselstatus weer",
    "BtnOpenLogFile": "Maak loglêer oop",
    "Cat_DeveloperTools": "Ontwikkelaarnutsmiddels",
    "Cat_MicrosoftEcosystem": "Microsoft-ekosisteem",
    "BtnCopySummary": "Kopieer opsomming"
  }
}

'@ | ConvertFrom-Json
$sync.configs.presets = @'
{
  "EssentialFresh": {
    "Name": "Standard",
    "Description": "Essential everyday apps plus complete ad, Bing web search, AI, Edge bloat, telemetry cleanup, and comfortable Windows defaults.",
    "Apps": [
      "7zip",
      "firefox",
      "vlc",
      "notepadplus",
      "everything",
      "bitwarden",
      "powertoys",
      "sumatra"
    ],
    "Tweaks": [
      "FC_DisableFileExplorerAds",
      "FC_DisableFinishSetupAds",
      "FC_DisableLockScreenAds",
      "FC_DisableSettingsAppAds",
      "FC_DisableStartMenuAds",
      "FC_DisableTailoredExperiences",
      "FC_DisableTipsandSuggestions",
      "FC_DisableWelcomeExperienceAds",
      "FC_DisableAServiceAutostart",
      "FC_DisableClickToDo",
      "FC_DisableCopilotonTaskbar",
      "FC_DisableEdgeAFeatures",
      "FC_DisablePaintAFeatures",
      "FC_DisableRecall",
      "FC_DisableSearchBoxSuggestions",
      "FC_DisableBingSearchinStartMenu",
      "WPFTweaksWindowsAI",
      "FC_DisableEdgeBrowserSignin",
      "FC_DisableEdgeDefaultTopSites",
      "FC_DisableEdgeDefaultBrowserPrompt",
      "FC_DisableEdgeGamerMode",
      "FC_DisableEdgeHubsSidebar",
      "FC_DisableEdgemportonLaunch",
      "FC_DisableEdgeStartupBoost",
      "FC_DisableEdgeNewTabQuickLinks",
      "WPFTweaksEdgeDebloat",
      "FC_DisableLockScreenSlideshow",
      "FC_DisableNarratorOnlineServices",
      "FC_DisableOnlineSpeechRecognition",
      "FC_DisableSilentAppnstallation",
      "FC_DisableWindowsSpotlightLockScreen",
      "WPFTweaksTelemetry",
      "WPFTweaksWPBT",
      "FC_DisableNewsandnterests",
      "FC_RemoveMeetNowButton",
      "FC_DisableStartMenuPhoneCompanion",
      "FC_SetStartMenutoMorePinsLayout",
      "FC_HideSettingsHomePage",
      "FC_EnableEndTaskonTaskbar",
      "FC_ShowFileExtensions",
      "FC_OpenFileExplorerinThisPC",
      "FC_DisableGameDVR",
      "FC_DisableStickyKeysShortcut",
      "FC_ReduceMenuShowDelay",
      "FC_DisableNetworkThrottling",
      "FC_SpeedUpShutdown",
      "FC_OptimizeMultimediaCPUPriority",
      "FC_KeepUpdatePauseAvailable",
      "FC_NeverRestartWhileSignedn",
      "FC_DoNotnstallUpdatesEarly"
    ],
    "DebloatDefaultSafe": true
  },
  "DeveloperWorkstation": {
    "Name": "Developer",
    "Extends": "EssentialFresh",
    "Description": "Everything in Standard plus Python, Node.js, Git, VS Code, Terminal, PowerShell 7, Long Paths, Classic Context Menu & dev tweaks.",
    "Apps": [
      "python3",
      "nodejslts",
      "git",
      "vscode",
      "terminal",
      "powershell",
      "githubcli",
      "uv"
    ],
    "Tweaks": [
      "FC_EnableLongPaths",
      "FC_ShowHiddenFilesandFolders",
      "FC_EnableClassicContextMenus",
      "FC_EnableDarkMode",
      "FC_ShowBSODDetails",
      "FC_ShowVerboseStatusMessages",
      "FC_AlwaysShowAllTraycons"
    ],
    "DebloatDefaultSafe": true
  }
}

'@ | ConvertFrom-Json
$sync.configs.tweaks = @'
[
  {
    "Id": "FC_DisableFileExplorerAds",
    "Title": "Disable File Explorer Ads",
    "Category": "Ads",
    "Restart": "",
    "Description": "Disables sync provider notifications (OneDrive ads) in the File Explorer status bar.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "ShowSyncProviderNotifications",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableFinishSetupAds",
    "Title": "Disable Finish Setup Ads",
    "Category": "Ads",
    "Restart": "",
    "Description": "Stops Windows from showing setup prompts and ads after user profile creation.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\UserProfileEngagement",
        "Name": "ScoobeSystemSettingEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableLockScreenAds",
    "Title": "Disable Lock Screen Ads",
    "Category": "Ads",
    "Restart": "",
    "Description": "Removes Windows Spotlight ads and overlay from the lock screen.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\ContentDeliveryManager",
        "Name": "RotatingLockScreenOverlayEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\ContentDeliveryManager",
        "Name": "SubscribedContent-338387Enabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisablePersonalizedAds",
    "Title": "Disable Personalized Ads",
    "Category": "Ads",
    "Restart": "",
    "Description": "Turns off the advertising ID used for personalized ads across apps.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\AdvertisingInfo",
        "Name": "Enabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableSettingsAppAds",
    "Title": "Disable Settings App Ads",
    "Category": "Ads",
    "Restart": "",
    "Description": "Removes Microsoft account, Office, and app suggestions from the Settings app.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\ContentDeliveryManager",
        "Name": "SubscribedContent-338393Enabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\ContentDeliveryManager",
        "Name": "SubscribedContent-353694Enabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\ContentDeliveryManager",
        "Name": "SubscribedContent-353696Enabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableStartMenuAds",
    "Title": "Disable Start Menu Ads",
    "Category": "Ads",
    "Restart": "",
    "Description": "Removes app recommendations and ads from the Start menu (Windows 11).",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "Start_IrisRecommendations",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableTailoredExperiences",
    "Title": "Disable Tailored Experiences",
    "Category": "Ads",
    "Restart": "",
    "Description": "Prevents Microsoft from using diagnostic data to show personalized tips, ads, and recommendations.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Privacy",
        "Name": "TailoredExperiencesWithDiagnosticDataEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\Software\\Policies\\Microsoft\\Windows\\CloudContent",
        "Name": "DisableTailoredExperiencesWithDiagnosticData",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Windows\\CloudContent",
        "Name": "DisableTailoredExperiencesWithDiagnosticData",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableTipsandSuggestions",
    "Title": "Disable Tips and Suggestions",
    "Category": "Ads",
    "Restart": "",
    "Description": "Turns off Windows tips and suggestions that appear on the lock screen and in notifications.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\ContentDeliveryManager",
        "Name": "SubscribedContent-338389Enabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableWelcomeExperienceAds",
    "Title": "Disable Welcome Experience Ads",
    "Category": "Ads",
    "Restart": "",
    "Description": "Hides the \"What's new\" and welcome experience after Windows updates.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\ContentDeliveryManager",
        "Name": "SubscribedContent-310093Enabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableAServiceAutostart",
    "Title": "Disable AI Service Autostart",
    "Category": "AI",
    "Restart": "system",
    "Description": "Sets the Windows AI fabric service to start on demand instead of with Windows. Features that need it still start it, they just no longer hold memory from boot.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SYSTEM\\CurrentControlSet\\Services\\WSAIFabricSvc",
        "Name": "Start",
        "Type": "DWORD",
        "ApplyValue": "3",
        "DefaultValue": "2"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableChromeAFeatures",
    "Title": "Disable Chrome AI Features",
    "Category": "AI",
    "Restart": "",
    "Description": "Turns off the Gemini parts of Google Chrome through the policies Google documents, including the local model, history search and the AI entries in the address bar.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "GeminiSettings",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "GeminiSparkSettings",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "AIModeSetting",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "GenAILocalFoundationalModelSettings",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "ChromeSuggestionsSettings",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "SearchContentSharingSettings",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "SmartTabSharingSettings",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "ThirdPartyAiChatSettings",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "HelpMeWriteSettings",
        "Type": "DWORD",
        "ApplyValue": "2",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "HistorySearchSettings",
        "Type": "DWORD",
        "ApplyValue": "2",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "AutofillPredictionSettings",
        "Type": "DWORD",
        "ApplyValue": "2",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "CreateThemesSettings",
        "Type": "DWORD",
        "ApplyValue": "2",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "DevToolsGenAiSettings",
        "Type": "DWORD",
        "ApplyValue": "2",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "FindAndFillWithGeminiSettings",
        "Type": "DWORD",
        "ApplyValue": "2",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "TabCompareSettings",
        "Type": "DWORD",
        "ApplyValue": "2",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Google\\Chrome",
        "Name": "VoiceTypingSettings",
        "Type": "DWORD",
        "ApplyValue": "2",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableClickToDo",
    "Title": "Disable Click To Do",
    "Category": "AI",
    "Restart": "",
    "Description": "Turns off the Click To Do overlay, which offers AI actions on whatever is on screen when you hold the Windows key and click. Selecting and copying works as before.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Policies\\Microsoft\\Windows\\WindowsAI",
        "Name": "DisableClickToDo",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\Shell\\ClickToDo",
        "Name": "DisableClickToDo",
        "Type": "DWORD",
        "ApplyValue": "<deletevalue>",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableCopilotonTaskbar",
    "Title": "Disable Copilot on Taskbar",
    "Category": "AI",
    "Restart": "system",
    "Description": "Removes the Copilot button from the taskbar via policy.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Policies\\Microsoft\\Windows\\WindowsCopilot",
        "Name": "TurnOffWindowsCopilot",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeAFeatures",
    "Title": "Disable Edge AI Features",
    "Category": "AI",
    "Restart": "",
    "Description": "Turns off the Copilot parts of Microsoft Edge, including the page content the browser would hand to the assistant, the Copilot chat icon, AI history search and the local language model.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "CopilotPageContext",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "CopilotCDPPageContext",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "EdgeEntraCopilotPageContext",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "Microsoft365CopilotChatIconEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "EdgeHistoryAISearchEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "ComposeInlineEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "NewTabPageBingChatEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "GenAILocalFoundationalModelSettings",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableNotepadAFeatures",
    "Title": "Disable Notepad AI Features",
    "Category": "AI",
    "Restart": "",
    "Description": "Removes the Copilot entries from Notepad, so Rewrite and Summarize no longer send text away.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\WindowsNotepad",
        "Name": "DisableAIFeatures",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisablePaintAFeatures",
    "Title": "Disable Paint AI Features",
    "Category": "AI",
    "Restart": "",
    "Description": "Removes Cocreator, Image Creator, Generative Fill, Generative Erase and Remove Background from Paint. Everything else in Paint stays as it is.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\Paint",
        "Name": "DisableCocreator",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\Paint",
        "Name": "DisableImageCreator",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\Paint",
        "Name": "DisableGenerativeFill",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\Paint",
        "Name": "DisableGenerativeErase",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\Paint",
        "Name": "DisableRemoveBackground",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableRecall",
    "Title": "Disable Recall",
    "Category": "AI",
    "Restart": "system",
    "Description": "Keeps Recall off on a Copilot+ PC. Recall takes a picture of the screen every few seconds and makes it searchable. This blocks both turning it on and the analysis behind it.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\WindowsAI",
        "Name": "AllowRecallEnablement",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\WindowsAI",
        "Name": "DisableAIDataAnalysis",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableSearchBoxSuggestions",
    "Title": "Disable Search Box Suggestions",
    "Category": "AI",
    "Restart": "",
    "Description": "Turns off web-based suggestions in the Start menu search box for privacy.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Policies\\Microsoft\\Windows\\Explorer",
        "Name": "DisableSearchBoxSuggestions",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeBrowserSignin",
    "Title": "Disable Edge Browser Sign-in",
    "Category": "Edge",
    "Restart": "",
    "Description": "Prevents Microsoft Edge from prompting users to sign in with a Microsoft account.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "BrowserSignin",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeDefaultTopSites",
    "Title": "Disable Edge Default Top Sites",
    "Category": "Edge",
    "Restart": "",
    "Description": "Hides default top site shortcuts (e.g. MSN, Office) on the Edge new tab page.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "NewTabPageHideDefaultTopSites",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeDefaultBrowserPrompt",
    "Title": "Disable Edge Default Browser Prompt",
    "Category": "Edge",
    "Restart": "",
    "Description": "Stops Edge from prompting users to set it as the default browser.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "DefaultBrowserSettingEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeCollections",
    "Title": "Disable Edge Collections",
    "Category": "Edge",
    "Restart": "",
    "Description": "Disables the Collections feature in Microsoft Edge.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "EdgeCollectionsEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeShoppingAssistant",
    "Title": "Disable Edge Shopping Assistant",
    "Category": "Edge",
    "Restart": "",
    "Description": "Turns off the price comparison and shopping assistant sidebar in Edge.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "EdgeShoppingAssistantEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeFirstRunExperience",
    "Title": "Disable Edge First Run Experience",
    "Category": "Edge",
    "Restart": "",
    "Description": "Skips the welcome/first-run page that appears after a fresh Edge install or update.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "HideFirstRunExperience",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeGamerMode",
    "Title": "Disable Edge Gamer Mode",
    "Category": "Edge",
    "Restart": "",
    "Description": "Disables the Gamer Mode feature in Microsoft Edge.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "GamerModeEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeHubsSidebar",
    "Title": "Disable Edge Hubs Sidebar",
    "Category": "Edge",
    "Restart": "",
    "Description": "Removes the Hubs sidebar (Discover, Tools, etc.) from Microsoft Edge.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "HubsSidebarEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgemportonLaunch",
    "Title": "Disable Edge Import on Launch",
    "Category": "Edge",
    "Restart": "",
    "Description": "Prevents Edge from showing the import data dialog on each launch.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "ImportOnEachLaunch",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeStartupBoost",
    "Title": "Disable Edge Startup Boost",
    "Category": "Edge",
    "Restart": "",
    "Description": "Turns off Edge Startup Boost which keeps Edge running in the background after closing.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "StartupBoostEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeNewTabQuickLinks",
    "Title": "Disable Edge New Tab Quick Links",
    "Category": "Edge",
    "Restart": "",
    "Description": "Hides quick link shortcuts on the Edge new tab page.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "NewTabPageQuickLinksEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEdgeUserFeedback",
    "Title": "Disable Edge User Feedback",
    "Category": "Edge",
    "Restart": "",
    "Description": "Prevents users from submitting feedback to Microsoft from Edge.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Edge",
        "Name": "UserFeedbackAllowed",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_HideDriveLetters",
    "Title": "Hide Drive Letters",
    "Category": "Explorer",
    "Restart": "explorer",
    "Description": "Shows drive names without the letter in front, so This PC reads Windows instead of Windows (C:). The letters keep working everywhere you type a path.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer",
        "Name": "ShowDriveLettersFirst",
        "Type": "DWORD",
        "ApplyValue": "2",
        "DefaultValue": "0"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_HideDuplicateRemovableDrives",
    "Title": "Hide Duplicate Removable Drives",
    "Category": "Explorer",
    "Restart": "explorer",
    "Description": "Removes the second entry a USB stick gets in the navigation pane, where it already stands under This PC.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Desktop\\NameSpace\\DelegateFolders\\{F5FB2C77-0E2F-4A16-A381-3E560C68BC83}",
        "Name": "(Default)",
        "Type": "String",
        "ApplyValue": "<delete>",
        "DefaultValue": "Removable Drives"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_HideGalleryfromNavigationPane",
    "Title": "Hide Gallery from Navigation Pane",
    "Category": "Explorer",
    "Restart": "explorer",
    "Description": "Takes the Gallery entry out of the navigation pane. Your photos stay where they are.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Classes\\CLSID\\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}",
        "Name": "System.IsPinnedToNameSpaceTree",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_HideHomefromNavigationPane",
    "Title": "Hide Home from Navigation Pane",
    "Category": "Explorer",
    "Restart": "explorer",
    "Description": "Takes the Home entry out of the navigation pane, the one that lists recent and recommended files.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Classes\\CLSID\\{f874310e-b6b7-47dc-bc84-b9e6b38f5903}",
        "Name": "System.IsPinnedToNameSpaceTree",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_HideOneDrivefromNavigationPane",
    "Title": "Hide OneDrive from Navigation Pane",
    "Category": "Explorer",
    "Restart": "explorer",
    "Description": "Takes the OneDrive entry out of the navigation pane. Nothing is unlinked and nothing is deleted, the folder is only no longer pinned there.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Classes\\CLSID\\{018D5C66-4533-4307-9B53-224DE2ED1FE6}",
        "Name": "System.IsPinnedToNameSpaceTree",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_OpenFileExplorerinThisPC",
    "Title": "Open File Explorer in This PC",
    "Category": "Explorer",
    "Restart": "explorer",
    "Description": "Opens File Explorer on This PC instead of Home, so the drives are the first thing you see.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "LaunchTo",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "2"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_RemoveGiveAccessTofromContextMenu",
    "Title": "Remove Give Access To from Context Menu",
    "Category": "Explorer",
    "Restart": "explorer",
    "Description": "Removes the sharing submenu from the right click menu of files, folders and drives. Sharing itself keeps working through the Properties dialog.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCR:\\*\\shellex\\ContextMenuHandlers\\Sharing",
        "Name": "(Default)",
        "Type": "String",
        "ApplyValue": "<delete>",
        "DefaultValue": "{f81e9010-6ea4-11ce-a7ff-00aa003ca9f6}"
      },
      {
        "Path": "HKCR:\\Directory\\shellex\\ContextMenuHandlers\\Sharing",
        "Name": "(Default)",
        "Type": "String",
        "ApplyValue": "<delete>",
        "DefaultValue": "{f81e9010-6ea4-11ce-a7ff-00aa003ca9f6}"
      },
      {
        "Path": "HKCR:\\Directory\\Background\\shellex\\ContextMenuHandlers\\Sharing",
        "Name": "(Default)",
        "Type": "String",
        "ApplyValue": "<delete>",
        "DefaultValue": "{f81e9010-6ea4-11ce-a7ff-00aa003ca9f6}"
      },
      {
        "Path": "HKCR:\\Drive\\shellex\\ContextMenuHandlers\\Sharing",
        "Name": "(Default)",
        "Type": "String",
        "ApplyValue": "<delete>",
        "DefaultValue": "{f81e9010-6ea4-11ce-a7ff-00aa003ca9f6}"
      },
      {
        "Path": "HKCR:\\LibraryFolder\\background\\shellex\\ContextMenuHandlers\\Sharing",
        "Name": "(Default)",
        "Type": "String",
        "ApplyValue": "<delete>",
        "DefaultValue": "{f81e9010-6ea4-11ce-a7ff-00aa003ca9f6}"
      },
      {
        "Path": "HKCR:\\UserLibraryFolder\\shellex\\ContextMenuHandlers\\Sharing",
        "Name": "(Default)",
        "Type": "String",
        "ApplyValue": "<delete>",
        "DefaultValue": "{f81e9010-6ea4-11ce-a7ff-00aa003ca9f6}"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_RemovencludeinLibraryfromContextMenu",
    "Title": "Remove Include in Library from Context Menu",
    "Category": "Explorer",
    "Restart": "explorer",
    "Description": "Removes the library entry from the right click menu of folders. The libraries themselves stay.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCR:\\Folder\\ShellEx\\ContextMenuHandlers\\Library Location",
        "Name": "(Default)",
        "Type": "String",
        "ApplyValue": "<delete>",
        "DefaultValue": "{3dad6c5d-2167-4cae-9914-f99e41c12cfa}"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_ShowFileExtensions",
    "Title": "Show File Extensions",
    "Category": "Explorer",
    "Restart": "explorer",
    "Description": "Shows the file type at the end of every name, which is how you see that an invoice.pdf.exe is a program.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "HideFileExt",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_ShowHiddenFilesandFolders",
    "Title": "Show Hidden Files and Folders",
    "Category": "Explorer",
    "Restart": "explorer",
    "Description": "Shows files and folders Windows keeps out of sight. System files stay hidden, those have a switch of their own.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "Hidden",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "2"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableGameBar",
    "Title": "Disable Game Bar",
    "Category": "Gaming",
    "Restart": "",
    "Description": "Stops the Game Bar overlay from opening on Win+G and from greeting you when a game starts. Game Mode itself is untouched.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\GameBar",
        "Name": "UseNexusForGameBarEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\GameBar",
        "Name": "ShowStartupPanel",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableGameDVR",
    "Title": "Disable Game DVR",
    "Category": "Gaming",
    "Restart": "",
    "Description": "Disables Xbox Game DVR background recording which can reduce gaming performance and CPU usage.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\System\\GameConfigStore",
        "Name": "GameDVR_Enabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\System\\GameConfigStore",
        "Name": "GameDVR_FSEBehaviorMode",
        "Type": "DWORD",
        "ApplyValue": "2",
        "DefaultValue": "0"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\GameDVR",
        "Name": "AllowGameDVR",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\GameDVR",
        "Name": "AppCaptureEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisablePowerThrottling",
    "Title": "Disable Power Throttling",
    "Category": "Gaming",
    "Restart": "",
    "Description": "Disables Power Throttling so the CPU runs at full speed for all processes, improving performance.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Power\\PowerThrottling",
        "Name": "PowerThrottlingOff",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "0"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_OptimizeVisualEffectsforPerformance",
    "Title": "Optimize Visual Effects for Performance",
    "Category": "Gaming",
    "Restart": "system",
    "Description": "Switches off the window, taskbar and peek animations and the window contents while dragging. The Performance Options dialog then shows Custom, because that is what it is.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\VisualEffects",
        "Name": "VisualFXSetting",
        "Type": "DWORD",
        "ApplyValue": "3",
        "DefaultValue": "0"
      },
      {
        "Path": "HKCU:\\Control Panel\\Desktop\\WindowMetrics",
        "Name": "MinAnimate",
        "Type": "String",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "TaskbarAnimations",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\DWM",
        "Name": "EnableAeroPeek",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\Control Panel\\Desktop",
        "Name": "DragFullWindows",
        "Type": "String",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableActivityHistory",
    "Title": "Disable Activity History",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Stops Windows from recording activities (apps opened, files used) for the Timeline feature.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\System",
        "Name": "PublishUserActivities",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableAppLaunchTracking",
    "Title": "Disable App Launch Tracking",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Prevents Windows from tracking which apps you launch for personalized Start menu suggestions.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "Start_TrackProgs",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_ReduceDiagnosticData",
    "Title": "Reduce Diagnostic Data",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Limits Windows diagnostic and telemetry data sent to Microsoft to the minimum allowed level.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\SOFTWARE\\Policies\\Microsoft\\Windows\\DataCollection",
        "Name": "AllowTelemetry",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\DataCollection",
        "Name": "AllowTelemetry",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\DataCollection",
        "Name": "AllowTelemetry",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableFindMyDevice",
    "Title": "Disable Find My Device",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Stops Windows from reporting this device's location so it can be found from a Microsoft account. You lose that way of locating a stolen laptop.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\FindMyDevice",
        "Name": "AllowFindMyDevice",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableLocationTracking",
    "Title": "Disable Location Tracking",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Disables the Windows location service for all apps on the device.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\LocationAndSensors",
        "Name": "LocationEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableLockScreenSlideshow",
    "Title": "Disable Lock Screen Slideshow",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Disables the lock screen slideshow that can use personal photos.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\ContentDeliveryManager",
        "Name": "SlideshowEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableNarratorOnlineServices",
    "Title": "Disable Narrator Online Services",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Prevents Windows Narrator from sending data to Microsoft online services.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Narrator\\NoRoam",
        "Name": "OnlineServicesEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableNotificationBanners",
    "Title": "Disable Notification Banners",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Silences the pop-up banners from apps and from Windows itself. The notification centre still collects them, so nothing is lost, it just stops interrupting.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\PushNotifications",
        "Name": "ToastEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableOnlineSpeechRecognition",
    "Title": "Disable Online Speech Recognition",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Turns off cloud-based speech recognition and input personalization.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Speech_OneCore\\Settings\\OnlineSpeechPrivacy",
        "Name": "HasAccepted",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\SOFTWARE\\Policies\\Microsoft\\InputPersonalization",
        "Name": "AllowInputPersonalization",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\InputPersonalization",
        "Name": "AllowInputPersonalization",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableSilentAppnstallation",
    "Title": "Disable Silent App Installation",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Stops Windows from silently installing suggested apps in the background.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\ContentDeliveryManager",
        "Name": "SilentInstalledAppsEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableWindowsSpotlightLockScreen",
    "Title": "Disable Windows Spotlight Lock Screen",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Turns off Windows Spotlight which shows Microsoft-curated images and tips on the lock screen.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\ContentDeliveryManager",
        "Name": "RotatingLockScreenEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_ShowBSODDetails",
    "Title": "Show BSOD Details",
    "Category": "System",
    "Restart": "",
    "Description": "Displays technical details (stop code, parameters) on Blue Screen of Death instead of the smiley face.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\System\\CurrentControlSet\\Control\\CrashControl",
        "Name": "DisplayParameters",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "0"
      },
      {
        "Path": "HKLM:\\System\\CurrentControlSet\\Control\\CrashControl",
        "Name": "DisableEmoticon",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "0"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_EnableLongPaths",
    "Title": "Enable Long Paths",
    "Category": "System",
    "Restart": "system",
    "Description": "Lifts the 260 character path limit for programs whose manifest declares long path support. Programs read the value once at start, so only a restart makes it apply everywhere.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SYSTEM\\CurrentControlSet\\Control\\FileSystem",
        "Name": "LongPathsEnabled",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableHibernation",
    "Title": "Disable Hibernation",
    "Category": "System",
    "Restart": "system",
    "Description": "Disables hibernation, which drops hiberfil.sys and frees as much disk space as you have RAM. Fast Startup uses the same file and is switched off along with it, so the next boot is a full one.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Power",
        "Name": "HibernateEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Explorer\\FlyoutMenuSettings",
        "Name": "ShowHibernateOption",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Session Manager\\Power",
        "Name": "HiberbootEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_ReduceMenuShowDelay",
    "Title": "Reduce Menu Show Delay",
    "Category": "System",
    "Restart": "",
    "Description": "Sets the submenu hover delay to 10ms. Windows default is 400ms. If your current value is already below 10ms, applying this will increase it.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Control Panel\\Desktop",
        "Name": "MenuShowDelay",
        "Type": "String",
        "ApplyValue": "10",
        "DefaultValue": "400"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableNetworkThrottling",
    "Title": "Disable Network Throttling",
    "Category": "System",
    "Restart": "",
    "Description": "Removes the Windows multimedia networking throttle that can limit network throughput for background tasks.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile",
        "Name": "NetworkThrottlingIndex",
        "Type": "DWORD",
        "ApplyValue": "4294967295",
        "DefaultValue": "10"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_SpeedUpShutdown",
    "Title": "Speed Up Shutdown",
    "Category": "System",
    "Restart": "",
    "Description": "Reduces the time Windows waits for services to stop on shutdown from 5000ms to 1000ms.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SYSTEM\\CurrentControlSet\\Control",
        "Name": "WaitToKillServiceTimeout",
        "Type": "String",
        "ApplyValue": "1000",
        "DefaultValue": "5000"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_OptimizeMultimediaCPUPriority",
    "Title": "Optimize Multimedia CPU Priority",
    "Category": "System",
    "Restart": "",
    "Description": "Reserves 10% of CPU time for background tasks instead of the Windows default of 20%, giving more headroom to games and multimedia. If your current value is already below 10, applying this will reduce priority.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile",
        "Name": "SystemResponsiveness",
        "Type": "DWORD",
        "ApplyValue": "10",
        "DefaultValue": "20"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_ShowVerboseStatusMessages",
    "Title": "Show Verbose Status Messages",
    "Category": "System",
    "Restart": "system",
    "Description": "Shows detailed startup and shutdown status messages instead of the generic \"Please wait...\" screen.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\System",
        "Name": "VerboseStatus",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableAutomaticDeviceEncryption",
    "Title": "Disable Automatic Device Encryption",
    "Category": "System",
    "Restart": "",
    "Description": "Stops Windows from switching on device encryption by itself during setup or the first sign-in with a Microsoft account. A drive that is already encrypted stays that way, so decrypt it yourself if that is what you want.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SYSTEM\\CurrentControlSet\\Control\\BitLocker",
        "Name": "PreventDeviceEncryption",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableEnhancePointerPrecision",
    "Title": "Disable Enhance Pointer Precision",
    "Category": "System",
    "Restart": "system",
    "Description": "Turns off mouse acceleration, so the same hand movement always covers the same distance on screen. The three values belong together and Windows reads them when you sign in.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Control Panel\\Mouse",
        "Name": "MouseSpeed",
        "Type": "String",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\Control Panel\\Mouse",
        "Name": "MouseThreshold1",
        "Type": "String",
        "ApplyValue": "0",
        "DefaultValue": "6"
      },
      {
        "Path": "HKCU:\\Control Panel\\Mouse",
        "Name": "MouseThreshold2",
        "Type": "String",
        "ApplyValue": "0",
        "DefaultValue": "10"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableStickyKeysShortcut",
    "Title": "Disable Sticky Keys Shortcut",
    "Category": "System",
    "Restart": "system",
    "Description": "Stops five presses of Shift from offering Sticky Keys, the prompt that interrupts games and typing. Sticky Keys itself stays available in the accessibility settings.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Control Panel\\Accessibility\\StickyKeys",
        "Name": "Flags",
        "Type": "String",
        "ApplyValue": "506",
        "DefaultValue": "510"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableStorageSense",
    "Title": "Disable Storage Sense",
    "Category": "System",
    "Restart": "",
    "Description": "Stops Storage Sense from emptying the recycle bin and the Downloads folder on its own schedule. This is written as a policy, so the switch in Settings is greyed out afterwards.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\StorageSense",
        "Name": "AllowStorageSenseGlobal",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_AlignTaskbarLeft",
    "Title": "Align Taskbar Left",
    "Category": "Taskbar",
    "Restart": "explorer",
    "Description": "Moves the taskbar icons back to the left edge, where they stood up to Windows 10. The default profile carries no value for this, so resetting removes it and leaves the decision to Windows.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "TaskbarAl",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_AlwaysShowAllTraycons",
    "Title": "Always Show All Tray Icons",
    "Category": "Taskbar",
    "Restart": "",
    "Description": "Shows all notification area icons instead of hiding them behind the ^ arrow. (Windows 10 only)",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer",
        "Name": "EnableAutoTray",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableNewsandnterests",
    "Title": "Disable News and Interests",
    "Category": "Taskbar",
    "Restart": "",
    "Description": "Removes the weather/news widget from the Windows 10 taskbar. (Windows 10 only)",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Policies\\Microsoft\\Windows\\Windows Feeds",
        "Name": "EnableFeeds",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\Software\\Policies\\Microsoft\\Windows\\Windows Feeds",
        "Name": "EnableFeeds",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_RemoveMeetNowButton",
    "Title": "Remove Meet Now Button",
    "Category": "Taskbar",
    "Restart": "",
    "Description": "Hides the Meet Now (video call) button from the system tray. (Windows 10 only)",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Policies\\Microsoft\\Windows\\Explorer",
        "Name": "HideSCAMeetNow",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_HideSearchfromTaskbar",
    "Title": "Hide Search from Taskbar",
    "Category": "Taskbar",
    "Restart": "",
    "Description": "Removes the search from the taskbar completely, field and icon alike. Search still opens from the Start menu or with Win+S.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Search",
        "Name": "SearchboxTaskbarMode",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "2"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_ShowSearchconOnly",
    "Title": "Show Search Icon Only",
    "Category": "Taskbar",
    "Restart": "",
    "Description": "Shrinks the search field to a single icon, which gives the taskbar back the width without hiding search entirely.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Search",
        "Name": "SearchboxTaskbarMode",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "2"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_HideTaskViewButton",
    "Title": "Hide Task View Button",
    "Category": "Taskbar",
    "Restart": "",
    "Description": "Removes the Task View button from the taskbar.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "ShowTaskViewButton",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_EnableEndTaskonTaskbar",
    "Title": "Enable End Task on Taskbar",
    "Category": "Taskbar",
    "Restart": "",
    "Description": "Adds an \"End Task\" option to the taskbar right-click menu for quick process termination. (Windows 11 only)",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced\\TaskbarDeveloperSettings",
        "Name": "TaskbarEndTask",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "0"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_UseSmallTaskbarcons",
    "Title": "Use Small Taskbar Icons",
    "Category": "Taskbar",
    "Restart": "",
    "Description": "Reduces taskbar icon size for a more compact taskbar. (Windows 10 only)",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "TaskbarSmallIcons",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "0"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_ReturntoLastActiveWindowonClick",
    "Title": "Return to Last Active Window on Click",
    "Category": "Taskbar",
    "Restart": "explorer",
    "Description": "Clicking a grouped taskbar button brings back the window you used last instead of opening the thumbnail row. Hovering still shows all windows of the group.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "LastActiveClick",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableBingSearchinStartMenu",
    "Title": "Disable Bing Search in Start Menu",
    "Category": "Appearance",
    "Restart": "",
    "Description": "Stops the Start menu from sending typed search queries to Bing/the web.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Search",
        "Name": "BingSearchEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_EnableDarkMode",
    "Title": "Enable Dark Mode",
    "Category": "Appearance",
    "Restart": "",
    "Description": "Switches Windows and its apps to the dark colour scheme. The shipped default theme sets both to light, which is what resetting puts back.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        "Name": "AppsUseLightTheme",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        "Name": "SystemUsesLightTheme",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_EnableClassicContextMenus",
    "Title": "Enable Classic Context Menus",
    "Category": "Appearance",
    "Restart": "explorer",
    "Description": "Restores the full Windows 10-style right-click context menu in Windows 11. (Windows 11 only)",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\SOFTWARE\\CLASSES\\CLSID\\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\\InprocServer32",
        "Name": "(Default)",
        "Type": "String",
        "ApplyValue": "",
        "DefaultValue": "<delete>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableLockScreen",
    "Title": "Disable Lock Screen",
    "Category": "Appearance",
    "Restart": "",
    "Description": "Skips the lock screen and goes directly to the sign-in screen on wake.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\Personalization",
        "Name": "NoLockScreen",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_ShowMostUsedAppsinStartMenu",
    "Title": "Show Most Used Apps in Start Menu",
    "Category": "Appearance",
    "Restart": "",
    "Description": "Forces the Most Used list in the Start menu to stay visible. The policy takes 1 for show and 2 for hide; without it the switch in Settings decides.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\Explorer",
        "Name": "ShowOrHideMostUsedApps",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableSnapLayoutsWhenDragging",
    "Title": "Disable Snap Layouts When Dragging",
    "Category": "Appearance",
    "Restart": "",
    "Description": "Stops the layout bar from dropping down when you drag a window to the top edge of the screen. Dragging into a corner still snaps.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "EnableSnapBar",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableSnapSuggestions",
    "Title": "Disable Snap Suggestions",
    "Category": "Appearance",
    "Restart": "",
    "Description": "After snapping a window, Windows offers the remaining windows for the free half of the screen. This turns that offer off. The layouts on the maximize button are a separate setting.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "SnapAssist",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableSnapAssistFlyout",
    "Title": "Disable Snap Assist Flyout",
    "Category": "Appearance",
    "Restart": "",
    "Description": "Disables the snap layout flyout that appears when hovering over the maximize button.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "EnableSnapAssistFlyout",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_HideEdgeTabsinAltTab",
    "Title": "Hide Edge Tabs in Alt Tab",
    "Category": "Appearance",
    "Restart": "",
    "Description": "Keeps Alt Tab to open windows and leaves the browser tabs out of it, so the switcher no longer fills up with pages.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Policies\\Microsoft\\Windows\\Explorer",
        "Name": "MultiTaskingAltTabFilter",
        "Type": "DWORD",
        "ApplyValue": "4",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableTransparencyEffects",
    "Title": "Disable Transparency Effects",
    "Category": "Appearance",
    "Restart": "",
    "Description": "Turns off the translucent taskbar, Start menu and window backgrounds. The surfaces become solid, which costs the composer less work on weak graphics.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        "Name": "EnableTransparency",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_HideSettingsHomePage",
    "Title": "Hide Settings Home Page",
    "Category": "Appearance",
    "Restart": "",
    "Description": "Removes the Home page from the Settings app, so it opens on System and shows no recommendation cards. This value is a list of pages, and applying it replaces whatever the list held before.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\Explorer",
        "Name": "SettingsPageVisibility",
        "Type": "String",
        "ApplyValue": "hide:home",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_SetStartMenutoMorePinsLayout",
    "Title": "Set Start Menu to More Pins Layout",
    "Category": "Appearance",
    "Restart": "",
    "Description": "Sets the Windows 11 Start menu to show more pinned apps and fewer recommendations.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "Start_Layout",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "0"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DisableStartMenuPhoneCompanion",
    "Title": "Disable Start Menu Phone Companion",
    "Category": "Appearance",
    "Restart": "explorer",
    "Description": "Hides the phone companion panel that Windows 11 opens on the right side of the Start menu. Same result as the toggle under Settings > Personalization > Start > Companions.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Start",
        "Name": "RightCompanionToggledOpen",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Start\\Companions\\Microsoft.YourPhone_8wekyb3d8bbwe",
        "Name": "IsEnabled",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_KeepUpdatePauseAvailable",
    "Title": "Keep Update Pause Available",
    "Category": "Updates",
    "Restart": "",
    "Description": "Raises the pause limit so Settings offers the long \"pause updates\" periods instead of only one week.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\WindowsUpdate\\UX\\Settings",
        "Name": "FlightSettingsMaxPauseDays",
        "Type": "DWORD",
        "ApplyValue": "36500",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\WindowsUpdate",
        "Name": "SetDisablePauseUXAccess",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_NeverRestartWhileSignedn",
    "Title": "Never Restart While Signed In",
    "Category": "Updates",
    "Restart": "",
    "Description": "Stops Windows from rebooting on its own to finish an update while someone is still signed in.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\WindowsUpdate\\AU",
        "Name": "NoAutoRebootWithLoggedOnUsers",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DownloadUpdatesButAskBeforenstalling",
    "Title": "Download Updates But Ask Before Installing",
    "Category": "Updates",
    "Restart": "",
    "Description": "Keeps downloading updates but waits for your click to install them, instead of installing on its own schedule.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\WindowsUpdate\\AU",
        "Name": "AUOptions",
        "Type": "DWORD",
        "ApplyValue": "3",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DoNotncludeDriversinUpdates",
    "Title": "Do Not Include Drivers in Updates",
    "Category": "Updates",
    "Restart": "",
    "Description": "Leaves driver updates out of Windows Update, so a working driver is not replaced behind your back.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\WindowsUpdate",
        "Name": "ExcludeWUDriversInQualityUpdate",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DoNotRestartDevicesAutomatically",
    "Title": "Do Not Restart Devices Automatically",
    "Category": "Updates",
    "Restart": "",
    "Description": "Blocks the automatic restart that Windows schedules after an update outside active hours.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\WindowsUpdate\\AU",
        "Name": "AlwaysAutoRebootAtScheduledTime",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DoNotnstallUpdatesEarly",
    "Title": "Do Not Install Updates Early",
    "Category": "Updates",
    "Restart": "",
    "Description": "Turns off \"get the latest updates as soon as they are available\", so this pc waits for the regular rollout instead of taking the first wave.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\WindowsUpdate\\UX\\Settings",
        "Name": "IsContinuousInnovationOptedIn",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DownloadUpdatesOnlyFromMicrosoft",
    "Title": "Download Updates Only From Microsoft",
    "Category": "Updates",
    "Restart": "",
    "Description": "Switches Delivery Optimization to Microsoft servers only, so this pc neither pulls update parts from nor serves them to other machines.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\DeliveryOptimization",
        "Name": "DODownloadMode",
        "Type": "DWORD",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "FC_DoNotDownloadDeviceconsandnfo",
    "Title": "Do Not Download Device Icons and Info",
    "Category": "Updates",
    "Restart": "",
    "Description": "Stops Windows from fetching icons, names and app suggestions for newly connected hardware. Devices still work, they just show a generic icon.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Device Metadata",
        "Name": "PreventDeviceMetadataFromNetwork",
        "Type": "DWORD",
        "ApplyValue": "1",
        "DefaultValue": "0"
      }
    ],
    "ApplyScript": [],
    "UndoScript": []
  },
  {
    "Id": "WPFTweaksHiber",
    "Title": "Hibernation - Disable",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Hibernation is really meant for laptops as it saves what's in memory before turning the PC off. It really should never be used.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\System\\CurrentControlSet\\Control\\Session Manager\\Power",
        "Name": "HibernateEnabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "1"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Explorer\\FlyoutMenuSettings",
        "Name": "ShowHibernateOption",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": "powercfg.exe /hibernate off",
    "UndoScript": "powercfg.exe /hibernate on"
  },
  {
    "Id": "WPFTweaksEdgeDebloat",
    "Title": "Microsoft Edge - Debloat",
    "Category": "System",
    "Restart": "",
    "Description": "Disables various telemetry options, popups, and other annoyances in Edge.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\EdgeUpdate",
        "Name": "CreateDesktopShortcutDefault",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "PersonalizationReportingEnabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge\\ExtensionInstallBlocklist",
        "Name": "1",
        "Type": "String",
        "ApplyValue": "ofefcgjbeghpigppfmkologfjadafddi",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "ShowRecommendationsEnabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "HideFirstRunExperience",
        "Type": "DWord",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "UserFeedbackAllowed",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "ConfigureDoNotTrack",
        "Type": "DWord",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "AlternateErrorPagesEnabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "EdgeCollectionsEnabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "EdgeShoppingAssistantEnabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "MicrosoftEdgeInsiderPromotionEnabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "ShowMicrosoftRewards",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "WebWidgetAllowed",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "DiagnosticData",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "EdgeAssetDeliveryServiceEnabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "WalletDonationEnabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Edge",
        "Name": "DefaultBrowserSettingsCampaignEnabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": {},
    "UndoScript": {}
  },
  {
    "Id": "WPFTweaksTelemetry",
    "Title": "Telemetry - Disable",
    "Category": "Privacy",
    "Restart": "",
    "Description": "Disables Microsoft Telemetry.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\AdvertisingInfo",
        "Name": "Enabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Privacy",
        "Name": "TailoredExperiencesWithDiagnosticDataEnabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Speech_OneCore\\Settings\\OnlineSpeechPrivacy",
        "Name": "HasAccepted",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Input\\TIPC",
        "Name": "Enabled",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\InputPersonalization",
        "Name": "RestrictImplicitInkCollection",
        "Type": "DWord",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\InputPersonalization",
        "Name": "RestrictImplicitTextCollection",
        "Type": "DWord",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\InputPersonalization\\TrainedDataStore",
        "Name": "HarvestContacts",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Personalization\\Settings",
        "Name": "AcceptedPrivacyPolicy",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\DataCollection",
        "Name": "AllowTelemetry",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced",
        "Name": "Start_TrackProgs",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\System",
        "Name": "PublishUserActivities",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Siuf\\Rules",
        "Name": "NumberOfSIUFInPeriod",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKCU:\\Software\\Microsoft\\Siuf\\Rules",
        "Name": "PeriodInNanoSeconds",
        "Type": "QWord",
        "ApplyValue": "<RemoveEntry>",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": "\r\n      # Disable Defender Auto Sample Submission\r\n      try {\r\n          Set-MpPreference -SubmitSamplesConsent 2 -ErrorAction Stop\r\n      } catch {\r\n          # Skip Defender error 0x800106ba when its service is unavailable; other errors must fail.\r\n          if ($_.Exception.Message -notmatch '\\b0x800106ba\\b' -and $_.Exception.HResult -ne 0x800106BA) {\r\n              throw\r\n          }\r\n          Write-Warning 'Defender sample submission preference could not be changed; Defender may be unavailable or disabled.'\r\n          Write-WinForgeLog -Level 'WARN' -Component 'Script' -Message 'Defender sample submission preference could not be changed; Defender may be unavailable or disabled.'\r\n      }\r\n\r\n      # Disable PowerShell 7 telemetry\r\n      [Environment]::SetEnvironmentVariable('POWERSHELL_TELEMETRY_OPTOUT', '1', 'Machine')\r\n      ",
    "UndoScript": "\r\n      # Enable Defender Auto Sample Submission\r\n      try {\r\n          Set-MpPreference -SubmitSamplesConsent 1 -ErrorAction Stop\r\n      } catch {\r\n          # Skip Defender error 0x800106ba when its service is unavailable; other errors must fail.\r\n          if ($_.Exception.Message -notmatch '\\b0x800106ba\\b' -and $_.Exception.HResult -ne 0x800106BA) {\r\n              throw\r\n          }\r\n          Write-Warning 'Defender sample submission preference could not be restored; Defender may be unavailable or disabled.'\r\n          Write-WinForgeLog -Level 'WARN' -Component 'Script' -Message 'Defender sample submission preference could not be restored; Defender may be unavailable or disabled.'\r\n      }\r\n\r\n      # Enable PowerShell 7 telemetry\r\n      [Environment]::SetEnvironmentVariable('POWERSHELL_TELEMETRY_OPTOUT', '', 'Machine')\r\n      "
  },
  {
    "Id": "WPFTweaksUTC",
    "Title": "Date & Time - Set Time to UTC",
    "Category": "System",
    "Restart": "",
    "Description": "Essential for computers that are dual booting. Fixes the time sync with Linux systems.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SYSTEM\\CurrentControlSet\\Control\\TimeZoneInformation",
        "Name": "RealTimeIsUniversal",
        "Type": "QWord",
        "ApplyValue": "1",
        "DefaultValue": "0"
      }
    ],
    "ApplyScript": {},
    "UndoScript": {}
  },
  {
    "Id": "WPFTweaksStorage",
    "Title": "Storage Sense - Disable",
    "Category": "System",
    "Restart": "",
    "Description": "Storage Sense deletes temp files automatically.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\StorageSense\\Parameters\\StoragePolicy",
        "Name": "01",
        "Type": "DWord",
        "ApplyValue": "0",
        "DefaultValue": "1"
      }
    ],
    "ApplyScript": {},
    "UndoScript": {}
  },
  {
    "Id": "WPFTweaksWindowsAI",
    "Title": "Windows AI - Disable And Remove",
    "Category": "System",
    "Restart": "",
    "Description": "Removes and disables all AI features/packages",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\Explorer",
        "Name": "SettingsPageVisibility",
        "Type": "String",
        "ApplyValue": "hide:aicomponents",
        "DefaultValue": "<deletevalue>"
      },
      {
        "Path": "HKLM:\\SOFTWARE\\Policies\\WindowsNotepad",
        "Name": "DisableAIFeatures",
        "Type": "DWord",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": [
      "$pkg = Get-AppxPackage MicrosoftWindows.Client.CoreAI -ErrorAction SilentlyContinue\r\nif ($pkg) {\r\n    $sid = (Get-LocalUser $env:USERNAME -ErrorAction SilentlyContinue).SID.Value\r\n    if ($sid) { New-Item \"HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Appx\\AppxAllUserStore\\EndOfLife\\$sid\\$($pkg.PackageFullName)\" -Force | Out-Null }\r\n    Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction SilentlyContinue\r\n}\r\nGet-AppxPackage -AllUsers '*Copilot*' -ErrorAction SilentlyContinue | Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue\r\nif (Get-Service -Name WSAIFabricSvc -ErrorAction SilentlyContinue) { Set-Service -Name WSAIFabricSvc -StartupType Disabled -ErrorAction SilentlyContinue }\r\n$recall = Get-WindowsOptionalFeature -Online -FeatureName Recall -ErrorAction SilentlyContinue\r\nif ($recall -and $recall.State -eq 'Enabled') { Disable-WindowsOptionalFeature -FeatureName Recall -Online -NoRestart -ErrorAction SilentlyContinue | Out-Null }"
    ],
    "UndoScript": [
      "if (Get-Service -Name WSAIFabricSvc -ErrorAction SilentlyContinue) { Set-Service -Name WSAIFabricSvc -StartupType Manual -ErrorAction SilentlyContinue }"
    ]
  },
  {
    "Id": "WPFTweaksWPBT",
    "Title": "Windows Platform Binary Table (WPBT) - Disable",
    "Category": "Privacy",
    "Restart": "",
    "Description": "If enabled, WPBT allows your computer vendor to execute programs at boot time, such as anti-theft software, software drivers, as well as force install software without user consent. Poses potential security risk.",
    "DefaultSelected": true,
    "Registry": [
      {
        "Path": "HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Session Manager",
        "Name": "DisableWpbtExecution",
        "Type": "DWord",
        "ApplyValue": "1",
        "DefaultValue": "<deletevalue>"
      }
    ],
    "ApplyScript": {},
    "UndoScript": {}
  },
  {
    "Id": "WPFTweaksDisableIPv6",
    "Title": "IPv6 - Disable",
    "Category": "System",
    "Restart": "",
    "Description": "Disables IPv6.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SYSTEM\\CurrentControlSet\\Services\\Tcpip6\\Parameters",
        "Name": "DisabledComponents",
        "Type": "DWord",
        "ApplyValue": "255",
        "DefaultValue": "0"
      }
    ],
    "ApplyScript": "Disable-NetAdapterBinding -Name * -ComponentID ms_tcpip6",
    "UndoScript": "Enable-NetAdapterBinding -Name * -ComponentID ms_tcpip6"
  },
  {
    "Id": "WPFTweaksDisableBGapps",
    "Title": "Background Apps - Disable",
    "Category": "System",
    "Restart": "",
    "Description": "Disables all Microsoft Store apps from running in the background, which has to be done individually since Windows 11.",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\BackgroundAccessApplications",
        "Name": "GlobalUserDisabled",
        "Type": "DWord",
        "ApplyValue": "1",
        "DefaultValue": "0"
      }
    ],
    "ApplyScript": {},
    "UndoScript": {}
  },
  {
    "Id": "WinForge_UltimatePerformance",
    "Title": "Enable Ultimate Performance Power Plan",
    "Category": "Performance",
    "Restart": "",
    "Description": "Activates the Ultimate Performance power scheme for lower latency and zero CPU core parking (recommended on desktop PCs; reverts to Balanced).",
    "DefaultSelected": false,
    "Registry": [
      {
        "Path": "HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Power\\User\\PowerSchemes",
        "Name": "ActivePowerScheme",
        "Type": "String",
        "ApplyValue": "e9a42b02-d5df-448d-aa00-03f14749eb61",
        "DefaultValue": "381b4222-f694-41f0-9685-ff5bb260df2e"
      }
    ],
    "ApplyScript": "powercfg -duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61 e9a42b02-d5df-448d-aa00-03f14749eb61 2>$null | Out-Null; powercfg -setactive e9a42b02-d5df-448d-aa00-03f14749eb61",
    "UndoScript": "powercfg -setactive 381b4222-f694-41f0-9685-ff5bb260df2e"
  }
]
'@ | ConvertFrom-Json
$sync.configs.assets = @'
{"LogoPng":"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","HeaderJpg":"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v9c0+ZDuinS1dCafP9yaS2c/wzDcv/fQ/qKSXTbiOPzAoki/56RMGX8xT9B7lKgMQaeVppFAFqDUJYeCdy+hq2DaXvAIikPr0NZFKCQeK2jVa0eqLUn1MvFGKKK4DEMUYoooAMUUUUAGKKKKADFFFFABRiiigAxRiiigAxRiiigAxRiiigAoxRRQAYoxRRQAYoxRRQAUYoooAMUYoooAMUYoooAMUYoooAKKKKADFGKKKADFGKKKADFGKKKADFGKKKADFFFFABijFFFIAxRiiigAxRiiimAYooooAKXFFFHQBcUYoooAMUuKKKAYYpaKKaAMUYoopiFxS4oooAXFLiiigQYpcUUUALilxRRQAYoxRRQSLS0UUwFxRiiimAmKTFFFACFRTCooopMYwikxRRSGJikIoooAbikwKKKRSGFRTcCiipGPWaVPuyMPxqaO9mLAEqfqKKKabEzRQ7lyf0p2KKK1IQmKTFFFAwxRiiigYuKbIdiEj9aKKAM1p5JThmOPQcUBQBxRRWaKHgUuKKKpALilxRRTAUCnYoopgLgUuBRRTAMClxRRTAXApQKKKAFwKXFFFMQYoxRRQAYpcUUUhhijFFFABijFFFAC4owKKKYhcCkwKKKADFGKKKQhMUYoopALijFFFABjijFFFABijFFFABijFFFIAxRtFFFABijFFFABilxRRSAMVJDLLbyb4ZHjf+8jYNFFMDa0grrN2ba8jjJ2581F2v8ApwfyrPvbZLed0QsQpwMmiitVsarYqlRTdooooEf/2Q==","LogoIco":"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"}
'@ | ConvertFrom-Json
$sync.XamlText = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WinForge"
        Height="740" Width="1200" MinHeight="540" MinWidth="880"
        WindowStartupLocation="CenterScreen"
        Background="#161618" Foreground="#F4F4F5"
        FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
    <Window.Resources>
        <SolidColorBrush x:Key="BgRoot" Color="#161618"/>
        <SolidColorBrush x:Key="BgSurface" Color="#1F1F23"/>
        <SolidColorBrush x:Key="BorderSubtle" Color="#2C2C33"/>
        <SolidColorBrush x:Key="AccentBlue" Color="#2B7CE9"/>
        <SolidColorBrush x:Key="AccentBlueHover" Color="#1E6AD0"/>

        <Style TargetType="TextBlock">
            <Setter Property="Foreground" Value="#F4F4F5"/>
        </Style>

        <!-- Custom Slim ScrollBar (replaces legacy gray Windows scrollbar) -->
        <Style TargetType="ScrollBar">
            <Setter Property="Width" Value="7"/>
            <Setter Property="MinWidth" Value="7"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Grid Background="Transparent" Margin="1,2">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.Thumb>
                                    <Thumb>
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="Thumb">
                                                <Border x:Name="thumbBd" Background="#3B3B45" CornerRadius="3.5"/>
                                                <ControlTemplate.Triggers>
                                                    <Trigger Property="IsMouseOver" Value="True">
                                                        <Setter TargetName="thumbBd" Property="Background" Value="#585866"/>
                                                    </Trigger>
                                                </ControlTemplate.Triggers>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Custom Fluent Dark CheckBox -->
        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#F4F4F5"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" Background="Transparent">
                            <Border x:Name="box" Width="17" Height="17" CornerRadius="4"
                                    Background="#18181B" BorderBrush="#4C4C58" BorderThickness="1.2"
                                    VerticalAlignment="Center">
                                <Path x:Name="chk" Data="M 3.5,8.5 L 6.8,11.8 L 13,4.8"
                                      Stroke="#FFFFFF" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                      Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter Margin="6,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="box" Property="Background" Value="#2B7CE9"/>
                                <Setter TargetName="box" Property="BorderBrush" Value="#2B7CE9"/>
                                <Setter TargetName="chk" Property="Visibility" Value="Visible"/>
                            </Trigger>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="box" Property="BorderBrush" Value="#60A5FA"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Custom Fluent Dark ComboBox (eliminates bright-white Windows default dropdown) -->
        <Style x:Key="DarkComboBox" TargetType="ComboBox">
            <Setter Property="Foreground" Value="#F4F4F5"/>
            <Setter Property="Background" Value="#232328"/>
            <Setter Property="BorderBrush" Value="#34343D"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,0,26,0"/>
            <Setter Property="Height" Value="30"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <ToggleButton x:Name="ToggleBtn" Focusable="False"
                                          IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"
                                          ClickMode="Press">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Border x:Name="bd" Background="#232328" BorderBrush="#34343D" BorderThickness="1" CornerRadius="6">
                                            <Grid>
                                                <Grid.ColumnDefinitions>
                                                    <ColumnDefinition Width="*"/>
                                                    <ColumnDefinition Width="26"/>
                                                </Grid.ColumnDefinitions>
                                                <TextBlock Grid.Column="1" Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10"
                                                           Foreground="#A1A1AA" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Grid>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsMouseOver" Value="True">
                                                <Setter TargetName="bd" Property="Background" Value="#2B2B32"/>
                                                <Setter TargetName="bd" Property="BorderBrush" Value="#484854"/>
                                            </Trigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <ContentPresenter x:Name="ContentSite" IsHitTestVisible="False"
                                              Content="{TemplateBinding SelectionBoxItem}"
                                              ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                              Margin="10,0,28,0" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                            <Popup x:Name="Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                                <Border x:Name="DropDownBorder" MinWidth="{TemplateBinding ActualWidth}" MaxHeight="320"
                                        Margin="0,3,0,0" Background="#202025" BorderBrush="#383842" BorderThickness="1" CornerRadius="6" Padding="3">
                                    <ScrollViewer SnapsToDevicePixels="True" VerticalScrollBarVisibility="Auto">
                                        <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/>
                                    </ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ComboBoxItem">
            <Setter Property="Foreground" Value="#E4E4E7"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Padding" Value="9,6"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBoxItem">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="4" Padding="{TemplateBinding Padding}">
                            <ContentPresenter/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsHighlighted" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#2E2E36"/>
                            </Trigger>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#24354F"/>
                                <Setter Property="Foreground" Value="#FFFFFF"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="CardBorder" TargetType="Border">
            <Setter Property="Background" Value="{StaticResource BgSurface}"/>
            <Setter Property="BorderBrush" Value="{StaticResource BorderSubtle}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="8"/>
            <Setter Property="Padding" Value="12"/>
        </Style>

        <Style x:Key="PrimaryBtn" TargetType="Button">
            <Setter Property="Background" Value="{StaticResource AccentBlue}"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="13,6"/>
            <Setter Property="Height" Value="30"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{StaticResource AccentBlueHover}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="SecondaryBtn" TargetType="Button">
            <Setter Property="Background" Value="#232328"/>
            <Setter Property="Foreground" Value="#E4E4E7"/>
            <Setter Property="BorderBrush" Value="#34343D"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="11,5"/>
            <Setter Property="Height" Value="30"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#2C2C34"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#464652"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <DataTemplate x:Key="DisplayItemTemplate">
            <TextBlock Text="{Binding Display}" Foreground="#F4F4F5"/>
        </DataTemplate>

        <Style x:Key="CatalogRowStyle" TargetType="ListBoxItem">
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Padding" Value="12,7"/>
            <Setter Property="Background" Value="#1E1E22"/>
            <Setter Property="BorderBrush" Value="#27272D"/>
            <Setter Property="BorderThickness" Value="0,0,0,1"/>
            <Style.Triggers>
                <Trigger Property="ItemsControl.AlternationIndex" Value="1">
                    <Setter Property="Background" Value="#202025"/>
                </Trigger>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="#27272E"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="DarkListBox" TargetType="ListBox">
            <Setter Property="Background" Value="#1E1E22"/>
            <Setter Property="BorderBrush" Value="#2C2C33"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="AlternationCount" Value="2"/>
            <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
            <Setter Property="VirtualizingStackPanel.IsVirtualizing" Value="True"/>
            <Setter Property="ItemContainerStyle" Value="{StaticResource CatalogRowStyle}"/>
        </Style>

        <Style x:Key="ColHdrText" TargetType="TextBlock">
            <Setter Property="FontSize" Value="10.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Foreground" Value="#71717A"/>
            <Setter Property="Margin" Value="0,0,12,0"/>
        </Style>

        <Style x:Key="DarkTextBox" TargetType="TextBox">
            <Setter Property="Background" Value="#1B1B1F"/>
            <Setter Property="Foreground" Value="#F4F4F5"/>
            <Setter Property="BorderBrush" Value="#32323A"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Height" Value="30"/>
            <Setter Property="Padding" Value="28,5,8,5"/>
            <Setter Property="CaretBrush" Value="#4CC2FF"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6">
                            <Grid>
                                <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="#71717A"
                                           VerticalAlignment="Center" HorizontalAlignment="Left" Margin="9,0,0,0" IsHitTestVisible="False"/>
                                <ScrollViewer x:Name="PART_ContentHost" Margin="26,0,6,0" VerticalAlignment="Center"/>
                            </Grid>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsKeyboardFocused" Value="True">
                                <Setter TargetName="bd" Property="BorderBrush" Value="#4CC2FF"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid Background="{StaticResource BgRoot}">
        <Grid.RowDefinitions>
            <RowDefinition Height="60"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- HEADER: Clean Native Surface + Subtle Chromatic Prism Edge (Zero Top Tabs) -->
        <Border Grid.Row="0" Background="#1A1A1E" BorderBrush="#2A2A31" BorderThickness="0,0,0,1">
            <Grid>
                <Image x:Name="ImgHeaderBg" Stretch="UniformToFill" Opacity="0.24" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                <Border>
                    <Border.Background>
                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                            <GradientStop Color="#FF1A1A1E" Offset="0.0"/>
                            <GradientStop Color="#E81A1A1E" Offset="0.48"/>
                            <GradientStop Color="#661A1A1E" Offset="1.0"/>
                        </LinearGradientBrush>
                    </Border.Background>
                </Border>
                <Border Height="2" VerticalAlignment="Top" Opacity="0.75">
                    <Border.Background>
                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                            <GradientStop Color="#38BDF8" Offset="0.0"/>
                            <GradientStop Color="#6366F1" Offset="0.45"/>
                            <GradientStop Color="#A855F7" Offset="0.75"/>
                            <GradientStop Color="#F59E0B" Offset="1.0"/>
                        </LinearGradientBrush>
                    </Border.Background>
                </Border>

                <Grid Margin="18,0">
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
                        <StackPanel VerticalAlignment="Center">
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                <TextBlock Text="WinForge" FontSize="18" FontWeight="SemiBold" Foreground="#FFFFFF"/>
                                <Border x:Name="BadgeAdmin" Background="#172A1E" BorderBrush="#235334" BorderThickness="1" CornerRadius="4" Padding="6,1" Margin="9,0,0,0" VerticalAlignment="Center">
                                    <TextBlock x:Name="TxtAdminBadge" Text="ADMIN" FontSize="10" FontWeight="SemiBold" Foreground="#4ADE80"/>
                                </Border>
                                <Button x:Name="BtnElevateAdmin" Visibility="Collapsed" Cursor="Hand" Margin="8,0,0,0" VerticalAlignment="Center"
                                        Background="#2A2013" BorderBrush="#784F16" BorderThickness="1" Padding="8,2">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" Padding="{TemplateBinding Padding}">
                                                <StackPanel Orientation="Horizontal">
                                                    <TextBlock Text="&#xE7EF;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="#FDE68A" Margin="0,0,5,0" VerticalAlignment="Center"/>
                                                    <TextBlock Tag="loc:BtnRestartAsAdmin" Text="Restart as Admin" FontSize="10.5" FontWeight="SemiBold" Foreground="#FDE68A"/>
                                                </StackPanel>
                                            </Border>
                                            <ControlTemplate.Triggers>
                                                <Trigger Property="IsMouseOver" Value="True">
                                                    <Setter TargetName="bd" Property="Background" Value="#3B2D18"/>
                                                </Trigger>
                                            </ControlTemplate.Triggers>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                            </StackPanel>
                            <TextBlock Tag="loc:AppSubtitle" Text="Post-Install Windows Setup &amp; Optimization Suite" FontSize="11.5" Foreground="#A1A1AA"/>
                        </StackPanel>
                    </StackPanel>
                </Grid>
            </Grid>
        </Border>

        <!-- MAIN WORKSPACE: TABLESS STEP-BY-STEP WIZARD -->
        <Grid Grid.Row="1" Background="{StaticResource BgRoot}" Margin="18,14">
            <TabControl x:Name="MainTabs" Background="Transparent" BorderThickness="0" Padding="0">
                <TabControl.ItemContainerStyle>
                    <Style TargetType="TabItem">
                        <Setter Property="Visibility" Value="Collapsed"/>
                    </Style>
                </TabControl.ItemContainerStyle>

                <!-- STEP 0: HOME SCREEN (Win11Debloat-style Profile & Mode Selection) -->
                <TabItem Header="Home">
                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                        <StackPanel MaxWidth="980" HorizontalAlignment="Stretch" VerticalAlignment="Top">
                            <!-- Compact System Readiness Telemetry Bar -->
                            <Border Style="{StaticResource CardBorder}" Padding="0" Margin="0,0,0,14">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="1.05*"/>
                                        <ColumnDefinition Width="1.35*"/>
                                        <ColumnDefinition Width="1*"/>
                                        <ColumnDefinition Width="0.9*"/>
                                    </Grid.ColumnDefinitions>
                                    <Border Grid.Column="0" Padding="13,9" BorderBrush="#2C2C33" BorderThickness="0,0,1,0">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE770;" FontFamily="Segoe MDL2 Assets" FontSize="15" Foreground="#4CC2FF" VerticalAlignment="Top" Margin="0,2,9,0"/>
                                            <StackPanel>
                                                <TextBlock Tag="loc:TelOsLabel" Text="SYSTEM" FontSize="10" Foreground="#71717A" FontWeight="SemiBold"/>
                                                <TextBlock x:Name="TelOS" Text="-" FontWeight="SemiBold" FontSize="12.5" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
                                                <TextBlock x:Name="TelBuild" Text="-" FontSize="11" Foreground="#A1A1AA"/>
                                            </StackPanel>
                                        </StackPanel>
                                    </Border>
                                    <Border Grid.Column="1" Padding="13,9" BorderBrush="#2C2C33" BorderThickness="0,0,1,0">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE950;" FontFamily="Segoe MDL2 Assets" FontSize="15" Foreground="#A78BFA" VerticalAlignment="Top" Margin="0,2,9,0"/>
                                            <StackPanel>
                                                <TextBlock Tag="loc:TelCpuLabel" Text="PROCESSOR" FontSize="10" Foreground="#71717A" FontWeight="SemiBold"/>
                                                <TextBlock x:Name="TelCPU" Text="-" FontWeight="SemiBold" FontSize="12.5" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
                                                <TextBlock x:Name="TelHost" Text="-" FontSize="11" Foreground="#A1A1AA"/>
                                            </StackPanel>
                                        </StackPanel>
                                    </Border>
                                    <Border Grid.Column="2" Padding="13,9" BorderBrush="#2C2C33" BorderThickness="0,0,1,0">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE964;" FontFamily="Segoe MDL2 Assets" FontSize="15" Foreground="#34D399" VerticalAlignment="Top" Margin="0,2,9,0"/>
                                            <StackPanel>
                                                <TextBlock Tag="loc:TelRamLabel" Text="MEMORY &amp; DISK" FontSize="10" Foreground="#71717A" FontWeight="SemiBold"/>
                                                <TextBlock x:Name="TelRAM" Text="-" FontWeight="SemiBold" FontSize="12.5" Margin="0,1,0,0"/>
                                                <TextBlock x:Name="TelDisk" Text="-" FontSize="11" Foreground="#A1A1AA"/>
                                            </StackPanel>
                                        </StackPanel>
                                    </Border>
                                    <Border Grid.Column="3" Padding="13,9">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE7B8;" FontFamily="Segoe MDL2 Assets" FontSize="15" Foreground="#FBBF24" VerticalAlignment="Top" Margin="0,2,9,0"/>
                                            <StackPanel>
                                                <TextBlock Tag="loc:TelToolingLabel" Text="PACKAGES" FontSize="10" Foreground="#71717A" FontWeight="SemiBold"/>
                                                <TextBlock x:Name="TelWinget" Text="-" FontWeight="SemiBold" FontSize="12.5" Margin="0,1,0,0"/>
                                                <TextBlock x:Name="TelPS" Text="-" FontSize="11" Foreground="#A1A1AA"/>
                                            </StackPanel>
                                        </StackPanel>
                                    </Border>
                                </Grid>
                            </Border>

                            <!-- Home Mode Heading + Clean Home Language Selector -->
                            <DockPanel Margin="0,2,0,12">
                                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="16,0,0,0">
                                    <TextBlock Text="&#xE774;" FontFamily="Segoe MDL2 Assets" FontSize="13" Foreground="#A1A1AA" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                    <TextBlock Tag="loc:HeaderLanguage" Text="Language" FontSize="12.5" Foreground="#A1A1AA" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                    <ComboBox x:Name="CmbLocale" Style="{StaticResource DarkComboBox}" Width="175" SelectedValuePath="Code" ItemTemplate="{StaticResource DisplayItemTemplate}"/>
                                </StackPanel>
                                <StackPanel>
                                    <TextBlock Tag="loc:HomeWelcomeTitle" Text="How would you like to set up this PC?" FontSize="19" FontWeight="SemiBold" Foreground="#FFFFFF"/>
                                    <TextBlock Tag="loc:HomeWelcomeSubtitle" Text="Choose a starting profile or select Custom to configure apps, drivers, cleanup, tweaks, and DNS step by step." FontSize="12.5" Foreground="#A1A1AA" Margin="0,3,0,0" TextWrapping="Wrap"/>
                                </StackPanel>
                            </DockPanel>

                            <!-- Selectable Profile Options (Standard / Developer / Gaming / Privacy / Custom) -->
                            <ItemsControl x:Name="HomeProfileItems" Margin="0,0,0,14">
                                <ItemsControl.ItemTemplate>
                                    <DataTemplate>
                                        <Button Tag="{Binding Key}" Margin="0,0,0,8" Cursor="Hand" FocusVisualStyle="{x:Null}">
                                            <Button.Template>
                                                <ControlTemplate TargetType="Button">
                                                    <Border x:Name="cardBd" Background="{Binding CardBg}" BorderBrush="{Binding CardBorder}" BorderThickness="1.2" CornerRadius="8" Padding="14,11">
                                                        <Grid>
                                                            <Grid.ColumnDefinitions>
                                                                <ColumnDefinition Width="Auto"/>
                                                                <ColumnDefinition Width="Auto"/>
                                                                <ColumnDefinition Width="*"/>
                                                                <ColumnDefinition Width="Auto"/>
                                                            </Grid.ColumnDefinitions>
                                                            <!-- Radio selection indicator -->
                                                            <Grid Grid.Column="0" Width="18" Height="18" Margin="0,0,12,0" VerticalAlignment="Center">
                                                                <Ellipse Stroke="{Binding RingBrush}" StrokeThickness="1.6" Fill="#161618"/>
                                                                <Ellipse Width="9" Height="9" Fill="#4CC2FF" Visibility="{Binding DotVisibility}"/>
                                                            </Grid>
                                                            <Border Grid.Column="1" Width="34" Height="34" CornerRadius="6" Background="#26262E" BorderBrush="#34343E" BorderThickness="1" Margin="0,0,12,0" VerticalAlignment="Center">
                                                                <TextBlock Text="{Binding IconGlyph}" FontFamily="Segoe MDL2 Assets" FontSize="15" Foreground="{Binding AccentColor}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                                            </Border>
                                                            <StackPanel Grid.Column="2" VerticalAlignment="Center" Margin="0,0,12,0">
                                                                <TextBlock Text="{Binding Name}" FontSize="14" FontWeight="SemiBold" Foreground="#FFFFFF"/>
                                                                <TextBlock Text="{Binding Description}" FontSize="12" Foreground="#A1A1AA" TextWrapping="Wrap" Margin="0,1,0,0"/>
                                                            </StackPanel>
                                                            <StackPanel Grid.Column="3" Orientation="Horizontal" VerticalAlignment="Center">
                                                                <Border Background="#26262C" BorderBrush="#33333C" BorderThickness="1" CornerRadius="4" Padding="8,3" Margin="0,0,10,0">
                                                                    <TextBlock Text="{Binding Summary}" FontSize="11" Foreground="#A1A1AA"/>
                                                                </Border>
                                                                <Border Background="{Binding BadgeBg}" BorderBrush="{Binding BadgeBorder}" BorderThickness="1" CornerRadius="4" Padding="7,2">
                                                                    <TextBlock Text="{Binding RoleBadge}" FontSize="10" FontWeight="SemiBold" Foreground="{Binding AccentColor}"/>
                                                                </Border>
                                                            </StackPanel>
                                                        </Grid>
                                                    </Border>
                                                    <ControlTemplate.Triggers>
                                                        <Trigger Property="IsMouseOver" Value="True">
                                                            <Setter TargetName="cardBd" Property="BorderBrush" Value="#4CC2FF"/>
                                                        </Trigger>
                                                    </ControlTemplate.Triggers>
                                                </ControlTemplate>
                                            </Button.Template>
                                        </Button>
                                    </DataTemplate>
                                </ItemsControl.ItemTemplate>
                            </ItemsControl>

                            <!-- Home Action Footer Bar (Quick Apply vs Step-by-Step + Quick Tools) -->
                            <Border Style="{StaticResource CardBorder}" Padding="14,10">
                                <DockPanel>
                                    <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                                        <Button x:Name="BtnHomeQuickApply" Style="{StaticResource SecondaryBtn}" Margin="0,0,8,0" Height="34" Padding="14,0">
                                            <StackPanel Orientation="Horizontal">
                                                <TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,0,7,0" VerticalAlignment="Center" Foreground="#4CC2FF"/>
                                                <TextBlock Tag="loc:BtnHomeQuickApply" Text="Quick Apply Profile" VerticalAlignment="Center"/>
                                            </StackPanel>
                                        </Button>
                                        <Button x:Name="BtnHomeStartWizard" Style="{StaticResource PrimaryBtn}" Height="34" Padding="16,0">
                                            <StackPanel Orientation="Horizontal">
                                                <TextBlock Tag="loc:BtnHomeStepByStep" Text="Customize Step by Step" VerticalAlignment="Center"/>
                                                <TextBlock Text="&#xE72A;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="8,1,0,0" VerticalAlignment="Center"/>
                                            </StackPanel>
                                        </Button>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                        <Button x:Name="BtnOvRepairWinget" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnRepairWinget" Content="Repair Winget" Margin="0,0,6,0"/>
                                        <Button x:Name="BtnOvRestartExplorer" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnRestartExplorer" Content="Restart Explorer"/>
                                    </StackPanel>
                                </DockPanel>
                            </Border>
                        </StackPanel>
                    </ScrollViewer>
                </TabItem>

                <!-- STEP 1: APPS -->
                <TabItem Header="Apps">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <DockPanel Grid.Row="0" Margin="0,0,0,8">
                            <TextBlock x:Name="TxtAppSelectionCount" DockPanel.Dock="Right" Text="0 selected" VerticalAlignment="Center" Foreground="#4CC2FF" FontWeight="SemiBold" FontSize="12.5"/>
                            <TextBlock Tag="loc:LblStep1Title" Text="Step 1: Select Applications to Install" FontSize="16" FontWeight="SemiBold" Foreground="#FFFFFF" VerticalAlignment="Center"/>
                        </DockPanel>

                        <Grid Grid.Row="1" Margin="0,0,0,10">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <StackPanel Grid.Column="0" Orientation="Horizontal">
                                <Grid Width="185" Margin="0,0,8,0">
                                    <TextBox x:Name="TxtAppSearch" Style="{StaticResource DarkTextBox}" Width="185"/>
                                    <TextBlock x:Name="HintAppSearch" Tag="loc:LblSearchPlaceholder" Text="Search..." IsHitTestVisible="False" Foreground="#71717A" VerticalAlignment="Center" Margin="28,0,0,0"/>
                                </Grid>
                                <ComboBox x:Name="CmbAppCategory" Style="{StaticResource DarkComboBox}" Width="148" ItemTemplate="{StaticResource DisplayItemTemplate}"/>
                                <CheckBox x:Name="ChkAppsHideInstalled" VerticalAlignment="Center" Margin="10,0,0,0">
                                    <TextBlock Tag="loc:ChkAppsHideInstalled" Text="Hide installed" Foreground="#D4D4D8" FontSize="12"/>
                                </CheckBox>
                                <CheckBox x:Name="ChkAppsSelectedOnly" VerticalAlignment="Center" Margin="10,0,0,0">
                                    <TextBlock Tag="loc:ChkAppsSelectedOnly" Text="Selected only" Foreground="#D4D4D8" FontSize="12"/>
                                </CheckBox>
                            </StackPanel>
                            <StackPanel Grid.Column="1" Orientation="Horizontal">
                                <Button x:Name="BtnAppsSelectVisible" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnSelectVisible" Content="Select Visible" Margin="0,0,6,0"/>
                                <Button x:Name="BtnAppsClear" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnClearSelection" Content="Clear" Margin="0,0,6,0"/>
                                <Button x:Name="BtnAppsScanInstalled" Style="{StaticResource SecondaryBtn}" Tag="tip:TipRescan" Width="32" Padding="0" Margin="0,0,6,0">
                                    <TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" HorizontalAlignment="Center"/>
                                </Button>
                                <Button x:Name="BtnAppsUpgradeAll" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnUpgradeAll" Content="Upgrade All"/>
                            </StackPanel>
                        </Grid>

                        <!-- Column Header Strip -->
                        <Border Grid.Row="2" Background="#1A1A1E" BorderBrush="#2C2C33" BorderThickness="1,1,1,0" CornerRadius="6,6,0,0" Padding="12,7">
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="27"/>
                                    <ColumnDefinition Width="235"/>
                                    <ColumnDefinition Width="135"/>
                                    <ColumnDefinition Width="195"/>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="105"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="1" Tag="loc:ColName" Text="NAME" Style="{StaticResource ColHdrText}"/>
                                <TextBlock Grid.Column="2" Tag="loc:ColCategory" Text="CATEGORY" Style="{StaticResource ColHdrText}"/>
                                <TextBlock Grid.Column="3" Tag="loc:ColPackage" Text="PACKAGE ID" Style="{StaticResource ColHdrText}"/>
                                <TextBlock Grid.Column="4" Tag="loc:ColDescription" Text="DESCRIPTION" Style="{StaticResource ColHdrText}"/>
                                <TextBlock Grid.Column="5" Tag="loc:ColStatus" Text="STATUS" Style="{StaticResource ColHdrText}" Margin="0" HorizontalAlignment="Right"/>
                            </Grid>
                        </Border>

                        <ListBox x:Name="LstApps" Grid.Row="3" Style="{StaticResource DarkListBox}">
                            <ListBox.ItemTemplate>
                                <DataTemplate>
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="27"/>
                                            <ColumnDefinition Width="235"/>
                                            <ColumnDefinition Width="135"/>
                                            <ColumnDefinition Width="195"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="105"/>
                                        </Grid.ColumnDefinitions>
                                        <CheckBox Grid.Column="0" IsChecked="{Binding IsSelected, Mode=TwoWay}"/>
                                        <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,10,0">
                                            <Border Width="22" Height="22" CornerRadius="5" Background="{Binding IconBg}" BorderBrush="{Binding IconBorder}" BorderThickness="1" Margin="0,0,8,0">
                                                <TextBlock Text="{Binding IconGlyph}" FontFamily="Segoe MDL2 Assets" FontSize="11.5" Foreground="{Binding IconFg}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Border>
                                            <TextBlock Text="{Binding Name}" FontWeight="SemiBold" Foreground="#F4F4F5" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" MaxWidth="192"/>
                                        </StackPanel>
                                        <TextBlock Grid.Column="2" Text="{Binding CategoryDisplay}" Foreground="#A1A1AA" FontSize="12" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,10,0"/>
                                        <TextBlock Grid.Column="3" Text="{Binding WingetId}" FontFamily="Consolas" FontSize="11.5" Foreground="#7DD3FC" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,10,0"/>
                                        <TextBlock Grid.Column="4" Text="{Binding Description}" Foreground="#9CA3AF" FontSize="12" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,10,0"/>
                                        <Border Grid.Column="5" Background="{Binding StatusBg}" CornerRadius="4" Padding="8,2" HorizontalAlignment="Right" VerticalAlignment="Center">
                                            <StackPanel Orientation="Horizontal">
                                                <Ellipse Width="6" Height="6" Fill="{Binding StatusDot}" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                                <TextBlock Text="{Binding StatusLabel}" FontSize="11" FontWeight="Medium" Foreground="{Binding StatusFg}"/>
                                            </StackPanel>
                                        </Border>
                                    </Grid>
                                </DataTemplate>
                            </ListBox.ItemTemplate>
                        </ListBox>
                    </Grid>
                </TabItem>

                <!-- STEP 2: GPU & CORE RUNTIMES -->
                <TabItem Header="GPU">
                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                        <StackPanel>
                            <DockPanel Margin="0,0,0,10">
                                <Button x:Name="BtnGpuScanOnline" DockPanel.Dock="Right" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnDetectGpu" Content="Re-Scan GPU"/>
                                <TextBlock Tag="loc:LblStep2Title" Text="Step 2: GPU Driver Diagnostics &amp; Core Runtimes" FontSize="16" FontWeight="SemiBold" Foreground="#FFFFFF" VerticalAlignment="Center"/>
                            </DockPanel>
                            <Border Style="{StaticResource CardBorder}" Padding="12,9" Margin="0,0,0,12">
                                <CheckBox x:Name="ChkBlockWuDrivers">
                                    <TextBlock Tag="loc:BtnBlockWuDrivers" Text="Prevent Windows Update from overwriting GPU drivers" Foreground="#E4E4E7" FontSize="12.5"/>
                                </CheckBox>
                            </Border>

                            <ItemsControl x:Name="LstGpus">
                                <ItemsControl.ItemTemplate>
                                    <DataTemplate>
                                        <Border Background="#1F1F23" BorderBrush="#2C2C33" BorderThickness="1" CornerRadius="8" Padding="14" Margin="0,0,0,12">
                                            <Grid>
                                                <Grid.RowDefinitions>
                                                    <RowDefinition Height="Auto"/>
                                                    <RowDefinition Height="Auto"/>
                                                    <RowDefinition Height="Auto"/>
                                                    <RowDefinition Height="Auto"/>
                                                </Grid.RowDefinitions>
                                                <DockPanel Grid.Row="0" Margin="0,0,0,10">
                                                    <Border DockPanel.Dock="Right" Background="{Binding BadgeBg}" BorderBrush="{Binding BadgeBorder}" BorderThickness="1" CornerRadius="4" Padding="8,3" VerticalAlignment="Center">
                                                        <StackPanel Orientation="Horizontal">
                                                            <Ellipse Width="6" Height="6" Fill="{Binding BadgeDot}" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                                            <TextBlock Text="{Binding StatusBadge}" FontSize="11" FontWeight="SemiBold" Foreground="{Binding BadgeFg}"/>
                                                        </StackPanel>
                                                    </Border>
                                                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                                        <TextBlock Text="&#xE7F4;" FontFamily="Segoe MDL2 Assets" FontSize="17" Foreground="#4CC2FF" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                                        <TextBlock Text="{Binding Name}" FontSize="15" FontWeight="SemiBold" Foreground="#FFFFFF" VerticalAlignment="Center"/>
                                                        <TextBlock Text="{Binding VendorTag}" FontSize="11.5" Foreground="#71717A" Margin="10,1,0,0" FontFamily="Consolas" VerticalAlignment="Center"/>
                                                    </StackPanel>
                                                </DockPanel>

                                                <UniformGrid Grid.Row="1" Columns="4" Margin="0,0,0,10">
                                                    <StackPanel Margin="0,0,10,0">
                                                        <TextBlock Text="{Binding LblDriverVer}" FontSize="10" Foreground="#71717A" FontWeight="SemiBold"/>
                                                        <TextBlock Text="{Binding DriverDisplay}" Foreground="#F4F4F5" FontFamily="Consolas" FontWeight="SemiBold" FontSize="12" Margin="0,2,0,0"/>
                                                    </StackPanel>
                                                    <StackPanel Margin="0,0,10,0">
                                                        <TextBlock Text="{Binding LblDriverDate}" FontSize="10" Foreground="#71717A" FontWeight="SemiBold"/>
                                                        <TextBlock Text="{Binding DriverDateDisplay}" Foreground="#F4F4F5" FontWeight="SemiBold" FontSize="12" Margin="0,2,0,0"/>
                                                    </StackPanel>
                                                    <StackPanel Margin="0,0,10,0">
                                                        <TextBlock Text="{Binding LblInfVram}" FontSize="10" Foreground="#71717A" FontWeight="SemiBold"/>
                                                        <TextBlock Text="{Binding InfAndVram}" Foreground="#F4F4F5" FontWeight="SemiBold" FontSize="12" Margin="0,2,0,0"/>
                                                    </StackPanel>
                                                    <StackPanel>
                                                        <TextBlock Text="{Binding LblWinUpdate}" FontSize="10" Foreground="#71717A" FontWeight="SemiBold"/>
                                                        <TextBlock Text="{Binding WindowsUpdateInfo}" FontSize="11.5" Foreground="#A1A1AA" TextWrapping="Wrap" Margin="0,2,0,0"/>
                                                    </StackPanel>
                                                </UniformGrid>

                                                <Border Grid.Row="2" Background="#17171A" BorderBrush="#2A2A31" BorderThickness="1" CornerRadius="6" Padding="10" Margin="0,0,0,10">
                                                    <TextBlock Text="{Binding Recommendation}" TextWrapping="Wrap" Foreground="#E4E4E7" FontSize="12.5"/>
                                                </Border>

                                                <DockPanel Grid.Row="3">
                                                    <Button x:Name="BtnGpuPortal" DockPanel.Dock="Left" Tag="{Binding PortalUrl}" Content="{Binding BtnPortalText}" Style="{StaticResource SecondaryBtn}" Margin="0,0,16,0"/>
                                                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                                        <CheckBox IsChecked="{Binding QueuePrimaryTool, Mode=TwoWay}" Content="{Binding BtnToolText}" Foreground="#E4E4E7" Margin="0,0,18,0"/>
                                                        <CheckBox IsChecked="{Binding QueueDdu, Mode=TwoWay}" Content="{Binding BtnDduText}" Foreground="#E4E4E7"/>
                                                    </StackPanel>
                                                </DockPanel>
                                            </Grid>
                                        </Border>
                                    </DataTemplate>
                                </ItemsControl.ItemTemplate>
                            </ItemsControl>

                            <TextBlock Tag="loc:LblCoreRuntimes" Text="Core Runtimes" FontSize="14.5" FontWeight="SemiBold" Foreground="#E4E4E7" Margin="0,6,0,8"/>
                            <Border Background="#1F1F23" BorderBrush="#2C2C33" BorderThickness="1" CornerRadius="8">
                                <ItemsControl x:Name="LstRuntimes">
                                    <ItemsControl.ItemTemplate>
                                        <DataTemplate>
                                            <Border BorderBrush="#2A2A31" BorderThickness="0,0,0,1" Padding="14,10">
                                                <DockPanel>
                                                    <Border DockPanel.Dock="Right" Background="{Binding StatusBg}" CornerRadius="4" Padding="8,2" VerticalAlignment="Center">
                                                        <StackPanel Orientation="Horizontal">
                                                            <Ellipse Width="6" Height="6" Fill="{Binding StatusDot}" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                                            <TextBlock Text="{Binding StatusLabel}" FontSize="11" FontWeight="Medium" Foreground="{Binding StatusFg}"/>
                                                        </StackPanel>
                                                    </Border>
                                                    <CheckBox IsChecked="{Binding IsSelected, Mode=TwoWay}" Margin="0,0,12,0" VerticalAlignment="Center">
                                                        <StackPanel Margin="6,0,0,0">
                                                            <TextBlock Text="{Binding Name}" FontWeight="SemiBold" Foreground="#F4F4F5" FontSize="13"/>
                                                            <TextBlock Text="{Binding RequiredFor}" FontSize="11.5" Foreground="#A1A1AA" Margin="0,1,0,0"/>
                                                        </StackPanel>
                                                    </CheckBox>
                                                </DockPanel>
                                            </Border>
                                        </DataTemplate>
                                    </ItemsControl.ItemTemplate>
                                </ItemsControl>
                            </Border>
                        </StackPanel>
                    </ScrollViewer>
                </TabItem>

                <!-- STEP 3: APP CLEANUP & AI -->
                <TabItem Header="App Cleanup &amp; AI">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <DockPanel Grid.Row="0" Margin="0,0,0,8">
                            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                                <Border x:Name="BadgeOneDriveState" Background="#26262C" CornerRadius="4" Padding="7,2" Margin="0,0,8,0" VerticalAlignment="Center">
                                    <TextBlock x:Name="TxtOneDriveState" Text="-" FontSize="11" FontWeight="Medium" Foreground="#A1A1AA"/>
                                </Border>
                                <CheckBox x:Name="ChkQueueOneDrive" Tag="loc:ChkQueueOneDrive" Content="Remove &amp; disable Microsoft OneDrive" VerticalAlignment="Center" Margin="0,0,14,0"/>
                                <TextBlock x:Name="TxtDebloatSelectionCount" Text="0 selected" VerticalAlignment="Center" Foreground="#FBBF24" FontWeight="SemiBold" FontSize="12.5"/>
                            </StackPanel>
                            <TextBlock Tag="loc:LblStep3Title" Text="Step 3: Pre-Installed App &amp; AI Cleanup" FontSize="16" FontWeight="SemiBold" Foreground="#FFFFFF" VerticalAlignment="Center"/>
                        </DockPanel>

                        <Grid Grid.Row="1" Margin="0,0,0,10">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <StackPanel Grid.Column="0" Orientation="Horizontal">
                                <Grid Width="190" Margin="0,0,8,0">
                                    <TextBox x:Name="TxtDebloatSearch" Style="{StaticResource DarkTextBox}" Width="190"/>
                                    <TextBlock x:Name="HintDebloatSearch" Tag="loc:LblSearchPlaceholder" Text="Search..." IsHitTestVisible="False" Foreground="#71717A" VerticalAlignment="Center" Margin="28,0,0,0"/>
                                </Grid>
                                <Button x:Name="BtnDebloatScan" Style="{StaticResource SecondaryBtn}" Tag="tip:TipRescan" Width="32" Padding="0" Margin="0,0,10,0">
                                    <TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" HorizontalAlignment="Center"/>
                                </Button>
                                <CheckBox x:Name="ChkDebloatInstalledOnly" IsChecked="True" VerticalAlignment="Center" Margin="0,0,10,0">
                                    <TextBlock Tag="loc:ChkDebloatInstalledOnly" Text="Installed only" Foreground="#D4D4D8" FontSize="12"/>
                                </CheckBox>
                                <CheckBox x:Name="ChkDebloatSelectedOnly" VerticalAlignment="Center">
                                    <TextBlock Tag="loc:ChkAppsSelectedOnly" Text="Selected only" Foreground="#D4D4D8" FontSize="12"/>
                                </CheckBox>
                            </StackPanel>
                            <StackPanel Grid.Column="1" Orientation="Horizontal">
                                <Button x:Name="BtnDebloatSelectVisible" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnSelectVisible" Content="Select Visible" Margin="0,0,6,0"/>
                                <Button x:Name="BtnDebloatRec" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnSelectRecommended" Content="Recommended" Margin="0,0,6,0"/>
                                <Button x:Name="BtnDebloatClear" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnClearSelection" Content="Clear"/>
                            </StackPanel>
                        </Grid>

                        <Border Grid.Row="2" Background="#1A1A1E" BorderBrush="#2C2C33" BorderThickness="1,1,1,0" CornerRadius="6,6,0,0" Padding="12,7">
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="27"/>
                                    <ColumnDefinition Width="195"/>
                                    <ColumnDefinition Width="165"/>
                                    <ColumnDefinition Width="245"/>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="110"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="1" Tag="loc:ColName" Text="NAME" Style="{StaticResource ColHdrText}"/>
                                <TextBlock Grid.Column="2" Tag="loc:ColCategory" Text="CATEGORY" Style="{StaticResource ColHdrText}"/>
                                <TextBlock Grid.Column="3" Tag="loc:ColPackage" Text="PACKAGE ID" Style="{StaticResource ColHdrText}"/>
                                <TextBlock Grid.Column="4" Tag="loc:ColDescription" Text="DESCRIPTION" Style="{StaticResource ColHdrText}"/>
                                <TextBlock Grid.Column="5" Tag="loc:ColStatus" Text="STATUS" Style="{StaticResource ColHdrText}" Margin="0" HorizontalAlignment="Right"/>
                            </Grid>
                        </Border>

                        <ListBox x:Name="LstDebloat" Grid.Row="3" Style="{StaticResource DarkListBox}">
                            <ListBox.ItemTemplate>
                                <DataTemplate>
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="27"/>
                                            <ColumnDefinition Width="195"/>
                                            <ColumnDefinition Width="165"/>
                                            <ColumnDefinition Width="245"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="110"/>
                                        </Grid.ColumnDefinitions>
                                        <CheckBox Grid.Column="0" IsChecked="{Binding IsSelected, Mode=TwoWay}"/>
                                        <TextBlock Grid.Column="1" Text="{Binding Name}" FontWeight="SemiBold" Foreground="#F4F4F5" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                        <TextBlock Grid.Column="2" Text="{Binding CategoryDisplay}" Foreground="#A1A1AA" FontSize="12" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                        <TextBlock Grid.Column="3" Text="{Binding PackageId}" FontFamily="Consolas" FontSize="11.5" Foreground="#7DD3FC" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                        <TextBlock Grid.Column="4" Text="{Binding DescriptionDisplay}" Foreground="#9CA3AF" FontSize="12" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                        <Border Grid.Column="5" Background="{Binding StatusBg}" CornerRadius="4" Padding="8,2" HorizontalAlignment="Right" VerticalAlignment="Center">
                                            <StackPanel Orientation="Horizontal">
                                                <Ellipse Width="6" Height="6" Fill="{Binding StatusDot}" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                                <TextBlock Text="{Binding StatusLabel}" FontSize="11" FontWeight="Medium" Foreground="{Binding StatusFg}"/>
                                            </StackPanel>
                                        </Border>
                                    </Grid>
                                </DataTemplate>
                            </ListBox.ItemTemplate>
                        </ListBox>
                    </Grid>
                </TabItem>

                <!-- STEP 4: SYSTEM TWEAKS & DNS -->
                <TabItem Header="System Tweaks &amp; DNS">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>

                        <DockPanel Grid.Row="0" Margin="0,0,0,8">
                            <TextBlock x:Name="TxtTweakSelectionCount" DockPanel.Dock="Right" Text="0 selected" VerticalAlignment="Center" Foreground="#34D399" FontWeight="SemiBold" FontSize="12.5"/>
                            <TextBlock Tag="loc:LblStep4Title" Text="Step 4: System Tweaks &amp; DNS Configuration" FontSize="16" FontWeight="SemiBold" Foreground="#FFFFFF" VerticalAlignment="Center"/>
                        </DockPanel>

                        <Grid Grid.Row="1" Margin="0,0,0,10">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <StackPanel Grid.Column="0" Orientation="Horizontal">
                                <Grid Width="180" Margin="0,0,8,0">
                                    <TextBox x:Name="TxtTweakSearch" Style="{StaticResource DarkTextBox}" Width="180"/>
                                    <TextBlock x:Name="HintTweakSearch" Tag="loc:LblSearchPlaceholder" Text="Search..." IsHitTestVisible="False" Foreground="#71717A" VerticalAlignment="Center" Margin="28,0,0,0"/>
                                </Grid>
                                <ComboBox x:Name="CmbTweakCategory" Style="{StaticResource DarkComboBox}" Width="150" ItemTemplate="{StaticResource DisplayItemTemplate}"/>
                                <CheckBox x:Name="ChkTweaksSelectedOnly" VerticalAlignment="Center" Margin="10,0,0,0">
                                    <TextBlock Tag="loc:ChkAppsSelectedOnly" Text="Selected only" Foreground="#D4D4D8" FontSize="12"/>
                                </CheckBox>
                            </StackPanel>
                            <StackPanel Grid.Column="1" Orientation="Horizontal">
                                <Button x:Name="BtnTweaksSelectVisible" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnSelectVisible" Content="Select Visible" Margin="0,0,5,0"/>
                                <Button x:Name="BtnTweaksRec" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnSelectRecommended" Content="Recommended" Margin="0,0,5,0"/>
                                <Button x:Name="BtnTweaksClear" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnClearSelection" Content="Clear" Margin="0,0,5,0"/>
                                <Button x:Name="BtnTweaksScan" Style="{StaticResource SecondaryBtn}" Tag="tip:TipRescan" Width="32" Padding="0" Margin="0,0,5,0">
                                    <TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" HorizontalAlignment="Center"/>
                                </Button>
                                <Button x:Name="BtnTweaksRevert" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnRevertSelected" Content="Revert Selected"/>
                            </StackPanel>
                        </Grid>

                        <Border Grid.Row="2" Background="#1A1A1E" BorderBrush="#2C2C33" BorderThickness="1,1,1,0" CornerRadius="6,6,0,0" Padding="12,7">
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="27"/>
                                    <ColumnDefinition Width="275"/>
                                    <ColumnDefinition Width="125"/>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="115"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="1" Tag="loc:ColName" Text="NAME" Style="{StaticResource ColHdrText}"/>
                                <TextBlock Grid.Column="2" Tag="loc:ColCategory" Text="CATEGORY" Style="{StaticResource ColHdrText}"/>
                                <TextBlock Grid.Column="3" Tag="loc:ColDescription" Text="DESCRIPTION" Style="{StaticResource ColHdrText}"/>
                                <TextBlock Grid.Column="4" Tag="loc:ColStatus" Text="STATUS" Style="{StaticResource ColHdrText}" Margin="0" HorizontalAlignment="Right"/>
                            </Grid>
                        </Border>

                        <ListBox x:Name="LstTweaks" Grid.Row="3" Style="{StaticResource DarkListBox}">
                            <ListBox.ItemTemplate>
                                <DataTemplate>
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="27"/>
                                            <ColumnDefinition Width="275"/>
                                            <ColumnDefinition Width="125"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="115"/>
                                        </Grid.ColumnDefinitions>
                                        <CheckBox Grid.Column="0" IsChecked="{Binding IsSelected, Mode=TwoWay}"/>
                                        <TextBlock Grid.Column="1" Text="{Binding Title}" FontWeight="SemiBold" Foreground="#F4F4F5" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                        <TextBlock Grid.Column="2" Text="{Binding CategoryDisplay}" Foreground="#A1A1AA" FontSize="12" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                        <TextBlock Grid.Column="3" Text="{Binding Description}" Foreground="#9CA3AF" FontSize="12" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                        <Border Grid.Column="4" Background="{Binding StateBg}" CornerRadius="4" Padding="8,2" HorizontalAlignment="Right" VerticalAlignment="Center">
                                            <StackPanel Orientation="Horizontal">
                                                <Ellipse Width="6" Height="6" Fill="{Binding StateDot}" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                                <TextBlock Text="{Binding StateLabel}" FontSize="11" FontWeight="Medium" Foreground="{Binding StateFg}"/>
                                            </StackPanel>
                                        </Border>
                                    </Grid>
                                </DataTemplate>
                            </ListBox.ItemTemplate>
                        </ListBox>

                        <Border Grid.Row="4" Style="{StaticResource CardBorder}" Margin="0,10,0,0" Padding="12,9">
                            <DockPanel>
                                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                                    <Button x:Name="BtnResetDns" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnResetDns" Content="Reset DHCP" Margin="0,0,6,0"/>
                                    <Button x:Name="BtnRestartExplorer" Style="{StaticResource SecondaryBtn}" Tag="loc:BtnRestartExplorer" Content="Restart Explorer"/>
                                </StackPanel>
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                    <TextBlock Text="&#xE968;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="#4CC2FF" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                    <TextBlock Tag="loc:LblDnsTitle" Text="DNS &amp; Network" FontWeight="SemiBold" VerticalAlignment="Center" Margin="0,0,12,0"/>
                                    <ComboBox x:Name="CmbDnsProvider" Style="{StaticResource DarkComboBox}" Width="260" ItemTemplate="{StaticResource DisplayItemTemplate}"/>
                                </StackPanel>
                            </DockPanel>
                        </Border>
                    </Grid>
                </TabItem>

                <!-- STEP 5: REVIEW & APPLY -->
                <TabItem Header="Review &amp; Apply">
                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                        <StackPanel MaxWidth="980" HorizontalAlignment="Stretch">
                            <DockPanel Margin="0,0,0,12">
                                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                                    <Button x:Name="BtnReviewCopySummary" Style="{StaticResource SecondaryBtn}" Height="30" Padding="10,0" Tag="loc:BtnCopySummary" Content="Copy Summary" Margin="0,0,6,0"/>
                                    <Button x:Name="BtnReviewLoadCfg" Style="{StaticResource SecondaryBtn}" Height="30" Padding="10,0" Tag="loc:BtnLoadConfig" Content="Load Profile" Margin="0,0,6,0"/>
                                    <Button x:Name="BtnReviewSaveCfg" Style="{StaticResource SecondaryBtn}" Height="30" Padding="10,0" Tag="loc:BtnSaveConfig" Content="Save Profile"/>
                                </StackPanel>
                                <StackPanel>
                                    <TextBlock Tag="loc:StepReviewTitle" Text="Review &amp; Apply" FontSize="17" FontWeight="SemiBold" Foreground="#FFFFFF"/>
                                    <TextBlock Tag="loc:ReviewSubtitle" Text="Review everything queued across each step before applying changes to Windows." FontSize="12.5" Foreground="#A1A1AA" Margin="0,3,0,0"/>
                                </StackPanel>
                            </DockPanel>

                            <UniformGrid Columns="2" Margin="0,0,0,12">
                                <Border Style="{StaticResource CardBorder}" Margin="0,0,6,10" Padding="14">
                                    <StackPanel>
                                        <DockPanel Margin="0,0,0,6">
                                            <TextBlock x:Name="TxtReviewAppsCount" DockPanel.Dock="Right" Text="0 queued" FontSize="11.5" FontWeight="SemiBold" Foreground="#4CC2FF"/>
                                            <StackPanel Orientation="Horizontal">
                                                <TextBlock Text="&#xE71D;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="#4CC2FF" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                                <TextBlock Tag="loc:ReviewAppsHeader" Text="Applications to Install" FontWeight="SemiBold" FontSize="13.5"/>
                                            </StackPanel>
                                        </DockPanel>
                                        <TextBlock x:Name="TxtReviewAppsList" Text="None selected" Foreground="#A1A1AA" FontSize="12" TextWrapping="Wrap"/>
                                    </StackPanel>
                                </Border>

                                <Border Style="{StaticResource CardBorder}" Margin="6,0,0,10" Padding="14">
                                    <StackPanel>
                                        <DockPanel Margin="0,0,0,6">
                                            <TextBlock x:Name="TxtReviewGpuCount" DockPanel.Dock="Right" Text="0 queued" FontSize="11.5" FontWeight="SemiBold" Foreground="#A78BFA"/>
                                            <StackPanel Orientation="Horizontal">
                                                <TextBlock Text="&#xE7F4;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="#A78BFA" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                                <TextBlock Tag="loc:ReviewGpuHeader" Text="GPU Tools &amp; Runtimes" FontWeight="SemiBold" FontSize="13.5"/>
                                            </StackPanel>
                                        </DockPanel>
                                        <TextBlock x:Name="TxtReviewGpuList" Text="None selected" Foreground="#A1A1AA" FontSize="12" TextWrapping="Wrap"/>
                                    </StackPanel>
                                </Border>

                                <Border Style="{StaticResource CardBorder}" Margin="0,0,6,0" Padding="14">
                                    <StackPanel>
                                        <DockPanel Margin="0,0,0,6">
                                            <TextBlock x:Name="TxtReviewCleanupCount" DockPanel.Dock="Right" Text="0 queued" FontSize="11.5" FontWeight="SemiBold" Foreground="#FBBF24"/>
                                            <StackPanel Orientation="Horizontal">
                                                <TextBlock Text="&#xE74D;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="#FBBF24" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                                <TextBlock Tag="loc:ReviewCleanupHeader" Text="Apps to Remove" FontWeight="SemiBold" FontSize="13.5"/>
                                            </StackPanel>
                                        </DockPanel>
                                        <TextBlock x:Name="TxtReviewCleanupList" Text="None selected" Foreground="#A1A1AA" FontSize="12" TextWrapping="Wrap"/>
                                    </StackPanel>
                                </Border>

                                <Border Style="{StaticResource CardBorder}" Margin="6,0,0,0" Padding="14">
                                    <StackPanel>
                                        <DockPanel Margin="0,0,0,6">
                                            <TextBlock x:Name="TxtReviewTweaksCount" DockPanel.Dock="Right" Text="0 queued" FontSize="11.5" FontWeight="SemiBold" Foreground="#34D399"/>
                                            <StackPanel Orientation="Horizontal">
                                                <TextBlock Text="&#xE713;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="#34D399" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                                <TextBlock Tag="loc:ReviewTweaksHeader" Text="System Tweaks &amp; DNS" FontWeight="SemiBold" FontSize="13.5"/>
                                            </StackPanel>
                                        </DockPanel>
                                        <TextBlock x:Name="TxtReviewTweaksList" Text="None selected" Foreground="#A1A1AA" FontSize="12" TextWrapping="Wrap"/>
                                    </StackPanel>
                                </Border>
                            </UniformGrid>

                            <Border x:Name="BorderReviewAdminWarn" Background="#2A2013" BorderBrush="#784F16" BorderThickness="1" CornerRadius="8" Padding="12,9" Margin="0,0,0,10" Visibility="Collapsed">
                                <DockPanel>
                                    <Button x:Name="BtnReviewElevate" DockPanel.Dock="Right" Style="{StaticResource SecondaryBtn}" Height="28" Padding="10,0" Margin="10,0,0,0" Visibility="Collapsed" Tag="loc:BtnRestartAsAdmin" Content="Restart as Admin"/>
                                    <TextBlock Tag="loc:ReviewAdminWarnText" Text="Running without Administrator privileges. System policies, OneDrive removal, DNS updates, and Restore Points require elevation." Foreground="#FDE68A" FontSize="12" TextWrapping="Wrap" VerticalAlignment="Center"/>
                                </DockPanel>
                            </Border>

                            <Border Style="{StaticResource CardBorder}" Padding="14,12" Margin="0,0,0,10">
                                <DockPanel>
                                    <Button x:Name="BtnApplyAllSetup" DockPanel.Dock="Right" Style="{StaticResource PrimaryBtn}" Height="38" Padding="20,0" Content="Apply Setup" VerticalAlignment="Center"/>
                                    <StackPanel VerticalAlignment="Center">
                                        <CheckBox x:Name="ChkRestorePoint" IsChecked="True" Margin="0,0,0,6">
                                            <TextBlock Tag="loc:OptCreateRestorePoint" Text="Create a System Restore Point before making changes (Recommended)" Foreground="#E4E4E7" FontSize="12.5"/>
                                        </CheckBox>
                                        <CheckBox x:Name="ChkRestartExplorer">
                                            <TextBlock Tag="loc:OptRestartExplorer" Text="Restart Windows Explorer after applying system tweaks" Foreground="#E4E4E7" FontSize="12.5"/>
                                        </CheckBox>
                                    </StackPanel>
                                </DockPanel>
                            </Border>

                            <Border x:Name="BorderReviewResult" Background="#16261D" BorderBrush="#235334" BorderThickness="1" CornerRadius="8" Padding="14,10" Visibility="Collapsed">
                                <StackPanel>
                                    <TextBlock x:Name="TxtReviewResultTitle" Text="Setup Completed" FontWeight="SemiBold" FontSize="13.5" Foreground="#86EFAC"/>
                                    <TextBlock x:Name="TxtReviewResultDetail" Text="" FontSize="12" Foreground="#D4D4D8" Margin="0,2,0,0" TextWrapping="Wrap"/>
                                </StackPanel>
                            </Border>
                        </StackPanel>
                    </ScrollViewer>
                </TabItem>
            </TabControl>
        </Grid>

        <!-- WIZARD BOTTOM STEP NAVIGATION BAR (Collapsed on Home, Visible on Steps 1..5) -->
        <Border x:Name="WizardNavBar" Grid.Row="2" Background="#18181B" BorderBrush="#28282F" BorderThickness="0,1,0,0" Padding="18,8" Visibility="Collapsed">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <StackPanel Grid.Column="0" Orientation="Horizontal">
                    <Button x:Name="BtnWizardBack" Style="{StaticResource SecondaryBtn}" Height="32" Padding="12,0" Margin="0,0,6,0">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE72B;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,1,6,0" VerticalAlignment="Center"/>
                            <TextBlock Tag="loc:BtnWizardBack" Text="Back" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Button>
                    <Button x:Name="BtnWizardHome" Style="{StaticResource SecondaryBtn}" Height="32" Padding="10,0">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE80F;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,0,6,0" VerticalAlignment="Center"/>
                            <TextBlock Tag="loc:BtnWizardHome" Text="Home" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Button>
                </StackPanel>

                <StackPanel Grid.Column="1" HorizontalAlignment="Center" VerticalAlignment="Center">
                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,0,0,4">
                        <Ellipse x:Name="StepDot1" Width="8" Height="8" Margin="4,0" Fill="#3B3B45" Cursor="Hand"/>
                        <Ellipse x:Name="StepDot2" Width="8" Height="8" Margin="4,0" Fill="#3B3B45" Cursor="Hand"/>
                        <Ellipse x:Name="StepDot3" Width="8" Height="8" Margin="4,0" Fill="#3B3B45" Cursor="Hand"/>
                        <Ellipse x:Name="StepDot4" Width="8" Height="8" Margin="4,0" Fill="#3B3B45" Cursor="Hand"/>
                        <Ellipse x:Name="StepDot5" Width="8" Height="8" Margin="4,0" Fill="#3B3B45" Cursor="Hand"/>
                    </StackPanel>
                    <TextBlock x:Name="TxtWizardStepLabel" Text="Step 1 of 5" FontSize="11.5" Foreground="#A1A1AA" HorizontalAlignment="Center"/>
                </StackPanel>

                <Button x:Name="BtnWizardNext" Grid.Column="2" Style="{StaticResource PrimaryBtn}" Height="32" Padding="16,0">
                    <StackPanel Orientation="Horizontal">
                        <TextBlock Tag="loc:BtnWizardNext" Text="Next" VerticalAlignment="Center"/>
                        <TextBlock Text="&#xE72A;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="7,1,0,0" VerticalAlignment="Center"/>
                    </StackPanel>
                </Button>
            </Grid>
        </Border>

        <!-- SLIM COLLAPSIBLE STATUS & LOG CONSOLE -->
        <Border Grid.Row="3" Background="#141416" BorderBrush="#28282F" BorderThickness="0,1,0,0" Padding="18,6">
            <StackPanel>
                <DockPanel>
                    <Button x:Name="BtnToggleLogs" DockPanel.Dock="Right" Style="{StaticResource SecondaryBtn}" Height="26" Padding="10,2" Tag="loc:BtnShowLogs" Content="Logs" Margin="8,0,0,0"/>
                    <Button x:Name="BtnCancelSetup" DockPanel.Dock="Right" Style="{StaticResource SecondaryBtn}" Height="26" Padding="10,2" Visibility="Collapsed" Tag="loc:BtnCancelSetup" Content="Cancel" Foreground="#FCA5A5" BorderBrush="#7F1D1D" Margin="8,0,0,0"/>
                    <ProgressBar x:Name="ProgressBar" DockPanel.Dock="Right" Width="170" Height="5" Visibility="Collapsed" VerticalAlignment="Center" Foreground="#4CC2FF" Background="#25252B"/>
                    <TextBlock x:Name="StatusText" Tag="loc:StatusReady" Text="Ready" FontWeight="Medium" Foreground="#A1A1AA" VerticalAlignment="Center" FontSize="12"/>
                </DockPanel>
                <Border x:Name="BorderLogContainer" Margin="0,6,0,0" Visibility="Collapsed" Background="#111113" BorderBrush="#28282F" BorderThickness="1" CornerRadius="4">
                    <StackPanel>
                        <DockPanel Background="#16161A" Margin="0,0,0,2" LastChildFill="False">
                            <Button x:Name="BtnClearLogs" DockPanel.Dock="Right" Style="{StaticResource SecondaryBtn}" Height="22" Padding="8,0" Margin="4,3,4,3" FontSize="11" Tag="loc:BtnClearLogs" Content="Clear"/>
                            <Button x:Name="BtnCopyLogs" DockPanel.Dock="Right" Style="{StaticResource SecondaryBtn}" Height="22" Padding="8,0" Margin="4,3,0,3" FontSize="11" Tag="loc:BtnCopyLogs" Content="Copy"/>
                            <Button x:Name="BtnOpenLogFile" DockPanel.Dock="Right" Style="{StaticResource SecondaryBtn}" Height="22" Padding="8,0" Margin="4,3,0,3" FontSize="11" Tag="loc:BtnOpenLogFile" Content="Open Log File"/>
                        </DockPanel>
                        <TextBox x:Name="LogBox" Height="110" BorderThickness="0"
                                 IsReadOnly="True" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                                 Background="#111113" Foreground="#A1A1AA"
                                 FontFamily="Consolas" FontSize="11" Padding="6"/>
                    </StackPanel>
                </Border>
            </StackPanel>
        </Border>
    </Grid>
</Window>

'@
# WinForge Main Entrypoint - Dedicated STA UI Runspace & Headless Execution (WinUtil Architecture)

if (-not $sync.IsCompiled) {
    $rootDir = Split-Path -Parent $PSScriptRoot
    if (-not $sync) {
        $sync = [Hashtable]::Synchronized(@{})
        $sync.RequestedLocale = $Locale
        $sync.configs = @{}
        $logDir = Join-Path $env:TEMP "WinForge"
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }
        $sync.LogFile = Join-Path $logDir "winforge.log"
    }

    $funcFiles = Get-ChildItem -Path (Join-Path $rootDir "functions") -Filter "*.ps1" | Sort-Object Name
    foreach ($f in $funcFiles) {
        . $f.FullName
    }

    $cfgFiles = Get-ChildItem -Path (Join-Path $rootDir "config") -Filter "*.json"
    foreach ($c in $cfgFiles) {
        $raw = [System.IO.File]::ReadAllText($c.FullName, [System.Text.Encoding]::UTF8)
        $sync.configs[$c.BaseName] = $raw | ConvertFrom-Json
    }

    $assetsObj = [ordered]@{
        LogoPng   = ""
        HeaderJpg = ""
        LogoIco   = ""
    }
    $logoPngPath = Join-Path $rootDir "assets\winforge_logo.png"
    $hdrJpgPath  = Join-Path $rootDir "assets\winforge_header_opt.jpg"
    $icoPath     = Join-Path $rootDir "assets\winforge.ico"
    if (Test-Path $logoPngPath) { $assetsObj.LogoPng = [Convert]::ToBase64String([IO.File]::ReadAllBytes($logoPngPath)) }
    if (Test-Path $hdrJpgPath)  { $assetsObj.HeaderJpg = [Convert]::ToBase64String([IO.File]::ReadAllBytes($hdrJpgPath)) }
    if (Test-Path $icoPath)     { $assetsObj.LogoIco = [Convert]::ToBase64String([IO.File]::ReadAllBytes($icoPath)) }
    $sync.configs.assets = [pscustomobject]$assetsObj

    $sync.XamlText = [System.IO.File]::ReadAllText((Join-Path $rootDir "xaml\MainWindow.xaml"), [System.Text.Encoding]::UTF8)
}

if ($sync.LogFile) {
    $null = Initialize-WinForgeLogRotation -LogPath $sync.LogFile
}

function Invoke-WinForgeHeadlessPlan {
    param(
        [string[]]$Apps = @(),
        [string[]]$Tweaks = @(),
        [string[]]$DebloatIds = @(),
        [bool]$DebloatSafe = $false,
        [bool]$OneDrive = $false,
        [string]$Dns = "__KEEP__",
        [switch]$DryRun,
        [switch]$Revert,
        [switch]$SkipRestorePoint
    )
    $tweakAction = if ($Revert) { "Revert" } else { "Apply" }
    $targetDebloat = @($DebloatIds | Where-Object { $_ })
    if ($targetDebloat.Count -eq 0 -and $DebloatSafe) {
        $targetDebloat = @($sync.configs.appx_debloat | Where-Object { $_.SelectedByDefault } | ForEach-Object { $_.PackageId })
    }
    if ($DryRun) {
        $appList = @($Apps | Where-Object { $_ })
        $twList = @($Tweaks | Where-Object { $_ })
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] Previewing plan without modifying Windows (TweakAction=$tweakAction):"
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] Apps ($($appList.Count)): $($appList -join ', ')"
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] Tweaks ($($twList.Count) - $tweakAction): $($twList -join ', ')"
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] Cleanup Appx ($($targetDebloat.Count)): $($targetDebloat -join ', ') | OneDrive=$OneDrive | DNS=$Dns"
        return
    }
    if (-not $SkipRestorePoint -and (Test-WinForgeAdmin)) {
        $null = New-WinForgeRestorePoint
    }
    if (-not $Revert -and $Apps -and $Apps.Count -gt 0) { $null = Install-WinForgeApps -AppIds $Apps }
    if ($Tweaks -and $Tweaks.Count -gt 0) {
        foreach ($twId in $Tweaks) {
            $tw = $sync.configs.tweaks | Where-Object { $_.Id -eq $twId } | Select-Object -First 1
            if ($tw) { $null = Invoke-WinForgeTweak -Tweak $tw -Action $tweakAction }
        }
        if (Get-Command Send-WinForgeShellSettingChange -ErrorAction SilentlyContinue) {
            Send-WinForgeShellSettingChange
        }
    }
    if (-not $Revert) {
        if ($Dns -eq "__DHCP__") {
            $null = Invoke-WinForgePhysicalAdaptersDns -Reset
        } elseif ($Dns -and $Dns -ne "__KEEP__") {
            $null = Invoke-WinForgePhysicalAdaptersDns -ProviderName $Dns
        }
        if ($targetDebloat.Count -gt 0) { $null = Remove-WinForgeAppxPackages -PackageIds $targetDebloat }
        if ($OneDrive) { $null = Invoke-WinForgeOneDriveUninstall }
    }
}

if ($Help) {
    Write-Host @"
WinForge CLI Usage:
  .\WinForge.ps1                                              Launch WPF Wizard GUI
  .\WinForge.ps1 -ListPresets                                 List built-in setup presets
  .\WinForge.ps1 -Headless -Preset DeveloperWorkstation         Apply Developer preset headlessly
  .\WinForge.ps1 -Headless -Preset EssentialFresh -DryRun     Preview Standard preset safely
  .\WinForge.ps1 -Headless -Preset EssentialFresh -Revert     Revert tweaks in a preset
  .\WinForge.ps1 -Headless -Config .\profile.json             Apply custom JSON profile
  Flags: -Locale <code> | -SkipRestorePoint | -NoElevation | -Help
"@
    if ($env:WINFORGE_HEADLESS_CHILD -eq "1" -or $script:WinForgeIsFileProcess) { exit 0 }
    return
}

if ($ListPresets) {
    foreach ($pk in @("EssentialFresh", "DeveloperWorkstation")) {
        $pr = Resolve-WinForgePreset -PresetKey $pk
        if ($pr) {
            Write-Host ("{0,-22} Apps: {1,3}  Tweaks: {2,3}  CleanupSafe: {3}" -f $pk, $pr.Apps.Count, $pr.Tweaks.Count, [bool]$pr.DebloatDefaultSafe)
        }
    }
    if ($env:WINFORGE_HEADLESS_CHILD -eq "1" -or $script:WinForgeIsFileProcess) { exit 0 }
    return
}

# Headless CLI Execution Mode
if ($Headless -or $Preset -or $Config -or $DryRun -or $Revert) {
    $sync.CurrentLocale = Resolve-WinForgeLocale -RequestedLocale $Locale
    Write-WinForgeLog -Component "Headless" -Message "Starting headless WinForge execution (Locale: $($sync.CurrentLocale), DryRun: $([bool]$DryRun), Revert: $([bool]$Revert))..."

    $targetPreset = if ($Preset) { $Preset } elseif (($DryRun -or $Revert) -and -not $Config) { "EssentialFresh" } else { "" }
    if ($targetPreset) {
        $pObj = Resolve-WinForgePreset -PresetKey $targetPreset
        if (-not $pObj) { throw "Unknown preset '$targetPreset'." }
        Invoke-WinForgeHeadlessPlan -Apps ([string[]]$pObj.Apps) -Tweaks ([string[]]$pObj.Tweaks) -DebloatSafe ([bool]$pObj.DebloatDefaultSafe) -DryRun:$DryRun -Revert:$Revert -SkipRestorePoint:$SkipRestorePoint
    }

    if ($Config) {
        $cfgObj = [System.IO.File]::ReadAllText($Config, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if (-not $Locale -and $cfgObj.PSObject.Properties["Locale"] -and $cfgObj.Locale) {
            $sync.CurrentLocale = Resolve-WinForgeLocale -RequestedLocale ([string]$cfgObj.Locale)
        }
        $cfgDns = if ($cfgObj.PSObject.Properties["Dns"] -and $cfgObj.Dns) { [string]$cfgObj.Dns } else { "__KEEP__" }
        $cfgOd = [bool]($cfgObj.PSObject.Properties["OneDrive"] -and $cfgObj.OneDrive)
        Invoke-WinForgeHeadlessPlan -Apps ([string[]]$cfgObj.Apps) -Tweaks ([string[]]$cfgObj.Tweaks) -DebloatIds ([string[]]$cfgObj.Debloat) -OneDrive $cfgOd -Dns $cfgDns -DryRun:$DryRun -Revert:$Revert -SkipRestorePoint:$SkipRestorePoint
    }
    Write-WinForgeLog -Level "OK" -Component "Headless" -Message "Headless run completed."
    if ($env:WINFORGE_HEADLESS_CHILD -eq "1" -or $script:WinForgeIsFileProcess) { exit 0 }
    return
}

# Build dedicated STA Runspace for the WPF UI (WinUtil pattern: works from MTA, STA, or in-memory iex!)
function New-WinForgeUISessionState {
    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $iss.Variables.Add((New-Object System.Management.Automation.Runspaces.SessionStateVariableEntry("sync", $sync, "Shared state")))
    $funcs = Get-ChildItem Function:\ | Where-Object {
        $_.Name -like "*-WinForge*" -or $_.Name -eq "Show-WinForgeUI"
    }
    foreach ($f in $funcs) {
        $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry($f.Name, $f.Definition)))
    }
    return $iss
}

$uiFailed = $false
$sync.UIRunspace = [runspacefactory]::CreateRunspace($Host, (New-WinForgeUISessionState))
$sync.UIRunspace.ApartmentState = "STA"
$sync.UIRunspace.ThreadOptions = "ReuseThread"
$sync.UIRunspace.Open()

$uiShell = [powershell]::Create()
$uiShell.Runspace = $sync.UIRunspace
[void]$uiShell.AddScript({
    try {
        Show-WinForgeUI
    } catch {
        $errMsg = "WinForge failed to start: $($_.Exception.Message)"
        Write-WinForgeLog -Level "ERROR" -Component "UI" -Message $errMsg
        try {
            Add-Type -AssemblyName PresentationFramework -ErrorAction SilentlyContinue
            [System.Windows.MessageBox]::Show($errMsg + "`n`nLog: $($sync.LogFile)", "WinForge", "OK", "Error") | Out-Null
        } catch { }
        throw
    }
})

$uiHandle = $uiShell.BeginInvoke()

while (-not $uiHandle.AsyncWaitHandle.WaitOne(250)) { }

try {
    $uiShell.EndInvoke($uiHandle) | Out-Null
} catch {
    $uiFailed = $true
    Write-WinForgeLog -Level "ERROR" -Component "UI" -Message "UI runspace stopped: $($_.Exception.Message)"
}

$uiShell.Dispose()
$sync.UIRunspace.Dispose()
$sync.Remove("UIRunspace")

Close-WinForgeRunspacePool
[System.GC]::Collect()

if ($uiFailed) {
    Write-Host "`nPress Enter to close..." -ForegroundColor Yellow
    $null = Read-Host
    $global:LASTEXITCODE = 1
    if ($script:WinForgeIsFileProcess) { exit 1 }
    return 1
}

