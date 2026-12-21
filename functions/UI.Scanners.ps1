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
        if ($tw.PSObject.Properties["MinBuild"] -and $tw.MinBuild -and $osBuild -lt [int]$tw.MinBuild) { continue }
        if ($tw.PSObject.Properties["MaxBuild"] -and $tw.MaxBuild -and $osBuild -gt [int]$tw.MaxBuild) { continue }
        $null = $twCats.Add($tw.Category)
        $tweakItems += [PSCustomObject]@{
            Id              = $tw.Id
            Title           = Get-WinForgeCatalogLocalizedField -Kind "Tweak" -Id $tw.Id -Field "Title" -DefaultText $tw.Title
            RawTitle        = $tw.Title
            Category        = $tw.Category
            CategoryDisplay = Get-WinForgeCategoryText -RawCategory $tw.Category
            Description     = Get-WinForgeCatalogLocalizedField -Kind "Tweak" -Id $tw.Id -Field "Description" -DefaultText $tw.Description
            RawDescription  = $tw.Description
            RiskLevel       = if ($tw.DefaultSelected -and (-not $tw.Restart)) { "safe" } else { "caution" }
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
    <# Shows a contextual one-click Windows Security banner in Step 3 and Express view when Defender disable is checked while Tamper Protection is ON. #>
    if (-not $sync.Controls) { return }
    $defChecked = [bool](($sync.Controls["ChkQueueDisableDefender"] -and $sync.Controls["ChkQueueDisableDefender"].IsChecked) -or ($sync.Controls["ChkExpressDefender"] -and $sync.Controls["ChkExpressDefender"].IsChecked))
    $showBanner = ($defChecked -and [bool]$sync.DefenderTamperProtected)
    foreach ($bannerName in @("BorderDefenderTamperWarn", "BorderExpressDefenderWarn")) {
        if ($sync.Controls[$bannerName]) {
            $sync.Controls[$bannerName].Visibility = if ($showBanner) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
    }
}

function Sync-WinForgeTopCleanupBadges {
    Sync-WinForgeCleanupBadge -BadgeName "BadgeOneDriveState" -TextName "TxtOneDriveState" -IsActive ([bool]$sync.OneDrivePresent)
    Sync-WinForgeCleanupBadge -BadgeName "BadgeEdgeState"     -TextName "TxtEdgeState"     -IsActive ([bool]$sync.EdgePresent)
    Sync-WinForgeCleanupBadge -BadgeName "BadgeDefenderState" -TextName "TxtDefenderState" -IsActive ([bool]$sync.DefenderActive) -ActiveKey "StatusActive" -InactiveKey "StatusDisabled" -ActiveTone "warn"
    Sync-WinForgeCleanupBadge -BadgeName "BadgeXboxState"     -TextName "TxtXboxState"     -IsActive ([bool]$sync.XboxPresent)
    Sync-WinForgeCleanupBadge -BadgeName "BadgeExpressOneDriveState" -TextName "TxtExpressOneDriveState" -IsActive ([bool]$sync.OneDrivePresent)
    Sync-WinForgeCleanupBadge -BadgeName "BadgeExpressEdgeState"     -TextName "TxtExpressEdgeState"     -IsActive ([bool]$sync.EdgePresent)
    Sync-WinForgeCleanupBadge -BadgeName "BadgeExpressDefenderState" -TextName "TxtExpressDefenderState" -IsActive ([bool]$sync.DefenderActive) -ActiveKey "StatusActive" -InactiveKey "StatusDisabled" -ActiveTone "warn"
    Sync-WinForgeCleanupBadge -BadgeName "BadgeExpressXboxState"     -TextName "TxtExpressXboxState"     -IsActive ([bool]$sync.XboxPresent)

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
        if ($sync.Controls["BtnRestoreEdge"]) {
            $sync.Controls["BtnRestoreEdge"].Visibility = if (-not [bool]$sync.EdgePresent) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
        if ($sync.Controls["BtnRestoreXbox"]) {
            $sync.Controls["BtnRestoreXbox"].Visibility = if (-not [bool]$sync.XboxPresent) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
    }
    Sync-WinForgeDefenderTamperBanner
}

function Sync-WinForgeStep3TabsUi {
    <# Switches Step 3 between Pre-Installed Apps, Startup Manager, Windows Services, and Junk Cleaner views. #>
    if (-not $sync -or -not $sync.Controls) { return }
    $mode = switch ($sync.Step3ActiveTab) {
        "Startup"  { "Startup" }
        "Services" { "Services" }
        "Cache"    { "Cache" }
        default    { "Appx" }
    }

    if ($sync.Controls["PanelStep3Appx"]) {
        $sync.Controls["PanelStep3Appx"].Visibility = if ($mode -eq "Appx") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    if ($sync.Controls["PanelStep3Startup"]) {
        $sync.Controls["PanelStep3Startup"].Visibility = if ($mode -eq "Startup") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    if ($sync.Controls["PanelStep3Services"]) {
        $sync.Controls["PanelStep3Services"].Visibility = if ($mode -eq "Services") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    if ($sync.Controls["PanelStep3Cache"]) {
        $sync.Controls["PanelStep3Cache"].Visibility = if ($mode -eq "Cache") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }

    $appxCnt  = if ($sync.DebloatItems) { $sync.DebloatItems.Count } else { 0 }
    $stCnt    = if ($sync.StartupItems) { $sync.StartupItems.Count } else { 0 }
    $svcCnt   = if ($sync.ServiceItems) { $sync.ServiceItems.Count } else { 0 }
    $cacheCnt = if ($sync.CacheTargetItems) { $sync.CacheTargetItems.Count } elseif (Get-Command Get-WinForgeCacheCleanupTargets -ErrorAction SilentlyContinue) { @(Get-WinForgeCacheCleanupTargets).Count } else { 0 }
    $bc = [System.Windows.Media.BrushConverter]::new()
    $tabSpecs = @(
        @{ Ctrl = "BtnStep3TabAppx";     Active = ($mode -eq "Appx");     Text = (Get-WinForgeText -Key "BtnStep3AppxTab" -FormatArgs @($appxCnt)) },
        @{ Ctrl = "BtnStep3TabStartup";  Active = ($mode -eq "Startup");  Text = (Get-WinForgeText -Key "BtnStep3StartupTab" -FormatArgs @($stCnt)) },
        @{ Ctrl = "BtnStep3TabServices"; Active = ($mode -eq "Services"); Text = (Get-WinForgeText -Key "BtnStep3ServicesTab" -FormatArgs @($svcCnt)) },
        @{ Ctrl = "BtnStep3TabCache";    Active = ($mode -eq "Cache");    Text = (Get-WinForgeText -Key "BtnStep3CacheTab" -FormatArgs @($cacheCnt)) }
    )
    foreach ($ts in $tabSpecs) {
        $b = $sync.Controls[$ts.Ctrl]
        if (-not $b) { continue }
        $b.Content = $ts.Text
        $b.Background = $bc.ConvertFromString($(if ($ts.Active) { "#22262E" } else { "Transparent" }))
        $b.BorderBrush = $bc.ConvertFromString($(if ($ts.Active) { "#3B82F6" } else { "Transparent" }))
        $b.Foreground = $bc.ConvertFromString($(if ($ts.Active) { "#F0F3F6" } else { "#8B949E" }))
    }
}

function Sync-WinForgeResponsiveCardGrids {
    <# Adapts Step 3 & Step 4 card grid columns and Step 3 top cleanup grid to window width cleanly. #>
    if (-not ($sync -and $sync.Controls)) { return }
    $topGrid = $sync.Controls["GridTopCleanup"]
    if ($topGrid) {
        $tw = [double]$topGrid.ActualWidth
        $topCols = if ($tw -le 0 -or $tw -ge 620) { 2 } else { 1 }
        if ($topGrid.Columns -ne $topCols) { $topGrid.Columns = $topCols }
    }
    foreach ($listName in @("LstDebloat", "LstStartup", "LstServices", "LstCacheTargets", "LstTweaks")) {
        $lb = $sync.Controls[$listName]
        if (-not $lb) { continue }
        $ug = Find-WinForgeVisualChild -Parent $lb -TargetType ([System.Windows.Controls.Primitives.UniformGrid])
        if ($ug) {
            $w = [double]$lb.ActualWidth
            $cols = if ($w -le 0) { 3 } elseif ($w -ge 1380) { 4 } elseif ($w -ge 960) { 3 } else { 2 }
            if ($ug.Columns -ne $cols) { $ug.Columns = $cols }
        }
    }
}

function Update-WinForgeServicesView {
    <# Filters and binds Windows Services Manager cards into LstServices. #>
    if (-not $sync -or -not ($sync.Controls -and $sync.Controls["LstServices"])) { return }
    $rawItems = if ($sync.ServiceItems) { @($sync.ServiceItems) } else { @() }
    $pOk = Get-WinForgeStatusPalette "positive"
    $pWarn = Get-WinForgeStatusPalette "warn"
    $pNeu = Get-WinForgeStatusPalette "neutral"
    $pInfo = Get-WinForgeStatusPalette "info"
    $queuedMap = if ($sync["SelectedServiceModes"]) { $sync["SelectedServiceModes"] } else { $null }

    $st = Get-WinForgeSearchFilterState -TextBoxName "TxtServicesSearch" -HintName "HintServicesSearch"
    $q = $st.Search
    $lblAuto = Get-WinForgeText -Key "SvcModeAuto"
    $lblMan  = Get-WinForgeText -Key "SvcModeManual"
    $lblDis  = Get-WinForgeText -Key "SvcModeDisabled"
    $lblRun  = Get-WinForgeText -Key "SvcStateRunning"
    $lblStop = Get-WinForgeText -Key "SvcStateStopped"
    $arrow   = [char]0x2192
    $models = @()

    foreach ($it in $rawItems) {
        $descLoc = if ($it.DescKey) { Get-WinForgeText -Key $it.DescKey } else { $it.DisplayName }
        if (-not [string]::IsNullOrWhiteSpace($q) -and ($it.Name -notlike "*$q*") -and ($it.DisplayName -notlike "*$q*") -and ($it.Category -notlike "*$q*") -and ($descLoc -notlike "*$q*")) {
            continue
        }
        $pal = switch ($it.StartMode) {
            "Disabled" { $pWarn }
            "Manual"   { $pOk }
            default    { $pNeu }
        }
        $modeMap = @{ "Automatic" = $lblAuto; "Manual" = $lblMan; "Disabled" = $lblDis }
        $modeDisp = if ($modeMap.ContainsKey($it.StartMode)) { $modeMap[$it.StartMode] } else { $it.StartMode }
        $queuedMode = if ($queuedMap -and $queuedMap.ContainsKey($it.Name) -and [string]$queuedMap[$it.Name] -ne [string]$it.StartMode) { [string]$queuedMap[$it.Name] } else { "" }
        if ($queuedMode) {
            $qDisp = if ($modeMap.ContainsKey($queuedMode)) { $modeMap[$queuedMode] } else { $queuedMode }
            $pal = $pInfo
            $modeDisp = "$modeDisp $arrow $qDisp"
        }
        $isAuto = ($it.StartMode -eq "Automatic")
        $isMan  = ($it.StartMode -eq "Manual")
        $isDis  = ($it.StartMode -eq "Disabled")
        $qAuto  = ($queuedMode -eq "Automatic")
        $qMan   = ($queuedMode -eq "Manual")
        $qDis   = ($queuedMode -eq "Disabled")
        $models += [PSCustomObject]@{
            Name          = $it.Name
            DisplayName   = $it.DisplayName
            Category      = Get-WinForgeCategoryText -RawCategory $it.Category
            Description   = $descLoc
            ModeLabel     = $modeDisp
            StateLabel    = if ($it.IsRunning) { $lblRun } else { $lblStop }
            StatusBg      = $pal.Bg; StatusDot = $pal.Dot; StatusFg = $pal.Fg
            LblAuto       = $lblAuto
            LblManual     = $lblMan
            LblDisabled   = $lblDis
            AutoBg        = if ($isAuto) { "#202632" } elseif ($qAuto) { "#22262E" } else { "#181B21" }
            AutoBorder    = if ($isAuto -or $qAuto) { "#3B82F6" } else { "#262B35" }
            AutoFg        = if ($isAuto -or $qAuto) { "#F0F3F6" } else { "#C9D1D9" }
            ManualBg      = if ($isMan)  { "#12211A" } elseif ($qMan)  { "#22262E" } else { "#181B21" }
            ManualBorder  = if ($isMan)  { "#3DB58A" } elseif ($qMan)  { "#3B82F6" } else { "#262B35" }
            ManualFg      = if ($isMan)  { "#86EFAC" } else { "#C9D1D9" }
            DisableBg     = if ($isDis)  { "#241D12" } elseif ($qDis)  { "#22262E" } else { "#181B21" }
            DisableBorder = if ($isDis)  { "#D97706" } elseif ($qDis)  { "#3B82F6" } else { "#5A4018" }
            DisableFg     = if ($qDis)   { "#C9D1D9" } else { "#FDE68A" }
            Raw           = $it
        }
    }
    $sync.Controls["LstServices"].ItemsSource = $models
    if ($sync.Controls["BtnServicesSearchClear"]) {
        $sync.Controls["BtnServicesSearchClear"].Visibility = if ([string]::IsNullOrEmpty($q)) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($sync.Controls["EmptyServicesPanel"]) {
        $isEmpty = ($models.Count -eq 0)
        $isScanning = [bool]$sync.ServicesScanning
        $sync.Controls["EmptyServicesPanel"].Visibility = if ($isEmpty) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        if ($isEmpty -and $sync.Controls["TxtEmptyServices"]) {
            $sync.Controls["TxtEmptyServices"].Text = Get-WinForgeText -Key $(if ($isScanning) { "StatusWorking" } else { "LblNoSearchResults" })
        }
        if ($sync.Controls["BtnServicesResetFilters"]) {
            $sync.Controls["BtnServicesResetFilters"].Visibility = if ($isScanning) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
        }
    }
    Sync-WinForgeStep3TabsUi
}

function Start-WinForgeAutoServicesScan {
    <# Scans optional Windows services asynchronously for the Step 3 Services Manager tab. #>
    if (-not (Get-Command Get-WinForgeServiceItems -ErrorAction SilentlyContinue)) { return }
    $sync.ServicesScanning = $true
    Update-WinForgeServicesView
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
        return @(Get-WinForgeServiceItems)
    } -OnComplete {
        param($items)
        $sync.ServicesScanning = $false
        $sync.ServiceItems = @($items)
        Update-WinForgeServicesView
    }
}

function Update-WinForgeCacheView {
    <# Binds discovered Windows junk & cache cleanup targets with measured MB sizes into LstCacheTargets. #>
    if (-not $sync -or -not ($sync.Controls -and $sync.Controls["LstCacheTargets"])) { return }
    $items = if ($sync.CacheTargetItems) { @($sync.CacheTargetItems) } else { @() }
    $totalBytes = [int64]0
    foreach ($it in $items) {
        if ($it -and $null -ne $it.Bytes) { $totalBytes += [int64]$it.Bytes }
    }
    $totalMb = [math]::Round(($totalBytes / 1MB), 1)
    if ($sync.Controls["TxtCacheTotalSize"]) {
        $sync.Controls["TxtCacheTotalSize"].Text = "$totalMb MB"
    }
    $bindList = [System.Collections.Generic.List[object]]::new()
    foreach ($it in $items) {
        if ($it) { $null = $bindList.Add($it) }
    }
    $sync.Controls["LstCacheTargets"].ItemsSource = $bindList
    Sync-WinForgeStep3TabsUi
}

function Start-WinForgeAutoCacheScan {
    <# Scans Windows cache target folders asynchronously and calculates reclaimable sizes for Step 3 Junk Cleaner. #>
    if (-not (Get-Command Get-WinForgeCacheCleanupTargets -ErrorAction SilentlyContinue)) { return }
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
        $targets = @(Get-WinForgeCacheCleanupTargets)
        $out = @()
        foreach ($t in $targets) {
            $bytes = [int64]0
            if (-not [string]::IsNullOrWhiteSpace($t.Path) -and (Test-Path -LiteralPath $t.Path)) {
                try {
                    $files = if ($t.Filter) {
                        @(Get-ChildItem -LiteralPath $t.Path -Filter $t.Filter -File -Force -ErrorAction SilentlyContinue)
                    } else {
                        @(Get-ChildItem -LiteralPath $t.Path -Recurse -File -Force -ErrorAction SilentlyContinue)
                    }
                    foreach ($f in $files) {
                        if ($t.ExcludePath -and $f.FullName.StartsWith($t.ExcludePath, [StringComparison]::OrdinalIgnoreCase)) { continue }
                        $bytes += [int64]$f.Length
                    }
                } catch { }
            }
            $szText = if ($bytes -ge 1MB) { "{0:N1} MB" -f ($bytes / 1MB) } elseif ($bytes -gt 0) { "{0:N0} KB" -f ([Math]::Max(1, $bytes / 1KB)) } else { "0 MB" }
            $out += [PSCustomObject]@{
                Label       = $t.Label
                Path        = if ($t.Filter) { "$($t.Path)\$($t.Filter)" } else { $t.Path }
                Bytes       = $bytes
                SizeDisplay = $szText
            }
        }
        return $out
    } -OnComplete {
        param($rows)
        $sync.CacheTargetItems = @($rows)
        Update-WinForgeCacheView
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
        "HKCU"           = "ScopeCurrentUser"
        "HKLM64"         = "ScopeLocalMachine"
        "HKLM32"         = "ScopeLocalMachineX86"
        "HKCU_RunOnce"   = "ScopeCurrentUser"
        "HKLM64_RunOnce" = "ScopeLocalMachine"
        "HKLM32_RunOnce" = "ScopeLocalMachineX86"
        "StartupUser"    = "ScopeStartupFolder"
        "StartupCommon"  = "ScopeStartupFolder"
        "ScheduledTask"  = "ScopeScheduledTask"
    }
    $lblOpenLoc = Get-WinForgeText -Key "BtnOpenLocation"
    $lblDelete  = Get-WinForgeText -Key "BtnDeleteStartup"
    $lblOrphan  = Get-WinForgeText -Key "StatusOrphan"
    foreach ($it in $rawItems) {
        $skKey = $scopeKeyMap[$it.Scope]
        $locScope = if ($skKey) { Get-WinForgeText -Key $skKey } else { $it.ScopeLabel }
        if ($it.Scope -like "*_RunOnce") { $locScope = "$locScope (RunOnce)" }
        if (-not [string]::IsNullOrWhiteSpace($q) -and ($it.Name -notlike "*$q*") -and ($it.Command -notlike "*$q*") -and ($locScope -notlike "*$q*") -and ($it.ScopeLabel -notlike "*$q*")) {
            continue
        }
        $pal = if ($it.IsEnabled) { $pOk } else { $pNeu }
        $isOrp = ($it.PSObject.Properties["IsOrphan"] -and [bool]$it.IsOrphan)
        $hasApproved = ($it.PSObject.Properties["ApprovedPath"] -and (-not [string]::IsNullOrWhiteSpace([string]$it.ApprovedPath)))
        $canToggle = ($it.Scope -eq "ScheduledTask") -or $hasApproved
        $models += [PSCustomObject]@{
            Id               = $it.Id
            Name             = $it.Name
            Command          = $it.Command
            ScopeLabel       = $locScope
            IsEnabled        = [bool]$it.IsEnabled
            IsOrphan         = $isOrp
            OrphanVisibility = if ($isOrp) { "Visible" } else { "Collapsed" }
            OrphanLabel      = $lblOrphan
            StatusLabel      = if ($it.IsEnabled) { $lblEnabled } else { $lblDisabled }
            StatusBg         = $pal.Bg; StatusDot = $pal.Dot; StatusFg = $pal.Fg
            ActionLabel      = if ($it.IsEnabled) { $lblDisable } else { $lblEnable }
            ToggleVisibility = if ($canToggle) { "Visible" } else { "Collapsed" }
            OpenLocLabel     = $lblOpenLoc
            DeleteLabel      = $lblDelete
            Raw              = $it
        }
    }
    $sync.Controls["LstStartup"].ItemsSource = $models
    if ($sync.Controls["BtnStartupSearchClear"]) {
        $sync.Controls["BtnStartupSearchClear"].Visibility = if ([string]::IsNullOrEmpty($q)) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($sync.Controls["EmptyStartupPanel"]) {
        $isEmpty = ($models.Count -eq 0)
        $isScanning = [bool]$sync.StartupScanning
        $sync.Controls["EmptyStartupPanel"].Visibility = if ($isEmpty) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        if ($isEmpty -and $sync.Controls["TxtEmptyStartup"]) {
            $sync.Controls["TxtEmptyStartup"].Text = Get-WinForgeText -Key $(if ($isScanning) { "StatusWorking" } else { "LblNoSearchResults" })
        }
        if ($sync.Controls["BtnStartupResetFilters"]) {
            $sync.Controls["BtnStartupResetFilters"].Visibility = if ($isScanning) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
        }
    }
    Sync-WinForgeStep3TabsUi
}

function Start-WinForgeAutoStartupScan {
    <# Scans Windows Run startup entries asynchronously for the Step 3 Startup Manager tab. #>
    if (-not (Get-Command Get-WinForgeStartupItems -ErrorAction SilentlyContinue)) { return }
    $sync.StartupScanning = $true
    Update-WinForgeStartupView
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
        return @(Get-WinForgeStartupItems)
    } -OnComplete {
        param($items)
        $sync.StartupScanning = $false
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
    $riskKey = if ($sync.Controls["CmbDebloatRisk"] -and $sync.Controls["CmbDebloatRisk"].SelectedItem) { [string]$sync.Controls["CmbDebloatRisk"].SelectedItem.RawKey } else { "__ALL__" }
    $hasAppxScan = ($null -ne $sync.InstalledAppxSet)

    $filtered = @($sync.DebloatItems | Where-Object {
        (-not $instOnly -or (-not $hasAppxScan) -or $_.StatusKey -eq "StatusInstalled") -and
        (-not $selOnly -or $_.IsSelected) -and
        ($riskKey -eq "__ALL__" -or $_.Recommendation -eq $riskKey) -and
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
    if ($sync.Controls["CmbTweakCategory"] -and $sync.TweakCatItems) {
        if (-not $sync.Controls["CmbTweakCategory"].ItemsSource) {
            $sync.UpdatingCategoryCombo = $true
            try {
                $sync.Controls["CmbTweakCategory"].ItemsSource = $sync.TweakCatItems
                $sync.Controls["CmbTweakCategory"].SelectedIndex = 0
            } finally { $sync.UpdatingCategoryCombo = $false }
        } elseif ($sync.Controls["CmbTweakCategory"].Items.Count -gt 0 -and $sync.Controls["CmbTweakCategory"].SelectedIndex -lt 0) {
            $sync.Controls["CmbTweakCategory"].SelectedIndex = 0
        }
    }
    $st = Get-WinForgeSearchFilterState -TextBoxName "TxtTweakSearch" -HintName "HintTweakSearch" -ComboName "CmbTweakCategory"
    $q = $st.Search; $ck = $st.CategoryKey
    $selOnly = [bool]($sync.Controls["ChkTweaksSelectedOnly"] -and $sync.Controls["ChkTweaksSelectedOnly"].IsChecked)
    $appOnly = [bool]($sync.Controls["ChkTweaksAppliedOnly"] -and $sync.Controls["ChkTweaksAppliedOnly"].IsChecked)
    $twRisk = if ($sync.Controls["CmbTweakRisk"] -and $sync.Controls["CmbTweakRisk"].SelectedItem) { [string]$sync.Controls["CmbTweakRisk"].SelectedItem.RawKey } else { "__ALL__" }

    $filtered = @($sync.TweakItems | Where-Object {
        (-not $selOnly -or $_.IsSelected) -and
        (-not $appOnly -or $_.StateKey -eq "StatusApplied") -and
        ($twRisk -eq "__ALL__" -or $_.RiskLevel -eq $twRisk) -and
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
        $isOnline = if ($DoWU) { Test-WinForgeInternetConnection } else { $false }
        $list = @(Get-WinForgeGpuDiagnostics -CheckWindowsUpdate:($DoWU -and $isOnline))
        if ($DoWU -and (-not $isOnline)) {
            foreach ($g in $list) { $g.WuKey = "GpuWuOffline"; $g.WuArgs = @() }
        }
        return $list
    } -OnComplete {
        param($gpus)
        Set-WinForgeStepScanning -StepIndex 2 -IsScanning $false
        $sync.LastGpuList = @($gpus)
        New-WinForgeLocalizedGpuCards
    }
}
