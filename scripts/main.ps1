# WinForge Main Entrypoint - Dedicated STA UI Runspace & Headless Execution (WinUtil Architecture)

if (-not $sync.IsCompiled) {
    $rootDir = Split-Path -Parent $PSScriptRoot
    if (-not $sync) {
        $sync = [Hashtable]::Synchronized(@{})
        $sync.RequestedLocale = $Locale
        $sync.configs = @{}
        $logDir = Join-Path $env:TEMP "WinForge"
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }
        $sync.LogFile = Join-Path $logDir "winforge.log"
    }

    $funcFiles = Get-ChildItem -Path (Join-Path $rootDir "functions") -Filter "*.ps1" | Sort-Object Name
    foreach ($f in $funcFiles) {
        . $f.FullName
    }

    $cfgFiles = Get-ChildItem -Path (Join-Path $rootDir "config") -Filter "*.json"
    foreach ($c in $cfgFiles) {
        $raw = [System.IO.File]::ReadAllText($c.FullName, [System.Text.Encoding]::UTF8)
        $sync.configs[$c.BaseName] = $raw | ConvertFrom-Json
    }

    $assetsObj = [ordered]@{
        LogoPng   = ""
        HeaderJpg = ""
        LogoIco   = ""
    }
    $logoPngPath = Join-Path $rootDir "assets\winforge_logo.png"
    $hdrJpgPath  = Join-Path $rootDir "assets\winforge_header_opt.jpg"
    $icoPath     = Join-Path $rootDir "assets\winforge.ico"
    if (Test-Path $logoPngPath) { $assetsObj.LogoPng = [Convert]::ToBase64String([IO.File]::ReadAllBytes($logoPngPath)) }
    if (Test-Path $hdrJpgPath)  { $assetsObj.HeaderJpg = [Convert]::ToBase64String([IO.File]::ReadAllBytes($hdrJpgPath)) }
    if (Test-Path $icoPath)     { $assetsObj.LogoIco = [Convert]::ToBase64String([IO.File]::ReadAllBytes($icoPath)) }
    $sync.configs.assets = [pscustomobject]$assetsObj

    $sync.XamlText = [System.IO.File]::ReadAllText((Join-Path $rootDir "xaml\MainWindow.xaml"), [System.Text.Encoding]::UTF8)
}

function Invoke-WinForgeHeadlessPlan {
    param(
        [string[]]$Apps = @(),
        [string[]]$Tweaks = @(),
        [string[]]$DebloatIds = @(),
        [bool]$DebloatSafe = $false,
        [bool]$OneDrive = $false,
        [bool]$RemoveEdge = $false,
        [bool]$DisableDefender = $false,
        [bool]$RemoveXbox = $false,
        [bool]$CleanCache = $false,
        [string]$Dns = "__KEEP__",
        [switch]$DryRun,
        [switch]$Revert,
        [switch]$SkipRestorePoint
    )
    $tweakAction = if ($Revert) { "Revert" } else { "Apply" }
    $targetDebloat = @($DebloatIds | Where-Object { $_ })
    if ($targetDebloat.Count -eq 0 -and $DebloatSafe) {
        $targetDebloat = @($sync.configs.appx_debloat | Where-Object { $_.SelectedByDefault } | ForEach-Object { $_.PackageId })
    }
    if ($DryRun) {
        $appList = @($Apps | Where-Object { $_ })
        $twList = @($Tweaks | Where-Object { $_ })
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] Previewing plan without modifying Windows (TweakAction=$tweakAction):"
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] Apps ($($appList.Count)): $($appList -join ', ')"
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] Tweaks ($($twList.Count) - $tweakAction): $($twList -join ', ')"
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] Cleanup Appx ($($targetDebloat.Count)): $($targetDebloat -join ', ') | OneDrive=$OneDrive | Edge=$RemoveEdge | Defender=$DisableDefender | Xbox=$RemoveXbox | Cache=$CleanCache | DNS=$Dns"
        return $true
    }
    if (Get-Command Set-WinForgeSleepPrevention -ErrorAction SilentlyContinue) { $null = Set-WinForgeSleepPrevention -Enable $true }
    $hadFailure = $false
    try {
        if (-not $SkipRestorePoint -and (Test-WinForgeAdmin)) {
            $null = New-WinForgeRestorePoint
        }
        if (-not $Revert -and $Apps -and $Apps.Count -gt 0) {
            $appRes = Install-WinForgeApps -AppIds $Apps
            if ($appRes -and $appRes.Failed -gt 0) { $hadFailure = $true }
        }
        $appliedTweaks = @()
        if ($Tweaks -and $Tweaks.Count -gt 0) {
            foreach ($twId in $Tweaks) {
                $tw = $sync.configs.tweaks | Where-Object { $_.Id -eq $twId } | Select-Object -First 1
                if ($tw) {
                    $appliedTweaks += $tw
                    $twOk = Invoke-WinForgeTweak -Tweak $tw -Action $tweakAction
                    if (-not $twOk) { $hadFailure = $true }
                }
            }
        }
        if (-not $Revert) {
            if ($Dns -eq "__DHCP__") {
                if (-not (Invoke-WinForgePhysicalAdaptersDns -Reset)) { $hadFailure = $true }
            } elseif ($Dns -and $Dns -ne "__KEEP__") {
                if (-not (Invoke-WinForgePhysicalAdaptersDns -ProviderName $Dns)) { $hadFailure = $true }
            }
            if ($targetDebloat.Count -gt 0) { $null = Remove-WinForgeAppxPackages -PackageIds $targetDebloat }
            if ($OneDrive) { if (-not (Invoke-WinForgeOneDriveUninstall)) { $hadFailure = $true } }
            if ($RemoveEdge) { if (-not (Invoke-WinForgeEdgeUninstall)) { $hadFailure = $true } }
            if ($DisableDefender) { if (-not (Invoke-WinForgeDisableDefender)) { $hadFailure = $true } }
            if ($RemoveXbox) { if (-not (Invoke-WinForgeXboxUninstall)) { $hadFailure = $true } }
        }
        if (-not $Revert -and $CleanCache -and (Get-Command Invoke-WinForgePostCacheCleanup -ErrorAction SilentlyContinue)) {
            $null = Invoke-WinForgePostCacheCleanup
        }
        if (($appliedTweaks.Count -gt 0 -or $targetDebloat.Count -gt 0 -or $RemoveEdge -or $DisableDefender -or $RemoveXbox) -and (Get-Command Invoke-WinForgeAutoShellRefresh -ErrorAction SilentlyContinue)) {
            Invoke-WinForgeAutoShellRefresh -Tweaks $appliedTweaks
        }
    } finally {
        if (Get-Command Set-WinForgeSleepPrevention -ErrorAction SilentlyContinue) { $null = Set-WinForgeSleepPrevention -Enable $false }
    }
    return (-not $hadFailure)
}

if ($Help) {
    Write-Host @"
WinForge CLI Usage:
  .\WinForge.ps1                                              Launch WPF Wizard GUI
  .\WinForge.ps1 -ListPresets                                 List built-in setup presets
  .\WinForge.ps1 -Headless -Preset DeveloperWorkstation         Apply Developer preset headlessly
  .\WinForge.ps1 -Headless -Preset EssentialFresh -DryRun     Preview Standard preset safely
  .\WinForge.ps1 -Headless -Preset EssentialFresh -Revert     Revert tweaks in a preset
  .\WinForge.ps1 -Headless -Config .\profile.json             Apply custom JSON profile
  .\WinForge.ps1 -Headless -UpgradeAll                        Upgrade all installed Winget apps
  Flags: -Locale <code> | -SkipRestorePoint | -NoElevation | -Help
"@
    if ($env:WINFORGE_HEADLESS_CHILD -eq "1" -or $script:WinForgeIsFileProcess) { exit 0 }
    return
}

if ($ListPresets) {
    foreach ($pk in @("EssentialFresh", "DeveloperWorkstation")) {
        $pr = Resolve-WinForgePreset -PresetKey $pk
        if ($pr) {
            Write-Host ("{0,-22} Apps: {1,3}  Tweaks: {2,3}  CleanupSafe: {3}" -f $pk, $pr.Apps.Count, $pr.Tweaks.Count, [bool]$pr.DebloatDefaultSafe)
        }
    }
    if ($env:WINFORGE_HEADLESS_CHILD -eq "1" -or $script:WinForgeIsFileProcess) { exit 0 }
    return
}

# Headless CLI Execution Mode
if ($Headless -or $Preset -or $Config -or $DryRun -or $Revert -or $UpgradeAll) {
    $sync.CurrentLocale = Resolve-WinForgeLocale -RequestedLocale $Locale
    Write-WinForgeLog -Component "Headless" -Message "Starting headless WinForge execution (Locale: $($sync.CurrentLocale), DryRun: $([bool]$DryRun), Revert: $([bool]$Revert), UpgradeAll: $([bool]$UpgradeAll))..."

    $headlessOk = $true
    if ($UpgradeAll) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] Would run silent 'winget upgrade --all' for installed applications."
        } else {
            $upCode = Update-WinForgeInstalledApps
            if (-not (Test-WinForgeWingetSuccessCode -ExitCode ([int]$upCode))) { $headlessOk = $false }
        }
    }
    $targetPreset = if ($Preset) { $Preset } elseif (($DryRun -or $Revert) -and -not $Config -and -not $UpgradeAll) { "EssentialFresh" } else { "" }
    if ($targetPreset) {
        $pObj = Resolve-WinForgePreset -PresetKey $targetPreset
        if (-not $pObj) { throw "Unknown preset '$targetPreset'." }
        if (-not (Invoke-WinForgeHeadlessPlan -Apps ([string[]]$pObj.Apps) -Tweaks ([string[]]$pObj.Tweaks) -DebloatSafe ([bool]$pObj.DebloatDefaultSafe) -DryRun:$DryRun -Revert:$Revert -SkipRestorePoint:$SkipRestorePoint)) {
            $headlessOk = $false
        }
    }

    if ($Config) {
        $cfgObj = [System.IO.File]::ReadAllText($Config, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if (-not $Locale -and $cfgObj.PSObject.Properties["Locale"] -and $cfgObj.Locale) {
            $sync.CurrentLocale = Resolve-WinForgeLocale -RequestedLocale ([string]$cfgObj.Locale)
        }
        $cfgDns = if ($cfgObj.PSObject.Properties["Dns"] -and $cfgObj.Dns) { [string]$cfgObj.Dns } else { "__KEEP__" }
        $cfgOd  = [bool]($cfgObj.PSObject.Properties["OneDrive"] -and $cfgObj.OneDrive)
        $cfgEdge = [bool]($cfgObj.PSObject.Properties["RemoveEdge"] -and $cfgObj.RemoveEdge)
        $cfgDef  = [bool]($cfgObj.PSObject.Properties["DisableDefender"] -and $cfgObj.DisableDefender)
        $cfgXbox  = [bool]($cfgObj.PSObject.Properties["RemoveXbox"] -and $cfgObj.RemoveXbox)
        $cfgCache = [bool]($cfgObj.PSObject.Properties["CleanCache"] -and $cfgObj.CleanCache)
        if (-not (Invoke-WinForgeHeadlessPlan -Apps ([string[]]$cfgObj.Apps) -Tweaks ([string[]]$cfgObj.Tweaks) -DebloatIds ([string[]]$cfgObj.Debloat) -OneDrive $cfgOd -RemoveEdge $cfgEdge -DisableDefender $cfgDef -RemoveXbox $cfgXbox -CleanCache $cfgCache -Dns $cfgDns -DryRun:$DryRun -Revert:$Revert -SkipRestorePoint:$SkipRestorePoint)) {
            $headlessOk = $false
        }
    }
    if (-not $headlessOk) {
        Write-WinForgeLog -Level "ERROR" -Component "Headless" -Message "Headless run finished with one or more errors."
        $global:LASTEXITCODE = 1
        if ($env:WINFORGE_HEADLESS_CHILD -eq "1" -or $script:WinForgeIsFileProcess) { exit 1 }
        return 1
    }
    Write-WinForgeLog -Level "OK" -Component "Headless" -Message "Headless run completed."
    if ($env:WINFORGE_HEADLESS_CHILD -eq "1" -or $script:WinForgeIsFileProcess) { exit 0 }
    return
}

# Build dedicated STA Runspace for the WPF UI (WinUtil pattern: works from MTA, STA, or in-memory iex!)
function New-WinForgeUISessionState {
    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $iss.Variables.Add((New-Object System.Management.Automation.Runspaces.SessionStateVariableEntry("sync", $sync, "Shared state")))
    $funcs = Get-ChildItem Function:\ | Where-Object {
        $_.Name -like "*-WinForge*" -or $_.Name -eq "Show-WinForgeUI"
    }
    foreach ($f in $funcs) {
        $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry($f.Name, $f.Definition)))
    }
    return $iss
}

$uiFailed = $false
$sync.UIRunspace = [runspacefactory]::CreateRunspace($Host, (New-WinForgeUISessionState))
$sync.UIRunspace.ApartmentState = "STA"
$sync.UIRunspace.ThreadOptions = "ReuseThread"
$sync.UIRunspace.Open()

$uiShell = [powershell]::Create()
$uiShell.Runspace = $sync.UIRunspace
[void]$uiShell.AddScript({
    try {
        Show-WinForgeUI
    } catch {
        $errMsg = "WinForge failed to start: $($_.Exception.Message)"
        Write-WinForgeLog -Level "ERROR" -Component "UI" -Message $errMsg
        try {
            Add-Type -AssemblyName PresentationFramework -ErrorAction SilentlyContinue
            [System.Windows.MessageBox]::Show($errMsg + "`n`nLog: $($sync.LogFile)", "WinForge", "OK", "Error") | Out-Null
        } catch { }
        throw
    }
})

$uiHandle = $uiShell.BeginInvoke()

while (-not $uiHandle.AsyncWaitHandle.WaitOne(250)) { }

try {
    $uiShell.EndInvoke($uiHandle) | Out-Null
} catch {
    $uiFailed = $true
    Write-WinForgeLog -Level "ERROR" -Component "UI" -Message "UI runspace stopped: $($_.Exception.Message)"
}

$uiShell.Dispose()
$sync.UIRunspace.Dispose()
$sync.Remove("UIRunspace")

Close-WinForgeRunspacePool
[System.GC]::Collect()

if ($uiFailed) {
    Write-Host "`nPress Enter to close..." -ForegroundColor Yellow
    $null = Read-Host
    $global:LASTEXITCODE = 1
    if ($script:WinForgeIsFileProcess) { exit 1 }
    return 1
}
