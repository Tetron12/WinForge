# WinForge UI Scanners & Catalog Models - Helpers, Model Builders, Express Badges & Scan State

# === 1. Shared Control & Filter Helpers ===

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

function Update-WinForgeSelectionCounter {
    <# Updates a header selection counter TextBlock using the localized LblSelectedCount format. #>
    param([string]$ControlName, [int]$Count)
    if ($sync.Controls[$ControlName]) {
        $sync.Controls[$ControlName].Text = Get-WinForgeText -Key "LblSelectedCount" -FormatArgs @($Count)
    }
}

# === 2. Catalog Model Builders ===

function Initialize-WinForgeCatalogModels {
    <# Builds localized Apps, Appx cleanup, and OS-build-filtered Tweaks catalog models for the Express setup flow. #>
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

# === 3. Express Optional Component Badges & Defender Tamper Warning ===

function Sync-WinForgeCleanupBadge {
    param(
        [string]$BadgeName,
        [string]$TextName,
        [bool]$IsActive,
        [string]$ActiveKey = "StatusInstalled",
        [string]$InactiveKey = "StatusAbsent",
        [string]$ActiveTone = "info"
    )
    if (-not ($sync.Controls -and $sync.Controls[$BadgeName] -and $sync.Controls[$TextName])) { return }
    $key = if ($IsActive) { $ActiveKey } else { $InactiveKey }
    $pal = if ($IsActive) { Get-WinForgeStatusPalette $ActiveTone } else { Get-WinForgeStatusPalette "neutral" }
    $bc = [System.Windows.Media.BrushConverter]::new()
    $sync.Controls[$BadgeName].Background = $bc.ConvertFromString($pal.Bg)
    $sync.Controls[$TextName].Foreground = $bc.ConvertFromString($pal.Fg)
    $sync.Controls[$TextName].Text = Get-WinForgeText -Key $key
}

function Sync-WinForgeDefenderTamperBanner {
    <# Shows a contextual one-click Windows Security banner in Express view when Defender disable is checked while Tamper Protection is ON. #>
    if (-not $sync.Controls) { return }
    $defChecked = [bool]($sync.Controls["ChkExpressDefender"] -and $sync.Controls["ChkExpressDefender"].IsChecked)
    $showBanner = ($defChecked -and [bool]$sync.DefenderTamperProtected)
    if ($sync.Controls["BorderExpressDefenderWarn"]) {
        $sync.Controls["BorderExpressDefenderWarn"].Visibility = if ($showBanner) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
}

function Sync-WinForgeTopCleanupBadges {
    Sync-WinForgeCleanupBadge -BadgeName "BadgeExpressOneDriveState" -TextName "TxtExpressOneDriveState" -IsActive ([bool]$sync.OneDrivePresent) -ActiveKey "StatusActive" -InactiveKey "StatusDisabled" -ActiveTone "warn"
    Sync-WinForgeCleanupBadge -BadgeName "BadgeExpressEdgeState"     -TextName "TxtExpressEdgeState"     -IsActive ([bool]$sync.EdgePresent) -ActiveKey "StatusActive" -InactiveKey "StatusDisabled" -ActiveTone "warn"
    Sync-WinForgeCleanupBadge -BadgeName "BadgeExpressDefenderState" -TextName "TxtExpressDefenderState" -IsActive ([bool]$sync.DefenderActive) -ActiveKey "StatusActive" -InactiveKey "StatusDisabled" -ActiveTone "warn"
    Sync-WinForgeCleanupBadge -BadgeName "BadgeExpressXboxState"     -TextName "TxtExpressXboxState"     -IsActive ([bool]$sync.XboxPresent) -ActiveKey "StatusActive" -InactiveKey "StatusDisabled" -ActiveTone "warn"
    if ($sync.Controls -and $sync.Controls["ChkExpressDefender"]) {
        $sync.Controls["ChkExpressDefender"].ToolTip = if ($sync.DefenderTamperProtected) { Get-WinForgeText -Key "TipDefenderTamper" } else { $null }
    }
    Sync-WinForgeDefenderTamperBanner
}

# === 4. Background Scan Tracking & GPU Probe ===

function Set-WinForgeStepScanning {
    <# Tracks active background scans (1=Apps, 2=GPU, 3=Appx, 4=Tweaks) so Review waits for scans to settle. #>
    param([int]$StepIndex, [bool]$IsScanning)
    if (-not $sync.StepScanning) { $sync.StepScanning = @{} }
    $sync.StepScanning[$StepIndex] = $IsScanning
}

function Update-WinForgeGpuCards {
    <# Queries local and optional Windows Update GPU driver diagnostics asynchronously. #>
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
