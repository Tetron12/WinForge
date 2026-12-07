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
        $catDisp = Get-WinForgeCategoryText -RawCategory $a.Category
        $appItems += [PSCustomObject]@{
            Id                     = $a.Id
            Name                   = $a.Name
            Category               = $a.Category
            CategoryDisplay        = $catDisp
            WingetId               = $a.WingetId
            Description            = $descLoc
            RawDescription         = $a.Description
            CardTooltip            = "$($a.Name) · $($a.WingetId)`n$catDisp`n`n$descLoc"
            IconImage              = $vis.ImageBytes
            IconImageVisibility    = if ($hasImg) { "Visible" } else { "Collapsed" }
            IconFallbackVisibility = if ($hasImg) { "Collapsed" } else { "Visible" }
            IconGlyph              = $vis.Glyph
            IconBg                 = $vis.Bg
            IconBorder             = $vis.Border
            IconFg                 = $vis.Fg
            IsInstalled            = $false
            HasUpdate              = $false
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

function Test-WinForgeAppInstalled {
    <# Checks whether an app model represents an installed or upgradable package on the system. #>
    param([Parameter(Mandatory = $true)]$Item)
    return ([bool]$Item.IsInstalled -or $Item.StatusKey -eq "StatusInstalled" -or $Item.StatusKey -eq "StatusUpgradable")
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

    if (-not $sync.AppItems) { $sync.AppItems = @() }
    $existing = $sync.AppItems | Where-Object { $_.Id -ieq $trimmed -or $_.WingetId -ieq $trimmed } | Select-Object -First 1
    if ($existing) {
        $existing.IsSelected = $true
        if (-not $Silent) { Update-WinForgeAppsView }
        return $existing
    }

    $palNeutral = Get-WinForgeStatusPalette "neutral"
    $palOk = Get-WinForgeStatusPalette "positive"
    $palWarn = Get-WinForgeStatusPalette "warn"
    $vis = Get-WinForgeAppVisual -AppId $trimmed -Category "Utilities"
    $lookup = (Resolve-WinForgeWingetTarget -RawId $trimmed).LookupId
    $hasUp = ($sync.UpgradableWingetSet -and $lookup -and $sync.UpgradableWingetSet.Contains($lookup))
    $isInst = $hasUp -or ($sync.InstalledWingetSet -and $lookup -and $sync.InstalledWingetSet.Contains($lookup))
    $sKey = if ($hasUp) { "StatusUpgradable" } elseif ($isInst) { "StatusInstalled" } else { "StatusAvailable" }
    $sPal = if ($hasUp) { $palWarn } elseif ($isInst) { $palOk } else { $palNeutral }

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
        CustomWingetDescId     = $trimmed
        CardTooltip            = "$trimmed · $trimmed`n$catCustomDisp`n`n$descCustom"
        IconImage              = $null
        IconImageVisibility    = "Collapsed"
        IconFallbackVisibility = "Visible"
        IconGlyph              = $vis.Glyph
        IconBg                 = $vis.Bg
        IconBorder             = $vis.Border
        IconFg                 = $vis.Fg
        IsInstalled            = [bool]$isInst
        HasUpdate              = [bool]$hasUp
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
    if (-not $sync.AppItems -or -not $sync.Controls) { return }
    $count = @($sync.AppItems | Where-Object { $_.IsSelected }).Count
    Update-WinForgeSelectionCounter -ControlName "TxtAppSelectionCount" -Count $count
    if ($sync.Controls["BtnAppsUpgradeSelected"]) {
        $upSelCount = @($sync.AppItems | Where-Object { $_.IsSelected -and $_.HasUpdate }).Count
        $baseLbl = Get-WinForgeText -Key "BtnUpgradeSelected"
        $sync.Controls["BtnAppsUpgradeSelected"].Content = if ($upSelCount -gt 0) { "$baseLbl ($upSelCount)" } else { $baseLbl }
        if (-not $sync.IsApplyingSetup) {
            $sync.Controls["BtnAppsUpgradeSelected"].IsEnabled = ($upSelCount -gt 0)
        }
    }
    if ($sync.Controls["BtnAppsUninstallSelected"]) {
        $instSelCount = @($sync.AppItems | Where-Object { $_.IsSelected -and (Test-WinForgeAppInstalled $_) }).Count
        $baseUnLbl = Get-WinForgeText -Key "BtnUninstallSelected"
        $sync.Controls["BtnAppsUninstallSelected"].Content = if ($instSelCount -gt 0) { "$baseUnLbl ($instSelCount)" } else { $baseUnLbl }
        if (-not $sync.IsApplyingSetup) {
            $sync.Controls["BtnAppsUninstallSelected"].IsEnabled = ($instSelCount -gt 0)
        }
    }
}

function Update-WinForgeAppsView {
    if (-not $sync.AppItems) { return }
    if (-not ($sync.Controls -and $sync.Controls["LstApps"])) { return }
    $st = Get-WinForgeSearchFilterState -TextBoxName "TxtAppSearch" -HintName "HintAppSearch" -ComboName "CmbAppCategory"
    $q = $st.Search
    $ck = $st.CategoryKey
    $hideInst = [bool]($sync.Controls["ChkAppsHideInstalled"] -and $sync.Controls["ChkAppsHideInstalled"].IsChecked)
    $instOnly = [bool]($sync.Controls["ChkAppsInstalledOnly"] -and $sync.Controls["ChkAppsInstalledOnly"].IsChecked)
    $selOnly  = [bool]($sync.Controls["ChkAppsSelectedOnly"] -and $sync.Controls["ChkAppsSelectedOnly"].IsChecked)
    $upOnly   = [bool]($sync.Controls["ChkAppsUpgradableOnly"] -and $sync.Controls["ChkAppsUpgradableOnly"].IsChecked)

    $filtered = @($sync.AppItems | Where-Object {
        $isInst = Test-WinForgeAppInstalled $_
        (-not $hideInst -or (-not $isInst)) -and
        (-not $instOnly -or $isInst) -and
        (-not $selOnly -or $_.IsSelected) -and
        (-not $upOnly -or $_.HasUpdate) -and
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
            if ($sync.Controls["ChkAppsInstalledOnly"]) { $sync.Controls["ChkAppsInstalledOnly"].IsChecked = $false }
            if ($sync.Controls["ChkAppsSelectedOnly"]) { $sync.Controls["ChkAppsSelectedOnly"].IsChecked = $false }
            if ($sync.Controls["ChkAppsUpgradableOnly"]) { $sync.Controls["ChkAppsUpgradableOnly"].IsChecked = $false }
            Update-WinForgeAppsView
        })
    }
    $sync.Controls["CmbAppCategory"].Add_SelectionChanged({ Update-WinForgeAppsView })

    foreach ($chkName in @("ChkAppsSelectedOnly", "ChkAppsUpgradableOnly")) {
        Register-WinForgeCheckBoxChanged -ControlName $chkName -Handler { Update-WinForgeAppsView }
    }
    Register-WinForgeCheckBoxChanged -ControlName "ChkAppsHideInstalled" -Handler {
        if (-not $sync.UpdatingAppFilters -and $sync.Controls["ChkAppsHideInstalled"].IsChecked -and $sync.Controls["ChkAppsInstalledOnly"] -and $sync.Controls["ChkAppsInstalledOnly"].IsChecked) {
            $sync.UpdatingAppFilters = $true
            try { $sync.Controls["ChkAppsInstalledOnly"].IsChecked = $false } finally { $sync.UpdatingAppFilters = $false }
        }
        Update-WinForgeAppsView
    }
    Register-WinForgeCheckBoxChanged -ControlName "ChkAppsInstalledOnly" -Handler {
        if (-not $sync.UpdatingAppFilters -and $sync.Controls["ChkAppsInstalledOnly"].IsChecked -and $sync.Controls["ChkAppsHideInstalled"] -and $sync.Controls["ChkAppsHideInstalled"].IsChecked) {
            $sync.UpdatingAppFilters = $true
            try { $sync.Controls["ChkAppsHideInstalled"].IsChecked = $false } finally { $sync.UpdatingAppFilters = $false }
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
            $upOnly = [bool]($sync.Controls["ChkAppsUpgradableOnly"] -and $sync.Controls["ChkAppsUpgradableOnly"].IsChecked)
            if ($visible) {
                foreach ($item in $visible) {
                    if ($upOnly -and $item.HasUpdate) { $item.IsSelected = $true }
                    elseif (-not (Test-WinForgeAppInstalled $item)) { $item.IsSelected = $true }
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
                    if ($res.PSObject.Properties["Upgraded"]) { $okCnt = [int]$res.Upgraded }
                    elseif ($res.PSObject.Properties["Uninstalled"]) { $okCnt = [int]$res.Uninstalled }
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
    if ($sync.Controls["BtnAppsUpgradeSelected"]) {
        $sync.Controls["BtnAppsUpgradeSelected"].Add_Click({
            $targets = @($sync.AppItems | Where-Object { $_.IsSelected -and $_.HasUpdate } | ForEach-Object { $_.WingetId })
            & $invokeSelectedWingetBatch $targets "MsgConfirmUpgradeSelected" "BtnUpgradeSelected" { param($x) Update-WinForgeAppsById -WingetIds $x } "MsgUpgradeFinished"
        }.GetNewClosure())
    }
    if ($sync.Controls["BtnAppsUninstallSelected"]) {
        $sync.Controls["BtnAppsUninstallSelected"].Add_Click({
            $targets = @($sync.AppItems | Where-Object { $_.IsSelected -and (Test-WinForgeAppInstalled $_) } | ForEach-Object { $_.WingetId })
            & $invokeSelectedWingetBatch $targets "MsgConfirmUninstallApps" "BtnUninstallSelected" { param($x) Uninstall-WinForgeAppsById -WingetIds $x } "MsgUninstallFinished"
        }.GetNewClosure())
    }
    if ($sync.Controls["BtnAppsUpgradeAll"]) {
        $sync.Controls["BtnAppsUpgradeAll"].Add_Click({
            $msg = Get-WinForgeText -Key "MsgConfirmUpgradeAll"
            $ttl = Get-WinForgeText -Key "BtnUpgradeApps"
            $ans = [System.Windows.MessageBox]::Show($sync.Form, $msg, $ttl, [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
            if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }
            $sync.CancelSetupRequested = $false
            Set-WinForgeApplyButtonsEnabled -Enabled $false
            if ($sync.Controls["BorderLogContainer"]) { $sync.Controls["BorderLogContainer"].Visibility = [System.Windows.Visibility]::Visible }
            if ($sync.Controls["BtnToggleLogs"]) { $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnHideLogs" }
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
                return (Update-WinForgeInstalledApps)
            } -OnComplete {
                param($code)
                Set-WinForgeApplyButtonsEnabled -Enabled $true
                if ($sync.StatusText) {
                    $sync.StatusText.Text = Get-WinForgeText -Key $(if (Test-WinForgeWingetSuccessCode -ExitCode ([int]$code)) { "MsgUpgradeFinished" } else { "StatusReady" })
                }
                Start-WinForgeAutoAppsScan
            }
        })
    }
}
