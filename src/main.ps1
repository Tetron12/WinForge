# WinForge Main Entrypoint - Dedicated STA UI Runspace & Headless Execution (WinUtil Architecture)

if (-not $sync["IsCompiled"]) {
    $rootDir = Split-Path -Parent $PSScriptRoot
    if (-not $sync) {
        $sync = [Hashtable]::Synchronized(@{})
        $sync.RequestedLocale = $Locale
        $sync.configs = @{}
        $sync.PendingLogQueue = [System.Collections.Concurrent.ConcurrentQueue[hashtable]]::new()
        $logDir = Join-Path $env:TEMP "WinForge"
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }
        $sync.LogFile = Join-Path $logDir "winforge.log"
    }

    $funcFiles = @(
        Get-ChildItem -Path (Join-Path $rootDir "src\core") -Filter "*.ps1" | Sort-Object Name
        Get-ChildItem -Path (Join-Path $rootDir "src\ui") -Filter "*.ps1" | Sort-Object Name
    )
    foreach ($f in $funcFiles) {
        . $f.FullName
    }

    $cfgFiles = Get-ChildItem -Path (Join-Path $rootDir "config") -Filter "*.json" | Sort-Object Name
    foreach ($c in $cfgFiles) {
        $raw = [System.IO.File]::ReadAllText($c.FullName, [System.Text.Encoding]::UTF8)
        $sync.configs[$c.BaseName] = $raw | ConvertFrom-Json
    }
    $sync.LazyI18nPaths = @{}
    $i18nDir = Join-Path $rootDir "config\i18n"
    if (Test-Path -LiteralPath $i18nDir) {
        foreach ($lf in (Get-ChildItem -Path $i18nDir -Filter "*.json" | Sort-Object Name)) {
            $sync.LazyI18nPaths[$lf.BaseName] = $lf.FullName
        }
    }

    $assetsObj = [ordered]@{
        LogoPng   = ""
        LogoIco   = ""
    }
    $logoPngPath = Join-Path $rootDir ".github\logo.png"
    if (Test-Path $logoPngPath) { $assetsObj.LogoPng = [Convert]::ToBase64String([IO.File]::ReadAllBytes($logoPngPath)) }
    $sync.configs.assets = [pscustomobject]$assetsObj

    $sync.XamlText = [System.IO.File]::ReadAllText((Join-Path $rootDir "src\MainWindow.xaml"), [System.Text.Encoding]::UTF8)
}

function Invoke-WinForgeHeadlessPlan {
    param(
        [string[]]$Apps = @(),
        [object[]]$CustomApps = @(),
        [string[]]$RuntimeIds = @(),
        [string[]]$Tweaks = @(),
        [string[]]$DebloatIds = @(),
        [bool]$DebloatSafe = $false,
        [bool]$OneDrive = $false,
        [bool]$RemoveEdge = $false,
        [bool]$DisableDefender = $false,
        [bool]$RemoveXbox = $false,
        [bool]$CleanCache = $false,
        [bool]$DisableNewStartup = $false,
        [bool]$CleanNewShortcuts = $false,
        [string]$ComputerName = "",
        [bool]$GpuPrimaryTool = $false,
        [bool]$GpuDdu = $false,
        [string]$WingetScope = "",
        [string]$UpdatePolicy = "Keep",
        [string]$PowerPlanGuid = "",
        [object]$Hibernation = $null,
        [object]$HostsGuard = $null,
        [bool]$SmartMaintenance = $false,
        [hashtable]$ServiceModes = @{},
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
    $resolvedAppIds = @($Apps | Where-Object { $_ })
    foreach ($ca in $CustomApps) {
        $wid = if ($ca -is [string]) { $ca } elseif ($ca.WingetId) { [string]$ca.WingetId } elseif ($ca.Id) { [string]$ca.Id } else { "" }
        if ($wid -and ($resolvedAppIds -notcontains $wid)) { $resolvedAppIds += $wid }
    }
    $queuedWingetSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($aid in $resolvedAppIds) {
        $appDef = $sync.configs.applications | Where-Object { $_.Id -eq $aid -or $_.WingetId -eq $aid } | Select-Object -First 1
        $wid = if ($appDef -and $appDef.WingetId) { [string]$appDef.WingetId } else { [string]$aid }
        if ($wid) { $null = $queuedWingetSet.Add($wid) }
    }
    $extraWingetIds = @()
    if ($GpuPrimaryTool -and (Get-Command Get-WinForgeGpuDiagnostics -ErrorAction SilentlyContinue)) {
        foreach ($g in (Get-WinForgeGpuDiagnostics)) {
            if ($g.PrimaryTool -and (-not $queuedWingetSet.Contains([string]$g.PrimaryTool)) -and ($extraWingetIds -notcontains $g.PrimaryTool)) {
                $extraWingetIds += [string]$g.PrimaryTool
            }
        }
    }
    if ($GpuDdu -and (-not $queuedWingetSet.Contains("Wagnardsoft.DisplayDriverUninstaller")) -and ($extraWingetIds -notcontains "Wagnardsoft.DisplayDriverUninstaller")) {
        $extraWingetIds += "Wagnardsoft.DisplayDriverUninstaller"
    }
    if ($RuntimeIds -and $RuntimeIds.Count -gt 0 -and $sync.configs.gpu_drivers -and $sync.configs.gpu_drivers.CoreRuntimes) {
        foreach ($rt in $sync.configs.gpu_drivers.CoreRuntimes) {
            if (($RuntimeIds -contains $rt.Id) -and $rt.WingetId -and (-not $queuedWingetSet.Contains([string]$rt.WingetId)) -and ($extraWingetIds -notcontains $rt.WingetId)) {
                $extraWingetIds += [string]$rt.WingetId
            }
        }
    }

    $targetTweakObjs = @()
    foreach ($twId in @($Tweaks | Where-Object { $_ })) {
        $twObj = $sync.configs.tweaks | Where-Object { $_.Id -eq $twId } | Select-Object -First 1
        if ($twObj -and (Test-WinForgeTweakSupported -Tweak $twObj)) { $targetTweakObjs += $twObj }
    }

    if ($DryRun) {
        $scopeNote = if ($WingetScope) { " --scope $WingetScope" } else { "" }
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] Previewing command plan without modifying Windows (TweakAction=$tweakAction):"
        if (-not $Revert) {
            foreach ($gid in $extraWingetIds) {
                $t = Resolve-WinForgeWingetTarget -RawId $gid
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] winget install --id $($t.PackageId) --exact$scopeNote --silent"
            }
            foreach ($aid in $resolvedAppIds) {
                $appDef = $sync.configs.applications | Where-Object { $_.Id -eq $aid -or $_.WingetId -eq $aid } | Select-Object -First 1
                $wid = if ($appDef -and $appDef.WingetId) { $appDef.WingetId } else { $aid }
                $t = Resolve-WinForgeWingetTarget -RawId $wid
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] winget install --id $($t.PackageId) --exact$scopeNote --silent ($aid)"
            }
        }
        foreach ($tw in $targetTweakObjs) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [$tweakAction Tweak] $($tw.Title) ($($tw.Id))"
            if ($tw.Registry) {
                foreach ($r in $tw.Registry) {
                    $valStr = if ($Revert) { [string]$r.DefaultValue } else { [string]$r.ApplyValue }
                    Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN]   REG $($r.Path)\$($r.Name) = $valStr"
                }
            }
        }
        if (-not $Revert) {
            if ($SmartMaintenance -and (Get-Command Invoke-WinForgeSmartMaintenance -ErrorAction SilentlyContinue)) {
                $null = Invoke-WinForgeSmartMaintenance -DryRun
            }
            if ($UpdatePolicy -and $UpdatePolicy -ne "Keep") {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [UpdatePolicy] Set-WinForgeWindowsUpdatePolicy -PolicyMode $UpdatePolicy"
            }
            if ($PowerPlanGuid) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [PowerPlan] powercfg /setactive $PowerPlanGuid"
            }
            if ($null -ne $Hibernation) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Power] powercfg /hibernate $(if ([bool]$Hibernation) { 'on' } else { 'off' })"
            }
            if ($null -ne $HostsGuard) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [HostsGuard] Invoke-WinForgeHostsTelemetryGuard -Enable:$([bool]$HostsGuard)"
            }
            if ($ServiceModes -and $ServiceModes.Count -gt 0) {
                $svcPreview = ($ServiceModes.Keys | Sort-Object | ForEach-Object { "$_=$($ServiceModes[$_])" }) -join ", "
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Services] Set startup modes for $($ServiceModes.Count) service(s): $svcPreview"
            }
            if ($Dns -eq "__DHCP__") {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [DNS] Set-DnsClientServerAddress -ResetServerAddresses"
            } elseif ($Dns -eq "__AUTO__") {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [DNS] Benchmark fastest DNS resolver and apply + DoH"
            } elseif ($Dns -and $Dns -ne "__KEEP__") {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [DNS] Set-DnsClientServerAddress + DoH ($Dns)"
            }
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] Cleanup Appx ($($targetDebloat.Count)): $($targetDebloat -join ', ') | OneDrive=$OneDrive | Edge=$RemoveEdge | Defender=$DisableDefender | Xbox=$RemoveXbox | Cache=$CleanCache | DisableNewStartup=$DisableNewStartup | CleanNewShortcuts=$CleanNewShortcuts"
            if ($CleanCache -and (Get-Command Invoke-WinForgePostCacheCleanup -ErrorAction SilentlyContinue)) {
                $null = Invoke-WinForgePostCacheCleanup -DryRun
            }
            if (Get-Command Invoke-WinForgeDeepLeftoverCleanup -ErrorAction SilentlyContinue) {
                $null = Invoke-WinForgeDeepLeftoverCleanup -RemovedAppxIds $targetDebloat -OneDrive:$OneDrive -Edge:$RemoveEdge -Defender:$DisableDefender -Xbox:$RemoveXbox -GeneralLeftovers -DryRun
            }
            if ($DisableNewStartup) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Startup] Disable newly added startup entries after app installation"
            }
            if ($CleanNewShortcuts) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Shortcuts] Remove newly added desktop .lnk/.url shortcuts after app installation"
            }
            if ($ComputerName) {
                $null = Set-WinForgeComputerName -NewName $ComputerName -DryRun
            }
        }
        return $true
    }
    if (Get-Command Set-WinForgeSleepPrevention -ErrorAction SilentlyContinue) { $null = Set-WinForgeSleepPrevention -Enable $true }
    $hadFailure = $false
    try {
        if (-not $SkipRestorePoint -and (Test-WinForgeAdmin)) {
            $null = New-WinForgeRestorePoint
        }
        if (-not $Revert -and $SmartMaintenance -and (Get-Command Invoke-WinForgeSmartMaintenance -ErrorAction SilentlyContinue)) {
            $hasAnyAppWork = ($extraWingetIds.Count -gt 0 -or $resolvedAppIds.Count -gt 0)
            $null = Invoke-WinForgeSmartMaintenance -SkipWinget:(-not $hasAnyAppWork)
        }
        # Stage 2: Tweaks, Update Policy, Power Plan, Hibernation, Hosts Guard & DNS
        $appliedTweaks = @()
        $snapshotPath = ""
        $undoStatePath = ""
        if ($targetTweakObjs.Count -gt 0) {
            if ($tweakAction -eq "Apply" -and (Get-Command New-WinForgeTweakSnapshot -ErrorAction SilentlyContinue)) {
                $snapshotPath = New-WinForgeTweakSnapshot -Tweaks $targetTweakObjs
            }
        }
        if (-not $Revert -and (Get-Command New-WinForgeUndoState -ErrorAction SilentlyContinue)) {
            $queuedSvcsForUndo = @()
            if ($ServiceModes -and $ServiceModes.Count -gt 0) {
                foreach ($sk in $ServiceModes.Keys) {
                    $queuedSvcsForUndo += [PSCustomObject]@{ Name = [string]$sk; StartMode = [string]$ServiceModes[$sk] }
                }
            }
            $willChangeDns = ($Dns -and $Dns -ne "__KEEP__")
            $undoStatePath = New-WinForgeUndoState `
                -RegistrySnapshotPath $snapshotPath `
                -QueuedServices $queuedSvcsForUndo `
                -HostsGuardPlanned ($HostsGuard -eq $true) `
                -DnsChangePlanned $willChangeDns `
                -PowerPlanPlanned ([bool]$PowerPlanGuid) `
                -HibernationPlanned ($null -ne $Hibernation) `
                -RemoveOneDrive ([bool]$OneDrive) `
                -RemoveEdge ([bool]$RemoveEdge) `
                -DisableDefender ([bool]$DisableDefender) `
                -RemoveXbox ([bool]$RemoveXbox) `
                -RemovedAppxIds $targetDebloat
        }
        if ($targetTweakObjs.Count -gt 0) {
            $isLaptop = $false
            if ($tweakAction -eq "Apply") {
                try { $isLaptop = [bool](Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue) } catch { <# Default to desktop when battery CIM query fails #> $null = $_ }
            }
            foreach ($tw in $targetTweakObjs) {
                if ($tweakAction -eq "Apply" -and $isLaptop -and ($tw.Id -in @("WinForge_UltimatePerformance", "FC_DisablePowerThrottling"))) {
                    Write-WinForgeLog -Level "INFO" -Component "Power" -Message "Skipped '$($tw.Id)' on battery-powered laptop to preserve thermals and battery life."
                    continue
                }
                $appliedTweaks += $tw
                $twOk = Invoke-WinForgeTweak -Tweak $tw -Action $tweakAction
                if (-not $twOk) { $hadFailure = $true }
            }
        }
        if (-not $Revert -and $UpdatePolicy -and $UpdatePolicy -ne "Keep" -and (Get-Command Set-WinForgeWindowsUpdatePolicy -ErrorAction SilentlyContinue)) {
            if (-not (Set-WinForgeWindowsUpdatePolicy -PolicyMode $UpdatePolicy)) { $hadFailure = $true }
        }
        if (-not $Revert -and $PowerPlanGuid -and (Get-Command Set-WinForgePowerPlan -ErrorAction SilentlyContinue)) {
            if (-not (Set-WinForgePowerPlan -PlanGuidOrAlias $PowerPlanGuid)) { $hadFailure = $true }
        }
        if (-not $Revert -and ($null -ne $Hibernation) -and (Get-Command Set-WinForgeHibernationEnabled -ErrorAction SilentlyContinue)) {
            if (-not (Set-WinForgeHibernationEnabled -Enabled ([bool]$Hibernation))) { $hadFailure = $true }
        }
        if (-not $Revert -and ($null -ne $HostsGuard) -and (Get-Command Invoke-WinForgeHostsTelemetryGuard -ErrorAction SilentlyContinue)) {
            if (-not (Invoke-WinForgeHostsTelemetryGuard -Enable ([bool]$HostsGuard))) { $hadFailure = $true }
        }
        if (-not $Revert) {
            if ($Dns -eq "__DHCP__") {
                if (-not (Invoke-WinForgePhysicalAdaptersDns -Reset)) { $hadFailure = $true }
            } elseif ($Dns -eq "__AUTO__") {
                $autoDnsKey = if (Get-Command Select-WinForgeFastestDnsProvider -ErrorAction SilentlyContinue) { Select-WinForgeFastestDnsProvider } else { "" }
                if ($autoDnsKey) {
                    if (-not (Invoke-WinForgePhysicalAdaptersDns -ProviderName $autoDnsKey)) { $hadFailure = $true }
                } else {
                    Write-WinForgeLog -Level "WARN" -Component "DNS" -Message "Auto-DNS benchmark skipped (no reachable resolver)."
                }
            } elseif ($Dns -and $Dns -ne "__KEEP__") {
                if (-not (Invoke-WinForgePhysicalAdaptersDns -ProviderName $Dns)) { $hadFailure = $true }
            }

            # Stage 3: Cleanup, Services & Optional Components (matches GUI stage order)
            $confirmedRemovedAppxIds = @()
            if ($targetDebloat.Count -gt 0) {
                $rmIdsList = @()
                $null = Remove-WinForgeAppxPackages -PackageIds $targetDebloat -RemovedPackageIds ([ref]$rmIdsList)
                $confirmedRemovedAppxIds = @($rmIdsList)
            }
            if ($ServiceModes -and $ServiceModes.Count -gt 0 -and (Get-Command Set-WinForgeServiceStartMode -ErrorAction SilentlyContinue)) {
                foreach ($sKey in $ServiceModes.Keys) {
                    if (-not (Set-WinForgeServiceStartMode -ServiceName $sKey -StartMode ([string]$ServiceModes[$sKey]) -IgnoreMissing -SkipIfDisabled)) { $hadFailure = $true }
                }
            }
            $odOk = $false; $edgeOk = $false; $defOk = $false; $xboxOk = $false
            if ($OneDrive) { if (Invoke-WinForgeOneDriveUninstall) { $odOk = $true } else { $hadFailure = $true } }
            if ($RemoveEdge) { if (Invoke-WinForgeEdgeUninstall) { $edgeOk = $true } else { $hadFailure = $true } }
            if ($DisableDefender) { if (Invoke-WinForgeDisableDefender) { $defOk = $true } else { $hadFailure = $true } }
            if ($RemoveXbox) { if (Invoke-WinForgeXboxUninstall) { $xboxOk = $true } else { $hadFailure = $true } }
            if ($undoStatePath -and (Get-Command Update-WinForgeUndoState -ErrorAction SilentlyContinue)) {
                $null = Update-WinForgeUndoState -UndoStatePath $undoStatePath -RemovedAppxIds $confirmedRemovedAppxIds -RemovedOneDrive $odOk -RemovedEdge $edgeOk -DisabledDefender $defOk -RemovedXbox $xboxOk -HasOptionalOutcomes
            }
            if (Get-Command Invoke-WinForgeDeepLeftoverCleanup -ErrorAction SilentlyContinue) {
                $null = Invoke-WinForgeDeepLeftoverCleanup -RemovedAppxIds $confirmedRemovedAppxIds -GeneralLeftovers
            }
        }

        # Stage 4: Applications, GPU Tools & Post-App Cleanup (matches GUI stage order)
        $hasAppWork = (-not $Revert) -and ($extraWingetIds.Count -gt 0 -or $resolvedAppIds.Count -gt 0)
        $baselineStartupKeys = if ($hasAppWork -and $DisableNewStartup -and (Get-Command Get-WinForgeStartupItems -ErrorAction SilentlyContinue)) {
            @(Get-WinForgeStartupItems | ForEach-Object { [string]$_.Key })
        } else { @() }
        $baselineShortcutPaths = if ($hasAppWork -and $CleanNewShortcuts -and (Get-Command Get-WinForgeDesktopShortcutSnapshot -ErrorAction SilentlyContinue)) {
            @(Get-WinForgeDesktopShortcutSnapshot)
        } else { @() }
        if (-not $Revert -and $extraWingetIds.Count -gt 0) {
            if (Resolve-WinForgeAutoWinget) {
                foreach ($gPkg in $extraWingetIds) {
                    $gNorm = Resolve-WinForgeWingetTarget -RawId $gPkg
                    $gExpName = switch ($gNorm.PackageId) {
                        "TechPowerUp.NVCleanstall"             { "NVCleanstall" }
                        "TechPowerUp.GPU-Z"                    { "GPU-Z" }
                        "Intel.IntelDriverAndSupportAssistant" { "Intel Driver & Support Assistant" }
                        "Wagnardsoft.DisplayDriverUninstaller" { "Display Driver Uninstaller" }
                        default                                { "" }
                    }
                    $gCode = Invoke-WinForgeWingetInstallById -RawId $gPkg -Scope $WingetScope
                    if (-not (Test-WinForgeWingetSuccessCode -ExitCode ([int]$gCode))) {
                        $hadFailure = $true
                    } elseif (-not (Test-WinForgeWingetPackageInstalled -RawId $gPkg -ExpectedName $gExpName)) {
                        Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Installer exited ($gCode) but '$gPkg' was not detected after install."
                        $hadFailure = $true
                    }
                }
            } else {
                $hadFailure = $true
            }
        }
        if (-not $Revert -and $resolvedAppIds.Count -gt 0) {
            $appRes = Install-WinForgeApps -AppIds $resolvedAppIds -Scope $WingetScope
            if ($appRes -and $appRes.Failed -gt 0) { $hadFailure = $true }
        }
        if ($hasAppWork -and $DisableNewStartup -and (Get-Command Disable-WinForgeNewStartupEntries -ErrorAction SilentlyContinue)) {
            $null = Disable-WinForgeNewStartupEntries -BaselineKeys $baselineStartupKeys
        }
        if ($hasAppWork -and $CleanNewShortcuts -and (Get-Command Remove-WinForgeNewDesktopShortcuts -ErrorAction SilentlyContinue)) {
            $null = Remove-WinForgeNewDesktopShortcuts -BaselinePaths $baselineShortcutPaths
        }
        if (-not $Revert -and $CleanCache -and (Get-Command Invoke-WinForgePostCacheCleanup -ErrorAction SilentlyContinue)) {
            $null = Invoke-WinForgePostCacheCleanup
        }
        if (-not $Revert -and $ComputerName -and (Get-Command Set-WinForgeComputerName -ErrorAction SilentlyContinue)) {
            $cnRes = Set-WinForgeComputerName -NewName $ComputerName
            if (-not $cnRes.Success) { $hadFailure = $true }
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
  .\WinForge.cmd                                    Launch WPF GUI
  .\WinForge.cmd -DryRunGui                         Launch WPF GUI in Test mode
  .\WinForge.cmd -Headless -DryRun                  Preview default setup safely
  .\WinForge.cmd -Headless -Revert                  Revert default tweaks
  .\WinForge.cmd -Headless -Config .\profile.json   Apply custom JSON profile
  .\WinForge.cmd -Headless -RestoreSnapshot         Restore pre-WinForge registry snapshot
  .\WinForge.cmd -Headless -RestoreUndo             Restore latest full undo state (registry, hosts, DNS, power, services, tasks)
  .\WinForge.cmd -Headless -PowerPlan ULTIMATE      Switch active Windows power plan
  .\WinForge.cmd -Headless -Maintenance SystemHealth Run SystemHealth, WingetReset, or NetworkFlush
  .\WinForge.cmd -Headless -ComputerName DEV-PC     Rename Windows computer (NetBIOS 1-15 chars)
  Flags: -Locale <code> | -WingetScope user|machine | -SkipRestorePoint | -NoElevation | -Help
"@
    if (Get-Command Remove-WinForgeSelfRuntime -ErrorAction SilentlyContinue) { Remove-WinForgeSelfRuntime }
    if ($env:WINFORGE_HEADLESS_CHILD -eq "1" -or $script:WinForgeIsFileProcess) { exit 0 }
    return
}

# Headless CLI Execution Mode
if ($Headless -or $Config -or $DryRun -or $Revert -or $RestoreSnapshot -or $RestoreUndo -or $PowerPlan -or $Maintenance -or $ComputerName) {
    $sync.CurrentLocale = Resolve-WinForgeLocale -RequestedLocale $Locale
    if ($WingetScope) { $sync.WingetScope = $WingetScope }
    Write-WinForgeLog -Component "Headless" -Message "Starting headless WinForge execution (Locale: $($sync.CurrentLocale), DryRun: $([bool]$DryRun), Revert: $([bool]$Revert), RestoreSnapshot: $([bool]$RestoreSnapshot), RestoreUndo: $([bool]$RestoreUndo))..."

    $headlessOk = $true
    if ($RestoreUndo) {
        $latestUndo = if (Get-Command Get-WinForgeLatestUndoState -ErrorAction SilentlyContinue) { Get-WinForgeLatestUndoState } else { "" }
        if (-not $latestUndo) {
            Write-WinForgeLog -Level "ERROR" -Component "Undo" -Message "No saved undo_state_*.json file found."
            $headlessOk = $false
        } else {
            $ru = Restore-WinForgeUndoState -UndoStatePath $latestUndo -DryRun:$DryRun
            if ($ru -and $ru.Failed -gt 0) { $headlessOk = $false }
        }
    } elseif ($RestoreSnapshot) {
        $sr = Restore-WinForgeTweakSnapshot
        if ($sr -and $sr.Failed -gt 0) { $headlessOk = $false }
    }
    if ($Maintenance) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Maintenance] Invoke-WinForgeMaintenanceTask -TaskKind $Maintenance"
        } elseif (-not (Invoke-WinForgeMaintenanceTask -TaskKind $Maintenance)) {
            $headlessOk = $false
        }
    }
    if ($PowerPlan -and -not $Config) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [PowerPlan] powercfg /setactive $PowerPlan"
        } elseif (-not (Set-WinForgePowerPlan -PlanGuidOrAlias $PowerPlan)) {
            $headlessOk = $false
        }
    }
    if ($ComputerName -and -not $Config) {
        $cnOut = Set-WinForgeComputerName -NewName $ComputerName -DryRun:$DryRun
        if (-not $cnOut.Success) { $headlessOk = $false }
    }
    if (($Headless -or $DryRun -or $Revert) -and -not $Config -and -not $RestoreSnapshot -and -not $RestoreUndo -and -not $Maintenance -and -not $PowerPlan -and -not $ComputerName) {
        $defObj = Get-WinForgeDefaults
        if (-not $defObj) {
            Write-WinForgeLog -Level "ERROR" -Component "Headless" -Message "Default configuration (config/defaults.json) not loaded."
            $headlessOk = $false
        } else {
            if (-not (Invoke-WinForgeHeadlessPlan -Apps @() -Tweaks ([string[]]$defObj.Tweaks) -DebloatSafe ([bool]$defObj.DebloatDefaultSafe) -ServiceModes $defObj.ServiceModes -WingetScope $WingetScope -ComputerName $ComputerName -DryRun:$DryRun -Revert:$Revert -SkipRestorePoint:$SkipRestorePoint)) {
                $headlessOk = $false
            }
        }
    }

    if ($Config) {
        try {
            if ($Config -match '^-' -and -not (Test-Path -LiteralPath $Config)) {
                throw "Missing file path value for -Config (received '$Config')."
            }
            if (-not (Test-Path -LiteralPath $Config)) {
                throw "Configuration file not found: $Config"
            }
            $cfgObj = [System.IO.File]::ReadAllText($Config, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            if (-not $cfgObj) { throw "Configuration file is empty: $Config" }
            if (-not $Locale -and $cfgObj.PSObject.Properties["Locale"] -and $cfgObj.Locale) {
                $sync.CurrentLocale = Resolve-WinForgeLocale -RequestedLocale ([string]$cfgObj.Locale)
            }
            $cfgApps   = if ($cfgObj.PSObject.Properties["Apps"] -and $cfgObj.Apps) { @($cfgObj.Apps | ForEach-Object { [string]$_ }) } else { @() }
            $cfgTweaks = if ($cfgObj.PSObject.Properties["Tweaks"] -and $cfgObj.Tweaks) { @($cfgObj.Tweaks | ForEach-Object { Resolve-WinForgeTweakIdAlias ([string]$_) }) } else { @() }
            $cfgDeb    = if ($cfgObj.PSObject.Properties["Debloat"] -and $cfgObj.Debloat) { @($cfgObj.Debloat | ForEach-Object { [string]$_ }) } else { @() }
            $cfgDns    = if ($cfgObj.PSObject.Properties["Dns"] -and $cfgObj.Dns) { [string]$cfgObj.Dns } else { "__KEEP__" }
            $cfgOd     = [bool]($cfgObj.PSObject.Properties["OneDrive"] -and $cfgObj.OneDrive)
            $cfgEdge   = [bool]($cfgObj.PSObject.Properties["RemoveEdge"] -and $cfgObj.RemoveEdge)
            $cfgDef    = [bool]($cfgObj.PSObject.Properties["DisableDefender"] -and $cfgObj.DisableDefender)
            $cfgXbox   = [bool]($cfgObj.PSObject.Properties["RemoveXbox"] -and $cfgObj.RemoveXbox)
            $cfgCache  = [bool]($cfgObj.PSObject.Properties["CleanCache"] -and $cfgObj.CleanCache)
            $cfgDisSt  = [bool]($cfgObj.PSObject.Properties["DisableNewStartup"] -and $cfgObj.DisableNewStartup)
            $cfgClnSh  = [bool]($cfgObj.PSObject.Properties["CleanNewShortcuts"] -and $cfgObj.CleanNewShortcuts)
            $cfgComp   = if ($ComputerName) { $ComputerName } elseif ($cfgObj.PSObject.Properties["ComputerName"] -and $cfgObj.ComputerName) { [string]$cfgObj.ComputerName } else { "" }
            $cfgGpuP   = [bool]($cfgObj.PSObject.Properties["GpuPrimaryTool"] -and $cfgObj.GpuPrimaryTool)
            $cfgGpuDdu = [bool]($cfgObj.PSObject.Properties["GpuDdu"] -and $cfgObj.GpuDdu)
            $cfgRtIds  = if ($cfgObj.PSObject.Properties["RuntimeIds"] -and $cfgObj.RuntimeIds) { @($cfgObj.RuntimeIds | ForEach-Object { [string]$_ }) } else { @() }
            $cfgCust   = if ($cfgObj.PSObject.Properties["CustomApps"] -and $cfgObj.CustomApps) { @($cfgObj.CustomApps) } else { @() }
            $cfgScope  = if ($WingetScope) { $WingetScope } elseif ($cfgObj.PSObject.Properties["WingetScope"] -and $cfgObj.WingetScope) { [string]$cfgObj.WingetScope } else { "" }
            $cfgUpPol  = if ($cfgObj.PSObject.Properties["UpdatePolicy"] -and $cfgObj.UpdatePolicy) { [string]$cfgObj.UpdatePolicy } else { "Keep" }
            $cfgPwr    = if ($PowerPlan) { $PowerPlan } elseif ($cfgObj.PSObject.Properties["PowerPlanGuid"] -and $cfgObj.PowerPlanGuid) { [string]$cfgObj.PowerPlanGuid } else { "" }
            $cfgHiber  = if ($cfgObj.PSObject.Properties["Hibernation"] -and $null -ne $cfgObj.Hibernation) { [bool]$cfgObj.Hibernation } else { $null }
            $cfgHosts  = if ($cfgObj.PSObject.Properties["HostsGuard"] -and $null -ne $cfgObj.HostsGuard) { [bool]$cfgObj.HostsGuard } else { $null }
            $cfgSmartM = [bool]($cfgObj.PSObject.Properties["SmartMaintenance"] -and $cfgObj.SmartMaintenance)
            $cfgSvcs   = @{}
            if ($cfgObj.PSObject.Properties["ServiceModes"] -and $cfgObj.ServiceModes) {
                foreach ($sp in $cfgObj.ServiceModes.PSObject.Properties) {
                    if ($sp.Value -in @("Automatic", "Manual", "Disabled")) { $cfgSvcs[$sp.Name] = [string]$sp.Value }
                }
            }
            if (-not (Invoke-WinForgeHeadlessPlan -Apps $cfgApps -CustomApps $cfgCust -RuntimeIds $cfgRtIds -Tweaks $cfgTweaks -DebloatIds $cfgDeb -OneDrive $cfgOd -RemoveEdge $cfgEdge -DisableDefender $cfgDef -RemoveXbox $cfgXbox -CleanCache $cfgCache -DisableNewStartup $cfgDisSt -CleanNewShortcuts $cfgClnSh -ComputerName $cfgComp -GpuPrimaryTool $cfgGpuP -GpuDdu $cfgGpuDdu -WingetScope $cfgScope -UpdatePolicy $cfgUpPol -PowerPlanGuid $cfgPwr -Hibernation $cfgHiber -HostsGuard $cfgHosts -SmartMaintenance $cfgSmartM -ServiceModes $cfgSvcs -Dns $cfgDns -DryRun:$DryRun -Revert:$Revert -SkipRestorePoint:$SkipRestorePoint)) {
                $headlessOk = $false
            }
        } catch {
            Write-WinForgeLog -Level "ERROR" -Component "Headless" -Message "Failed to load configuration '$Config': $($_.Exception.Message)"
            $headlessOk = $false
        }
    }
    if (-not $headlessOk) {
        Write-WinForgeLog -Level "ERROR" -Component "Headless" -Message "Headless run finished with one or more errors."
        if (Get-Command Remove-WinForgeSelfRuntime -ErrorAction SilentlyContinue) { Remove-WinForgeSelfRuntime }
        $global:LASTEXITCODE = 1
        if ($env:WINFORGE_HEADLESS_CHILD -eq "1" -or $script:WinForgeIsFileProcess) { exit 1 }
        return 1
    }
    Write-WinForgeLog -Level "OK" -Component "Headless" -Message "Headless run completed."
    if (Get-Command Remove-WinForgeSelfRuntime -ErrorAction SilentlyContinue) { Remove-WinForgeSelfRuntime }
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
        } catch { <# Fallback message box optional when UI session failed #> $null = $_ }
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
try { $sync.UIRunspace.Close() } catch { <# Best-effort runspace close #> $null = $_ }
$sync.UIRunspace.Dispose()
$sync.Remove("UIRunspace")

Close-WinForgeRunspacePool
if (Get-Command Remove-WinForgeSelfRuntime -ErrorAction SilentlyContinue) { Remove-WinForgeSelfRuntime }
[System.GC]::Collect()

if ($uiFailed) {
    try {
        if (-not [Console]::IsInputRedirected) {
            Write-Host "`nPress Enter to close..." -ForegroundColor Yellow
            $null = Read-Host
        }
    } catch { <# Ignore console prompt errors in headless/redirected hosts #> $null = $_ }
    $global:LASTEXITCODE = 1
    if ($script:WinForgeIsFileProcess) { exit 1 }
    return 1
}
