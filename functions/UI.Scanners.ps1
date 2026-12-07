# WinForge UI Scanners & Catalog Views - Model Builders, Filters & Concurrent Auto-Scanners

function Set-WinForgeDisplayToString {
    <# Attaches a clean Display-backed ToString() method so WPF ComboBoxes & UIA expose localized labels instead of PSObject strings. #>
    param([Parameter(Mandatory = $true)][psobject]$Item)
    $Item | Add-Member -MemberType ScriptMethod -Name ToString -Value { return [string]$this.Display } -Force
    return $Item
}

function Register-WinForgeCheckBoxChanged {
    <# Attaches a handler to both Checked and Unchecked events so mouse clicks, keyboard Space, and UIA TogglePattern all trigger reliably. #>
    param(
        [Parameter(Mandatory = $true)][string]$ControlName,
        [Parameter(Mandatory = $true)][scriptblock]$Handler
    )
    $cb = $sync.Controls[$ControlName]
    if (-not $cb) { return }
    $cb.Add_Checked($Handler)
    $cb.Add_Unchecked($Handler)
}

function Register-WinForgeListCheckHandler {
    <# Attaches Checked and Unchecked routed events to a card ListBox, suppressing virtualization noise during ItemsSource refreshes. #>
    param(
        [Parameter(Mandatory = $true)][string]$ListName,
        [Parameter(Mandatory = $true)][scriptblock]$OnChanged
    )
    $lb = $sync.Controls[$ListName]
    if (-not $lb) { return }
    $routed = [System.Windows.RoutedEventHandler]{
        param($sender, $e)
        if ($sync.UpdatingListViews) { return }
        if ($e.OriginalSource -is [System.Windows.Controls.CheckBox] -and $e.OriginalSource.IsLoaded) {
            & $OnChanged
        }
    }.GetNewClosure()
    $lb.AddHandler([System.Windows.Controls.Primitives.ToggleButton]::CheckedEvent, $routed)
    $lb.AddHandler([System.Windows.Controls.Primitives.ToggleButton]::UncheckedEvent, $routed)
}

function New-WinForgeCategoryFilterList {
    param([System.Collections.Generic.HashSet[string]]$RawCategories)
    $list = @(Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "__ALL__"; Display = (Get-WinForgeText -Key "LblAllCategories") }))
    foreach ($c in ($RawCategories | Sort-Object)) {
        $list += Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = $c; Display = (Get-WinForgeCategoryText -RawCategory $c) })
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
        if ($d.Description -match '^(?:Windows built-in or pre-installed package|Pre-installed Windows app) \((.+)\)\.$') {
            $rawPreId = $Matches[1]
            $descDisplay = Get-WinForgeText -Key "DescPreinstalledApp" -FormatArgs @($rawPreId)
        } else {
            $descDisplay = Get-WinForgeCatalogLocalizedField -Kind "Debloat" -Id $d.PackageId -Field "Description" -DefaultText $d.Description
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

    $osBuild = Get-WinForgeOsBuildNumber
    $tweakItems = @()
    $twCats = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($tw in $sync.configs.tweaks) {
        if ($tw.MinBuild -and $osBuild -lt [int]$tw.MinBuild) { continue }
        $null = $twCats.Add($tw.Category)
        $tweakItems += [PSCustomObject]@{
            Id              = $tw.Id
            Title           = Get-WinForgeCatalogLocalizedField -Kind "Tweak" -Id $tw.Id -Field "Title" -DefaultText $tw.Title
            RawTitle        = $tw.Title
            Category        = $tw.Category
            CategoryDisplay = Get-WinForgeCategoryText -RawCategory $tw.Category
            Description     = Get-WinForgeCatalogLocalizedField -Kind "Tweak" -Id $tw.Id -Field "Description" -DefaultText $tw.Description
            RawDescription  = $tw.Description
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
    $topExtra = 0
    foreach ($ctrlName in @("ChkQueueOneDrive", "ChkQueueRemoveEdge", "ChkQueueDisableDefender", "ChkQueueRemoveXbox")) {
        if ($sync.Controls[$ctrlName] -and $sync.Controls[$ctrlName].IsChecked) { $topExtra++ }
    }
    $count = @($sync.DebloatItems | Where-Object { $_.IsSelected }).Count + $topExtra
    Update-WinForgeSelectionCounter -ControlName "TxtDebloatSelectionCount" -Count $count
}

function Update-WinForgeTweakSelectionCount {
    if (-not $sync.TweakItems) { return }
    $count = @($sync.TweakItems | Where-Object { $_.IsSelected }).Count
    Update-WinForgeSelectionCounter -ControlName "TxtTweakSelectionCount" -Count $count
}

function Sync-WinForgeCleanupBadge {
    param(
        [string]$BadgeName,
        [string]$TextName,
        [bool]$IsActive,
        [string]$ActiveKey = "StatusInstalled",
        [string]$InactiveKey = "StatusAbsent",
        [string]$ActiveTone = "info"
    )
    if (-not ($sync.Controls[$BadgeName] -and $sync.Controls[$TextName])) { return }
    $key = if ($IsActive) { $ActiveKey } else { $InactiveKey }
    $pal = if ($IsActive) { Get-WinForgeStatusPalette $ActiveTone } else { Get-WinForgeStatusPalette "neutral" }
    $bc = [System.Windows.Media.BrushConverter]::new()
    $sync.Controls[$BadgeName].Background = $bc.ConvertFromString($pal.Bg)
    $sync.Controls[$TextName].Foreground = $bc.ConvertFromString($pal.Fg)
    $sync.Controls[$TextName].Text = Get-WinForgeText -Key $key
}

function Sync-WinForgeDefenderTamperBanner {
    <# Shows a contextual one-click Windows Security banner in Step 3 when Defender disable is checked while Tamper Protection is ON. #>
    if (-not $sync.Controls) { return }
    if ($sync.Controls["BorderDefenderTamperWarn"]) {
        $defChecked = [bool]($sync.Controls["ChkQueueDisableDefender"] -and $sync.Controls["ChkQueueDisableDefender"].IsChecked)
        $showBanner = ($defChecked -and [bool]$sync.DefenderTamperProtected)
        $sync.Controls["BorderDefenderTamperWarn"].Visibility = if ($showBanner) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
}

function Sync-WinForgeTopCleanupBadges {
    Sync-WinForgeCleanupBadge -BadgeName "BadgeOneDriveState" -TextName "TxtOneDriveState" -IsActive ([bool]$sync.OneDrivePresent)
    Sync-WinForgeCleanupBadge -BadgeName "BadgeEdgeState"     -TextName "TxtEdgeState"     -IsActive ([bool]$sync.EdgePresent)
    Sync-WinForgeCleanupBadge -BadgeName "BadgeDefenderState" -TextName "TxtDefenderState" -IsActive ([bool]$sync.DefenderActive) -ActiveKey "StatusActive" -InactiveKey "StatusDisabled" -ActiveTone "warn"
    Sync-WinForgeCleanupBadge -BadgeName "BadgeXboxState"     -TextName "TxtXboxState"     -IsActive ([bool]$sync.XboxPresent)

    if ($sync.Controls) {
        $tamperTip = if ($sync.DefenderTamperProtected) { Get-WinForgeText -Key "TipDefenderTamper" } else { $null }
        if ($sync.Controls["CardDefenderCleanup"]) { $sync.Controls["CardDefenderCleanup"].ToolTip = $tamperTip }
        if ($sync.Controls["ChkQueueDisableDefender"]) { $sync.Controls["ChkQueueDisableDefender"].ToolTip = $tamperTip }
        if ($sync.Controls["BtnRestoreDefender"]) {
            $sync.Controls["BtnRestoreDefender"].Visibility = if (-not [bool]$sync.DefenderActive) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
        if ($sync.Controls["BtnRestoreOneDrive"]) {
            $sync.Controls["BtnRestoreOneDrive"].Visibility = if (-not [bool]$sync.OneDrivePresent) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
        if ($sync.Controls["BtnRestoreXbox"]) {
            $sync.Controls["BtnRestoreXbox"].Visibility = if (-not [bool]$sync.XboxPresent) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
    }
    Sync-WinForgeDefenderTamperBanner
}

function Sync-WinForgeStep3TabsUi {
    <# Switches Step 3 between Pre-Installed Apps debloat grid and Windows Startup Manager view. #>
    if (-not $sync -or -not $sync.Controls) { return }
    $mode = if ($sync.Step3ActiveTab -eq "Startup") { "Startup" } else { "Appx" }
    $isStartup = ($mode -eq "Startup")

    if ($sync.Controls["PanelStep3Appx"]) {
        $sync.Controls["PanelStep3Appx"].Visibility = if ($isStartup) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($sync.Controls["PanelStep3Startup"]) {
        $sync.Controls["PanelStep3Startup"].Visibility = if ($isStartup) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }

    $appxCnt = if ($sync.DebloatItems) { $sync.DebloatItems.Count } else { 0 }
    $stCnt = if ($sync.StartupItems) { $sync.StartupItems.Count } else { 0 }
    $bc = [System.Windows.Media.BrushConverter]::new()
    if ($sync.Controls["BtnStep3TabAppx"]) {
        $sync.Controls["BtnStep3TabAppx"].Content = Get-WinForgeText -Key "BtnStep3AppxTab" -FormatArgs @($appxCnt)
        $sync.Controls["BtnStep3TabAppx"].Background = $bc.ConvertFromString($(if (-not $isStartup) { "#1E293B" } else { "#1B1B20" }))
        $sync.Controls["BtnStep3TabAppx"].BorderBrush = $bc.ConvertFromString($(if (-not $isStartup) { "#38BDF8" } else { "#303039" }))
        $sync.Controls["BtnStep3TabAppx"].Foreground = $bc.ConvertFromString($(if (-not $isStartup) { "#F4F4F5" } else { "#A1A1AA" }))
    }
    if ($sync.Controls["BtnStep3TabStartup"]) {
        $sync.Controls["BtnStep3TabStartup"].Content = Get-WinForgeText -Key "BtnStep3StartupTab" -FormatArgs @($stCnt)
        $sync.Controls["BtnStep3TabStartup"].Background = $bc.ConvertFromString($(if ($isStartup) { "#1E293B" } else { "#1B1B20" }))
        $sync.Controls["BtnStep3TabStartup"].BorderBrush = $bc.ConvertFromString($(if ($isStartup) { "#38BDF8" } else { "#303039" }))
        $sync.Controls["BtnStep3TabStartup"].Foreground = $bc.ConvertFromString($(if ($isStartup) { "#F4F4F5" } else { "#A1A1AA" }))
    }
}

function Update-WinForgeStartupView {
    <# Filters and binds Windows Startup Manager cards into LstStartup. #>
    if (-not $sync -or -not ($sync.Controls -and $sync.Controls["LstStartup"])) { return }
    $rawItems = if ($sync.StartupItems) { @($sync.StartupItems) } else { @() }
    $pOk = Get-WinForgeStatusPalette "positive"
    $pNeu = Get-WinForgeStatusPalette "neutral"
    $lblDisable = Get-WinForgeText -Key "BtnStartupDisable"
    $lblEnable  = Get-WinForgeText -Key "BtnStartupEnable"
    $lblEnabled = Get-WinForgeText -Key "StatusEnabled"
    $lblDisabled = Get-WinForgeText -Key "StatusDisabled"

    $st = Get-WinForgeSearchFilterState -TextBoxName "TxtStartupSearch" -HintName "HintStartupSearch"
    $q = $st.Search
    $models = @()
    $scopeKeyMap = @{
        "HKCU"          = "ScopeCurrentUser"
        "HKLM64"        = "ScopeLocalMachine"
        "HKLM32"        = "ScopeLocalMachineX86"
        "StartupUser"   = "ScopeStartupFolder"
        "StartupCommon" = "ScopeStartupFolder"
        "ScheduledTask" = "ScopeScheduledTask"
    }
    $lblOpenLoc = Get-WinForgeText -Key "BtnOpenLocation"
    foreach ($it in $rawItems) {
        $skKey = $scopeKeyMap[$it.Scope]
        $locScope = if ($skKey) { Get-WinForgeText -Key $skKey } else { $it.ScopeLabel }
        if (-not [string]::IsNullOrWhiteSpace($q) -and ($it.Name -notlike "*$q*") -and ($it.Command -notlike "*$q*") -and ($locScope -notlike "*$q*") -and ($it.ScopeLabel -notlike "*$q*")) {
            continue
        }
        $pal = if ($it.IsEnabled) { $pOk } else { $pNeu }
        $models += [PSCustomObject]@{
            Id           = $it.Id
            Name         = $it.Name
            Command      = $it.Command
            ScopeLabel   = $locScope
            IsEnabled    = [bool]$it.IsEnabled
            StatusLabel  = if ($it.IsEnabled) { $lblEnabled } else { $lblDisabled }
            StatusBg     = $pal.Bg; StatusDot = $pal.Dot; StatusFg = $pal.Fg
            ActionLabel  = if ($it.IsEnabled) { $lblDisable } else { $lblEnable }
            OpenLocLabel = $lblOpenLoc
            Raw          = $it
        }
    }
    $sync.Controls["LstStartup"].ItemsSource = $models
    if ($sync.Controls["BtnStartupSearchClear"]) {
        $sync.Controls["BtnStartupSearchClear"].Visibility = if ([string]::IsNullOrEmpty($q)) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($sync.Controls["EmptyStartupPanel"]) {
        $sync.Controls["EmptyStartupPanel"].Visibility = if ($models.Count -eq 0) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    Sync-WinForgeStep3TabsUi
}

function Start-WinForgeAutoStartupScan {
    <# Scans Windows Run startup entries asynchronously for the Step 3 Startup Manager tab. #>
    if (-not (Get-Command Get-WinForgeStartupItems -ErrorAction SilentlyContinue)) { return }
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
        return @(Get-WinForgeStartupItems)
    } -OnComplete {
        param($items)
        $sync.StartupItems = @($items)
        Update-WinForgeStartupView
    }
}

function Update-WinForgeDebloatView {
    if (-not $sync.DebloatItems) { return }
    if (-not ($sync.Controls -and $sync.Controls["LstDebloat"])) { return }
    $q = (Get-WinForgeSearchFilterState -TextBoxName "TxtDebloatSearch" -HintName "HintDebloatSearch").Search
    $instOnly = [bool]($sync.Controls["ChkDebloatInstalledOnly"] -and $sync.Controls["ChkDebloatInstalledOnly"].IsChecked)
    $selOnly = [bool]($sync.Controls["ChkDebloatSelectedOnly"] -and $sync.Controls["ChkDebloatSelectedOnly"].IsChecked)
    $hasAppxScan = ($null -ne $sync.InstalledAppxSet)

    $filtered = @($sync.DebloatItems | Where-Object {
        (-not $instOnly -or (-not $hasAppxScan) -or $_.StatusKey -eq "StatusInstalled") -and
        (-not $selOnly -or $_.IsSelected) -and
        ([string]::IsNullOrWhiteSpace($q) -or $_.Name -like "*$q*" -or $_.PackageId -like "*$q*" -or $_.Category -like "*$q*" -or $_.CategoryDisplay -like "*$q*" -or $_.DescriptionDisplay -like "*$q*")
    })
    $sync.UpdatingListViews = $true
    try {
        $sync.Controls["LstDebloat"].ItemsSource = $filtered
    } finally {
        $sync.UpdatingListViews = $false
    }
    if ($sync.Controls["BtnDebloatSearchClear"]) {
        $sync.Controls["BtnDebloatSearchClear"].Visibility = if ([string]::IsNullOrEmpty($q)) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($sync.Controls["EmptyDebloatPanel"]) {
        $sync.Controls["EmptyDebloatPanel"].Visibility = if ($filtered.Count -eq 0) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    Update-WinForgeDebloatSelectionCount
}

function Update-WinForgeTweaksView {
    if (-not $sync.TweakItems) { return }
    if (-not ($sync.Controls -and $sync.Controls["LstTweaks"])) { return }
    $st = Get-WinForgeSearchFilterState -TextBoxName "TxtTweakSearch" -HintName "HintTweakSearch" -ComboName "CmbTweakCategory"
    $q = $st.Search; $ck = $st.CategoryKey
    $selOnly = [bool]($sync.Controls["ChkTweaksSelectedOnly"] -and $sync.Controls["ChkTweaksSelectedOnly"].IsChecked)
    $appOnly = [bool]($sync.Controls["ChkTweaksAppliedOnly"] -and $sync.Controls["ChkTweaksAppliedOnly"].IsChecked)

    $filtered = @($sync.TweakItems | Where-Object {
        (-not $selOnly -or $_.IsSelected) -and
        (-not $appOnly -or $_.StateKey -eq "StatusApplied") -and
        ($ck -eq "__ALL__" -or $_.Category -eq $ck) -and
        ([string]::IsNullOrWhiteSpace($q) -or $_.Title -like "*$q*" -or $_.Description -like "*$q*")
    })
    $sync.UpdatingListViews = $true
    try {
        $sync.Controls["LstTweaks"].ItemsSource = $filtered
    } finally {
        $sync.UpdatingListViews = $false
    }
    if ($sync.Controls["BtnTweakSearchClear"]) {
        $sync.Controls["BtnTweakSearchClear"].Visibility = if ([string]::IsNullOrEmpty($q)) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($sync.Controls["EmptyTweaksPanel"]) {
        $sync.Controls["EmptyTweaksPanel"].Visibility = if ($filtered.Count -eq 0) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    Update-WinForgeTweakSelectionCount
}

function Set-WinForgeStepScanning {
    <# Tracks active background scans per wizard step (1..4) to prevent entering scanning steps early. #>
    param([int]$StepIndex, [bool]$IsScanning)
    if (-not $sync.StepScanning) { $sync.StepScanning = @{} }
    $sync.StepScanning[$StepIndex] = $IsScanning
}

function Update-WinForgeGpuCards {
    <# Queries local and automatic non-blocking Windows Update GPU driver state for Step 2. #>
    param([switch]$CheckWindowsUpdate)

    Set-WinForgeStepScanning -StepIndex 2 -IsScanning $true
    $jobName = Get-WinForgeText -Key "StatusWorking"
    $doWu = [bool]$CheckWindowsUpdate
    $null = Start-WinForgeJob -JobName $jobName -Parameters @{ DoWU = $doWu } -ScriptBlock {
        param([bool]$DoWU)
        Get-WinForgeGpuDiagnostics -CheckWindowsUpdate:$DoWU
    } -OnComplete {
        param($gpus)
        Set-WinForgeStepScanning -StepIndex 2 -IsScanning $false
        $sync.LastGpuList = @($gpus)
        New-WinForgeLocalizedGpuCards
        if ((-not $sync.GpuWuAutoChecked) -and $sync.LastGpuList -and $sync.LastGpuList.Count -gt 0) {
            $sync.GpuWuAutoChecked = $true
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
                if (Test-WinForgeInternetConnection) {
                    return @(Get-WinForgeWindowsUpdateGpuOffers -TimeoutSeconds 6)
                }
                return $null
            } -OnComplete {
                param($offers)
                if (-not $sync.LastGpuList) { return }
                if ($null -eq $offers) {
                    foreach ($g in $sync.LastGpuList) {
                        $g.WuKey = "GpuWuOffline"
                        $g.WuArgs = @()
                    }
                    New-WinForgeLocalizedGpuCards
                    return
                }
                $offerArr = @($offers | Where-Object { $_ })
                foreach ($g in $sync.LastGpuList) {
                    if ($offerArr.Count -gt 0) {
                        $g.WuKey = "GpuWuFound"
                        $g.WuArgs = @(($offerArr -join "; "))
                    } else {
                        $g.WuKey = "GpuWuNone"
                        $g.WuArgs = @()
                    }
                }
                New-WinForgeLocalizedGpuCards
            }
        }
    }
}
