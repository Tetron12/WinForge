# WinForge Localization Engine - 50 Languages with Automatic OS Culture Detection

function Get-WinForgeAvailableLocales {
    $list = @()
    if (-not $sync.configs.locales) { return $list }
    foreach ($prop in $sync.configs.locales.PSObject.Properties) {
        $meta = $prop.Value._meta
        $list += [PSCustomObject]@{
            Code        = $prop.Name
            NativeName  = if ($meta.NativeName) { $meta.NativeName } else { $prop.Name }
            EnglishName = if ($meta.EnglishName) { $meta.EnglishName } else { $prop.Name }
            Display     = if ($meta.NativeName) { $meta.NativeName } else { $prop.Name }
        }
    }
    return ($list | Sort-Object EnglishName)
}

function Resolve-WinForgeLocale {
    param([string]$RequestedLocale = "")

    $available = @()
    if ($sync.configs.locales) {
        $available = @($sync.configs.locales.PSObject.Properties.Name)
    }
    if ($available.Count -eq 0) { return "en-US" }

    $candidates = @()
    if (-not [string]::IsNullOrWhiteSpace($RequestedLocale)) {
        $candidates += $RequestedLocale.Trim()
    }

    try {
        $uiCulture = [System.Globalization.CultureInfo]::CurrentUICulture
        if ($uiCulture) {
            $candidates += $uiCulture.Name
            if ($uiCulture.Parent -and $uiCulture.Parent.Name) {
                $candidates += $uiCulture.Parent.Name
            }
            $candidates += $uiCulture.TwoLetterISOLanguageName
        }
        $sysCulture = [System.Globalization.CultureInfo]::InstalledUICulture
        if ($sysCulture) {
            $candidates += $sysCulture.Name
            $candidates += $sysCulture.TwoLetterISOLanguageName
        }
    } catch { }

    $aliasMap = @{
        "tr" = "tr-TR"; "en" = "en-US"; "de" = "de-DE"; "fr" = "fr-FR"; "es" = "es-ES";
        "it" = "it-IT"; "pt" = "pt-BR"; "ru" = "ru-RU"; "uk" = "uk-UA"; "pl" = "pl-PL";
        "nl" = "nl-NL"; "ja" = "ja-JP"; "ko" = "ko-KR"; "zh-Hans" = "zh-CN"; "zh-SG" = "zh-CN";
        "zh-Hant" = "zh-TW"; "zh-HK" = "zh-TW"; "zh" = "zh-CN"; "ar" = "ar-SA"; "hi" = "hi-IN";
        "id" = "id-ID"; "vi" = "vi-VN"; "th" = "th-TH"; "sv" = "sv-SE"; "nb" = "nb-NO";
        "nn" = "nb-NO"; "no" = "nb-NO"; "da" = "da-DK"; "fi" = "fi-FI"; "cs" = "cs-CZ";
        "sk" = "sk-SK"; "hu" = "hu-HU"; "ro" = "ro-RO"; "bg" = "bg-BG"; "el" = "el-GR";
        "he" = "he-IL"; "iw" = "he-IL"; "fa" = "fa-IR"; "ms" = "ms-MY"; "tl" = "tl-PH";
        "fil" = "tl-PH"; "bn" = "bn-BD"; "ur" = "ur-PK"; "az" = "az-Latn-AZ"; "kk" = "kk-KZ";
        "uz" = "uz-Latn-UZ"; "sr" = "sr-Latn-RS"; "hr" = "hr-HR"; "sl" = "sl-SI"; "lt" = "lt-LT";
        "lv" = "lv-LV"; "et" = "et-EE"; "ca" = "ca-ES"; "eu" = "eu-ES"; "gl" = "gl-ES"; "af" = "af-ZA"
    }

    foreach ($cand in $candidates) {
        if ([string]::IsNullOrWhiteSpace($cand)) { continue }
        $exact = $available | Where-Object { $_ -ieq $cand } | Select-Object -First 1
        if ($exact) { return $exact }

        if ($aliasMap.ContainsKey($cand)) {
            $mapped = $aliasMap[$cand]
            if ($available -contains $mapped) { return $mapped }
        }
        $prefix = ($cand -split '-')[0]
        if ($aliasMap.ContainsKey($prefix)) {
            $mapped2 = $aliasMap[$prefix]
            if ($available -contains $mapped2) { return $mapped2 }
        }
        $starts = $available | Where-Object { $_ -like "$prefix-*" } | Select-Object -First 1
        if ($starts) { return $starts }
    }

    return "en-US"
}

function Get-WinForgeText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Key,
        [string]$LocaleCode = "",
        [object[]]$FormatArgs = @()
    )

    $code = if ($LocaleCode) { $LocaleCode } elseif ($sync.CurrentLocale) { $sync.CurrentLocale } else { "en-US" }
    $locales = $sync.configs.locales
    if (-not $locales) { return $Key }

    $val = ""
    $pack = $locales.PSObject.Properties[$code].Value
    if ($pack -and $pack.PSObject.Properties[$Key]) {
        $val = [string]$pack.PSObject.Properties[$Key].Value
    }
    if ([string]::IsNullOrWhiteSpace($val)) {
        $fallback = $locales.PSObject.Properties["en-US"].Value
        if ($fallback -and $fallback.PSObject.Properties[$Key]) {
            $val = [string]$fallback.PSObject.Properties[$Key].Value
        } else {
            $val = $Key
        }
    }

    if ($null -ne $FormatArgs -and $FormatArgs.Count -gt 0) {
        try { return ($val -f $FormatArgs) } catch { return $val }
    }
    return $val
}

function Get-WinForgeCategoryText {
    param(
        [string]$RawCategory,
        [string]$LocaleCode
    )

    if ([string]::IsNullOrWhiteSpace($RawCategory)) { return $RawCategory }

    $catMap = @{
        "Ads"                        = "Cat_Ads"
        "AI"                         = "Cat_AI"
        "Appearance"                 = "Cat_Appearance"
        "Edge"                       = "Cat_Edge"
        "Explorer"                   = "Cat_Explorer"
        "Gaming"                     = "Cat_Gaming"
        "Performance"                = "Cat_Performance"
        "Privacy"                    = "Cat_Privacy"
        "System"                     = "Cat_System"
        "Taskbar"                    = "Cat_Taskbar"
        "Updates"                    = "Cat_Updates"
        "Built-in & Sponsored Apps"  = "Cat_BuiltInSponsored"
        "Microsoft Apps"             = "Cat_MicrosoftApps"
        "Bing & Web Services"        = "Cat_BingWeb"
        "Xbox & Gaming"              = "Cat_XboxGaming"
        "Utilities & Productivity"   = "Cat_UtilitiesProd"
        "AI & Assistants"            = "Cat_AI_Assistants"
        "Browsers"                   = "Cat_Browsers"
        "Utilities"                  = "Cat_Utilities"
        "Development"                = "Cat_Development"
        "Document"                   = "Cat_Document"
        "Multimedia Tools"           = "Cat_MultimediaTools"
        "Games"                      = "Cat_Games"
        "Communications"             = "Cat_Communications"
        "Pro Tools"                  = "Cat_ProTools"
        "Microsoft Tools"            = "Cat_MicrosoftTools"
        "Developer Tools"            = "Cat_DeveloperTools"
        "Microsoft Ecosystem"        = "Cat_MicrosoftEcosystem"
        "Selfhosted Tools"           = "Cat_SelfhostedTools"
        "Security"                   = "Cat_Security"
    }

    if ($catMap.ContainsKey($RawCategory)) {
        $locKey = $catMap[$RawCategory]
        $resolved = Get-WinForgeText -Key $locKey -LocaleCode $LocaleCode
        if ($resolved -and $resolved -ne $locKey) {
            return $resolved
        }
    }
    return $RawCategory
}

function Get-WinForgeCatalogLocalizedField {
    <# Resolves localized catalog Title/Description (Turkish catalog_tr overlay when active, otherwise English default). #>
    param(
        [ValidateSet("App", "Tweak", "Debloat")][string]$Kind,
        [string]$Id,
        [ValidateSet("Title", "Description")][string]$Field,
        [string]$DefaultText = ""
    )
    if ($sync -and $sync.CurrentLocale -eq "tr-TR" -and $sync.configs -and $sync.configs.catalog_tr) {
        $bucket = switch ($Kind) {
            "App"     { $sync.configs.catalog_tr.Apps }
            "Debloat" { $sync.configs.catalog_tr.Debloat }
            default   { $sync.configs.catalog_tr.Tweaks }
        }
        if ($bucket) {
            $entryProp = $bucket.PSObject.Properties[$Id]
            if ($entryProp -and $entryProp.Value) {
                $valProp = $entryProp.Value.PSObject.Properties[$Field]
                if ($valProp -and (-not [string]::IsNullOrWhiteSpace([string]$valProp.Value))) {
                    return [string]$valProp.Value
                }
            }
        }
    }
    return $DefaultText
}

function Set-WinForgeLocale {
    param([Parameter(Mandatory = $true)][string]$LocaleCode)

    $resolved = Resolve-WinForgeLocale -RequestedLocale $LocaleCode
    $sync.CurrentLocale = $resolved

    if (-not $sync.Form) { return $resolved }

    $applyUi = {
        $visited = New-Object 'System.Collections.Generic.HashSet[int]'
        $queue = New-Object System.Collections.Queue
        $queue.Enqueue($sync.Form)
        while ($queue.Count -gt 0) {
            $node = $queue.Dequeue()
            if ($null -eq $node) { continue }
            $hash = [System.Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($node)
            if (-not $visited.Add($hash)) { continue }

            if ($node -is [System.Windows.FrameworkElement] -and $node.Tag -is [string]) {
                if ($node.Tag.StartsWith("loc:")) {
                    $locKey = $node.Tag.Substring(4)
                    $text = Get-WinForgeText -Key $locKey -LocaleCode $resolved
                    if ($node -is [System.Windows.Controls.ContentControl]) {
                        $node.Content = $text
                    } elseif ($node -is [System.Windows.Controls.TextBlock]) {
                        $node.Text = $text
                    }
                } elseif ($node.Tag.StartsWith("tip:")) {
                    $tipKey = $node.Tag.Substring(4)
                    $node.ToolTip = Get-WinForgeText -Key $tipKey -LocaleCode $resolved
                }
            }

            if ($node -is [System.Windows.DependencyObject]) {
                foreach ($child in [System.Windows.LogicalTreeHelper]::GetChildren($node)) {
                    if ($child -is [System.Windows.DependencyObject]) { $queue.Enqueue($child) }
                }
                if ($node -is [System.Windows.Media.Visual] -or $node -is [System.Windows.Media.Media3D.Visual3D]) {
                    $vc = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($node)
                    for ($i = 0; $i -lt $vc; $i++) {
                        $vchild = [System.Windows.Media.VisualTreeHelper]::GetChild($node, $i)
                        if ($vchild -is [System.Windows.DependencyObject]) { $queue.Enqueue($vchild) }
                    }
                }
            }
        }

        $rtlCultures = @("ar-SA", "he-IL", "fa-IR", "ur-PK")
        if ($rtlCultures -contains $resolved) {
            $sync.Form.FlowDirection = [System.Windows.FlowDirection]::RightToLeft
        } else {
            $sync.Form.FlowDirection = [System.Windows.FlowDirection]::LeftToRight
        }

        if ($sync.RefreshLocalizedLists) {
            & $sync.RefreshLocalizedLists
        }
    }

    if ($sync.Form.Dispatcher.CheckAccess()) {
        & $applyUi
    } else {
        $sync.Form.Dispatcher.Invoke([Action]$applyUi)
    }

    return $resolved
}
