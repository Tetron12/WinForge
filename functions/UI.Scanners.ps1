# WinForge UI Scanners & Catalog Views - Model Builders, Filters & Concurrent Auto-Scanners

function Build-WinForgeCategoryFilterList {
    param([System.Collections.Generic.HashSet[string]]$RawCategories)
    $list = @([PSCustomObject]@{ RawKey = "__ALL__"; Display = (Get-WinForgeText -Key "LblAllCategories") })
    foreach ($c in ($RawCategories | Sort-Object)) {
        $list += [PSCustomObject]@{ RawKey = $c; Display = (Get-WinForgeCategoryText -RawCategory $c) }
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

    $appItems = @()
    $appCats = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($a in $sync.configs.applications) {
        $null = $appCats.Add($a.Category)
        $appItems += [PSCustomObject]@{
            Id              = $a.Id
            Name            = $a.Name
            Category        = $a.Category
            CategoryDisplay = Get-WinForgeCategoryText -RawCategory $a.Category
            WingetId        = $a.WingetId
            Description     = $a.Description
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

    $debItems = @()
    foreach ($d in $sync.configs.appx_debloat) {
        $sKey = if ($d.Recommendation -eq "caution") { "StatusCaution" } else { "StatusSafe" }
        $pal = if ($d.Recommendation -eq "caution") { $palWarn } else { $palNeutral }
        $rawPreId = $null
        $descDisplay = $d.Description
        if ($d.Description -match '^Windows built-in or pre-installed package \((.+)\)\.$') {
            $rawPreId = $Matches[1]
            $descDisplay = Get-WinForgeText -Key "DescPreinstalledApp" -FormatArgs @($rawPreId)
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

    $tweakItems = @()
    $twCats = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($tw in $sync.configs.tweaks) {
        $null = $twCats.Add($tw.Category)
        $tweakItems += [PSCustomObject]@{
            Id              = $tw.Id
            Title           = $tw.Title
            Category        = $tw.Category
            CategoryDisplay = Get-WinForgeCategoryText -RawCategory $tw.Category
            Description     = $tw.Description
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
    $sync.TweakCatItems = Build-WinForgeCategoryFilterList -RawCategories $twCats
}

function Update-WinForgeSelectionCounter {
    <# Updates a header selection counter TextBlock using the localized LblSelectedCount format. #>
    param([string]$ControlName, [int]$Count)
    if ($sync.Controls[$ControlName]) {
        $sync.Controls[$ControlName].Text = Get-WinForgeText -Key "LblSelectedCount" -FormatArgs @($Count)
    }
}

function Update-WinForgeAppsView {
    if (-not $sync.AppItems) { return }
    $st = Get-WinForgeSearchFilterState -TextBoxName "TxtAppSearch" -HintName "HintAppSearch" -ComboName "CmbAppCategory"
    $q = $st.Search; $ck = $st.CategoryKey
    $hideInst = [bool]($sync.Controls["ChkAppsHideInstalled"] -and $sync.Controls["ChkAppsHideInstalled"].IsChecked)

    $filtered = @($sync.AppItems | Where-Object {
        (-not $hideInst -or $_.StatusKey -ne "StatusInstalled") -and
        ($ck -eq "__ALL__" -or $_.Category -eq $ck) -and
        ([string]::IsNullOrWhiteSpace($q) -or $_.Name -like "*$q*" -or $_.WingetId -like "*$q*" -or $_.Description -like "*$q*")
    })
    $sync.Controls["LstApps"].ItemsSource = $filtered
    Update-WinForgeAppSelectionCount
}

function Update-WinForgeAppSelectionCount {
    if (-not $sync.AppItems) { return }
    $count = @($sync.AppItems | Where-Object { $_.IsSelected }).Count
    Update-WinForgeSelectionCounter -ControlName "TxtAppSelectionCount" -Count $count
}

function Update-WinForgeDebloatSelectionCount {
    if (-not $sync.DebloatItems) { return }
    $odExtra = if ($sync.Controls["ChkQueueOneDrive"] -and $sync.Controls["ChkQueueOneDrive"].IsChecked) { 1 } else { 0 }
    $count = @($sync.DebloatItems | Where-Object { $_.IsSelected }).Count + $odExtra
    Update-WinForgeSelectionCounter -ControlName "TxtDebloatSelectionCount" -Count $count
}

function Update-WinForgeTweakSelectionCount {
    if (-not $sync.TweakItems) { return }
    $count = @($sync.TweakItems | Where-Object { $_.IsSelected }).Count
    Update-WinForgeSelectionCounter -ControlName "TxtTweakSelectionCount" -Count $count
}

function Sync-WinForgeOneDriveBadge {
    if (-not ($sync.Controls["BadgeOneDriveState"] -and $sync.Controls["TxtOneDriveState"])) { return }
    $hasOd = [bool]$sync.OneDrivePresent
    $key = if ($hasOd) { "StatusInstalled" } else { "StatusAbsent" }
    $pal = if ($hasOd) { Get-WinForgeStatusPalette "info" } else { Get-WinForgeStatusPalette "neutral" }
    $bc = [System.Windows.Media.BrushConverter]::new()
    $sync.Controls["BadgeOneDriveState"].Background = $bc.ConvertFromString($pal.Bg)
    $sync.Controls["TxtOneDriveState"].Foreground = $bc.ConvertFromString($pal.Fg)
    $sync.Controls["TxtOneDriveState"].Text = Get-WinForgeText -Key $key
}

function Update-WinForgeDebloatView {
    if (-not $sync.DebloatItems) { return }
    $q = (Get-WinForgeSearchFilterState -TextBoxName "TxtDebloatSearch" -HintName "HintDebloatSearch").Search
    $instOnly = [bool]($sync.Controls["ChkDebloatInstalledOnly"] -and $sync.Controls["ChkDebloatInstalledOnly"].IsChecked)

    $filtered = @($sync.DebloatItems | Where-Object {
        (-not $instOnly -or $_.StatusKey -eq "StatusInstalled") -and
        ([string]::IsNullOrWhiteSpace($q) -or $_.Name -like "*$q*" -or $_.PackageId -like "*$q*" -or $_.Category -like "*$q*" -or $_.CategoryDisplay -like "*$q*" -or $_.DescriptionDisplay -like "*$q*")
    })
    $sync.Controls["LstDebloat"].ItemsSource = $filtered
    Update-WinForgeDebloatSelectionCount
}

function Update-WinForgeTweaksView {
    if (-not $sync.TweakItems) { return }
    $st = Get-WinForgeSearchFilterState -TextBoxName "TxtTweakSearch" -HintName "HintTweakSearch" -ComboName "CmbTweakCategory"
    $q = $st.Search; $ck = $st.CategoryKey

    $filtered = @($sync.TweakItems | Where-Object {
        ($ck -eq "__ALL__" -or $_.Category -eq $ck) -and
        ([string]::IsNullOrWhiteSpace($q) -or $_.Title -like "*$q*" -or $_.Description -like "*$q*")
    })
    $sync.Controls["LstTweaks"].ItemsSource = $filtered
    Update-WinForgeTweakSelectionCount
}

function Start-WinForgeAutoAppsScan {
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
        $wSet = Get-WinForgeInstalledWingetIds
        $extra = @{}
        try {
            $dxVer = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\DirectX" -ErrorAction SilentlyContinue).Version
            if ($dxVer) { $extra["directx"] = $true }
            foreach ($archPath in @(
                @{ Ids = @("vc2015_64", "vcredist14");     Paths = @("HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64") },
                @{ Ids = @("vc2015_32", "vcredist14_x86"); Paths = @("HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x86", "HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x86") }
            )) {
                foreach ($p in $archPath.Paths) {
                    $vc = Get-ItemProperty $p -ErrorAction SilentlyContinue
                    if ($vc -and $vc.Installed -eq 1) {
                        foreach ($k in $archPath.Ids) { $extra[$k] = $true }
                        break
                    }
                }
            }
            $dnBase = Join-Path $env:ProgramFiles "dotnet\shared\Microsoft.WindowsDesktop.App"
            if (Test-Path -LiteralPath $dnBase) {
                $dnDirs = Get-ChildItem -LiteralPath $dnBase -Directory -ErrorAction SilentlyContinue
                if ($dnDirs | Where-Object { $_.Name -match '^8\.' }) { $extra["dotnet8"] = $true }
                if ($dnDirs | Where-Object { $_.Name -match '^9\.' }) { $extra["dotnet9"] = $true }
            }
        } catch { }
        return @{ WingetSet = $wSet; ExtraInstalled = $extra }
    } -OnComplete {
        param($res)
        $installedSet = $res.WingetSet
        $extraMap = if ($res.ExtraInstalled) { $res.ExtraInstalled } else { @{} }
        $pOk = Get-WinForgeStatusPalette "positive"
        $pNeu = Get-WinForgeStatusPalette "neutral"
        $pWarn = Get-WinForgeStatusPalette "warn"

        foreach ($item in $sync.AppItems) {
            $lookup = (Resolve-WinForgeWingetTarget -RawId $item.WingetId).LookupId
            $isInst = ($lookup -and $installedSet.Contains($lookup)) -or [bool]$extraMap[$item.Id]
            if ($isInst) {
                $item.StatusKey = "StatusInstalled"
                $item.StatusLabel = Get-WinForgeText -Key "StatusInstalled"
                $item.StatusBg = $pOk.Bg; $item.StatusDot = $pOk.Dot; $item.StatusFg = $pOk.Fg
            } else {
                $item.StatusKey = "StatusAvailable"
                $item.StatusLabel = Get-WinForgeText -Key "StatusAvailable"
                $item.StatusBg = $pNeu.Bg; $item.StatusDot = $pNeu.Dot; $item.StatusFg = $pNeu.Fg
            }
        }
        Update-WinForgeAppsView

        if ($sync.RuntimeItems) {
            foreach ($r in $sync.RuntimeItems) {
                $lookupRt = (Resolve-WinForgeWingetTarget -RawId $r.WingetId).LookupId
                $isRtInst = ($lookupRt -and $installedSet.Contains($lookupRt)) -or [bool]$extraMap[$r.Id]
                if ($isRtInst) {
                    $r.StatusKey = "StatusInstalled"
                    $r.StatusLabel = Get-WinForgeText -Key "StatusInstalled"
                    $r.StatusBg = $pOk.Bg; $r.StatusDot = $pOk.Dot; $r.StatusFg = $pOk.Fg
                } else {
                    $r.StatusKey = "StatusRecommended"
                    $r.StatusLabel = Get-WinForgeText -Key "StatusRecommended"
                    $r.StatusBg = $pWarn.Bg; $r.StatusDot = $pWarn.Dot; $r.StatusFg = $pWarn.Fg
                }
            }
            if ($sync.Controls["LstRuntimes"]) { $sync.Controls["LstRuntimes"].Items.Refresh() }
        }
        if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Auto-detected $($installedSet.Count) installed Winget packages."
    }
}

function Start-WinForgeAutoDebloatScan {
    param([switch]$SmartSelect)
    $doSmart = [bool]$SmartSelect
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ DoSmart = $doSmart } -ScriptBlock {
        param([bool]$DoSmart)
        return @{ Set = (Get-WinForgeInstalledAppxSet); HasOneDrive = (Test-WinForgeOneDrivePresent); Smart = $DoSmart }
    } -OnComplete {
        param($res)
        $set = $res.Set
        $sync.InstalledAppxSet = $set
        $sync.OneDrivePresent = [bool]$res.HasOneDrive
        Sync-WinForgeOneDriveBadge
        $doS = $res.Smart
        $pInfo = Get-WinForgeStatusPalette "info"
        $pW = Get-WinForgeStatusPalette "warn"
        $pNeu = Get-WinForgeStatusPalette "neutral"
        $presentCount = 0
        foreach ($d in $sync.DebloatItems) {
            $isPresent = $set.Contains($d.PackageId)
            if ($isPresent) {
                $presentCount++
                $d.StatusKey = "StatusInstalled"
                $d.StatusLabel = Get-WinForgeText -Key "StatusInstalled"
                $pal = if ($d.Recommendation -eq "caution") { $pW } else { $pInfo }
                $d.StatusBg = $pal.Bg; $d.StatusDot = $pal.Dot; $d.StatusFg = $pal.Fg
            } else {
                $d.StatusKey = "StatusAbsent"
                $d.StatusLabel = Get-WinForgeText -Key "StatusAbsent"
                $d.StatusBg = $pNeu.Bg; $d.StatusDot = $pNeu.Dot; $d.StatusFg = $pNeu.Fg
            }
            if ($doS -and (-not $sync.UserOverrodeSelections)) {
                $d.IsSelected = ($isPresent -and $d.SelectedByDefault)
            } elseif (-not $isPresent) {
                $d.IsSelected = $false
            }
        }
        Update-WinForgeDebloatView
        if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Auto-scanned Appx packages ($presentCount catalog matches present)."
    }
}

function Start-WinForgeAutoTweaksScan {
    param([switch]$SmartSelect)
    $doSmart = [bool]$SmartSelect
    $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ DoSmart = $doSmart } -ScriptBlock {
        param([bool]$DoSmart)
        $map = @{}
        foreach ($tw in $sync.configs.tweaks) { $map[$tw.Id] = Test-WinForgeTweakState -Tweak $tw }
        return @{ Map = $map; Smart = $DoSmart }
    } -OnComplete {
        param($res)
        $stateMap = $res.Map
        $doS = $res.Smart
        $pOk = Get-WinForgeStatusPalette "positive"
        $pNeu = Get-WinForgeStatusPalette "neutral"
        $appliedCount = 0
        foreach ($t in $sync.TweakItems) {
            $st = $stateMap[$t.Id]
            $isApp = ($st -eq "Applied")
            if ($isApp) { $appliedCount++ }
            $sk = if ($isApp) { "StatusApplied" } else { "StatusDefault" }
            $pal = if ($isApp) { $pOk } else { $pNeu }
            $t.StateKey = $sk
            $t.StateLabel = Get-WinForgeText -Key $sk
            $t.StateBg = $pal.Bg; $t.StateDot = $pal.Dot; $t.StateFg = $pal.Fg
        }
        if ($doS -and (-not $sync.UserOverrodeSelections) -and $sync.SelectedHomeProfile) {
            Apply-WinForgePresetSelections -ProfileKey $sync.SelectedHomeProfile -InitialSync
        } else {
            if ($doS) {
                foreach ($t in $sync.TweakItems) {
                    if ($t.StateKey -eq "StatusApplied") { $t.IsSelected = $false }
                }
            }
            Update-WinForgeTweaksView
            Sync-WinForgeDriverGuardCheckbox
        }
        if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        Write-WinForgeLog -Level "OK" -Component "Tweaks" -Message "Auto-scanned $($sync.TweakItems.Count) registry tweaks ($appliedCount already applied)."
    }
}

function Refresh-WinForgeGpuCards {
    param([switch]$CheckWindowsUpdate)

    $jobName = Get-WinForgeText -Key "StatusWorking"
    $null = Start-WinForgeJob -JobName $jobName -Parameters @{ DoWU = [bool]$CheckWindowsUpdate } -ScriptBlock {
        param([bool]$DoWU)
        Get-WinForgeGpuDiagnostics -CheckWindowsUpdate:$DoWU
    } -OnComplete {
        param($gpus)
        $sync.LastGpuList = @($gpus)
        Build-WinForgeLocalizedGpuCards
    }
}
