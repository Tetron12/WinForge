# WinForge Localization Engine - 24 Languages with Automatic OS Culture Detection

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
    } catch { <# Fall back to en-US if OS culture lookup fails #> $null = $_ }

    $aliasMap = @{
        "tr" = "tr-TR"; "en" = "en-US"; "de" = "de-DE"; "fr" = "fr-FR"; "es" = "es-ES";
        "it" = "it-IT"; "pt" = "pt-BR"; "ru" = "ru-RU"; "uk" = "uk-UA"; "pl" = "pl-PL";
        "nl" = "nl-NL"; "ja" = "ja-JP"; "ko" = "ko-KR"; "zh-Hans" = "zh-CN"; "zh-SG" = "zh-CN";
        "zh-Hant" = "zh-TW"; "zh-HK" = "zh-TW"; "zh" = "zh-CN"; "ar" = "ar-SA"; "hi" = "hi-IN";
        "id" = "id-ID"; "vi" = "vi-VN"; "th" = "th-TH"; "sv" = "sv-SE"; "cs" = "cs-CZ";
        "ro" = "ro-RO"; "el" = "el-GR"; "az" = "tr-TR"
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
        "Telemetry"                  = "Cat_Telemetry"
        "Background"                 = "Cat_Background"
        "Legacy"                     = "Cat_Legacy"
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

function Import-WinForgeCatalogI18n {
    <# Lazily loads only the requested non-English catalog overlay from disk or LazyGzipConfigs. #>
    param([string]$LocaleCode)
    if ([string]::IsNullOrWhiteSpace($LocaleCode) -or $LocaleCode -eq "en-US" -or -not ($sync -and $sync.configs)) { return $false }
    if (-not $sync.configs.catalog_i18n) { $sync.configs.catalog_i18n = [PSCustomObject]@{} }
    $existing = $sync.configs.catalog_i18n.PSObject.Properties[$LocaleCode]
    if ($existing -and $existing.Value) { return $true }

    $loaded = $null
    $gzKey = "catalog_i18n_$LocaleCode"
    if ($sync.LazyGzipConfigs -and $sync.LazyGzipConfigs.ContainsKey($gzKey) -and (Get-Command Expand-WinForgeGzipJson -ErrorAction SilentlyContinue)) {
        try {
            $loaded = Expand-WinForgeGzipJson $sync.LazyGzipConfigs[$gzKey]
            $sync.LazyGzipConfigs.Remove($gzKey)
        } catch {
            Write-WinForgeLog -Level "WARN" -Component "Locale" -Message "Failed to decompress catalog overlay '$LocaleCode': $($_.Exception.Message)"
        }
    } elseif ($sync.LazyI18nPaths -and $sync.LazyI18nPaths.ContainsKey($LocaleCode)) {
        $p = [string]$sync.LazyI18nPaths[$LocaleCode]
        if ($p -and (Test-Path -LiteralPath $p)) {
            try {
                $loaded = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            } catch {
                Write-WinForgeLog -Level "WARN" -Component "Locale" -Message "Failed to load catalog overlay '$LocaleCode': $($_.Exception.Message)"
            }
        }
    }
    if ($loaded) {
        if ($sync.configs.catalog_i18n.PSObject.Properties[$LocaleCode]) {
            $sync.configs.catalog_i18n.$LocaleCode = $loaded
        } else {
            $sync.configs.catalog_i18n | Add-Member -NotePropertyName $LocaleCode -NotePropertyValue $loaded -Force
        }
        return $true
    }
    return $false
}

function Get-WinForgeCatalogLocalizedField {
    <# Resolves localized catalog Title/Description from catalog_i18n across all 24 languages (English default fallback). #>
    param(
        [ValidateSet("App", "Tweak", "Debloat")][string]$Kind,
        [string]$Id,
        [ValidateSet("Title", "Description")][string]$Field,
        [string]$DefaultText = ""
    )
    $loc = if ($sync -and $sync.CurrentLocale) { $sync.CurrentLocale } else { "en-US" }
    if ($loc -eq "en-US" -or -not ($sync -and $sync.configs)) { return $DefaultText }

    $null = Import-WinForgeCatalogI18n -LocaleCode $loc
    $langOverlay = $null
    if ($sync.configs.catalog_i18n) {
        $lp = $sync.configs.catalog_i18n.PSObject.Properties[$loc]
        if ($lp -and $lp.Value) { $langOverlay = $lp.Value }
    }

    if ($langOverlay) {
        $bucket = switch ($Kind) {
            "App"     { $langOverlay.Apps }
            "Debloat" { $langOverlay.Debloat }
            default   { $langOverlay.Tweaks }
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
    if ($resolved -ne "en-US") { $null = Import-WinForgeCatalogI18n -LocaleCode $resolved }

    if (-not $sync.Form) { return $resolved }

    $applyUi = {
        $visited = New-Object 'System.Runtime.CompilerServices.ConditionalWeakTable[object, object]'
        $visitedMarker = New-Object object
        $queue = New-Object System.Collections.Queue
        $queue.Enqueue($sync.Form)
        while ($queue.Count -gt 0) {
            $node = $queue.Dequeue()
            if ($null -eq $node) { continue }
            $existingVal = $null
            if ($visited.TryGetValue($node, [ref]$existingVal)) { continue }
            $visited.Add($node, $visitedMarker)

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

        $rtlCultures = @("ar-SA")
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
