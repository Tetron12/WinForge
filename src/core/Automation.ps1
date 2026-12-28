# WinForge Automation Hub - Centralized Startup Scanners, Self-Healing & DNS Benchmark

function Get-WinForgeDnsRootProviders {
    <# Returns the 5 distinct root DNS resolver providers and their family mappings from dns.json. #>
    $preferredKeys = @("Cloudflare", "Google", "Quad9", "Open_DNS", "AdGuard_Ads_Trackers")
    $roots = @()
    if (-not ($sync -and $sync.configs -and $sync.configs.dns)) { return $roots }

    $dnsProps = $sync.configs.dns.PSObject.Properties
    foreach ($rk in $preferredKeys) {
        $prop = $dnsProps[$rk]
        if ($prop -and $prop.Value -and $prop.Value.Primary) {
            $prefix = ($rk -split '_')[0]
            $family = @($dnsProps.Name | Where-Object { $_ -eq $rk -or $_ -like "$prefix*" })
            $roots += [PSCustomObject]@{
                Key    = $rk
                Ip     = [string]$prop.Value.Primary
                Family = $family
            }
        }
    }
    return $roots
}

function Invoke-WinForgeDnsBenchmarkRound {
    <# Probes all 5 root DNS providers concurrently via UDP/53 (with TCP/443 fallback) and returns latency map. #>
    param(
        [object[]]$Providers = @(),
        [int]$TimeoutMs = 900
    )

    if (-not $Providers -or $Providers.Count -eq 0) { $Providers = @(Get-WinForgeDnsRootProviders) }
    $scores = @{}
    if (-not $Providers -or $Providers.Count -eq 0) { return $scores }

    [byte[]]$query = 0xAB,0xCD,0x01,0x00,0x00,0x01,0x00,0x00,0x00,0x00,0x00,0x00,
                     0x07,0x65,0x78,0x61,0x6D,0x70,0x6C,0x65,0x03,0x63,0x6F,0x6D,0x00,
                     0x00,0x01,0x00,0x01

    $pending = @()
    foreach ($p in $Providers) {
        $u = $null
        try {
            $u = New-Object System.Net.Sockets.UdpClient
            $u.Client.ReceiveTimeout = $TimeoutMs
            $u.Client.SendTimeout = $TimeoutMs
            $ep = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Parse($p.Ip), 53)
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $null = $u.Send($query, $query.Length, $ep)
            $ar = $u.BeginReceive($null, $null)
            $pending += @{ Key = $p.Key; Ip = $p.Ip; Client = $u; Async = $ar; Watch = $sw }
        } catch {
            if ($u) { $u.Close() }
            $scores[$p.Key] = -1
        }
    }

    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    foreach ($c in $pending) {
        $ms = -1
        $rem = [int][Math]::Max(1, ($deadline - [DateTime]::UtcNow).TotalMilliseconds)
        try {
            if ($c.Async.AsyncWaitHandle.WaitOne($rem)) {
                $epOut = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
                $resp = $c.Client.EndReceive($c.Async, [ref]$epOut)
                $c.Watch.Stop()
                if ($resp -and $resp.Length -ge 12) {
                    $ms = [math]::Round($c.Watch.Elapsed.TotalMilliseconds, 1)
                }
            }
        } catch { <# ICMP probe failed; fall through to TCP fallback #> $null = $_ }
        finally {
            try { $c.Client.Close() } catch { <# Best-effort socket close #> $null = $_ }
        }
        if ($ms -lt 0) {
            # TCP/443 fallback when upstream UDP/53 is blocked by firewall
            $tcp = $null
            try {
                $tcp = New-Object System.Net.Sockets.TcpClient
                $sw2 = [System.Diagnostics.Stopwatch]::StartNew()
                $ar2 = $tcp.BeginConnect($c.Ip, 443, $null, $null)
                if ($ar2.AsyncWaitHandle.WaitOne(700)) {
                    $tcp.EndConnect($ar2)
                    $sw2.Stop()
                    $ms = [math]::Round($sw2.Elapsed.TotalMilliseconds, 1)
                }
            } catch { <# TCP DNS probe timed out or was blocked #> $null = $_ }
            finally { if ($tcp) { $tcp.Close() } }
        }
        $scores[$c.Key] = $ms
    }

    return $scores
}

function Start-WinForgeAutoDnsBenchmark {
    <# Continuously measures all 5 DNS resolvers over 2 minutes in the background and recommends the fastest one. #>
    param(
        [int]$DurationSeconds = 120,
        [int]$IntervalSeconds = 10
    )

    $roots = @(Get-WinForgeDnsRootProviders)
    if ($roots.Count -eq 0) { return $null }

    $totalRounds = [Math]::Max(1, [int][Math]::Floor($DurationSeconds / [Math]::Max(1, $IntervalSeconds)))
    $sync.CancelDnsBenchmark = $true
    if ($sync.DnsBenchmarkTask) {
        try { $null = $sync.DnsBenchmarkTask.PowerShell.Stop() } catch { <# Task may already have finished #> $null = $_ }
        try { $sync.DnsBenchmarkTask.PowerShell.Dispose() } catch { <# Best-effort disposal #> $null = $_ }
        try { $sync.DnsBenchmarkTask.Runspace.Close(); $sync.DnsBenchmarkTask.Runspace.Dispose() } catch { <# Best-effort runspace cleanup #> $null = $_ }
        $sync.DnsBenchmarkTask = $null
    }
    $sync.CancelDnsBenchmark = $false
    $benchState = [Hashtable]::Synchronized(@{
        Running         = $true
        Completed       = $false
        RoundsCompleted = 0
        TotalRounds     = $totalRounds
        WinnerKey       = ""
        WinnerAvgMs     = 0.0
        AvgByKey        = @{}
        FamilyMap       = @{}
    })
    $sync.DnsBenchmark = $benchState
    foreach ($r in $roots) {
        foreach ($fk in $r.Family) { $benchState.FamilyMap[$fk] = $r.Key }
    }

    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $rs.ApartmentState = "MTA"
    $rs.ThreadOptions = "ReuseThread"
    $rs.Open()
    $rs.SessionStateProxy.SetVariable("sync", $sync)

    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs
    $probeDef = "function Invoke-WinForgeDnsBenchmarkRound { ${function:Invoke-WinForgeDnsBenchmarkRound} }"

    $null = $ps.AddScript({
        param($ProbeDef, $RootList, $Rounds, $WaitSec, $BenchState)
        try {
            . ([scriptblock]::Create($ProbeDef))
            $sums = @{}
            $cnts = @{}
            foreach ($r in $RootList) { $sums[$r.Key] = 0.0; $cnts[$r.Key] = 0 }

            for ($round = 1; $round -le $Rounds; $round++) {
                if ($sync.CancelDnsBenchmark) { break }
                $res = Invoke-WinForgeDnsBenchmarkRound -Providers $RootList -TimeoutMs 900
                $avgMap = @{}
                $bestKey = ""
                $bestMs = [double]::MaxValue

                foreach ($r in $RootList) {
                    $val = [double]$res[$r.Key]
                    if ($val -gt 0) {
                        $sums[$r.Key] += $val
                        $cnts[$r.Key]++
                    }
                    if ($cnts[$r.Key] -gt 0) {
                        $avg = [math]::Round(($sums[$r.Key] / $cnts[$r.Key]), 1)
                        $avgMap[$r.Key] = $avg
                        if ($avg -lt $bestMs) {
                            $bestMs = $avg
                            $bestKey = $r.Key
                        }
                    }
                }

                $BenchState.RoundsCompleted = $round
                $BenchState.AvgByKey = $avgMap
                if ($bestKey) {
                    $BenchState.WinnerKey = $bestKey
                    $BenchState.WinnerAvgMs = $bestMs
                }
                if (-not $sync.CancelDnsBenchmark) { $sync.DnsBenchmarkUiDirty = $true }

                if ($round -lt $Rounds -and (-not $sync.CancelDnsBenchmark)) {
                    $ticks = [int]($WaitSec * 4)
                    for ($t = 0; $t -lt $ticks; $t++) {
                        if ($sync.CancelDnsBenchmark) { break }
                        Start-Sleep -Milliseconds 250
                    }
                }
            }
        } catch { <# Benchmark cancellation or probe error terminates loop cleanly #> $null = $_ } finally {
            if ($BenchState) {
                $BenchState.Running = $false
                $BenchState.Completed = $true
            }
            if (-not $sync.CancelDnsBenchmark) { $sync.DnsBenchmarkUiDirty = $true }
        }
    }).AddArgument($probeDef).AddArgument($roots).AddArgument($totalRounds).AddArgument($IntervalSeconds).AddArgument($benchState)

    $handle = $ps.BeginInvoke()
    $sync.DnsBenchmarkTask = @{ PowerShell = $ps; Handle = $handle; Runspace = $rs }
    return $sync.DnsBenchmarkTask
}

function Select-WinForgeFastestDnsProvider {
    <# Returns the fastest measured root DNS provider key, running a single fast probe round if no benchmark winner exists yet. #>
    param([switch]$ForceProbe)

    if (-not $ForceProbe -and $sync -and $sync.DnsBenchmark -and $sync.DnsBenchmark.WinnerKey -and ([double]$sync.DnsBenchmark.WinnerAvgMs -gt 0)) {
        return [string]$sync.DnsBenchmark.WinnerKey
    }

    $roots = @(Get-WinForgeDnsRootProviders)
    if ($roots.Count -eq 0) { return "" }
    if ((Get-Command Test-WinForgeInternetConnection -ErrorAction SilentlyContinue) -and (-not (Test-WinForgeInternetConnection))) {
        return ""
    }

    $scores = Invoke-WinForgeDnsBenchmarkRound -Providers $roots -TimeoutMs 900
    $bestKey = ""
    $bestMs = [double]::MaxValue
    foreach ($r in $roots) {
        $val = if ($scores.ContainsKey($r.Key)) { [double]$scores[$r.Key] } else { -1 }
        if ($val -gt 0 -and $val -lt $bestMs) {
            $bestMs = $val
            $bestKey = [string]$r.Key
        }
    }
    if ($bestKey -and $sync) {
        if (-not $sync.DnsBenchmark) {
            $sync.DnsBenchmark = [Hashtable]::Synchronized(@{
                Running = $false; Completed = $true; RoundsCompleted = 1; TotalRounds = 1
                WinnerKey = $bestKey; WinnerAvgMs = $bestMs; AvgByKey = $scores; FamilyMap = @{}
            })
        } else {
            $sync.DnsBenchmark.WinnerKey = $bestKey
            $sync.DnsBenchmark.WinnerAvgMs = $bestMs
            $sync.DnsBenchmark.AvgByKey = $scores
        }
    }
    return $bestKey
}

function Set-WinForgeSleepPrevention {
    <# Keeps Windows awake during long unattended package installs and clears the lock cleanly afterward. #>
    param([bool]$Enable = $true)
    try {
        if (-not ([System.Management.Automation.PSTypeName]'WinForgePowerGuard').Type) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class WinForgePowerGuard {
    [DllImport("kernel32.dll")]
    public static extern uint SetThreadExecutionState(uint esFlags);
}
'@ -ErrorAction SilentlyContinue
        }
        # ES_CONTINUOUS = 0x80000000, ES_SYSTEM_REQUIRED = 0x00000001
        $flags = if ($Enable) { [uint32]2147483649 } else { [uint32]2147483648 }
        $null = [WinForgePowerGuard]::SetThreadExecutionState($flags)
        return $true
    } catch {
        return $false
    }
}

function Start-WinForgeAutoStartup {
    <# Launches fast essential startup scanners (telemetry, local GPU, apps, tweaks, cleanup); heavy tabs lazy-load on demand. #>
    Update-WinForgeTelemetry -Async
    Update-WinForgeGpuCards
    Start-WinForgeAutoTweaksScan -SmartSelect
    Start-WinForgeAutoDebloatScan -SmartSelect
    Start-WinForgeAutoAppsScan -SmartSelect
}

function Resolve-WinForgeAutoWinget {
    <# Ensures Winget is operational with fast WinINet downloads, skipping redundant source updates when index is fresh. #>
    param([switch]$SkipSourceUpdate)
    if (Test-WinForgeWinget) {
        if (Get-Command Enable-WinForgeFastWingetNetwork -ErrorAction SilentlyContinue) {
            $null = Enable-WinForgeFastWingetNetwork
        }
        if ((-not $SkipSourceUpdate) -and $sync -and (-not $sync.WingetSourceUpdated)) {
            $needsRefresh = -not (Test-WinForgeWingetSourceFresh -MaxAgeHours 12)
            if ($needsRefresh) {
                try {
                    if (Test-WinForgeInternetConnection) {
                        $global:LASTEXITCODE = 0
                        & winget.exe source update --disable-interactivity 2>$null | Out-Null
                        if ($LASTEXITCODE -eq 0) {
                            $sync.WingetSourceUpdated = $true
                        } else {
                            Write-WinForgeLog -Level "WARN" -Component "Winget" -Message "Background winget source update exited with code $LASTEXITCODE."
                        }
                    }
                } catch {
                    Write-WinForgeLog -Level "WARN" -Component "Winget" -Message "Background winget source update failed: $($_.Exception.Message)"
                }
            } else {
                $sync.WingetSourceUpdated = $true
            }
        }
        return $true
    }
    Write-WinForgeLog -Level "WARN" -Component "Automation" -Message "Winget is not ready. Running automatic self-repair..."
    if (Repair-WinForgeWinget) {
        if (Get-Command Enable-WinForgeFastWingetNetwork -ErrorAction SilentlyContinue) {
            $null = Enable-WinForgeFastWingetNetwork
        }
        if ($sync) { $sync.WingetSourceUpdated = $true }
        return $true
    }
    Write-WinForgeLog -Level "ERROR" -Component "Automation" -Message "Automatic Winget repair failed; winget.exe remains unavailable."
    return $false
}

function Test-WinForgeExplorerRestartRequired {
    <# Returns true when any applied or reverted tweak targets Explorer, Taskbar, or Appearance surfaces. #>
    param([object[]]$Tweaks = @())
    if (-not $Tweaks -or $Tweaks.Count -eq 0) { return $false }
    foreach ($tw in $Tweaks) {
        if ($tw -and ($tw.Category -in @("Explorer", "Taskbar", "Appearance"))) {
            return $true
        }
    }
    return $false
}

function Invoke-WinForgeAutoShellRefresh {
    <# Automatically broadcasts Windows policy/theme changes and restarts Explorer when shell tweaks changed. #>
    param(
        [object[]]$Tweaks = @(),
        [switch]$ForceExplorerRestart
    )

    Send-WinForgeShellSettingChange
    if ($ForceExplorerRestart -or (Test-WinForgeExplorerRestartRequired -Tweaks $Tweaks)) {
        Restart-WinForgeExplorer
    }
}

function Invoke-WinForgeAutoPostSetupSync {
    <# Resets manual app override state and re-runs smart catalog scanners after apply operations complete. #>
    $sync.UserTouchedApps = $false
    Start-WinForgeAutoAppsScan -SmartSelect
    Start-WinForgeAutoDebloatScan
    Start-WinForgeAutoTweaksScan
}

function Start-WinForgeAutoAppsScan {
    <# Scans installed Winget packages and native runtimes in background, optionally applying smart preset selection. #>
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
        } catch { <# Treat missing/unreadable dotnet shared folder as not installed #> $null = $_ }
        return @{ WingetSet = $wSet; ExtraInstalled = $extra; Smart = $DoSmart }
    } -OnComplete {
        param($res)
        Set-WinForgeStepScanning -StepIndex 1 -IsScanning $false
        $installedSet = $res.WingetSet
        $sync.InstalledWingetSet = $installedSet
        $sync.InstalledWingetScanTime = [DateTime]::UtcNow
        $extraMap = if ($res.ExtraInstalled) { $res.ExtraInstalled } else { @{} }
        $doS = [bool]$res.Smart
        $pOk = Get-WinForgeStatusPalette "positive"
        $pNeu = Get-WinForgeStatusPalette "neutral"
        $pWarn = Get-WinForgeStatusPalette "warn"

        foreach ($item in $sync.AppItems) {
            $lookup = (Resolve-WinForgeWingetTarget -RawId $item.WingetId).LookupId
            $isInst = ($lookup -and $installedSet.Contains($lookup)) -or [bool]$extraMap[$item.Id]
            $item.IsInstalled = [bool]$isInst
            if ($item.PSObject.Properties["CardTooltip"]) {
                $sep = [char]0x00B7
                $item.CardTooltip = "$($item.Name) $sep $($item.WingetId)`n$($item.CategoryDisplay)`n`n$($item.Description)"
            }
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
        }
        Sync-WinForgeRuntimeSelection -FromApps
        if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Auto-detected $($installedSet.Count) installed Winget packages."
    }
}

function Start-WinForgeAutoDebloatScan {
    <# Scans installed Appx packages and top system cleanup targets in background for Step 3. #>
    param([switch]$SmartSelect)
    Set-WinForgeStepScanning -StepIndex 3 -IsScanning $true
    $doSmart = [bool]$SmartSelect
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ DoSmart = $doSmart } -ScriptBlock {
        param([bool]$DoSmart)
        return @{
            Set            = (Get-WinForgeInstalledAppxSet)
            HasOneDrive    = (Test-WinForgeOneDrivePresent)
            HasEdge        = (Test-WinForgeEdgePresent)
            HasDefender    = (Test-WinForgeDefenderActive)
            DefenderTamper = (Test-WinForgeDefenderTamperProtected)
            HasXbox        = (Test-WinForgeXboxPresent)
            Smart          = $DoSmart
        }
    } -OnComplete {
        param($res)
        Set-WinForgeStepScanning -StepIndex 3 -IsScanning $false
        $set = $res.Set
        $sync.InstalledAppxSet = $set
        $sync.OneDrivePresent         = [bool]$res.HasOneDrive
        $sync.EdgePresent             = [bool]$res.HasEdge
        $sync.DefenderActive          = [bool]$res.HasDefender
        $sync.DefenderTamperProtected = [bool]$res.DefenderTamper
        $sync.XboxPresent             = [bool]$res.HasXbox
        Sync-WinForgeTopCleanupBadges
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
        if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Auto-scanned Appx packages ($presentCount catalog matches present)."
    }
}

function Start-WinForgeAutoTweaksScan {
    <# Evaluates current registry tweak state in background for Step 4 and refreshes profile counters. #>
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
        if ($doS -and (-not $sync.UserOverrodeSelections)) {
            Set-WinForgeDefaultSelections -InitialSync
        } else {
            if ($doS) {
                foreach ($t in $sync.TweakItems) {
                    if ($t.StateKey -eq "StatusApplied") { $t.IsSelected = $false }
                }
            }
        }
        if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        Write-WinForgeLog -Level "OK" -Component "Tweaks" -Message "Auto-scanned $($sync.TweakItems.Count) registry tweaks ($appliedCount already applied)."
    }
}
