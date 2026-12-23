# WinForge App Installer UI Module - App Brand Icons, Filtering, Selection & Catalog View

function Get-WinForgeAppVisual {
    <# Resolves each app's embedded PNG logo bytes and semantic category fallback badge. #>
    param(
        [Parameter(Mandatory = $true)][string]$AppId,
        [Parameter(Mandatory = $true)][string]$Category
    )

    $iconBytes = $null
    if ($sync) {
        if (-not $sync["AppIconCache"]) { $sync["AppIconCache"] = @{} }
        $cfgs = $sync["configs"]
        $appIcons = if ($cfgs -is [System.Collections.IDictionary]) { $cfgs["app_icons"] } elseif ($cfgs) { $cfgs.app_icons } else { $null }
        if (-not $sync["AppIconB64Map"] -and $appIcons) {
            $bMap = @{}
            foreach ($p in $appIcons.PSObject.Properties) {
                if ($p.Value) { $bMap[$p.Name] = [string]$p.Value }
            }
            $sync["AppIconB64Map"] = $bMap
        }
        $iconBytes = $sync["AppIconCache"][$AppId]
        $b64Map = $sync["AppIconB64Map"]
        if (-not $iconBytes -and $b64Map -and $b64Map.ContainsKey($AppId)) {
            try {
                $iconBytes = [Convert]::FromBase64String($b64Map[$AppId])
                if ($iconBytes -and $iconBytes.Length -gt 0) { $sync["AppIconCache"][$AppId] = $iconBytes }
            } catch { $iconBytes = $null }
        }
    }

    $palettes = @{
        "blue"   = @{ Bg = "#22262E"; Border = "#2E3440"; Fg = "#A6B0BD" }
        "cyan"   = @{ Bg = "#22262E"; Border = "#2E3440"; Fg = "#A6B0BD" }
        "violet" = @{ Bg = "#22262E"; Border = "#2E3440"; Fg = "#A6B0BD" }
        "amber"  = @{ Bg = "#22262E"; Border = "#2E3440"; Fg = "#A6B0BD" }
        "slate"  = @{ Bg = "#22262E"; Border = "#2E3440"; Fg = "#A6B0BD" }
    }

    $catDefaults = @{
        "__RECOMMENDED__"  = @{ Code = 0xE735; Pal = "amber";  Accent = "#FBBF24" }
        "Browsers"         = @{ Code = 0xE774; Pal = "cyan";   Accent = "#4CC2FF" }
        "Utilities"        = @{ Code = 0xE71D; Pal = "slate";  Accent = "#94A3B8" }
        "Security"         = @{ Code = 0xE72E; Pal = "amber";  Accent = "#FBBF24" }
        "Multimedia Tools" = @{ Code = 0xE714; Pal = "violet"; Accent = "#A78BFA" }
        "Development"      = @{ Code = 0xE943; Pal = "cyan";   Accent = "#4CC2FF" }
        "Document"         = @{ Code = 0xE8A5; Pal = "blue";   Accent = "#60A5FA" }
        "Communications"   = @{ Code = 0xE8BD; Pal = "blue";   Accent = "#60A5FA" }
        "Microsoft Tools"  = @{ Code = 0xE90F; Pal = "cyan";   Accent = "#4CC2FF" }
        "Pro Tools"        = @{ Code = 0xE968; Pal = "amber";  Accent = "#FBBF24" }
        "Games"            = @{ Code = 0xE7FC; Pal = "violet"; Accent = "#A78BFA" }
        "Selfhosted Tools" = @{ Code = 0xE753; Pal = "cyan";   Accent = "#4CC2FF" }
    }

    $spec = if ($catDefaults.ContainsKey($Category)) {
        $catDefaults[$Category]
    } else {
        @{ Code = 0xE71D; Pal = "slate"; Accent = "#94A3B8" }
    }

    $pal = $palettes[$spec.Pal]
    return [PSCustomObject]@{
        ImageBytes = $iconBytes
        Glyph      = [string][char]$spec.Code
        Bg         = $pal.Bg
        Border     = $pal.Border
        Fg         = $pal.Fg
        Accent     = $spec.Accent
    }
}

function Get-WinForgeVisualDescendants {
    <# Collects all visual descendants matching TargetType for syncing nested Step 1 grids and tiles. #>
    param(
        [System.Windows.DependencyObject]$Parent,
        [Parameter(Mandatory = $true)][Type]$TargetType
    )
    $results = New-Object System.Collections.Generic.List[object]
    if (-not $Parent) { return $results }
    $stack = New-Object System.Collections.Generic.Stack[System.Windows.DependencyObject]
    $stack.Push($Parent)
    while ($stack.Count -gt 0) {
        $cur = $stack.Pop()
        $cnt = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($cur)
        for ($i = 0; $i -lt $cnt; $i++) {
            $ch = [System.Windows.Media.VisualTreeHelper]::GetChild($cur, $i)
            if ($ch -is $TargetType) { $results.Add($ch) }
            $stack.Push($ch)
        }
    }
    return $results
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
        $catDisp = Get-WinForgeCategoryText -RawCategory $a.Category
        $isRec = [bool]($a.PSObject.Properties["Recommended"] -and $a.Recommended)
        $appItems += [PSCustomObject]@{
            Id                     = $a.Id
            Name                   = $a.Name
            Category               = $a.Category
            CategoryDisplay        = $catDisp
            WingetId               = $a.WingetId
            Description            = $descLoc
            RawDescription         = $a.Description
            IsRecommended          = $isRec
            CardTooltip            = "$($a.Name) $([char]0x00B7) $($a.WingetId)`n$catDisp`n`n$descLoc"
            IconImage              = $vis.ImageBytes
            IconImageVisibility    = if ($hasImg) { "Visible" } else { "Collapsed" }
            IconFallbackVisibility = if ($hasImg) { "Collapsed" } else { "Visible" }
            IconGlyph              = $vis.Glyph
            IconBg                 = $vis.Bg
            IconBorder             = $vis.Border
            IconFg                 = $vis.Fg
            IsInstalled            = $false
            IsSelected             = $false
            StatusKey              = "StatusAvailable"
            StatusLabel            = Get-WinForgeText -Key "StatusAvailable"
            StatusBg               = $palNeutral.Bg
            StatusDot              = $palNeutral.Dot
            StatusFg               = $palNeutral.Fg
        }
    }

    $sync["AppItems"] = $appItems
    $sync["AppCatItems"] = New-WinForgeCategoryFilterList -RawCategories $appCats
}

function Sync-WinForgeRuntimeSelection {
    <# Keeps shared runtime checkboxes (VC++, .NET) synchronized between Step 1 Apps and Step 2 Core Runtimes. #>
    param([switch]$FromApps, [switch]$FromRuntimes)

    if (-not ($sync["AppItems"] -and $sync["RuntimeItems"])) { return }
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

function Test-WinForgeAppInstalled {
    <# Checks whether an app model represents an installed package on the system. #>
    param([Parameter(Mandatory = $true)]$Item)
    return ([bool]$Item.IsInstalled -or $Item.StatusKey -eq "StatusInstalled")
}

function Add-WinForgeCustomAppItem {
    <# Validates and adds (or selects) a custom Winget package ID directly in the Step 1 catalog view. #>
    param(
        [Parameter(Mandatory = $true)][string]$WingetId,
        [switch]$Silent
    )

    $trimmed = $WingetId.Trim()
    if ($trimmed -notmatch '^([A-Za-z0-9][A-Za-z0-9_+.-]*\.[A-Za-z0-9_+.-]+|msstore:[A-Za-z0-9]+|9[A-Z0-9]{11}|XP[A-Z0-9]{12})$') {
        return $null
    }

    if (-not $sync["AppItems"]) { $sync["AppItems"] = @() }
    $existing = $sync.AppItems | Where-Object { $_.Id -ieq $trimmed -or $_.WingetId -ieq $trimmed } | Select-Object -First 1
    if ($existing) {
        $existing.IsSelected = $true
        if (-not $Silent) { Update-WinForgeAppsView }
        return $existing
    }

    $palNeutral = Get-WinForgeStatusPalette "neutral"
    $palOk = Get-WinForgeStatusPalette "positive"
    $vis = Get-WinForgeAppVisual -AppId $trimmed -Category "Utilities"
    $lookup = (Resolve-WinForgeWingetTarget -RawId $trimmed).LookupId
    $isInst = ($sync.InstalledWingetSet -and $lookup -and $sync.InstalledWingetSet.Contains($lookup))
    $sKey = if ($isInst) { "StatusInstalled" } else { "StatusAvailable" }
    $sPal = if ($isInst) { $palOk } else { $palNeutral }

    $descCustom = (Get-WinForgeText -Key "DescCustomPackage" -FormatArgs @($trimmed))
    $catCustomDisp = Get-WinForgeCategoryText -RawCategory "Utilities"
    $newItem = [PSCustomObject]@{
        Id                     = $trimmed
        Name                   = $trimmed
        Category               = "Utilities"
        CategoryDisplay        = $catCustomDisp
        WingetId               = $trimmed
        Description            = $descCustom
        RawDescription         = "Custom Winget package ($trimmed)"
        IsRecommended          = $false
        CustomWingetDescId     = $trimmed
        CardTooltip            = "$trimmed $([char]0x00B7) $trimmed`n$catCustomDisp`n`n$descCustom"
        IconImage              = $null
        IconImageVisibility    = "Collapsed"
        IconFallbackVisibility = "Visible"
        IconGlyph              = $vis.Glyph
        IconBg                 = $vis.Bg
        IconBorder             = $vis.Border
        IconFg                 = $vis.Fg
        IsInstalled            = [bool]$isInst
        IsSelected             = $true
        StatusKey              = $sKey
        StatusLabel            = Get-WinForgeText -Key $sKey
        StatusBg               = $sPal.Bg
        StatusDot              = $sPal.Dot
        StatusFg               = $sPal.Fg
    }

    $sync.AppItems = @($newItem) + @($sync.AppItems)
    $sync.UserTouchedApps = $true
    $sync.UserOverrodeSelections = $true
    if (-not $Silent) { Update-WinForgeAppsView }
    return $newItem
}

function Update-WinForgeAppSelectionCount {
    if (-not $sync["AppItems"] -or -not $sync["Controls"]) { return }
    $uniqSelected = @($sync["AppItems"] | Where-Object { $_.IsSelected } | Group-Object Id | ForEach-Object { $_.Group[0] })
    $count = $uniqSelected.Count
    Update-WinForgeSelectionCounter -ControlName "TxtAppSelectionCount" -Count $count
    if ($sync["Controls"]["BadgeAppSelectionCount"] -and $sync["Controls"]["TxtAppSelectionCount"]) {
        $bc = [System.Windows.Media.BrushConverter]::new()
        $badge = $sync["Controls"]["BadgeAppSelectionCount"]
        $txt = $sync["Controls"]["TxtAppSelectionCount"]
        if ($count -gt 0) {
            $badge.Background = $bc.ConvertFromString("#1E3A8A")
            $badge.BorderBrush = $bc.ConvertFromString("#3B82F6")
            $txt.Foreground = $bc.ConvertFromString("#FFFFFF")
        } else {
            $badge.Background = $bc.ConvertFromString("#181B21")
            $badge.BorderBrush = $bc.ConvertFromString("#2A303B")
            $txt.Foreground = $bc.ConvertFromString("#94A3B8")
        }
    }
}

function Get-WinForgeAppsGridColumnCount {
    <# Spacious 2-column picker at default 840x540; steps up to 3 columns on wide/maximized windows. #>
    $w = 0.0
    if ($sync -and $sync["Controls"]) {
        $ctrls = $sync["Controls"]
        if ($ctrls["ScrollApps"] -and $ctrls["ScrollApps"].ActualWidth -gt 0) {
            $w = [double]$ctrls["ScrollApps"].ActualWidth
        } elseif ($ctrls["LstApps"] -and $ctrls["LstApps"].ActualWidth -gt 0) {
            $w = [double]$ctrls["LstApps"].ActualWidth
        }
    }
    if ($w -ge 900) { return 3 }
    return 2
}

function Sync-WinForgeAppTileChecks {
    <# Keeps duplicate tile checkboxes (Recommended vs native Category) synchronized without rebuilding accordions. #>
    if (-not ($sync -and $sync["Controls"] -and $sync["Controls"]["LstApps"])) { return }
    $sync["UpdatingListViews"] = $true
    try {
        foreach ($cb in (Get-WinForgeVisualDescendants -Parent $sync["Controls"]["LstApps"] -TargetType ([System.Windows.Controls.CheckBox]))) {
            if ($cb.Name -ne "chkCard") { continue }
            $dc = $cb.DataContext
            if ($null -eq $dc -or (-not $dc.PSObject.Properties["IsSelected"])) { continue }
            $want = [bool]$dc.IsSelected
            if ([bool]$cb.IsChecked -ne $want) { $cb.IsChecked = $want }
        }
    } finally {
        $sync["UpdatingListViews"] = $false
    }
}

function Sync-WinForgeAppGroupBadges {
    <# Refreshes selected count pills on the left category rail in place without rebuilding the app grid. #>
    if (-not ($sync -and $sync["AppCategoryGroups"])) { return }
    $basePool = if ($sync["AppsFilterBasePool"]) { @($sync["AppsFilterBasePool"]) } else { @($sync["AppItems"]) }
    foreach ($g in $sync["AppCategoryGroups"]) {
        $selCnt = if ($g.GroupKey -eq "__ALL__") {
            @($basePool | Where-Object { $_.IsSelected }).Count
        } else {
            @($g.Items | Where-Object { $_.IsSelected }).Count
        }
        $g.SelectedCount = $selCnt
        $g.SelectedBadgeVisibility = if ($selCnt -gt 0) { "Visible" } else { "Collapsed" }
        $g.TotalCountVisibility = if ($selCnt -gt 0) { "Collapsed" } else { "Visible" }
    }
    if ($sync["Controls"] -and $sync["Controls"]["LstAppCategories"]) {
        $sync["Controls"]["LstAppCategories"].Items.Refresh()
    }
}

function ConvertTo-WinForgeSearchKey {
    <# Folds Turkish/Unicode diacritics into lowercase ASCII so semantic app search works cleanly with or without accents. #>
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return "" }
    $s = $Text.ToLowerInvariant().Replace([char]0x0131, 'i')
    $norm = $s.Normalize([System.Text.NormalizationForm]::FormD)
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $norm.ToCharArray()) {
        if ([System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) {
            $null = $sb.Append($ch)
        }
    }
    return $sb.ToString()
}

function Test-WinForgeAppSearchMatch {
    <# Matches app query against Name, WingetId, Description, Category, and bilingual TR/EN semantic keywords. #>
    param($App, [string]$Query)
    if ([string]::IsNullOrWhiteSpace($Query)) { return $true }
    $qNorm = ConvertTo-WinForgeSearchKey $Query
    $wid = if ($App.PSObject.Properties["WingetId"]) { [string]$App.WingetId } else { "" }
    $dsc = if ($App.PSObject.Properties["Description"]) { [string]$App.Description } else { "" }
    $cat = if ($App.PSObject.Properties["Category"]) { [string]$App.Category } else { "" }
    $hay = ConvertTo-WinForgeSearchKey "$($App.Name) $wid $dsc $cat"
    if ($hay -like "*$qNorm*") { return $true }

    $catKeywords = @{
        "Browsers"         = "tarayici browser web internet chrome firefox edge brave"
        "Communications"   = "sohbet iletisim chat mesaj mail eposta discord telegram zoom"
        "Development"      = "gelistirici kod code dev ide git terminal python node"
        "Document"         = "ofis office pdf belge not markdown word excel yazilim"
        "Games"            = "oyun game launcher steam epic gog"
        "Multimedia Tools" = "muzik ses audio video medya player ekran kayit edit ffmpeg"
        "Security"         = "sifre parola password guvenlik antivirus firewall vpn yedek"
        "Utilities"        = "arsiv zip sikistirma arac disk temizlik pano kisayol driver"
        "Microsoft Tools"  = "microsoft powertoys terminal winget sysinternals"
        "Pro Tools"        = "tasarim 3d model grafik cad studio"
        "Selfhosted Tools" = "sunucu server docker selfhost ag network"
    }
    if ($catKeywords.ContainsKey($cat) -and ($catKeywords[$cat] -like "*$qNorm*")) { return $true }
    return $false
}

function Update-WinForgeAppsView {
    if (-not $sync["AppItems"]) { return }
    $ctrls = $sync["Controls"]
    if (-not ($ctrls -and $ctrls["LstApps"])) { return }

    # Modular curated picker sections: add more categories here later (e.g. "Utilities", "Multimedia Tools").
    $curatedCats = if ($sync["CuratedAppCategories"] -and @($sync["CuratedAppCategories"]).Count -gt 0) {
        @($sync["CuratedAppCategories"])
    } else {
        @("Browsers")
    }
    if (-not $sync["SelectedAppCategoryKey"] -or ($curatedCats -notcontains [string]$sync["SelectedAppCategoryKey"])) {
        $sync["SelectedAppCategoryKey"] = [string]$curatedCats[0]
    }
    $selCat = [string]$sync["SelectedAppCategoryKey"]

    $q = if ($ctrls["TxtAppSearch"]) { $ctrls["TxtAppSearch"].Text.Trim() } else { "" }
    if ($ctrls["HintAppSearch"]) {
        $ctrls["HintAppSearch"].Visibility = if ([string]::IsNullOrEmpty($q)) { "Visible" } else { "Collapsed" }
    }
    # Automatically hide already-installed apps in the background.
    $autoHideInst = $true

    # Curated Browser picker: mainstream leaders + top category leaders only (excludes Edge, Vivaldi, LibreWolf).
    $curatedBrowsers = if ($sync["CuratedBrowserIds"] -and @($sync["CuratedBrowserIds"]).Count -gt 0) {
        @($sync["CuratedBrowserIds"])
    } else {
        @("chrome", "firefox", "brave", "opera", "ZenBrowser", "tor")
    }
    $curatedBrowserSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($cbId in $curatedBrowsers) { if ($cbId) { $null = $curatedBrowserSet.Add([string]$cbId) } }

    # Filter base pool
    $basePool = @($sync["AppItems"] | Where-Object {
        $isInst = Test-WinForgeAppInstalled $_
        $isAllowedBrowser = ($_.Category -ne "Browsers") -or $curatedBrowserSet.Contains([string]$_.Id)
        $isAllowedBrowser -and
        (-not $autoHideInst -or (-not $isInst)) -and
        (Test-WinForgeAppSearchMatch -App $_ -Query $q)
    })
    $sync["AppsFilterBasePool"] = $basePool

    $isSearching = (-not [string]::IsNullOrWhiteSpace($q))
    $groups = @()
    $makeNav = {
        param([string]$Key, [string]$Title, [string]$Glyph, [string]$GlyphAccent, [object[]]$Items)
        $isActive = (-not $isSearching) -and ($selCat -eq $Key)
        $selCnt = @($Items | Where-Object { $_.IsSelected }).Count
        [PSCustomObject]@{
            GroupKey                = $Key
            Title                   = $Title
            GroupGlyph              = $Glyph
            IsActive                = $isActive
            NavBg                   = if ($isActive) { "#1C2330" } else { "Transparent" }
            NavGlyphFg              = if ($isActive) { "#3B82F6" } else { $GlyphAccent }
            NavTextFg               = if ($isActive) { "#FFFFFF" } else { "#C9D1D9" }
            NavWeight               = if ($isActive) { "SemiBold" } else { "Normal" }
            ActiveBarVisibility     = if ($isActive) { "Visible" } else { "Collapsed" }
            Items                   = $Items
            ItemCount               = $Items.Count
            SelectedCount           = $selCnt
            SelectedBadgeVisibility = if ($selCnt -gt 0) { "Visible" } else { "Collapsed" }
            TotalCountVisibility    = if ($selCnt -gt 0) { "Collapsed" } else { "Visible" }
            GridColumns             = (Get-WinForgeAppsGridColumnCount)
            IsExpanded              = $isActive
        }
    }

    $byCat = @{}
    foreach ($it in $basePool) {
        $cKey = if ($it.Category) { [string]$it.Category } else { "Utilities" }
        if (-not $byCat.ContainsKey($cKey)) { $byCat[$cKey] = New-Object System.Collections.Generic.List[object] }
        $byCat[$cKey].Add($it)
    }
    foreach ($cat in $curatedCats) {
        $cItems = if ($byCat.ContainsKey($cat)) { @($byCat[$cat] | Sort-Object Name) } else { @() }
        $cVis = Get-WinForgeAppVisual -AppId $cat -Category $cat
        $groups += & $makeNav $cat (Get-WinForgeCategoryText -RawCategory $cat) $cVis.Glyph "#8B949E" $cItems
    }
    $sync["AppCategoryGroups"] = $groups

    if ($ctrls["LstAppCategories"]) {
        $ctrls["LstAppCategories"].ItemsSource = $groups
    }

    # Hide left rail cleanly when only 1 curated section (e.g. Browsers) is active
    $showRail = ($groups.Count -gt 1) -and (-not $isSearching)
    if ($ctrls["BorderAppsRail"]) {
        $ctrls["BorderAppsRail"].Visibility = if ($showRail) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    if ($ctrls["ColAppsRail"]) {
        $ctrls["ColAppsRail"].Width = if ($showRail) { [System.Windows.GridLength]::new(184) } else { [System.Windows.GridLength]::new(0) }
    }

    # Resolve active items for the right grid (Search searches across ALL apps)
    if ($isSearching) {
        $visible = @($basePool | Sort-Object Name)
        $viewTitle = Get-WinForgeText -Key "LblSearchResults"
        if ([string]::IsNullOrWhiteSpace($viewTitle) -or $viewTitle -eq "LblSearchResults") { $viewTitle = "`"$q`"" }
    } else {
        $activeGrp = $groups | Where-Object { $_.GroupKey -eq $selCat } | Select-Object -First 1
        if (-not $activeGrp) { $activeGrp = $groups[0]; $sync["SelectedAppCategoryKey"] = [string]$activeGrp.GroupKey }
        $visible = @($activeGrp.Items)
        $viewTitle = [string]$activeGrp.Title
    }
    $sync["VisibleAppItems"] = $visible

    if ($ctrls["TxtAppsViewTitle"]) { $ctrls["TxtAppsViewTitle"].Text = $viewTitle }
    if ($ctrls["TxtAppsViewCount"]) { $ctrls["TxtAppsViewCount"].Text = "$($visible.Count)" }

    $sync["UpdatingListViews"] = $true
    try {
        $ctrls["LstApps"].ItemsSource = $visible
    } finally {
        $sync["UpdatingListViews"] = $false
    }
    Sync-WinForgeAppsGridColumns

    if ($ctrls["BtnAppSearchClear"]) {
        $ctrls["BtnAppSearchClear"].Visibility = if ([string]::IsNullOrEmpty($q)) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($ctrls["EmptyAppsPanel"]) {
        $ctrls["EmptyAppsPanel"].Visibility = if ($visible.Count -eq 0) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    Update-WinForgeAppSelectionCount
}

function Sync-WinForgeAppsGridColumns {
    <# Keeps 6-7 compact app tiles per row at 1200px+ and steps down cleanly to 4 on 900px windows across all open accordions. #>
    if (-not ($sync -and $sync["Controls"] -and $sync["Controls"]["LstApps"])) { return }
    $cols = Get-WinForgeAppsGridColumnCount
    $sync["AppsGridColumns"] = $cols
    if ($sync["AppCategoryGroups"]) {
        foreach ($g in $sync["AppCategoryGroups"]) {
            $g.GridColumns = $cols
        }
    }
    foreach ($ug in (Get-WinForgeVisualDescendants -Parent $sync["Controls"]["LstApps"] -TargetType ([System.Windows.Controls.Primitives.UniformGrid]))) {
        if ($ug.Columns -ne $cols) { $ug.Columns = $cols }
    }
}

function Register-WinForgeAppsEvents {
    <# Wires the modular App Installer search, category rail, quick actions, and card selection interactions. #>
    if ($sync.Controls["LstAppCategories"]) {
        $sync.Controls["LstAppCategories"].AddHandler(
            [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
            [System.Windows.RoutedEventHandler]{
                param($sender, $e)
                $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
                if ($btn -and $btn.Tag) {
                    $sync["SelectedAppCategoryKey"] = [string]$btn.Tag
                    if ($sync.Controls["TxtAppSearch"] -and -not [string]::IsNullOrEmpty($sync.Controls["TxtAppSearch"].Text)) {
                        $sync.Controls["TxtAppSearch"].Text = ""
                    } else {
                        Update-WinForgeAppsView
                    }
                    if ($sync.Controls["ScrollApps"]) { $sync.Controls["ScrollApps"].ScrollToTop() }
                }
            }
        )
    }
    $sizeHost = if ($sync.Controls["ScrollApps"]) { $sync.Controls["ScrollApps"] } else { $sync.Controls["LstApps"] }
    if ($sizeHost) {
        $sizeHost.Add_SizeChanged({ Sync-WinForgeAppsGridColumns })
        $sizeHost.Add_Loaded({ Sync-WinForgeAppsGridColumns })
    }
    if ($sync.Controls["TxtAppSearch"]) {
        $searchDebounce = New-Object System.Windows.Threading.DispatcherTimer
        $searchDebounce.Interval = [TimeSpan]::FromMilliseconds(60)
        $searchDebounce.Add_Tick({
            param($s, $e)
            $s.Stop()
            Update-WinForgeAppsView
        })
        $sync["AppSearchTimer"] = $searchDebounce
        $sync.Controls["TxtAppSearch"].Add_TextChanged({
            $t = $sync["AppSearchTimer"]
            if ($sync.Controls["TxtAppSearch"] -and [string]::IsNullOrEmpty($sync.Controls["TxtAppSearch"].Text)) {
                if ($t) { $t.Stop() }
                Update-WinForgeAppsView
            } elseif ($t) {
                $t.Stop(); $t.Start()
            } else {
                Update-WinForgeAppsView
            }
        })
    }
    if ($sync.Controls["BtnAppSearchClear"]) {
        $sync.Controls["BtnAppSearchClear"].Add_Click({
            $sync.Controls["TxtAppSearch"].Text = ""
            Update-WinForgeAppsView
        })
    }
    if ($sync.Controls["BtnAppsResetFilters"]) {
        $sync.Controls["BtnAppsResetFilters"].Add_Click({
            $sync["SelectedAppCategoryKey"] = "Browsers"
            if ($sync.Controls["TxtAppSearch"]) { $sync.Controls["TxtAppSearch"].Text = "" }
            Update-WinForgeAppsView
        })
    }

    $onAppCardChanged = {
        $sync.UserTouchedApps = $true
        $sync.UserOverrodeSelections = $true
        Sync-WinForgeAppTileChecks
        Sync-WinForgeAppGroupBadges
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppSelectionCount
    }
    $lstApps = $sync.Controls["LstApps"]
    if ($lstApps) {
        $onTileCheckRouted = [System.Windows.RoutedEventHandler]{
            param($sender, $e)
            if ($sync["UpdatingListViews"]) { return }
            if ($e.OriginalSource -is [System.Windows.Controls.CheckBox] -and $e.OriginalSource.IsLoaded) {
                & $onAppCardChanged
            }
        }.GetNewClosure()
        $lstApps.AddHandler([System.Windows.Controls.Primitives.ToggleButton]::CheckedEvent, $onTileCheckRouted)
        $lstApps.AddHandler([System.Windows.Controls.Primitives.ToggleButton]::UncheckedEvent, $onTileCheckRouted)

        $lstApps.Add_MouseLeftButtonUp({
            param($sender, $e)
            $cur = $e.OriginalSource
            $cardBorder = $null
            while ($cur -is [System.Windows.DependencyObject]) {
                if (($cur -is [System.Windows.Controls.CheckBox]) -or ($cur -is [System.Windows.Controls.Primitives.ToggleButton]) -or ($cur -is [System.Windows.Controls.Button])) { return }
                if (($cur -is [System.Windows.Controls.Border]) -and ($cur.Name -eq "card")) { $cardBorder = $cur; break }
                $cur = [System.Windows.Media.VisualTreeHelper]::GetParent($cur)
            }
            if ($cardBorder) {
                $chk = Find-WinForgeVisualChild -Parent $cardBorder -TargetType ([System.Windows.Controls.CheckBox])
                if ($chk) {
                    $chk.IsChecked = (-not [bool]$chk.IsChecked)
                    if (-not $chk.IsLoaded) { & $onAppCardChanged }
                }
            }
        }.GetNewClosure())

        $lstApps.Add_PreviewKeyDown({
            param($sender, $e)
            if ($e.Key -ne [System.Windows.Input.Key]::Space) { return }
            $focused = [System.Windows.Input.Keyboard]::FocusedElement
            if ($focused -is [System.Windows.Controls.CheckBox] -or $focused -is [System.Windows.Controls.Primitives.ToggleButton]) { return }
            $cur = $focused -as [System.Windows.DependencyObject]
            $cardBorder = $null
            while ($cur -is [System.Windows.DependencyObject]) {
                if (($cur -is [System.Windows.Controls.Border]) -and ($cur.Name -eq "card")) { $cardBorder = $cur; break }
                $cur = [System.Windows.Media.VisualTreeHelper]::GetParent($cur)
            }
            if ($cardBorder) {
                $chk = Find-WinForgeVisualChild -Parent $cardBorder -TargetType ([System.Windows.Controls.CheckBox])
                if ($chk) {
                    $chk.IsChecked = (-not [bool]$chk.IsChecked)
                    if (-not $chk.IsLoaded) { & $onAppCardChanged }
                    $e.Handled = $true
                }
            }
        }.GetNewClosure())
    }

    if ($sync["Controls"]["BtnAppsSelectVisible"]) {
        $sync["Controls"]["BtnAppsSelectVisible"].Add_Click({
            $sync["UserTouchedApps"] = $true
            $sync["UserOverrodeSelections"] = $true
            $visible = if ($sync["VisibleAppItems"]) { $sync["VisibleAppItems"] } else { @() }
            foreach ($item in $visible) {
                if (-not (Test-WinForgeAppInstalled $item)) { $item.IsSelected = $true }
            }
            Sync-WinForgeRuntimeSelection -FromApps
            Update-WinForgeAppsView
        })
    }
    if ($sync.Controls["BtnAppsClear"]) {
        $sync.Controls["BtnAppsClear"].Add_Click({
            $sync.UserTouchedApps = $true
            $sync.UserOverrodeSelections = $true
            foreach ($item in $sync.AppItems) { $item.IsSelected = $false }
            Sync-WinForgeRuntimeSelection -FromApps
            Update-WinForgeAppsView
        })
    }
    if ($sync.Controls["BtnAppsScanInstalled"]) {
        $sync.Controls["BtnAppsScanInstalled"].Add_Click({ Start-WinForgeAutoAppsScan })
    }
}
