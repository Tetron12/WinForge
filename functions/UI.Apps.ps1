# WinForge App Installer UI Module - App Brand Icons, Filtering, Selection & Catalog View

function Get-WinForgeAppVisual {
    <# Resolves each app's embedded PNG logo bytes and semantic category fallback badge. #>
    param(
        [Parameter(Mandatory = $true)][string]$AppId,
        [Parameter(Mandatory = $true)][string]$Category
    )

    $iconBytes = $null
    if ($sync) {
        if (-not $sync.AppIconCache) { $sync.AppIconCache = @{} }
        if (-not $sync.AppIconB64Map -and $sync.configs -and $sync.configs.app_icons) {
            $bMap = @{}
            foreach ($p in $sync.configs.app_icons.PSObject.Properties) {
                if ($p.Value) { $bMap[$p.Name] = [string]$p.Value }
            }
            $sync.AppIconB64Map = $bMap
        }
        $iconBytes = $sync.AppIconCache[$AppId]
        if (-not $iconBytes -and $sync.AppIconB64Map -and $sync.AppIconB64Map.ContainsKey($AppId)) {
            try {
                $iconBytes = [Convert]::FromBase64String($sync.AppIconB64Map[$AppId])
                if ($iconBytes -and $iconBytes.Length -gt 0) { $sync.AppIconCache[$AppId] = $iconBytes }
            } catch { $iconBytes = $null }
        }
    }

    $palettes = @{
        "blue"   = @{ Bg = "#172536"; Border = "#284B73"; Fg = "#60A5FA" }
        "cyan"   = @{ Bg = "#142933"; Border = "#24546B"; Fg = "#4CC2FF" }
        "violet" = @{ Bg = "#221C35"; Border = "#483978"; Fg = "#A78BFA" }
        "amber"  = @{ Bg = "#2B2114"; Border = "#6E4B18"; Fg = "#FBBF24" }
        "slate"  = @{ Bg = "#23232A"; Border = "#3D3D4A"; Fg = "#D4D4D8" }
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
        "Selfhosted Tools" = @{ Code = 0xE753; Pal = "cyan" }
        "Security"         = @{ Code = 0xE72E; Pal = "amber" }
        "Utilities"        = @{ Code = 0xE71D; Pal = "slate" }
    }

    $spec = if ($catDefaults.ContainsKey($Category)) {
        $catDefaults[$Category]
    } else {
        @{ Code = 0xE71D; Pal = "slate" }
    }

    $pal = $palettes[$spec.Pal]
    return [PSCustomObject]@{
        ImageBytes = $iconBytes
        Glyph      = [string][char]$spec.Code
        Bg         = $pal.Bg
        Border     = $pal.Border
        Fg         = $pal.Fg
    }
}

function Initialize-WinForgeAppsCatalog {
    <# Builds localized Step 1 application models with real app icons and sorted category filter options. #>
    $palNeutral = Get-WinForgeStatusPalette "neutral"
    $appItems = @()
    $appCats = [System.Collections.Generic.HashSet[string]]::new()

    foreach ($a in ($sync.configs.applications | Sort-Object Category, Name)) {
        $null = $appCats.Add($a.Category)
        $vis = Get-WinForgeAppVisual -AppId $a.Id -Category $a.Category
        $hasImg = ($null -ne $vis.ImageBytes -and $vis.ImageBytes.Length -gt 0)
        $descLoc = Get-WinForgeCatalogLocalizedField -Kind "App" -Id $a.Id -Field "Description" -DefaultText $a.Description
        $appItems += [PSCustomObject]@{
            Id                     = $a.Id
            Name                   = $a.Name
            Category               = $a.Category
            CategoryDisplay        = Get-WinForgeCategoryText -RawCategory $a.Category
            WingetId               = $a.WingetId
            Description            = $descLoc
            RawDescription         = $a.Description
            IconImage              = $vis.ImageBytes
            IconImageVisibility    = if ($hasImg) { "Visible" } else { "Collapsed" }
            IconFallbackVisibility = if ($hasImg) { "Collapsed" } else { "Visible" }
            IconGlyph              = $vis.Glyph
            IconBg                 = $vis.Bg
            IconBorder             = $vis.Border
            IconFg                 = $vis.Fg
            IsSelected             = $false
            StatusKey              = "StatusAvailable"
            StatusLabel            = Get-WinForgeText -Key "StatusAvailable"
            StatusBg               = $palNeutral.Bg
            StatusDot              = $palNeutral.Dot
            StatusFg               = $palNeutral.Fg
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
    $sync.UpdatingListViews = $true
    try {
        $sync.Controls["LstApps"].ItemsSource = $filtered
    } finally {
        $sync.UpdatingListViews = $false
    }
    if ($sync.Controls["BtnAppSearchClear"]) {
        $sync.Controls["BtnAppSearchClear"].Visibility = if ([string]::IsNullOrEmpty($q)) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($sync.Controls["EmptyAppsPanel"]) {
        $sync.Controls["EmptyAppsPanel"].Visibility = if ($filtered.Count -eq 0) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    Update-WinForgeAppSelectionCount
}

function Register-WinForgeAppsEvents {
    <# Wires all Step 1 App Installer filters, actions, and row selection interactions. #>
    $sync.Controls["CmbAppCategory"].ItemsSource = $sync.AppCatItems
    $sync.Controls["CmbAppCategory"].SelectedIndex = 0
    $sync.Controls["TxtAppSearch"].Add_TextChanged({ Update-WinForgeAppsView })
    if ($sync.Controls["BtnAppSearchClear"]) {
        $sync.Controls["BtnAppSearchClear"].Add_Click({
            $sync.Controls["TxtAppSearch"].Text = ""
            Update-WinForgeAppsView
        })
    }
    if ($sync.Controls["BtnAppsResetFilters"]) {
        $sync.Controls["BtnAppsResetFilters"].Add_Click({
            $sync.Controls["TxtAppSearch"].Text = ""
            $sync.Controls["CmbAppCategory"].SelectedIndex = 0
            if ($sync.Controls["ChkAppsHideInstalled"]) { $sync.Controls["ChkAppsHideInstalled"].IsChecked = $false }
            if ($sync.Controls["ChkAppsSelectedOnly"]) { $sync.Controls["ChkAppsSelectedOnly"].IsChecked = $false }
            Update-WinForgeAppsView
        })
    }
    $sync.Controls["CmbAppCategory"].Add_SelectionChanged({ Update-WinForgeAppsView })

    foreach ($chkName in @("ChkAppsHideInstalled", "ChkAppsSelectedOnly")) {
        Register-WinForgeCheckBoxChanged -ControlName $chkName -Handler { Update-WinForgeAppsView }
    }

    $onAppCardChanged = {
        $sync.UserTouchedApps = $true
        $sync.UserOverrodeSelections = $true
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppSelectionCount
    }
    Register-WinForgeListCheckHandler -ListName "LstApps" -OnChanged $onAppCardChanged
    Register-WinForgeCardClick -ListName "LstApps" -OnChanged $onAppCardChanged

    if ($sync.Controls["BtnAppsSelectVisible"]) {
        $sync.Controls["BtnAppsSelectVisible"].Add_Click({
            $sync.UserTouchedApps = $true
            $sync.UserOverrodeSelections = $true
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
        $sync.UserOverrodeSelections = $true
        foreach ($item in $sync.AppItems) { $item.IsSelected = $false }
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppsView
    })
    $sync.Controls["BtnAppsScanInstalled"].Add_Click({ Start-WinForgeAutoAppsScan })
    if ($sync.Controls["BtnAppsUpgradeAll"]) {
        $sync.Controls["BtnAppsUpgradeAll"].Add_Click({
            $msg = Get-WinForgeText -Key "MsgConfirmUpgradeAll"
            $ttl = Get-WinForgeText -Key "BtnUpgradeApps"
            $ans = [System.Windows.MessageBox]::Show($sync.Form, $msg, $ttl, [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
            if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }
            $sync.CancelSetupRequested = $false
            if ($sync.Controls["BorderLogContainer"]) { $sync.Controls["BorderLogContainer"].Visibility = [System.Windows.Visibility]::Visible }
            if ($sync.Controls["BtnToggleLogs"]) { $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnHideLogs" }
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
                return (Update-WinForgeInstalledApps)
            } -OnComplete {
                param($code)
                if ($sync.StatusText) {
                    $sync.StatusText.Text = Get-WinForgeText -Key $(if (Test-WinForgeWingetSuccessCode -ExitCode ([int]$code)) { "MsgUpgradeFinished" } else { "StatusReady" })
                }
                Start-WinForgeAutoAppsScan
            }
        })
    }
}
