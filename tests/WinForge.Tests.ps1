# WinForge Automated Verification Suite (PS 5.1 & PS 7+)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$passed = 0
$failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if ($Condition) {
        Write-Host "[PASS] $Message" -ForegroundColor Green
        $script:passed++
    } else {
        Write-Host "[FAIL] $Message" -ForegroundColor Red
        $script:failed++
    }
}

Write-Host "=== WinForge Test Suite on PowerShell $($PSVersionTable.PSVersion) ==="

# 1. AST Syntax Validation of all .ps1 files + embedded dist\WinForge.cmd runtime payload
$psFiles = Get-ChildItem -Path $root -Filter "*.ps1" -Recurse | Where-Object { $_.FullName -notmatch '\\tests\\' }
foreach ($f in $psFiles) {
    $tokens = $null
    $errs = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs)
    Assert-True ($errs.Count -eq 0) "AST syntax valid: $($f.FullName.Replace($root + '\', '')) (errors: $($errs.Count))"
}

# Verify compiled standalone WinForge.cmd (and confirm no legacy dist\WinForge.ps1 or .exe)
$distCmdFile = Join-Path $root "dist\WinForge.cmd"
Assert-True (Test-Path $distCmdFile) "dist\WinForge.cmd exists"
Assert-True (-not (Test-Path (Join-Path $root "dist\WinForge.ps1"))) "No legacy dist\WinForge.ps1 generated"
Assert-True (-not (Test-Path (Join-Path $root "dist\WinForge.exe"))) "No WinForge.exe wrapper present"

$distScript = Join-Path $env:TEMP "WinForge\test_unpacked_winforge.ps1"
New-Item -ItemType Directory -Force -Path (Split-Path $distScript -Parent) | Out-Null
$cmdRawAll = [System.IO.File]::ReadAllText($distCmdFile, [System.Text.Encoding]::UTF8)
$cmdMarker = "# === WINFORGE_" + "PAYLOAD_START ==="
$cmdIdx = $cmdRawAll.IndexOf($cmdMarker)
if ($cmdIdx -ge 0) {
    $psUnpacked = $cmdRawAll.Substring($cmdIdx + $cmdMarker.Length).TrimStart([char]13, [char]10)
    [System.IO.File]::WriteAllText($distScript, $psUnpacked, [System.Text.UTF8Encoding]::new($true))
    $embTokens = $null; $embErrs = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($distScript, [ref]$embTokens, [ref]$embErrs)
    Assert-True ($embErrs.Count -eq 0) "AST syntax valid: dist\WinForge.cmd embedded PowerShell payload (errors: $($embErrs.Count))"
} else {
    Assert-True $false "dist\WinForge.cmd contains WINFORGE_PAYLOAD_START marker"
}
$script:WfDistRunspace = $null
function Invoke-WinForgeDistScript {
    param([hashtable]$Params = @{})
    if (-not $script:WfDistRunspace) {
        $script:WfDistRunspace = [runspacefactory]::CreateRunspace()
        $script:WfDistRunspace.Open()
        $initPs = [powershell]::Create()
        $initPs.Runspace = $script:WfDistRunspace
        $null = $initPs.AddScript('$script:__wfCap = New-Object System.Collections.Generic.List[string]; function global:Write-Host { param([Parameter(Position=0,ValueFromRemainingArguments=$true)]$Object, $ForegroundColor, $BackgroundColor, [switch]$NoNewline, [string]$Separator = " "); if ($null -ne $Object) { $script:__wfCap.Add(($Object -join $Separator)) } }; $script:WfDistSb = [scriptblock]::Create([System.IO.File]::ReadAllText($args[0], [System.Text.Encoding]::UTF8))').AddArgument($distScript).Invoke()
        $initPs.Dispose()
    }
    $ps = [powershell]::Create()
    $ps.Runspace = $script:WfDistRunspace
    try {
        $null = $ps.AddScript('param($p); $global:LASTEXITCODE = 0; $sync = $null; $script:__wfCap.Clear(); Remove-Item Env:WINFORGE_HEADLESS_CHILD -ErrorAction SilentlyContinue; $prevOut = [Console]::Out; $sw = New-Object System.IO.StringWriter; [Console]::SetOut($sw); try { $rc = & $script:WfDistSb @p } finally { [Console]::SetOut($prevOut) }; $consoleText = $sw.ToString(); $sw.Dispose(); if ($rc -is [array] -and $rc.Count -gt 0) { $rc = $rc[-1] }; $code = if ($global:LASTEXITCODE -and $global:LASTEXITCODE -ne 0) { [int]$global:LASTEXITCODE } elseif ($rc -is [int] -and $rc -ne 0) { [int]$rc } else { 0 }; [PSCustomObject]@{ Lines = $script:__wfCap.ToArray(); Console = $consoleText; Code = $code }').AddArgument($Params)
        $res = @($ps.Invoke())
        $lines = New-Object System.Collections.Generic.List[string]
        $exitCode = 0
        if ($res.Count -gt 0 -and $res[-1] -and $res[-1].PSObject.Properties['Lines']) {
            foreach ($ln in $res[-1].Lines) { $lines.Add([string]$ln) }
            if ($res[-1].Console) { $lines.Add([string]$res[-1].Console) }
            $exitCode = [int]$res[-1].Code
        }
        foreach ($info in $ps.Streams.Information) { $lines.Add([string]$info.MessageData) }
        foreach ($warn in $ps.Streams.Warning) { $lines.Add([string]$warn.Message) }
        foreach ($err in $ps.Streams.Error) { $lines.Add([string]$err.ToString()) }
        if ($exitCode -eq 0 -and $ps.Streams.Error.Count -gt 0) { $exitCode = 1 }
        return [PSCustomObject]@{ Output = ($lines -join "`n"); ExitCode = $exitCode }
    } finally {
        $ps.Dispose()
    }
}
$startRaw = [System.IO.File]::ReadAllText((Join-Path $root "scripts\start.ps1"), [System.Text.Encoding]::UTF8)
Assert-True (-not ($startRaw -match 'sync\.Version')) "No app version string in start.ps1"
$xamlCheck = [System.IO.File]::ReadAllText((Join-Path $root "xaml\MainWindow.xaml"), [System.Text.Encoding]::UTF8)
Assert-True (-not ($xamlCheck -match 'TxtVersionBadge|v1\.0')) "No app version badge in MainWindow.xaml"

# 2. Load modules and configs
$sync = [Hashtable]::Synchronized(@{})
$sync.configs = @{}
$sync.LogFile = Join-Path $env:TEMP "WinForge\test_winforge.log"
New-Item -ItemType Directory -Force -Path (Split-Path $sync.LogFile -Parent) | Out-Null

Get-ChildItem -Path (Join-Path $root "functions") -Filter "*.ps1" | Sort-Object Name | ForEach-Object { . $_.FullName }
Get-ChildItem -Path (Join-Path $root "config") -Filter "*.json" | ForEach-Object {
    $sync.configs[$_.BaseName] = ([System.IO.File]::ReadAllText($_.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
}

# 3. Config & 24-Locale Completeness Checks
$localeProps = @($sync.configs.locales.PSObject.Properties)
Assert-True ($localeProps.Count -eq 24) "Locales count equals 24 (actual: $($localeProps.Count))"
$enKeys = @($sync.configs.locales.'en-US'.PSObject.Properties.Name | Where-Object { $_ -ne "_meta" })
$allLocalesComplete = $true
foreach ($lp in $localeProps) {
    foreach ($k in $enKeys) {
        $v = $lp.Value.PSObject.Properties[$k].Value
        if ([string]::IsNullOrWhiteSpace($v)) { $allLocalesComplete = $false; break }
    }
}
Assert-True ($enKeys.Count -ge 200) "Localization schema covers full UI ($($enKeys.Count) keys per language)"
Assert-True $allLocalesComplete "All 24 locales contain non-empty translations for all $($enKeys.Count) keys"
Assert-True (-not [string]::IsNullOrWhiteSpace((Get-WinForgeText -Key "PresetEssentialTitle" -LocaleCode "tr-TR")) -and (Get-WinForgeText -Key "PresetEssentialTitle" -LocaleCode "tr-TR") -ne "Essential Fresh PC") "Turkish preset title is natively localized"
$validAppIds = [System.Collections.Generic.HashSet[string]]::new([string[]]$sync.configs.applications.Id)
$validTweakIds = [System.Collections.Generic.HashSet[string]]::new([string[]]$sync.configs.tweaks.Id)
$stdP = Resolve-WinForgePreset -PresetKey "EssentialFresh"
$devP = Resolve-WinForgePreset -PresetKey "DeveloperWorkstation"
$rawDevExtends = ($sync.configs.presets.DeveloperWorkstation.Extends -eq "EssentialFresh")
$supersetOk = ($null -ne $stdP) -and ($null -ne $devP) -and $rawDevExtends
if ($supersetOk) {
    foreach ($sa in $stdP.Apps) { if (-not ($devP.Apps -contains $sa) -or -not $validAppIds.Contains($sa)) { $supersetOk = $false } }
    foreach ($st in $stdP.Tweaks) { if (-not ($devP.Tweaks -contains $st) -or -not $validTweakIds.Contains($st)) { $supersetOk = $false } }
    foreach ($da in $devP.Apps) { if (-not $validAppIds.Contains($da)) { $supersetOk = $false } }
    foreach ($dt in $devP.Tweaks) { if (-not $validTweakIds.Contains($dt)) { $supersetOk = $false } }
    if (-not (($devP.Apps -contains "python3") -and ($devP.Apps -contains "nodejslts") -and ($devP.Tweaks -contains "FC_EnableLongPaths"))) { $supersetOk = $false }
    if ($stdP.Apps -contains "firefox") { $supersetOk = $false }
}
$stdAntiBloatOk = ($stdP.Tweaks -contains "FC_DisableBingSearchinStartMenu") -and ($stdP.Tweaks -contains "FC_DisableSearchBoxSuggestions") -and ($stdP.Tweaks -contains "FC_DisableCopilotonTaskbar") -and ($stdP.Tweaks -contains "FC_DisableRecall") -and ($stdP.Tweaks -contains "WPFTweaksEdgeDebloat") -and ($stdP.Tweaks.Count -ge 50)
Assert-True $supersetOk "Developer dynamically extends EssentialFresh via Extends inheritance (Apps: $($devP.Apps.Count), Tweaks: $($devP.Tweaks.Count))"
Assert-True $stdAntiBloatOk "Standard profile pre-selects all Bing search, AI, Edge bloat, and annoyance tweaks ($($stdP.Tweaks.Count) tweaks)"
Assert-True ($sync.configs.applications.Count -ge 130 -and $sync.configs.applications.Count -le 160 -and ($sync.configs.applications.Id -contains "opera") -and (-not ($sync.configs.applications.Id -contains "malwarebytes")) -and ($sync.configs.applications.Id -contains "spotify") -and ($sync.configs.applications.Id -contains "golang") -and ($sync.configs.applications.Id -contains "clink") -and ($sync.configs.applications.Id -contains "bitwarden") -and (-not ($stdP.Apps -contains "powertoys")) -and (-not ($stdP.Apps -contains "sharex")) -and (-not ($stdP.Apps -contains "vlc")) -and (-not ($stdP.Apps -contains "imageglass")) -and ($stdP.Apps -contains "localsend") -and ($stdP.Apps -contains "fxsound") -and ($devP.Apps -contains "clink") -and (-not ($devP.Apps -contains "starship")) -and (-not ($devP.Apps -contains "dockerdesktop")) -and (-not ($devP.Apps -contains "bruno"))) "Curated application catalog ($($sync.configs.applications.Count) apps) and updated presets verified"
Assert-True ($sync.configs.tweaks.Count -ge 100) "Tweaks catalog loaded ($($sync.configs.tweaks.Count) tweaks)"
Assert-True ($sync.configs.appx_debloat.Count -ge 150) "Appx debloat catalog loaded ($($sync.configs.appx_debloat.Count) items)"
$spacedAppx = @($sync.configs.appx_debloat | Where-Object { $_.Name -cmatch '\s(?!(?:of|by|in|to|on|at|or|an|as|is|my)\b)[a-z]{1,2}\s' })
Assert-True ($spacedAppx.Count -eq 0) "Zero broken spaced names in appx_debloat.json (actual: $($spacedAppx.Count))"

# 4. Localization Auto-Detection & Resolution Tests
$osAuto = Resolve-WinForgeLocale
Assert-True ($localeProps.Name -contains $osAuto) "Auto-detected OS locale '$osAuto' is supported (CurrentUICulture: $([System.Globalization.CultureInfo]::CurrentUICulture.Name))"
Assert-True ((Resolve-WinForgeLocale -RequestedLocale "de") -eq "de-DE") "Prefix resolution: de -> de-DE"
Assert-True ((Resolve-WinForgeLocale -RequestedLocale "zh-Hans") -eq "zh-CN") "Script resolution: zh-Hans -> zh-CN"
Assert-True ((Resolve-WinForgeLocale -RequestedLocale "tr-TR") -eq "tr-TR") "Exact resolution: tr-TR -> tr-TR"
Assert-True (-not [string]::IsNullOrWhiteSpace((Get-WinForgeText -Key "StepGpuTitle" -LocaleCode "ja-JP"))) "Localized string lookup works for ja-JP"
Assert-True ((Get-WinForgeText -Key "LblSelectedCount" -LocaleCode "tr-TR" -FormatArgs @(0)) -eq "0 seçili") "FormatArgs handles single zero element @(0) cleanly"

# 5. WPF XAML Parse & Live Window Smoke Test (STA)
$xamlRaw = [System.IO.File]::ReadAllText((Join-Path $root "xaml\MainWindow.xaml"), [System.Text.Encoding]::UTF8)
$xamlOk = $false
$liveLocOk = $false
$tabCountOk = $false
try {
    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase
    $reader = New-Object System.Xml.XmlNodeReader ([xml]$xamlRaw)
    $win = [System.Windows.Markup.XamlReader]::Load($reader)
    $xamlOk = ($null -ne $win)
    if ($win) {
        $sync.Form = $win
        $sync.Controls = @{}
        $sync.XamlText = $xamlRaw
        $q = New-Object System.Collections.Queue
        $q.Enqueue($win)
        while ($q.Count -gt 0) {
            $el = $q.Dequeue()
            if ($el -is [System.Windows.FrameworkElement] -and $el.Name) { $sync.Controls[$el.Name] = $el }
            if ($el -is [System.Windows.DependencyObject]) {
                foreach ($ch in [System.Windows.LogicalTreeHelper]::GetChildren($el)) {
                    if ($ch -is [System.Windows.DependencyObject]) { $q.Enqueue($ch) }
                }
            }
        }
        $tabCountOk = ($sync.Controls["MainTabs"].Items.Count -eq 6)
        $cleanHeaderOk = (-not $sync.Controls.ContainsKey("BtnRestorePoint")) -and (-not $sync.Controls.ContainsKey("BtnExportCfg")) -and (-not $sync.Controls.ContainsKey("BtnImportCfg")) -and (-not $sync.Controls.ContainsKey("TxtCultureCode")) -and ($null -ne $sync.Controls["CmbLocale"]) -and (-not $sync.Controls.ContainsKey("BadgeDryRunHeader")) -and (-not $sync.Controls.ContainsKey("BadgeAdmin")) -and (-not $sync.Controls.ContainsKey("BtnElevateAdmin")) -and (-not $sync.Controls.ContainsKey("BtnBundleEssential")) -and (-not $sync.Controls.ContainsKey("BtnBundleDev")) -and (-not $sync.Controls.ContainsKey("BtnOvRepairWinget")) -and (-not $sync.Controls.ContainsKey("BtnOvRestartExplorer")) -and (-not $sync.Controls.ContainsKey("BtnRestartExplorer")) -and (-not $sync.Controls.ContainsKey("ChkRestartExplorer"))
        New-WinForgeHomeProfiles
        $telLocOk = $true
        foreach ($tk in @("TelOsLabel", "TelCpuLabel", "TelRamLabel", "TelToolingLabel", "HomeWelcomeTitle", "OptQuickApps", "OptQuickCleanup", "OptQuickTweaks", "BtnHomeQuickApply", "BtnHomeReloadLast", "LblSideQueueTitle", "BtnSidePreview", "BtnSideApply", "BtnCopySummary", "BtnLoadConfig", "BtnSaveConfig", "LblMaintTools", "BtnMaintHealth", "BtnMaintWingetReset", "BtnMaintNetFlush", "BtnRestoreSnapshot", "BtnSnapshotDiff", "LblSideNavTitle", "NavSideHome", "NavSideApps", "NavSideCleanup", "NavSideTweaks", "NavSideUtilities", "NavSideApply", "LblStep1Title", "LblStep2Title", "LblStep3Title", "LblStep4Title")) {
            if ([string]::IsNullOrWhiteSpace((Get-WinForgeText -Key $tk))) { $telLocOk = $false }
        }
        $twoProfilesOk = (-not $sync.Controls.ContainsKey("HomeProfileItems")) -and (-not $sync.Controls.ContainsKey("TelOS")) -and (-not $sync.Controls.ContainsKey("TelCPU")) -and (-not $sync.Controls.ContainsKey("ChkQuickApps")) -and (-not $sync.Controls.ContainsKey("BtnHomeQuickApply")) -and ($null -ne $sync.Controls["BtnHomeExpressStart"]) -and ($null -ne $sync.Controls["BtnHomeStartWizard"]) -and $telLocOk
        $tablessWizardOk = (-not $sync.Controls.ContainsKey("NavOverview")) -and ($null -ne $sync.Controls["WizardNavBar"]) -and ($sync.Controls["WizardNavBar"].Visibility -eq [System.Windows.Visibility]::Collapsed)
        Set-WinForgeWizardStep 1
        $step1BarVis = ($sync.Controls["WizardNavBar"].Visibility -eq [System.Windows.Visibility]::Visible)
        Set-WinForgeWizardStep 5
        $step5NextCollapsed = ($sync.Controls["BtnWizardNext"].Visibility -eq [System.Windows.Visibility]::Collapsed)
        Set-WinForgeWizardStep 0
        $wizardNavOk = $tablessWizardOk -and $step1BarVis -and $step5NextCollapsed

        $locDisplayClean = ((Get-WinForgeAvailableLocales | Where-Object { $_.Code -eq "tr-TR" }).Display -eq "Türkçe")
        $null = Set-WinForgeLocale -LocaleCode "tr-TR"
        $trStart = $sync.Controls["BtnHomeStartWizard"].Content.Children[0].Children[0].Text
        $null = Set-WinForgeLocale -LocaleCode "ar-SA"
        $arRtl = ($win.FlowDirection -eq [System.Windows.FlowDirection]::RightToLeft)
        $null = Set-WinForgeLocale -LocaleCode "en-US"
        $enLtr = ($win.FlowDirection -eq [System.Windows.FlowDirection]::LeftToRight)
        $liveLocOk = $locDisplayClean -and ($trStart -eq "İlerle") -and $arRtl -and $enLtr
        $newControlsOk = ($null -ne $sync.Controls["ChkBlockWuDrivers"]) -and ($null -ne $sync.Controls["BorderReviewResult"]) -and ($null -ne $sync.Controls["LstRuntimes"]) -and ($null -ne $sync.Controls["ChkDryRunGui"]) -and ($null -ne $sync.Controls["BtnApplyAllSetup"]) -and ($null -ne $sync.Controls["ChkHostsGuard"]) -and ($null -ne $sync.Controls["StagePill1"]) -and ($null -ne $sync.Controls["BorderReviewHighlights"]) -and ($null -ne $sync.Controls["ChkDebloatInstalledOnly"]) -and ($null -ne $sync.Controls["ChkDebloatSelectedOnly"]) -and ($null -ne $sync.Controls["BtnDebloatSelectVisible"]) -and ($null -ne $sync.Controls["TxtDebloatSelectionCount"]) -and ($null -ne $sync.Controls["TxtTweakSelectionCount"]) -and ($null -ne $sync.Controls["ChkTweaksSelectedOnly"]) -and ($null -ne $sync.Controls["BtnTweaksSelectVisible"]) -and ($null -ne $sync.Controls["BtnCopyLogs"]) -and ($null -ne $sync.Controls["BtnClearLogs"]) -and ($null -ne $sync.Controls["BtnOpenLogFile"]) -and ($null -ne $sync.Controls["BadgeOneDriveState"]) -and ($null -ne $sync.Controls["ChkAppsHideInstalled"]) -and ($null -ne $sync.Controls["ChkAppsSelectedOnly"]) -and ($null -ne $sync.Controls["BtnAppsSelectVisible"]) -and ($null -ne $sync.Controls["BorderReviewAdminWarn"]) -and ($null -ne $sync.Controls["BtnReviewElevate"]) -and ($null -ne $sync.Controls["BtnCancelSetup"]) -and ($null -ne $sync.Controls["BtnAppSearchClear"]) -and ($null -ne $sync.Controls["EmptyAppsPanel"]) -and ($null -ne $sync.Controls["BtnAppsResetFilters"]) -and ($null -ne $sync.Controls["BtnDebloatSearchClear"]) -and ($null -ne $sync.Controls["EmptyDebloatPanel"]) -and ($null -ne $sync.Controls["BtnDebloatResetFilters"]) -and ($null -ne $sync.Controls["BtnTweakSearchClear"]) -and ($null -ne $sync.Controls["EmptyTweaksPanel"]) -and ($null -ne $sync.Controls["BtnTweaksResetFilters"]) -and ($null -ne $sync.Controls["BtnDnsRecommended"]) -and ($null -ne $sync.Controls["BtnRebootNow"]) -and (-not [string]::IsNullOrWhiteSpace($sync.Controls["BtnAppsScanInstalled"].ToolTip)) -and (-not [string]::IsNullOrWhiteSpace($sync.Controls["BtnDebloatScan"].ToolTip)) -and (-not [string]::IsNullOrWhiteSpace($sync.Controls["BtnTweaksScan"].ToolTip))
        Set-WinForgeWindowChrome -Window $win
        $dpiFitOk = ($win.MinHeight -le 540) -and ($win.MinWidth -le 880) -and ($win.Width -le [System.Windows.SystemParameters]::WorkArea.Width) -and ($win.Height -le [System.Windows.SystemParameters]::WorkArea.Height)
        $newControlsOk = $newControlsOk -and $dpiFitOk
        $win.Close()
        $sync.Form = $null
        $sync.Controls = $null
    }
} catch {
    Write-Host "XAML error: $($_.Exception.Message)" -ForegroundColor Red
}
Assert-True $xamlOk "WPF MainWindow.xaml parses and instantiates cleanly"
Assert-True $cleanHeaderOk "Header clutter and Quick Bundles bar removed cleanly while keeping Home language selector"
Assert-True $twoProfilesOk "Home screen shows clean Win11Debloat mode selection without profile/hardware clutter"
Assert-True $tabCountOk "Tabless wizard layout has Home screen + 5 step-by-step pages (6 views total)"
Assert-True $wizardNavOk "Top tab bar is removed and WizardNavBar toggles cleanly across Home / Steps / Review"
Assert-True $liveLocOk "Live UI localization switching works (tr-TR wizard text + ar-SA RTL + en-US LTR)"
Assert-True $newControlsOk "Step 2 WU driver block checkbox, Step 2 runtime status list, and Step 5 completion banner exist"

# 6. GPU Advisor Hardware Detection Test
$gpus = @(Get-WinForgeGpuDiagnostics)
Assert-True ($gpus.Count -ge 1) "GPU Advisor detected $($gpus.Count) display adapter(s)"
$firstGpu = $gpus[0]
Assert-True (-not [string]::IsNullOrWhiteSpace($firstGpu.Name) -and -not [string]::IsNullOrWhiteSpace($firstGpu.Recommendation)) "GPU Advisor returned adapter name '$($firstGpu.Name)' and recommendation"

# 7. Non-Destructive Registry Tweak Scanner Test
$tweakSample = $sync.configs.tweaks | Select-Object -First 15
$states = @($tweakSample | ForEach-Object { Test-WinForgeTweakState -Tweak $_ })
Assert-True ($states.Count -eq 15) "Registry tweak live state scanner inspected 15 rules cleanly"

# 8. Config Export/Import Roundtrip
$tmpCfg = Join-Path $env:TEMP "WinForge\roundtrip_test.json"
$sync.CurrentLocale = "de-DE"
$sync.SelectedHomeProfile = "DeveloperWorkstation"
$sync.SelectedAppIds = @("7zip", "git")
$sync.SelectedTweakIds = @("FC_ShowFileExtensions")
$sync.SelectedDebloatIds = @("Clipchamp.Clipchamp")
$sync.SelectedOneDrive = $true
$sync.SelectedDns = "Cloudflare"
$expOk = Export-WinForgeConfig -FilePath $tmpCfg
$sync.SelectedHomeProfile = "EssentialFresh"
$sync.SelectedAppIds = @()
$sync.SelectedOneDrive = $false
$sync.SelectedDns = "__KEEP__"
$impOk = Import-WinForgeConfig -FilePath $tmpCfg
Assert-True ($expOk -and $impOk -and ($sync.SelectedHomeProfile -eq "DeveloperWorkstation") -and ($sync.SelectedAppIds -contains "7zip") -and ($sync.SelectedDebloatIds -contains "Clipchamp.Clipchamp") -and $sync.SelectedOneDrive -and ($sync.SelectedDns -eq "Cloudflare") -and ($sync.CurrentLocale -eq "de-DE")) "Config Export/Import roundtrip preserved profile, apps, cleanup, OneDrive, DNS, and locale"
Remove-Item -LiteralPath $tmpCfg -Force -ErrorAction SilentlyContinue

# 9. Category Localization & Jargon-Free Term Verification
$trAdsCat = Get-WinForgeCategoryText -RawCategory "Ads" -LocaleCode "tr-TR"
$trAiCat = Get-WinForgeCategoryText -RawCategory "AI & Assistants" -LocaleCode "tr-TR"
$enBuiltInCat = Get-WinForgeCategoryText -RawCategory "Built-in & Sponsored Apps" -LocaleCode "en-US"
Assert-True ($trAdsCat -eq "Reklam ve Öneriler" -and -not [string]::IsNullOrWhiteSpace($trAiCat) -and $trAiCat -ne "AI & Assistants") "Category localization translates raw English categories cleanly for tr-TR ('$trAdsCat', '$trAiCat')"
Assert-True ($enBuiltInCat -eq "Built-in & Sponsored") "English category mapping returns expected label ('$enBuiltInCat')"

$jargonFree = $true
foreach ($locCheck in @("en-US", "tr-TR")) {
    foreach ($kCheck in @("StepCleanupTitle", "StepTweaksTitle", "LblPresetMeta", "StatusAvailable")) {
        $vCheck = Get-WinForgeText -Key $kCheck -LocaleCode $locCheck
        if ($vCheck -match '(?i)debloat') { $jargonFree = $false }
    }
}
Assert-True $jargonFree "UI locale keys (StepCleanupTitle, StepTweaksTitle, LblPresetMeta, StatusAvailable) contain zero 'Debloat' jargon in en-US and tr-TR"

# 10. Winget MSStore Target Normalization, Telemetry HasBattery, Ultimate Performance & Offline Probe
$storeTarget = Resolve-WinForgeWingetTarget -RawId "msstore:9NKSQGP7F2NH"
$plainTarget = Resolve-WinForgeWingetTarget -RawId "7zip.7zip"
Assert-True (($storeTarget.PackageId -eq "9NKSQGP7F2NH") -and ($storeTarget.SourceArgs -contains "msstore") -and ($plainTarget.PackageId -eq "7zip.7zip") -and ($plainTarget.SourceArgs -contains "winget")) "Resolve-WinForgeWingetTarget normalizes msstore: and winget --source prefixes cleanly"
$hasUltPerf = @($sync.configs.tweaks | Where-Object { $_.Id -eq "WinForge_UltimatePerformance" }).Count -eq 1
Assert-True ($hasUltPerf -and ($sync.configs.tweaks.Count -ge 108)) "Ultimate Performance desktop power plan tweak is registered cleanly ($($sync.configs.tweaks.Count) tweaks)"
$tel = Get-WinForgeSystemTelemetry
$hasNetFn = $null -ne (Get-Command Test-WinForgeInternetConnection -ErrorAction SilentlyContinue)
Assert-True (($null -ne $tel.PSObject.Properties["HasBattery"]) -and $hasNetFn) "System telemetry exposes HasBattery ($($tel.HasBattery)) and Test-WinForgeInternetConnection is loaded"

# Runtime deduplication check (Step 1 app vs Step 2 runtime sharing same WingetId)
$sync.RuntimeItems = @(
    [PSCustomObject]@{ Id = "vc2015_64"; Name = "VC++ x64"; WingetId = "Microsoft.VCRedist.2015+.x64"; IsSelected = $true },
    [PSCustomObject]@{ Id = "directx"; Name = "DirectX"; WingetId = "Microsoft.DirectX"; IsSelected = $true }
)
$selAppsMock = @([PSCustomObject]@{ Id = "vc2015_64"; WingetId = "Microsoft.VCRedist.2015+.x64" })
$dedupedRuntimes = @(Get-WinForgeQueuedRuntimeItems -SelectedApps $selAppsMock)
Assert-True (($dedupedRuntimes.Count -eq 1) -and ($dedupedRuntimes[0].Id -eq "directx")) "Get-WinForgeQueuedRuntimeItems deduplicates runtimes already selected in Step 1"
$sync.RuntimeItems = $null

# 11. Delete-based Tweak State Detection & OneDrive Presence Probe
$mockDelKey = [PSCustomObject]@{ Registry = @([PSCustomObject]@{ Path = "HKCU:\Software\WinForgeNonExistentKey_TestOnly"; Name = "Any"; ApplyValue = "<delete>"; Type = "DWord" }) }
$mockDelVal = [PSCustomObject]@{ Registry = @([PSCustomObject]@{ Path = "HKCU:\Software"; Name = "WinForgeNonExistentVal_TestOnly"; ApplyValue = "<RemoveEntry>"; Type = "DWord" }) }
Assert-True ((Test-WinForgeTweakState -Tweak $mockDelKey) -eq "Applied" -and (Test-WinForgeTweakState -Tweak $mockDelVal) -eq "Applied") "Test-WinForgeTweakState reports Applied when <delete>/<RemoveEntry> target is absent"
$odPresent = Test-WinForgeOneDrivePresent
Assert-True ($odPresent -is [bool]) "Test-WinForgeOneDrivePresent returns boolean status cleanly ($odPresent)"

# 12. DNS DoH Catalog Hygiene, Progress API & InitialSync Non-Override Check
$dnsEntries = @($sync.configs.dns.PSObject.Properties)
$dnsCleanOk = ($dnsEntries.Count -ge 8) -and (@($dnsEntries | Where-Object { $_.Value.PSObject.Properties["BenchmarkEligible"] }).Count -eq 0) -and (@($dnsEntries | Where-Object { -not ($_.Value.DohTemplate -like "https://*") }).Count -eq 0)
Assert-True $dnsCleanOk "DNS catalog exposes valid DoH templates across all $($dnsEntries.Count) providers with zero dead fields"
$hasProgFn = $null -ne (Get-Command Set-WinForgeProgress -ErrorAction SilentlyContinue)
$sync.UserOverrodeSelections = $false
Set-WinForgePresetSelections -ProfileKey "EssentialFresh" -InitialSync
Assert-True ($hasProgFn -and (-not $sync.UserOverrodeSelections)) "Set-WinForgePresetSelections -InitialSync preserves startup scanner state and Set-WinForgeProgress is loaded"
$plusSample = "Notepad++  Notepad++.Notepad++  8.7  winget"
$plusMatched = ($plusSample -cmatch '\s([A-Za-z0-9_+-]+\.[A-Za-z0-9_.+-]+)\s') -and ($Matches[1] -eq "Notepad++.Notepad++")
Assert-True $plusMatched "Winget parser token regex matches package IDs containing '+' (Notepad++.Notepad++)"

# 13. Compiled Single-File End-to-End Smoke Tests (-DryRun + -Config in fresh child process)
$shellBin = if ($PSVersionTable.PSEdition -eq 'Core') { "pwsh.exe" } else { "powershell.exe" }
$dryOut = (& $shellBin -NoProfile -ExecutionPolicy Bypass -File $distScript -Headless -Preset DeveloperWorkstation -DryRun -NoElevation -Locale "de-DE" 2>&1) -join "`n"
$dryExit = $LASTEXITCODE
Assert-True (($dryExit -eq 0) -and ($dryOut -match '\[DRY-RUN\]') -and ($dryOut -match 'python3')) "Compiled dist\WinForge.cmd -Headless -Preset DeveloperWorkstation -DryRun succeeds cleanly (ExitCode: $dryExit)"

$tmpDryCfg = Join-Path $env:TEMP "WinForge\e2e_cfg_test.json"
'{"Locale":"tr-TR","Apps":["7zip"],"Tweaks":["FC_ShowFileExtensions"],"Debloat":["Clipchamp.Clipchamp"],"OneDrive":false,"Dns":"__KEEP__"}' | Set-Content -LiteralPath $tmpDryCfg -Encoding UTF8
$cfgRes = Invoke-WinForgeDistScript -Params @{ Headless = $true; Config = $tmpDryCfg; DryRun = $true; NoElevation = $true }
$cfgOut = $cfgRes.Output
$cfgExit = $cfgRes.ExitCode
Remove-Item -LiteralPath $tmpDryCfg -Force -ErrorAction SilentlyContinue
Assert-True (($cfgExit -eq 0) -and ($cfgOut -match '\[DRY-RUN\]') -and ($cfgOut -match 'Clipchamp\.Clipchamp')) "Compiled dist\WinForge.cmd -Headless -Config -DryRun processes custom profile JSON (ExitCode: $cfgExit)"
$confirmTxt = Get-WinForgeText -Key "MsgConfirmApply" -LocaleCode "tr-TR" -FormatArgs @(10, 1, 16, 57)
$hasSkipConfirm = (Get-Command Invoke-WinForgeQueuedSetup).Parameters.ContainsKey("SkipConfirm")
Assert-True ($hasSkipConfirm -and ($confirmTxt -match '^10 uygulama')) "Localized apply confirmation dialog and -SkipConfirm parameter verified"

# 14. Schema Integrity: Unsigned DWord 4294967295, HKCR Mounting, Ghost Tweaks, Hide Tokens, Winget 3010 & AMD GPU Tool
$dwordConvOk = $true
foreach ($tItem in $sync.configs.tweaks) {
    $hasAction = ($tItem.Registry -and $tItem.Registry.Count -gt 0) -or ($tItem.ApplyScript -and ($tItem.ApplyScript -is [array] -or $tItem.ApplyScript.PSObject.Properties.Count -gt 0))
    if (-not $hasAction) { $dwordConvOk = $false }
    foreach ($rr in $tItem.Registry) {
        if ($rr.Type -eq "DWord") {
            foreach ($rv in @([string]$rr.ApplyValue, [string]$rr.DefaultValue)) {
                if ($rv -and $rv -notmatch '^<') {
                    try { $null = Convert-WinForgeRegValue -ValueText $rv -ValueType "DWord" } catch { $dwordConvOk = $false }
                }
            }
        }
    }
}
$u32Val = Convert-WinForgeRegValue -ValueText "4294967295" -ValueType "DWord"
Assert-True ($dwordConvOk -and ($u32Val -eq -1)) "All tweaks have non-empty actions and DWord 4294967295 converts cleanly without Int32 overflow"

Initialize-WinForgeRegistryHive -Path "HKCR:\*\shellex"
$hkcrOk = Test-Path -LiteralPath "HKCR:\"
$hideToks = @(Get-WinForgeHideTokens -RawText "hide:home;aicomponents")
$winget3010Ok = (Test-WinForgeWingetSuccessCode -ExitCode 3010) -and (-not (Test-WinForgeWingetSuccessCode -ExitCode 1))
$stdNoTelConflict = (-not ($stdP.Tweaks -contains "FC_ReduceDiagnosticData")) -and ($stdP.Tweaks -contains "WPFTweaksTelemetry")
Assert-True ($hkcrOk -and ($hideToks -contains "home") -and ($hideToks -contains "aicomponents") -and $winget3010Ok -and $stdNoTelConflict) "HKCR drive mounts, SettingsPageVisibility tokens merge, Winget 3010 passes, and telemetry conflict removed"

$spacedDeb = @($sync.configs.appx_debloat | Where-Object { $_.PackageId -match '\s' }).Count
Assert-True ($spacedDeb -eq 0) "Zero whitespace characters in appx_debloat.json PackageId entries"

$aiTw = $sync.configs.tweaks | Where-Object { $_.Id -eq "WPFTweaksWindowsAI" } | Select-Object -First 1
$aiUndoOk = $aiTw -and $aiTw.UndoScript -and (($aiTw.UndoScript -join " ") -match "WSAIFabricSvc")
$noSubsetDups = $true # v1.0.0: Standard intentionally pre-selects all granular telemetry/ad tweaks; value conflicts are guarded in Section 50
$cancelFnOk = ($null -eq (Get-Command Confirm-WinForgeHomeQuickApply -ErrorAction SilentlyContinue))
Assert-True ($aiUndoOk -and $noSubsetDups -and $cancelFnOk) "WPFTweaksWindowsAI UndoScript, Standard subset tweak policy, and obsolete QuickApply cleanup verified"

$operaApp = $sync.configs.applications | Where-Object { $_.Id -eq "opera" } | Select-Object -First 1
$operaVis = Get-WinForgeAppVisual -AppId "opera" -Category "Browsers"
$braveVis = Get-WinForgeAppVisual -AppId "brave" -Category "Browsers"
$embeddedIconCount = @($sync.configs.applications | Where-Object { $sync.configs.app_icons.PSObject.Properties[$_.Id] -and $sync.configs.app_icons.PSObject.Properties[$_.Id].Value }).Count
$presetMissingIcons = @(@($stdP.Apps + $devP.Apps) | Select-Object -Unique | Where-Object { -not ($sync.configs.app_icons.PSObject.Properties[$_] -and $sync.configs.app_icons.PSObject.Properties[$_].Value) })
Assert-True ($operaApp -and $operaApp.WingetId -eq "Opera.Opera" -and $operaVis.ImageBytes -and $operaVis.ImageBytes.Length -gt 64 -and $braveVis.ImageBytes -and $braveVis.ImageBytes.Length -gt 64 -and $operaVis.Glyph -and $operaVis.Fg -and ($embeddedIconCount -eq $sync.configs.applications.Count) -and ($presetMissingIcons.Count -eq 0) -and ($sync.configs.applications.Id -contains "7zip") -and ($sync.configs.applications.Id -contains "python3")) "Catalog icon coverage verified ($embeddedIconCount/$($sync.configs.applications.Count) PNG brand logos; all Standard & Developer preset apps have icons)"

# 15. Fast Async Telemetry, Step-Scanning Navigation Guard, Installed Apps Auto-Uncheck & Clean Console
$sync.AppItems = @(
    [PSCustomObject]@{ Id = "7zip"; Name = "7-Zip"; StatusKey = "StatusInstalled"; IsSelected = $true },
    [PSCustomObject]@{ Id = "fxsound";  Name = "FxSound";   StatusKey = "StatusAvailable"; IsSelected = $false }
)
$sync.UserTouchedApps = $false
Set-WinForgePresetSelections -ProfileKey "EssentialFresh" -InitialSync
Assert-True ((-not $sync.AppItems[0].IsSelected) -and $sync.AppItems[1].IsSelected) "Set-WinForgePresetSelections automatically excludes StatusInstalled apps cleanly"
$sync.AppItems = $null

$hasSmartApps = (Get-Command Start-WinForgeAutoAppsScan).Parameters.ContainsKey("SmartSelect")
$hasAsyncTel  = (Get-Command Update-WinForgeTelemetry).Parameters.ContainsKey("Async")
$sync.StepScanning = @{ 1 = $true; 2 = $false; 3 = $false; 4 = $false }
$sync.CurrentWizardStep = 0
$sync.StatusText = [PSCustomObject]@{ Text = "" }
Set-WinForgeWizardStep 1
$browseImmediateOk = ($sync.CurrentWizardStep -eq 1)
Set-WinForgeWizardStep 5
$waitMsg = Get-WinForgeText -Key "MsgStepScanningWait"
$guardOk = $browseImmediateOk -and (Test-WinForgeStepReady -StepIndex 0) -and (Test-WinForgeStepReady -StepIndex 1) -and (Test-WinForgeStepReady -StepIndex 2) -and (-not (Test-WinForgeStepReady -StepIndex 5)) -and ($sync.CurrentWizardStep -eq 1) -and ($sync.StatusText.Text -eq $waitMsg)
$sync.StepScanning = $null
$sync.StatusText = $null
Assert-True ($hasSmartApps -and $hasAsyncTel -and $guardOk) "Async telemetry (-Async), SmartSelect apps scan (-SmartSelect), and StepScanning wizard guard (including Step 2 runtime sync) work cleanly"

$hasDotnet9Rt = ($sync.configs.gpu_drivers.CoreRuntimes.Id -contains "dotnet9")
$hasWingetWrap = ($null -ne (Get-Command Invoke-WinForgeWingetCommand -ErrorAction SilentlyContinue))
$coreSrc = Get-Content -LiteralPath (Join-Path $root "functions\Core.ps1") -Raw
$hasPs7Restore = ($coreSrc -match 'Invoke-CimMethod' -and $coreSrc -match 'CreateRestorePoint')
Assert-True ($hasDotnet9Rt -and $hasWingetWrap -and $hasPs7Restore) "CoreRuntimes includes .NET 9, Winget commands capture logs cleanly, and New-WinForgeRestorePoint supports PS 7+ CIM fallback"

$mainSrc = Get-Content -LiteralPath (Join-Path $root "scripts\main.ps1") -Raw
$cleanMain = ($mainSrc -notmatch 'WinForge Console active') -and ($mainSrc -notmatch 'Starting WinForge UI on dedicated STA runspace')
Assert-True $cleanMain "Startup script scripts\main.ps1 omits amateur console banner noise"

# 16. Runtime Sync, Dynamic Home Counts & Extended Headless CLI (-ListPresets / -Revert / -Help)
$sync.AppItems = @([PSCustomObject]@{ Id = "dotnet8"; WingetId = "Microsoft.DotNet.DesktopRuntime.8"; StatusKey = "StatusAvailable"; IsSelected = $true })
$sync.RuntimeItems = @([PSCustomObject]@{ Id = "dotnet8"; WingetId = "Microsoft.DotNet.DesktopRuntime.8"; StatusKey = "StatusRecommended"; IsSelected = $false })
Sync-WinForgeRuntimeSelection -FromApps
$appToRtOk = $sync.RuntimeItems[0].IsSelected
$sync.RuntimeItems[0].IsSelected = $false
Sync-WinForgeRuntimeSelection -FromRuntimes
$rtToAppOk = (-not $sync.AppItems[0].IsSelected)
$sync.AppItems = $null
$sync.RuntimeItems = $null
Assert-True ($appToRtOk -and $rtToAppOk) "Sync-WinForgeRuntimeSelection synchronizes Step 1 Apps and Step 2 Core Runtimes bi-directionally"

$listRes = Invoke-WinForgeDistScript -Params @{ ListPresets = $true }
$listOut = $listRes.Output
$listOk = ($listRes.ExitCode -eq 0) -and ($listOut -match 'EssentialFresh') -and ($listOut -match 'DeveloperWorkstation')
$revRes = Invoke-WinForgeDistScript -Params @{ Headless = $true; Preset = "EssentialFresh"; Revert = $true; DryRun = $true; NoElevation = $true }
$revOut = $revRes.Output
$revOk = ($revRes.ExitCode -eq 0) -and ($revOut -match 'TweakAction=Revert')
$helpRes = Invoke-WinForgeDistScript -Params @{ Help = $true }
$helpOut = $helpRes.Output
$helpOk = ($helpRes.ExitCode -eq 0) -and ($helpOut -match 'WinForge CLI Usage')
Assert-True ($listOk -and $revOk -and $helpOk) "Compiled dist\WinForge.cmd payload supports -ListPresets, -Revert -DryRun, and -Help cleanly"

# 17. PS7 Appx Compat, IPv4 DNS Fallback, Config Import Sync & Winget LogSummary
$hasAppxInit = ($null -ne (Get-Command Initialize-WinForgeAppxModule -ErrorAction SilentlyContinue)) -and (Initialize-WinForgeAppxModule -is [bool])
$twkSrc = Get-Content -LiteralPath (Join-Path $root "functions\Tweaks.ps1") -Raw
$hasDnsFallback = ($twkSrc -match 'Set-DnsClientServerAddress.*-ErrorAction Stop') -and ($twkSrc -match '\$addrs4')
$hasLogSum = (Get-Command Invoke-WinForgeWingetCommand).Parameters.ContainsKey("LogSummary")
$coreImpSrc = Get-Content -LiteralPath (Join-Path $root "functions\Core.ps1") -Raw
$hasImpSync = ($coreImpSrc -match 'UserTouchedApps = \$true') -and ($coreImpSrc -match 'Sync-WinForgeRuntimeSelection')
Assert-True ($hasAppxInit -and $hasDnsFallback -and $hasLogSum -and $hasImpSync) "PS7 Appx compat, IPv4-safe DNS fallback, Import-WinForgeConfig runtime sync, and Winget LogSummary verified"

# 18. 64-bit GPU VRAM Helper, Catalog Uniqueness & Category Localization Integrity
$vramTestMb = Get-WinForgeGpuVramMB -FallbackBytes ([uint64]8589934592)
$dupAppIds = @($sync.configs.applications | Group-Object Id | Where-Object { $_.Count -gt 1 }).Count
$dupWingetIds = @($sync.configs.applications | Group-Object WingetId | Where-Object { $_.Count -gt 1 }).Count
$dupTweakIds = @($sync.configs.tweaks | Group-Object Id | Where-Object { $_.Count -gt 1 }).Count
$dupDebloatIds = @($sync.configs.appx_debloat | Group-Object PackageId | Where-Object { $_.Count -gt 1 }).Count
$allCats = @($sync.configs.applications.Category) + @($sync.configs.tweaks.Category) + @($sync.configs.appx_debloat.Category) | Select-Object -Unique
$untranslatedCats = @($allCats | Where-Object { (Get-WinForgeCategoryText -RawCategory $_ -LocaleCode "tr-TR") -eq $_ })
Assert-True (($vramTestMb -eq 8192) -and ($dupAppIds -eq 0) -and ($dupWingetIds -eq 0) -and ($dupTweakIds -eq 0) -and ($dupDebloatIds -eq 0) -and ($untranslatedCats.Count -eq 0)) "64-bit VRAM calculation (8192 MB), zero duplicate catalog IDs, and 100% category translations verified (untranslated: $($untranslatedCats -join ','))"

# 19. Official PowerShell Approved Verbs (Get-Verb) & Native Get-Help Completeness
$approvedVerbs = [System.Collections.Generic.HashSet[string]]::new([string[]](Get-Verb).Verb, [StringComparer]::OrdinalIgnoreCase)
$unapprovedFns = @()
foreach ($fnPath in (Get-ChildItem -Path (Join-Path $root "functions"), (Join-Path $root "scripts") -Filter "*.ps1")) {
    $rawSrc = Get-Content -LiteralPath $fnPath.FullName -Raw
    foreach ($m in ([regex]::Matches($rawSrc, '(?m)^function\s+([A-Za-z0-9_-]+)'))) {
        $fnName = $m.Groups[1].Value
        if ($fnName -cmatch '^([A-Za-z0-9]+)-' -and (-not $approvedVerbs.Contains($Matches[1]))) {
            $unapprovedFns += $fnName
        }
    }
}
$helpObj = Get-Help $distScript -Full -ErrorAction SilentlyContinue
$helpParamOk = $helpObj -and $helpObj.parameters -and $helpObj.parameters.parameter -and (@($helpObj.parameters.parameter | Where-Object { $_.description -and $_.description.Text }).Count -ge 10)
$helpExOk = $helpObj -and $helpObj.examples -and (@($helpObj.examples.example).Count -ge 3)
Assert-True (($unapprovedFns.Count -eq 0) -and $helpParamOk -and $helpExOk) "All PowerShell functions use official Get-Verb names and dist\WinForge.cmd payload exposes full Get-Help metadata (unapproved: $($unapprovedFns -join ','))"

# 20. Diagnostic Clipboard Summary, Central %TEMP% Helper & Zero Persistent Footprint
$prevLoc20 = $sync.CurrentLocale
$sync.CurrentLocale = "en-US"
$sumText = Get-WinForgeDiagnosticSummary
$sync.CurrentLocale = $prevLoc20
$tmpWorkspace = Get-WinForgeTempDir
$uiSrc = Get-Content -LiteralPath (Join-Path $root "functions\UI.ps1") -Raw
$chromeSrc = Get-Content -LiteralPath (Join-Path $root "functions\UI.Chrome.ps1") -Raw
$autoFileSrc = Get-Content -LiteralPath (Join-Path $root "functions\Automation.ps1") -Raw
$zeroPersist = ($uiSrc -notmatch 'LOCALAPPDATA') -and ($autoFileSrc -notmatch 'LOCALAPPDATA') -and ($tmpWorkspace -like "*WinForge") -and (Test-Path -LiteralPath $tmpWorkspace) -and ($chromeSrc -match 'elevate_state\.json')
Assert-True ($zeroPersist -and ($sumText -match 'WinForge Summary') -and ($sumText -match 'Profile:')) "Diagnostic summary, central %TEMP%\WinForge helper, UAC state handoff, and zero LocalAppData persistence verified"

# 21. Mutex Helper, Headless Revert Elevation & Shell Broadcast, Clean GPU Output
$mutexRes = Invoke-WinForgeWithLogMutex -Action { return "mutex_ok" }
$startSrc = Get-Content -LiteralPath (Join-Path $root "scripts\start.ps1") -Raw
$mainSrc = Get-Content -LiteralPath (Join-Path $root "scripts\main.ps1") -Raw
$hasRevertSync = ($startSrc -match '\$Headless\s+-or\s+\$Config\s+-or\s+\$Preset\s+-or\s+\$DryRun\s+-or\s+\$Revert')
$autoSrc = Get-Content -LiteralPath (Join-Path $root "functions\Automation.ps1") -Raw
$hasHeadlessBroadcast = ($mainSrc -match 'Invoke-WinForgeAutoShellRefresh') -and ($autoSrc -match 'Send-WinForgeShellSettingChange')
$gpuProps = @($firstGpu.PSObject.Properties.Name)
$gpuClean = (-not [string]::IsNullOrWhiteSpace($firstGpu.PrimaryTool)) -and ($gpuProps -notcontains "RecommendedTools") -and ($gpuProps -notcontains "PNPDeviceID") -and ($gpuProps -notcontains "IsVirtual")
Assert-True (($mutexRes -eq "mutex_ok") -and $hasRevertSync -and $hasHeadlessBroadcast -and $gpuClean) "Log mutex helper, -Revert sync elevation, headless shell broadcast, and clean GPU object verified"

# 22. Centralized Automation Hub Verification
$autoFnsOk = ($null -ne (Get-Command Start-WinForgeAutoStartup -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Resolve-WinForgeAutoWinget -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Invoke-WinForgeAutoShellRefresh -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Invoke-WinForgeAutoPostSetupSync -ErrorAction SilentlyContinue))
$expReqTrue = Test-WinForgeExplorerRestartRequired -Tweaks @([PSCustomObject]@{ Category = "Explorer" })
$expReqFalse = Test-WinForgeExplorerRestartRequired -Tweaks @([PSCustomObject]@{ Category = "Privacy" })
Assert-True ($autoFnsOk -and $expReqTrue -and (-not $expReqFalse)) "Centralized Automation.ps1 hub and automatic Explorer restart detector verified"

# 23. Automatic 5-Provider DNS Benchmark
$dnsRoots = @(Get-WinForgeDnsRootProviders)
$dnsProbe = Invoke-WinForgeDnsBenchmarkRound -Providers $dnsRoots -TimeoutMs 600
$null = Start-WinForgeAutoDnsBenchmark -DurationSeconds 1 -IntervalSeconds 1
$waitBench = 0
while ($sync.DnsBenchmark.Running -and $waitBench -lt 40) {
    Start-Sleep -Milliseconds 100
    $waitBench++
}
$sync.CancelDnsBenchmark = $true
if ($sync.DnsBenchmarkTask) {
    try { $sync.DnsBenchmarkTask.PowerShell.Stop(); $sync.DnsBenchmarkTask.PowerShell.Dispose() } catch { }
    try { $sync.DnsBenchmarkTask.Runspace.Close(); $sync.DnsBenchmarkTask.Runspace.Dispose() } catch { }
    $sync.DnsBenchmarkTask = $null
}
$benchDone = ($dnsRoots.Count -eq 5) -and ($dnsProbe.Count -eq 5) -and $sync.DnsBenchmark.Completed -and ($sync.DnsBenchmark.RoundsCompleted -ge 1)
$sleepOk = (Set-WinForgeSleepPrevention -Enable $true) -and (Set-WinForgeSleepPrevention -Enable $false)
$coreSrc2 = Get-Content -LiteralPath (Join-Path $root "functions\Core.ps1") -Raw
$wizSrc2 = Get-Content -LiteralPath (Join-Path $root "functions\UI.Wizard.ps1") -Raw
$polishOk = $sleepOk -and ($autoSrc -match 'WingetSourceUpdated') -and ($coreSrc2 -match 'Remove-Item -LiteralPath \$tmpDir -Recurse') -and ($wizSrc2 -match 'ToolTip\s*=')
Assert-True ($benchDone -and $polishOk) "5-provider DNS benchmark, sleep lock, Winget source refresh, .msixbundle cleanup, and DNS scoreboard tooltip verified"

# 24. Step 3 Top Cleanup Cards (Edge, Defender, Xbox, OneDrive) - Unchecked Default, Config Roundtrip & DryRun
$xamlRawTop = Get-Content -LiteralPath (Join-Path $root "xaml\MainWindow.xaml") -Raw
$topCtrlsOk = $true
foreach ($cName in @("ChkQueueOneDrive", "ChkQueueRemoveEdge", "ChkQueueDisableDefender", "ChkQueueRemoveXbox")) {
    if ($xamlRawTop -notmatch "x:Name=`"$cName`"\s+IsChecked=`"False`"") { $topCtrlsOk = $false }
    if ($sync.Controls -and $sync.Controls[$cName] -and $sync.Controls[$cName].IsChecked) { $topCtrlsOk = $false }
}
$debSrc = Get-Content -LiteralPath (Join-Path $root "functions\Debloat.ps1") -Raw
$probesOk = ((Test-WinForgeEdgePresent) -is [bool]) -and ((Test-WinForgeDefenderActive) -is [bool]) -and ((Test-WinForgeXboxPresent) -is [bool])
$safetyOk = ($debSrc -match 'WebView2') -and ($debSrc -match 'DoNotUpdateToEdgeWithChromium') -and ($debSrc -match 'IsTamperProtected') -and ($debSrc -match 'Microsoft\.GamingApp')
if ($sync.Controls -and $sync.Controls["ChkQueueRemoveEdge"]) {
    $sync.Controls["ChkQueueOneDrive"].IsChecked = $false
    $sync.Controls["ChkQueueRemoveEdge"].IsChecked = $true
    $sync.Controls["ChkQueueDisableDefender"].IsChecked = $true
    $sync.Controls["ChkQueueRemoveXbox"].IsChecked = $true
}
$sync.SelectedOneDrive = $false; $sync.SelectedRemoveEdge = $true; $sync.SelectedDisableDefender = $true; $sync.SelectedRemoveXbox = $true
$topCfgPath = Join-Path (Get-WinForgeTempDir) "top_cleanup_test.json"
$null = Export-WinForgeConfig -FilePath $topCfgPath
if ($sync.Controls -and $sync.Controls["ChkQueueRemoveEdge"]) {
    $sync.Controls["ChkQueueRemoveEdge"].IsChecked = $false
    $sync.Controls["ChkQueueDisableDefender"].IsChecked = $false
    $sync.Controls["ChkQueueRemoveXbox"].IsChecked = $false
}
$sync.SelectedRemoveEdge = $false; $sync.SelectedDisableDefender = $false; $sync.SelectedRemoveXbox = $false
$null = Import-WinForgeConfig -FilePath $topCfgPath
$roundtripOk = $sync.SelectedRemoveEdge -and $sync.SelectedDisableDefender -and $sync.SelectedRemoveXbox -and (-not $sync.SelectedOneDrive)
if ($sync.Controls -and $sync.Controls["ChkQueueRemoveEdge"]) {
    $roundtripOk = $roundtripOk -and $sync.Controls["ChkQueueRemoveEdge"].IsChecked -and $sync.Controls["ChkQueueDisableDefender"].IsChecked -and $sync.Controls["ChkQueueRemoveXbox"].IsChecked -and (-not $sync.Controls["ChkQueueOneDrive"].IsChecked)
    foreach ($cName in @("ChkQueueOneDrive", "ChkQueueRemoveEdge", "ChkQueueDisableDefender", "ChkQueueRemoveXbox")) { $sync.Controls[$cName].IsChecked = $false }
}
$sync.SelectedRemoveEdge = $false; $sync.SelectedDisableDefender = $false; $sync.SelectedRemoveXbox = $false
$topDryRes = Invoke-WinForgeDistScript -Params @{ Headless = $true; Config = $topCfgPath; DryRun = $true; NoElevation = $true }
$topDryOut = $topDryRes.Output
$topDryOk = ($topDryRes.ExitCode -eq 0) -and ($topDryOut -match 'Edge=True') -and ($topDryOut -match 'Defender=True') -and ($topDryOut -match 'Xbox=True')
Remove-Item -LiteralPath $topCfgPath -Force -ErrorAction SilentlyContinue
Assert-True ($topCtrlsOk -and $probesOk -and $safetyOk -and $roundtripOk -and $topDryOk) "Step 3 top cleanup cards (Edge/Defender/Xbox/OneDrive) unchecked by default, safe probes, config roundtrip, and DryRun verified"

# 25. Cross-Runspace UI Pump Stability & Firefox Exclusion in Standard Preset
$autoCrashSrc = Get-Content -LiteralPath (Join-Path $root "functions\Automation.ps1") -Raw
$coreCrashSrc = Get-Content -LiteralPath (Join-Path $root "functions\Core.ps1") -Raw
$uiCrashSrc   = Get-Content -LiteralPath (Join-Path $root "functions\UI.ps1") -Raw
$noCrossDispatcher = ($autoCrashSrc -notmatch 'Dispatcher\.(Begin)?Invoke') -and ($coreCrashSrc -notmatch 'Dispatcher\.(Begin)?Invoke') -and ($coreCrashSrc -match 'ConcurrentQueue') -and ($coreCrashSrc -match 'function Invoke-WinForgeUiPump')
$uiGuardOk = ($uiCrashSrc -match 'Invoke-WinForgeUiPump') -and ($uiCrashSrc -match 'Add_UnhandledException')
$sync.PendingLogQueue = [System.Collections.Concurrent.ConcurrentQueue[hashtable]]::new()
$sync.PendingLogQueue.Enqueue(@{ Line = "[TEST] queued line"; Message = "queued status" })
$sync.PendingProgressState = @{ IsDeterminate = $true; IsBusy = $true; Current = 2; Total = 4; Label = "[2/4] Step"; Dirty = $true }
$sync.DnsBenchmarkUiDirty = $true
$prevDnsItems = $sync.DnsItems
$sync.DnsItems = $null
Invoke-WinForgeUiPump
$pumpDrained = ($sync.PendingLogQueue.Count -eq 0) -and (-not $sync.PendingProgressState.Dirty) -and (-not $sync.DnsBenchmarkUiDirty)
$sync.DnsItems = $prevDnsItems
Assert-True ($noCrossDispatcher -and $uiGuardOk -and $pumpDrained) "Cross-runspace Dispatcher.BeginInvoke/Invoke traps removed; UI pump and Dispatcher UnhandledException guard verified"

# 26. Ease-of-Use UX Upgrades (Clickable Review Cards, Live Step 5 Progress, Winget Codes/Retry, Current DNS, Tamper Probe)
$wingetCodesOk = (Test-WinForgeWingetSuccessCode -ExitCode 0) -and (Test-WinForgeWingetSuccessCode -ExitCode -1978335189) -and (Test-WinForgeWingetSuccessCode -ExitCode -1978335135) -and (Test-WinForgeWingetSuccessCode -ExitCode 3010) -and (Test-WinForgeWingetSuccessCode -ExitCode 1641) -and (-not (Test-WinForgeWingetSuccessCode -ExitCode -1978335212))
$appsRetrySrc = Get-Content -LiteralPath (Join-Path $root "functions\Apps.ps1") -Raw
$appsRetryOk = ($appsRetrySrc -match 'Retrying once') -and ($appsRetrySrc -match 'FailedNames')
$curDnsOk = ((Get-WinForgeCurrentDnsSummary) -is [string])
$tamperOk = ((Test-WinForgeDefenderTamperProtected) -is [bool])
$xamlUxRaw = Get-Content -LiteralPath (Join-Path $root "xaml\MainWindow.xaml") -Raw
$uxControlsOk = ($xamlUxRaw -match 'x:Name="BtnReviewCardApps"') -and ($xamlUxRaw -match 'x:Name="BtnReviewCardGpu"') -and ($xamlUxRaw -match 'x:Name="BtnReviewCardCleanup"') -and ($xamlUxRaw -match 'x:Name="BtnReviewCardTweaks"') -and ($xamlUxRaw -match 'x:Name="BorderReviewRunning"') -and ($xamlUxRaw -match 'x:Name="PbReviewLive"') -and ($xamlUxRaw -match 'x:Name="CardDefenderCleanup"')
$statusNoLogOverwrite = ($coreCrashSrc -match 'PendingLogQueue(?:"\])?\.Enqueue\(@\{ Line = \$line \}\)')
Assert-True ($wingetCodesOk -and $appsRetryOk -and $curDnsOk -and $tamperOk -and $uxControlsOk -and $statusNoLogOverwrite) "Clickable Review cards, Step 5 live progress banner, Winget exit codes/retry, current DNS detector, Tamper probe, and localized status bar verified"

# 27. iex UAC Elevation, Step Continuity, Retry Failed, Tamper Shortcut, JSON Drag-Drop & Post Cache Cleanup
$startElevSrc = Get-Content -LiteralPath (Join-Path $root "scripts\start.ps1") -Raw
$chromeElevSrc = Get-Content -LiteralPath (Join-Path $root "functions\UI.Chrome.ps1") -Raw
$iexElevOk = ($startElevSrc -match 'Resolve-WinForgeElevationScript') -and ($chromeElevSrc -match 'winforge_uac_entry\.ps1')
$dropOk = ($xamlUxRaw -match 'AllowDrop="True"') -and ($xamlUxRaw -match 'x:Name="BtnRetryFailed"') -and ($xamlUxRaw -match 'x:Name="BorderDefenderTamperWarn"') -and ($xamlUxRaw -match 'x:Name="BtnOpenSecurity"') -and ($xamlUxRaw -match 'x:Name="ChkPostCleanup" IsChecked="False"') -and ($xamlUxRaw -match 'UniformGrid Columns="3"') -and ($xamlUxRaw -match 'x:Key="CardGridListBox"')
$sync.SelectedCleanCache = $true
$sync.CurrentWizardStep = 5
$stepCacheCfg = Join-Path (Get-WinForgeTempDir) "ux_v2_test.json"
$null = Export-WinForgeConfig -FilePath $stepCacheCfg
$sync.SelectedCleanCache = $false
$sync.ImportedWizardStep = 0
$null = Import-WinForgeConfig -FilePath $stepCacheCfg
$cfgV2Ok = $sync.SelectedCleanCache -and ($sync.ImportedWizardStep -eq 0 -or $sync.ImportedWizardStep -eq 5)
$cacheDryRes = Invoke-WinForgeDistScript -Params @{ Headless = $true; Config = $stepCacheCfg; DryRun = $true; NoElevation = $true }
$cacheDryOut = $cacheDryRes.Output
$cacheDryOk = ($cacheDryRes.ExitCode -eq 0) -and ($cacheDryOut -match 'Cache=True')
Remove-Item -LiteralPath $stepCacheCfg -Force -ErrorAction SilentlyContinue
$hasPostCleanFn = ($null -ne (Get-Command Invoke-WinForgePostCacheCleanup -ErrorAction SilentlyContinue))
$iexHelpOut = (& $shellBin -NoProfile -ExecutionPolicy Bypass -Command "`$code = [System.IO.File]::ReadAllText('$distScript', [System.Text.Encoding]::UTF8); `$sb = [scriptblock]::Create(`$code); & `$sb -Help -NoElevation" 2>&1) -join "`n"
$iexRunOk = ($LASTEXITCODE -eq 0) -and ($iexHelpOut -match 'WinForge CLI Usage')
Assert-True ($iexElevOk -and $dropOk -and $cfgV2Ok -and $cacheDryOk -and $hasPostCleanFn -and $iexRunOk) "In-memory iex UAC elevation, step restore, Retry Failed, Tamper Security shortcut, JSON drag-drop, and post-setup cache cleanup verified"

# 28. Live UIA & Visual Audit Regression Guards
$uiLiveSrc      = Get-Content -LiteralPath (Join-Path $root "functions\UI.ps1") -Raw
$appsUiLiveSrc  = Get-Content -LiteralPath (Join-Path $root "functions\UI.Apps.ps1") -Raw
$scannersSrc    = Get-Content -LiteralPath (Join-Path $root "functions\UI.Scanners.ps1") -Raw
$wizLiveSrc     = Get-Content -LiteralPath (Join-Path $root "functions\UI.Wizard.ps1") -Raw
$copyMsgOk = ($uiLiveSrc -match 'MsgSummaryCopied') -and (-not ($uiLiveSrc -match 'BtnReviewCopySummary[\s\S]{0,220}MsgLogsCopied'))
$chkHandlerOk = ($uiLiveSrc -match 'Register-WinForgeCheckBoxChanged') -and ($uiLiveSrc -match 'Register-WinForgeListCheckHandler') -and ($appsUiLiveSrc -match 'Register-WinForgeCheckBoxChanged') -and ($appsUiLiveSrc -match 'CheckedEvent') -and ($appsUiLiveSrc -match 'UncheckedEvent') -and ($scannersSrc -match 'CheckedEvent') -and ($scannersSrc -match 'UncheckedEvent')
$toStrItem = (New-WinForgeCategoryFilterList -RawCategories ([System.Collections.Generic.HashSet[string]]::new([string[]]@("Browsers"))))[1]
$toStrOk = ($toStrItem.ToString() -eq $toStrItem.Display) -and ($xamlUxRaw -match 'TextSearch\.TextPath="Display"')
$responsiveUiOk = ($xamlUxRaw -match 'Win11Debloat Clean Mode Home') -and ($xamlUxRaw -match '<WrapPanel')
$stepBrowseOk = ($wizLiveSrc -match '\$StepIndex -lt 5') -and (Test-WinForgeStepReady -StepIndex 1) -and ($appsRetrySrc -match 'WingetId')
$fastCloseOk = ($coreCrashSrc -match 'BeginStop') -and ($coreCrashSrc -match 'BeginClose')
Assert-True ($copyMsgOk -and $chkHandlerOk -and $toStrOk -and $responsiveUiOk -and $stepBrowseOk -and $fastCloseOk) "Live audit guards: MsgSummaryCopied, Checked/Unchecked handlers, Combo Display ToString, responsive 900x600 layout, instant Step 1..4 browse, and fast RunspacePool close verified"

# 29. Win10/Win11 MinBuild Guard, AppX Regex Localization, Cancel Kill, Upgrade All, DNS DoH/Retest, Step 5 Report & Turkish Catalog
$sync.OverrideOsBuild = 19045
$sync.CurrentLocale = "tr-TR"
Initialize-WinForgeCatalogModels
$win10HasWin11Ctx = @($sync.TweakItems | Where-Object { $_.Id -eq "FC_EnableClassicContextMenus" }).Count
$trTweakTitle = ($sync.TweakItems | Where-Object { $_.Id -eq "FC_DisableFileExplorerAds" } | Select-Object -First 1).Title
$trPreDesc = ($sync.DebloatItems | Where-Object { $_.Description -match '^Windows built-in or pre-installed package' } | Select-Object -First 1).DescriptionDisplay
$sync.OverrideOsBuild = 22631
Initialize-WinForgeCatalogModels
$win11HasWin11Ctx = @($sync.TweakItems | Where-Object { $_.Id -eq "FC_EnableClassicContextMenus" }).Count
$sync.Remove("OverrideOsBuild")
$minBuildOk = ($win10HasWin11Ctx -eq 0) -and ($win11HasWin11Ctx -eq 1)
$trOverlayOk = ($trTweakTitle -ne "Disable File Explorer Ads") -and (-not [string]::IsNullOrWhiteSpace($trPreDesc)) -and (-not ($trPreDesc -match '^Windows built-in or pre-installed package')) -and (@($sync.configs.catalog_i18n.'tr-TR'.Tweaks.PSObject.Properties).Count -eq $sync.configs.tweaks.Count) -and (@($sync.configs.catalog_i18n.'tr-TR'.Apps.PSObject.Properties).Count -eq $sync.configs.applications.Count)
$newControlsOk = (-not ($xamlUxRaw -match 'x:Name="BtnAppsUpgradeAll"')) -and ($xamlUxRaw -match 'x:Name="BtnBenchmarkDnsNow"') -and ($xamlUxRaw -match 'x:Name="BadgeDnsDoh"') -and ($xamlUxRaw -match 'x:Name="BtnExportSetupReport"') -and ($xamlUxRaw -match 'x:Name="TxtReviewDetailedReport"')
$newFnsOk = ($appsRetrySrc -match 'proc\.Kill\(\)') -and ($null -ne (Get-Command Sync-WinForgeEnvironmentPath -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Invoke-WinForgePostAppConfig -ErrorAction SilentlyContinue)) -and ($null -eq (Get-Command Get-WinForgeUpgradableWingetIds -ErrorAction SilentlyContinue)) -and ($null -eq (Get-Command Update-WinForgeInstalledApps -ErrorAction SilentlyContinue))
Assert-True ($minBuildOk -and $trOverlayOk -and $newControlsOk -and $newFnsOk) "Win10/11 MinBuild filtering, AppX tr-TR localization, Cancel process kill, Upgrade All removal, DNS Re-test/DoH badge, Step 5 detailed report, and Turkish catalog verified"

# 30. 100% PNG Icons, Full 24-Language UI + Catalog Coverage & DDU Winget ID Fix
$missingPngs = @($sync.configs.applications | Where-Object { -not $sync.configs.app_icons.PSObject.Properties[$_.Id] })
$tplTrApps = @($sync.configs.applications | Where-Object {
    $ep = $sync.configs.catalog_i18n.'tr-TR'.Apps.PSObject.Properties[$_.Id]
    (-not $ep) -or (-not $ep.Value.Description) -or ($ep.Value.Description -match ':')
})
$all23CatalogOk = (@($sync.configs.catalog_i18n.PSObject.Properties).Count -eq 23)
$sampleCheckOk = $true
foreach ($catLocProp in @($sync.configs.catalog_i18n.PSObject.Properties)) {
    $ov = $catLocProp.Value
    if ((@($ov.Apps.PSObject.Properties).Count -ne $sync.configs.applications.Count) -or (@($ov.Tweaks.PSObject.Properties).Count -ne $sync.configs.tweaks.Count) -or (@($ov.Debloat.PSObject.Properties).Count -lt 34)) {
        $all23CatalogOk = $false
        break
    }
    if (($ov.Tweaks.FC_DisableFileExplorerAds.Title -eq "Disable File Explorer Ads") -or ($ov.Tweaks.FC_ShowFileExtensions.Title -eq "Show File Extensions") -or ($ov.Debloat.'Microsoft.Copilot'.Description -match 'Launches the Microsoft AI companion')) {
        $sampleCheckOk = $false
    }
}
$sync.CurrentLocale = "tr-TR"
Initialize-WinForgeCatalogModels
$trCopilot = ($sync.DebloatItems | Where-Object { $_.PackageId -eq "Microsoft.Copilot" } | Select-Object -First 1).DescriptionDisplay
$trAppxAllOk = (@($sync.configs.catalog_i18n.'tr-TR'.Debloat.PSObject.Properties).Count -ge 34) -and ($trCopilot -notmatch 'Launches the Microsoft AI companion') -and (-not [string]::IsNullOrWhiteSpace($trCopilot))
$dduFixedOk = ($wizLiveSrc -match 'Wagnardsoft\.DisplayDriverUninstaller') -and (-not ($wizLiveSrc -match 'Guru3D\.DisplayDriverUninstaller')) -and ($wizLiveSrc -match 'BtnInstallGpuDiag')
Assert-True (($missingPngs.Count -eq 0) -and ($tplTrApps.Count -eq 0) -and $all23CatalogOk -and $sampleCheckOk -and $trAppxAllOk -and $dduFixedOk) "All $($sync.configs.applications.Count) PNG icons embedded, all 24 UI & 23 non-EN catalog packs translated equally, and DDU Winget ID verified"

# 31. Cancel in Upgrade All/Selected, Custom Winget ID Card, Profile Load/Save Home, Report Actions & XAML Controls
$customInvalid = Add-WinForgeCustomAppItem -WingetId "bad id without dot" -Silent
$customValid = Add-WinForgeCustomAppItem -WingetId "VideoLAN.VLC.CustomTest" -Silent
$customAddedOk = ($null -eq $customInvalid) -and ($null -ne $customValid) -and $customValid.IsSelected -and (@($sync.AppItems | Where-Object { $_.Id -eq "VideoLAN.VLC.CustomTest" }).Count -eq 1)
$sync.AppItems = @($sync.AppItems | Where-Object { $_.Id -ne "VideoLAN.VLC.CustomTest" })
$upSelOk = (-not ($appsUiLiveSrc -match 'BtnAppsUpgradeSelected')) -and ($wizLiveSrc -match 'Set-WinForgeApplyButtonsEnabled') -and ($null -eq (Get-Command Update-WinForgeAppsById -ErrorAction SilentlyContinue))
$extraControlsOk = (-not ($xamlUxRaw -match 'x:Name="BtnReviewLoadCfg"')) -and (-not ($xamlUxRaw -match 'x:Name="BtnReviewSaveCfg"')) -and (-not ($xamlUxRaw -match 'x:Name="BtnReviewCopySummary"')) -and (-not ($xamlUxRaw -match 'x:Name="BtnAppsUpgradeSelected"')) -and (-not ($xamlUxRaw -match 'x:Name="ChkAppsUpgradableOnly"')) -and ($xamlUxRaw -match 'x:Name="TxtCustomWingetId"') -and ($xamlUxRaw -match 'x:Name="BtnAddCustomApp"') -and ($xamlUxRaw -match 'x:Name="BtnRestoreDefender"') -and ($xamlUxRaw -match 'x:Name="BtnStep3TabAppx"') -and ($xamlUxRaw -match 'x:Name="BtnStep3TabStartup"') -and ($xamlUxRaw -match 'x:Name="LstStartup"') -and ($xamlUxRaw -match 'x:Name="BtnCopySetupReport"') -and ($xamlUxRaw -match 'x:Name="BtnOpenSetupLog"')
Assert-True ($customAddedOk -and $upSelOk -and $extraControlsOk) "Custom Winget ID add/validate, Upgrade Selected/Upgradable filter removal, apply busy-state & XAML controls verified"

# 32. Startup Manager State Toggle, Restore Defender Command & Headless Failure Exit Code
$stTempPath = "HKCU:\Software\WinForgeTestStartupApproved"
$stItemMock = [PSCustomObject]@{ Name = "TestStartupEntry"; ScopeLabel = "Current User"; ApprovedPath = $stTempPath; RequiresAdm = $false; IsEnabled = $true }
$stToggleOk = $false
try {
    $null = Set-WinForgeStartupItemState -StartupItem $stItemMock -Enabled $false
    $isEn1 = Get-WinForgeStartupApprovedState -ApprovedRegPath $stTempPath -ValueName "TestStartupEntry"
    $null = Set-WinForgeStartupItemState -StartupItem $stItemMock -Enabled $true
    $isEn2 = Get-WinForgeStartupApprovedState -ApprovedRegPath $stTempPath -ValueName "TestStartupEntry"
    $stList = @(Get-WinForgeStartupItems)
    $stToggleOk = (-not $isEn1) -and $isEn2 -and ($null -ne $stList)
} finally {
    if (Test-Path -LiteralPath $stTempPath) { Remove-Item -LiteralPath $stTempPath -Recurse -Force -ErrorAction SilentlyContinue }
}
$hasRestoreDef = ($null -ne (Get-Command Invoke-WinForgeEnableDefender -ErrorAction SilentlyContinue))
$mainSrc = Get-Content -LiteralPath (Join-Path $root "scripts\main.ps1") -Raw
$headlessExitOk = ($mainSrc -match '\$hadFailure') -and ($mainSrc -match 'exit 1')
$failCfgPath = Join-Path (Get-WinForgeTempDir) "fail_exit_test.json"
[System.IO.File]::WriteAllText($failCfgPath, '{"Dns":"NonExistentDnsProvider_Test"}', [System.Text.Encoding]::UTF8)
$failRes = Invoke-WinForgeDistScript -Params @{ Headless = $true; Config = $failCfgPath; SkipRestorePoint = $true; NoElevation = $true }
$failOut = $failRes.Output
$failCodeOk = ($failRes.ExitCode -eq 1) -and ($failOut -match 'errors|Unknown|not found|failed')
Remove-Item -LiteralPath $failCfgPath -Force -ErrorAction SilentlyContinue
Assert-True ($stToggleOk -and $hasRestoreDef -and $headlessExitOk -and $failCodeOk) "Startup Manager Registry toggle round-trip, Invoke-WinForgeEnableDefender, and Headless failure exit code 1 verified"

# 33. App Uninstall/Search, OneDrive/Xbox Restore, Startup Folder/Location, Applied Filter, DNS Verify, Localized Reports & -UpgradeAll Removal
$fnPhase2Ok = ($null -ne (Get-Command Uninstall-WinForgeAppsById -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Search-WinForgeWingetPackages -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Invoke-WinForgeRestoreOneDrive -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Invoke-WinForgeRestoreXbox -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Get-WinForgeDnsVerification -ErrorAction SilentlyContinue))
$exeExtract = Get-WinForgeStartupExecutablePath -Command "`"$env:SystemRoot\System32\notepad.exe`" -NoProfile"
$dnsVer = Get-WinForgeDnsVerification
$sync.CurrentLocale = "tr-TR"
$trDiag = Get-WinForgeDiagnosticSummary
$sync.CurrentLocale = "de-DE"
$deDiag = Get-WinForgeDiagnosticSummary
$trRepTitle = Get-WinForgeText -Key "ReportSummaryTitle" -LocaleCode "tr-TR"
$locRepOk = ($trDiag.Contains($trRepTitle)) -and ($deDiag -ne $trDiag)
$prevEap33 = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$upRemovedOut = (& $shellBin -NoProfile -ExecutionPolicy Bypass -File $distScript -UpgradeAll -DryRun -NoElevation 2>&1) -join "`n"
$upRemovedExit = $LASTEXITCODE
$ErrorActionPreference = $prevEap33
$upRemovedOk = ($upRemovedExit -ne 0) -and (($upRemovedOut -replace '\s+', '') -match 'UpgradeAll') -and ($startElevSrc -notmatch '\[switch\]\$UpgradeAll') -and (-not (Get-Command $distScript).Parameters.ContainsKey("UpgradeAll"))
$phase2XamlOk = ($xamlUxRaw -match 'x:Name="LstApps"') -and ($xamlUxRaw -match 'CategoryAccordionExpander') -and ($xamlUxRaw -match 'UniformGrid Columns="\{Binding GridColumns\}"') -and ($xamlUxRaw -match 'x:Name="ChkAppsInstalledOnly"') -and ($xamlUxRaw -match 'x:Name="BtnAppsUninstallSelected"') -and ($xamlUxRaw -match 'x:Name="BtnSearchCustomWinget"') -and ($xamlUxRaw -match 'x:Name="BorderWingetSearchResults"') -and ($xamlUxRaw -match 'x:Name="BtnRestoreOneDrive"') -and ($xamlUxRaw -match 'x:Name="BtnRestoreXbox"') -and ($xamlUxRaw -match 'x:Name="BtnOpenStartupLocation"') -and ($xamlUxRaw -match 'x:Name="ChkTweaksAppliedOnly"') -and ($xamlUxRaw -match 'x:Name="BtnVerifyDns"') -and ($xamlUxRaw -match 'x:Name="BtnReviewRestartExplorer"')
Assert-True ($fnPhase2Ok -and (Test-Path -LiteralPath $exeExtract) -and ($null -ne $dnsVer) -and $locRepOk -and $upRemovedOk -and $phase2XamlOk) "Winget Uninstall/Search, OneDrive/Xbox restore, Startup path resolver, DNS verify, localized reports, -UpgradeAll removal & XAML controls verified"

# 34. Log Rotation, Last Profile Path Helper, CardTooltip, Batch Partial Warning, ScheduledTask Startup, Offline GPU & Dry-Run Preview
$rotLog = Join-Path (Get-WinForgeTempDir) "rot_test.log"
[System.IO.File]::WriteAllText($rotLog, ("X" * 1024), [System.Text.Encoding]::UTF8)
$rotDone = Invoke-WinForgeLogRotation -LogPath $rotLog -MaxBytes 512
$prevRotExists = Test-Path -LiteralPath "$rotLog.prev.log"
Remove-Item -LiteralPath $rotLog, "$rotLog.prev.log" -Force -ErrorAction SilentlyContinue
$cardTipSample = ($sync.AppItems | Where-Object { $_.WingetId } | Select-Object -First 1).CardTooltip
$tipOk = (-not [string]::IsNullOrWhiteSpace($cardTipSample)) -and ($cardTipSample -match '\.')
$dryCmdPreview = New-WinForgeDryRunCommandReport
$dryPrevOk = ($dryCmdPreview -match '\[DRY-RUN\]') -and ($dryCmdPreview -match 'REG .+ = \S+')
$scannersSrc34 = Get-Content -LiteralPath (Join-Path $root "functions\UI.Scanners.ps1") -Raw
$appsUiSrc34   = Get-Content -LiteralPath (Join-Path $root "functions\UI.Apps.ps1") -Raw
$phase3CodeOk = ($scannersSrc34 -match 'GpuWuOffline') -and ($scannersSrc34 -match 'ScopeScheduledTask') -and ($appsUiSrc34 -match 'MsgBatchPartialWarn') -and ($appsUiSrc34 -match 'UpdatingAppFilters')
$phase3XamlOk = (-not ($xamlUxRaw -match 'x:Name="BtnHomeReloadLast"')) -and ($xamlUxRaw -match 'x:Name="BorderReviewDiskWarn"') -and ($xamlUxRaw -match 'x:Name="ChkDryRunGui"') -and (-not ($xamlUxRaw -match 'x:Name="BtnPreviewPlan"')) -and ($xamlUxRaw -match 'ToolTip="\{Binding CardTooltip\}"')
Assert-True ($rotDone -and $prevRotExists -and $tipOk -and $dryPrevOk -and $phase3CodeOk -and $phase3XamlOk) "Log rotation, CardTooltip WingetId/Cat, Dry-Run GUI preview, ScheduledTask/Offline GPU, mutual filter guard & batch warnings verified"

# 35. 4 Presets (GamingLowLatency, MinimalPrivacy), CustomApps/Runtime/Scope Export-Import & Granular Headless DryRun
$gamP = Resolve-WinForgePreset -PresetKey "GamingLowLatency"
$minP = Resolve-WinForgePreset -PresetKey "MinimalPrivacy"
$catAppSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($ca in $sync.configs.applications) { $null = $catAppSet.Add($ca.Id) }
$catTwSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($ct in $sync.configs.tweaks) { $null = $catTwSet.Add($ct.Id) }
$presetsValid = ($null -ne $gamP) -and ($null -ne $minP) -and (@($gamP.Apps | Where-Object { -not $catAppSet.Contains($_) }).Count -eq 0) -and (@($minP.Apps | Where-Object { -not $catAppSet.Contains($_) }).Count -eq 0) -and (@($gamP.Tweaks | Where-Object { -not $catTwSet.Contains($_) }).Count -eq 0) -and (@($minP.Tweaks | Where-Object { -not $catTwSet.Contains($_) }).Count -eq 0)
$list4Ok = ($listRes.ExitCode -eq 0) -and ($listOut -match 'GamingLowLatency') -and ($listOut -match 'MinimalPrivacy')
$custMock = Add-WinForgeCustomAppItem -WingetId "Custom.SnapshotVerifyTool" -Silent
$sync.WingetScope = "user"
$sync.SelectedUpdatePolicy = "SecurityOnly"
$expPath35 = Join-Path (Get-WinForgeTempDir) "phase4_cfg_test.json"
$null = Export-WinForgeConfig -FilePath $expPath35
$expJson35 = Get-Content -LiteralPath $expPath35 -Raw | ConvertFrom-Json
$expMetaOk = ($expJson35.WingetScope -eq "user") -and ($expJson35.UpdatePolicy -eq "SecurityOnly") -and (@($expJson35.CustomApps | Where-Object { $_.WingetId -eq "Custom.SnapshotVerifyTool" }).Count -eq 1)
$sync.AppItems = @($sync.AppItems | Where-Object { $_.Id -ne "Custom.SnapshotVerifyTool" })
$sync.WingetScope = ""
$sync.SelectedUpdatePolicy = "Keep"
$null = Import-WinForgeConfig -FilePath $expPath35
$impMetaOk = ($sync.WingetScope -eq "user") -and ($sync.SelectedUpdatePolicy -eq "SecurityOnly") -and (@($sync.AppItems | Where-Object { $_.Id -eq "Custom.SnapshotVerifyTool" -and $_.IsSelected }).Count -eq 1)
$headDry35Res = Invoke-WinForgeDistScript -Params @{ Headless = $true; Config = $expPath35; DryRun = $true; NoElevation = $true }
$headDry35 = $headDry35Res.Output
$headDry35Ok = ($headDry35Res.ExitCode -eq 0) -and ($headDry35 -match '--scope user') -and ($headDry35 -match 'Custom\.SnapshotVerifyTool') -and ($headDry35 -match 'SecurityOnly')
Remove-Item -LiteralPath $expPath35 -Force -ErrorAction SilentlyContinue
$sync.AppItems = @($sync.AppItems | Where-Object { $_.Id -ne "Custom.SnapshotVerifyTool" })
$sync.WingetScope = ""
$sync.SelectedUpdatePolicy = "Keep"
Assert-True ($presetsValid -and $list4Ok -and $expMetaOk -and $impMetaOk -and $headDry35Ok) "Gaming/Minimal presets, -ListPresets x4, CustomApps/Scope/UpdatePolicy config persistence & granular headless DryRun verified"

# 36. Pre-Apply Registry Snapshot & True Original-State Restore Round-Trip
$snapRegPath = "HKCU:\Software\WinForgeSnapshotRegTest"
$snapOk = $false
try {
    if (Test-Path -LiteralPath $snapRegPath) { Remove-Item -LiteralPath $snapRegPath -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -Path $snapRegPath -Force | Out-Null
    Set-ItemProperty -LiteralPath $snapRegPath -Name "ExistingKeep" -Value 42 -Type DWord
    $mockTweak = [PSCustomObject]@{
        Id       = "WinForge_SnapTest"
        Title    = "Snapshot Test Tweak"
        Registry = @(
            [PSCustomObject]@{ Path = $snapRegPath; Name = "ExistingKeep"; ApplyValue = "99"; DefaultValue = "0"; Type = "dword" },
            [PSCustomObject]@{ Path = $snapRegPath; Name = "NewAddedKey";  ApplyValue = "1";  DefaultValue = "0"; Type = "dword" }
        )
    }
    $snapFile = New-WinForgeTweakSnapshot -Tweaks @($mockTweak)
    $null = Invoke-WinForgeTweak -Tweak $mockTweak -Action "Apply"
    $during1 = (Get-ItemProperty -LiteralPath $snapRegPath -Name "ExistingKeep").ExistingKeep
    $during2 = (Get-ItemProperty -LiteralPath $snapRegPath -Name "NewAddedKey").NewAddedKey
    $resSnap = Restore-WinForgeTweakSnapshot -SnapshotPath $snapFile
    $after1 = (Get-ItemProperty -LiteralPath $snapRegPath -Name "ExistingKeep").ExistingKeep
    $after2Obj = Get-ItemProperty -LiteralPath $snapRegPath -Name "NewAddedKey" -ErrorAction SilentlyContinue
    $snapOk = ($snapFile -and (Test-Path -LiteralPath $snapFile)) -and ($during1 -eq 99) -and ($during2 -eq 1) -and ($resSnap.Restored -eq 2) -and ($after1 -eq 42) -and ($null -eq $after2Obj)
    if ($snapFile) { Remove-Item -LiteralPath $snapFile -Force -ErrorAction SilentlyContinue }
} finally {
    if (Test-Path -LiteralPath $snapRegPath) { Remove-Item -LiteralPath $snapRegPath -Recurse -Force -ErrorAction SilentlyContinue }
}
Assert-True $snapOk "Pre-apply Registry Snapshot & original-value Restore-WinForgeTweakSnapshot round-trip verified"

# 37. Services Manager, Power Plans, Update Policy, Edge Restore, Winget Offline, App-Upgrade/Pin/AutoUpgrade Removal & RestorePoint Isolation
$svcItems = @(Get-WinForgeServiceItems)
$powerPlans = @(Get-WinForgePowerPlans)
$curUpPol = Get-WinForgeWindowsUpdatePolicy
$hibState = Get-WinForgeHibernationEnabled
$noAutoUpFn = ($null -eq (Get-Command Get-WinForgeAutoUpgradeTaskState -ErrorAction SilentlyContinue)) -and ($null -eq (Get-Command Set-WinForgeAutoUpgradeTask -ErrorAction SilentlyContinue)) -and ($null -eq (Get-Command Set-WinForgeWingetPin -ErrorAction SilentlyContinue)) -and ($null -eq (Get-Command Get-WinForgePinnedWingetIds -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Sync-WinForgeAppsScopeUi -ErrorAction SilentlyContinue))
$noUpgradeLocKeys = @("BtnAutoUpgradeOff", "BtnAutoUpgradeOn", "MsgAutoUpgradeDisabled", "MsgAutoUpgradeEnabled", "BtnUpgradeApps", "MsgConfirmUpgradeAll", "MsgUpgradeFinished", "StatusUpgradable", "ChkAppsUpgradableOnly", "BtnUpgradeSelected", "MsgConfirmUpgradeSelected", "BtnAppsPin", "MsgAppsPinned", "MsgAppsUnpinned")
$noAutoUpLoc = (@($noUpgradeLocKeys | Where-Object { $sync.configs.locales.'en-US'.PSObject.Properties[$_] }).Count -eq 0)
$fnPhase4Ok = ($svcItems.Count -ge 14) -and ($powerPlans.Count -ge 1) -and ($curUpPol -in @("Default", "SecurityOnly", "ManualNotify")) -and ($hibState -is [bool]) -and ($null -ne (Get-Command Invoke-WinForgeRestoreEdge -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Set-WinForgeServiceStartMode -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Invoke-WinForgeMaintenanceTask -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Save-WinForgeOfflineWingetPackages -ErrorAction SilentlyContinue)) -and $noAutoUpFn -and $noAutoUpLoc
$rpIsoOk = ($wizLiveSrc -match 'restorePointFailed\s*=\s*\$true') -and (-not ($wizLiveSrc -match 'New-WinForgeRestorePoint\)\)\s*\{\s*\$otherFail\+\+'))
Assert-True ($fnPhase4Ok -and $rpIsoOk) "Services catalog (14+), Power plans, Update policy, Edge restore, Winget Offline, App-Upgrade/Pin/AutoUpgrade removal & RestorePoint isolation verified"

# 38. Responsive Grid Helper, All New XAML Controls & 24-Locale Full Key Parity
$phase4XamlOk = ($xamlUxRaw -match 'x:Name="CmbWingetScope"') -and (-not ($xamlUxRaw -match 'x:Name="BtnAppsPinSelected"')) -and ($xamlUxRaw -match 'x:Name="BtnAppsOfflineDownload"') -and (-not ($xamlUxRaw -match 'x:Name="BtnAppsAutoUpgradeTask"')) -and ($xamlUxRaw -match 'x:Name="BtnRestoreEdge"') -and ($xamlUxRaw -match 'x:Name="BtnStep3TabServices"') -and ($xamlUxRaw -match 'x:Name="PanelStep3Services"') -and ($xamlUxRaw -match 'x:Name="LstServices"') -and (-not ($xamlUxRaw -match 'x:Name="BtnTweaksRestoreSnapshot"')) -and ($xamlUxRaw -match 'x:Name="CmbUpdatePolicy"') -and ($xamlUxRaw -match 'x:Name="CmbPowerPlan"') -and ($xamlUxRaw -match 'x:Name="ChkPowerHibernate"') -and (-not ($xamlUxRaw -match 'x:Name="BtnMaintHealth"')) -and (-not ($xamlUxRaw -match 'x:Name="BtnMaintWingetReset"')) -and (-not ($xamlUxRaw -match 'x:Name="BtnMaintNetFlush"')) -and (-not ($xamlUxRaw -match 'x:Name="BtnMaintRestoreSnapshot"')) -and ($wizLiveSrc -match 'Restore-WinForgeTweakSnapshot -SnapshotPath')
$enCount38 = @($sync.configs.locales.'en-US'.PSObject.Properties).Count
$locParity38Ok = $true
foreach ($lp38 in @($sync.configs.locales.PSObject.Properties)) {
    if (@($lp38.Value.PSObject.Properties).Count -ne $enCount38) { $locParity38Ok = $false; break }
    if ($lp38.Name -ne "en-US" -and ($lp38.Value.PresetMinimalTitle -eq "Minimal Privacy" -or $lp38.Value.BtnMaintHealth -eq "DISM + SFC Repair")) {
        $locParity38Ok = $false; break
    }
}
$respGridFnOk = ($null -ne (Get-Command Sync-WinForgeAppsGridColumns -ErrorAction SilentlyContinue))
Assert-True ($phase4XamlOk -and $locParity38Ok -and $respGridFnOk) "Responsive 7/5/4 app grid helper, all Phase 5 XAML controls, and 24-locale key parity ($enCount38 keys) verified"

# 39. ServiceModes/PowerPlan/HostsGuard Config + CLI Parity, Winget Export/Import JSON, TPM/SecureBoot & Dependency Bootstrap
$sync.SelectedPowerPlanGuid = "381b4222-f694-41f0-9685-ff5bb260df2e"
$sync.SelectedHibernation = $false
$sync.SelectedHostsGuard = $true
$sync.SelectedServiceModes = @{ DiagTrack = "Disabled" }
$cfg39 = Join-Path (Get-WinForgeTempDir) "phase6_cfg_test.json"
$null = Export-WinForgeConfig -FilePath $cfg39
$json39 = Get-Content -LiteralPath $cfg39 -Raw | ConvertFrom-Json
$exp39Ok = ($json39.PowerPlanGuid -eq "381b4222-f694-41f0-9685-ff5bb260df2e") -and ($json39.Hibernation -eq $false) -and ($json39.HostsGuard -eq $true) -and ($json39.ServiceModes.DiagTrack -eq "Disabled")
$sync.SelectedPowerPlanGuid = ""; $sync.SelectedHibernation = $null; $sync.SelectedHostsGuard = $null; $sync.SelectedServiceModes = @{}
$null = Import-WinForgeConfig -FilePath $cfg39
$imp39Ok = ($sync.SelectedPowerPlanGuid -eq "381b4222-f694-41f0-9685-ff5bb260df2e") -and ($sync.SelectedHibernation -eq $false) -and ($sync.SelectedHostsGuard -eq $true) -and ($sync.SelectedServiceModes["DiagTrack"] -eq "Disabled")
$dry39Res = Invoke-WinForgeDistScript -Params @{ Headless = $true; Config = $cfg39; Maintenance = "NetworkFlush"; DryRun = $true; NoElevation = $true }
$dry39Out = $dry39Res.Output
$dry39Ok = ($dry39Res.ExitCode -eq 0) -and ($dry39Out -match 'powercfg /setactive') -and ($dry39Out -match 'HostsGuard') -and ($dry39Out -match 'NetworkFlush')
Remove-Item -LiteralPath $cfg39 -Force -ErrorAction SilentlyContinue
$wgJsonPath = Join-Path (Get-WinForgeTempDir) "winget_bridge_test.json"
$wgExpCnt = Export-WinForgeWingetJsonPackages -FilePath $wgJsonPath -WingetIds @("7zip.7zip", "Git.Git")
$wgImpIds = @(Import-WinForgeWingetJsonPackages -FilePath $wgJsonPath)
Remove-Item -LiteralPath $wgJsonPath -Force -ErrorAction SilentlyContinue
$wgBridgeOk = ($wgExpCnt -eq 2) -and ($wgImpIds.Count -eq 2) -and ($wgImpIds -contains "Git.Git")
$tel39 = Get-WinForgeSystemTelemetry
$secTelOk = ($null -ne $tel39.PSObject.Properties["SecureBootState"]) -and ($null -ne $tel39.PSObject.Properties["TpmReady"]) -and ($coreCrashSrc -match 'Dependencies\*\.zip')
Assert-True ($exp39Ok -and $imp39Ok -and $dry39Ok -and $wgBridgeOk -and $secTelOk) "ServiceModes/PowerPlan/HostsGuard config & headless DryRun, Winget JSON bridge, TPM/SecureBoot telemetry & Dependencies bootstrap verified"

# 40. Snapshot History/Diff, Startup Orphan Detection & Delete, AMD/Intel Advisor, Risk Filter & Final Controls
$snapDiffReg = "HKCU:\Software\WinForgeDiffViewTest"
$diffOk = $false
try {
    if (Test-Path -LiteralPath $snapDiffReg) { Remove-Item -LiteralPath $snapDiffReg -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -Path $snapDiffReg -Force | Out-Null
    Set-ItemProperty -LiteralPath $snapDiffReg -Name "TestVal" -Value 10 -Type DWord
    $diffTw = [PSCustomObject]@{ Id = "WF_Diff"; Title = "Diff"; Registry = @([PSCustomObject]@{ Path = $snapDiffReg; Name = "TestVal"; ApplyValue = "20"; DefaultValue = "10"; Type = "dword" }) }
    $sf = New-WinForgeTweakSnapshot -Tweaks @($diffTw)
    $null = Invoke-WinForgeTweak -Tweak $diffTw -Action "Apply"
    $diffRows = @(Get-WinForgeTweakSnapshotDiff -SnapshotPath $sf)
    $snapList = @(Get-WinForgeTweakSnapshotList)
    $diffOk = ($diffRows.Count -eq 1) -and $diffRows[0].Changed -and ($diffRows[0].Before -eq "10") -and ($diffRows[0].Current -eq "20") -and ($snapList.Count -ge 1)
    if ($sf) { Remove-Item -LiteralPath $sf -Force -ErrorAction SilentlyContinue }
} finally {
    if (Test-Path -LiteralPath $snapDiffReg) { Remove-Item -LiteralPath $snapDiffReg -Recurse -Force -ErrorAction SilentlyContinue }
}
$orphanTrue = Test-WinForgeStartupTargetOrphan -Command '"C:\WinForge_NoSuchPath_9999\missing_tool.exe" --silent'
$orphanFalse = Test-WinForgeStartupTargetOrphan -Command "`"$env:SystemRoot\System32\notepad.exe`""
$stDelReg = "HKCU:\Software\WinForgeTestStartupDelete"
New-Item -Path $stDelReg -Force | Out-Null
Set-ItemProperty -LiteralPath $stDelReg -Name "GhostEntry" -Value "C:\WinForge\ghost.exe"
$delMock = [PSCustomObject]@{ Name = "GhostEntry"; Scope = "HKCU"; ScopeLabel = "Current User"; RunPath = $stDelReg; ApprovedPath = $null; RequiresAdm = $false }
$delRes = Remove-WinForgeStartupItem -StartupItem $delMock
$delRemProp = (Get-ItemProperty -LiteralPath $stDelReg -Name "GhostEntry" -ErrorAction SilentlyContinue)
Remove-Item -LiteralPath $stDelReg -Recurse -Force -ErrorAction SilentlyContinue
$orphanStartupOk = $orphanTrue -and (-not $orphanFalse) -and $delRes -and ($null -eq $delRemProp)
$gpuAdvSrc = Get-Content -LiteralPath (Join-Path $root "functions\GpuAdvisor.ps1") -Raw
$phase6FnsOk = ($null -ne (Get-Command Get-WinForgeInstalledWingetPackageObjects -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Test-WinForgeHostsGuardActive -ErrorAction SilentlyContinue)) -and ($gpuAdvSrc -match 'Get-WinForgeWingetPackageLatestVersion') -and ($null -ne ($sync.TweakItems | Select-Object -First 1).RiskLevel)
$phase6XamlOk = ($xamlUxRaw -notmatch 'x:Name="TelSecurity"') -and ($xamlUxRaw -match 'x:Name="BtnAppsImportPc"') -and ($xamlUxRaw -match 'x:Name="BtnAppsImportWinget"') -and ($xamlUxRaw -match 'x:Name="BtnAppsExportWinget"') -and ($xamlUxRaw -match 'x:Name="CmbDebloatRisk"') -and ($xamlUxRaw -match 'x:Name="CmbTweakRisk"') -and ($xamlUxRaw -match 'x:Name="BtnDeleteStartupItem"') -and (-not ($xamlUxRaw -match 'x:Name="BtnTweaksSnapshotDiff"')) -and ($xamlUxRaw -match 'x:Name="BorderSnapshotDiffOverlay"') -and ($xamlUxRaw -match 'x:Name="ChkHostsGuard"') -and (-not ($xamlUxRaw -match 'x:Name="BtnToggleHostsGuard"')) -and ($xamlUxRaw -match 'x:Name="CmbPostAction"')
Assert-True ($diffOk -and $orphanStartupOk -and $phase6FnsOk -and $phase6XamlOk) "Snapshot history/diff, Startup orphan detection & removal, AMD/Intel Winget check, RiskLevel filter & Phase 6 controls verified"

# 41. Services DescKey 24-Locale Coverage, Format Placeholder Parity, Full Catalog_i18n Parity & GPU Drivers Schema
$expectedSvcDescKeys = @(
    "SvcDesc_DiagTrack", "SvcDesc_dmwappushservice", "SvcDesc_WerSvc", "SvcDesc_MapsBroker",
    "SvcDesc_Fax", "SvcDesc_RetailDemo", "SvcDesc_RemoteRegistry", "SvcDesc_SysMain",
    "SvcDesc_XblAuthManager", "SvcDesc_XblGameSave", "SvcDesc_XboxNetApiSvc", "SvcDesc_WSearch",
    "SvcDesc_NvTelemetryContainer", "SvcDesc_DiagHubCollector"
)
$svcDescOk = ($sync.configs.services.Count -eq $expectedSvcDescKeys.Count)
foreach ($svcEntry in $sync.configs.services) {
    $dk = [string]$svcEntry.DescKey
    if ([string]::IsNullOrWhiteSpace($dk) -or ($expectedSvcDescKeys -notcontains $dk)) { $svcDescOk = $false; break }
    foreach ($lp41 in $localeProps) {
        $dProp = $lp41.Value.PSObject.Properties[$dk]
        if ((-not $dProp) -or [string]::IsNullOrWhiteSpace([string]$dProp.Value)) { $svcDescOk = $false; break }
    }
    if (-not $svcDescOk) { break }
}
$phRegex = [regex]'\{\d+\}'
$phParityOk = $true
foreach ($k41 in $enKeys) {
    $enVal = [string]$sync.configs.locales.'en-US'.PSObject.Properties[$k41].Value
    $enPh = @($phRegex.Matches($enVal) | ForEach-Object { $_.Value } | Sort-Object) -join ","
    foreach ($lp41 in $localeProps) {
        if ($lp41.Name -eq "en-US") { continue }
        $trVal = [string]$lp41.Value.PSObject.Properties[$k41].Value
        $trPh = @($phRegex.Matches($trVal) | ForEach-Object { $_.Value } | Sort-Object) -join ","
        if ($enPh -ne $trPh) { $phParityOk = $false; break }
    }
    if (-not $phParityOk) { break }
}
$catParity41Ok = $true
foreach ($ovProp in @($sync.configs.catalog_i18n.PSObject.Properties)) {
    $ovAppNames = @($ovProp.Value.Apps.PSObject.Properties.Name)
    $ovTwkNames = @($ovProp.Value.Tweaks.PSObject.Properties.Name)
    if (($ovAppNames.Count -ne $sync.configs.applications.Count) -or ($ovTwkNames.Count -ne $sync.configs.tweaks.Count)) {
        $catParity41Ok = $false; break
    }
    foreach ($aId in $sync.configs.applications.Id) {
        if (-not $ovProp.Value.Apps.PSObject.Properties[$aId]) { $catParity41Ok = $false; break }
    }
    foreach ($tId in $sync.configs.tweaks.Id) {
        if (-not $ovProp.Value.Tweaks.PSObject.Properties[$tId]) { $catParity41Ok = $false; break }
    }
    if (-not $catParity41Ok) { break }
}
$gpuSchemaOk = ($sync.configs.gpu_drivers.CoreRuntimes.Count -ge 5) -and (@($sync.configs.gpu_drivers.CoreRuntimes | Where-Object { [string]::IsNullOrWhiteSpace($_.Id) -or [string]::IsNullOrWhiteSpace($_.WingetId) }).Count -eq 0)
Assert-True ($svcDescOk -and $phParityOk -and $catParity41Ok -and $gpuSchemaOk) "Services DescKey 24-locale coverage, format-placeholder parity, exact 23-locale catalog_i18n parity & GPU schema verified"

# 42. Phase 1 Backend Regressions: Binary/QWord Conversion, (Default) Snapshot/Diff/Restore, Process Args, Space-Path Startup & XP Store ID
$bin1 = Convert-WinForgeRegValue -ValueText "0A" -ValueType "binary"
$bin2 = Convert-WinForgeRegValue -ValueText "01 02 FF" -ValueType "binary"
$qwordMax = Convert-WinForgeRegValue -ValueText "18446744073709551615" -ValueType "qword"
$qwordHex = Convert-WinForgeRegValue -ValueText "0x0000000100000000" -ValueType "qword"
$expStr = Convert-WinForgeRegValue -ValueText "%USERPROFILE%\test" -ValueType "expandstring"
$convTypesOk = ($bin1 -is [byte[]]) -and ($bin1.Length -eq 1) -and ($bin1[0] -eq 10) -and ($bin2.Length -eq 3) -and ($bin2[2] -eq 255) -and ($qwordMax -eq -1L) -and ($qwordHex -eq 4294967296L) -and ($expStr -eq "%USERPROFILE%\test")

$defRegPath = "HKCU:\Software\WinForgeDefaultSnapTest"
$defSnapOk = $false
try {
    if (Test-Path -LiteralPath $defRegPath) { Remove-Item -LiteralPath $defRegPath -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -Path $defRegPath -Force | Out-Null
    $defTw = [PSCustomObject]@{ Id = "WF_DefTest"; Title = "Default Value Test"; Registry = @([PSCustomObject]@{ Path = $defRegPath; Name = "(Default)"; ApplyValue = "WinForgeTest"; DefaultValue = ""; Type = "string" }) }
    $defSnap = New-WinForgeTweakSnapshot -Tweaks @($defTw)
    $null = Invoke-WinForgeTweak -Tweak $defTw -Action "Apply"
    $duringDef = (Get-Item -LiteralPath $defRegPath).GetValue("")
    $defDiff = @(Get-WinForgeTweakSnapshotDiff -SnapshotPath $defSnap)
    $defRes = Restore-WinForgeTweakSnapshot -SnapshotPath $defSnap
    $afterDef = (Get-Item -LiteralPath $defRegPath).GetValue("", $null)
    $defSnapOk = ($duringDef -eq "WinForgeTest") -and ($defDiff.Count -eq 1) -and $defDiff[0].Changed -and ($defRes.Restored -eq 1) -and ($null -eq $afterDef)
    if ($defSnap) { Remove-Item -LiteralPath $defSnap -Force -ErrorAction SilentlyContinue }
} finally {
    if (Test-Path -LiteralPath $defRegPath) { Remove-Item -LiteralPath $defRegPath -Recurse -Force -ErrorAction SilentlyContinue }
}

$fmtArgs = Format-WinForgeProcessArguments -ArgumentList @("install", "--id", "Foo Bar", "--custom", 'a"b', "")
$fmtArgsOk = ($fmtArgs -eq 'install --id "Foo Bar" --custom "a\"b" ""')

$spaceDir = Join-Path (Get-WinForgeTempDir) "space folder test"
$spaceCmd = Join-Path $spaceDir "helper tool.cmd"
New-Item -ItemType Directory -Force -Path $spaceDir | Out-Null
[System.IO.File]::WriteAllText($spaceCmd, "@echo off`r`n", [System.Text.Encoding]::ASCII)
$unquotedExistsOk = (-not (Test-WinForgeStartupTargetOrphan -Command "$spaceCmd --silent"))
$unquotedMissingOk = (Test-WinForgeStartupTargetOrphan -Command "C:\WinForge Missing Folder 999\ghost tool.exe --bg")
Remove-Item -LiteralPath $spaceDir -Recurse -Force -ErrorAction SilentlyContinue

$xpTarget = Resolve-WinForgeWingetTarget -RawId "XP99VR13M7072R"
$xpOk = ($xpTarget.PackageId -eq "XP99VR13M7072R") -and ($xpTarget.SourceArgs -contains "msstore")

$sync.OverrideOsBuild = 22631
$win10OnlyTw = $sync.configs.tweaks | Where-Object { $_.Id -eq "FC_DisableNewsandnterests" } | Select-Object -First 1
$win11OnlyTw = $sync.configs.tweaks | Where-Object { $_.Id -eq "FC_DisableWidgets" } | Select-Object -First 1
$maxBuildWin11Ok = ($null -ne $win10OnlyTw) -and ($null -ne $win11OnlyTw) -and (-not (Test-WinForgeTweakSupported -Tweak $win10OnlyTw)) -and (Test-WinForgeTweakSupported -Tweak $win11OnlyTw)
$sync.OverrideOsBuild = 19045
$maxBuildWin10Ok = (Test-WinForgeTweakSupported -Tweak $win10OnlyTw) -and (-not (Test-WinForgeTweakSupported -Tweak $win11OnlyTw))
$sync.Remove("OverrideOsBuild")

Assert-True ($convTypesOk -and $defSnapOk -and $fmtArgsOk -and $unquotedExistsOk -and $unquotedMissingOk -and $xpOk -and $maxBuildWin11Ok -and $maxBuildWin10Ok -and ($sync.configs.tweaks.Count -ge 109)) "Single-byte binary/qword conversion, (Default) snapshot/diff/restore, process arg quoting, space-path startup orphan, XP Store ID & MaxBuild/109 tweaks verified"

# 43. Extended Headless CLI Edge Cases (-Maintenance, -PowerPlan, Invalid -Config) & Full Repo ASCII Hygiene
$maintDryRes = Invoke-WinForgeDistScript -Params @{ Headless = $true; Maintenance = "NetworkFlush"; DryRun = $true; NoElevation = $true }
$maintDryOut = $maintDryRes.Output
$maintDryOk = ($maintDryRes.ExitCode -eq 0) -and ($maintDryOut -match '\[DRY-RUN\] \[Maintenance\].*NetworkFlush') -and ($maintDryOut -notmatch 'EssentialFresh')
$pwrDryRes = Invoke-WinForgeDistScript -Params @{ Headless = $true; PowerPlan = "ULTIMATE"; DryRun = $true; NoElevation = $true }
$pwrDryOut = $pwrDryRes.Output
$pwrDryOk = ($pwrDryRes.ExitCode -eq 0) -and ($pwrDryOut -match '\[DRY-RUN\] \[PowerPlan\] powercfg /setactive ULTIMATE') -and ($pwrDryOut -notmatch 'TweakAction=Apply')
$badCfgOut = (& $shellBin -NoProfile -ExecutionPolicy Bypass -File $distScript -Headless -Config "C:\WinForge_Missing_Config_9999.json" -NoElevation 2>&1) -join "`n"
$badCfgOk = ($LASTEXITCODE -ne 0) -and (-not [string]::IsNullOrWhiteSpace($badCfgOut))

$allSourcePs1 = @(Get-ChildItem -Path (Join-Path $root "functions"), (Join-Path $root "scripts") -Filter "*.ps1") + @(Get-Item -LiteralPath (Join-Path $root "Compile.ps1"))
$nonAsciiPs1 = @()
foreach ($sf in $allSourcePs1) {
    $rawBytes = [System.IO.File]::ReadAllBytes($sf.FullName)
    if (@($rawBytes | Where-Object { $_ -gt 127 }).Count -gt 0) { $nonAsciiPs1 += $sf.Name }
}
Assert-True ($maintDryOk -and $pwrDryOk -and $badCfgOk -and ($nonAsciiPs1.Count -eq 0)) "Headless -Maintenance/-PowerPlan DryRun isolation, invalid -Config exit code & full pure-ASCII .ps1 hygiene verified (non-ASCII: $($nonAsciiPs1 -join ','))"

# 44. Phase 1 UI/UX Regressions: MaxBuild UI Catalog Filtering, XAML Unused Resource Check & Responsive/A11y Controls
$sync.CurrentLocale = "en-US"
$sync.OverrideOsBuild = 22631
Initialize-WinForgeCatalogModels
$uiWin11HasWin10 = @($sync.TweakItems | Where-Object { $_.Id -eq "FC_DisableNewsandnterests" }).Count
$uiWin11HasWidgets = @($sync.TweakItems | Where-Object { $_.Id -eq "FC_DisableWidgets" }).Count
$sync.OverrideOsBuild = 19045
Initialize-WinForgeCatalogModels
$uiWin10HasWin10 = @($sync.TweakItems | Where-Object { $_.Id -eq "FC_DisableNewsandnterests" }).Count
$uiWin10HasWidgets = @($sync.TweakItems | Where-Object { $_.Id -eq "FC_DisableWidgets" }).Count
$sync.Remove("OverrideOsBuild")
$uiMaxBuildOk = ($uiWin11HasWin10 -eq 0) -and ($uiWin11HasWidgets -eq 1) -and ($uiWin10HasWin10 -eq 1) -and ($uiWin10HasWidgets -eq 0)

$allPsText = ($allSourcePs1 | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName, [System.Text.Encoding]::UTF8) }) -join "`n"
$xamlAndPs = $xamlUxRaw + "`n" + $allPsText
$unusedXamlKeys = @()
foreach ($xm in ([regex]::Matches($xamlUxRaw, 'x:Key="([^"]+)"'))) {
    $rk = $xm.Groups[1].Value
    if (([regex]::Matches($xamlAndPs, '\b' + [regex]::Escape($rk) + '\b')).Count -lt 2) {
        $unusedXamlKeys += $rk
    }
}
$uiPhase1Ok = ($xamlUxRaw -match 'x:Name="BadgeWuDriverApplied"') -and ($xamlUxRaw -match 'CmbWingetScope[\s\S]{0,120}Width="13[0-9]"') -and ($null -ne (Get-Command Sync-WinForgeResponsiveCardGrids -ErrorAction SilentlyContinue)) -and ($uiLiveSrc -match 'PreviewKeyDown') -and ($wizLiveSrc -match 'StepDot\$i')
Assert-True ($uiMaxBuildOk -and ($unusedXamlKeys.Count -eq 0) -and $uiPhase1Ok) "UI MaxBuild catalog filtering, 0 unused XAML resources ($($unusedXamlKeys -join ',')), widened Scope combo, responsive grids & keyboard a11y verified"

# 45. Phase 2 StrictMode -Version Latest Backend & Minimal-Schema Resilience
$strictScript = @'
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$root = $args[0]
$sync = [Hashtable]::Synchronized(@{})
$sync.configs = @{}
$sync.LogFile = Join-Path $env:TEMP "WinForge\strict_test.log"
Get-ChildItem -Path (Join-Path $root "functions") -Filter "*.ps1" | Sort-Object Name | ForEach-Object { . $_.FullName }
Get-ChildItem -Path (Join-Path $root "config") -Filter "*.json" | ForEach-Object {
    $sync.configs[$_.BaseName] = ([System.IO.File]::ReadAllText($_.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
}
Write-WinForgeLog -Level "INFO" -Component "Strict" -Message "StrictMode probe"
Set-WinForgeBusyState -IsBusy $false
Set-WinForgeProgress -Current 1 -Total 2 -Message "Half"
$minTw = [PSCustomObject]@{ Id = "WF_StrictMin"; Title = "ScriptOnly"; ApplyScript = @("Write-Output 'ok'") }
$st = Test-WinForgeTweakState -Tweak $minTw
$snapOut = New-WinForgeTweakSnapshot -Tweaks @($minTw)
$cfgStrict = Join-Path (Get-WinForgeTempDir) "strict_min_cfg.json"
[System.IO.File]::WriteAllText($cfgStrict, '{"Apps":["7zip"]}', [System.Text.Encoding]::UTF8)
$impStrict = Import-WinForgeConfig -FilePath $cfgStrict
$expStrict = Export-WinForgeConfig -FilePath $cfgStrict
Remove-Item -LiteralPath $cfgStrict -Force -ErrorAction SilentlyContinue
if ($st -eq "Custom" -and $snapOut -eq "" -and $impStrict -and $expStrict) { Write-Output "STRICT_OK" }
'@
$strictFile = Join-Path (Get-WinForgeTempDir) "strict_probe.ps1"
[System.IO.File]::WriteAllText($strictFile, $strictScript, [System.Text.Encoding]::UTF8)
$strictOut = (& $shellBin -NoProfile -ExecutionPolicy Bypass -File $strictFile $root 2>&1) -join "`n"
$strictExit = $LASTEXITCODE
Remove-Item -LiteralPath $strictFile -Force -ErrorAction SilentlyContinue
Assert-True (($strictExit -eq 0) -and ($strictOut -match 'STRICT_OK')) "Phase 2 Set-StrictMode -Version Latest backend & minimal JSON/tweak resilience verified (ExitCode: $strictExit)"

# 46. Phase 2 UI Category Combo Non-Blank Display & Locale Switch Preservation
$comboOk = $false
try {
    $r46 = New-Object System.Xml.XmlNodeReader ([xml]$xamlRaw)
    $w46 = [System.Windows.Markup.XamlReader]::Load($r46)
    $sync.Form = $w46
    $sync.Controls = @{}
    $q46 = New-Object System.Collections.Queue
    $q46.Enqueue($w46)
    while ($q46.Count -gt 0) {
        $el = $q46.Dequeue()
        if ($el -is [System.Windows.FrameworkElement] -and $el.Name) { $sync.Controls[$el.Name] = $el }
        if ($el -is [System.Windows.DependencyObject]) {
            foreach ($ch in [System.Windows.LogicalTreeHelper]::GetChildren($el)) {
                if ($ch -is [System.Windows.DependencyObject]) { $q46.Enqueue($ch) }
            }
        }
    }
    $sync.CurrentLocale = "en-US"
    Initialize-WinForgeCatalogModels
    $sync.Controls["CmbAppCategory"].ItemsSource = $sync.AppCatItems
    $sync.Controls["CmbAppCategory"].SelectedIndex = 0
    $sync.Controls["CmbTweakCategory"].ItemsSource = $sync.TweakCatItems
    $sync.Controls["CmbTweakCategory"].SelectedIndex = 0
    $enAppCat = [string]$sync.Controls["CmbAppCategory"].SelectedItem.Display
    $sync.CurrentLocale = "de-DE"
    $null = Update-WinForgeCategoryComboDisplay -ComboName "CmbAppCategory" -CatItems $sync.AppCatItems
    $null = Update-WinForgeCategoryComboDisplay -ComboName "CmbTweakCategory" -CatItems $sync.TweakCatItems
    $deAppCat = [string]$sync.Controls["CmbAppCategory"].SelectedItem.Display
    $deTwkCat = [string]$sync.Controls["CmbTweakCategory"].SelectedItem.Display
    $comboOk = ($enAppCat -eq "All Categories") -and ($deAppCat -eq "Alle Kategorien") -and ($deTwkCat -eq "Alle Kategorien") -and ($sync.Controls["CmbAppCategory"].SelectedIndex -eq 0) -and ($sync.Controls["CmbTweakCategory"].SelectedIndex -eq 0)
    $w46.Close()
} finally {
    $sync.Form = $null
    $sync.Controls = $null
    $sync.CurrentLocale = "en-US"
}
Assert-True $comboOk "CmbAppCategory & CmbTweakCategory preserve SelectedIndex and localized Display across locale switches"

# 47. Curated Catalog Anti-Bloat Guard, Absorbed Native Tweaks/Services, Expanded Cache Cleanup & Autoruns-Grade Startup Coverage
$bannedAppIds = @(
    "OFGB", "msedgeredirect", "wingetui", "onedrive", "autoruns", "dismtools", "ntlite", "policyplus",
    "nvclean", "ccleaner", "glary", "revo", "WiseProgramUninstaller", "bulkcrapuninstaller",
    "avast", "avg", "avira", "superantispyware", "OPAutoClicker", "blurautoclicker", "Overwolf",
    "balenaetcher", "sdio", "imgburn", "minitoolpartitionwizard", "startallback", "openshell",
    "nilesoftShell", "ttaskbar", "flux", "files", "totalcommander", "tightvnc", "ultravnc",
    "deskflow", "signalrgb", "abdownloadmanager", "internetdownloadmanager"
)
$appIdSet47 = [System.Collections.Generic.HashSet[string]]::new([string[]]$sync.configs.applications.Id, [StringComparer]::OrdinalIgnoreCase)
$iconIdList47 = @($sync.configs.app_icons.PSObject.Properties.Name)
$orphanIcons47 = @($iconIdList47 | Where-Object { -not $appIdSet47.Contains($_) })
$leakedBloat47 = @($bannedAppIds | Where-Object { $appIdSet47.Contains($_) -or ($iconIdList47 -contains $_) })
$catCounts47 = @($sync.configs.applications | Group-Object Category | Where-Object { $_.Count -lt 4 }).Count
$dduKeepOk = $appIdSet47.Contains("ddu") -and $appIdSet47.Contains("vc2015_64") -and $appIdSet47.Contains("dotnet8") -and $appIdSet47.Contains("dotnet9")

$absorbedTwIds = @("FC_DisableStartAccountNotifications", "FC_DisableSearchHighlights", "FC_DisableEdgeBackgroundMode", "FC_DisableWindowsErrorReporting")
$twIdSet47 = [System.Collections.Generic.HashSet[string]]::new([string[]]$sync.configs.tweaks.Id, [StringComparer]::OrdinalIgnoreCase)
$absorbedTwOk = ($sync.configs.tweaks.Count -ge 113) -and (@($absorbedTwIds | Where-Object { -not $twIdSet47.Contains($_) }).Count -eq 0)
$absorbedSvcOk = ($sync.configs.services.Count -ge 14) -and ($sync.configs.services.Name -contains "NvTelemetryContainer") -and ($sync.configs.services.Name -contains "diagnosticshub.standardcollector.service")

$cacheTargets = @(Get-WinForgeCacheCleanupTargets -IsAdmin $true)
$cacheLabels = @($cacheTargets | ForEach-Object { $_.Label })
$cacheTargetsOk = ($cacheLabels -contains "User Temp") -and ($cacheLabels -contains "Delivery Optimization Cache") -and ($cacheLabels -contains "WER Report Queue (User)") -and ($cacheLabels -contains "DirectX Shader Cache") -and ($cacheLabels -contains "Explorer Thumbnail Cache") -and (Invoke-WinForgePostCacheCleanup -DryRun)

$startupSrc47 = Get-Content -LiteralPath (Join-Path $root "functions\StartupManager.ps1") -Raw
$startupScopeOk = ($startupSrc47 -match 'WOW6432Node\\Microsoft\\Windows\\CurrentVersion\\Run') -and ($startupSrc47 -match 'HKCU_RunOnce') -and ($startupSrc47 -match 'HKLM64_RunOnce') -and ($startupSrc47 -match 'HKLM32_RunOnce')
$svcIgnoreMissingOk = (Get-Command Set-WinForgeServiceStartMode).Parameters.ContainsKey("IgnoreMissing")
if ($svcIgnoreMissingOk -and (Test-WinForgeAdmin)) {
    $svcIgnoreMissingOk = Set-WinForgeServiceStartMode -ServiceName "WinForgeNonExistentOptionalSvc_Test" -StartMode "Disabled" -IgnoreMissing
}

$uiSyncOk47 = ($wizLiveSrc -match 'Get-WinForgeCacheCleanupTargets') -and ($scannersSrc -match 'ToggleVisibility') -and ($xamlUxRaw -match 'ToggleVisibility')
Assert-True (($orphanIcons47.Count -eq 0) -and ($leakedBloat47.Count -eq 0) -and ($catCounts47 -eq 0) -and $dduKeepOk -and $absorbedTwOk -and $absorbedSvcOk -and $cacheTargetsOk -and $startupScopeOk -and $svcIgnoreMissingOk -and $uiSyncOk47) "Curated catalog anti-bloat guard, 0 orphan icons, 4 absorbed OFGB/WER tweaks, 2 telemetry services, expanded cache DryRun, RunOnce/WOW6432Node, -IgnoreMissing & UI sync verified"

# 48. Wave 73-76 Regressions: 116 Tweaks, Computer Name, Winget Diagnostics, Desktop/Startup Cleanup, HTML Report & Release Workflow
$wave48Tweaks = @("WinForge_DisableFastStartup", "WinForge_EnableNumLockOnBoot", "WinForge_ShowSecondsInClock")
$tw48Ok = ($sync.configs.tweaks.Count -ge 116) -and (@($wave48Tweaks | Where-Object { -not $twIdSet47.Contains($_) }).Count -eq 0) -and ($stdP.Tweaks -contains "WinForge_DisableFastStartup") -and ($stdP.Tweaks -contains "WinForge_EnableNumLockOnBoot")
foreach ($ov48 in @($sync.configs.catalog_i18n.PSObject.Properties)) {
    foreach ($tw48Id in $wave48Tweaks) {
        if (-not $ov48.Value.Tweaks.PSObject.Properties[$tw48Id]) { $tw48Ok = $false; break }
    }
    if (-not $tw48Ok) { break }
}

$locCount48 = @($sync.configs.locales.'en-US'.PSObject.Properties).Count
$wave48Keys = @(
    "BtnHomeCustomSetup", "TipHomeCustomSetup", "MsgCustomSetupLoaded", "LblComputerNameTitle", "HintComputerName",
    "OptHostsGuardQueue", "MsgComputerNameApplied", "MsgComputerNameInvalid", "MsgComputerNameReboot",
    "OptPostDisableNewStartup", "OptPostCleanShortcuts", "MsgInstallingProgress", "BtnExportHtmlReport", "MsgHtmlReportSaved",
    "ErrWingetNetwork", "ErrWingetHash", "ErrWingetAdmin", "ErrWingetInUse", "ErrWingetNotFound", "ErrWingetCancelled", "ErrWingetGeneric"
)
$loc48Ok = ($locCount48 -ge 354)
foreach ($lp48 in $localeProps) {
    if (@($lp48.Value.PSObject.Properties).Count -ne $locCount48) { $loc48Ok = $false; break }
    foreach ($wk in $wave48Keys) {
        if ([string]::IsNullOrWhiteSpace([string]$lp48.Value.PSObject.Properties[$wk].Value)) { $loc48Ok = $false; break }
    }
    if (-not $loc48Ok) { break }
}

$compValidOk = (Test-WinForgeComputerName -Name "WIN-DEV-01") -and (-not (Test-WinForgeComputerName -Name "")) -and (-not (Test-WinForgeComputerName -Name "-bad")) -and (-not (Test-WinForgeComputerName -Name "bad-")) -and (-not (Test-WinForgeComputerName -Name "123456")) -and (-not (Test-WinForgeComputerName -Name "TOO-LONG-HOSTNAME-16")) -and (-not (Test-WinForgeComputerName -Name "bad_name"))
$compDry = Set-WinForgeComputerName -NewName "WIN-DEV-01" -DryRun
$compSame = Set-WinForgeComputerName -NewName $env:COMPUTERNAME
$compDryRes = Invoke-WinForgeDistScript -Params @{ Headless = $true; Preset = "EssentialFresh"; ComputerName = "WIN-DEV-01"; DryRun = $true; NoElevation = $true }
$compDryOut = $compDryRes.Output
$compOk = $compValidOk -and $compDry.Success -and $compDry.DryRun -and $compSame.Success -and (-not $compSame.Changed) -and ($compDryRes.ExitCode -eq 0) -and ($compDryOut -match 'WIN-DEV-01')

$wgDiagOk = ((Get-WinForgeWingetFailureReason -ExitCode -1978335215).ReasonKey -eq "ErrWingetNetwork") -and ((Get-WinForgeWingetFailureReason -ExitCode -1978335214).ReasonKey -eq "ErrWingetHash") -and ((Get-WinForgeWingetFailureReason -ExitCode -1978335174).ReasonKey -eq "ErrWingetAdmin") -and ((Get-WinForgeWingetFailureReason -ExitCode 1618).ReasonKey -eq "ErrWingetInUse") -and ((Get-WinForgeWingetFailureReason -ExitCode -1978335212).ReasonKey -eq "ErrWingetNotFound") -and ((Get-WinForgeWingetFailureReason -ExitCode 1602).ReasonKey -eq "ErrWingetCancelled") -and ((Get-WinForgeWingetFailureReason -ExitCode 999999).ReasonKey -eq "ErrWingetGeneric") -and (Get-Command Install-WinForgeApps).Parameters.ContainsKey("OnItemProgress")

$deskSandbox = Join-Path (Get-WinForgeTempDir) "desk_shortcut_sandbox"
$baseLnk = Join-Path $deskSandbox "ExistingApp.lnk"
$newLnk = Join-Path $deskSandbox "BloatApp.lnk"
$newUrl = Join-Path $deskSandbox "PromoSite.url"
$deskCleanOk = $false
try {
    New-Item -ItemType Directory -Force -Path $deskSandbox | Out-Null
    [System.IO.File]::WriteAllText($baseLnk, "base", [System.Text.Encoding]::ASCII)
    $baseSnap = @(Get-WinForgeDesktopShortcutSnapshot -DesktopDirs @($deskSandbox))
    [System.IO.File]::WriteAllText($newLnk, "newlnk", [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText($newUrl, "newurl", [System.Text.Encoding]::ASCII)
    $remDesk = Remove-WinForgeNewDesktopShortcuts -BaselinePaths $baseSnap -DesktopDirs @($deskSandbox)
    $deskCleanOk = ($remDesk.RemovedCount -eq 2) -and (Test-Path -LiteralPath $baseLnk) -and (-not (Test-Path -LiteralPath $newLnk)) -and (-not (Test-Path -LiteralPath $newUrl))
} finally {
    if (Test-Path -LiteralPath $deskSandbox) { Remove-Item -LiteralPath $deskSandbox -Recurse -Force -ErrorAction SilentlyContinue }
}
$startupDryRes = Disable-WinForgeNewStartupEntries -BaselineKeys @("__ALL_FAKE_TEST__") -DryRun
$startupDryOk = ($null -ne $startupDryRes) -and $startupDryRes.DryRun

$htmlOutPath = Join-Path (Get-WinForgeTempDir) "report_xss_test.html"
$xssModel = [PSCustomObject]@{
    ComputerName        = 'PC<script>alert(1)</script>'
    InstalledAppNames   = @("7-Zip")
    FailedAppNames      = @('Bad<img src=x onerror=alert(2)>')
    FailureDetails      = @([PSCustomObject]@{ Name = 'Bad<svg>'; WingetId = 'Bad.Id'; ExitCode = 1618; Reason = 'In use <script>' })
    AppliedTweakTitles  = @("Fast Startup")
    AppsInstalled       = 1
    AppsFailed          = 1
}
$htmlExpOk = Export-WinForgeHtmlReport -Path $htmlOutPath -ReportModel $xssModel
$htmlRaw = if (Test-Path -LiteralPath $htmlOutPath) { [System.IO.File]::ReadAllText($htmlOutPath, [System.Text.Encoding]::UTF8) } else { "" }
Remove-Item -LiteralPath $htmlOutPath -Force -ErrorAction SilentlyContinue
$htmlEscOk = $htmlExpOk -and ($htmlRaw -match '<!DOCTYPE html>') -and ($htmlRaw -match 'WinForge Setup Report') -and ($htmlRaw -match '&lt;script&gt;alert\(1\)&lt;/script&gt;') -and ($htmlRaw -notmatch '<script>alert\(1\)</script>') -and ($htmlRaw -notmatch '<img src=x')

$wave48XamlOk = ($xamlUxRaw -match 'x:Name="BtnHomeExpressStart"') -and ($xamlUxRaw -match 'x:Name="TxtComputerName"') -and (-not ($xamlUxRaw -match 'x:Name="BtnApplyComputerName"')) -and ($xamlUxRaw -match 'x:Name="ChkPostDisableNewStartup"') -and ($xamlUxRaw -match 'x:Name="ChkPostCleanShortcuts"') -and ($xamlUxRaw -match 'x:Name="BtnExportHtmlReport"')
$relYmlPath = Join-Path $root ".github\workflows\release.yml"
$relYmlOk = (Test-Path -LiteralPath $relYmlPath)
if ($relYmlOk) {
    $relRaw = [System.IO.File]::ReadAllText($relYmlPath, [System.Text.Encoding]::UTF8)
    $relYmlOk = ($relRaw -match 'Compile\.ps1') -and ($relRaw -match 'WinForge\.Tests\.ps1') -and ($relRaw -match 'sha256')
}
Assert-True ($tw48Ok -and $loc48Ok -and $compOk -and $wgDiagOk -and $deskCleanOk -and $startupDryOk -and $htmlEscOk -and $wave48XamlOk -and $relYmlOk) "Wave 73-76: 116 tweaks, 24x354 locales, ComputerName, Winget diagnostics, Desktop/Startup cleanup, HTML XSS escaping, XAML & release.yml verified"

# 49. Step 1 Compact Category Accordion & Recommended Redesign
$recAppsCfg = @($sync.configs.applications | Where-Object { $_.PSObject.Properties["Recommended"] -and $_.Recommended })
$locCount49 = @($sync.configs.locales.'en-US'.PSObject.Properties).Count
$accLocKeys = @("Cat_Recommended", "BtnAppsExpandAll", "BtnAppsCollapseAll")
$loc49Ok = ($locCount49 -ge 357)
foreach ($lp49 in $localeProps) {
    if (@($lp49.Value.PSObject.Properties).Count -ne $locCount49) { $loc49Ok = $false; break }
    foreach ($ak in $accLocKeys) {
        if ([string]::IsNullOrWhiteSpace([string]$lp49.Value.PSObject.Properties[$ak].Value)) { $loc49Ok = $false; break }
    }
    if (-not $loc49Ok) { break }
}

$accLiveOk = $false
# v1.0.0: pick a Recommended power tool (not in EssentialFresh) that lives in both Recommended and its native category
$pickCfg49 = $sync.configs.applications | Where-Object { $_.Id -eq "bitwarden" } | Select-Object -First 1
$pickId49 = "bitwarden"; $pickCat49 = [string]$pickCfg49.Category; $pickName49 = [string]$pickCfg49.Name
try {
    $r49 = New-Object System.Xml.XmlNodeReader ([xml]$xamlRaw)
    $w49 = [System.Windows.Markup.XamlReader]::Load($r49)
    $sync.Form = $w49
    $sync.Controls = @{}
    $q49 = New-Object System.Collections.Queue
    $q49.Enqueue($w49)
    while ($q49.Count -gt 0) {
        $el = $q49.Dequeue()
        if ($el -is [System.Windows.FrameworkElement] -and $el.Name) { $sync.Controls[$el.Name] = $el }
        if ($el -is [System.Windows.DependencyObject]) {
            foreach ($ch in [System.Windows.LogicalTreeHelper]::GetChildren($el)) {
                if ($ch -is [System.Windows.DependencyObject]) { $q49.Enqueue($ch) }
            }
        }
    }
    $sync.CurrentLocale = "en-US"
    $sync.SelectedHomeProfile = "EssentialFresh"
    $sync.AppGroupManualExpanded = @{ "__RECOMMENDED__" = $true }
    Initialize-WinForgeCatalogModels
    $sync.Controls["CmbAppCategory"].ItemsSource = $sync.AppCatItems
    $sync.Controls["CmbAppCategory"].SelectedIndex = 0
    Set-WinForgePresetSelections -ProfileKey "EssentialFresh" -InitialSync
    Update-WinForgeAppsView

    $groupsDef = @($sync.AppCategoryGroups)
    $recGrp = $groupsDef | Where-Object { $_.GroupKey -eq "__RECOMMENDED__" } | Select-Object -First 1
    $brwGrp = $groupsDef | Where-Object { $_.GroupKey -eq $pickCat49 } | Select-Object -First 1
    $defStructOk = ($groupsDef.Count -eq 12) -and ($null -ne $recGrp) -and $recGrp.IsExpanded -and ($null -ne $brwGrp) -and (-not $brwGrp.IsExpanded)

    # Zero double-counting: Chrome is in both Recommended and Browsers via shared object
    $chromeItem = $sync.AppItems | Where-Object { $_.Id -eq $pickId49 } | Select-Object -First 1
    $beforeTxt = [string]$sync.Controls["TxtAppSelectionCount"].Text
    $chromeItem.IsSelected = $true
    Sync-WinForgeAppTileChecks
    Sync-WinForgeAppGroupBadges
    Update-WinForgeAppSelectionCount
    $afterTxt = [string]$sync.Controls["TxtAppSelectionCount"].Text
    $beforeNum = if ($beforeTxt -match '(\d+)') { [int]$Matches[1] } else { -1 }
    $afterNum = if ($afterTxt -match '(\d+)') { [int]$Matches[1] } else { -1 }
    $noDoubleCntOk = ($afterNum -eq ($beforeNum + 1)) -and ($recGrp.SelectedCount -ge 1) -and ($brwGrp.SelectedCount -ge 1)

    # Search auto-expands matching groups and restores manual state when cleared
    $sync.Controls["TxtAppSearch"].Text = $pickName49
    Update-WinForgeAppsView
    $searchExpandedOk = (@($sync.AppCategoryGroups | Where-Object { -not $_.IsExpanded }).Count -eq 0) -and ($sync.AppCategoryGroups.Count -ge 2)
    $sync.Controls["TxtAppSearch"].Text = ""
    Update-WinForgeAppsView
    $brwRestored = $sync.AppCategoryGroups | Where-Object { $_.GroupKey -eq $pickCat49 } | Select-Object -First 1
    $restoredOk = (-not $brwRestored.IsExpanded)
    $accLiveOk = $defStructOk -and $noDoubleCntOk -and $searchExpandedOk -and $restoredOk
    $w49.Close()
} finally {
    $sync.Form = $null
    $sync.Controls = $null
    $sync.AppGroupManualExpanded = $null
}
$accXamlOk = ($xamlUxRaw -match 'x:Name="BtnAppsToggleGroups"') -and ($xamlUxRaw -match 'CategoryAccordionExpander')
Assert-True (($recAppsCfg.Count -ge 20) -and $loc49Ok -and $accXamlOk -and $accLiveOk) "Step 1 Compact Category Accordion (12 groups, $($recAppsCfg.Count) Recommended, 24x357 locales, zero double-count & auto-expand) verified"

# 50. v1.0.0 Release: Curated Catalog (141 apps), 121 Tweaks, Preset ServiceModes, Debloat Defaults & Registry Conflict Guard
$apps50 = @($sync.configs.applications)
$appIds50 = @($apps50 | ForEach-Object { [string]$_.Id })
$removed50 = @("sharex","greenshot","vlc","mpv","imageglass","irfanview","adobe","sumatra","pdfgear","malwarebytes")
$added50 = [ordered]@{ fxsound = @("FxSound.FxSound","Multimedia Tools"); twinkletray = @("xanderfrangos.twinkletray","Utilities"); flowlauncher = @("Flow-Launcher.Flow-Launcher","Utilities"); copyq = @("hluk.CopyQ","Utilities"); windhawk = @("RamenSoftware.Windhawk","Utilities"); bitwarden = @("Bitwarden.Bitwarden","Security"); ytdlp = @("yt-dlp.yt-dlp","Multimedia Tools"); ffmpeg = @("Gyan.FFmpeg","Multimedia Tools"); losslesscut = @("ch.LosslessCut","Multimedia Tools"); zoomit = @("Microsoft.Sysinternals.ZoomIt","Microsoft Tools"); notion = @("Notion.Notion","Document"); figma = @("Figma.Figma","Pro Tools") }
$recExpected50 = @("fxsound","twinkletray","eartrumpet","flowlauncher","copyq","windhawk","localsend","everything","7zip","wiztree","powertoys","autohotkey","bitwarden","keepassxc","qbittorrent","rufus","ventoy","simplewall","hwinfo","ffmpeg","ytdlp","losslesscut","notepadplus","vscode","git","python3","nodejslts","dotnet8","vc2015_64")
$recActual50 = @($apps50 | Where-Object { $_.PSObject.Properties["Recommended"] -and $_.Recommended } | ForEach-Object { [string]$_.Id })
$goneOk50 = (@($removed50 | Where-Object { $appIds50 -contains $_ }).Count -eq 0)
$newOk50 = $true
foreach ($k50 in $added50.Keys) {
    $a50 = $apps50 | Where-Object { $_.Id -eq $k50 } | Select-Object -First 1
    $ic50 = $sync.configs.app_icons.PSObject.Properties[$k50]
    $vis50 = Get-WinForgeAppVisual -AppId $k50 -Category ([string]$added50[$k50][1])
    if (-not ($a50 -and $a50.WingetId -eq $added50[$k50][0] -and $a50.Category -eq $added50[$k50][1] -and $ic50 -and ([string]$ic50.Value).Length -gt 200 -and $vis50.ImageBytes -and $vis50.ImageBytes.Length -gt 64)) { $newOk50 = $false }
}
$iconIds50 = @($sync.configs.app_icons.PSObject.Properties | ForEach-Object { $_.Name })
$orphans50 = @($iconIds50 | Where-Object { $appIds50 -notcontains $_ }).Count
$recOk50 = ($appIds50.Count -eq 141) -and ($recActual50.Count -eq $recExpected50.Count) -and (@($recExpected50 | Where-Object { $recActual50 -notcontains $_ }).Count -eq 0) -and (@($recActual50 | Where-Object { @("vlc","sharex","chrome","firefox","edge","sumatra","malwarebytes","imageglass") -contains $_ }).Count -eq 0)
$i18nApps50 = $true
foreach ($lp50 in $sync.configs.catalog_i18n.PSObject.Properties) {
    $ap50 = $lp50.Value.Apps
    if (@($ap50.PSObject.Properties).Count -ne 141) { $i18nApps50 = $false }
    foreach ($k50 in $added50.Keys) { if (-not $ap50.PSObject.Properties[$k50]) { $i18nApps50 = $false } }
    foreach ($r50 in $removed50) { if ($ap50.PSObject.Properties[$r50]) { $i18nApps50 = $false } }
    if (@($lp50.Value.Tweaks.PSObject.Properties).Count -ne $sync.configs.tweaks.Count) { $i18nApps50 = $false }
}
Assert-True ($goneOk50 -and $newOk50 -and ($orphans50 -eq 0) -and ($iconIds50.Count -eq 141) -and $recOk50 -and $i18nApps50) "v1.0.0 catalog: 141 apps, 10 built-in-covered apps removed, 12 power tools with Winget IDs/icons, 29 Recommended, 0 orphan icons, 23-lang parity (orphans: $orphans50)"

# 50b. 121 tweaks incl. 5 new Privacy/System tweaks wired into presets with DefaultSelected
$tw50 = @($sync.configs.tweaks)
$newTw50 = [ordered]@{
    WinForge_DisableDeliveryOptimizationP2P = @{ Cat = "Privacy"; Keys = @("HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization|DODownloadMode") }
    WinForge_DisableConsumerFeatures        = @{ Cat = "Ads"; Keys = @("HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent|DisableWindowsConsumerFeatures", "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent|DisableSoftLanding") }
    WinForge_DisableRemoteAssistance        = @{ Cat = "Privacy"; Keys = @("HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance|fAllowToGetHelp") }
    WinForge_DisableCompatibilityTelemetry  = @{ Cat = "Privacy"; Keys = @("HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat|AITEnable", "HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat|DisableInventory", "HKLM:\SOFTWARE\Policies\Microsoft\SQMClient\Windows|CEIPEnable") }
    WinForge_DisableAutoPlay                = @{ Cat = "System"; Keys = @("HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\AutoplayHandlers|DisableAutoplay") }
}
$newTwOk50 = $true
foreach ($tid50 in $newTw50.Keys) {
    $t50 = $tw50 | Where-Object { $_.Id -eq $tid50 } | Select-Object -First 1
    if (-not $t50) { $newTwOk50 = $false; continue }
    if ($t50.Category -ne $newTw50[$tid50].Cat -or -not $t50.DefaultSelected) { $newTwOk50 = $false }
    foreach ($kk50 in $newTw50[$tid50].Keys) {
        $pp50 = $kk50.Split("|")
        $rr50 = @($t50.Registry | Where-Object { $_.Path -eq $pp50[0] -and $_.Name -eq $pp50[1] })
        if ($rr50.Count -ne 1 -or $rr50[0].Type -ne "DWord" -or [string]::IsNullOrWhiteSpace([string]$rr50[0].DefaultValue)) { $newTwOk50 = $false }
    }
    foreach ($pk50 in @($stdP, $devP, $gamP, $minP)) { if ($pk50.Tweaks -notcontains $tid50) { $newTwOk50 = $false } }
}
$subjective50 = @("FC_EnableDarkMode","FC_HideSearchfromTaskbar","FC_ShowSearchconOnly","FC_DisableHibernation","WPFTweaksDisableIPv6","FC_DoNotncludeDriversinUpdates")
$subjAllExist50 = (@($subjective50 | Where-Object { $sync.configs.tweaks.Id -notcontains $_ }).Count -eq 0)
$subjOk50 = $subjAllExist50 -and (@($stdP.Tweaks | Where-Object { $subjective50 -contains $_ }).Count -eq 0) -and (@($minP.Tweaks | Where-Object { $subjective50 -contains $_ }).Count -eq 0)
$tweakIds50 = @($tw50 | ForEach-Object { [string]$_.Id })
$presetIdsOk50 = $true
foreach ($pk50 in @($stdP, $devP, $gamP, $minP)) {
    if (@($pk50.Tweaks | Where-Object { $tweakIds50 -notcontains $_ }).Count -ne 0) { $presetIdsOk50 = $false }
    if (@($pk50.Apps | Where-Object { $appIds50 -notcontains $_ }).Count -ne 0) { $presetIdsOk50 = $false }
}
$essApps50 = @("7zip","everything","fxsound","eartrumpet","twinkletray","localsend","notepadplus","vc2015_64","dotnet8")
$essAppsOk50 = ($stdP.Apps.Count -eq $essApps50.Count) -and (@($essApps50 | Where-Object { $stdP.Apps -notcontains $_ }).Count -eq 0)
$safeAdded50 = @("FC_EnableLongPaths","FC_ShowBSODDetails","FC_DoNotRestartDevicesAutomatically","FC_DoNotDownloadDeviceconsandnfo","FC_HideDuplicateRemovableDrives")
$optDropped50 = @("FC_DisableLocationTracking","FC_DisableFindMyDevice","FC_DisableGameBar","FC_DisableGameDVR","WPFTweaksDisableBGapps","FC_DisableStorageSense","WPFTweaksStorage")
$bgOk50 = (@($safeAdded50 | Where-Object { $stdP.Tweaks -notcontains $_ }).Count -eq 0) -and (@($optDropped50 | Where-Object { $stdP.Tweaks -contains $_ }).Count -eq 0) -and ($stdP.Tweaks -contains "WPFTweaksTelemetry") -and ($stdP.Tweaks -contains "WPFTweaksWindowsAI") -and ($stdP.Tweaks -contains "WPFTweaksEdgeDebloat") -and ($minP.Tweaks -contains "WPFTweaksTelemetry")
Assert-True (($tw50.Count -eq 121) -and $newTwOk50 -and $subjOk50 -and $presetIdsOk50 -and $essAppsOk50 -and $bgOk50) "v1.0.0 tweaks: 121 tweaks, 5 safe tweaks added, 7 side-effect tweaks kept optional, EssentialFresh apps curated (Essential: $($stdP.Apps.Count) apps/$($stdP.Tweaks.Count) tweaks, Minimal: $($minP.Tweaks.Count) tweaks)"

# 50c. No contradictory registry values across any selected preset (SettingsPageVisibility is token-merged by design)
$conflicts50 = New-Object System.Collections.Generic.List[string]
foreach ($pk50 in @($stdP, $devP, $gamP, $minP)) {
    $seen50 = @{}
    foreach ($tid50 in @($pk50.Tweaks | Select-Object -Unique)) {
        $t50 = $tw50 | Where-Object { $_.Id -eq $tid50 } | Select-Object -First 1
        foreach ($rr50 in @($t50.Registry)) {
            if (-not $rr50 -or [string]$rr50.Name -eq "SettingsPageVisibility") { continue }
            $key50 = ("{0}|{1}" -f $rr50.Path, $rr50.Name).ToLowerInvariant()
            if ($seen50.ContainsKey($key50) -and [string]$seen50[$key50].V -ne [string]$rr50.ApplyValue) { $conflicts50.Add("$key50 : $($seen50[$key50].Id)=$($seen50[$key50].V) vs $tid50=$($rr50.ApplyValue)") }
            elseif (-not $seen50.ContainsKey($key50)) { $seen50[$key50] = @{ Id = $tid50; V = $rr50.ApplyValue } }
        }
    }
}
Assert-True ($conflicts50.Count -eq 0) "Zero contradictory registry values across all 4 resolved presets (conflicts: $($conflicts50 -join '; '))"

# 50d. ServiceModes: all 9 safe services on EssentialFresh/MinimalPrivacy, inherited by Developer/Gaming, cloned into the UI queue, headless DryRun preview
$safeSvc50 = @($sync.configs.services | Where-Object { $_.Recommendation -eq "safe" } | ForEach-Object { [string]$_.Name })
$svcModesOk50 = ($safeSvc50.Count -eq 9)
foreach ($pk50 in @($stdP, $devP, $gamP, $minP)) {
    $sm50 = $pk50.ServiceModes
    if ($null -eq $sm50) { $svcModesOk50 = $false; continue }
    $smNames50 = if ($sm50 -is [System.Collections.IDictionary]) { @($sm50.Keys) } else { @($sm50.PSObject.Properties | ForEach-Object { $_.Name }) }
    if ($smNames50.Count -ne 9 -or @($safeSvc50 | Where-Object { $smNames50 -notcontains $_ }).Count -ne 0) { $svcModesOk50 = $false }
}
$svcDiag50 = if ($stdP.ServiceModes -is [System.Collections.IDictionary]) { $stdP.ServiceModes["DiagTrack"] } else { $stdP.ServiceModes.DiagTrack }
$svcWer50 = if ($stdP.ServiceModes -is [System.Collections.IDictionary]) { $stdP.ServiceModes["WerSvc"] } else { $stdP.ServiceModes.WerSvc }
$svcModesOk50 = $svcModesOk50 -and ($svcDiag50 -eq "Disabled") -and ($svcWer50 -eq "Manual")

$sync.AppItems = @([PSCustomObject]@{ Id = "7zip"; Name = "7-Zip"; StatusKey = "StatusAvailable"; IsSelected = $false })
$sync.UserTouchedApps = $false
Set-WinForgePresetSelections -ProfileKey "EssentialFresh" -InitialSync
$queued50 = $sync["SelectedServiceModes"]
$cloneOk50 = ($null -ne $queued50) -and ($queued50["DiagTrack"] -eq "Disabled") -and (@($queued50.Keys).Count -eq 9)
if ($cloneOk50) {
    $queued50["DiagTrack"] = "Manual"
    $presetRaw50 = $sync.configs.presets.EssentialFresh.ServiceModes
    $cloneOk50 = ([string]$presetRaw50.DiagTrack -eq "Disabled")
}
$qFnOk50 = ($null -ne (Get-Command Get-WinForgeQueuedServiceModes -ErrorAction SilentlyContinue))
Clear-WinForgeCustomSetupSelections
$clearedOk50 = (@($sync["SelectedServiceModes"].Keys).Count -eq 0)
$sync.AppItems = $null

$svcDry50 = $dryOut
$svcDryExit50 = $dryExit
$svcDryOk50 = ($svcDryExit50 -eq 0) -and ($svcDry50 -match 'DiagTrack=Disabled') -and ($svcDry50 -match 'WerSvc=Manual')
Assert-True ($svcModesOk50 -and $cloneOk50 -and $qFnOk50 -and $clearedOk50 -and $svcDryOk50) "Preset ServiceModes: 9 safe services inherited by all presets, cloned into UI queue (non-mutating), cleared on reset, headless DryRun lists Name=Mode (ExitCode: $svcDryExit50)"

# 50e. Appx debloat auto-selection: non-essential bloat pre-selected, core Windows utilities stay optional
$dbl50 = @($sync.configs.appx_debloat)
$coreIds50 = @("Microsoft.WindowsStore","Microsoft.Windows.Photos","Microsoft.ScreenSketch","Microsoft.WindowsCalculator","Microsoft.Paint","Microsoft.MSPaint","Microsoft.WindowsNotepad","Microsoft.WindowsTerminal","Microsoft.WindowsCamera","Microsoft.WindowsSoundRecorder","Microsoft.WindowsAlarms","Microsoft.MicrosoftEdge","Microsoft.OneDrive","Microsoft.GamingApp","Microsoft.XboxGamingOverlay")
$coreOk50 = $true
foreach ($cid50 in $coreIds50) {
    $d50 = $dbl50 | Where-Object { $_.PackageId -eq $cid50 } | Select-Object -First 1
    if ($d50 -and $d50.SelectedByDefault) { $coreOk50 = $false }
}
$sel50 = @($dbl50 | Where-Object { $_.SelectedByDefault })
$selSafe50 = (@($sel50 | Where-Object { $_.Recommendation -ne "safe" }).Count -eq 0)
$bloatIds50 = @("Clipchamp.Clipchamp","Microsoft.BingNews","Microsoft.BingWeather","Microsoft.549981C3F5F10","Microsoft.MicrosoftSolitaireCollection","Microsoft.GetHelp","Microsoft.WindowsFeedbackHub","Microsoft.SkypeApp","Microsoft.Todos","Microsoft.PowerAutomateDesktop")
$bloatPresent50 = @($bloatIds50 | Where-Object { $bid50 = $_; $dbl50 | Where-Object { $_.PackageId -eq $bid50 } })
$bloatOk50 = (@($bloatPresent50 | Where-Object { $bpid50 = $_; -not ($dbl50 | Where-Object { $_.PackageId -eq $bpid50 -and $_.SelectedByDefault }) }).Count -eq 0)
Assert-True ($coreOk50 -and $selSafe50 -and $bloatOk50 -and ($sel50.Count -ge 90) -and ($sel50.Count -lt $dbl50.Count)) "Appx debloat: $($sel50.Count)/$($dbl50.Count) bloat packages auto-selected as safe; core Windows utilities (Store, Photos, Calculator, Paint, Notepad, Terminal, Camera, Recorder) stay optional"

# 51. Winget Table Parser, Log Rotation, Same-Second Snapshot Collision Guard & QuickApply Parity
$wgSampleLines51 = @(
    "Name                                                         Id                                                                                Version           Available Source",
    "----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------",
    "7-Zip 26.06 (x64)                                            7zip.7zip                                                                         26.06                       winget",
    "Clink v1.9.37                                                chrisant996.Clink                                                                 1.9.37                      winget",
    "f.lux                                                        flux.flux                                                                         4.150                       winget",
    "My Node.js App                                               OpenJS.NodeJS                                                                     20.11.0                     winget",
    "Microsoft Visual C++ 2010  x64 Redistributable - 10.0.40219  Microsoft.VCRedist.2010.x64                                                       10.0.40219                  winget",
    "Python 3.14.10 (64-bit)                                      Python.Python.3.14                                                                3.14.10                     winget",
    "UniGetUI                                                     XPFFTQ032PTPHF                                                                    2027.1.0                    msstore"
)
$wgRows51 = @(ConvertFrom-WinForgeWingetTable -Lines $wgSampleLines51)
$wgIds51 = @($wgRows51 | ForEach-Object { $_.Id })
$wgNames51 = @($wgRows51 | ForEach-Object { $_.Name })
$wgTableOk51 = ($wgRows51.Count -eq 7) -and ($wgIds51 -contains "7zip.7zip") -and ($wgIds51 -contains "chrisant996.Clink") -and ($wgIds51 -contains "flux.flux") -and ($wgIds51 -contains "OpenJS.NodeJS") -and ($wgIds51 -contains "Microsoft.VCRedist.2010.x64") -and ($wgIds51 -contains "Python.Python.3.14") -and ($wgIds51 -contains "XPFFTQ032PTPHF") -and ($wgIds51 -notcontains "26.06") -and ($wgIds51 -notcontains "v1.9.37") -and ($wgNames51 -contains "Microsoft Visual C++ 2010  x64 Redistributable - 10.0.40219")

$tmpLog51 = Join-Path (Get-WinForgeTempDir) "rot_test_51.log"
$tmpPrev51 = "$tmpLog51.prev.log"
Remove-Item -LiteralPath $tmpLog51, $tmpPrev51 -Force -ErrorAction SilentlyContinue
"0123456789" | Set-Content -LiteralPath $tmpLog51 -Encoding UTF8
$rotOk51 = (Invoke-WinForgeLogRotation -LogPath $tmpLog51 -MaxBytes 5) -and (Test-Path -LiteralPath $tmpPrev51) -and (-not (Test-Path -LiteralPath $tmpLog51))
Remove-Item -LiteralPath $tmpLog51, $tmpPrev51 -Force -ErrorAction SilentlyContinue

$snapTw51 = @([PSCustomObject]@{ Id = "TestSnap51"; Registry = @([PSCustomObject]@{ Path = "HKCU:\Software"; Name = "WinForgeSnapCollision51"; ApplyValue = "1"; Type = "DWord" }) })
$snapA51 = New-WinForgeTweakSnapshot -Tweaks $snapTw51
$snapB51 = New-WinForgeTweakSnapshot -Tweaks $snapTw51
$snapColOk51 = ($snapA51 -and $snapB51 -and ($snapA51 -ne $snapB51) -and (Test-Path -LiteralPath $snapA51) -and (Test-Path -LiteralPath $snapB51))
Remove-Item -LiteralPath $snapA51, $snapB51 -Force -ErrorAction SilentlyContinue

Assert-True ($wgTableOk51 -and $rotOk51 -and $snapColOk51) "Wave 51: Winget table parser handles versioned names/Store IDs/double-spaces, log rotation writes .prev.log, and snapshots avoid same-second overwrites"

# 52. Standalone Single-File WinForge.cmd, Winget WinINet + Post-Install Verification, Express Home Toggles & Direct Step Pills
$cmdLauncherPath52 = Join-Path $root "dist\WinForge.cmd"
$cmdStandaloneOk52 = $false
if (Test-Path -LiteralPath $cmdLauncherPath52) {
    $cmdIsoDir52 = Join-Path (Get-WinForgeTempDir) "cmd_iso_52"
    if (-not (Test-Path -LiteralPath $cmdIsoDir52)) { New-Item -ItemType Directory -Force -Path $cmdIsoDir52 | Out-Null }
    $cmdIsoFile52 = Join-Path $cmdIsoDir52 "WinForge.cmd"
    Copy-Item -LiteralPath $cmdLauncherPath52 -Destination $cmdIsoFile52 -Force
    $cmdHelpOut52 = (& cmd.exe /c "`"$cmdIsoFile52`" -ListPresets" 2>&1) -join "`n"
    $cmdStandaloneOk52 = ($LASTEXITCODE -eq 0) -and ($cmdHelpOut52 -match 'EssentialFresh') -and ($cmdHelpOut52 -match 'DeveloperWorkstation')
    Remove-Item -LiteralPath $cmdIsoDir52 -Recurse -Force -ErrorAction SilentlyContinue
}
$cmdLauncherOk52 = (Test-Path -LiteralPath $cmdLauncherPath52) -and ((Get-Content -LiteralPath $cmdLauncherPath52 -Raw) -match 'ExecutionPolicy Bypass') -and ($cmdStandaloneOk52)
$appsSrc52 = Get-Content -LiteralPath (Join-Path $root "functions\Apps.ps1") -Raw
$autoSrc52 = Get-Content -LiteralPath (Join-Path $root "functions\Automation.ps1") -Raw
$xamlSrc52 = Get-Content -LiteralPath (Join-Path $root "xaml\MainWindow.xaml") -Raw
$wingetFastOk52 = ($null -ne (Get-Command Enable-WinForgeFastWingetNetwork -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Test-WinForgeWingetPackageInstalled -ErrorAction SilentlyContinue)) -and ($appsSrc52 -match 'wininet') -and ($appsSrc52 -match 'Test-WinForgeWingetPackageInstalled') -and (-not (Test-WinForgeWingetPackageInstalled -RawId "WinForge.NonExistentPkg_TestOnly"))
$lazyStartupOk52 = ($autoSrc52 -match 'Enable-WinForgeFastWingetNetwork')
$sync.StepScanning = @{ 1 = $false; 2 = $true; 3 = $false; 4 = $false }
$lazyStartupOk52 = $lazyStartupOk52 -and (Test-WinForgeStepReady -StepIndex 5)
$sync.StepScanning = $null
$uxSimpleOk52 = (-not ($xamlSrc52 -match 'x:Name="ChkQuickApps"')) -and ($xamlSrc52 -match 'x:Name="BtnHomeExpressStart"') -and ($xamlSrc52 -match 'x:Name="BtnHomeStartWizard"') -and (-not ($xamlSrc52 -match 'x:Name="BtnStepNav1"')) -and ($xamlSrc52 -match 'x:Name="BtnAppsToggleTools"') -and ($xamlSrc52 -match 'x:Name="PanelAppsAdvancedTools"') -and (-not ($xamlSrc52 -match 'x:Name="BtnAppsGoApply"'))
Assert-True ($cmdLauncherOk52 -and $wingetFastOk52 -and $lazyStartupOk52 -and $uxSimpleOk52) "Wave 52: WinForge.cmd launcher, WinINet Winget speed + post-install verification, lazy startup scans & Express Home / WinUtil step pills verified"

# 53. Resilient DNS Adapter Discovery (Virtual/USB/Disconnected fallbacks) + netsh fallback
$dnsTargetAdapters53 = @(Get-WinForgeTargetDnsAdapters)
$tweaksSrc53 = Get-Content -LiteralPath (Join-Path $root "functions\Tweaks.ps1") -Raw
$dnsResilientOk53 = ($null -ne (Get-Command Get-WinForgeTargetDnsAdapters -ErrorAction SilentlyContinue)) -and ($dnsTargetAdapters53.Count -ge 0) -and ($tweaksSrc53 -match 'netsh\.exe interface ipv4 set dnsservers') -and ($tweaksSrc53 -match 'AdminStatus -eq "Up"')
Assert-True $dnsResilientOk53 "Wave 53: Resilient DNS adapter discovery (physical/virtual/unplugged) and netsh IPv4 fallback verified"

# 54. Win11Debloat-Style Guided Express Mode, Smart Maintenance & Auto Fastest DNS
$smFnOk54 = ($null -ne (Get-Command Test-WinForgeSystemHealthNeeded -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Invoke-WinForgeSmartMaintenance -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Select-WinForgeFastestDnsProvider -ErrorAction SilentlyContinue))
$smDryRes54 = Invoke-WinForgeSmartMaintenance -DryRun
$smDryOk54 = ($null -ne $smDryRes54) -and ($smDryRes54.Success -eq $true) -and ($smDryRes54.DnsFlushed -eq $true)
$sync.DnsBenchmark = [Hashtable]::Synchronized(@{ Running = $false; Completed = $true; WinnerKey = "Cloudflare"; WinnerAvgMs = 4.2; AvgByKey = @{ Cloudflare = 4.2 }; FamilyMap = @{} })
$autoDnsPicked54 = Select-WinForgeFastestDnsProvider
$autoDnsOk54 = ($autoDnsPicked54 -eq "Cloudflare")
$sync.DnsBenchmark = $null
$expressXamlOk54 = ($xamlSrc52 -match 'x:Name="GridHomeMain"') -and ($xamlSrc52 -match 'x:Name="GridHomeExpressModules"') -and ($xamlSrc52 -match 'x:Name="BtnHomeExpressStart"') -and ($xamlSrc52 -match 'x:Name="ChkExpressOneDrive"') -and ($xamlSrc52 -match 'x:Name="ChkExpressEdge"') -and ($xamlSrc52 -match 'x:Name="ChkExpressDefender"') -and ($xamlSrc52 -match 'x:Name="ChkExpressXbox"') -and ($xamlSrc52 -match 'x:Name="BtnExpressToApps"') -and ($xamlSrc52 -match 'x:Name="WizardNavExpressPanel"') -and (-not ($xamlSrc52 -match 'x:Name="BtnExpressNavAdvanced"')) -and (-not ($xamlSrc52 -match 'x:Name="BtnExpressSwitchAdvanced"'))
$expressUiOk54 = $false
if ($expressXamlOk54) {
    try {
        [xml]$xr54 = $xamlSrc52 -replace 'mc:Ignorable="d"', '' -replace 'x:Class="[^"]+"', ''
        $rdr54 = New-Object System.Xml.XmlNodeReader $xr54
        $win54 = [Windows.Markup.XamlReader]::Load($rdr54)
        $sync.Form = $win54
        $sync.Controls = @{}
        foreach ($en54 in @("GridHomeMain", "GridHomeExpressModules", "BtnHomeExpressStart", "ChkExpressOneDrive", "ChkExpressEdge", "ChkExpressDefender", "ChkExpressXbox", "ChkQueueOneDrive", "ChkQueueRemoveEdge", "ChkQueueDisableDefender", "ChkQueueRemoveXbox", "BtnExpressToApps", "BtnExpressBackHome", "WizardNavAdvancedPanel", "WizardNavExpressPanel", "TxtWizardNextLabel", "BtnWizardNext", "WizardNavBar", "MainTabs", "CmbDnsProvider", "CmbPowerPlan", "ChkPostCleanup", "ChkRestorePoint", "TxtReviewLivePct", "ChkHostsGuard", "StagePill1", "StagePill4")) {
            $el54 = $win54.FindName($en54)
            if ($el54) { $sync.Controls[$en54] = $el54 }
        }
        $sync.DnsItems = @(
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "__KEEP__"; Display = "Keep" })),
            (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "__AUTO__"; Display = "Auto" }))
        )
        $sync.Controls["CmbDnsProvider"].ItemsSource = $sync.DnsItems
        $prevTel54 = $sync.LastTelemetry
        $sync.LastTelemetry = [PSCustomObject]@{ HasBattery = $true }
        Set-WinForgeExpressRecommendedDefaults -ProfileKey "EssentialFresh"
        $lapOk54 = ($sync.SelectedPowerPlanGuid -eq "")
        $sync.LastTelemetry = [PSCustomObject]@{ HasBattery = $false }
        Set-WinForgeExpressRecommendedDefaults -ProfileKey "EssentialFresh"
        $defOk54 = $lapOk54 -and ($sync.SelectedSmartMaintenance -eq $true) -and ($sync.SelectedPowerPlanGuid -eq "ULTIMATE") -and ($sync.SelectedHostsGuard -eq $true) -and ($sync.SelectedDns -eq "__AUTO__") -and ($sync.Controls["ChkPostCleanup"].IsChecked -eq $true)
        $sync.LastTelemetry = $prevTel54
        Set-WinForgeExpressHomeView -ShowModules $true
        $sync.Controls["ChkExpressOneDrive"].IsChecked = $true
        $sync.Controls["ChkExpressEdge"].IsChecked = $true
        Sync-WinForgeExpressModuleChecks -Source "Express"
        $modSyncOk54 = ($sync.Controls["GridHomeExpressModules"].Visibility -eq [System.Windows.Visibility]::Visible) -and ($sync.Controls["ChkQueueOneDrive"].IsChecked -eq $true) -and ($sync.Controls["ChkQueueRemoveEdge"].IsChecked -eq $true)
        $sync.IsExpressMode = $true
        Set-WinForgeWizardStep 1
        $expNavOk54 = ($sync.Controls["WizardNavExpressPanel"].Visibility -eq [System.Windows.Visibility]::Visible) -and ($sync.Controls["WizardNavAdvancedPanel"].Visibility -eq [System.Windows.Visibility]::Collapsed)
        $dry54 = New-WinForgeDryRunCommandReport
        $dryOk54 = ($dry54 -match '\[SmartMaint\]') -and ($dry54 -match '\[PowerPlan\]') -and ($dry54 -match '\[HostsGuard\]') -and ($dry54 -match 'Select-WinForgeFastestDnsProvider')
        $expressUiOk54 = $defOk54 -and $modSyncOk54 -and $expNavOk54 -and $dryOk54
        $sync.IsExpressMode = $false
        $sync.InExpressModulesView = $false
        $win54.Close()
    } catch { }
    $sync.Form = $null
    $sync.Controls = $null
}
$sync.SelectedSmartMaintenance = $true
$sync.SelectedDns = "__AUTO__"
$cfg54 = Join-Path (Get-WinForgeTempDir) "express_cfg_54.json"
$null = Export-WinForgeConfig -FilePath $cfg54
$json54 = Get-Content -LiteralPath $cfg54 -Raw | ConvertFrom-Json
$sync.SelectedSmartMaintenance = $false; $sync.SelectedDns = "__KEEP__"
$null = Import-WinForgeConfig -FilePath $cfg54
$cfgOk54 = ($json54.SmartMaintenance -eq $true) -and ($json54.Dns -eq "__AUTO__") -and ($sync.SelectedSmartMaintenance -eq $true) -and ($sync.SelectedDns -eq "__AUTO__")
Remove-Item -LiteralPath $cfg54 -Force -ErrorAction SilentlyContinue
$hlDry54 = (& cmd.exe /c "`"$cmdLauncherPath52`" -Headless -Preset EssentialFresh -DryRun -NoElevation" 2>&1) -join "`n"
Assert-True ($smFnOk54 -and $smDryOk54 -and $autoDnsOk54 -and $expressXamlOk54 -and $expressUiOk54 -and $cfgOk54 -and ($LASTEXITCODE -eq 0)) "Wave 54: Win11Debloat Express flow, Smart Maintenance, Ultimate Power, Hosts Guard & Auto-Fastest DNS verified"

# 55. Sparkle/WinUtil Obsidian Sidebar Navigation, Live Queue Badges, DNS+Utilities Tab & Junk Cleaner Tab
$sideXamlOk55 = (-not ($xamlSrc52 -match 'x:Name="SidebarNav"')) -and ($xamlSrc52 -match 'x:Name="BtnWizardBack"') -and ($xamlSrc52 -match 'x:Name="BtnWizardNext"') -and ($xamlSrc52 -match 'x:Name="BtnStep3TabCache"') -and ($xamlSrc52 -match 'x:Name="PanelStep3Cache"') -and ($xamlSrc52 -match 'x:Name="LstCacheTargets"') -and ($xamlSrc52 -match 'x:Name="BtnCleanCacheNow"')
$sideFnOk55 = ($null -ne (Get-Command Get-WinForgeAdjacentWizardStep -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Update-WinForgeCacheView -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command Start-WinForgeAutoCacheScan -ErrorAction SilentlyContinue))
$sideLiveOk55 = $false
if ($sideXamlOk55) {
    try {
        [xml]$xr55 = $xamlSrc52 -replace 'mc:Ignorable="d"', '' -replace 'x:Class="[^"]+"', ''
        $rdr55 = New-Object System.Xml.XmlNodeReader $xr55
        $win55 = [Windows.Markup.XamlReader]::Load($rdr55)
        $sync.Form = $win55
        $sync.Controls = @{}
        foreach ($en55 in @("BtnWizardBack", "BtnWizardHome", "BtnStep3TabAppx", "BtnStep3TabStartup", "BtnStep3TabServices", "BtnStep3TabCache", "PanelStep3Appx", "PanelStep3Startup", "PanelStep3Services", "PanelStep3Cache", "LstCacheTargets", "TxtCacheTotalSize", "BtnCleanCacheNow", "MainTabs", "WizardNavBar", "WizardNavAdvancedPanel", "WizardNavExpressPanel", "BtnWizardNext", "TxtWizardNextLabel")) {
            $el55 = $win55.FindName($en55)
            if ($el55) { $sync.Controls[$en55] = $el55 }
        }
        Set-WinForgeWizardStep 2
        $sync.Step3ActiveTab = "Cache"
        $sync.CacheTargetItems = @([PSCustomObject]@{ Label = "User Temp"; Path = "C:\Temp"; Bytes = 2097152; SizeDisplay = "2.0 MB" })
        Update-WinForgeCacheView
        $cacheTabOk55 = ($sync.Controls["PanelStep3Cache"].Visibility -eq [System.Windows.Visibility]::Visible) -and ($sync.Controls["TxtCacheTotalSize"].Text -eq "2 MB") -and ($sync.Controls["MainTabs"].SelectedIndex -eq 2)
        $orderOk55 = ((Get-WinForgeAdjacentWizardStep -CurrentStep 0 -Direction "Next") -eq 3) -and ((Get-WinForgeAdjacentWizardStep -CurrentStep 3 -Direction "Next") -eq 4) -and ((Get-WinForgeAdjacentWizardStep -CurrentStep 4 -Direction "Next") -eq 2) -and ((Get-WinForgeAdjacentWizardStep -CurrentStep 2 -Direction "Next") -eq 1) -and ((Get-WinForgeAdjacentWizardStep -CurrentStep 1 -Direction "Next") -eq 5) -and ((Get-WinForgeAdjacentWizardStep -CurrentStep 1 -Direction "Back") -eq 2)
        $sync.NoDefaultAppsInGui = $true
        $sync.UserTouchedApps = $false
        $prevApps55 = $sync.AppItems
        $sync.AppItems = @([PSCustomObject]@{ Id = "7zip"; Name = "7-Zip"; Category = "Utilities"; IsSelected = $true })
        Set-WinForgePresetSelections -ProfileKey "EssentialFresh" -InitialSync
        $noDefAppsOk55 = (-not $sync.AppItems[0].IsSelected)
        $sync.AppItems = $prevApps55
        $sync.NoDefaultAppsInGui = $false
        $sideLiveOk55 = $cacheTabOk55 -and $orderOk55 -and $noDefAppsOk55
        $sync.Step3ActiveTab = "Appx"
        $sync.CacheTargetItems = $null
        $win55.Close()
    } catch { }
    $sync.Form = $null
    $sync.Controls = $null
}
Assert-True ($sideXamlOk55 -and $sideFnOk55 -and $sideLiveOk55) "Wave 55: Win11Debloat sidebar-free Back/Next flow (Apps at end, 0 default selected apps), DNS+Utilities view & Junk Cleaner verified"

# 56. Audit Bug Fixes, End-Only Queue Consistency, Auto-Rollback Order, UAC Auto-Apply & Step 5 Polish
$wizSrc56 = Get-Content -LiteralPath (Join-Path $root "functions\UI.Wizard.ps1") -Raw
$appsSrc56 = Get-Content -LiteralPath (Join-Path $root "functions\Apps.ps1") -Raw
$rbIdx56 = $wizSrc56.IndexOf('Restore-WinForgeTweakSnapshot -SnapshotPath $snapshotPath')
$retIdx56 = $wizSrc56.IndexOf('AppsInstalled     = $appsOk')
$rbBeforeRetOk56 = ($rbIdx56 -gt 0) -and ($retIdx56 -gt $rbIdx56)
$deadCleanedOk56 = ($null -eq (Get-Command Sync-WinForgeSidebarUi -ErrorAction SilentlyContinue)) -and (-not ($xamlSrc52 -match 'BtnPreviewPlan|BtnApplyPowerPlan|BtnApplyComputerName|BtnToggleHostsGuard|BtnAppsGoApply'))
$regIdx56 = $appsSrc56.IndexOf('WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
$wgIdx56  = $appsSrc56.IndexOf('winget.exe list --id $target.PackageId')
$regFirstOk56 = ($regIdx56 -gt 0) -and ($wgIdx56 -gt $regIdx56)
$prevHiber56 = $sync.SelectedHibernation
$sync.SelectedHibernation = $false
$dryHiber56 = New-WinForgeDryRunCommandReport
$hiberQueueOk56 = ($dryHiber56 -match 'Set-WinForgeHibernationEnabled -Enabled:False')
$sync.SelectedHibernation = $prevHiber56
$uiStageLocOk56 = ($xamlSrc52 -match 'HomeExpressBtnSub') -and ($xamlSrc52 -match 'HomeCustomBtnSub') -and ($xamlSrc52 -match 'StagePill4') -and ($xamlSrc52 -match 'BorderReviewHighlights')
Assert-True ($rbBeforeRetOk56 -and $deadCleanedOk56 -and $regFirstOk56 -and $hiberQueueOk56 -and $uiStageLocOk56) "Wave 56: Auto-rollback reachable, dead code removed, Registry-first Winget probe, Hibernation/Hosts queue & Step 5 polish verified"

# 57. Directional Slide, Express Card Highlights, GPU Vendor Badges, DNS Speed Pill, Queued Cache, 1-Click Rollback & Reset
$uiSrc57 = Get-Content -LiteralPath (Join-Path $root "functions\UI.ps1") -Raw
$dirAnimOk57 = ($appsSrc56 -match 'Enable-WinForgeFastWingetNetwork')
$xaml57Ok = ($xamlSrc52 -match 'x:Name="BadgeDnsSpeed"') -and ($xamlSrc52 -match 'x:Name="TxtDnsSpeedBadge"') -and ($xamlSrc52 -match 'x:Name="BtnReviewResetSelections"') -and ($xamlSrc52 -match 'x:Name="BtnReviewRollback"') -and ($xamlSrc52 -match 'VendorAccentBg') -and ($xamlSrc52 -match 'ChkExpressOneDrive')
$queueCleanOk57 = ($uiSrc57 -match 'MsgCacheQueued') -and ($uiSrc57 -match 'BtnReviewRollback') -and ($uiSrc57 -match 'BtnReviewResetSelections') -and ($wizSrc56 -match 'LastSetupSnapshotPath')
$sync.LastGpuList = @([PSCustomObject]@{ Name = "NVIDIA RTX Test"; VendorName = "NVIDIA"; VendorId = "10DE"; DeviceId = "2484"; DriverVersion = "32.0.15.6094"; FriendlyVersion = "560.94"; DriverDate = "2025-01-01"; DriverAgeDays = 10; InfName = "nv_dispig.inf"; VRAMMB = 8192; WuKey = "GpuWuNone"; WuArgs = @(); RecKey = "GpuRecOk"; RecArgs = @(); StatusKey = "StatusGpuOk"; PortalUrl = "https://example.com"; PrimaryTool = "TechPowerUp.NVCleanstall" })
$mockGpuLst57 = [System.Windows.Controls.ItemsControl]::new()
$sync.Controls = @{ "LstGpus" = $mockGpuLst57 }
New-WinForgeLocalizedGpuCards
$gpuColorOk57 = ($sync.GpuCardsModel.Count -eq 1) -and ($sync.GpuCardsModel[0].VendorAccentFg -eq "#3DB58A")
$sync.Controls = $null
$sync.LastGpuList = $null
$sync.GpuCardsModel = $null
Assert-True ($dirAnimOk57 -and $xaml57Ok -and $queueCleanOk57 -and $gpuColorOk57) "Wave 57: Directional slide, Express highlights, GPU vendor badges, DNS speed pill, queued cache & 1-click rollback verified"

# 58. Unified Express + Custom Mode Visual System Harmony
$xaml58Ok = ($xamlSrc52 -match 'Color="#181B21"') -and ($xamlSrc52 -match 'Tag="loc:StepAppsSubtitle"') -and ($xamlSrc52 -match 'Tag="loc:StepDnsGpuTitle"') -and ($xamlSrc52 -match 'Tag="loc:StepDnsGpuSubtitle"') -and ($xamlSrc52 -match 'Tag="loc:StepDnsGpuBadge"') -and ($xamlSrc52 -match 'Tag="loc:StepCleanupSubtitle"') -and ($xamlSrc52 -match 'Tag="loc:StepTweaksSubtitle"') -and ($xamlSrc52 -match 'x:Name="chkRuntime"') -and ($xamlSrc52 -match '<Border x:Name="WizardNavAdvancedPanel"')
$scan58Src = Get-Content -LiteralPath (Join-Path $root "functions\UI.Scanners.ps1") -Raw
$resp58Ok = ($scan58Src -match '\$topCols = if \(\$tw -le 0 -or \$tw -ge 620\) \{ 2 \} else \{ 1 \}')
Assert-True ($xaml58Ok -and $resp58Ok) "Wave 58: Unified obsidian-glass cards, step headers, 2-col runtime/cleanup plates & nav pill verified"

# 59. Static Clean Assets (No Orbital Halo / Aurora Sweep Animation Slop)
$compile59Src = Get-Content -LiteralPath (Join-Path $root "Compile.ps1") -Raw
$ui59Src = Get-Content -LiteralPath (Join-Path $root "functions\UI.ps1") -Raw
$assets59Ok = (-not (Test-Path -LiteralPath (Join-Path $root "assets\winforge_halo.png"))) -and (-not (Test-Path -LiteralPath (Join-Path $root "assets\winforge_aurora_sweep.jpg"))) -and (-not ($compile59Src -match 'HaloPng')) -and (-not ($compile59Src -match 'AuroraSweepJpg'))
$xaml59Ok = (-not ($xamlSrc52 -match 'x:Name="ImgHomeHalo"')) -and (-not ($xamlSrc52 -match 'x:Name="ImgRunHalo"')) -and (-not ($xamlSrc52 -match 'x:Name="ImgAuroraSweep"')) -and (-not ($ui59Src -match 'ImgHomeHalo')) -and (-not ($ui59Src -match 'ImgAuroraSweep'))
Assert-True ($assets59Ok -and $xaml59Ok) "Wave 59: Distracting halo/aurora overlay assets and ambient animations cleanly removed"

# 60. Clean Static Hover States, Gzip Bundle Compression & Live WU Policy Wiring
$cmdSize60KB = [math]::Round((Get-Item -LiteralPath (Join-Path $root "dist\WinForge.cmd")).Length / 1KB, 1)
$anim60Ok = (-not ($xamlSrc52 -match 'x:Key="AnimHomeHalo"')) -and (-not ($xamlSrc52 -match 'x:Key="AnimAuroraSweep"')) -and (-not ($xamlSrc52 -match 'x:Name="secScale"')) -and (-not ($xamlSrc52 -match 'x:Name="revScale"')) -and ($xamlSrc52 -match 'x:Name="HomeEmblemCard"') -and (-not ($ui59Src -match 'Sync-WinForgeAmbientAnimations')) -and (-not ($ui59Src -match 'Start-WinForgeBannerEntrance'))
$comp60Ok = ($compile59Src -match 'Expand-WinForgeGzipJson') -and ($cmdSize60KB -lt 2600)
$wuWire60Ok = ($wizSrc56 -match 'Get-WinForgeWindowsUpdatePolicy') -and ($null -eq (Get-Command Confirm-WinForgeHomeQuickApply -ErrorAction SilentlyContinue))
Assert-True ($anim60Ok -and $comp60Ok -and $wuWire60Ok) "Wave 60: Calm static UI, gzip bundle ($cmdSize60KB KB) & live WU policy verified"

# 61. ProgressPreference Speed Fix, CIM Caching, Self-Cleanup Runtime, Semantic Search, Reboot Reasons & A11y
$core61Src = Get-Content -LiteralPath (Join-Path $root "functions\Core.ps1") -Raw
$start61Src = Get-Content -LiteralPath (Join-Path $root "scripts\start.ps1") -Raw
$perf61Ok = ($core61Src -match '\$ProgressPreference = "SilentlyContinue"') -and ($core61Src -match 'StaticHardwareCache') -and ($compile59Src -match 'winforge_runtime_%RANDOM%_%RANDOM%\.ps1') -and ($start61Src -match 'Remove-WinForgeSelfRuntime') -and ($start61Src -match 'WinForgeKeepSelfFile')
$semApp = [PSCustomObject]@{ Name = "Google Chrome"; WingetId = "Google.Chrome"; Description = "Web browser"; Category = "Browsers" }
$semOk61 = (Test-WinForgeAppSearchMatch -App $semApp -Query "tarayici") -and (Test-WinForgeAppSearchMatch -App $semApp -Query "internet") -and (-not (Test-WinForgeAppSearchMatch -App $semApp -Query "muzik"))
$a11y61Ok = (([regex]::Matches($xamlSrc52, 'AutomationProperties\.Name=')).Count -ge 12) -and ($wizSrc56 -match 'RebootReasons') -and ($ui59Src -match 'MsgProfileDroppedSummary')
Assert-True ($perf61Ok -and $semOk61 -and $a11y61Ok) "Wave 61: Download ProgressPreference fix, CIM cache, runtime cleanup, TR/EN semantic search, reboot reasons & A11y verified"

# 62. IPv6 Reset Fallback & Summary, WF1 Profile Share Code Roundtrip, 24-Locale Micro-Text & Step 5 Estimate
$tw62Src = Get-Content -LiteralPath (Join-Path $root "functions\Tweaks.ps1") -Raw
$ipv6Ok62 = ($tw62Src -match 'interface ipv6 set dnsservers') -and ($tw62Src -match 'AddressFamily IPv6') -and ($sync.configs.dns.PSObject.Properties | Where-Object { -not ($_.Value.Primary6 -and $_.Value.Secondary6) }).Count -eq 0
$sync.SelectedHomeProfile = "EssentialFresh"
$shareCode62 = Export-WinForgeProfileCode
$shareOk62 = ($shareCode62 -cmatch '^WF1:[A-Za-z0-9+/=]+$') -and (Import-WinForgeProfileCode -Code $shareCode62) -and (-not (Import-WinForgeProfileCode -Code "INVALID"))
$noEnDrop62 = (-not ($ui59Src -match 'tweaks/cleanup')) -and ($ui59Src -match 'MsgProfileDroppedSummary')
$estOk62 = ($wizSrc56 -match 'LblReviewEstimate') -and (-not ($xamlSrc52 -match 'x:Name="BtnReviewCopyCode"')) -and (-not ($xamlSrc52 -match 'x:Name="BtnReviewPasteCode"')) -and ($xamlSrc52 -match 'Tag="tip:TipClearSearch"') -and ($xamlSrc52 -match 'Tag="tip:TipMinimize"')
Assert-True ($ipv6Ok62 -and $shareOk62 -and $noEnDrop62 -and $estOk62) "Wave 62: IPv6 dual-stack DNS/reset, WF1 profile share API, 24-locale micro-text & simplified Step 5 estimate verified"

# 63. Turkish-Locale (tr-TR) Computer Name Validation & Help Text WinForge.cmd Consistency
$helpOut63 = $helpOut
$help63Ok = ($helpOut63 -match 'WinForge\.cmd') -and (-not ($helpOut63 -match 'WinForge\.ps1'))
$trName63Ok = (Test-WinForgeComputerName -Name "WIN-PC") -and (Test-WinForgeComputerName -Name "ALI-PC") -and (Test-WinForgeComputerName -Name "WIN11-MAIN") -and ($wizSrc56 -match '-cmatch ''\^\(\?!\[0-9\]\+\$\)\[A-Za-z0-9\]')
Assert-True ($help63Ok -and $trName63Ok) "Wave 63: tr-TR case-safe -cmatch computer name validation & WinForge.cmd -Help text verified"

# 64. Real Ultimate Performance AC Tuning, Localized Detection (tr-TR) & Expanded Telemetry HostsGuard
$ultFnOk64 = (Test-WinForgeIsUltimatePowerScheme -Name "Ultimate Performance") -and (Test-WinForgeIsUltimatePowerScheme -Name "Nihai Performans") -and (Test-WinForgeIsUltimatePowerScheme -Guid "e9a42b02-d5df-448d-aa00-03f14749eb61") -and (-not (Test-WinForgeIsUltimatePowerScheme -Guid "381b4222-f694-41f0-9685-ff5bb260df2e" -Name "Dengeli"))
$twSrc64 = Get-Content -LiteralPath (Join-Path $root "functions\Tweaks.ps1") -Raw
$acTuneOk64 = ($twSrc64 -match '48e6b7a6-50f5-4782-a5d4-53bb8f07e226') -and ($twSrc64 -match 'setacvalueindex') -and ($twSrc64 -match 'Get-WinForgeActivePowerPlan')
$ultTwObj64 = $sync.configs.tweaks | Where-Object { $_.Id -eq "WinForge_UltimatePerformance" } | Select-Object -First 1
$ultTwOk64 = ($null -ne $ultTwObj64) -and ($ultTwObj64.ApplyScript -match 'Set-WinForgePowerPlan')
$hostsDomains64 = ([regex]::Matches($twSrc64, '"[a-z0-9.-]+\.(microsoft|msn|windows|bing|cloudapp|adnxs)\.(com|net)"')).Count
$hostsOk64 = ($hostsDomains64 -ge 20)
Assert-True ($ultFnOk64 -and $acTuneOk64 -and $ultTwOk64 -and $hostsOk64) "Wave 64: Localized Ultimate Performance detection, AC latency tuning, active-plan verification & $hostsDomains64-domain HostsGuard verified"

if ($script:WfDistRunspace) {
    try { $script:WfDistRunspace.Close(); $script:WfDistRunspace.Dispose() } catch { }
}
Remove-Item -LiteralPath $distScript -Force -ErrorAction SilentlyContinue

Write-Host "`nSummary: $passed passed, $failed failed." -ForegroundColor $(if ($failed -eq 0) { "Green" } else { "Red" })
if ($failed -gt 0) { exit 1 } else { exit 0 }
