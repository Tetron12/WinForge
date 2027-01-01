# WinForge UI Wizard & Orchestration - Express Flow, Review Summary, Dry-Run & Setup Execution

# === 1. Express Navigation & Step State ===

function Test-WinForgeStepReady {
    <# Allows Home (0) and Apps (1) immediately while Review (5) waits for active catalog scans (1,3,4) to settle. #>
    param([int]$StepIndex)

    if (-not $sync.StepScanning -or $StepIndex -lt 5) { return $true }
    foreach ($k in @(1, 3, 4)) {
        if ($sync.StepScanning[$k]) { return $false }
    }
    return $true
}

function Get-WinForgeWizardStepOrder {
    <# Express-only flow: Home (0) -> Select Applications (1) -> Review & Apply (5). #>
    return @(0, 1, 5)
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
        return $order[[Math]::Min($order.Count - 1, $idx + 1)]
    }
    return $order[[Math]::Max(0, $idx - 1)]
}

function Start-WinForgeFadeSlideIn {
    <# Plays a crisp, subtle 165ms Fluent-style fade + 6px lift when switching views. #>
    param([System.Windows.UIElement]$Element)
    if (-not $Element) { return }
    try {
        $ease = New-Object System.Windows.Media.Animation.CubicEase
        $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
        $dur = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(165))
        $Element.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
        $Element.Opacity = 0.0
        $aOp = New-Object System.Windows.Media.Animation.DoubleAnimation(0.0, 1.0, $dur)
        $aOp.EasingFunction = $ease
        $Element.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $aOp)

        $tt = $Element.RenderTransform -as [System.Windows.Media.TranslateTransform]
        if (-not $tt) {
            $tt = New-Object System.Windows.Media.TranslateTransform(0, 6)
            $Element.RenderTransform = $tt
        }
        $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $null)
        $tt.Y = 6.0
        $aY = New-Object System.Windows.Media.Animation.DoubleAnimation(6.0, 0.0, $dur)
        $aY.EasingFunction = $ease
        $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $aY)
    } catch { <# Slide animation is optional visual polish #> $null = $_ }
}

function Set-WinForgeExpressHomeView {
    <# Switches Home (Step 0) between the welcome button and Step 1 / 3 Optional Windows Components. #>
    param([bool]$ShowModules = $false)
    $prev = [bool]$sync.InExpressModulesView
    if ($sync) { $sync.InExpressModulesView = $ShowModules }
    if (-not ($sync -and $sync.Controls)) { return }
    $gm = $sync.Controls["GridHomeMain"]
    $ge = $sync.Controls["GridHomeExpressModules"]
    if ($gm) { $gm.Visibility = if ($ShowModules) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible } }
    if ($ge) { $ge.Visibility = if ($ShowModules) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed } }
    if ($prev -ne $ShowModules) {
        Start-WinForgeFadeSlideIn -Element $(if ($ShowModules) { $ge } else { $gm })
    }
    if ($ShowModules -and (Get-Command Sync-WinForgeTopCleanupBadges -ErrorAction SilentlyContinue)) {
        Sync-WinForgeTopCleanupBadges
    }
}

function Set-WinForgeWizardStep {
    <# Transitions between Home (0), Select Apps (1 -> Tab 1), and Review & Apply (5 -> Tab 2). #>
    param([int]$StepIndex)

    $clamped = switch ($StepIndex) {
        1 { 1 }
        5 { 5 }
        default { if ($StepIndex -ge 2) { 5 } else { 0 } }
    }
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
        $tabCount = $sync.Controls["MainTabs"].Items.Count
        $tabIdx = if ($clamped -eq 5 -and $tabCount -le 3) { 2 } elseif ($clamped -ge $tabCount) { [Math]::Max(0, $tabCount - 1) } else { $clamped }
        $sync.Controls["MainTabs"].SelectedIndex = $tabIdx
        if ($prevStep -ne $clamped) {
            $selTab = $sync.Controls["MainTabs"].SelectedItem -as [System.Windows.Controls.TabItem]
            if ($selTab -and $selTab.Content -is [System.Windows.UIElement]) {
                Start-WinForgeFadeSlideIn -Element $selTab.Content
            }
        }
    }
    if ($sync.Controls["WizardNavBar"]) {
        $sync.Controls["WizardNavBar"].Visibility = if ($clamped -eq 0) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($sync.Controls["BtnWizardNext"]) {
        $sync.Controls["BtnWizardNext"].Visibility = if ($clamped -ge 5) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($sync.Controls["WizardNavExpressPanel"]) {
        $sync.Controls["WizardNavExpressPanel"].Visibility = if ($clamped -ge 1) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    if ($sync.Controls["TxtExpressNavLabel"]) {
        if ($clamped -eq 1) {
            $sync.Controls["TxtExpressNavLabel"].Tag = $null
            $sync.Controls["TxtExpressNavLabel"].Text = "2 / 3"
        } elseif ($clamped -eq 5) {
            $sync.Controls["TxtExpressNavLabel"].Tag = $null
            $sync.Controls["TxtExpressNavLabel"].Text = "3 / 3"
        }
    }
    if ($sync.Controls["TxtWizardNextLabel"]) {
        $nextKey = if ($clamped -eq 1) { "BtnExpressApplyNow" } else { "BtnWizardNext" }
        $sync.Controls["TxtWizardNextLabel"].Tag = "loc:$nextKey"
        $sync.Controls["TxtWizardNextLabel"].Text = Get-WinForgeText -Key $nextKey
    }
    if ($clamped -eq 0) {
        Set-WinForgeExpressHomeView -ShowModules ([bool]$sync.InExpressModulesView)
    } elseif ($clamped -eq 5) {
        Update-WinForgeReviewSummary
    }
    if ($sync.Controls["BtnCancelSetup"]) {
        $sync.Controls["BtnCancelSetup"].Visibility = if ($sync.IsApplyingSetup -and ($clamped -ne 5)) {
            [System.Windows.Visibility]::Visible
        } else {
            [System.Windows.Visibility]::Collapsed
        }
    }
}

# === 2. Default Safe Selections ===

function Set-WinForgeDefaultSelections {
    <# Applies the default safe tweaks, bloatware list, and telemetry service modes (Apps stay unselected in GUI). #>
    param([switch]$InitialSync)

    $defaults = Get-WinForgeDefaults
    if (-not $defaults) { return }
    if (-not $InitialSync) { $sync.UserOverrodeSelections = $true }

    if ($sync.AppItems -and (-not ($InitialSync -and $sync.UserTouchedApps))) {
        foreach ($a in $sync.AppItems) {
            $a.IsSelected = $false
        }
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppsView
    }
    if ($sync.TweakItems) {
        foreach ($t in $sync.TweakItems) {
            $want = ($defaults.Tweaks -contains $t.Id)
            $t.IsSelected = ($want -and ($t.StateKey -ne "StatusApplied"))
        }
    }
    if ($sync.DebloatItems) {
        foreach ($d in $sync.DebloatItems) {
            $isPres = if ($sync.InstalledAppxSet) { $sync.InstalledAppxSet.Contains($d.PackageId) } else { $true }
            $d.IsSelected = ($defaults.DebloatDefaultSafe -and $d.SelectedByDefault -and $isPres)
        }
    }
    $svcModes = @{}
    if ($defaults.ServiceModes) {
        foreach ($sk in $defaults.ServiceModes.Keys) {
            if ($sk -and $defaults.ServiceModes[$sk]) { $svcModes[[string]$sk] = [string]$defaults.ServiceModes[$sk] }
        }
    }
    $sync["SelectedServiceModes"] = $svcModes
    if (-not $InitialSync) {
        $twCnt  = if ($sync.TweakItems) { @($sync.TweakItems | Where-Object { $_.IsSelected }).Count } else { 0 }
        $debCnt = if ($sync.DebloatItems) { @($sync.DebloatItems | Where-Object { $_.IsSelected }).Count } else { 0 }
        Write-WinForgeLog -Level "INFO" -Component "Setup" -Message "Defaults queued ($twCnt tweaks, $debCnt cleanup, $($svcModes.Count) services)."
    }
}

function Set-WinForgeExpressRecommendedDefaults {
    <# Prepares safe default setup: Smart Maintenance, Bloatware, Safe Tweaks, Battery-aware Power Plan, Hosts Guard, Auto-Fastest DNS & Post-Setup Cache Cleanup. #>
    Set-WinForgeDefaultSelections
    $hasBattery = $false
    if ($sync.LastTelemetry -and $null -ne $sync.LastTelemetry.HasBattery) {
        $hasBattery = [bool]$sync.LastTelemetry.HasBattery
    } elseif (Get-Command Get-WinForgeSystemTelemetry -ErrorAction SilentlyContinue) {
        try {
            $hwTel = Get-WinForgeSystemTelemetry
            if ($hwTel -and $null -ne $hwTel.HasBattery) { $hasBattery = [bool]$hwTel.HasBattery }
        } catch { <# Default to desktop power profile when battery probe fails #> $null = $_ }
    }
    $sync.SelectedSmartMaintenance = $true
    $sync.SelectedPowerPlanGuid = if ($hasBattery) { "" } else { "ULTIMATE" }
    $sync.SelectedHostsGuard = $true
    $sync.SelectedDns = "__AUTO__"
    $sync.SelectedCleanCache = $true

    if ($sync.TweakItems) {
        $ultTw = $sync.TweakItems | Where-Object { $_.Id -eq "WinForge_UltimatePerformance" } | Select-Object -First 1
        $ptTw  = $sync.TweakItems | Where-Object { $_.Id -eq "FC_DisablePowerThrottling" } | Select-Object -First 1
        if ($ultTw) {
            # Ultimate Performance is handled via SelectedPowerPlanGuid on desktop to avoid running Set-WinForgePowerPlan twice
            $ultTw.IsSelected = $false
        }
        if ($hasBattery -and $ptTw) {
            $ptTw.IsSelected = $false
        }
    }
    $pwrLabel = if ($hasBattery) { "Balanced(Laptop)" } else { "Ultimate(Desktop)" }
    Write-WinForgeLog -Level "OK" -Component "Setup" -Message "Ready (SmartMaint, $pwrLabel, HostsGuard, AutoDNS)."
}

# === 4. Catalog, Runtime, GPU & Post-Action Sync ===

function New-WinForgeLocalizedGpuCards {
    <# Builds localized GPU diagnostic card models for summary/report consumption. #>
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
        $btnToolLabel = if ($primaryTool -eq "TechPowerUp.GPU-Z") { Get-WinForgeText -Key "BtnInstallGpuDiag" } else { "$btnTool ($toolShort)" }
        $vStyle = switch -Regex ([string]$g.VendorName) {
            'NVIDIA'         { @{ Bg = "#12261C"; Border = "#225943"; Fg = "#3DB58A" } }
            'AMD|ATI|Radeon' { @{ Bg = "#2C1619"; Border = "#7F1D1D"; Fg = "#F87171" } }
            default          { @{ Bg = "#22262E"; Border = "#2E3440"; Fg = "#A6B0BD" } }
        }
        $cards += [PSCustomObject]@{
            Name               = $g.Name
            VendorTag          = if ($g.VendorId) { "VEN_$($g.VendorId) / DEV_$($g.DeviceId)" } else { $g.VendorName }
            VendorAccentBg     = $vStyle.Bg
            VendorAccentBorder = $vStyle.Border
            VendorAccentFg     = $vStyle.Fg
            DriverDisplay      = if ($g.FriendlyVersion -ne $g.DriverVersion) { "$($g.FriendlyVersion) ($($g.DriverVersion))" } else { $g.DriverVersion }
            DriverDateDisplay  = if ($g.DriverAgeDays -ge 0) { "$($g.DriverDate) ($($g.DriverAgeDays)$daysShort)" } else { $g.DriverDate }
            InfAndVram         = "{0} / {1} MB" -f $(if ($g.InfName) { $g.InfName } else { "N/A" }), $g.VRAMMB
            WindowsUpdateInfo  = Get-WinForgeText -Key $g.WuKey -FormatArgs $g.WuArgs
            Recommendation     = Get-WinForgeText -Key $g.RecKey -FormatArgs $g.RecArgs
            PortalUrl          = $g.PortalUrl
            PrimaryToolId      = $primaryTool
            QueuePrimaryTool   = if ($prevTools.ContainsKey($g.Name)) { $prevTools[$g.Name] } else { $false }
            QueueDdu           = if ($prevDdu.ContainsKey($g.Name)) { $prevDdu[$g.Name] } else { $false }
            StatusBadge        = Get-WinForgeText -Key $g.StatusKey
            BadgeBg            = $pal.Bg; BadgeBorder = $pal.Dot; BadgeDot = $pal.Dot; BadgeFg = $pal.Fg
            LblDriverVer       = $lblVer; LblDriverDate = $lblDate; LblInfVram = $lblInf; LblWinUpdate = $lblWu
            BtnPortalText      = $btnPortal; BtnToolText = $btnToolLabel; BtnDduText = $btnDdu
        }
    }
    $sync.GpuCardsModel = $cards
}

function New-WinForgeLocalizedRuntimes {
    <# Initializes/localizes core runtime tracking models for deduplication against selected Apps. #>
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
}

function Update-WinForgeDnsBenchmarkUi {
    <# Placeholder hook called by the UI pump when background DNS benchmark rounds complete (Express picks fastest automatically). #>
    return
}

# === 5. Live Localization Sync ===

function Update-WinForgeLocalizedDynamicContent {
    New-WinForgeLocalizedGpuCards
    New-WinForgeLocalizedRuntimes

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
    }
    if ($sync.TweakItems) {
        foreach ($t in $sync.TweakItems) {
            $t.StateLabel = Get-WinForgeText -Key $t.StateKey
            $t.CategoryDisplay = Get-WinForgeCategoryText -RawCategory $t.Category
            if ($t.RawTitle) { $t.Title = Get-WinForgeCatalogLocalizedField -Kind "Tweak" -Id $t.Id -Field "Title" -DefaultText $t.RawTitle }
            if ($t.RawDescription) { $t.Description = Get-WinForgeCatalogLocalizedField -Kind "Tweak" -Id $t.Id -Field "Description" -DefaultText $t.RawDescription }
        }
    }
    Sync-WinForgeTopCleanupBadges
    if ($sync.Controls -and $sync.Controls["GridLogOverlay"] -and $sync.Controls["BtnToggleLogs"]) {
        $isVis = ($sync.Controls["GridLogOverlay"].Visibility -eq [System.Windows.Visibility]::Visible)
        $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key $(if ($isVis) { "BtnHideLogs" } else { "BtnShowLogs" })
    }
    if ($null -ne $sync.CurrentWizardStep) {
        Set-WinForgeWizardStep $sync.CurrentWizardStep
    }
}

# === 6. Review Summary & Queued Item Resolvers ===

function Get-WinForgeQueuedRuntimeItems {
    <# Returns selected runtimes excluding packages already queued in Apps. #>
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
    <# Resolves pending queued Windows service mode changes, filtering missing or already-matching services once scanned. #>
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
            if ([string]$cur.StartMode -eq "Disabled" -and $targetMode -eq "Manual") { continue }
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

function Sync-WinForgeDryRunToggleByAdmin {
    <# Forces Test mode ON and disabled (grayed out) without elevation; defaults OFF and enabled for Administrators. #>
    param([switch]$ApplyDefault)
    if (-not ($sync -and $sync.Controls -and $sync.Controls["ChkDryRunGui"])) { return }
    $chk = $sync.Controls["ChkDryRunGui"]
    $isAdm = if ($sync.LastTelemetry) { [bool]$sync.LastTelemetry.IsAdmin } else { Test-WinForgeAdmin }
    if (-not $isAdm) {
        $chk.IsChecked = $true
        $chk.IsEnabled = $false
    } else {
        $chk.IsEnabled = $true
        if ($ApplyDefault) {
            $chk.IsChecked = [bool]$sync.StartInDryRun
        }
    }
}

function Update-WinForgeReviewSummary {
    <# Updates the Review confirmation button count/style, disk warning, and elevation banner. #>
    Sync-WinForgeDryRunToggleByAdmin
    if ($sync.Controls["BtnReviewUndoAll"]) {
        $sync.Controls["BtnReviewUndoAll"].ToolTip = Get-WinForgeText -Key "TipUndoAll"
    }
    if ($sync.Controls["BtnReviewRollback"]) {
        $sync.Controls["BtnReviewRollback"].ToolTip = Get-WinForgeText -Key "TipUndoRegistryOnly"
    }
    $selApps = @($sync.AppItems | Where-Object { $_.IsSelected })
    $newApps = @($selApps | Where-Object { -not (Test-WinForgeAppInstalled $_) })

    $gpuCount = 0
    if ($sync.GpuCardsModel) {
        foreach ($g in $sync.GpuCardsModel) {
            if ($g.QueuePrimaryTool -and $g.PrimaryToolId) { $gpuCount++ }
            if ($g.QueueDdu) { $gpuCount++ }
        }
    }
    $gpuCount += @(Get-WinForgeQueuedRuntimeItems -SelectedApps $selApps).Count

    $compCount = 0
    foreach ($chkName in @("ChkExpressOneDrive", "ChkExpressEdge", "ChkExpressDefender", "ChkExpressXbox")) {
        if ($sync.Controls[$chkName] -and $sync.Controls[$chkName].IsChecked) { $compCount++ }
    }
    $debCount   = @($sync.DebloatItems | Where-Object { $_.IsSelected }).Count
    $svcCount   = @(Get-WinForgeQueuedServiceModes).Count
    $postCount  = $(if ($sync.SelectedCleanCache) { 1 } else { 0 }) + $(if ($sync.SelectedSmartMaintenance) { 1 } else { 0 }) + $(if ($sync.SelectedDisableNewStartup) { 1 } else { 0 }) + $(if ($sync.SelectedCleanNewShortcuts) { 1 } else { 0 })
    $tweakCount = @($sync.TweakItems | Where-Object { $_.IsSelected }).Count
    if ($sync.SelectedDns -and $sync.SelectedDns -ne "__KEEP__") { $tweakCount++ }
    if ($sync.SelectedUpdatePolicy -and $sync.SelectedUpdatePolicy -ne "Keep") { $tweakCount++ }
    if ($sync.SelectedPowerPlanGuid) { $tweakCount++ }
    if ($null -ne $sync.SelectedHibernation) { $tweakCount++ }
    if ($sync.SelectedHostsGuard -eq $true) { $tweakCount++ }

    $totalActions = $newApps.Count + $gpuCount + $compCount + $debCount + $svcCount + $postCount + $tweakCount
    if ($sync.Controls["BtnApplyAllSetup"]) {
        $isTestOnly = [bool]($sync.Controls["ChkDryRunGui"] -and $sync.Controls["ChkDryRunGui"].IsChecked)
        $applyKey = if ($isTestOnly) { "BtnApplyTestOnly" } else { "BtnApplyAllSetup" }
        $labelText = Get-WinForgeText -Key $applyKey -FormatArgs @($totalActions)
        if ($sync.Controls["TxtApplyAllSetup"]) {
            $sync.Controls["TxtApplyAllSetup"].Text = $labelText
        } else {
            $sync.Controls["BtnApplyAllSetup"].Content = $labelText
        }
        $bcApply = [System.Windows.Media.BrushConverter]::new()
        $grad = New-Object System.Windows.Media.LinearGradientBrush
        $grad.StartPoint = New-Object System.Windows.Point(0, 0)
        $grad.EndPoint   = New-Object System.Windows.Point(0, 1)
        if ($isTestOnly) {
            $grad.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.ColorConverter]::ConvertFromString("#14B8A6"), 0.0)))
            $grad.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.ColorConverter]::ConvertFromString("#0F766E"), 1.0)))
            $sync.Controls["BtnApplyAllSetup"].BorderBrush = $bcApply.ConvertFromString("#2DD4BF")
        } else {
            $grad.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.ColorConverter]::ConvertFromString("#3B82F6"), 0.0)))
            $grad.GradientStops.Add((New-Object System.Windows.Media.GradientStop([System.Windows.Media.ColorConverter]::ConvertFromString("#1D4ED8"), 1.0)))
            $sync.Controls["BtnApplyAllSetup"].BorderBrush = $bcApply.ConvertFromString("#60A5FA")
        }
        $sync.Controls["BtnApplyAllSetup"].Background = $grad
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
    <# Builds a concise localized system hardware, profile, and queued-action summary for clipboard/report export. #>
    $tel = if ($sync.LastTelemetry) { $sync.LastTelemetry } else { Get-WinForgeSystemTelemetry }
    $osText = if ($tel) { "$($tel.OSCaption) ($($tel.OSBuild))" } else { "Windows" }
    $cpuText = if ($tel) { $tel.CPUName } else { "-" }
    $ramText = if ($tel) { "$($tel.RAMTotalGB) GB" } else { "-" }
    $psText = if ($tel) { "PS $($tel.PSVersion)" } else { "PS $($PSVersionTable.PSVersion)" }
    $prof = "WinForge"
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
    $sync["ActiveSetupStage"] = if ($Enabled) { 0 } else { 1 }
    if ($Enabled) { $sync.CancelSetupRequested = $false }

    foreach ($btnName in @("BtnApplyAllSetup", "BtnHomeExpressStart", "BtnExpressToApps")) {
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

# === 7. Dry-Run Preview, Setup Execution & Completion Report ===

function New-WinForgeDryRunCommandReport {
    <# Builds a command-level simulation preview of every queued action without modifying Windows. #>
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
    $hasCtrl    = ($null -ne $sync -and $null -ne $sync.Controls)
    $dnsSel     = if ($sync.SelectedDns) { [string]$sync.SelectedDns } else { "__KEEP__" }
    $upPolSel   = if ($sync.SelectedUpdatePolicy) { [string]$sync.SelectedUpdatePolicy } else { "Keep" }
    $scopeStr   = if ($sync.WingetScope) { " --scope $($sync.WingetScope)" } else { "" }

    $lines = @(
        "[DRY-RUN] " + (Get-WinForgeText -Key "MsgDryRunDone"),
        ""
    )
    # Restore point is ALWAYS created automatically before applying changes
    $lines += "-> Checkpoint-Computer / SystemRestore::CreateRestorePoint"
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
    if ($hasCtrl -and $sync.Controls["ChkExpressOneDrive"] -and $sync.Controls["ChkExpressOneDrive"].IsChecked) { $lines += "-> [Cleanup] OneDriveSetup.exe /uninstall + DisableFileSyncNGSC=1" }
    if ($hasCtrl -and $sync.Controls["ChkExpressEdge"]     -and $sync.Controls["ChkExpressEdge"].IsChecked)     { $lines += "-> [Cleanup] Edge setup.exe --force-uninstall (keep WebView2)" }
    if ($hasCtrl -and $sync.Controls["ChkExpressDefender"] -and $sync.Controls["ChkExpressDefender"].IsChecked) { $lines += "-> [Cleanup] Disable Windows Defender & SmartScreen policies" }
    if ($hasCtrl -and $sync.Controls["ChkExpressXbox"]     -and $sync.Controls["ChkExpressXbox"].IsChecked)     { $lines += "-> [Cleanup] Remove Xbox Appx + AllowGameDVR=0" }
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
    if ($sync.SelectedCleanCache) {
        if (Get-Command Get-WinForgeCacheCleanupTargets -ErrorAction SilentlyContinue) {
            foreach ($ct in @(Get-WinForgeCacheCleanupTargets)) {
                $scopeNote = if ($ct.Filter) { "$($ct.Path)\$($ct.Filter)" } else { $ct.Path }
                $lines += "-> [Post] $($ct.Label): $scopeNote"
            }
        } else {
            $lines += "-> [Post] Clear %TEMP%, WU Cache, Delivery Optimization, WER, D3DSCache & Thumbnails"
        }
    }
    if ($sync.SelectedDisableNewStartup) {
        $lines += "-> [Post] Disable newly added Startup entries (diff vs pre-install baseline)"
    }
    if ($sync.SelectedCleanNewShortcuts) {
        $lines += "-> [Post] Remove newly added Desktop shortcuts (diff vs pre-install baseline)"
    }
    return ($lines -join [Environment]::NewLine)
}

function New-WinForgeAiReviewPrompt {
    <# Builds a complete AI-ready Markdown prompt with system context and every exact command that will execute. #>
    $tel = if ($sync.LastTelemetry) { $sync.LastTelemetry } else { Get-WinForgeSystemTelemetry }
    $hasCtrl = ($null -ne $sync -and $null -ne $sync.Controls)
    $selectedApps = @($sync.AppItems | Where-Object { $_.IsSelected -and (-not (Test-WinForgeAppInstalled $_)) })
    $debloatItems = @($sync.DebloatItems | Where-Object { $_.IsSelected })
    $tweakList    = @($sync.TweakItems | Where-Object { $_.IsSelected })
    $svcList      = @(Get-WinForgeQueuedServiceModes)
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
    $scopeStr = if ($sync.WingetScope) { " --scope $($sync.WingetScope)" } else { "" }
    $devType = if ($tel -and $tel.HasBattery) { "Laptop (HasBattery=True)" } elseif ($tel) { "Desktop (HasBattery=False)" } else { "Unknown" }

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("## System Info")
    if ($tel) {
        $osBuildFmt = if ([string]$tel.OSBuild -match 'Build') { [string]$tel.OSBuild } else { "Build $($tel.OSBuild)" }
        $lines.Add("- OS: $($tel.OSCaption) ($osBuildFmt)")
        $lines.Add("- CPU: $($tel.CPUName)")
        $lines.Add("- RAM: $($tel.RAMTotalGB) GB")
        $lines.Add("- Device: $devType")
        $lines.Add("- Free System Disk: $($tel.DiskFreeGB) GB")
        $lines.Add("- Admin: $($tel.IsAdmin)")
        $lines.Add("- PowerShell: $($tel.PSVersion)")
    }
    $lines.Add("- Locale: $($sync.CurrentLocale)")
    $lines.Add("")

    $lines.Add("## Safety & Maintenance")
    # Restore point is ALWAYS created automatically before applying changes
    $lines.Add("- ``Checkpoint-Computer -Description 'WinForge Pre-Configuration Checkpoint' -RestorePointType MODIFY_SETTINGS``")
    if ($tweakList.Count -gt 0) {
        $lines.Add("- Pre-change Registry Snapshot -> ``%TEMP%\WinForge\backups\latest_snapshot.json``")
    }
    if ($sync.SelectedSmartMaintenance) {
        $lines.Add("- ``winget source update`` (repair only if broken)")
        $lines.Add("- ``DISM.exe /Online /Cleanup-Image /CheckHealth`` (run /RestoreHealth + sfc /scannow only if unhealthy)")
        $lines.Add("- ``ipconfig /flushdns``")
    }
    $lines.Add("")

    if ($sync.SelectedPowerPlanGuid -or $null -ne $sync.SelectedHibernation -or $sync.SelectedHostsGuard -eq $true -or ($sync.SelectedDns -and $sync.SelectedDns -ne "__KEEP__") -or ($sync.SelectedUpdatePolicy -and $sync.SelectedUpdatePolicy -ne "Keep")) {
        $lines.Add("## System, Power & Network")
        if ($sync.SelectedPowerPlanGuid) {
            if ($sync.SelectedPowerPlanGuid -eq "ULTIMATE") {
                $lines.Add("- Activate Ultimate Performance power plan via ``Set-WinForgePowerPlan -PlanGuidOrAlias 'ULTIMATE'`` (reuses localized scheme or duplicates ``e9a42b02-d5df-448d-aa00-03f14749eb61``)")
            } else {
                $lines.Add("- ``powercfg /setactive $($sync.SelectedPowerPlanGuid)`` (via Set-WinForgePowerPlan)")
            }
        }
        if ($null -ne $sync.SelectedHibernation) {
            $hbArg = if ($sync.SelectedHibernation) { "on" } else { "off" }
            $lines.Add("- ``powercfg /hibernate $hbArg``")
        }
        if ($sync.SelectedHostsGuard -eq $true) {
            $lines.Add("- Hosts Guard: append telemetry/ad block entries to ``C:\Windows\System32\drivers\etc\hosts`` (reversible)")
        }
        $dnsSel = if ($sync.SelectedDns) { [string]$sync.SelectedDns } else { "__KEEP__" }
        if ($dnsSel -eq "__DHCP__") {
            $lines.Add("- ``Set-DnsClientServerAddress -ResetServerAddresses`` + netsh IPv4/IPv6 DHCP reset")
        } elseif ($dnsSel -eq "__AUTO__") {
            $lines.Add("- Auto-benchmark DNS latency -> ``Set-DnsClientServerAddress`` + ``Add-DnsClientDohServerAddress`` (fastest provider)")
        } elseif ($dnsSel -ne "__KEEP__") {
            $lines.Add("- ``Set-DnsClientServerAddress`` + ``Add-DnsClientDohServerAddress`` ($dnsSel)")
        }
        if ($sync.SelectedUpdatePolicy -and $sync.SelectedUpdatePolicy -ne "Keep") {
            $lines.Add("- ``Set-WinForgeWindowsUpdatePolicy -PolicyMode $($sync.SelectedUpdatePolicy)``")
        }
        $lines.Add("")
    }

    if ($tweakList.Count -gt 0) {
        $lines.Add("## Registry & Script Tweaks ($($tweakList.Count))")
        foreach ($tw in $tweakList) {
            $lines.Add("### $($tw.Title) (``$($tw.Id)`` | Category: $($tw.Category))")
            if ($tw.Raw -and $tw.Raw.Registry) {
                foreach ($r in $tw.Raw.Registry) {
                    $tStr = if ($r.PSObject.Properties["Type"] -and $r.Type) { [string]$r.Type } else { "REG" }
                    $vStr = if ($r.PSObject.Properties["ApplyValue"] -and $null -ne $r.ApplyValue) { [string]$r.ApplyValue } else { "" }
                    $dStr = if ($r.PSObject.Properties["DefaultValue"] -and $null -ne $r.DefaultValue) { " (default: $($r.DefaultValue))" } else { "" }
                    $lines.Add("- ``[$tStr] $($r.Path)\$($r.Name) = $vStr``$dStr")
                }
            }
            if ($tw.Raw -and $tw.Raw.ApplyScript) {
                foreach ($sc in @($tw.Raw.ApplyScript)) {
                    if (-not [string]::IsNullOrWhiteSpace([string]$sc)) {
                        $lines.Add("- ``PS> $sc``")
                    }
                }
            }
        }
        $lines.Add("")
    }

    $optRemovals = @()
    if ($hasCtrl -and $sync.Controls["ChkExpressOneDrive"] -and $sync.Controls["ChkExpressOneDrive"].IsChecked) { $optRemovals += "``OneDriveSetup.exe /uninstall`` + ``DisableFileSyncNGSC=1``" }
    if ($hasCtrl -and $sync.Controls["ChkExpressEdge"]     -and $sync.Controls["ChkExpressEdge"].IsChecked)     { $optRemovals += "``Edge setup.exe --uninstall --system-level --force-uninstall`` (keeps WebView2)" }
    if ($hasCtrl -and $sync.Controls["ChkExpressDefender"] -and $sync.Controls["ChkExpressDefender"].IsChecked) { $optRemovals += "Disable Windows Defender & SmartScreen policies" }
    if ($hasCtrl -and $sync.Controls["ChkExpressXbox"]     -and $sync.Controls["ChkExpressXbox"].IsChecked)     { $optRemovals += "Remove Xbox Appx packages + ``AllowGameDVR=0``" }
    if ($optRemovals.Count -gt 0 -or $debloatItems.Count -gt 0 -or $svcList.Count -gt 0) {
        $lines.Add("## Components, Appx Cleanup & Services")
        foreach ($o in $optRemovals) { $lines.Add("- [Component] $o") }
        foreach ($d in $debloatItems) { $lines.Add("- ``Get-AppxPackage -AllUsers '$($d.PackageId)' | Remove-AppxPackage -AllUsers`` (+ provisioned package removal)") }
        foreach ($s in $svcList) { $lines.Add("- ``Set-Service -Name '$($s.Name)' -StartupType $($s.TargetMode)``") }
        $lines.Add("")
    }

    if ($gpuWingetIds.Count -gt 0 -or $selectedApps.Count -gt 0) {
        $lines.Add("## Applications & Runtimes to Install ($($gpuWingetIds.Count + $selectedApps.Count))")
        foreach ($gid in $gpuWingetIds) {
            $t = Resolve-WinForgeWingetTarget -RawId $gid
            $lines.Add("- ``winget install --id $($t.PackageId) --exact$scopeStr --silent``")
        }
        foreach ($ap in $selectedApps) {
            $t = Resolve-WinForgeWingetTarget -RawId $ap.WingetId
            $src = ($t.SourceArgs -join ' ').Trim()
            $srcPart = if ($src) { " $src" } else { "" }
            $lines.Add("- $($ap.Name): ``winget install --id $($t.PackageId) --exact$srcPart$scopeStr --silent``")
        }
        $lines.Add("")
    }

    $postLines = @()
    if ($sync.SelectedCleanCache) {
        if (Get-Command Get-WinForgeCacheCleanupTargets -ErrorAction SilentlyContinue) {
            foreach ($ct in @(Get-WinForgeCacheCleanupTargets)) {
                $scNote = if ($ct.Filter) { "$($ct.Path)\$($ct.Filter)" } else { $ct.Path }
                $postLines += "Clear $($ct.Label): ``$scNote``"
            }
        } else {
            $postLines += "Clear %TEMP%, WU Cache, Delivery Optimization, WER, D3DSCache & Thumbnails"
        }
    }
    if ($sync.SelectedDisableNewStartup) {
        $postLines += "Disable newly added Startup entries (diff vs pre-install baseline)"
    }
    if ($sync.SelectedCleanNewShortcuts) {
        $postLines += "Remove newly added Desktop shortcuts (diff vs pre-install baseline)"
    }
    if ($postLines.Count -gt 0) {
        $lines.Add("## Post-Setup Cleanup")
        foreach ($pl in $postLines) { $lines.Add("- $pl") }
        $lines.Add("")
    }

    return ($lines -join [Environment]::NewLine)
}

function Show-WinForgeDryRunPreview {
    <# Displays simulated commands directly in the Review result banner without altering Windows. #>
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
            $sync.Controls["TxtReviewDetailedReport"].BorderBrush = $bc.ConvertFromString("#2E3440")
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
        $gpuWingetIds = @(); $debloatIds = @(); $queuedServices = @(); $tweakList = @()
        $removeOneDrive = $false; $removeEdge = $false; $disableDefender = $false; $removeXbox = $false
        $createRestore = $false; $cleanCache = $false; $disableNewStartup = $false; $cleanNewShortcuts = $false; $smartMaint = $false
        $dnsSel = "__KEEP__"; $dnsDisplay = ""; $upPolicy = "Keep"; $powerPlanGuid = ""; $hostsGuard = $null; $hibernationSel = $null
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
        $debloatIds        = @($sync.DebloatItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.PackageId })
        $queuedServices    = @(Get-WinForgeQueuedServiceModes)
        $tweakList         = @($sync.TweakItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Raw })
        $removeOneDrive    = [bool]($sync.Controls["ChkExpressOneDrive"] -and $sync.Controls["ChkExpressOneDrive"].IsChecked)
        $removeEdge        = [bool]($sync.Controls["ChkExpressEdge"]     -and $sync.Controls["ChkExpressEdge"].IsChecked)
        $disableDefender   = [bool]($sync.Controls["ChkExpressDefender"] -and $sync.Controls["ChkExpressDefender"].IsChecked)
        $removeXbox        = [bool]($sync.Controls["ChkExpressXbox"]     -and $sync.Controls["ChkExpressXbox"].IsChecked)
        $cleanCache        = [bool]$sync.SelectedCleanCache
        $disableNewStartup = [bool]$sync.SelectedDisableNewStartup
        $cleanNewShortcuts = [bool]$sync.SelectedCleanNewShortcuts
        $createRestore     = $true
        $smartMaint        = [bool]$sync.SelectedSmartMaintenance
        $powerPlanGuid     = if ($sync.SelectedPowerPlanGuid) { [string]$sync.SelectedPowerPlanGuid } else { "" }
        $hibernationSel    = $sync.SelectedHibernation
        $hostsGuard        = $sync.SelectedHostsGuard
        $dnsSel            = if ($sync.SelectedDns) { [string]$sync.SelectedDns } else { "__KEEP__" }
        $dnsDisplay        = if ($dnsSel -eq "__AUTO__") { Get-WinForgeText -Key "DnsAutoFastest" } elseif ($dnsSel -and $dnsSel -ne "__KEEP__") { [string]$dnsSel } else { "" }
        $upPolicy          = if ($sync.SelectedUpdatePolicy) { [string]$sync.SelectedUpdatePolicy } else { "Keep" }

        $newAppCnt   = @($selectedApps | Where-Object { -not (Test-WinForgeAppInstalled $_) }).Count
        $topCleanCnt = $(if ($removeOneDrive) { 1 } else { 0 }) + $(if ($removeEdge) { 1 } else { 0 }) + $(if ($disableDefender) { 1 } else { 0 }) + $(if ($removeXbox) { 1 } else { 0 }) + $(if ($cleanCache) { 1 } else { 0 }) + $(if ($disableNewStartup) { 1 } else { 0 }) + $(if ($cleanNewShortcuts) { 1 } else { 0 })
        $cleanCnt    = $debloatIds.Count + $queuedServices.Count + $topCleanCnt + $(if ($smartMaint) { 1 } else { 0 })
        $tweakCnt    = $tweakList.Count + $(if ($dnsSel -and $dnsSel -ne "__KEEP__") { 1 } else { 0 }) + $(if ($upPolicy -and $upPolicy -ne "Keep") { 1 } else { 0 }) + $(if ($powerPlanGuid) { 1 } else { 0 }) + $(if ($null -ne $hibernationSel) { 1 } else { 0 }) + $(if ($hostsGuard -eq $true) { 1 } else { 0 })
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
            $ans = [System.Windows.MessageBox]::Show($sync.Form, $confirmMsg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
            if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }
        }
    }

    $sync.CancelSetupRequested = $false
    Set-WinForgeApplyButtonsEnabled -Enabled $false
    if ($sync.Controls["BorderReviewResult"]) {
        $sync.Controls["BorderReviewResult"].Visibility = [System.Windows.Visibility]::Collapsed
    }

    $wingetScope = if ($sync.WingetScope) { [string]$sync.WingetScope } else { "" }
    $powerPlanDisp = if ($powerPlanGuid -eq "ULTIMATE") { Get-WinForgeText -Key "PowerPlanUltimate" } else { $powerPlanGuid }
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{
        AppIds = $appIds; GpuIds = $gpuWingetIds; DebloatIds = $debloatIds; QueuedServices = $queuedServices; Tweaks = $tweakList
        RemoveOneDrive = $removeOneDrive; RemoveEdge = $removeEdge; DisableDefender = $disableDefender; RemoveXbox = $removeXbox
        CleanCache = $cleanCache; DisableNewStartup = $disableNewStartup; CleanNewShortcuts = $cleanNewShortcuts; SmartMaint = $smartMaint
        CreateRestore = $createRestore; DnsMode = $dnsSel; DnsDisplay = $dnsDisplay; UpdatePolicy = $upPolicy
        PowerPlanGuid = $powerPlanGuid; Hibernation = $hibernationSel; HostsGuard = $hostsGuard; PowerPlanDisplay = $powerPlanDisp; WingetScope = $wingetScope; IsRetryMode = $isRetryMode
    } -ScriptBlock {
        param($AppIds, $GpuIds, $DebloatIds, $QueuedServices, $Tweaks, $RemoveOneDrive, $RemoveEdge, $DisableDefender, $RemoveXbox, $CleanCache, $DisableNewStartup, $CleanNewShortcuts, $SmartMaint, $CreateRestore, $DnsMode, $DnsDisplay, $UpdatePolicy, $PowerPlanGuid, $Hibernation, $HostsGuard, $PowerPlanDisplay, $WingetScope, $IsRetryMode)
        $setupSw = [System.Diagnostics.Stopwatch]::StartNew()
        $appsOk = 0; $appsSkip = 0; $appsFail = 0; $installedAppNames = @(); $skippedAppNames = @(); $failedAppNames = @(); $failedAppIds = @(); $failureDetails = @(); $twOk = 0; $twFail = 0; $appliedTweakTitles = @(); $debCount = 0; $otherFail = 0; $dnsChanged = $false; $offlineSkip = $false; $wingetReboot = $false; $odChanged = $false; $edgeChanged = $false; $defChanged = $false; $xboxChanged = $false; $restorePointFailed = $false; $snapshotPath = ""; $undoStatePath = ""; $shortcutsRemoved = 0; $startupDisabled = 0; $leftoverSummary = $null
        $null = Set-WinForgeSleepPrevention -Enable $true
        try {
            $progTotal = @($Tweaks).Count + @($AppIds).Count + @($GpuIds).Count + @($QueuedServices).Count + $(if ($CreateRestore) { 1 } else { 0 }) + $(if ($SmartMaint) { 1 } else { 0 }) + $(if ($DnsMode -and $DnsMode -ne "__KEEP__") { 1 } else { 0 }) + $(if ($UpdatePolicy -and $UpdatePolicy -ne "Keep") { 1 } else { 0 }) + $(if ($PowerPlanGuid) { 1 } else { 0 }) + $(if ($null -ne $Hibernation) { 1 } else { 0 }) + $(if ($HostsGuard -eq $true) { 1 } else { 0 }) + $(if ($DebloatIds -and $DebloatIds.Count -gt 0) { 1 } else { 0 }) + $(if ($RemoveOneDrive) { 1 } else { 0 }) + $(if ($RemoveEdge) { 1 } else { 0 }) + $(if ($DisableDefender) { 1 } else { 0 }) + $(if ($RemoveXbox) { 1 } else { 0 }) + $(if ($CleanCache) { 1 } else { 0 })
            $progCur = 0

            # Stage 1: Restore Point & Smart Maintenance
            $sync["ActiveSetupStage"] = 1
            if ($CreateRestore) {
                $progCur++
                Set-WinForgeProgress -Current $progCur -Total $progTotal -Message (Get-WinForgeText -Key "OptCreateRestorePoint")
                if (-not (New-WinForgeRestorePoint)) { $restorePointFailed = $true }
            }
            if ($SmartMaint -and -not $sync.CancelSetupRequested -and (Get-Command Invoke-WinForgeSmartMaintenance -ErrorAction SilentlyContinue)) {
                $progCur++
                Set-WinForgeProgress -Current $progCur -Total $progTotal -Message (Get-WinForgeText -Key "LblSmartMaintShort")
                $hasAnyAppWork = ((@($AppIds).Count -gt 0) -or (@($GpuIds).Count -gt 0))
                $null = Invoke-WinForgeSmartMaintenance -SkipWinget:(-not $hasAnyAppWork)
            }

            # Stage 2: Tweaks, Power, Hosts Guard & DNS
            $sync["ActiveSetupStage"] = 2
            if ($Tweaks -and $Tweaks.Count -gt 0 -and -not $sync.CancelSetupRequested) {
                if (Get-Command New-WinForgeTweakSnapshot -ErrorAction SilentlyContinue) {
                    $snapshotPath = New-WinForgeTweakSnapshot -Tweaks $Tweaks
                }
            }
            if (-not $IsRetryMode -and -not $sync.CancelSetupRequested -and (Get-Command New-WinForgeUndoState -ErrorAction SilentlyContinue)) {
                $willChangeDns = ($DnsMode -and $DnsMode -ne "__KEEP__")
                $undoStatePath = New-WinForgeUndoState `
                    -RegistrySnapshotPath $snapshotPath `
                    -QueuedServices $QueuedServices `
                    -HostsGuardPlanned ($HostsGuard -eq $true) `
                    -DnsChangePlanned $willChangeDns `
                    -PowerPlanPlanned ([bool]$PowerPlanGuid) `
                    -HibernationPlanned ($null -ne $Hibernation) `
                    -RemoveOneDrive ([bool]$RemoveOneDrive) `
                    -RemoveEdge ([bool]$RemoveEdge) `
                    -DisableDefender ([bool]$DisableDefender) `
                    -RemoveXbox ([bool]$RemoveXbox) `
                    -RemovedAppxIds $DebloatIds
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
                    if (Invoke-WinForgeTweak -Tweak $tw -Action "Apply") {
                        $twOk++
                        $appliedTweakTitles += [string]$tw.Title
                    } else { $twFail++ }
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

            # Stage 3: Cleanup, Services & Optional Components
            $sync["ActiveSetupStage"] = 3
            $confirmedRemovedAppxIds = @()
            if ($DebloatIds -and $DebloatIds.Count -gt 0 -and -not $sync.CancelSetupRequested) {
                $progCur++
                Set-WinForgeProgress -Current $progCur -Total $progTotal -Message (Get-WinForgeText -Key "ProgressApplyingCleanup")
                $rmIdsList = @()
                $debCount = [int](Remove-WinForgeAppxPackages -PackageIds $DebloatIds -RemovedPackageIds ([ref]$rmIdsList))
                $confirmedRemovedAppxIds = @($rmIdsList)
            }
            if ($QueuedServices -and $QueuedServices.Count -gt 0 -and -not $sync.CancelSetupRequested -and (Get-Command Set-WinForgeServiceStartMode -ErrorAction SilentlyContinue)) {
                foreach ($qs in $QueuedServices) {
                    if ($sync.CancelSetupRequested) { break }
                    $progCur++
                    Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "$($qs.Name) -> $($qs.TargetMode)"
                    if (Set-WinForgeServiceStartMode -ServiceName $qs.Name -StartMode $qs.TargetMode -IgnoreMissing -SkipIfDisabled) { $debCount++ } else { $otherFail++ }
                }
            }
            if ($RemoveOneDrive -and -not $sync.CancelSetupRequested) {
                $progCur++; Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "OneDrive"
                if (Invoke-WinForgeOneDriveUninstall) { $odChanged = $true; $debCount++ } else { $otherFail++ }
            }
            if ($RemoveEdge -and -not $sync.CancelSetupRequested) {
                $progCur++; Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "Microsoft Edge"
                if (Invoke-WinForgeEdgeUninstall) { $edgeChanged = $true; $debCount++ } else { $otherFail++ }
            }
            if ($DisableDefender -and -not $sync.CancelSetupRequested) {
                $progCur++; Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "Windows Defender"
                if (Invoke-WinForgeDisableDefender) { $defChanged = $true } else { $otherFail++ }
            }
            if ($RemoveXbox -and -not $sync.CancelSetupRequested) {
                $progCur++; Set-WinForgeProgress -Current $progCur -Total $progTotal -Message "Xbox & Game Bar"
                if (Invoke-WinForgeXboxUninstall) { $xboxChanged = $true; $debCount++ } else { $otherFail++ }
            }
            if ($undoStatePath -and (Get-Command Update-WinForgeUndoState -ErrorAction SilentlyContinue)) {
                $null = Update-WinForgeUndoState -UndoStatePath $undoStatePath -RemovedAppxIds $confirmedRemovedAppxIds -RemovedOneDrive $odChanged -RemovedEdge $edgeChanged -DisabledDefender $defChanged -RemovedXbox $xboxChanged -HasOptionalOutcomes
            }
            if (-not $sync.CancelSetupRequested -and (Get-Command Invoke-WinForgeDeepLeftoverCleanup -ErrorAction SilentlyContinue)) {
                $leftoverSummary = Invoke-WinForgeDeepLeftoverCleanup -RemovedAppxIds $confirmedRemovedAppxIds -GeneralLeftovers
            }

            # Stage 4: Applications & Post-Install Cleanup
            $sync["ActiveSetupStage"] = 4
            $baselineStartupKeys = @(); $baselineShortcuts = @()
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
                            $appsSkip++; continue
                        }
                        $code = Invoke-WinForgeWingetInstallById -RawId $pkg -Scope $WingetScope
                        if (Test-WinForgeWingetSuccessCode -ExitCode $code) {
                            $expName = switch ($norm.PackageId) {
                                "TechPowerUp.NVCleanstall"             { "NVCleanstall" }
                                "TechPowerUp.GPU-Z"                    { "GPU-Z" }
                                "Intel.IntelDriverAndSupportAssistant" { "Intel Driver & Support Assistant" }
                                "Wagnardsoft.DisplayDriverUninstaller" { "Display Driver Uninstaller" }
                                default                                { "" }
                            }
                            $gpuVerified = Test-WinForgeWingetPackageInstalled -RawId $pkg -ExpectedName $expName
                            if ($gpuVerified) {
                                if ($code -eq -1978335189 -or $code -eq -1978335135) {
                                    $appsSkip++
                                } else {
                                    if ($code -eq 3010 -or $code -eq 1641) { $wingetReboot = $true }
                                    $appsOk++
                                }
                            } else {
                                $verifyMsg = "Installer exited ($code) but '$($norm.PackageId)' was not detected after install."
                                Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message $verifyMsg
                                $appsFail++
                                $failedAppNames += $norm.PackageId
                                if (Get-Command Get-WinForgeWingetFailureReason -ErrorAction SilentlyContinue) {
                                    $gDiag = Get-WinForgeWingetFailureReason -ExitCode ([int]$code)
                                    $failureDetails += [PSCustomObject]@{ Name = $norm.PackageId; WingetId = $pkg; ExitCode = [int]$code; ReasonKey = $gDiag.ReasonKey; Reason = $verifyMsg }
                                }
                            }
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
                        param($idx, $total, $appName)
                        $pMsg = Get-WinForgeText -Key "MsgInstallingProgress" -FormatArgs @($idx, $total, $appName)
                        $sync.PendingProgressState = @{
                            IsDeterminate = $true; IsBusy = $true; Current = ($progCur + $idx); Total = $progTotal; Label = $pMsg; Dirty = $true
                        }
                    }
                    $appRes = Install-WinForgeApps -AppIds $AppIds -ProgressOffset $progCur -ProgressTotal $progTotal -Scope $WingetScope -OnItemProgress $onPkgProg
                    $progCur += $AppIds.Count
                    if ($appRes) {
                        $appsOk += $appRes.Installed; $appsSkip += $appRes.Skipped; $appsFail += $appRes.Failed
                        if ($appRes.InstalledNames) { $installedAppNames += @($appRes.InstalledNames) }
                        if ($appRes.SkippedNames)   { $skippedAppNames   += @($appRes.SkippedNames) }
                        if ($appRes.FailedNames)    { $failedAppNames    += @($appRes.FailedNames) }
                        if ($appRes.FailedIds)      { $failedAppIds      += @($appRes.FailedIds) }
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
            if ($CleanCache -and -not $sync.CancelSetupRequested) {
                $progCur++; Set-WinForgeProgress -Current $progCur -Total $progTotal -Message (Get-WinForgeText -Key "ProgressApplyingCleanup")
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
            $needRebootVal = ($twOk -gt 0 -or $debCount -gt 0 -or $dnsChanged -or $wingetReboot -or $defChanged)
            $rebootReasons = @()
            if ($defChanged)   { $rebootReasons += "Windows Defender" }
            if ($twOk -gt 0)   { $rebootReasons += (Get-WinForgeText -Key "StepTweaksTitle") }
            if ($debCount -gt 0) { $rebootReasons += (Get-WinForgeText -Key "StepCleanupTitle") }
            if ($dnsChanged)   { $rebootReasons += (Get-WinForgeText -Key "LblReviewPrefixDns") }
            if ($wingetReboot) { $rebootReasons += "Winget" }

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
            if ($appliedTweakTitles.Count -gt 0) { $repLines += (Get-WinForgeText -Key "ReportLineAppliedTw" -FormatArgs @(($appliedTweakTitles -join ', '))) }
            if ($leftoverSummary -and $leftoverSummary.TotalActions -gt 0) {
                $repLines += (Get-WinForgeText -Key "ReportLineLeftoverCleanup" -FormatArgs @([int]$leftoverSummary.FoldersRemoved, [int]$leftoverSummary.ShortcutsRemoved, [int]$leftoverSummary.TasksDisabled, [int]$leftoverSummary.RegCleaned, [int]$leftoverSummary.ServicesDisabled))
            }
            if ($snapshotPath)                   { $repLines += (Get-WinForgeText -Key "ReportLineSnapshot" -FormatArgs @($snapshotPath)) }
            if ($restorePointFailed)             { $repLines += (Get-WinForgeText -Key "ReviewRestorePointSkippedNote") }
            $repText = $repLines -join [Environment]::NewLine

            if ($twFail -gt 0 -and $twOk -eq 0 -and $snapshotPath -and (Get-Command Restore-WinForgeTweakSnapshot -ErrorAction SilentlyContinue)) {
                Write-WinForgeLog -Level "WARN" -Component "Snapshot" -Message "Auto-restoring pre-change tweak snapshot after failure..."
                $null = Restore-WinForgeTweakSnapshot -SnapshotPath $snapshotPath
            }
            $sync["ActiveSetupStage"] = 5

            return [PSCustomObject]@{
                AppsInstalled      = $appsOk
                AppsSkipped        = $appsSkip
                AppsFailed         = $appsFail
                InstalledAppNames  = @($installedAppNames)
                SkippedAppNames    = @($skippedAppNames)
                FailedAppNames     = @($failedAppNames)
                FailedAppIds       = @($failedAppIds)
                FailureDetails     = @($failureDetails)
                TweaksApplied      = $twOk
                TweaksFailed       = $twFail
                AppliedTweakTitles = @($appliedTweakTitles)
                OtherFailed        = $otherFail
                DebloatRemoved     = $debCount
                ShortcutsRemoved   = $shortcutsRemoved
                StartupDisabled    = $startupDisabled
                Dns                = $DnsDisplay
                PowerPlan          = $PowerPlanDisplay
                OfflineSkipped     = $offlineSkip
                RestorePointFailed = $restorePointFailed
                SnapshotPath       = $snapshotPath
                UndoStatePath      = $undoStatePath
                IsRetryMode        = [bool]$IsRetryMode
                LeftoverCleanup    = $leftoverSummary
                Cancelled          = $wasCancelled
                ElapsedSeconds     = $elapsedSec
                DetailedReport     = $repText
                NeedReboot         = $needRebootVal
                RebootReasons      = @($rebootReasons)
            }
        } catch {
            Write-WinForgeLog -Level "ERROR" -Component "Setup" -Message "Setup encountered an unexpected error: $($_.Exception.Message)"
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
            if ($res.Cancelled)          { $body += "  |  " + (Get-WinForgeText -Key "ReviewCancelledNote") }
            if ($res.OfflineSkipped)     { $body += "  |  " + (Get-WinForgeText -Key "ReviewOfflineNote") }
            if ($res.NeedReboot) {
                $body += "  |  " + (Get-WinForgeText -Key "ReviewRebootNote")
                if ($res.RebootReasons -and $res.RebootReasons.Count -gt 0) {
                    $body += " ($($res.RebootReasons -join ', '))"
                }
            }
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
            $isRetryRes = [bool]($res.PSObject.Properties["IsRetryMode"] -and $res.IsRetryMode)
            if (-not $isRetryRes) {
                $sync["LastSetupSnapshotPath"] = if ($res.SnapshotPath) { [string]$res.SnapshotPath } else { "" }
                $sync["LastSetupUndoStatePath"] = if ($res.PSObject.Properties["UndoStatePath"] -and $res.UndoStatePath) { [string]$res.UndoStatePath } else { "" }
            }
            if ($sync.Controls["BorderReviewCleanupSummary"] -and $sync.Controls["TxtReviewCleanupSummary"]) {
                $lc = if ($res.PSObject.Properties["LeftoverCleanup"]) { $res.LeftoverCleanup } else { $null }
                if ($lc -and [int]$lc.TotalActions -gt 0) {
                    $sync.Controls["TxtReviewCleanupSummary"].Text = Get-WinForgeText -Key "LblLeftoverCleanupSummary" -FormatArgs @([int]$lc.FoldersRemoved, [int]$lc.ShortcutsRemoved, [int]$lc.TasksDisabled, [int]$lc.RegCleaned, [int]$lc.ServicesDisabled)
                    $sync.Controls["BorderReviewCleanupSummary"].Visibility = [System.Windows.Visibility]::Visible
                } else {
                    $sync.Controls["BorderReviewCleanupSummary"].Visibility = [System.Windows.Visibility]::Collapsed
                }
            }
            if ($sync.Controls["BtnReviewUndoAll"]) {
                $hasUndoRes = (-not [string]::IsNullOrWhiteSpace($sync["LastSetupUndoStatePath"])) -and (Test-Path -LiteralPath $sync["LastSetupUndoStatePath"])
                $sync.Controls["BtnReviewUndoAll"].Visibility = if ($hasUndoRes) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
            if ($sync.Controls["BtnReviewRollback"]) {
                $hasSnapRes = (-not [string]::IsNullOrWhiteSpace($sync["LastSetupSnapshotPath"])) -and (Test-Path -LiteralPath $sync["LastSetupSnapshotPath"])
                $sync.Controls["BtnReviewRollback"].Visibility = if ($hasSnapRes) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
            if ($sync.Controls["BtnRebootNow"]) {
                $sync.Controls["BtnRebootNow"].Visibility = if ($res.NeedReboot) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
            $sync.Controls["BorderReviewResult"].Visibility = [System.Windows.Visibility]::Visible
            if ($totalFail -gt 0 -and $sync["SetLogDrawerOpen"]) {
                & $sync["SetLogDrawerOpen"] $true
            }
        }
        Invoke-WinForgeAutoPostSetupSync
    }
}
