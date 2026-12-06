# WinForge Automation Hub - Centralized Startup Scanners, Self-Healing & Post-Action Pipelines

function Start-WinForgeAutoStartup {
    <# Launches all automatic startup telemetry, GPU diagnostics, and catalog scanners once the UI renders. #>
    Update-WinForgeTelemetry -Async
    Update-WinForgeGpuCards
    Start-WinForgeAutoTweaksScan -SmartSelect
    Start-WinForgeAutoDebloatScan -SmartSelect
    Start-WinForgeAutoAppsScan -SmartSelect
}

function Resolve-WinForgeAutoWinget {
    <# Ensures Winget is operational before package operations, repairing automatically when unavailable. #>
    if (Test-WinForgeWinget) { return $true }
    Write-WinForgeLog -Level "WARN" -Component "Automation" -Message "Winget is not ready. Running automatic self-repair..."
    if (Repair-WinForgeWinget) { return $true }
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
    <# Scans installed Appx packages and OneDrive state in background for Step 3 cleanup. #>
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
