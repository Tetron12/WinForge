# WinForge App Installer UI Module - Semantic App Icons, Filtering, Selection & Catalog View

function Get-WinForgeAppVisual {
    <# Maps each app ID and category to a semantic Segoe MDL2 glyph and brand-accented icon badge. #>
    param(
        [Parameter(Mandatory = $true)][string]$AppId,
        [Parameter(Mandatory = $true)][string]$Category
    )

    $palettes = @{
        "blue"   = @{ Bg = "#172536"; Border = "#284B73"; Fg = "#60A5FA" }
        "cyan"   = @{ Bg = "#142933"; Border = "#24546B"; Fg = "#4CC2FF" }
        "violet" = @{ Bg = "#221C35"; Border = "#483978"; Fg = "#A78BFA" }
        "green"  = @{ Bg = "#15291E"; Border = "#26593C"; Fg = "#4ADE80" }
        "amber"  = @{ Bg = "#2B2114"; Border = "#6E4B18"; Fg = "#FBBF24" }
        "rose"   = @{ Bg = "#2D1922"; Border = "#6E2B46"; Fg = "#FB7185" }
        "slate"  = @{ Bg = "#23232A"; Border = "#3D3D4A"; Fg = "#D4D4D8" }
    }

    $appRules = @{
        "firefox"              = @{ Code = 0xE774; Pal = "amber" }
        "brave"                = @{ Code = 0xE774; Pal = "rose" }
        "chrome"               = @{ Code = 0xE774; Pal = "amber" }
        "edge"                 = @{ Code = 0xE774; Pal = "cyan" }
        "librewolf"            = @{ Code = 0xE774; Pal = "blue" }
        "vivaldi"              = @{ Code = 0xE774; Pal = "rose" }
        "ZenBrowser"           = @{ Code = 0xE774; Pal = "violet" }
        "whatsapp"             = @{ Code = 0xE8BD; Pal = "green" }
        "thunderbird"          = @{ Code = 0xE715; Pal = "blue" }
        "zoom"                 = @{ Code = 0xE714; Pal = "blue" }
        "discord"              = @{ Code = 0xE8BD; Pal = "violet" }
        "slack"                = @{ Code = 0xE8BD; Pal = "amber" }
        "telegram"             = @{ Code = 0xE8BD; Pal = "cyan" }
        "fxsound"              = @{ Code = 0xE767; Pal = "violet" }
        "audacity"             = @{ Code = 0xE767; Pal = "blue" }
        "eartrumpet"           = @{ Code = 0xE767; Pal = "cyan" }
        "vlc"                  = @{ Code = 0xE714; Pal = "amber" }
        "obs"                  = @{ Code = 0xE714; Pal = "slate" }
        "kdenlive"             = @{ Code = 0xE714; Pal = "blue" }
        "ffmpeg"               = @{ Code = 0xE756; Pal = "green" }
        "ytdlp"                = @{ Code = 0xE896; Pal = "rose" }
        "handbrake"            = @{ Code = 0xE714; Pal = "amber" }
        "klite"                = @{ Code = 0xE714; Pal = "cyan" }
        "blender"              = @{ Code = 0xEB9F; Pal = "amber" }
        "gimp"                 = @{ Code = 0xEB9F; Pal = "violet" }
        "Paintdotnet"          = @{ Code = 0xEB9F; Pal = "blue" }
        "imageglass"           = @{ Code = 0xEB9F; Pal = "cyan" }
        "sharex"               = @{ Code = 0xEB9F; Pal = "slate" }
        "greenshot"            = @{ Code = 0xEB9F; Pal = "green" }
        "terminal"             = @{ Code = 0xE756; Pal = "slate" }
        "powershell"           = @{ Code = 0xE756; Pal = "blue" }
        "git"                  = @{ Code = 0xE943; Pal = "rose" }
        "githubcli"            = @{ Code = 0xE756; Pal = "slate" }
        "githubdesktop"        = @{ Code = 0xE943; Pal = "violet" }
        "uv"                   = @{ Code = 0xE756; Pal = "violet" }
        "dockerdesktop"        = @{ Code = 0xE968; Pal = "blue" }
        "bitwarden"            = @{ Code = 0xE72E; Pal = "blue" }
        "1password"            = @{ Code = 0xE72E; Pal = "cyan" }
        "keepassxc"            = @{ Code = 0xE72E; Pal = "green" }
        "7zip"                 = @{ Code = 0xE8B7; Pal = "slate" }
        "nanazip"              = @{ Code = 0xE8B7; Pal = "cyan" }
        "winrar"               = @{ Code = 0xE8B7; Pal = "violet" }
        "fileconverter"        = @{ Code = 0xE8B7; Pal = "amber" }
        "everything"           = @{ Code = 0xE721; Pal = "amber" }
        "flowlauncher"         = @{ Code = 0xE721; Pal = "cyan" }
        "quicklook"            = @{ Code = 0xE721; Pal = "blue" }
        "wiztree"              = @{ Code = 0xEDA2; Pal = "amber" }
        "crystaldiskinfo"      = @{ Code = 0xEDA2; Pal = "cyan" }
        "crystaldiskmark"      = @{ Code = 0xEDA2; Pal = "green" }
        "rufus"                = @{ Code = 0xEDA2; Pal = "blue" }
        "ventoy"               = @{ Code = 0xEDA2; Pal = "green" }
        "bleachbit"            = @{ Code = 0xE74D; Pal = "rose" }
        "bulkcrapuninstaller"  = @{ Code = 0xE74D; Pal = "amber" }
        "revo"                 = @{ Code = 0xE74D; Pal = "blue" }
        "nilesoftshell"        = @{ Code = 0xE90F; Pal = "violet" }
        "powertoys"            = @{ Code = 0xE90F; Pal = "cyan" }
        "obsidian"             = @{ Code = 0xE8A5; Pal = "violet" }
        "adobe"                = @{ Code = 0xE8A5; Pal = "rose" }
        "sumatra"              = @{ Code = 0xE8A5; Pal = "amber" }
        "dropbox"              = @{ Code = 0xE753; Pal = "blue" }
        "googledrive"          = @{ Code = 0xE753; Pal = "green" }
        "localsend"            = @{ Code = 0xE8BD; Pal = "green" }
        "qbittorrent"          = @{ Code = 0xE896; Pal = "blue" }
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
        "Utilities"        = @{ Code = 0xE71D; Pal = "slate" }
    }

    $spec = if ($appRules.ContainsKey($AppId)) {
        $appRules[$AppId]
    } elseif ($catDefaults.ContainsKey($Category)) {
        $catDefaults[$Category]
    } else {
        @{ Code = 0xE71D; Pal = "slate" }
    }

    $pal = $palettes[$spec.Pal]
    return [PSCustomObject]@{
        Glyph  = [string][char]$spec.Code
        Bg     = $pal.Bg
        Border = $pal.Border
        Fg     = $pal.Fg
    }
}

function Initialize-WinForgeAppsCatalog {
    <# Builds localized Step 1 application models with semantic icons and sorted category filter options. #>
    $palNeutral = Get-WinForgeStatusPalette "neutral"
    $appItems = @()
    $appCats = [System.Collections.Generic.HashSet[string]]::new()

    foreach ($a in ($sync.configs.applications | Sort-Object Category, Name)) {
        $null = $appCats.Add($a.Category)
        $vis = Get-WinForgeAppVisual -AppId $a.Id -Category $a.Category
        $appItems += [PSCustomObject]@{
            Id              = $a.Id
            Name            = $a.Name
            Category        = $a.Category
            CategoryDisplay = Get-WinForgeCategoryText -RawCategory $a.Category
            WingetId        = $a.WingetId
            Description     = $a.Description
            IconGlyph       = $vis.Glyph
            IconBg          = $vis.Bg
            IconBorder      = $vis.Border
            IconFg          = $vis.Fg
            IsSelected      = $false
            StatusKey       = "StatusAvailable"
            StatusLabel     = Get-WinForgeText -Key "StatusAvailable"
            StatusBg        = $palNeutral.Bg
            StatusDot       = $palNeutral.Dot
            StatusFg        = $palNeutral.Fg
        }
    }

    $sync.AppItems = $appItems
    $sync.AppCatItems = Build-WinForgeCategoryFilterList -RawCategories $appCats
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
    $sync.Controls["LstApps"].ItemsSource = $filtered
    Update-WinForgeAppSelectionCount
}

function Register-WinForgeAppsEvents {
    <# Wires all Step 1 App Installer filters, actions, and row selection interactions. #>
    $sync.Controls["CmbAppCategory"].ItemsSource = $sync.AppCatItems
    $sync.Controls["CmbAppCategory"].SelectedIndex = 0
    $sync.Controls["TxtAppSearch"].Add_TextChanged({ Update-WinForgeAppsView })
    $sync.Controls["CmbAppCategory"].Add_SelectionChanged({ Update-WinForgeAppsView })

    foreach ($chkName in @("ChkAppsHideInstalled", "ChkAppsSelectedOnly")) {
        if ($sync.Controls[$chkName]) {
            $sync.Controls[$chkName].Add_Click({ Update-WinForgeAppsView })
        }
    }

    $sync.Controls["LstApps"].AddHandler(
        [System.Windows.Controls.CheckBox]::ClickEvent,
        [System.Windows.RoutedEventHandler]{
            $sync.UserTouchedApps = $true
            Sync-WinForgeRuntimeSelection -FromApps
            Update-WinForgeAppSelectionCount
        }
    )
    Register-WinForgeListRowDoubleClick -ListName "LstApps" -OnChanged {
        $sync.UserTouchedApps = $true
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppSelectionCount
    }

    if ($sync.Controls["BtnAppsSelectVisible"]) {
        $sync.Controls["BtnAppsSelectVisible"].Add_Click({
            $sync.UserTouchedApps = $true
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
        foreach ($item in $sync.AppItems) { $item.IsSelected = $false }
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppsView
    })
    $sync.Controls["BtnAppsScanInstalled"].Add_Click({ Start-WinForgeAutoAppsScan })
    $sync.Controls["BtnAppsUpgradeAll"].Add_Click({
        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
            Invoke-WinForgeUpgradeAll
        } -OnComplete { Start-WinForgeAutoAppsScan }
    })
}
