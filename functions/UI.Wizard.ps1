# WinForge UI Wizard & Orchestration - Step Navigation, Home Profiles, Localization Sync, Review & Apply

function Test-WinForgeStepReady {
    <# Allows Steps 0..4 to open immediately for browsing while Step 5 waits for active catalog scans (1,3,4) to settle. #>
    param([int]$StepIndex)

    if (-not $sync.StepScanning -or $StepIndex -lt 5) { return $true }
    foreach ($k in @(1, 3, 4)) {
        if ($sync.StepScanning[$k]) { return $false }
    }
    return $true
}

function Set-WinForgeExpressHomeView {
    <# Switches Home (Step 0) between profile selection and the Express 1/2 Optional Windows Components view. #>
    param([bool]$ShowModules = $false)
    if ($sync) { $sync.InExpressModulesView = $ShowModules }
    if (-not ($sync -and $sync.Controls)) { return }
    if ($sync.Controls["GridHomeMain"]) {
        $sync.Controls["GridHomeMain"].Visibility = if ($ShowModules) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($sync.Controls["GridHomeExpressModules"]) {
        $sync.Controls["GridHomeExpressModules"].Visibility = if ($ShowModules) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    if ($ShowModules -and (Get-Command Sync-WinForgeTopCleanupBadges -ErrorAction SilentlyContinue)) {
        Sync-WinForgeTopCleanupBadges
    }
}

function Sync-WinForgeExpressModuleChecks {
    <# Keeps Express optional component checkboxes and Step 3 queue checkboxes two-way synchronized cleanly. #>
    param([ValidateSet("Express", "Queue")][string]$Source = "Queue")
    if (-not ($sync -and $sync.Controls) -or $sync.SyncingExpressChecks) { return }
    $pairs = @(
        @{ Express = "ChkExpressOneDrive"; Queue = "ChkQueueOneDrive" },
        @{ Express = "ChkExpressEdge";     Queue = "ChkQueueRemoveEdge" },
        @{ Express = "ChkExpressDefender"; Queue = "ChkQueueDisableDefender" },
        @{ Express = "ChkExpressXbox";     Queue = "ChkQueueRemoveXbox" }
    )
    $sync.SyncingExpressChecks = $true
    try {
        foreach ($p in $pairs) {
            $eCtrl = $sync.Controls[$p.Express]
            $qCtrl = $sync.Controls[$p.Queue]
            if (-not ($eCtrl -and $qCtrl)) { continue }
            if ($Source -eq "Express") {
                $qCtrl.IsChecked = [bool]$eCtrl.IsChecked
            } else {
                $eCtrl.IsChecked = [bool]$qCtrl.IsChecked
            }
        }
    } finally {
        $sync.SyncingExpressChecks = $false
    }
    if (Get-Command Sync-WinForgeDefenderTamperBanner -ErrorAction SilentlyContinue) {
        Sync-WinForgeDefenderTamperBanner
    }
}

function Set-WinForgeExpressRecommendedDefaults {
    <# Prepares all sensible Recommended optimizations (Smart Maintenance, Bloatware, Tweaks, Ultimate Power, Hosts Guard, Auto-Fastest DNS) before user chooses Optional Modules & Apps. #>
    param([string]$ProfileKey = "EssentialFresh")
    if ([string]::IsNullOrWhiteSpace($ProfileKey) -or $ProfileKey -eq "Custom") { $ProfileKey = "EssentialFresh" }

    Set-WinForgePresetSelections -ProfileKey $ProfileKey
    $sync.SelectedSmartMaintenance = $true
    $sync.SelectedPowerPlanGuid = "ULTIMATE"
    $sync.SelectedHostsGuard = $true
    $sync.SelectedDns = "__AUTO__"

    if ($sync.TweakItems) {
        $ultTw = $sync.TweakItems | Where-Object { $_.Id -eq "WinForge_UltimatePerformance" } | Select-Object -First 1
        if ($ultTw -and $ultTw.StateKey -ne "StatusApplied") {
            $ultTw.IsSelected = $true
            Update-WinForgeTweaksView
        }
    }
    if ($sync.Controls) {
        if ($sync.Controls["ChkRestorePoint"]) { $sync.Controls["ChkRestorePoint"].IsChecked = $true }
        if ($sync.Controls["ChkPostCleanup"]) { $sync.Controls["ChkPostCleanup"].IsChecked = $true }
        if ($sync.Controls["ChkHostsGuard"]) {
            $sync.UpdatingHostsGuard = $true
            try { $sync.Controls["ChkHostsGuard"].IsChecked = $true } finally { $sync.UpdatingHostsGuard = $false }
        }
        if ($sync.Controls["CmbDnsProvider"] -and $sync.DnsItems) {
            for ($di = 0; $di -lt $sync.DnsItems.Count; $di++) {
                if ($sync.DnsItems[$di].RawKey -eq "__AUTO__") {
                    $sync.Controls["CmbDnsProvider"].SelectedIndex = $di
                    break
                }
            }
        }
        Sync-WinForgeUpdateAndPowerUi
    }
    Write-WinForgeLog -Level "OK" -Component "Profile" -Message "Prepared Recommended Express defaults for '$ProfileKey' (SmartMaint, UltimatePerf, HostsGuard, AutoDNS)."
}

function Get-WinForgeWizardStepOrder {
    <# Defines natural Win11Debloat flow order where App selection comes at the end right before Apply. #>
    return @(0, 3, 4, 2, 1, 5)
}

function Get-WinForgeAdjacentWizardStep {
    param(
        [int]$CurrentStep,
        [ValidateSet("Next", "Back")][string]$Direction = "Next"
    )
    $order = Get-WinForgeWizardStepOrder
    $idx = [Array]::IndexOf($order, $CurrentStep)
    if ($idx -lt 0) { $idx = 0 }
    if ($Direction -eq "Next") {
        $nextIdx = [Math]::Min($order.Count - 1, $idx + 1)
        return $order[$nextIdx]
    } else {
        $prevIdx = [Math]::Max(0, $idx - 1)
        return $order[$prevIdx]
    }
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
    $prevStep = if ($null -ne $sync.CurrentWizardStep) { [int]$sync.CurrentWizardStep } else { -1 }
    $sync.CurrentWizardStep = $clamped
    if (-not $sync.Controls) { return }

    if ($sync.Controls["MainTabs"]) {
        $sync.Controls["MainTabs"].SelectedIndex = $clamped
        if ($prevStep -ne $clamped) {
            try {
                $tabs = $sync.Controls["MainTabs"]
                $order = Get-WinForgeWizardStepOrder
                $prevPos = [Array]::IndexOf($order, $prevStep)
                $nextPos = [Array]::IndexOf($order, $clamped)
                $dirOffset = if ($prevStep -lt 0) { 0.0 } elseif ($prevPos -ge 0 -and $nextPos -gt $prevPos) { 16.0 } elseif ($prevPos -ge 0 -and $nextPos -lt $prevPos) { -16.0 } else { 0.0 }
                $ease = New-Object System.Windows.Media.Animation.QuadraticEase
                $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
                $dur = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(180))
                $opAnim = New-Object System.Windows.Media.Animation.DoubleAnimation 0.50, 1.0, $dur
                $opAnim.EasingFunction = $ease
                $tabs.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $opAnim)
                if ($sync.Controls["MainTabsSlide"]) {
                    if ($dirOffset -ne 0.0) {
                        $slX = New-Object System.Windows.Media.Animation.DoubleAnimation $dirOffset, 0.0, $dur
                        $slX.EasingFunction = $ease
                        $sync.Controls["MainTabsSlide"].BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $slX)
                    } else {
                        $slY = New-Object System.Windows.Media.Animation.DoubleAnimation 8.0, 0.0, $dur
                        $slY.EasingFunction = $ease
                        $sync.Controls["MainTabsSlide"].BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $slY)
                    }
                }
            } catch { }
        }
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
    $inExpressApps = [bool]($sync.IsExpressMode -and $clamped -eq 1)
    if ($sync.Controls["WizardNavAdvancedPanel"]) {
        $sync.Controls["WizardNavAdvancedPanel"].Visibility = if ($inExpressApps) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($sync.Controls["WizardNavExpressPanel"]) {
        $sync.Controls["WizardNavExpressPanel"].Visibility = if ($inExpressApps) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    if ($sync.Controls["TxtWizardNextLabel"]) {
        $nextKey = if ($inExpressApps) { "BtnExpressApplyNow" } else { "BtnWizardNext" }
        $sync.Controls["TxtWizardNextLabel"].Tag = "loc:$nextKey"
        $sync.Controls["TxtWizardNextLabel"].Text = Get-WinForgeText -Key $nextKey
    }
    if ($clamped -eq 0) {
        Set-WinForgeExpressHomeView -ShowModules ([bool]$sync.InExpressModulesView)
    }

    if ($clamped -ge 1) {
        $bc = [System.Windows.Media.BrushConverter]::new()
        $bActive = $bc.ConvertFromString("#4F90E6")
        $bDone = $bc.ConvertFromString("#2563EB")
        $bIdle = $bc.ConvertFromString("#243144")
        $stepKeyMap = @{
            1 = "StepAppsTitle"
            2 = "StepGpuTitle"
            3 = "StepCleanupTitle"
            4 = "StepTweaksTitle"
            5 = "StepReviewTitle"
        }
        $visualOrder = @(3, 4, 2, 1, 5)
        $visIdx = [Array]::IndexOf($visualOrder, $clamped)
        $visNum = if ($visIdx -ge 0) { $visIdx + 1 } else { $clamped }
        for ($i = 1; $i -le 5; $i++) {
            $stepAtPos = $visualOrder[$i - 1]
            $dot = $sync.Controls["StepDot$i"]
            if ($dot) {
                $dot.Fill = if ($i -eq $visNum) { $bActive } elseif ($i -lt $visNum) { $bDone } else { $bIdle }
                $dot.Width = if ($i -eq $visNum) { 24 } else { 8 }
                $dot.ToolTip = Get-WinForgeText -Key $stepKeyMap[$stepAtPos]
            }
        }
        if ($sync.Controls["TxtWizardStepLabel"]) {
            $sTitle = Get-WinForgeText -Key $stepKeyMap[$clamped]
            $sync.Controls["TxtWizardStepLabel"].Text = Get-WinForgeText -Key "LblWizardStep" -FormatArgs @($visNum, 5, $sTitle)
        }
        if ($clamped -eq 1 -and $sync.Controls["CmbAppCategory"]) {
            if ((-not $sync.Controls["CmbAppCategory"].ItemsSource) -and $sync.AppCatItems) {
                $sync.Controls["CmbAppCategory"].ItemsSource = $sync.AppCatItems
            }
            if ($sync.Controls["CmbAppCategory"].Items.Count -gt 0 -and $sync.Controls["CmbAppCategory"].SelectedIndex -lt 0) {
                $sync.Controls["CmbAppCategory"].SelectedIndex = 0
            }
        } elseif ($clamped -eq 2) {
            if ((-not $sync.DnsBenchmarkStarted) -and (Get-Command Start-WinForgeAutoDnsBenchmark -ErrorAction SilentlyContinue)) {
                $sync.DnsBenchmarkStarted = $true
                $null = Start-WinForgeAutoDnsBenchmark -DurationSeconds 30 -IntervalSeconds 10
            }
        } elseif ($clamped -eq 3 -and $sync.Controls["CmbDebloatRisk"]) {
            if ($sync.Controls["CmbDebloatRisk"].Items.Count -eq 0) { Sync-WinForgeUpdateAndPowerUi }
            if ($sync.Controls["CmbDebloatRisk"].Items.Count -gt 0 -and $sync.Controls["CmbDebloatRisk"].SelectedIndex -lt 0) {
                $sync.Controls["CmbDebloatRisk"].SelectedIndex = 0
            }
        } elseif ($clamped -eq 4) {
            if ($sync.Controls["CmbTweakCategory"]) {
                if ((-not $sync.Controls["CmbTweakCategory"].ItemsSource) -and $sync.TweakCatItems) {
                    $sync.Controls["CmbTweakCategory"].ItemsSource = $sync.TweakCatItems
                }
                if ($sync.Controls["CmbTweakCategory"].Items.Count -gt 0 -and $sync.Controls["CmbTweakCategory"].SelectedIndex -lt 0) {
                    $sync.Controls["CmbTweakCategory"].SelectedIndex = 0
                }
            }
            if ($sync.Controls["CmbTweakRisk"] -and $sync.Controls["CmbTweakRisk"].Items.Count -gt 0 -and $sync.Controls["CmbTweakRisk"].SelectedIndex -lt 0) {
                $sync.Controls["CmbTweakRisk"].SelectedIndex = 0
            }
            if ((-not $sync.DnsBenchmarkStarted) -and (Get-Command Start-WinForgeAutoDnsBenchmark -ErrorAction SilentlyContinue)) {
                $sync.DnsBenchmarkStarted = $true
                $null = Start-WinForgeAutoDnsBenchmark -DurationSeconds 30 -IntervalSeconds 10
            }
        } elseif ($clamped -eq 5) {
            Update-WinForgeReviewSummary
        }
        if (Get-Command Sync-WinForgeResponsiveCardGrids -ErrorAction SilentlyContinue) {
            Sync-WinForgeResponsiveCardGrids
        }
    }
    if ($sync.Controls["BtnCancelSetup"]) {
        $sync.Controls["BtnCancelSetup"].Visibility = if ($sync.IsApplyingSetup -and ($clamped -ne 5)) {
            [System.Windows.Visibility]::Visible
        } else {
            [System.Windows.Visibility]::Collapsed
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

    $wantApps = if ($sync.Controls -and $sync.Controls["ChkQuickApps"]) { [bool]$sync.Controls["ChkQuickApps"].IsChecked } else { $true }
    $wantClean = if ($sync.Controls -and $sync.Controls["ChkQuickCleanup"]) { [bool]$sync.Controls["ChkQuickCleanup"].IsChecked } else { $true }
    $wantTweaks = if ($sync.Controls -and $sync.Controls["ChkQuickTweaks"]) { [bool]$sync.Controls["ChkQuickTweaks"].IsChecked } else { $true }

    if ($sync.AppItems -and (-not ($InitialSync -and $sync.UserTouchedApps))) {
        $skipPresetApps = [bool]($sync.NoDefaultAppsInGui)
        foreach ($a in $sync.AppItems) {
            $a.IsSelected = ((-not $skipPresetApps) -and $wantApps -and ($preset.Apps -contains $a.Id) -and (-not (Test-WinForgeAppInstalled $a)))
        }
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppsView
    }
    if ($sync.TweakItems) {
        $isDesktop = ($sync.LastTelemetry -and (-not $sync.LastTelemetry.HasBattery))
        foreach ($t in $sync.TweakItems) {
            $want = $wantTweaks -and ($preset.Tweaks -contains $t.Id)
            if ($wantTweaks -and ($ProfileKey -in @("DeveloperWorkstation", "GamingLowLatency")) -and $t.Id -eq "WinForge_UltimatePerformance" -and $isDesktop) {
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
            $d.IsSelected = ($wantClean -and $preset.DebloatDefaultSafe -and $d.SelectedByDefault -and $isPres)
        }
        Update-WinForgeDebloatView
    }
    $svcModes = @{}
    if ($wantClean -and $preset.PSObject.Properties["ServiceModes"] -and $preset.ServiceModes) {
        if ($preset.ServiceModes -is [System.Collections.IDictionary]) {
            foreach ($sk in $preset.ServiceModes.Keys) {
                if ($sk -and $preset.ServiceModes[$sk]) { $svcModes[[string]$sk] = [string]$preset.ServiceModes[$sk] }
            }
        } else {
            foreach ($sp in $preset.ServiceModes.PSObject.Properties) {
                if ($sp.Name -and $sp.Value) { $svcModes[[string]$sp.Name] = [string]$sp.Value }
            }
        }
    }
    $sync["SelectedServiceModes"] = $svcModes
    if (Get-Command Update-WinForgeServicesView -ErrorAction SilentlyContinue) {
        Update-WinForgeServicesView
    }
    Write-WinForgeLog -Level "OK" -Component "Profile" -Message "Selected profile '$($preset.Name)'."
}

function Clear-WinForgeCustomSetupSelections {
    <# Resets all Apps, GPU tools/runtimes, Cleanup, Tweaks, Hostname, and Post-setup options for a clean custom slate. #>
    $sync.SelectedHomeProfile = "Custom"
    $sync.LastAppliedProfileKey = "Custom"
    $sync.UserOverrodeSelections = $true
    $sync.UserTouchedApps = $true
    $sync.IsExpressMode = $false
    $sync.InExpressModulesView = $false
    $sync.SelectedSmartMaintenance = $false
    $sync.SelectedPowerPlanGuid = ""
    $sync.SelectedHibernation = $null
    $sync.SelectedHostsGuard = $null
    $sync.SelectedDns = "__KEEP__"

    if ($sync.AppItems) {
        foreach ($a in $sync.AppItems) { $a.IsSelected = $false }
        Update-WinForgeAppsView
    }
    if ($sync.RuntimeItems) {
        foreach ($r in $sync.RuntimeItems) { $r.IsSelected = $false }
        if ($sync.Controls -and $sync.Controls["LstRuntimes"]) { $sync.Controls["LstRuntimes"].Items.Refresh() }
    }
    if ($sync.GpuCardsModel) {
        foreach ($g in $sync.GpuCardsModel) {
            $g.QueuePrimaryTool = $false
            $g.QueueDdu = $false
        }
        if ($sync.Controls -and $sync.Controls["LstGpus"]) { $sync.Controls["LstGpus"].Items.Refresh() }
    }
    if ($sync.DebloatItems) {
        foreach ($d in $sync.DebloatItems) { $d.IsSelected = $false }
        Update-WinForgeDebloatView
    }
    if ($sync.TweakItems) {
        foreach ($t in $sync.TweakItems) { $t.IsSelected = $false }
        Update-WinForgeTweaksView
        Sync-WinForgeDriverGuardCheckbox
    }
    if ($sync.Controls) {
        foreach ($chk in @("ChkQueueOneDrive", "ChkQueueRemoveEdge", "ChkQueueDisableDefender", "ChkQueueRemoveXbox", "ChkPostCleanup", "ChkPostDisableNewStartup", "ChkPostCleanShortcuts", "ChkHostsGuard", "ChkDryRunGui")) {
            if ($sync.Controls[$chk]) { $sync.Controls[$chk].IsChecked = (($chk -eq "ChkDryRunGui") -and [bool]$sync.StartInDryRun) }
        }
        if ($sync.Controls["CmbDnsProvider"] -and $sync.Controls["CmbDnsProvider"].Items.Count -gt 0) { $sync.Controls["CmbDnsProvider"].SelectedIndex = 0 }
        if ($sync.Controls["CmbUpdatePolicy"] -and $sync.Controls["CmbUpdatePolicy"].Items.Count -gt 0) { $sync.Controls["CmbUpdatePolicy"].SelectedIndex = 0 }
        if ($sync.Controls["TxtComputerName"]) { $sync.Controls["TxtComputerName"].Text = [string]$env:COMPUTERNAME }
        Update-WinForgeDebloatSelectionCount
        Sync-WinForgeDefenderTamperBanner
    }
    $sync["SelectedServiceModes"] = @{}
    if (Get-Command Update-WinForgeServicesView -ErrorAction SilentlyContinue) {
        Update-WinForgeServicesView
    }
    New-WinForgeHomeProfiles
    Write-WinForgeLog -Level "OK" -Component "Profile" -Message "Started clean-slate custom setup."
}

function New-WinForgeHomeProfiles {
    $metaMap = [ordered]@{
        "EssentialFresh"       = @{ Keys = @("PresetEssentialTitle", "PresetEssentialDesc", "PresetStandardBadge"); Icon = [char]0xE71D; Accent = "#4CC2FF"; CardSelBg = "#17202C"; Bg = "#15263B"; Border = "#255080" }
        "DeveloperWorkstation" = @{ Keys = @("PresetDevTitle",       "PresetDevDesc",       "PresetDevBadge");      Icon = [char]0xE943; Accent = "#A78BFA"; CardSelBg = "#1F1A2E"; Bg = "#231B3A"; Border = "#4C3B82" }
        "GamingLowLatency"     = @{ Keys = @("PresetGamingTitle",    "PresetGamingDesc",    "PresetGamingBadge");   Icon = [char]0xE7FC; Accent = "#34D399"; CardSelBg = "#142620"; Bg = "#152E24"; Border = "#245C46" }
        "MinimalPrivacy"       = @{ Keys = @("PresetMinimalTitle",   "PresetMinimalDesc",   "PresetMinimalBadge");  Icon = [char]0xE72E; Accent = "#FBBF24"; CardSelBg = "#272013"; Bg = "#2E2212"; Border = "#6E4D19" }
    }
    if ($sync.SelectedHomeProfile -ne "Custom" -and (-not $sync.SelectedHomeProfile -or -not $metaMap.Contains($sync.SelectedHomeProfile))) {
        $sync.SelectedHomeProfile = "EssentialFresh"
    }

    $appNameById = @{}
    if ($sync.configs -and $sync.configs.applications) {
        foreach ($appEntry in $sync.configs.applications) { $appNameById[$appEntry.Id] = $appEntry.Name }
    }
    $stdPreset = Resolve-WinForgePreset -PresetKey "EssentialFresh"
    $stdAppSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($stdPreset -and $stdPreset.Apps) {
        foreach ($sa in $stdPreset.Apps) { $null = $stdAppSet.Add($sa) }
    }

    $models = @()
    $selectedModel = $null
    foreach ($k in $metaMap.Keys) {
        $v = Resolve-WinForgePreset -PresetKey $k
        if (-not $v) { continue }
        $m = $metaMap[$k]
        $isSel = ($sync.SelectedHomeProfile -eq $k)
        $appCnt = $v.Apps.Count
        if ($sync.AppItems -and (-not ($sync.StepScanning -and $sync.StepScanning[1]))) {
            $appCnt = @($sync.AppItems | Where-Object { ($v.Apps -contains $_.Id) -and (-not (Test-WinForgeAppInstalled $_)) }).Count
        }
        $twCnt = $v.Tweaks.Count
        if ($sync.TweakItems -and (-not ($sync.StepScanning -and $sync.StepScanning[4]))) {
            $twCnt = @($sync.TweakItems | Where-Object { ($v.Tweaks -contains $_.Id) -and ($_.StateKey -ne "StatusApplied") }).Count
        }

        $orderedIds = if ($k -in @("DeveloperWorkstation", "GamingLowLatency")) {
            @($v.Apps | Where-Object { -not $stdAppSet.Contains($_) }) + @($v.Apps | Where-Object { $stdAppSet.Contains($_) })
        } else {
            @($v.Apps)
        }
        $previewIcons = @()
        foreach ($aid in ($orderedIds | Select-Object -First 7)) {
            $vis = Get-WinForgeAppVisual -AppId $aid -Category "Utilities"
            if ($vis -and $vis.ImageBytes) {
                $previewIcons += [PSCustomObject]@{
                    Id    = $aid
                    Name  = if ($appNameById[$aid]) { $appNameById[$aid] } else { $aid }
                    Image = $vis.ImageBytes
                }
            }
        }
        $extraCnt = [Math]::Max(0, $v.Apps.Count - $previewIcons.Count)

        $cardModel = [PSCustomObject]@{
            AutomationId    = "HomeProfile_$k"
            Key             = $k
            Name            = Get-WinForgeText -Key $m.Keys[0]
            Description     = Get-WinForgeText -Key $m.Keys[1]
            RoleBadge       = Get-WinForgeText -Key $m.Keys[2]
            Summary         = Get-WinForgeText -Key "LblPresetMeta" -FormatArgs @($appCnt, $twCnt)
            IconGlyph       = [string]$m.Icon
            AccentColor     = $m.Accent
            BadgeBg         = $m.Bg
            BadgeBorder     = $m.Border
            CardBg          = if ($isSel) { $m.CardSelBg } else { "#131C2C" }
            CardBorder      = if ($isSel) { $m.Accent } else { "#1F2A3D" }
            TopStripeBrush  = if ($isSel) { $m.Accent } else { "#1F2A3D" }
            HoverBorder     = $m.Accent
            RingBrush       = if ($isSel) { $m.Accent } else { "#475569" }
            DotVisibility   = if ($isSel) { "Visible" } else { "Collapsed" }
            PreviewIcons    = $previewIcons
            ExtraAppsLabel  = if ($extraCnt -gt 0) { "+$extraCnt" } else { "" }
            ExtraAppsVis    = if ($extraCnt -gt 0) { "Visible" } else { "Collapsed" }
        }
        $models += $cardModel
        if ($isSel) { $selectedModel = $cardModel }
    }

    if ($sync.Controls -and $sync.Controls["HomeProfileItems"]) {
        $sync.Controls["HomeProfileItems"].ItemsSource = $models
    }
    if ($sync.Controls -and $sync.Controls["TxtHomeSelectedMeta"]) {
        if ($selectedModel) {
            $sync.Controls["TxtHomeSelectedMeta"].Text = "$($selectedModel.Name)  -  $($selectedModel.Summary)"
            if ($sync.Controls["DotHomeSelected"]) {
                $sync.Controls["DotHomeSelected"].Fill = ([System.Windows.Media.BrushConverter]::new()).ConvertFromString($selectedModel.AccentColor)
            }
        } elseif ($sync.SelectedHomeProfile -eq "Custom") {
            $sync.Controls["TxtHomeSelectedMeta"].Text = Get-WinForgeText -Key "BtnHomeCustomSetup"
            if ($sync.Controls["DotHomeSelected"]) {
                $sync.Controls["DotHomeSelected"].Fill = ([System.Windows.Media.BrushConverter]::new()).ConvertFromString("#94A3B8")
            }
        }
    }
}

function Select-WinForgeHomeProfile {
    param(
        [Parameter(Mandatory = $true)][string]$ProfileKey,
        [switch]$InitialSync
    )
    $sync.SelectedHomeProfile = $ProfileKey
    $sync.LastAppliedProfileKey = $ProfileKey
    if ($InitialSync -or ($sync.StepScanning -and ($sync.StepScanning.Values -contains $true))) {
        $sync.UserOverrodeSelections = $false
        $sync.UserTouchedApps = $false
        New-WinForgeHomeProfiles
        Set-WinForgePresetSelections -ProfileKey $ProfileKey -InitialSync
    } else {
        New-WinForgeHomeProfiles
        Set-WinForgePresetSelections -ProfileKey $ProfileKey
    }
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
        $toolShort = switch ($primaryTool) {
            "TechPowerUp.NVCleanstall"             { "NVCleanstall" }
            "Intel.IntelDriverAndSupportAssistant" { "Intel DSA" }
            "TechPowerUp.GPU-Z"                    { "GPU-Z" }
            default                                { $primaryTool }
        }
        $btnToolLabel = if ($primaryTool -eq "TechPowerUp.GPU-Z") {
            Get-WinForgeText -Key "BtnInstallGpuDiag"
        } else {
            "$btnTool ($toolShort)"
        }
        $vStyle = switch -Regex ([string]$g.VendorName) {
            'NVIDIA' { @{ Bg = "#12261C"; Border = "#225943"; Fg = "#3DB58A" } }
            'AMD|ATI|Radeon' { @{ Bg = "#2C1619"; Border = "#7F1D1D"; Fg = "#F87171" } }
            default  { @{ Bg = "#172B47"; Border = "#284B73"; Fg = "#4F90E6" } }
        }
        $cards += [PSCustomObject]@{
            Name               = $g.Name
            VendorTag          = if ($g.VendorId) { "VEN_$($g.VendorId) / DEV_$($g.DeviceId)" } else { $g.VendorName }
            VendorAccentBg     = $vStyle.Bg
            VendorAccentBorder = $vStyle.Border
            VendorAccentFg     = $vStyle.Fg
            DriverDisplay      = if ($g.FriendlyVersion -ne $g.DriverVersion) { "$($g.FriendlyVersion) ($($g.DriverVersion))" } else { $g.DriverVersion }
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
            BtnPortalText     = $btnPortal; BtnToolText = $btnToolLabel; BtnDduText = $btnDdu
        }
    }
    $sync.GpuCardsModel = $cards
    $sync.Controls["LstGpus"].ItemsSource = $cards
}

function Sync-WinForgeDriverGuardCheckbox {
    if (-not ($sync -and $sync.Controls -and $sync.TweakItems)) { return }
    $chk = $sync.Controls["ChkBlockWuDrivers"]
    if (-not $chk) { return }
    $tw = $sync.TweakItems | Where-Object { $_.Id -eq "FC_DoNotncludeDriversinUpdates" } | Select-Object -First 1
    if ($tw) {
        $sync.UpdatingDriverGuard = $true
        try {
            $isApplied = ($tw.StateKey -eq "StatusApplied")
            $chk.IsChecked = ($tw.IsSelected -or $isApplied)
            $chk.IsEnabled = (-not $isApplied)
            if ($sync.Controls["BadgeWuDriverApplied"]) {
                $sync.Controls["BadgeWuDriverApplied"].Visibility = if ($isApplied) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
        } finally {
            $sync.UpdatingDriverGuard = $false
        }
    }
}

function New-WinForgeLocalizedRuntimes {
    if (-not ($sync.configs.gpu_drivers -and $sync.configs.gpu_drivers.CoreRuntimes)) { return }
    $pWarn = Get-WinForgeStatusPalette "warn"
    $rtReqKeyMap = @{
        "vcredist14"     = "RtReqVc64"
        "vcredist14_x86" = "RtReqVc86"
        "directx"        = "RtReqDirectX"
        "dotnet8"        = "RtReqDotnet8"
        "dotnet9"        = "RtReqDotnet9"
    }
    if (-not $sync.RuntimeItems) {
        $rtItems = @()
        foreach ($r in $sync.configs.gpu_drivers.CoreRuntimes) {
            $reqKey = $rtReqKeyMap[$r.Id]
            $reqText = if ($reqKey) { Get-WinForgeText -Key $reqKey } else { $r.RequiredFor }
            $rtItems += [PSCustomObject]@{
                Id             = $r.Id
                Name           = $r.Name
                WingetId       = $r.WingetId
                RawRequiredFor = $r.RequiredFor
                RequiredFor    = $reqText
                IsSelected     = $false
                StatusKey      = "StatusRecommended"
                StatusLabel    = Get-WinForgeText -Key "StatusRecommended"
                StatusBg       = $pWarn.Bg; StatusDot = $pWarn.Dot; StatusFg = $pWarn.Fg
            }
        }
        $sync.RuntimeItems = $rtItems
    } else {
        foreach ($r in $sync.RuntimeItems) {
            $r.StatusLabel = Get-WinForgeText -Key $r.StatusKey
            $reqKey = $rtReqKeyMap[$r.Id]
            if ($reqKey) { $r.RequiredFor = Get-WinForgeText -Key $reqKey }
        }
    }
    $sync.Controls["LstRuntimes"].ItemsSource = $sync.RuntimeItems
    $sync.Controls["LstRuntimes"].Items.Refresh()
}

function Update-WinForgeCategoryComboDisplay {
    param([string]$ComboName, [object[]]$CatItems)
    if (-not ($sync.Controls -and $sync.Controls[$ComboName] -and $CatItems -and $CatItems.Count -gt 0)) { return $CatItems }
    $cmb = $sync.Controls[$ComboName]
    $selIdx = [Math]::Max(0, $cmb.SelectedIndex)
    if ($selIdx -ge $CatItems.Count) { $selIdx = 0 }
    $fresh = @()
    $fresh += Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = $CatItems[0].RawKey; Display = (Get-WinForgeText -Key "LblAllCategories") })
    for ($i = 1; $i -lt $CatItems.Count; $i++) {
        $fresh += Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = $CatItems[$i].RawKey; Display = (Get-WinForgeCategoryText -RawCategory $CatItems[$i].RawKey) })
    }
    $sync.UpdatingCategoryCombo = $true
    try {
        $cmb.ItemsSource = $fresh
        $cmb.SelectedIndex = $selIdx
    } finally {
        $sync.UpdatingCategoryCombo = $false
    }
    return $fresh
}

function Sync-WinForgeUpdateAndPowerUi {
    <# Refreshes localized Windows Update policy selector, Power Plan selector, Hibernation toggle, and Snapshot buttons. #>
    if (-not ($sync -and $sync.Controls)) { return }
    if ($sync.Controls["CmbUpdatePolicy"]) {
        $upList = @(
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "Keep";         Display = (Get-WinForgeText -Key "UpPolKeep") })),
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "SecurityOnly"; Display = (Get-WinForgeText -Key "UpPolSecurity") })),
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "ManualNotify"; Display = (Get-WinForgeText -Key "UpPolManual") })),
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "Default";      Display = (Get-WinForgeText -Key "UpPolDefault") }))
        )
        $curPol = if ($sync.SelectedUpdatePolicy) { [string]$sync.SelectedUpdatePolicy } else { "Keep" }
        $sync.UpdatePolicyItems = $upList
        $sync.UpdatingUpdateCombo = $true
        try {
            $sync.Controls["CmbUpdatePolicy"].ItemsSource = $upList
            $sIdx = 0
            for ($i = 0; $i -lt $upList.Count; $i++) { if ($upList[$i].RawKey -eq $curPol) { $sIdx = $i; break } }
            $sync.Controls["CmbUpdatePolicy"].SelectedIndex = $sIdx
        } finally { $sync.UpdatingUpdateCombo = $false }
    }
    if ($sync.Controls["CmbPowerPlan"] -and (Get-Command Get-WinForgePowerPlans -ErrorAction SilentlyContinue)) {
        $plans = @(Get-WinForgePowerPlans)
        $ppList = @()
        $activeIdx = 0
        $idx = 0
        $hasUlt = $false
        foreach ($p in $plans) {
            if ($p.Name -match 'Ultimate') { $hasUlt = $true }
            $lbl = if ($p.IsActive) { "$($p.Name) *" } else { $p.Name }
            $ppList += Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = $p.Guid; Display = $lbl })
            if ($p.IsActive) { $activeIdx = $idx }
            $idx++
        }
        if (-not $hasUlt) {
            $ppList += Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "ULTIMATE"; Display = (Get-WinForgeText -Key "PowerPlanUltimate") })
        }
        if ($ppList.Count -gt 0) {
            $sync.PowerPlanItems = $ppList
            $sync.Controls["CmbPowerPlan"].ItemsSource = $ppList
            $pickedIdx = $activeIdx
            if ($sync.SelectedPowerPlanGuid) {
                for ($pi = 0; $pi -lt $ppList.Count; $pi++) {
                    $rk = [string]$ppList[$pi].RawKey
                    if (($rk -ieq $sync.SelectedPowerPlanGuid) -or ($sync.SelectedPowerPlanGuid -eq "ULTIMATE" -and ($rk -eq "ULTIMATE" -or $ppList[$pi].Display -match 'Ultimate'))) {
                        $pickedIdx = $pi
                        break
                    }
                }
            }
            $sync.UpdatingPowerCombo = $true
            try { $sync.Controls["CmbPowerPlan"].SelectedIndex = $pickedIdx } finally { $sync.UpdatingPowerCombo = $false }
        }
    }
    if ($sync.Controls["ChkPowerHibernate"] -and (Get-Command Get-WinForgeHibernationEnabled -ErrorAction SilentlyContinue)) {
        $sync.UpdatingHiber = $true
        try {
            $sync.Controls["ChkPowerHibernate"].IsChecked = if ($null -ne $sync.SelectedHibernation) { [bool]$sync.SelectedHibernation } else { (Get-WinForgeHibernationEnabled) }
        } finally { $sync.UpdatingHiber = $false }
    }
    if ($sync.Controls["TxtComputerName"] -and [string]::IsNullOrWhiteSpace($sync.Controls["TxtComputerName"].Text)) {
        $sync.Controls["TxtComputerName"].Text = [string]$env:COMPUTERNAME
    }
    if ($sync.Controls["HintComputerName"] -and $sync.Controls["TxtComputerName"]) {
        $sync.Controls["HintComputerName"].Visibility = if ([string]::IsNullOrEmpty($sync.Controls["TxtComputerName"].Text)) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    $hasSnap = if (Get-Command Get-WinForgeLatestTweakSnapshot -ErrorAction SilentlyContinue) { [bool](Get-WinForgeLatestTweakSnapshot) } else { $false }
    if ($sync.Controls["BtnTweaksRestoreSnapshot"]) {
        $sync.Controls["BtnTweaksRestoreSnapshot"].Visibility = if ($hasSnap) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    if ($sync.Controls["BtnTweaksSnapshotDiff"]) {
        $sync.Controls["BtnTweaksSnapshotDiff"].Visibility = if ($hasSnap) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    if ($sync.Controls["BtnMaintRestoreSnapshot"]) {
        $sync.Controls["BtnMaintRestoreSnapshot"].IsEnabled = $hasSnap
    }
    if ($sync.Controls["ChkHostsGuard"] -and (Get-Command Test-WinForgeHostsGuardActive -ErrorAction SilentlyContinue)) {
        $hgState = if ($null -ne $sync.SelectedHostsGuard) { [bool]$sync.SelectedHostsGuard } else { (Test-WinForgeHostsGuardActive) }
        $sync.UpdatingHostsGuard = $true
        try { $sync.Controls["ChkHostsGuard"].IsChecked = $hgState } finally { $sync.UpdatingHostsGuard = $false }
    }
    foreach ($riskComboName in @("CmbDebloatRisk", "CmbTweakRisk")) {
        if ($sync.Controls[$riskComboName]) {
            $curRk = if ($sync.Controls[$riskComboName].SelectedItem) { [string]$sync.Controls[$riskComboName].SelectedItem.RawKey } else { "__ALL__" }
            $rkList = @(
                (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "__ALL__"; Display = (Get-WinForgeText -Key "RiskAll") })),
                (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "safe";    Display = (Get-WinForgeText -Key "StatusSafe") })),
                (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "caution"; Display = (Get-WinForgeText -Key "StatusCaution") }))
            )
            $sync.UpdatingRiskCombo = $true
            try {
                $sync.Controls[$riskComboName].ItemsSource = $rkList
                $rIdx = 0
                for ($ri = 0; $ri -lt $rkList.Count; $ri++) { if ($rkList[$ri].RawKey -eq $curRk) { $rIdx = $ri; break } }
                $sync.Controls[$riskComboName].SelectedIndex = $rIdx
            } finally { $sync.UpdatingRiskCombo = $false }
        }
    }
    if ($sync.Controls["CmbPostAction"]) {
        $curPa = if ($sync.Controls["CmbPostAction"].SelectedItem) { [string]$sync.Controls["CmbPostAction"].SelectedItem.RawKey } else { "None" }
        $paList = @(
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "None";     Display = (Get-WinForgeText -Key "PostActNone") })),
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "Restart";  Display = (Get-WinForgeText -Key "PostActRestart") })),
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "Shutdown"; Display = (Get-WinForgeText -Key "PostActShutdown") }))
        )
        $sync.Controls["CmbPostAction"].ItemsSource = $paList
        $pIdx = 0
        for ($pi = 0; $pi -lt $paList.Count; $pi++) { if ($paList[$pi].RawKey -eq $curPa) { $pIdx = $pi; break } }
        $sync.Controls["CmbPostAction"].SelectedIndex = $pIdx
    }
}

function Update-WinForgeSnapshotDiffView {
    <# Populates the Snapshot Diff textbox comparing the chosen pre-WinForge backup against live Registry state. #>
    if (-not ($sync -and $sync.Controls -and $sync.Controls["CmbSnapshotPicker"])) { return }
    $sel = $sync.Controls["CmbSnapshotPicker"].SelectedItem
    if (-not $sel -or -not $sel.Path) { return }
    $rows = @(Get-WinForgeTweakSnapshotDiff -SnapshotPath $sel.Path)
    $changedCnt = @($rows | Where-Object { $_.Changed }).Count
    $lines = @()
    foreach ($r in $rows) {
        $tag = if ($r.Changed) { "[CHANGED]" } else { "[MATCH]  " }
        $lines += "$tag $($r.Path)\$($r.Name) : Before='$($r.Before)' -> Current='$($r.Current)' ($($r.TweakId))"
    }
    if ($sync.Controls["TxtSnapshotDiffBody"]) {
        $sync.Controls["TxtSnapshotDiffBody"].Text = if ($lines.Count -gt 0) { $lines -join [Environment]::NewLine } else { "-" }
    }
    if ($sync.Controls["TxtSnapshotDiffMeta"]) {
        $sync.Controls["TxtSnapshotDiffMeta"].Text = Get-WinForgeText -Key "LblSnapshotDiffMeta" -FormatArgs @($rows.Count, $changedCnt, $sel.CreatedAt)
    }
}

function Show-WinForgeSnapshotDiffModal {
    <# Opens the Registry Snapshot History & Diff Viewer modal populated with saved backups. #>
    if (-not ($sync -and $sync.Controls -and $sync.Controls["BorderSnapshotDiffOverlay"])) { return }
    $snaps = @(Get-WinForgeTweakSnapshotList | ForEach-Object { Set-WinForgeDisplayToString $_ })
    if ($snaps.Count -eq 0) { return }
    if ($sync.Controls["CmbSnapshotPicker"]) {
        $sync.Controls["CmbSnapshotPicker"].ItemsSource = $snaps
        $sync.Controls["CmbSnapshotPicker"].SelectedIndex = 0
    }
    Update-WinForgeSnapshotDiffView
    $sync.Controls["BorderSnapshotDiffOverlay"].Visibility = [System.Windows.Visibility]::Visible
}

function Update-WinForgeLocalizedDynamicContent {
    New-WinForgeHomeProfiles
    New-WinForgeLocalizedGpuCards
    New-WinForgeLocalizedRuntimes

    if ($sync.Controls["CmbDnsProvider"] -and $sync.DnsItems) {
        $selIdx = [Math]::Max(0, $sync.Controls["CmbDnsProvider"].SelectedIndex)
        foreach ($dItem in $sync.DnsItems) {
            if ($dItem.RawKey -eq "__KEEP__") { $dItem.Display = Get-WinForgeText -Key "DnsKeepCurrent" }
            elseif ($dItem.RawKey -eq "__AUTO__") { $dItem.Display = Get-WinForgeText -Key "DnsAutoFastest" }
            elseif ($dItem.RawKey -eq "__DHCP__") { $dItem.Display = Get-WinForgeText -Key "DnsResetDhcp" }
        }
        $sync.Controls["CmbDnsProvider"].Items.Refresh()
        $sync.Controls["CmbDnsProvider"].SelectedIndex = $selIdx
        Update-WinForgeDnsBenchmarkUi
    }

    $sync.AppCatItems = Update-WinForgeCategoryComboDisplay -ComboName "CmbAppCategory" -CatItems $sync.AppCatItems
    $sync.TweakCatItems = Update-WinForgeCategoryComboDisplay -ComboName "CmbTweakCategory" -CatItems $sync.TweakCatItems

    if ($sync.AppItems) {
        foreach ($a in $sync.AppItems) {
            $a.StatusLabel = Get-WinForgeText -Key $a.StatusKey
            $a.CategoryDisplay = Get-WinForgeCategoryText -RawCategory $a.Category
            if ($a.PSObject.Properties["CustomWingetDescId"] -and $a.CustomWingetDescId) {
                $a.Description = Get-WinForgeText -Key "DescCustomPackage" -FormatArgs @($a.CustomWingetDescId)
            } elseif ($a.RawDescription) {
                $a.Description = Get-WinForgeCatalogLocalizedField -Kind "App" -Id $a.Id -Field "Description" -DefaultText $a.RawDescription
            }
            if ($a.PSObject.Properties["CardTooltip"]) {
                $a.CardTooltip = "$($a.Name) $([char]0x00B7) $($a.WingetId)`n$($a.CategoryDisplay)`n`n$($a.Description)"
            }
        }
        Update-WinForgeAppsView
    }
    if ($sync.DebloatItems) {
        foreach ($d in $sync.DebloatItems) {
            $d.StatusLabel = Get-WinForgeText -Key $d.StatusKey
            $d.CategoryDisplay = Get-WinForgeCategoryText -RawCategory $d.Category
            if ($d.RawPreinstalledId) {
                $d.DescriptionDisplay = Get-WinForgeText -Key "DescPreinstalledApp" -FormatArgs @($d.RawPreinstalledId)
            } else {
                $d.DescriptionDisplay = Get-WinForgeCatalogLocalizedField -Kind "Debloat" -Id $d.PackageId -Field "Description" -DefaultText $d.Description
            }
        }
        Update-WinForgeDebloatView
    }
    if ($sync.TweakItems) {
        foreach ($t in $sync.TweakItems) {
            $t.StateLabel = Get-WinForgeText -Key $t.StateKey
            $t.CategoryDisplay = Get-WinForgeCategoryText -RawCategory $t.Category
            if ($t.RawTitle) { $t.Title = Get-WinForgeCatalogLocalizedField -Kind "Tweak" -Id $t.Id -Field "Title" -DefaultText $t.RawTitle }
            if ($t.RawDescription) { $t.Description = Get-WinForgeCatalogLocalizedField -Kind "Tweak" -Id $t.Id -Field "Description" -DefaultText $t.RawDescription }
        }
        Update-WinForgeTweaksView
    }

    if ($sync.LastTelemetry) {
        if ($sync.Controls["TelWinget"]) {
            $sync.Controls["TelWinget"].Text = if ($sync.LastTelemetry.WingetReady) { Get-WinForgeText -Key "TelWingetReady" } else { Get-WinForgeText -Key "TelWingetMissing" }
        }
    }
    Sync-WinForgeTopCleanupBadges
    if (Get-Command Sync-WinForgeAppsScopeUi -ErrorAction SilentlyContinue) { Sync-WinForgeAppsScopeUi }
    if (Get-Command Sync-WinForgeUpdateAndPowerUi -ErrorAction SilentlyContinue) { Sync-WinForgeUpdateAndPowerUi }
    if (Get-Command Sync-WinForgeStep3TabsUi -ErrorAction SilentlyContinue) { Sync-WinForgeStep3TabsUi }
    if (Get-Command Update-WinForgeStartupView -ErrorAction SilentlyContinue) { Update-WinForgeStartupView }
    if (Get-Command Update-WinForgeServicesView -ErrorAction SilentlyContinue) { Update-WinForgeServicesView }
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
    $cardBtnMap = @{
        "TxtReviewAppsList"    = "BtnReviewCardApps"
        "TxtReviewGpuList"     = "BtnReviewCardGpu"
        "TxtReviewCleanupList" = "BtnReviewCardCleanup"
        "TxtReviewTweaksList"  = "BtnReviewCardTweaks"
    }
    $cardName = $cardBtnMap[$ListCtrl]
    if ($cardName -and $sync.Controls[$cardName]) {
        $sync.Controls[$cardName].Opacity = if ($count -eq 0) { 0.64 } else { 1.0 }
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

function Get-WinForgeQueuedServiceModes {
    <# Resolves pending queued Windows service mode changes, filtering out missing or already-matching services once scanned. #>
    $res = @()
    $map = if ($sync -and $sync["SelectedServiceModes"]) { $sync["SelectedServiceModes"] } else { $null }
    if (-not $map -or $map.Count -eq 0) { return $res }

    $svcByName = @{}
    $svcItems = $sync["ServiceItems"]
    $hasScanned = ($null -ne $svcItems -and @($svcItems).Count -gt 0)
    if ($hasScanned) {
        foreach ($s in $svcItems) {
            if ($s -and $s.Name) { $svcByName[[string]$s.Name] = $s }
        }
    }
    foreach ($svcName in ($map.Keys | Sort-Object)) {
        $targetMode = [string]$map[$svcName]
        if ([string]::IsNullOrWhiteSpace($targetMode)) { continue }
        if ($hasScanned) {
            if (-not $svcByName.ContainsKey($svcName)) { continue }
            $cur = $svcByName[$svcName]
            if ($cur.PSObject.Properties["Present"] -and (-not $cur.Present)) { continue }
            if ([string]$cur.StartMode -eq $targetMode) { continue }
        }
        $disp = if ($hasScanned -and $svcByName[$svcName].DisplayName) { [string]$svcByName[$svcName].DisplayName } else { [string]$svcName }
        $res += [PSCustomObject]@{
            Name        = [string]$svcName
            DisplayName = $disp
            TargetMode  = $targetMode
        }
    }
    return $res
}

function Update-WinForgeReviewSummary {
    $noneTxt = Get-WinForgeText -Key "LblNoneQueued"

    $selApps = @($sync.AppItems | Where-Object { $_.IsSelected })
    $newApps = @($selApps | Where-Object { -not (Test-WinForgeAppInstalled $_) })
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
            if ($g.QueueDdu) { $gpuLabels += (Get-WinForgeText -Key "LblDduTool") }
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
    if ($sync.Controls["ChkQueueRemoveEdge"] -and $sync.Controls["ChkQueueRemoveEdge"].IsChecked) {
        $cleanupLabels += "Microsoft Edge"
    }
    if ($sync.Controls["ChkQueueDisableDefender"] -and $sync.Controls["ChkQueueDisableDefender"].IsChecked) {
        $cleanupLabels += "Windows Defender"
    }
    if ($sync.Controls["ChkQueueRemoveXbox"] -and $sync.Controls["ChkQueueRemoveXbox"].IsChecked) {
        $cleanupLabels += "Xbox & Game Bar"
    }
    $cleanupLabels += @($sync.DebloatItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Name })
    foreach ($qSvc in (Get-WinForgeQueuedServiceModes)) {
        $cleanupLabels += "$($qSvc.DisplayName): $($qSvc.TargetMode)"
    }
    if ($sync.Controls["ChkPostCleanup"] -and $sync.Controls["ChkPostCleanup"].IsChecked) {
        $cleanupLabels += (Get-WinForgeText -Key "LblCleanCacheShort")
    }
    if ($sync.SelectedSmartMaintenance) {
        $cleanupLabels += (Get-WinForgeText -Key "LblSmartMaintShort")
    }
    if ($sync.Controls["ChkPostDisableNewStartup"] -and $sync.Controls["ChkPostDisableNewStartup"].IsChecked) {
        $cleanupLabels += (Get-WinForgeText -Key "OptPostDisableNewStartup")
    }
    if ($sync.Controls["ChkPostCleanShortcuts"] -and $sync.Controls["ChkPostCleanShortcuts"].IsChecked) {
        $cleanupLabels += (Get-WinForgeText -Key "OptPostCleanShortcuts")
    }
    Set-WinForgeReviewCard -CountCtrl "TxtReviewCleanupCount" -ListCtrl "TxtReviewCleanupList" -Labels $cleanupLabels -MaxPreview 6 -NoneText $noneTxt

    $selectedTweakItems = @($sync.TweakItems | Where-Object { $_.IsSelected })
    $tweakLabels = @($selectedTweakItems | ForEach-Object { $_.Title })
    $dnsSel = if ($sync.Controls["CmbDnsProvider"] -and $sync.Controls["CmbDnsProvider"].SelectedItem) { $sync.Controls["CmbDnsProvider"].SelectedItem } else { $null }
    if ($dnsSel -and $dnsSel.RawKey -and $dnsSel.RawKey -ne "__KEEP__") { $tweakLabels += "$(Get-WinForgeText -Key 'LblReviewPrefixDns'): $($dnsSel.Display)" }
    $upPolSel = if ($sync.Controls["CmbUpdatePolicy"] -and $sync.Controls["CmbUpdatePolicy"].SelectedItem) { $sync.Controls["CmbUpdatePolicy"].SelectedItem } else { $null }
    if ($upPolSel -and $upPolSel.RawKey -and $upPolSel.RawKey -ne "Keep") { $tweakLabels += "$(Get-WinForgeText -Key 'LblReviewPrefixUpdate'): $($upPolSel.Display)" }
    if ($sync.SelectedPowerPlanGuid) {
        $ppDisp = if ($sync.Controls["CmbPowerPlan"] -and $sync.Controls["CmbPowerPlan"].SelectedItem) { [string]$sync.Controls["CmbPowerPlan"].SelectedItem.Display } else { [string]$sync.SelectedPowerPlanGuid }
        $tweakLabels += "$(Get-WinForgeText -Key 'LblReviewPrefixPower'): $ppDisp"
    }
    if ($null -ne $sync.SelectedHibernation) {
        $hbState = Get-WinForgeText -Key $(if ($sync.SelectedHibernation) { "SvcStateRunning" } else { "SvcModeDisabled" })
        $tweakLabels += "$(Get-WinForgeText -Key 'ChkPowerHibernate'): $hbState"
    }
    if ($sync.SelectedHostsGuard -eq $true) {
        $tweakLabels += (Get-WinForgeText -Key "LblHostsGuardShort")
    }
    $compName = if ($sync.Controls["TxtComputerName"]) { $sync.Controls["TxtComputerName"].Text.Trim() } else { "" }
    if ($compName -and ($compName -ine $env:COMPUTERNAME)) { $tweakLabels += "$(Get-WinForgeText -Key 'LblReviewPrefixPc'): $compName" }
    Set-WinForgeReviewCard -CountCtrl "TxtReviewTweaksCount" -ListCtrl "TxtReviewTweaksList" -Labels $tweakLabels -MaxPreview 5 -NoneText $noneTxt

    $totalActions = $newApps.Count + $gpuLabels.Count + $cleanupLabels.Count + $tweakLabels.Count
    if ($sync.Controls["BorderReviewHighlights"] -and $sync.Controls["TxtReviewHighlights"]) {
        if ($totalActions -gt 0) {
            $hiParts = @()
            if ($sync.Controls["ChkRestorePoint"] -and $sync.Controls["ChkRestorePoint"].IsChecked) { $hiParts += (Get-WinForgeText -Key "ReviewHighlightRestore") }
            if ($sync.SelectedSmartMaintenance) { $hiParts += (Get-WinForgeText -Key "LblSmartMaintShort") }
            if ($cleanupLabels.Count -gt 0) { $hiParts += (Get-WinForgeText -Key "ReviewHighlightCleanup" -FormatArgs @($cleanupLabels.Count)) }
            if ($tweakLabels.Count -gt 0) { $hiParts += (Get-WinForgeText -Key "ReviewHighlightTweaks" -FormatArgs @($tweakLabels.Count)) }
            if (($newApps.Count + $gpuLabels.Count) -gt 0) { $hiParts += (Get-WinForgeText -Key "ReviewHighlightApps" -FormatArgs @(($newApps.Count + $gpuLabels.Count))) }
            $sync.Controls["TxtReviewHighlights"].Text = ($hiParts -join "  $([char]0x00B7)  ")
            $sync.Controls["BorderReviewHighlights"].Visibility = [System.Windows.Visibility]::Visible
        } else {
            $sync.Controls["BorderReviewHighlights"].Visibility = [System.Windows.Visibility]::Collapsed
        }
    }
    if ($sync.Controls["BtnApplyAllSetup"]) {
        $isTestOnly = [bool]($sync.Controls["ChkDryRunGui"] -and $sync.Controls["ChkDryRunGui"].IsChecked)
        $applyKey = if ($isTestOnly) { "BtnApplyTestOnly" } else { "BtnApplyAllSetup" }
        $sync.Controls["BtnApplyAllSetup"].Content = Get-WinForgeText -Key $applyKey -FormatArgs @($totalActions)
        $bcApply = [System.Windows.Media.BrushConverter]::new()
        $sync.Controls["BtnApplyAllSetup"].Background = $bcApply.ConvertFromString($(if ($isTestOnly) { "#0E7490" } else { "#4F90E6" }))
        $sync.Controls["BtnApplyAllSetup"].BorderBrush = $bcApply.ConvertFromString($(if ($isTestOnly) { "#22D3EE" } else { "#4F90E6" }))
        if (-not $sync.IsApplyingSetup) {
            $sync.Controls["BtnApplyAllSetup"].IsEnabled = ($totalActions -gt 0)
        }
    }
    if ($sync.Controls["BorderReviewDiskWarn"]) {
        $freeGb = if ($sync.LastTelemetry -and $null -ne $sync.LastTelemetry.DiskFreeGB) { [double]$sync.LastTelemetry.DiskFreeGB } else { 100.0 }
        $heavySelected = ($newApps.Count -ge 5) -or (@($newApps | Where-Object { $_.Id -in @("visualstudio2022", "visualstudio2026", "unity", "dockerdesktop") }).Count -gt 0)
        $showDiskWarn = ($freeGb -gt 0 -and $freeGb -lt 15 -and $heavySelected)
        $sync.Controls["BorderReviewDiskWarn"].Visibility = if ($showDiskWarn) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        if ($showDiskWarn -and $sync.Controls["TxtReviewDiskWarn"]) {
            $sync.Controls["TxtReviewDiskWarn"].Text = Get-WinForgeText -Key "ReviewDiskWarnText" -FormatArgs @($freeGb)
        }
    }
    if ($sync.Controls["BorderReviewAdminWarn"]) {
        $isAdm = if ($sync.LastTelemetry) { [bool]$sync.LastTelemetry.IsAdmin } else { Test-WinForgeAdmin }
        $sync.Controls["BorderReviewAdminWarn"].Visibility = if ($isAdm) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
        if ($sync.Controls["BtnReviewElevate"]) {
            $canElev = (-not $isAdm) -and (($sync.EntryScriptPath -and (Test-Path -LiteralPath $sync.EntryScriptPath)) -or $sync.IsCompiled)
            $sync.Controls["BtnReviewElevate"].Visibility = if ($canElev) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
    }
}

function Get-WinForgeDiagnosticSummary {
    <# Builds a concise localized system hardware, profile, and queued-action summary for clipboard export. #>
    $tel = if ($sync.LastTelemetry) { $sync.LastTelemetry } else { Get-WinForgeSystemTelemetry }
    $osText = if ($tel) { "$($tel.OSCaption) ($($tel.OSBuild))" } else { "Windows" }
    $cpuText = if ($tel) { $tel.CPUName } else { "-" }
    $ramText = if ($tel) { "$($tel.RAMTotalGB) GB" } else { "-" }
    $psText = if ($tel) { "PS $($tel.PSVersion)" } else { "PS $($PSVersionTable.PSVersion)" }
    $prof = if ($sync.SelectedHomeProfile) { $sync.SelectedHomeProfile } else { "Custom" }
    $noneWord = Get-WinForgeText -Key "LblNoneWord"

    $apps = @($sync.AppItems | Where-Object { $_.IsSelected -and (-not (Test-WinForgeAppInstalled $_)) } | ForEach-Object { $_.Name })
    $deb = @($sync.DebloatItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Name })
    $tw = @($sync.TweakItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Title })

    $lines = @(
        (Get-WinForgeText -Key "ReportSummaryTitle"),
        (Get-WinForgeText -Key "ReportLineSystem" -FormatArgs @("$osText | $cpuText | RAM: $ramText | $psText")),
        (Get-WinForgeText -Key "ReportLineProfile" -FormatArgs @($prof, $sync.CurrentLocale)),
        (Get-WinForgeText -Key "ReportLineApps" -FormatArgs @($apps.Count, $(if ($apps.Count -gt 0) { $apps -join ', ' } else { $noneWord }))),
        (Get-WinForgeText -Key "ReportLineCleanup" -FormatArgs @($deb.Count, $(if ($deb.Count -gt 0) { $deb -join ', ' } else { $noneWord }))),
        (Get-WinForgeText -Key "ReportLineTweaks" -FormatArgs @($tw.Count, $(if ($tw.Count -gt 0) { $tw -join ', ' } else { $noneWord })))
    )
    if ($sync.Controls -and $sync.Controls["TxtReviewResultDetail"] -and $sync.Controls["BorderReviewResult"] -and $sync.Controls["BorderReviewResult"].Visibility -eq [System.Windows.Visibility]::Visible) {
        $lines += (Get-WinForgeText -Key "ReportLineResult" -FormatArgs @($sync.Controls['TxtReviewResultDetail'].Text))
    }
    return ($lines -join [Environment]::NewLine)
}

function Set-WinForgeApplyButtonsEnabled {
    <# Prevents duplicate setup runs and toggles live progress / cancel controls while a job is active. #>
    param([bool]$Enabled)
    $sync.IsApplyingSetup = (-not $Enabled)
    if ($Enabled) {
        $sync.CancelSetupRequested = $false
        $sync["ActiveSetupStage"] = 0
    } else {
        $sync["ActiveSetupStage"] = 1
    }
    foreach ($btnName in @("BtnApplyAllSetup", "BtnHomeExpressStart", "BtnExpressToApps", "BtnAppsUninstallSelected", "BtnCleanCacheNow")) {
        if ($sync.Controls[$btnName]) { $sync.Controls[$btnName].IsEnabled = $Enabled }
    }
    foreach ($cancelName in @("BtnCancelSetup", "BtnReviewCancel")) {
        if ($sync.Controls[$cancelName]) {
            if ($cancelName -eq "BtnCancelSetup") {
                $showFooterCancel = (-not $Enabled) -and ($sync.CurrentWizardStep -ne 5)
                $sync.Controls[$cancelName].Visibility = if ($showFooterCancel) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
            $sync.Controls[$cancelName].IsEnabled = (-not $Enabled)
        }
    }
    if ($sync.Controls["BorderReviewRunning"]) {
        $sync.Controls["BorderReviewRunning"].Visibility = if ($Enabled) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
        if (-not $Enabled) {
            if ($sync.Controls["PbReviewLive"]) { $sync.Controls["PbReviewLive"].IsIndeterminate = $true; $sync.Controls["PbReviewLive"].Value = 0 }
            if ($sync.Controls["TxtReviewLivePct"]) { $sync.Controls["TxtReviewLivePct"].Text = "" }
            if ($sync.Controls["TxtReviewLiveStep"]) { $sync.Controls["TxtReviewLiveStep"].Text = Get-WinForgeText -Key "StatusWorking" }
        }
    }
}

function Update-WinForgeDnsBenchmarkUi {
    <# Refreshes live DNS latency measurements, current DNS label, and recommended provider chip in Step 4. #>
    if (-not $sync -or -not $sync.DnsItems) { return }
    $bench = $sync.DnsBenchmark
    $avgByKey = if ($bench) { $bench.AvgByKey } else { $null }
    $famMap = if ($bench) { $bench.FamilyMap } else { $null }
    $winner = if ($bench) { [string]$bench.WinnerKey } else { "" }
    $star = [char]0x2605
    $check = [char]0x2713
    $dot = [char]0x00B7

    $keepBase = Get-WinForgeText -Key "DnsKeepCurrent"
    $keepDisplay = if ($sync.CurrentDnsSummary) { "$keepBase  [$($sync.CurrentDnsSummary)]" } else { $keepBase }
    $autoDisplay = Get-WinForgeText -Key "DnsAutoFastest"
    $dhcpDisplay = Get-WinForgeText -Key "DnsResetDhcp"
    foreach ($dItem in $sync.DnsItems) {
        $rk = [string]$dItem.RawKey
        if ($rk -eq "__KEEP__") { $dItem.Display = $keepDisplay; continue }
        if ($rk -eq "__AUTO__") { $dItem.Display = $autoDisplay; continue }
        if ($rk -eq "__DHCP__") { $dItem.Display = $dhcpDisplay; continue }
        $rootKey = if ($famMap -and $famMap.ContainsKey($rk)) { $famMap[$rk] } else { $rk }
        if ($avgByKey -and $avgByKey.ContainsKey($rootKey)) {
            $ms = $avgByKey[$rootKey]
            $badge = if ($rk -eq $winner) { " $star" } else { "" }
            $dItem.Display = "$rk  $dot  $ms ms$badge"
        } else {
            $dItem.Display = $rk
        }
    }

    if ($sync.Controls -and $sync.Controls["CmbDnsProvider"] -and (-not $sync.Controls["CmbDnsProvider"].IsDropDownOpen)) {
        $cmbDns = $sync.Controls["CmbDnsProvider"]
        $idx = $cmbDns.SelectedIndex
        $cmbDns.Items.Refresh()
        if ($idx -ge 0 -and $idx -lt $cmbDns.Items.Count) { $cmbDns.SelectedIndex = $idx }
    }

    if ($bench -and $sync.Controls -and $sync.Controls["BtnDnsRecommended"] -and $sync.Controls["TxtDnsRecommendedLabel"]) {
        if ($winner -and $bench.WinnerAvgMs -gt 0) {
            $bestText = Get-WinForgeText -Key "DnsBestBadge" -FormatArgs @($winner, $bench.WinnerAvgMs)
            $selDnsKey = if ($sync.Controls["CmbDnsProvider"] -and $sync.Controls["CmbDnsProvider"].SelectedItem) { [string]$sync.Controls["CmbDnsProvider"].SelectedItem.RawKey } else { "" }
            $isWinnerSel = ($selDnsKey -eq $winner)
            $bc = [System.Windows.Media.BrushConverter]::new()
            if ($isWinnerSel) {
                $sync.Controls["TxtDnsRecommendedLabel"].Text = "$check $bestText"
                $sync.Controls["TxtDnsRecommendedLabel"].Foreground = $bc.ConvertFromString("#86EFAC")
                $sync.Controls["BtnDnsRecommended"].Background = $bc.ConvertFromString("#16261D")
                $sync.Controls["BtnDnsRecommended"].BorderBrush = $bc.ConvertFromString("#235334")
            } else {
                if ($bench.Running -and (-not $bench.Completed)) {
                    $progText = Get-WinForgeText -Key "DnsTestingBadge" -FormatArgs @($bench.RoundsCompleted, $bench.TotalRounds)
                    $sync.Controls["TxtDnsRecommendedLabel"].Text = "$progText  $dot  $bestText"
                } else {
                    $sync.Controls["TxtDnsRecommendedLabel"].Text = "$star $bestText"
                }
                $sync.Controls["TxtDnsRecommendedLabel"].Foreground = $bc.ConvertFromString("#7DD3FC")
                $sync.Controls["BtnDnsRecommended"].Background = $bc.ConvertFromString("#152436")
                $sync.Controls["BtnDnsRecommended"].BorderBrush = $bc.ConvertFromString("#264D73")
            }
            $sync.Controls["BtnDnsRecommended"].Visibility = [System.Windows.Visibility]::Visible
            if ($avgByKey -and $avgByKey.Count -gt 0) {
                $ranked = @($avgByKey.GetEnumerator() | Sort-Object Value)
                $rankLines = @()
                for ($ri = 0; $ri -lt $ranked.Count; $ri++) {
                    $rankLines += "#$($ri + 1) $($ranked[$ri].Key): $($ranked[$ri].Value) ms"
                }
                $sync.Controls["BtnDnsRecommended"].ToolTip = ($rankLines -join [Environment]::NewLine)
            }
            if ($sync.Controls["BadgeDnsSpeed"] -and $sync.Controls["TxtDnsSpeedBadge"] -and $sync.Controls["DotDnsSpeed"]) {
                $msVal = [double]$bench.WinnerAvgMs
                $spdPal = if ($msVal -le 30) { Get-WinForgeStatusPalette "positive" } elseif ($msVal -le 70) { Get-WinForgeStatusPalette "warn" } else { Get-WinForgeStatusPalette "danger" }
                $sync.Controls["BadgeDnsSpeed"].Background = $bc.ConvertFromString($spdPal.Bg)
                $sync.Controls["BadgeDnsSpeed"].BorderBrush = $bc.ConvertFromString($spdPal.Dot)
                $sync.Controls["DotDnsSpeed"].Fill = $bc.ConvertFromString($spdPal.Dot)
                $sync.Controls["TxtDnsSpeedBadge"].Foreground = $bc.ConvertFromString($spdPal.Fg)
                $sync.Controls["TxtDnsSpeedBadge"].Text = "$msVal ms"
                $sync.Controls["BadgeDnsSpeed"].Visibility = [System.Windows.Visibility]::Visible
            }
        }
    }

    if ($sync.Controls -and $sync.Controls["BadgeDnsDoh"]) {
        $selDnsKey = if ($sync.Controls["CmbDnsProvider"] -and $sync.Controls["CmbDnsProvider"].SelectedItem) { [string]$sync.Controls["CmbDnsProvider"].SelectedItem.RawKey } else { "" }
        $dohUrl = ""
        if ($selDnsKey -and $sync.configs -and $sync.configs.dns) {
            $dProp = $sync.configs.dns.PSObject.Properties[$selDnsKey]
            if ($dProp -and $dProp.Value -and $dProp.Value.DohTemplate) {
                $dohUrl = [string]$dProp.Value.DohTemplate
            }
        }
        if ($dohUrl) {
            $sync.Controls["BadgeDnsDoh"].Visibility = [System.Windows.Visibility]::Visible
            $sync.Controls["BadgeDnsDoh"].ToolTip = "DNS over HTTPS: $dohUrl"
        } else {
            $sync.Controls["BadgeDnsDoh"].Visibility = [System.Windows.Visibility]::Collapsed
            $sync.Controls["BadgeDnsDoh"].ToolTip = $null
        }
    }
}

function Confirm-WinForgeHomeQuickApply {
    <# Prompts with exact profile counts before overwriting current wizard selections. #>
    param([Parameter(Mandatory = $true)][string]$ProfileKey)
    $preset = Resolve-WinForgePreset -PresetKey $ProfileKey
    if (-not $preset) { return $false }

    $wantApps = if ($sync.Controls -and $sync.Controls["ChkQuickApps"]) { [bool]$sync.Controls["ChkQuickApps"].IsChecked } else { $true }
    $wantClean = if ($sync.Controls -and $sync.Controls["ChkQuickCleanup"]) { [bool]$sync.Controls["ChkQuickCleanup"].IsChecked } else { $true }
    $wantTweaks = if ($sync.Controls -and $sync.Controls["ChkQuickTweaks"]) { [bool]$sync.Controls["ChkQuickTweaks"].IsChecked } else { $true }

    $newApps = 0
    if ($wantApps) {
        if ($sync.AppItems) {
            $newApps = @($sync.AppItems | Where-Object { ($preset.Apps -contains $_.Id) -and (-not (Test-WinForgeAppInstalled $_)) }).Count
        } else {
            $newApps = $preset.Apps.Count
        }
    }
    $selAppObjs = if ($wantApps -and $sync.AppItems) { @($sync.AppItems | Where-Object { ($preset.Apps -contains $_.Id) -and (-not (Test-WinForgeAppInstalled $_)) }) } else { @() }
    $gpuRtCnt = @(Get-WinForgeQueuedRuntimeItems -SelectedApps $selAppObjs).Count
    if ($sync.GpuCardsModel) {
        foreach ($gc in $sync.GpuCardsModel) {
            if ($gc.QueuePrimaryTool -and $gc.PrimaryToolId) { $gpuRtCnt++ }
            if ($gc.QueueDdu) { $gpuRtCnt++ }
        }
    }
    $cleanCnt = if ($wantClean -and $sync.DebloatItems) {
        @($sync.DebloatItems | Where-Object {
            $isPres = if ($sync.InstalledAppxSet) { $sync.InstalledAppxSet.Contains($_.PackageId) } else { $true }
            ($preset.DebloatDefaultSafe -and $_.SelectedByDefault -and $isPres)
        }).Count
    } else { 0 }
    if ($wantClean -and $preset.PSObject.Properties["ServiceModes"] -and $preset.ServiceModes) {
        $svcPropCnt = if ($preset.ServiceModes -is [System.Collections.IDictionary]) { $preset.ServiceModes.Count } else { @($preset.ServiceModes.PSObject.Properties).Count }
        $cleanCnt += $svcPropCnt
    }
    $twCnt = if ($wantTweaks) {
        if ($sync.TweakItems) {
            $isDesktop = ($sync.LastTelemetry -and (-not $sync.LastTelemetry.HasBattery))
            @($sync.TweakItems | Where-Object {
                $w = ($preset.Tweaks -contains $_.Id) -or (($ProfileKey -in @("DeveloperWorkstation", "GamingLowLatency")) -and $_.Id -eq "WinForge_UltimatePerformance" -and $isDesktop)
                $w -and ($_.StateKey -ne "StatusApplied")
            }).Count
        } else { $preset.Tweaks.Count }
    } else { 0 }

    if (($newApps + $gpuRtCnt + $cleanCnt + $twCnt) -le 0) { return $false }
    if (-not $sync.Form) { return $true }
    $msg = Get-WinForgeText -Key "MsgConfirmApply" -FormatArgs @($newApps, $gpuRtCnt, $cleanCnt, $twCnt)
    return ([System.Windows.MessageBox]::Show($sync.Form, $msg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -eq [System.Windows.MessageBoxResult]::Yes)
}

function New-WinForgeDryRunCommandReport {
    <# Builds a complete command-level simulation preview of every queued action without modifying Windows. #>
    $selectedApps = @($sync.AppItems | Where-Object { $_.IsSelected -and (-not (Test-WinForgeAppInstalled $_)) })
    $gpuWingetIds = @()
    if ($sync.GpuCardsModel) {
        foreach ($g in $sync.GpuCardsModel) {
            if ($g.QueuePrimaryTool -and $g.PrimaryToolId -and ($gpuWingetIds -notcontains $g.PrimaryToolId)) { $gpuWingetIds += $g.PrimaryToolId }
            if ($g.QueueDdu -and ($gpuWingetIds -notcontains "Wagnardsoft.DisplayDriverUninstaller")) { $gpuWingetIds += "Wagnardsoft.DisplayDriverUninstaller" }
        }
    }
    foreach ($r in (Get-WinForgeQueuedRuntimeItems -SelectedApps $selectedApps)) {
        if ($r.WingetId -and ($gpuWingetIds -notcontains $r.WingetId)) { $gpuWingetIds += $r.WingetId }
    }
    $debloatIds = @($sync.DebloatItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.PackageId })
    $tweakList  = @($sync.TweakItems | Where-Object { $_.IsSelected })
    $hasCtrl = ($null -ne $sync -and $null -ne $sync.Controls)
    $dnsSel = if ($hasCtrl -and $sync.Controls["CmbDnsProvider"] -and $sync.Controls["CmbDnsProvider"].SelectedItem) { $sync.Controls["CmbDnsProvider"].SelectedItem.RawKey } else { "__KEEP__" }
    $upPolSel = if ($hasCtrl -and $sync.Controls["CmbUpdatePolicy"] -and $sync.Controls["CmbUpdatePolicy"].SelectedItem) { [string]$sync.Controls["CmbUpdatePolicy"].SelectedItem.RawKey } else { "Keep" }
    $scopeStr = if ($sync.WingetScope) { " --scope $($sync.WingetScope)" } else { "" }

    $lines = @(
        "[DRY-RUN] " + (Get-WinForgeText -Key "MsgDryRunDone"),
        ""
    )
    if ($hasCtrl -and $sync.Controls["ChkRestorePoint"] -and $sync.Controls["ChkRestorePoint"].IsChecked) {
        $lines += "-> Checkpoint-Computer / SystemRestore::CreateRestorePoint"
    }
    if ($sync.SelectedSmartMaintenance) {
        $lines += "-> [SmartMaint] Verify Winget & DISM /CheckHealth (auto-repair only if needed) + Clear DNS cache"
    }
    if ($tweakList.Count -gt 0) {
        $lines += "-> [Snapshot] Backup pre-change Registry values -> %TEMP%\WinForge\backups\latest_snapshot.json"
    }
    foreach ($tw in $tweakList) {
        $lines += "-> [Tweak] $($tw.Title) ($($tw.Id))"
        if ($tw.Raw -and $tw.Raw.Registry) {
            foreach ($r in $tw.Raw.Registry) {
                $valStr = if ($r.PSObject.Properties["ApplyValue"] -and $null -ne $r.ApplyValue) { [string]$r.ApplyValue } else { "" }
                $lines += "     REG $($r.Path)\$($r.Name) = $valStr"
            }
        }
    }
    if ($upPolSel -and $upPolSel -ne "Keep") {
        $lines += "-> [UpdatePolicy] Set-WinForgeWindowsUpdatePolicy -PolicyMode $upPolSel"
    }
    if ($sync.SelectedPowerPlanGuid) {
        $lines += "-> [PowerPlan] Set-WinForgePowerPlan -PlanGuidOrAlias $($sync.SelectedPowerPlanGuid)"
    }
    if ($null -ne $sync.SelectedHibernation) {
        $lines += "-> [Power] Set-WinForgeHibernationEnabled -Enabled:$([bool]$sync.SelectedHibernation)"
    }
    if ($sync.SelectedHostsGuard -eq $true) {
        $lines += "-> [HostsGuard] Invoke-WinForgeHostsTelemetryGuard -Enable `$true"
    }
    if ($dnsSel -eq "__DHCP__") {
        $lines += "-> [DNS] Set-DnsClientServerAddress -ResetServerAddresses"
    } elseif ($dnsSel -eq "__AUTO__") {
        $lines += "-> [DNS] Select-WinForgeFastestDnsProvider + Set-DnsClientServerAddress + DoH"
    } elseif ($dnsSel -and $dnsSel -ne "__KEEP__") {
        $lines += "-> [DNS] Set-DnsClientServerAddress + Add-DnsClientDohServerAddress ($dnsSel)"
    }
    if ($hasCtrl -and $sync.Controls["ChkQueueOneDrive"] -and $sync.Controls["ChkQueueOneDrive"].IsChecked) { $lines += "-> [Cleanup] OneDriveSetup.exe /uninstall + DisableFileSyncNGSC=1" }
    if ($hasCtrl -and $sync.Controls["ChkQueueRemoveEdge"] -and $sync.Controls["ChkQueueRemoveEdge"].IsChecked) { $lines += "-> [Cleanup] Edge setup.exe --force-uninstall (keep WebView2)" }
    if ($hasCtrl -and $sync.Controls["ChkQueueDisableDefender"] -and $sync.Controls["ChkQueueDisableDefender"].IsChecked) { $lines += "-> [Cleanup] Disable Windows Defender & SmartScreen policies" }
    if ($hasCtrl -and $sync.Controls["ChkQueueRemoveXbox"] -and $sync.Controls["ChkQueueRemoveXbox"].IsChecked) { $lines += "-> [Cleanup] Remove Xbox Appx + AllowGameDVR=0" }
    foreach ($did in $debloatIds) {
        $lines += "-> [Appx] Remove-AppxPackage $did"
    }
    foreach ($qSvc in (Get-WinForgeQueuedServiceModes)) {
        $lines += "-> [Service] Set-Service -Name $($qSvc.Name) -StartupType $($qSvc.TargetMode)"
    }
    foreach ($gid in $gpuWingetIds) {
        $t = Resolve-WinForgeWingetTarget -RawId $gid
        $lines += "-> winget install --id $($t.PackageId) --exact$scopeStr --silent"
    }
    foreach ($ap in $selectedApps) {
        $t = Resolve-WinForgeWingetTarget -RawId $ap.WingetId
        $lines += "-> winget install --id $($t.PackageId) --exact $($t.SourceArgs -join ' ')$scopeStr --silent"
    }
    $compName = if ($hasCtrl -and $sync.Controls["TxtComputerName"]) { $sync.Controls["TxtComputerName"].Text.Trim() } else { "" }
    if ($compName -and ($compName -ine $env:COMPUTERNAME)) {
        $lines += "-> [ComputerName] Rename-Computer -NewName $compName"
    }
    if ($hasCtrl -and $sync.Controls["ChkPostCleanup"] -and $sync.Controls["ChkPostCleanup"].IsChecked) {
        if (Get-Command Get-WinForgeCacheCleanupTargets -ErrorAction SilentlyContinue) {
            foreach ($ct in @(Get-WinForgeCacheCleanupTargets)) {
                $scopeNote = if ($ct.Filter) { "$($ct.Path)\$($ct.Filter)" } else { $ct.Path }
                $lines += "-> [Post] $($ct.Label): $scopeNote"
            }
        } else {
            $lines += "-> [Post] Clear %TEMP%, WU Cache, Delivery Optimization, WER, D3DSCache & Thumbnails"
        }
    }
    if ($hasCtrl -and $sync.Controls["ChkPostDisableNewStartup"] -and $sync.Controls["ChkPostDisableNewStartup"].IsChecked) {
        $lines += "-> [Post] Disable newly added Startup entries (diff vs pre-install baseline)"
    }
    if ($hasCtrl -and $sync.Controls["ChkPostCleanShortcuts"] -and $sync.Controls["ChkPostCleanShortcuts"].IsChecked) {
        $lines += "-> [Post] Remove newly added Desktop shortcuts (diff vs pre-install baseline)"
    }
    return ($lines -join [Environment]::NewLine)
}

function Show-WinForgeDryRunPreview {
    <# Displays simulated commands directly in Step 5 result banner without altering Windows. #>
    $rep = New-WinForgeDryRunCommandReport
    $sync.LastSetupReportText = $rep
    if ($sync.Controls -and $sync.Controls["BorderReviewResult"]) {
        $pal = Get-WinForgeStatusPalette "info"
        $bc = [System.Windows.Media.BrushConverter]::new()
        $sync.Controls["BorderReviewResult"].Background = $bc.ConvertFromString($pal.Bg)
        $sync.Controls["BorderReviewResult"].BorderBrush = $bc.ConvertFromString($pal.Dot)
        $sync.Controls["TxtReviewResultTitle"].Foreground = $bc.ConvertFromString($pal.Fg)
        $sync.Controls["TxtReviewResultTitle"].Text = Get-WinForgeText -Key "OptDryRunGui"
        $sync.Controls["TxtReviewResultDetail"].Text = Get-WinForgeText -Key "MsgDryRunDone"
        if ($sync.Controls["TxtReviewDetailedReport"]) {
            $sync.Controls["TxtReviewDetailedReport"].Text = $rep
            $sync.Controls["TxtReviewDetailedReport"].BorderBrush = $bc.ConvertFromString("#264D73")
            $sync.Controls["TxtReviewDetailedReport"].Visibility = [System.Windows.Visibility]::Visible
        }
        if ($sync.Controls["BtnRetryFailed"]) { $sync.Controls["BtnRetryFailed"].Visibility = [System.Windows.Visibility]::Collapsed }
        if ($sync.Controls["BtnRebootNow"]) { $sync.Controls["BtnRebootNow"].Visibility = [System.Windows.Visibility]::Collapsed }
        $sync.Controls["BorderReviewResult"].Visibility = [System.Windows.Visibility]::Visible
    }
    if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgDryRunDone" }
    Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message $rep
}

function Invoke-WinForgeQueuedSetup {
    param(
        [switch]$SkipConfirm,
        [string[]]$RetryAppIds = @()
    )

    if ($sync.IsApplyingSetup) { return }
    $isRetryMode = ($RetryAppIds -and $RetryAppIds.Count -gt 0)
    if (-not $isRetryMode -and $sync.Controls -and $sync.Controls["ChkDryRunGui"] -and $sync.Controls["ChkDryRunGui"].IsChecked) {
        Show-WinForgeDryRunPreview
        return
    }

    if ($isRetryMode) {
        $appIds = @($RetryAppIds)
        $gpuWingetIds = @()
        $debloatIds = @()
        $queuedServices = @()
        $tweakList = @()
        $removeOneDrive = $false; $removeEdge = $false; $disableDefender = $false; $removeXbox = $false
        $createRestore = $false; $cleanCache = $false; $disableNewStartup = $false; $cleanNewShortcuts = $false; $smartMaint = $false
        $dnsSel = "__KEEP__"; $dnsDisplay = ""; $upPolicy = "Keep"; $compName = ""; $powerPlanGuid = ""; $hostsGuard = $null
    } else {
        $selectedApps = @($sync.AppItems | Where-Object { $_.IsSelected })
        $appIds = @($selectedApps | ForEach-Object { $_.Id })
        $gpuWingetIds = @()
        if ($sync.GpuCardsModel) {
            foreach ($g in $sync.GpuCardsModel) {
                if ($g.QueuePrimaryTool -and $g.PrimaryToolId -and ($gpuWingetIds -notcontains $g.PrimaryToolId)) { $gpuWingetIds += $g.PrimaryToolId }
                if ($g.QueueDdu -and ($gpuWingetIds -notcontains "Wagnardsoft.DisplayDriverUninstaller")) { $gpuWingetIds += "Wagnardsoft.DisplayDriverUninstaller" }
            }
        }
        foreach ($r in (Get-WinForgeQueuedRuntimeItems -SelectedApps $selectedApps)) {
            if ($r.WingetId -and ($gpuWingetIds -notcontains $r.WingetId)) { $gpuWingetIds += $r.WingetId }
        }
        $debloatIds = @($sync.DebloatItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.PackageId })
        $queuedServices = @(Get-WinForgeQueuedServiceModes)
        $tweakList = @($sync.TweakItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Raw })
        $removeOneDrive    = [bool]($sync.Controls["ChkQueueOneDrive"] -and $sync.Controls["ChkQueueOneDrive"].IsChecked)
        $removeEdge        = [bool]($sync.Controls["ChkQueueRemoveEdge"] -and $sync.Controls["ChkQueueRemoveEdge"].IsChecked)
        $disableDefender   = [bool]($sync.Controls["ChkQueueDisableDefender"] -and $sync.Controls["ChkQueueDisableDefender"].IsChecked)
        $removeXbox        = [bool]($sync.Controls["ChkQueueRemoveXbox"] -and $sync.Controls["ChkQueueRemoveXbox"].IsChecked)
        $cleanCache        = [bool]($sync.Controls["ChkPostCleanup"] -and $sync.Controls["ChkPostCleanup"].IsChecked)
        $disableNewStartup = [bool]($sync.Controls["ChkPostDisableNewStartup"] -and $sync.Controls["ChkPostDisableNewStartup"].IsChecked)
        $cleanNewShortcuts = [bool]($sync.Controls["ChkPostCleanShortcuts"] -and $sync.Controls["ChkPostCleanShortcuts"].IsChecked)
        $createRestore     = [bool]($sync.Controls["ChkRestorePoint"] -and $sync.Controls["ChkRestorePoint"].IsChecked)
        $smartMaint        = [bool]$sync.SelectedSmartMaintenance
        $powerPlanGuid     = if ($sync.SelectedPowerPlanGuid) { [string]$sync.SelectedPowerPlanGuid } else { "" }
        $hibernationSel    = $sync.SelectedHibernation
        $hostsGuard        = $sync.SelectedHostsGuard
        $dnsSel = if ($sync.Controls["CmbDnsProvider"] -and $sync.Controls["CmbDnsProvider"].SelectedItem) { $sync.Controls["CmbDnsProvider"].SelectedItem.RawKey } else { "__KEEP__" }
        $dnsDisplay = if ($sync.Controls["CmbDnsProvider"] -and $sync.Controls["CmbDnsProvider"].SelectedItem -and $dnsSel -ne "__KEEP__") { [string]$sync.Controls["CmbDnsProvider"].SelectedItem.Display } else { "" }
        $upPolicy = if ($sync.Controls["CmbUpdatePolicy"] -and $sync.Controls["CmbUpdatePolicy"].SelectedItem) { [string]$sync.Controls["CmbUpdatePolicy"].SelectedItem.RawKey } else { "Keep" }
        $compName = if ($sync.Controls["TxtComputerName"]) { $sync.Controls["TxtComputerName"].Text.Trim() } else { "" }
        if ($compName -and ($compName -ine $env:COMPUTERNAME)) {
            $validComp = if (Get-Command Test-WinForgeComputerName -ErrorAction SilentlyContinue) {
                Test-WinForgeComputerName -Name $compName
            } else {
                ($compName -match '^(?![0-9]+$)[A-Za-z0-9](?:[A-Za-z0-9-]{0,13}[A-Za-z0-9])?$')
            }
            if (-not $validComp) {
                if ($sync.Form) {
                    [System.Windows.MessageBox]::Show($sync.Form, (Get-WinForgeText -Key "MsgComputerNameInvalid"), "WinForge", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
                }
                if ($sync.Controls["TxtComputerName"]) { $null = $sync.Controls["TxtComputerName"].Focus() }
                return
            }
        } else {
            $compName = ""
        }

        $newAppCnt = @($selectedApps | Where-Object { -not (Test-WinForgeAppInstalled $_) }).Count
        $topCleanCnt = $(if ($removeOneDrive) { 1 } else { 0 }) + $(if ($removeEdge) { 1 } else { 0 }) + $(if ($disableDefender) { 1 } else { 0 }) + $(if ($removeXbox) { 1 } else { 0 }) + $(if ($cleanCache) { 1 } else { 0 }) + $(if ($disableNewStartup) { 1 } else { 0 }) + $(if ($cleanNewShortcuts) { 1 } else { 0 })
        $cleanCnt = $debloatIds.Count + $queuedServices.Count + $topCleanCnt + $(if ($smartMaint) { 1 } else { 0 })
        $tweakCnt = $tweakList.Count + $(if ($dnsSel -and $dnsSel -ne "__KEEP__") { 1 } else { 0 }) + $(if ($upPolicy -and $upPolicy -ne "Keep") { 1 } else { 0 }) + $(if ($powerPlanGuid) { 1 } else { 0 }) + $(if ($null -ne $hibernationSel) { 1 } else { 0 }) + $(if ($hostsGuard -eq $true) { 1 } else { 0 }) + $(if ($compName) { 1 } else { 0 })
        if (($newAppCnt + $gpuWingetIds.Count + $cleanCnt + $tweakCnt) -le 0) { return }

        $canAutoElevate = (-not (Test-WinForgeAdmin)) -and $sync.Form -and (($sync.EntryScriptPath -and (Test-Path -LiteralPath $sync.EntryScriptPath)) -or $sync.IsCompiled) -and (Get-Command Invoke-WinForgeElevate -ErrorAction SilentlyContinue)
        if ($canAutoElevate -and -not $SkipConfirm) {
            $elevPrompt = Get-WinForgeText -Key "MsgConfirmElevateToApply"
            $elevAns = [System.Windows.MessageBox]::Show($sync.Form, $elevPrompt, "WinForge", [System.Windows.MessageBoxButton]::YesNoCancel, [System.Windows.MessageBoxImage]::Warning)
            if ($elevAns -eq [System.Windows.MessageBoxResult]::Cancel) { return }
            if ($elevAns -eq [System.Windows.MessageBoxResult]::Yes) {
                if (Invoke-WinForgeElevate -AutoApply) { return }
            }
        }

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
    } else {
        $hibernationSel = $null
    }

    $sync.CancelSetupRequested = $false
    Set-WinForgeApplyButtonsEnabled -Enabled $false

    if ($sync.Controls["BorderReviewResult"]) {
        $sync.Controls["BorderReviewResult"].Visibility = [System.Windows.Visibility]::Collapsed
    }

    $wingetScope = if ($sync.WingetScope) { [string]$sync.WingetScope } else { "" }
    $powerPlanDisp = if ($sync.Controls["CmbPowerPlan"] -and $sync.Controls["CmbPowerPlan"].SelectedItem) { [string]$sync.Controls["CmbPowerPlan"].SelectedItem.Display } else { "" }
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{
        AppIds = $appIds; GpuIds = $gpuWingetIds; DebloatIds = $debloatIds; QueuedServices = $queuedServices; Tweaks = $tweakList
        RemoveOneDrive = $removeOneDrive; RemoveEdge = $removeEdge; DisableDefender = $disableDefender; RemoveXbox = $removeXbox
        CleanCache = $cleanCache; DisableNewStartup = $disableNewStartup; CleanNewShortcuts = $cleanNewShortcuts; SmartMaint = $smartMaint
        CreateRestore = $createRestore; DnsMode = $dnsSel; DnsDisplay = $dnsDisplay; UpdatePolicy = $upPolicy
        PowerPlanGuid = $powerPlanGuid; Hibernation = $hibernationSel; HostsGuard = $hostsGuard; ComputerName = $compName; PowerPlanDisplay = $powerPlanDisp; WingetScope = $wingetScope
    } -ScriptBlock {
        param($AppIds, $GpuIds, $DebloatIds, $QueuedServices, $Tweaks, $RemoveOneDrive, $RemoveEdge, $DisableDefender, $RemoveXbox, $CleanCache, $DisableNewStartup, $CleanNewShortcuts, $SmartMaint, $CreateRestore, $DnsMode, $DnsDisplay, $UpdatePolicy, $PowerPlanGuid, $Hibernation, $HostsGuard, $ComputerName, $PowerPlanDisplay, $WingetScope)
        $setupSw = [System.Diagnostics.Stopwatch]::StartNew()
        $appsOk = 0; $appsSkip = 0; $appsFail = 0; $installedAppNames = @(); $skippedAppNames = @(); $failedAppNames = @(); $failedAppIds = @(); $failureDetails = @(); $twOk = 0; $twFail = 0; $appliedTweakTitles = @(); $debCount = 0; $otherFail = 0; $dnsChanged = $false; $offlineSkip = $false; $wingetReboot = $false; $defChanged = $false; $restorePointFailed = $false; $snapshotPath = ""; $shortcutsRemoved = 0; $startupDisabled = 0; $renamedComp = ""; $compReboot = $false
        $null = Set-WinForgeSleepPrevention -Enable $true
        try {

        $progTotal = @($Tweaks).Count + @($AppIds).Count + @($GpuIds).Count + @($QueuedServices).Count + $(if ($CreateRestore) { 1 } else { 0 }) + $(if ($SmartMaint) { 1 } else { 0 }) + $(if ($DnsMode -and $DnsMode -ne "__KEEP__") { 1 } else { 0 }) + $(if ($UpdatePolicy -and $UpdatePolicy -ne "Keep") { 1 } else { 0 }) + $(if ($PowerPlanGuid) { 1 } else { 0 }) + $(if ($null -ne $Hibernation) { 1 } else { 0 }) + $(if ($HostsGuard -eq $true) { 1 } else { 0 }) + $(if ($ComputerName) { 1 } else { 0 }) + $(if ($DebloatIds -and $DebloatIds.Count -gt 0) { 1 } else { 0 }) + $(if ($RemoveOneDrive) { 1 } else { 0 }) + $(if ($RemoveEdge) { 1 } else { 0 }) + $(if ($DisableDefender) { 1 } else { 0 }) + $(if ($RemoveXbox) { 1 } else { 0 }) + $(if ($CleanCache) { 1 } else { 0 })
        $progCur = 0

        $sync["ActiveSetupStage"] = 1
        if ($CreateRestore) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message (Get-WinForgeText -Key "OptCreateRestorePoint")
            if (-not (New-WinForgeRestorePoint)) { $restorePointFailed = $true }
        }
        if ($SmartMaint -and -not $sync.CancelSetupRequested -and (Get-Command Invoke-WinForgeSmartMaintenance -ErrorAction SilentlyContinue)) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message (Get-WinForgeText -Key "LblSmartMaintShort")
            $null = Invoke-WinForgeSmartMaintenance
        }
        $sync["ActiveSetupStage"] = 2
        if ($Tweaks -and $Tweaks.Count -gt 0 -and -not $sync.CancelSetupRequested) {
            if (Get-Command New-WinForgeTweakSnapshot -ErrorAction SilentlyContinue) {
                $snapshotPath = New-WinForgeTweakSnapshot -Tweaks $Tweaks
            }
            $twMsg = Get-WinForgeText -Key "ProgressApplyingTweaks"
            foreach ($tw in $Tweaks) {
                if ($sync.CancelSetupRequested) {
                    Write-WinForgeLog -Level "WARN" -Component "Tweaks" -Message "Tweak application cancelled by user."
                    break
                }
                $progCur++
                Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "$twMsg ($($tw.Title))"
                if (Invoke-WinForgeTweak -Tweak $tw -Action "Apply") {
                    $twOk++
                    $appliedTweakTitles += [string]$tw.Title
                } else {
                    $twFail++
                }
            }
        }
        if ($UpdatePolicy -and $UpdatePolicy -ne "Keep" -and -not $sync.CancelSetupRequested) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "Windows Update: $UpdatePolicy"
            if (Set-WinForgeWindowsUpdatePolicy -PolicyMode $UpdatePolicy) { $twOk++ } else { $otherFail++ }
        }
        if ($PowerPlanGuid -and -not $sync.CancelSetupRequested -and (Get-Command Set-WinForgePowerPlan -ErrorAction SilentlyContinue)) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "Power Plan -> $PowerPlanGuid"
            if (Set-WinForgePowerPlan -PlanGuidOrAlias $PowerPlanGuid) { $twOk++ } else { $otherFail++ }
        }
        if ($null -ne $Hibernation -and -not $sync.CancelSetupRequested -and (Get-Command Set-WinForgeHibernationEnabled -ErrorAction SilentlyContinue)) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "Hibernation -> $([bool]$Hibernation)"
            if (Set-WinForgeHibernationEnabled -Enabled ([bool]$Hibernation)) { $twOk++ } else { $otherFail++ }
        }
        if ($HostsGuard -eq $true -and -not $sync.CancelSetupRequested -and (Get-Command Invoke-WinForgeHostsTelemetryGuard -ErrorAction SilentlyContinue)) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message (Get-WinForgeText -Key "LblHostsGuardShort")
            if (Invoke-WinForgeHostsTelemetryGuard -Enable $true) { $twOk++ } else { $otherFail++ }
        }
        if (-not $sync.CancelSetupRequested) {
            if ($DnsMode -eq "__DHCP__") {
                $progCur++
                Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "DNS -> DHCP"
                if (Invoke-WinForgePhysicalAdaptersDns -Reset) { $dnsChanged = $true } else { $otherFail++ }
            } elseif ($DnsMode -eq "__AUTO__") {
                $progCur++
                $pickedDns = if (Get-Command Select-WinForgeFastestDnsProvider -ErrorAction SilentlyContinue) { Select-WinForgeFastestDnsProvider } else { "" }
                if ($pickedDns) {
                    Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "DNS -> $pickedDns"
                    if (Invoke-WinForgePhysicalAdaptersDns -ProviderName $pickedDns) {
                        $dnsChanged = $true
                        $DnsDisplay = $pickedDns
                    } else { $otherFail++ }
                } else {
                    Write-WinForgeLog -Level "WARN" -Component "DNS" -Message "Auto-DNS skipped (no reachable resolver)."
                }
            } elseif ($DnsMode -and $DnsMode -ne "__KEEP__") {
                $progCur++
                Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "DNS -> $DnsMode"
                if (Invoke-WinForgePhysicalAdaptersDns -ProviderName $DnsMode) { $dnsChanged = $true } else { $otherFail++ }
            }
        }
        $sync["ActiveSetupStage"] = 3
        if ($DebloatIds -and $DebloatIds.Count -gt 0 -and -not $sync.CancelSetupRequested) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message (Get-WinForgeText -Key "ProgressApplyingCleanup")
            $debCount = [int](Remove-WinForgeAppxPackages -PackageIds $DebloatIds)
        }
        if ($QueuedServices -and $QueuedServices.Count -gt 0 -and -not $sync.CancelSetupRequested -and (Get-Command Set-WinForgeServiceStartMode -ErrorAction SilentlyContinue)) {
            foreach ($qs in $QueuedServices) {
                if ($sync.CancelSetupRequested) { break }
                $progCur++
                Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "$($qs.Name) -> $($qs.TargetMode)"
                if (Set-WinForgeServiceStartMode -ServiceName $qs.Name -StartMode $qs.TargetMode) { $debCount++ } else { $otherFail++ }
            }
        }
        if ($RemoveOneDrive -and -not $sync.CancelSetupRequested) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "OneDrive"
            if (Invoke-WinForgeOneDriveUninstall) { $debCount++ } else { $otherFail++ }
        }
        if ($RemoveEdge -and -not $sync.CancelSetupRequested) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "Microsoft Edge"
            if (Invoke-WinForgeEdgeUninstall) { $debCount++ } else { $otherFail++ }
        }
        if ($DisableDefender -and -not $sync.CancelSetupRequested) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "Windows Defender"
            if (Invoke-WinForgeDisableDefender) { $defChanged = $true } else { $otherFail++ }
        }
        if ($RemoveXbox -and -not $sync.CancelSetupRequested) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "Xbox & Game Bar"
            if (Invoke-WinForgeXboxUninstall) { $debCount++ } else { $otherFail++ }
        }

        $sync["ActiveSetupStage"] = 4

        $baselineStartupKeys = @()
        $baselineShortcuts = @()
        $needOnline = (($GpuIds -and $GpuIds.Count -gt 0) -or ($AppIds -and $AppIds.Count -gt 0))
        if ($needOnline -and -not $sync.CancelSetupRequested) {
            if ($DisableNewStartup -and (Get-Command Get-WinForgeStartupItems -ErrorAction SilentlyContinue)) {
                $baselineStartupKeys = @(Get-WinForgeStartupItems | ForEach-Object { if ($_.PSObject.Properties["Key"] -and $_.Key) { [string]$_.Key } else { [string]$_.Id } })
            }
            if ($CleanNewShortcuts -and (Get-Command Get-WinForgeDesktopShortcutSnapshot -ErrorAction SilentlyContinue)) {
                $baselineShortcuts = @(Get-WinForgeDesktopShortcutSnapshot)
            }
        }
        $hasNet = if ($needOnline -and -not $sync.CancelSetupRequested) { Test-WinForgeInternetConnection } else { $true }
        if ($sync.CancelSetupRequested) {
            $appsSkip += $AppIds.Count + $GpuIds.Count
        } elseif ($needOnline -and -not $hasNet) {
            $offlineSkip = $true
            $appsSkip += $AppIds.Count + $GpuIds.Count
            Write-WinForgeLog -Level "WARN" -Component "Network" -Message "No internet connection detected. Skipped online package downloads; local tweaks & cleanup finished."
        } else {
            if ($GpuIds -and $GpuIds.Count -gt 0) {
                $null = Resolve-WinForgeAutoWinget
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
                    $code = Invoke-WinForgeWingetInstallById -RawId $pkg -Scope $WingetScope
                    if (Test-WinForgeWingetSuccessCode -ExitCode $code) {
                        if ($code -eq 3010 -or $code -eq 1641) { $wingetReboot = $true }
                        $appsOk++
                    } else {
                        $appsFail++
                        $failedAppNames += $norm.PackageId
                        if (Get-Command Get-WinForgeWingetFailureReason -ErrorAction SilentlyContinue) {
                            $gDiag = Get-WinForgeWingetFailureReason -ExitCode ([int]$code)
                            $failureDetails += [PSCustomObject]@{ Name = $norm.PackageId; WingetId = $pkg; ExitCode = [int]$code; ReasonKey = $gDiag.ReasonKey; Reason = $gDiag.Reason }
                        }
                    }
                }
            }
            if ($AppIds -and $AppIds.Count -gt 0 -and -not $sync.CancelSetupRequested) {
                $onPkgProg = {
                    param($idx, $total, $appName, $wingetId)
                    $pMsg = Get-WinForgeText -Key "MsgInstallingProgress" -FormatArgs @($idx, $total, $appName)
                    $sync.PendingProgressState = @{
                        IsDeterminate = $true
                        IsBusy        = $true
                        Current       = ($progCur + $idx)
                        Total         = $progTotal
                        Label         = $pMsg
                        Dirty         = $true
                    }
                }
                $appRes = Install-WinForgeApps -AppIds $AppIds -ProgressOffset $progCur -ProgressTotal $progTotal -Scope $WingetScope -OnItemProgress $onPkgProg
                $progCur += $AppIds.Count
                if ($appRes) {
                    $appsOk += $appRes.Installed
                    $appsSkip += $appRes.Skipped
                    $appsFail += $appRes.Failed
                    if ($appRes.InstalledNames) { $installedAppNames += @($appRes.InstalledNames) }
                    if ($appRes.SkippedNames) { $skippedAppNames += @($appRes.SkippedNames) }
                    if ($appRes.FailedNames) { $failedAppNames += @($appRes.FailedNames) }
                    if ($appRes.FailedIds) { $failedAppIds += @($appRes.FailedIds) }
                    if ($appRes.PSObject.Properties["FailureDetails"] -and $appRes.FailureDetails) { $failureDetails += @($appRes.FailureDetails) }
                    if ($appRes.RebootRequired) { $wingetReboot = $true }
                }
            }
            if (-not $sync.CancelSetupRequested) {
                if ($DisableNewStartup -and (Get-Command Disable-WinForgeNewStartupEntries -ErrorAction SilentlyContinue)) {
                    $stRes = Disable-WinForgeNewStartupEntries -BaselineKeys $baselineStartupKeys
                    if ($stRes) { $startupDisabled = [int]$stRes.DisabledCount }
                }
                if ($CleanNewShortcuts -and (Get-Command Remove-WinForgeNewDesktopShortcuts -ErrorAction SilentlyContinue)) {
                    $scRes = Remove-WinForgeNewDesktopShortcuts -BaselinePaths $baselineShortcuts
                    if ($scRes) {
                        $shortcutsRemoved = if ($scRes.PSObject.Properties["RemovedCount"]) { [int]$scRes.RemovedCount } elseif ($scRes.PSObject.Properties["RemovedPaths"]) { @($scRes.RemovedPaths).Count } else { 0 }
                    }
                }
            }
        }
        if ($ComputerName -and -not $sync.CancelSetupRequested -and (Get-Command Set-WinForgeComputerName -ErrorAction SilentlyContinue)) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "PC -> $ComputerName"
            $cnRes = Set-WinForgeComputerName -NewName $ComputerName
            if ($cnRes -and $cnRes.Success) {
                if ($cnRes.Changed) { $renamedComp = $ComputerName }
                if ($cnRes.RebootRequired) { $compReboot = $true }
            } else {
                $otherFail++
            }
        }
        if ($CleanCache -and -not $sync.CancelSetupRequested) {
            $progCur++
            Set-WinForgeProgress -Current $progCur -Total $progTotal -Message (Get-WinForgeText -Key "ProgressApplyingCleanup")
            if (-not (Invoke-WinForgePostCacheCleanup)) { $otherFail++ }
        }

        if (-not $sync.CancelSetupRequested -and ($twOk -gt 0 -or $debCount -gt 0 -or $dnsChanged -or $defChanged)) {
            Invoke-WinForgeAutoShellRefresh -Tweaks $Tweaks
        } else {
            Send-WinForgeShellSettingChange
        }
        $wasCancelled = [bool]$sync.CancelSetupRequested
        if ($wasCancelled) {
            Write-WinForgeLog -Level "WARN" -Component "WinForge" -Message "Setup stopped after user cancellation request."
        } else {
            Write-WinForgeLog -Level "OK" -Component "WinForge" -Message "Queued workstation setup complete."
        }
        $setupSw.Stop()
        $elapsedSec = [math]::Round($setupSw.Elapsed.TotalSeconds, 1)
        $needRebootVal = ($twOk -gt 0 -or $debCount -gt 0 -or $dnsChanged -or $wingetReboot -or $defChanged -or $compReboot)
        $repLines = @(
            (Get-WinForgeText -Key "ReportSetupTitle" -FormatArgs @([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss'))),
            (Get-WinForgeText -Key "ReportLineDuration" -FormatArgs @($elapsedSec, $wasCancelled, $needRebootVal)),
            (Get-WinForgeText -Key "ReportLineAppsStats" -FormatArgs @($appsOk, $appsSkip, $appsFail)),
            (Get-WinForgeText -Key "ReportLineTweakStats" -FormatArgs @($twOk, $twFail, $debCount, $dnsChanged))
        )
        if ($installedAppNames.Count -gt 0) { $repLines += (Get-WinForgeText -Key "ReportLineInstalled" -FormatArgs @(($installedAppNames -join ', '))) }
        if ($skippedAppNames.Count -gt 0)   { $repLines += (Get-WinForgeText -Key "ReportLineSkipped" -FormatArgs @(($skippedAppNames -join ', '))) }
        if ($failedAppNames.Count -gt 0)    { $repLines += (Get-WinForgeText -Key "ReportLineFailed" -FormatArgs @(($failedAppNames -join ', '))) }
        if ($failureDetails.Count -gt 0) {
            foreach ($fd in $failureDetails) {
                $repLines += "  - $($fd.Name) ($($fd.WingetId)): $($fd.Reason) [exit $($fd.ExitCode)]"
            }
        }
        if ($appliedTweakTitles.Count -gt 0){ $repLines += (Get-WinForgeText -Key "ReportLineAppliedTw" -FormatArgs @(($appliedTweakTitles -join ', '))) }
        if ($snapshotPath)                   { $repLines += (Get-WinForgeText -Key "ReportLineSnapshot" -FormatArgs @($snapshotPath)) }
        if ($restorePointFailed)             { $repLines += (Get-WinForgeText -Key "ReviewRestorePointSkippedNote") }
        $repText = $repLines -join [Environment]::NewLine

        if ($twFail -gt 0 -and $twOk -eq 0 -and $snapshotPath -and (Get-Command Restore-WinForgeTweakSnapshot -ErrorAction SilentlyContinue)) {
            Write-WinForgeLog -Level "WARN" -Component "Snapshot" -Message "Auto-restoring pre-change tweak snapshot after failure..."
            $null = Restore-WinForgeTweakSnapshot -SnapshotPath $snapshotPath
        }
        $sync["ActiveSetupStage"] = 5

        return [PSCustomObject]@{
            AppsInstalled     = $appsOk
            AppsSkipped       = $appsSkip
            AppsFailed        = $appsFail
            InstalledAppNames = @($installedAppNames)
            SkippedAppNames   = @($skippedAppNames)
            FailedAppNames    = @($failedAppNames)
            FailedAppIds      = @($failedAppIds)
            FailureDetails    = @($failureDetails)
            TweaksApplied     = $twOk
            TweaksFailed      = $twFail
            AppliedTweakTitles= @($appliedTweakTitles)
            OtherFailed       = $otherFail
            DebloatRemoved    = $debCount
            ShortcutsRemoved  = $shortcutsRemoved
            StartupDisabled   = $startupDisabled
            RenamedComputer   = $renamedComp
            Dns               = $DnsDisplay
            PowerPlan         = $PowerPlanDisplay
            OfflineSkipped    = $offlineSkip
            RestorePointFailed= $restorePointFailed
            SnapshotPath      = $snapshotPath
            Cancelled         = $wasCancelled
            ElapsedSeconds    = $elapsedSec
            DetailedReport    = $repText
            NeedReboot        = $needRebootVal
        }
        } catch {
            Write-WinForgeLog -Level "ERR" -Component "Setup" -Message "Setup encountered an unexpected error: $($_.Exception.Message)"
            if ($snapshotPath -and (Get-Command Restore-WinForgeTweakSnapshot -ErrorAction SilentlyContinue)) {
                Write-WinForgeLog -Level "WARN" -Component "Snapshot" -Message "Auto-rolling back registry snapshot after setup error..."
                $null = Restore-WinForgeTweakSnapshot -SnapshotPath $snapshotPath
            }
            throw
        } finally {
            $null = Set-WinForgeSleepPrevention -Enable $false
        }
    } -OnComplete {
        param($res)
        Set-WinForgeApplyButtonsEnabled -Enabled $true
        $sync.LastFailedAppIds = if ($res -and $res.FailedAppIds) { @($res.FailedAppIds) } else { @() }
        $sync.LastSetupReportModel = $res
        if ($sync.Controls -and $sync.Controls["BtnTweaksRestoreSnapshot"] -and (Get-Command Get-WinForgeLatestTweakSnapshot -ErrorAction SilentlyContinue)) {
            $hasSnap = [bool](Get-WinForgeLatestTweakSnapshot)
            $sync.Controls["BtnTweaksRestoreSnapshot"].Visibility = if ($hasSnap) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            if ($sync.Controls["BtnTweaksSnapshotDiff"]) { $sync.Controls["BtnTweaksSnapshotDiff"].Visibility = if ($hasSnap) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed } }
            if ($sync.Controls["BtnMaintRestoreSnapshot"]) { $sync.Controls["BtnMaintRestoreSnapshot"].IsEnabled = $hasSnap }
        }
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
            if ($res.FailedAppNames -and $res.FailedAppNames.Count -gt 0) {
                $body += "  |  " + (Get-WinForgeText -Key "ReviewFailedAppsNote" -FormatArgs @(($res.FailedAppNames -join ", ")))
            }
            if ($res.RestorePointFailed) { $body += "  |  " + (Get-WinForgeText -Key "ReviewRestorePointSkippedNote") }
            if ($res.Cancelled) { $body += "  |  " + (Get-WinForgeText -Key "ReviewCancelledNote") }
            if ($res.OfflineSkipped) { $body += "  |  " + (Get-WinForgeText -Key "ReviewOfflineNote") }
            if ($res.NeedReboot) { $body += "  |  " + (Get-WinForgeText -Key "ReviewRebootNote") }
            $sync.Controls["TxtReviewResultDetail"].Text = $body
            $sync.LastSetupReportText = if ($res.DetailedReport) { [string]$res.DetailedReport } else { $body }
            if ($sync.Controls["TxtReviewDetailedReport"]) {
                $sync.Controls["TxtReviewDetailedReport"].Text = $sync.LastSetupReportText
                $sync.Controls["TxtReviewDetailedReport"].BorderBrush = $bc.ConvertFromString($pal.Dot)
                $sync.Controls["TxtReviewDetailedReport"].Visibility = [System.Windows.Visibility]::Visible
            }
            if ($sync.Controls["BtnRetryFailed"]) {
                $hasFails = ($sync.LastFailedAppIds.Count -gt 0)
                $sync.Controls["BtnRetryFailed"].Visibility = if ($hasFails) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
                if ($hasFails) { $null = $sync.Controls["BtnRetryFailed"].Focus() }
            }
            $sync["LastSetupSnapshotPath"] = if ($res.SnapshotPath) { [string]$res.SnapshotPath } else { "" }
            if ($sync.Controls["BtnReviewRollback"]) {
                $hasSnapRes = (-not [string]::IsNullOrWhiteSpace($sync["LastSetupSnapshotPath"])) -and (Test-Path -LiteralPath $sync["LastSetupSnapshotPath"])
                $sync.Controls["BtnReviewRollback"].Visibility = if ($hasSnapRes) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
            if ($sync.Controls["BtnRebootNow"]) {
                $sync.Controls["BtnRebootNow"].Visibility = if ($res.NeedReboot) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
            $sync.Controls["BorderReviewResult"].Visibility = [System.Windows.Visibility]::Visible

            if ($totalFail -gt 0) {
                if ($sync.Controls["BorderLogContainer"]) { $sync.Controls["BorderLogContainer"].Visibility = [System.Windows.Visibility]::Visible }
                if ($sync.Controls["BtnToggleLogs"]) { $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnHideLogs" }
            }
        }
        Invoke-WinForgeAutoPostSetupSync
        if ($res -and (-not $res.Cancelled) -and $sync.Controls -and $sync.Controls["CmbPostAction"] -and $sync.Controls["CmbPostAction"].SelectedItem) {
            $pa = [string]$sync.Controls["CmbPostAction"].SelectedItem.RawKey
            if ($pa -eq "Restart") {
                try { & shutdown.exe /r /t 15 2>$null | Out-Null } catch { }
            } elseif ($pa -eq "Shutdown") {
                try { & shutdown.exe /s /t 15 2>$null | Out-Null } catch { }
            }
        }
    }
}
