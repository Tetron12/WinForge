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
        "blue"   = @{ Bg = "#172536"; Border = "#284B73"; Fg = "#60A5FA" }
        "cyan"   = @{ Bg = "#142933"; Border = "#24546B"; Fg = "#4CC2FF" }
        "violet" = @{ Bg = "#221C35"; Border = "#483978"; Fg = "#A78BFA" }
        "amber"  = @{ Bg = "#2B2114"; Border = "#6E4B18"; Fg = "#FBBF24" }
        "slate"  = @{ Bg = "#23232A"; Border = "#3D3D4A"; Fg = "#D4D4D8" }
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
    if (-not $sync["AppGroupManualExpanded"]) {
        $sync["AppGroupManualExpanded"] = @{ "__RECOMMENDED__" = $true }
    }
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
    if ($sync["Controls"]["BtnAppsOfflineDownload"]) {
        if (-not $sync["IsApplyingSetup"]) { $sync["Controls"]["BtnAppsOfflineDownload"].IsEnabled = ($count -gt 0) }
    }
    if ($sync["Controls"]["BtnAppsUninstallSelected"]) {
        $instSelCount = @($uniqSelected | Where-Object { Test-WinForgeAppInstalled $_ }).Count
        $baseUnLbl = Get-WinForgeText -Key "BtnUninstallSelected"
        $sync["Controls"]["BtnAppsUninstallSelected"].Content = if ($instSelCount -gt 0) { "$baseUnLbl ($instSelCount)" } else { $baseUnLbl }
        if (-not $sync["IsApplyingSetup"]) {
            $sync["Controls"]["BtnAppsUninstallSelected"].IsEnabled = ($instSelCount -gt 0)
        }
    }
}

function Get-WinForgeAppsGridColumnCount {
    <# Computes responsive compact tile columns: 6-7 at 1200px+ and 4 at 900px. #>
    $w = 0.0
    if ($sync -and $sync["Controls"]) {
        $ctrls = $sync["Controls"]
        if ($ctrls["ScrollApps"] -and $ctrls["ScrollApps"].ActualWidth -gt 0) {
            $w = [double]$ctrls["ScrollApps"].ActualWidth
        } elseif ($ctrls["LstApps"] -and $ctrls["LstApps"].ActualWidth -gt 0) {
            $w = [double]$ctrls["LstApps"].ActualWidth
        }
    }
    if ($w -le 0) { return 6 }
    if ($w -ge 1260) { return 7 }
    if ($w -ge 1000) { return 6 }
    if ($w -ge 870) { return 5 }
    return 4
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
    <# Refreshes selected count pills on visible Category Accordion headers in place. #>
    if (-not ($sync -and $sync["AppCategoryGroups"])) { return }
    $byKey = @{}
    foreach ($g in $sync["AppCategoryGroups"]) {
        $selCnt = @($g.Items | Where-Object { $_.IsSelected }).Count
        $g.SelectedCount = $selCnt
        $g.SelectedBadgeVisibility = if ($selCnt -gt 0) { "Visible" } else { "Collapsed" }
        $byKey[$g.GroupKey] = $g
    }
    if (-not ($sync["Controls"] -and $sync["Controls"]["LstApps"])) { return }
    foreach ($bd in (Get-WinForgeVisualDescendants -Parent $sync["Controls"]["LstApps"] -TargetType ([System.Windows.Controls.Border]))) {
        if (-not $bd.Tag) { continue }
        $key = [string]$bd.Tag
        if (-not $byKey.ContainsKey($key)) { continue }
        $grp = $byKey[$key]
        $bd.Visibility = if ($grp.SelectedCount -gt 0) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        foreach ($tb in (Get-WinForgeVisualDescendants -Parent $bd -TargetType ([System.Windows.Controls.TextBlock]))) {
            if ($tb.Name -eq "TxtGroupSelectedCount") {
                $tb.Text = [string]$grp.SelectedCount
                break
            }
        }
    }
}

function Sync-WinForgeAppsToggleGroupsButton {
    <# Updates Expand All / Collapse All toolbar button label based on current group states. #>
    if (-not ($sync -and $sync["Controls"] -and $sync["Controls"]["BtnAppsToggleGroups"])) { return }
    $btn = $sync["Controls"]["BtnAppsToggleGroups"]
    $groups = if ($sync["AppCategoryGroups"]) { @($sync["AppCategoryGroups"]) } else { @() }
    if ($groups.Count -eq 0) {
        $btn.IsEnabled = $false
        $btn.Content = Get-WinForgeText -Key "BtnAppsExpandAll"
        return
    }
    $btn.IsEnabled = $true
    $allExpanded = (@($groups | Where-Object { -not $_.IsExpanded }).Count -eq 0)
    $btn.Content = Get-WinForgeText -Key $(if ($allExpanded) { "BtnAppsCollapseAll" } else { "BtnAppsExpandAll" })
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
    if ($ctrls["CmbAppCategory"] -and $sync["AppCatItems"]) {
        if (-not $ctrls["CmbAppCategory"].ItemsSource) {
            $sync["UpdatingCategoryCombo"] = $true
            try {
                $ctrls["CmbAppCategory"].ItemsSource = $sync["AppCatItems"]
                $ctrls["CmbAppCategory"].SelectedIndex = 0
            } finally { $sync["UpdatingCategoryCombo"] = $false }
        } elseif ($ctrls["CmbAppCategory"].Items.Count -gt 0 -and $ctrls["CmbAppCategory"].SelectedIndex -lt 0) {
            $ctrls["CmbAppCategory"].SelectedIndex = 0
        }
    }
    $st = Get-WinForgeSearchFilterState -TextBoxName "TxtAppSearch" -HintName "HintAppSearch" -ComboName "CmbAppCategory"
    $q = $st.Search
    $ck = $st.CategoryKey
    $hideInst = [bool]($ctrls["ChkAppsHideInstalled"] -and $ctrls["ChkAppsHideInstalled"].IsChecked)
    $instOnly = [bool]($ctrls["ChkAppsInstalledOnly"] -and $ctrls["ChkAppsInstalledOnly"].IsChecked)
    $selOnly  = [bool]($ctrls["ChkAppsSelectedOnly"] -and $ctrls["ChkAppsSelectedOnly"].IsChecked)

    $filtered = @($sync["AppItems"] | Where-Object {
        $isInst = Test-WinForgeAppInstalled $_
        (-not $hideInst -or (-not $isInst)) -and
        (-not $instOnly -or $isInst) -and
        (-not $selOnly -or $_.IsSelected) -and
        ($ck -eq "__ALL__" -or $_.Category -eq $ck) -and
        (Test-WinForgeAppSearchMatch -App $_ -Query $q)
    })
    $sync["VisibleAppItems"] = $filtered

    $isFilterActive = (-not [string]::IsNullOrWhiteSpace($q)) -or $instOnly -or $selOnly -or ($ck -ne "__ALL__")
    $sync["IsAppFilterActive"] = $isFilterActive
    if (-not $sync["AppGroupManualExpanded"]) {
        $sync["AppGroupManualExpanded"] = @{ "__RECOMMENDED__" = $true }
    }
    $manualMap = $sync["AppGroupManualExpanded"]
    $cols = Get-WinForgeAppsGridColumnCount
    $sync["AppsGridColumns"] = $cols

    $groups = @()
    if ($ck -eq "__ALL__") {
        $presetAppIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $selProf = $sync["SelectedHomeProfile"]
        if ($selProf -and $selProf -ne "Custom" -and (Get-Command Resolve-WinForgePreset -ErrorAction SilentlyContinue)) {
            $pObj = Resolve-WinForgePreset -PresetKey $selProf
            if ($pObj -and $pObj.Apps) {
                foreach ($pAppId in $pObj.Apps) { if ($pAppId) { $null = $presetAppIds.Add([string]$pAppId) } }
            }
        }
        $recItems = @($filtered | Where-Object {
            ($_.PSObject.Properties["IsRecommended"] -and $_.IsRecommended) -or $presetAppIds.Contains([string]$_.Id)
        } | Sort-Object Name)
        if ($recItems.Count -gt 0) {
            $recVis = Get-WinForgeAppVisual -AppId "__RECOMMENDED__" -Category "__RECOMMENDED__"
            $recSel = @($recItems | Where-Object { $_.IsSelected }).Count
            $recExp = if ($isFilterActive) {
                $true
            } elseif ($manualMap.ContainsKey("__RECOMMENDED__")) {
                [bool]$manualMap["__RECOMMENDED__"]
            } else {
                $true
            }
            $groups += [PSCustomObject]@{
                GroupKey                = "__RECOMMENDED__"
                Title                   = (Get-WinForgeText -Key "Cat_Recommended")
                GroupGlyph              = $recVis.Glyph
                GroupGlyphBrush         = $recVis.Accent
                Items                   = $recItems
                ItemCount               = $recItems.Count
                SelectedCount           = $recSel
                SelectedBadgeVisibility = if ($recSel -gt 0) { "Visible" } else { "Collapsed" }
                GridColumns             = $cols
                IsExpanded              = $recExp
            }
        }
    }

    $catPriority = @(
        "Browsers",
        "Utilities",
        "Security",
        "Multimedia Tools",
        "Development",
        "Document",
        "Communications",
        "Microsoft Tools",
        "Pro Tools",
        "Games",
        "Selfhosted Tools"
    )
    $byCat = @{}
    foreach ($it in $filtered) {
        $cKey = if ($it.Category) { [string]$it.Category } else { "Utilities" }
        if (-not $byCat.ContainsKey($cKey)) { $byCat[$cKey] = New-Object System.Collections.Generic.List[object] }
        $byCat[$cKey].Add($it)
    }
    $orderedCats = @()
    foreach ($pc in $catPriority) {
        if ($byCat.ContainsKey($pc)) { $orderedCats += $pc }
    }
    foreach ($ec in ($byCat.Keys | Sort-Object)) {
        if ($orderedCats -notcontains $ec) { $orderedCats += $ec }
    }
    foreach ($cat in $orderedCats) {
        $cItems = @($byCat[$cat] | Sort-Object Name)
        if ($cItems.Count -eq 0) { continue }
        $cVis = Get-WinForgeAppVisual -AppId $cat -Category $cat
        $cSel = @($cItems | Where-Object { $_.IsSelected }).Count
        $cExp = if ($isFilterActive) {
            $true
        } elseif ($manualMap.ContainsKey($cat)) {
            [bool]$manualMap[$cat]
        } else {
            $false
        }
        $groups += [PSCustomObject]@{
            GroupKey                = $cat
            Title                   = (Get-WinForgeCategoryText -RawCategory $cat)
            GroupGlyph              = $cVis.Glyph
            GroupGlyphBrush         = $cVis.Accent
            Items                   = $cItems
            ItemCount               = $cItems.Count
            SelectedCount           = $cSel
            SelectedBadgeVisibility = if ($cSel -gt 0) { "Visible" } else { "Collapsed" }
            GridColumns             = $cols
            IsExpanded              = $cExp
        }
    }

    $sync["AppCategoryGroups"] = $groups
    $sync["UpdatingListViews"] = $true
    $sync["UpdatingAppAccordions"] = $true
    try {
        $ctrls["LstApps"].ItemsSource = $groups
    } finally {
        $sync["UpdatingAppAccordions"] = $false
        $sync["UpdatingListViews"] = $false
    }
    if ($ctrls["BtnAppSearchClear"]) {
        $ctrls["BtnAppSearchClear"].Visibility = if ([string]::IsNullOrEmpty($q)) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
    }
    if ($ctrls["EmptyAppsPanel"]) {
        $ctrls["EmptyAppsPanel"].Visibility = if ($groups.Count -eq 0) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    Sync-WinForgeAppsToggleGroupsButton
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

function Sync-WinForgeAppsScopeUi {
    <# Refreshes localized Winget scope dropdown labels. #>
    if (-not ($sync -and $sync.Controls)) { return }
    if ($sync.Controls["CmbWingetScope"]) {
        $scopeList = @(
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "";        Display = (Get-WinForgeText -Key "ScopeDefault") })),
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "user";    Display = (Get-WinForgeText -Key "ScopeUser") })),
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "machine"; Display = (Get-WinForgeText -Key "ScopeMachine") }))
        )
        $cur = if ($sync["WingetScope"]) { [string]$sync["WingetScope"] } else { "" }
        $sync["WingetScopeItems"] = $scopeList
        $sync["UpdatingScopeCombo"] = $true
        try {
            $sync["Controls"]["CmbWingetScope"].ItemsSource = $scopeList
            $selIdx = 0
            for ($i = 0; $i -lt $scopeList.Count; $i++) {
                if ($scopeList[$i].RawKey -eq $cur) { $selIdx = $i; break }
            }
            $sync["Controls"]["CmbWingetScope"].SelectedIndex = $selIdx
        } finally {
            $sync["UpdatingScopeCombo"] = $false
        }
    }
}

function Register-WinForgeAppsEvents {
    <# Wires all Step 1 App Installer filters, actions, and row selection interactions. #>
    $sync.Controls["CmbAppCategory"].ItemsSource = $sync.AppCatItems
    $sync.Controls["CmbAppCategory"].SelectedIndex = 0
    $sizeHost = if ($sync.Controls["ScrollApps"]) { $sync.Controls["ScrollApps"] } else { $sync.Controls["LstApps"] }
    if ($sizeHost) {
        $sizeHost.Add_SizeChanged({ Sync-WinForgeAppsGridColumns })
        $sizeHost.Add_Loaded({ Sync-WinForgeAppsGridColumns })
    }
    Sync-WinForgeAppsScopeUi
    if ($sync.Controls["CmbWingetScope"]) {
        $sync.Controls["CmbWingetScope"].Add_SelectionChanged({
            if ($sync.UpdatingScopeCombo) { return }
            $sel = $sync.Controls["CmbWingetScope"].SelectedItem
            $sync.WingetScope = if ($sel) { [string]$sel.RawKey } else { "" }
        })
    }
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
            if ($sync.Controls["CmbAppCategory"] -and $sync.Controls["CmbAppCategory"].Items.Count -gt 0) { $sync.Controls["CmbAppCategory"].SelectedIndex = 0 }
            if ($sync.Controls["ChkAppsHideInstalled"]) { $sync.Controls["ChkAppsHideInstalled"].IsChecked = $false }
            if ($sync.Controls["ChkAppsInstalledOnly"]) { $sync.Controls["ChkAppsInstalledOnly"].IsChecked = $false }
            if ($sync.Controls["ChkAppsSelectedOnly"]) { $sync.Controls["ChkAppsSelectedOnly"].IsChecked = $false }
            Update-WinForgeAppsView
        })
    }
    $sync.Controls["CmbAppCategory"].Add_SelectionChanged({
        if (-not $sync.UpdatingCategoryCombo) { Update-WinForgeAppsView }
    })

    Register-WinForgeCheckBoxChanged -ControlName "ChkAppsSelectedOnly" -Handler { Update-WinForgeAppsView }
    Register-WinForgeCheckBoxChanged -ControlName "ChkAppsHideInstalled" -Handler {
        if (-not $sync["UpdatingAppFilters"] -and $sync["Controls"]["ChkAppsHideInstalled"].IsChecked -and $sync["Controls"]["ChkAppsInstalledOnly"] -and $sync["Controls"]["ChkAppsInstalledOnly"].IsChecked) {
            $sync["UpdatingAppFilters"] = $true
            try { $sync["Controls"]["ChkAppsInstalledOnly"].IsChecked = $false } finally { $sync["UpdatingAppFilters"] = $false }
        }
        Update-WinForgeAppsView
    }
    Register-WinForgeCheckBoxChanged -ControlName "ChkAppsInstalledOnly" -Handler {
        if (-not $sync["UpdatingAppFilters"] -and $sync["Controls"]["ChkAppsInstalledOnly"].IsChecked -and $sync["Controls"]["ChkAppsHideInstalled"] -and $sync["Controls"]["ChkAppsHideInstalled"].IsChecked) {
            $sync["UpdatingAppFilters"] = $true
            try { $sync["Controls"]["ChkAppsHideInstalled"].IsChecked = $false } finally { $sync["UpdatingAppFilters"] = $false }
        }
        Update-WinForgeAppsView
    }
    if ($sync.Controls["TxtCustomWingetId"]) {
        $sync.Controls["TxtCustomWingetId"].Add_TextChanged({
            if ($sync.Controls["HintCustomWingetId"]) {
                $sync.Controls["HintCustomWingetId"].Visibility = if ([string]::IsNullOrEmpty($sync.Controls["TxtCustomWingetId"].Text)) { "Visible" } else { "Collapsed" }
            }
        })
        $sync.Controls["TxtCustomWingetId"].Add_KeyDown({
            param($sender, $e)
            if ($e.Key -eq [System.Windows.Input.Key]::Enter -and $sync.Controls["BtnAddCustomApp"]) {
                $sync.Controls["BtnAddCustomApp"].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                $e.Handled = $true
            }
        })
    }
    if ($sync.Controls["BtnAddCustomApp"]) {
        $sync.Controls["BtnAddCustomApp"].Add_Click({
            $rawId = if ($sync.Controls["TxtCustomWingetId"]) { $sync.Controls["TxtCustomWingetId"].Text.Trim() } else { "" }
            $added = Add-WinForgeCustomAppItem -WingetId $rawId
            if ($added) {
                $sync.Controls["TxtCustomWingetId"].Text = ""
                if ($sync.Controls["BorderWingetSearchResults"]) { $sync.Controls["BorderWingetSearchResults"].Visibility = [System.Windows.Visibility]::Collapsed }
                if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgCustomAppAdded" -FormatArgs @($added.WingetId) }
                Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Custom package '$($added.WingetId)' added and selected."
            } else {
                [System.Windows.MessageBox]::Show($sync.Form, (Get-WinForgeText -Key "MsgCustomAppInvalid"), "WinForge", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
            }
        })
    }
    if ($sync.Controls["BtnSearchCustomWinget"]) {
        $sync.Controls["BtnSearchCustomWinget"].Add_Click({
            $q = if ($sync.Controls["TxtCustomWingetId"]) { $sync.Controls["TxtCustomWingetId"].Text.Trim() } else { "" }
            if ([string]::IsNullOrWhiteSpace($q)) { return }
            $sync.Controls["BtnSearchCustomWinget"].IsEnabled = $false
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ Query = $q } -ScriptBlock {
                param($Query)
                return @(Search-WinForgeWingetPackages -Query $Query -Limit 8)
            } -OnComplete {
                param($hits)
                if ($sync.Controls["BtnSearchCustomWinget"]) { $sync.Controls["BtnSearchCustomWinget"].IsEnabled = $true }
                $arr = @($hits | Where-Object { $_ -and $_.Id })
                if ($arr.Count -gt 0 -and $sync.Controls["LstWingetSearchResults"] -and $sync.Controls["BorderWingetSearchResults"]) {
                    $sync.Controls["LstWingetSearchResults"].ItemsSource = $arr
                    $sync.Controls["BorderWingetSearchResults"].Visibility = [System.Windows.Visibility]::Visible
                } else {
                    if ($sync.Controls["BorderWingetSearchResults"]) { $sync.Controls["BorderWingetSearchResults"].Visibility = [System.Windows.Visibility]::Collapsed }
                    if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgWingetSearchEmpty" -FormatArgs @($q) }
                }
            }
        })
    }
    if ($sync.Controls["BtnCloseWingetSearch"]) {
        $sync.Controls["BtnCloseWingetSearch"].Add_Click({
            if ($sync.Controls["BorderWingetSearchResults"]) { $sync.Controls["BorderWingetSearchResults"].Visibility = [System.Windows.Visibility]::Collapsed }
        })
    }
    if ($sync.Controls["LstWingetSearchResults"]) {
        $sync.Controls["LstWingetSearchResults"].AddHandler(
            [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
            [System.Windows.RoutedEventHandler]{
                param($sender, $e)
                $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
                if ($btn -and $btn.Tag) {
                    $picked = Add-WinForgeCustomAppItem -WingetId ([string]$btn.Tag)
                    if ($picked) {
                        if ($sync.Controls["TxtCustomWingetId"]) { $sync.Controls["TxtCustomWingetId"].Text = "" }
                        if ($sync.Controls["BorderWingetSearchResults"]) { $sync.Controls["BorderWingetSearchResults"].Visibility = [System.Windows.Visibility]::Collapsed }
                        if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgCustomAppAdded" -FormatArgs @($picked.WingetId) }
                    }
                }
            }
        )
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

        $onAccordionToggled = [System.Windows.RoutedEventHandler]{
            param($sender, $e)
            if ($sync["UpdatingAppAccordions"]) { return }
            $exp = $e.OriginalSource -as [System.Windows.Controls.Expander]
            if (-not $exp) { return }
            $grp = $exp.DataContext
            if ($grp -and $grp.PSObject.Properties["GroupKey"]) {
                $expState = [bool]$exp.IsExpanded
                $grp.IsExpanded = $expState
                if (-not $sync["IsAppFilterActive"]) {
                    if (-not $sync["AppGroupManualExpanded"]) { $sync["AppGroupManualExpanded"] = @{ "__RECOMMENDED__" = $true } }
                    $sync["AppGroupManualExpanded"][[string]$grp.GroupKey] = $expState
                }
            }
            Sync-WinForgeAppsGridColumns
            Sync-WinForgeAppsToggleGroupsButton
        }.GetNewClosure()
        $lstApps.AddHandler([System.Windows.Controls.Expander]::ExpandedEvent, $onAccordionToggled)
        $lstApps.AddHandler([System.Windows.Controls.Expander]::CollapsedEvent, $onAccordionToggled)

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

    if ($sync["Controls"]["BtnAppsToggleTools"] -and $sync["Controls"]["PanelAppsAdvancedTools"]) {
        $sync["Controls"]["BtnAppsToggleTools"].Add_Click({
            $panel = $sync["Controls"]["PanelAppsAdvancedTools"]
            $isOpen = ($panel.Visibility -eq [System.Windows.Visibility]::Visible)
            $panel.Visibility = if ($isOpen) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
            $bcTools = [System.Windows.Media.BrushConverter]::new()
            $sync["Controls"]["BtnAppsToggleTools"].BorderBrush = $bcTools.ConvertFromString($(if ($isOpen) { "#2D3849" } else { "#38BDF8" }))
        })
    }
    if ($sync["Controls"]["BtnAppsToggleGroups"]) {
        $sync["Controls"]["BtnAppsToggleGroups"].Add_Click({
            $groups = if ($sync["AppCategoryGroups"]) { @($sync["AppCategoryGroups"]) } else { @() }
            if ($groups.Count -eq 0) { return }
            $allExpanded = (@($groups | Where-Object { -not $_.IsExpanded }).Count -eq 0)
            $target = (-not $allExpanded)
            $sync["UpdatingAppAccordions"] = $true
            try {
                foreach ($g in $groups) {
                    $g.IsExpanded = $target
                    if (-not $sync["IsAppFilterActive"]) {
                        if (-not $sync["AppGroupManualExpanded"]) { $sync["AppGroupManualExpanded"] = @{ "__RECOMMENDED__" = $true } }
                        $sync["AppGroupManualExpanded"][[string]$g.GroupKey] = $target
                    }
                }
                if ($sync["Controls"]["LstApps"]) {
                    foreach ($exp in (Get-WinForgeVisualDescendants -Parent $sync["Controls"]["LstApps"] -TargetType ([System.Windows.Controls.Expander]))) {
                        $exp.IsExpanded = $target
                    }
                }
            } finally {
                $sync["UpdatingAppAccordions"] = $false
            }
            Sync-WinForgeAppsGridColumns
            Sync-WinForgeAppsToggleGroupsButton
        })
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
    $sync.Controls["BtnAppsClear"].Add_Click({
        $sync.UserTouchedApps = $true
        $sync.UserOverrodeSelections = $true
        foreach ($item in $sync.AppItems) { $item.IsSelected = $false }
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppsView
    })
    $sync.Controls["BtnAppsScanInstalled"].Add_Click({ Start-WinForgeAutoAppsScan })
    $invokeSelectedWingetBatch = {
        param([string[]]$Ids, [string]$ConfirmKey, [string]$TitleKey, [scriptblock]$Worker, [string]$DoneKey)
        if (-not $Ids -or $Ids.Count -eq 0) { return }
        $msg = Get-WinForgeText -Key $ConfirmKey -FormatArgs @($Ids.Count)
        $ttl = Get-WinForgeText -Key $TitleKey
        if ([System.Windows.MessageBox]::Show($sync.Form, $msg, $ttl, [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::Yes) { return }
        $sync.CancelSetupRequested = $false
        Set-WinForgeApplyButtonsEnabled -Enabled $false
        if ($sync.Controls["BorderLogContainer"]) { $sync.Controls["BorderLogContainer"].Visibility = [System.Windows.Visibility]::Visible }
        if ($sync.Controls["BtnToggleLogs"]) { $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnHideLogs" }
        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ Ids = $Ids; FnBody = $Worker.ToString() } -ScriptBlock {
            param($Ids, $FnBody)
            return (& ([scriptblock]::Create($FnBody)) $Ids)
        } -OnComplete ({
            param($res)
            Set-WinForgeApplyButtonsEnabled -Enabled $true
            if ($sync.StatusText) {
                $okCnt = 0
                $failCnt = 0
                if ($res) {
                    if ($res.PSObject.Properties["Failed"]) { $failCnt = [int]$res.Failed }
                    if ($res.PSObject.Properties["Uninstalled"]) { $okCnt = [int]$res.Uninstalled }
                }
                if ($sync.CancelSetupRequested) {
                    $sync.StatusText.Text = Get-WinForgeText -Key "MsgBatchCancelled"
                } elseif ($failCnt -gt 0) {
                    $sync.StatusText.Text = Get-WinForgeText -Key "MsgBatchPartialWarn" -FormatArgs @($okCnt, $failCnt)
                } else {
                    $sync.StatusText.Text = Get-WinForgeText -Key $DoneKey
                }
            }
            Start-WinForgeAutoAppsScan
        }.GetNewClosure())
    }
    if ($sync.Controls["BtnAppsUninstallSelected"]) {
        $sync.Controls["BtnAppsUninstallSelected"].Add_Click({
            $targets = @($sync.AppItems | Where-Object { $_.IsSelected -and (Test-WinForgeAppInstalled $_) } | ForEach-Object { $_.WingetId })
            & $invokeSelectedWingetBatch $targets "MsgConfirmUninstallApps" "BtnUninstallSelected" { param($x) Uninstall-WinForgeAppsById -WingetIds $x } "MsgUninstallFinished"
        }.GetNewClosure())
    }
    if ($sync.Controls["BtnAppsOfflineDownload"]) {
        $sync.Controls["BtnAppsOfflineDownload"].Add_Click({
            $ids = @($sync.AppItems | Where-Object { $_.IsSelected -and $_.WingetId } | ForEach-Object { $_.WingetId })
            if ($ids.Count -eq 0) { return }
            $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
            $downloadsDir = Join-Path ([Environment]::GetFolderPath("UserProfile")) "Downloads"
            $dlRoot = Join-Path $downloadsDir "WinForge_Offline"
            $fbd.SelectedPath = if (Test-Path -LiteralPath $dlRoot) { $dlRoot } elseif (Test-Path -LiteralPath $downloadsDir) { $downloadsDir } else { [Environment]::GetFolderPath("UserProfile") }
            if ($fbd.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
            $dest = $fbd.SelectedPath
            $sync.CancelSetupRequested = $false
            Set-WinForgeApplyButtonsEnabled -Enabled $false
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ Ids = $ids; Dest = $dest } -ScriptBlock {
                param($Ids, $Dest)
                return (Save-WinForgeOfflineWingetPackages -WingetIds $Ids -DestinationDir $Dest)
            } -OnComplete {
                param($res)
                Set-WinForgeApplyButtonsEnabled -Enabled $true
                if ($sync.StatusText -and $res) {
                    $sync.StatusText.Text = Get-WinForgeText -Key "MsgOfflineBundleDone" -FormatArgs @([int]$res.Downloaded, [int]$res.Failed)
                }
            }
        })
    }
    if ($sync.Controls["BtnAppsImportPc"]) {
        $sync.Controls["BtnAppsImportPc"].Add_Click({
            if (-not (Get-Command Get-WinForgeInstalledWingetPackageObjects -ErrorAction SilentlyContinue)) { return }
            $sync.Controls["BtnAppsImportPc"].IsEnabled = $false
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
                return @(Get-WinForgeInstalledWingetPackageObjects)
            } -OnComplete {
                param($pkgs)
                if ($sync.Controls["BtnAppsImportPc"]) { $sync.Controls["BtnAppsImportPc"].IsEnabled = $true }
                $known = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($a in $sync.AppItems) {
                    if ($a.Id) { $null = $known.Add($a.Id) }
                    if ($a.WingetId) { $null = $known.Add((Resolve-WinForgeWingetTarget -RawId $a.WingetId).LookupId) }
                }
                $added = 0
                foreach ($p in @($pkgs)) {
                    if (-not $p -or -not $p.Id) { continue }
                    if (-not $known.Contains($p.Id)) {
                        $item = Add-WinForgeCustomAppItem -WingetId $p.Id -Silent
                        if ($item) {
                            if ($p.Name) { $item.Name = [string]$p.Name }
                            $item.IsInstalled = $true
                            $item.StatusKey = "StatusInstalled"
                            $item.StatusLabel = Get-WinForgeText -Key "StatusInstalled"
                            $pOk = Get-WinForgeStatusPalette "positive"
                            $item.StatusBg = $pOk.Bg; $item.StatusDot = $pOk.Dot; $item.StatusFg = $pOk.Fg
                            $null = $known.Add($p.Id)
                            $added++
                        }
                    }
                }
                Update-WinForgeAppsView
                if ($sync.StatusText) {
                    $sync.StatusText.Text = Get-WinForgeText -Key "MsgImportedPcApps" -FormatArgs @($added)
                }
            }
        })
    }
    if ($sync.Controls["BtnAppsImportWinget"]) {
        $sync.Controls["BtnAppsImportWinget"].Add_Click({
            $dlg = New-Object System.Windows.Forms.OpenFileDialog
            $dlg.Filter = "Winget JSON (*.json)|*.json"
            if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
            $ids = @(Import-WinForgeWingetJsonPackages -FilePath $dlg.FileName)
            $added = 0
            foreach ($wid in $ids) {
                if (Add-WinForgeCustomAppItem -WingetId $wid -Silent) { $added++ }
            }
            Update-WinForgeAppsView
            if ($sync.StatusText) {
                $sync.StatusText.Text = Get-WinForgeText -Key "MsgWingetJsonImported" -FormatArgs @($added)
            }
        })
    }
    if ($sync.Controls["BtnAppsExportWinget"]) {
        $sync.Controls["BtnAppsExportWinget"].Add_Click({
            $dlg = New-Object System.Windows.Forms.SaveFileDialog
            $dlg.Filter = "Winget JSON (*.json)|*.json"
            $dlg.FileName = "winget-packages.json"
            if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
            $cnt = Export-WinForgeWingetJsonPackages -FilePath $dlg.FileName
            if ($cnt -ge 0 -and $sync.StatusText) {
                $sync.StatusText.Text = Get-WinForgeText -Key "MsgWingetJsonExported" -FormatArgs @($cnt)
            }
        })
    }
}
