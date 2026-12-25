# === WinForge Deep Leftover Cleanup & Full Undo State ===

function Remove-WinForgeLeftoverPath {
    <# Safely removes a leftover file or directory (never touches user profile root or synced OneDrive docs). #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$DryRun,
        [ref]$RemovedCount
    )
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    if (-not (Test-Path -LiteralPath $Path)) { return $false }

    # Hard safety guard: never delete user OneDrive synced documents or Windows/Program Files roots
    $norm = $Path.TrimEnd('\')
    $guardRoots = @($env:USERPROFILE, $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA, $env:APPDATA, $env:ProgramData)
    if ($env:OneDrive) { $guardRoots += $env:OneDrive }
    if ($env:OneDriveConsumer) { $guardRoots += $env:OneDriveConsumer }
    if ($env:OneDriveCommercial) { $guardRoots += $env:OneDriveCommercial }
    if ($env:USERPROFILE) { $guardRoots += (Join-Path $env:USERPROFILE "OneDrive") }
    foreach ($g in $guardRoots) {
        if ($g -and $norm.Equals($g.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) {
            Write-WinForgeLog -Level "WARN" -Component "Cleanup" -Message "Skipped protected path '$norm'."
            return $false
        }
    }

    if ($DryRun) {
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [LeftoverCleanup] Remove path: $norm"
        if ($RemovedCount) { $RemovedCount.Value++ }
        return $true
    }
    try {
        Remove-Item -LiteralPath $norm -Recurse -Force -ErrorAction Stop
        if ($RemovedCount) { $RemovedCount.Value++ }
        return $true
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Cleanup" -Message "Could not remove leftover '$norm' (may be in use): $($_.Exception.Message)"
        return $false
    }
}

function Disable-WinForgeScheduledTaskByPattern {
    <# Disables scheduled tasks matching name/path patterns (safe and reversible via Enable-ScheduledTask). #>
    param(
        [Parameter(Mandatory = $true)][string[]]$Patterns,
        [switch]$DryRun,
        [ref]$DisabledCount
    )
    if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { return }
    try {
        $allTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
        foreach ($t in $allTasks) {
            if (-not $t -or -not $t.TaskName) { continue }
            $full = "$($t.TaskPath)$($t.TaskName)"
            $matched = $false
            foreach ($pat in $Patterns) {
                if ($full -like $pat -or $t.TaskName -like $pat) { $matched = $true; break }
            }
            if (-not $matched) { continue }
            if ($t.State -eq "Disabled") { continue }
            if ($DryRun) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [LeftoverCleanup] Disable task: $full"
                if ($DisabledCount) { $DisabledCount.Value++ }
                continue
            }
            try {
                Disable-ScheduledTask -InputObject $t -ErrorAction Stop | Out-Null
                if ($DisabledCount) { $DisabledCount.Value++ }
            } catch {
                Write-WinForgeLog -Level "WARN" -Component "Cleanup" -Message "Could not disable scheduled task '$full': $($_.Exception.Message)"
            }
        }
    } catch { <# ScheduledTasks module unavailable or denied #> $null = $_ }
}

function Remove-WinForgeRunValueMatches {
    <# Removes matching startup Run values across HKCU/HKLM/WOW6432Node keys. #>
    param(
        [Parameter(Mandatory = $true)][string[]]$Patterns,
        [switch]$IncludeMachine,
        [switch]$DryRun,
        [ref]$CleanedCount
    )
    $keys = @("HKCU:\Software\Microsoft\Windows\CurrentVersion\Run", "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce")
    if ($IncludeMachine) {
        $keys += @(
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run",
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce",
            "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"
        )
    }
    foreach ($k in $keys) {
        if (-not (Test-Path -LiteralPath $k)) { continue }
        try {
            $props = Get-ItemProperty -LiteralPath $k -ErrorAction SilentlyContinue
            if (-not $props) { continue }
            foreach ($p in $props.PSObject.Properties) {
                if ($p.Name -in @("PSPath", "PSParentPath", "PSChildName", "PSDrive", "PSProvider")) { continue }
                $valStr = [string]$p.Value
                $hit = $false
                foreach ($pat in $Patterns) {
                    if ($p.Name -like $pat -or $valStr -like $pat) { $hit = $true; break }
                }
                if (-not $hit) { continue }
                if ($DryRun) {
                    Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [LeftoverCleanup] Remove Run entry: $k\$($p.Name)"
                    if ($CleanedCount) { $CleanedCount.Value++ }
                    continue
                }
                try {
                    Remove-ItemProperty -LiteralPath $k -Name $p.Name -Force -ErrorAction Stop
                    if ($CleanedCount) { $CleanedCount.Value++ }
                } catch {
                    Write-WinForgeLog -Level "WARN" -Component "Cleanup" -Message "Could not remove Run entry '$k\$($p.Name)': $($_.Exception.Message)"
                }
            }
        } catch { <# Skip inaccessible Run key #> $null = $_ }
    }
}

function Remove-WinForgeMatchingShortcuts {
    <# Removes Start Menu and Desktop .lnk shortcuts whose filename matches any pattern. #>
    param(
        [Parameter(Mandatory = $true)][string[]]$NamePatterns,
        [switch]$DryRun,
        [ref]$RemovedCount
    )
    $dirs = @()
    if ($env:PUBLIC) { $dirs += (Join-Path $env:PUBLIC "Desktop") }
    $userDesk = [Environment]::GetFolderPath("Desktop")
    if ($userDesk) { $dirs += $userDesk }
    if ($env:ProgramData) { $dirs += (Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs") }
    if ($env:APPDATA) { $dirs += (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs") }

    foreach ($d in ($dirs | Select-Object -Unique)) {
        if (-not $d -or -not (Test-Path -LiteralPath $d)) { continue }
        try {
            $links = @(Get-ChildItem -LiteralPath $d -Filter "*.lnk" -Recurse -File -ErrorAction SilentlyContinue)
            foreach ($lnk in $links) {
                $matched = $false
                foreach ($pat in $NamePatterns) {
                    if ($lnk.BaseName -like $pat) { $matched = $true; break }
                }
                if (-not $matched) { continue }
                $null = Remove-WinForgeLeftoverPath -Path $lnk.FullName -DryRun:$DryRun -RemovedCount $RemovedCount
            }
        } catch { <# Skip unreadable shortcut directory #> $null = $_ }
    }
}

function Invoke-WinForgeDeepLeftoverCleanup {
    <# Automatic background leftover cleaner for removed Appx packages and optional Windows components.
       Preserves WebView2 runtime and personal OneDrive synced files (%USERPROFILE%\OneDrive). #>
    param(
        [string[]]$RemovedAppxIds = @(),
        [switch]$OneDrive,
        [switch]$Edge,
        [switch]$Defender,
        [switch]$Xbox,
        [switch]$DryRun
    )

    $foldersRemoved = 0
    $shortcutsRemoved = 0
    $tasksDisabled = 0
    $regCleaned = 0
    $servicesDisabled = 0
    $isAdmin = Test-WinForgeAdmin

    # 1. Orphaned Appx package data folders (%LOCALAPPDATA%\Packages\<PackageId>_*)
    if ($RemovedAppxIds -and $RemovedAppxIds.Count -gt 0 -and $env:LOCALAPPDATA) {
        $pkgRoot = Join-Path $env:LOCALAPPDATA "Packages"
        if (Test-Path -LiteralPath $pkgRoot) {
            try {
                $pkgDirs = @(Get-ChildItem -LiteralPath $pkgRoot -Directory -ErrorAction SilentlyContinue)
                foreach ($rawId in ($RemovedAppxIds | Select-Object -Unique)) {
                    $cleanId = [string]$rawId
                    if ([string]::IsNullOrWhiteSpace($cleanId) -or $cleanId.Length -lt 6 -or $cleanId -match '[*?\\/:]') { continue }
                    $prefix = "$cleanId" + "_"
                    foreach ($pd in $pkgDirs) {
                        if ($pd.Name.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -or $pd.Name.Equals($cleanId, [StringComparison]::OrdinalIgnoreCase)) {
                            $null = Remove-WinForgeLeftoverPath -Path $pd.FullName -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
                        }
                    }
                }
            } catch { <# Skip inaccessible Packages directory #> $null = $_ }
        }
    }

    # 2. OneDrive deep leftovers (keeps user synced files in %USERPROFILE%\OneDrive completely intact)
    if ($OneDrive) {
        Disable-WinForgeScheduledTaskByPattern -Patterns @("*OneDrive*") -DryRun:$DryRun -DisabledCount ([ref]$tasksDisabled)
        Remove-WinForgeRunValueMatches -Patterns @("*OneDrive*") -IncludeMachine:$isAdmin -DryRun:$DryRun -CleanedCount ([ref]$regCleaned)
        Remove-WinForgeMatchingShortcuts -NamePatterns @("OneDrive", "Microsoft OneDrive") -DryRun:$DryRun -RemovedCount ([ref]$shortcutsRemoved)
        $odPaths = @()
        if ($env:LOCALAPPDATA) { $odPaths += (Join-Path $env:LOCALAPPDATA "Microsoft\OneDrive") }
        if ($isAdmin) {
            if ($env:ProgramData) { $odPaths += (Join-Path $env:ProgramData "Microsoft OneDrive") }
            if ($env:ProgramFiles) { $odPaths += (Join-Path $env:ProgramFiles "Microsoft OneDrive") }
            if (${env:ProgramFiles(x86)}) { $odPaths += (Join-Path ${env:ProgramFiles(x86)} "Microsoft OneDrive") }
        }
        foreach ($op in $odPaths) {
            $null = Remove-WinForgeLeftoverPath -Path $op -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
        }
        if (-not $DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "Cleanup" -Message "OneDrive leftovers cleaned (personal synced files in user profile were preserved)."
        }
    }

    # 3. Microsoft Edge deep leftovers (STRICTLY preserves EdgeWebView / EdgeCore for WebView2 apps)
    if ($Edge) {
        Disable-WinForgeScheduledTaskByPattern -Patterns @("*MicrosoftEdgeUpdate*") -DryRun:$DryRun -DisabledCount ([ref]$tasksDisabled)
        Remove-WinForgeRunValueMatches -Patterns @("*MicrosoftEdgeAutoLaunch*", "*msedge*") -IncludeMachine:$isAdmin -DryRun:$DryRun -CleanedCount ([ref]$regCleaned)
        Remove-WinForgeMatchingShortcuts -NamePatterns @("Microsoft Edge") -DryRun:$DryRun -RemovedCount ([ref]$shortcutsRemoved)
        if ($isAdmin) {
            foreach ($eSvc in @("edgeupdate", "edgeupdatem", "MicrosoftEdgeElevationService")) {
                if ($DryRun) {
                    Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [LeftoverCleanup] Disable service: $eSvc"
                    $servicesDisabled++
                } elseif (Get-Command Set-WinForgeServiceStartMode -ErrorAction SilentlyContinue) {
                    if (Set-WinForgeServiceStartMode -ServiceName $eSvc -StartMode "Disabled" -IgnoreMissing) { $servicesDisabled++ }
                }
            }
        }
        $edgePaths = @()
        if ($env:LOCALAPPDATA) { $edgePaths += (Join-Path $env:LOCALAPPDATA "Microsoft\Edge") }
        if ($isAdmin) {
            if (${env:ProgramFiles(x86)}) { $edgePaths += (Join-Path ${env:ProgramFiles(x86)} "Microsoft\Edge\Application") }
            if ($env:ProgramFiles) { $edgePaths += (Join-Path $env:ProgramFiles "Microsoft\Edge\Application") }
            if (${env:ProgramFiles(x86)}) { $edgePaths += (Join-Path ${env:ProgramFiles(x86)} "Microsoft\EdgeUpdate") }
        }
        foreach ($ep in $edgePaths) {
            $null = Remove-WinForgeLeftoverPath -Path $ep -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
        }
    }

    # 4. Windows Defender & SmartScreen leftovers (keeps binaries intact so undo/restore remains possible)
    if ($Defender) {
        Disable-WinForgeScheduledTaskByPattern -Patterns @("*Windows Defender*") -DryRun:$DryRun -DisabledCount ([ref]$tasksDisabled)
        Remove-WinForgeRunValueMatches -Patterns @("SecurityHealth", "*SecurityHealthSystray*") -IncludeMachine:$isAdmin -DryRun:$DryRun -CleanedCount ([ref]$regCleaned)
        if ($isAdmin -and $env:ProgramData) {
            foreach ($dp in @(
                (Join-Path $env:ProgramData "Microsoft\Windows Defender\Scans\History\Service"),
                (Join-Path $env:ProgramData "Microsoft\Windows Defender\Support")
            )) {
                if (Test-Path -LiteralPath $dp) {
                    if ($DryRun) {
                        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [LeftoverCleanup] Clear Defender cache dir: $dp"
                        $foldersRemoved++
                    } else {
                        $null = Clear-WinForgeDirectoryContents -Path $dp
                        $foldersRemoved++
                    }
                }
            }
        }
    }

    # 5. Xbox & Game Bar deep leftovers
    if ($Xbox) {
        Disable-WinForgeScheduledTaskByPattern -Patterns @("*XblGameSaveTask*", "*Xbox*") -DryRun:$DryRun -DisabledCount ([ref]$tasksDisabled)
        Remove-WinForgeMatchingShortcuts -NamePatterns @("Xbox", "Xbox Console Companion", "Xbox Game Bar") -DryRun:$DryRun -RemovedCount ([ref]$shortcutsRemoved)
        if ($isAdmin) {
            foreach ($xSvc in @("XblAuthManager", "XblGameSave", "XboxNetApiSvc", "XboxGipSvc")) {
                if ($DryRun) {
                    Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [LeftoverCleanup] Disable service: $xSvc"
                    $servicesDisabled++
                } elseif (Get-Command Set-WinForgeServiceStartMode -ErrorAction SilentlyContinue) {
                    if (Set-WinForgeServiceStartMode -ServiceName $xSvc -StartMode "Disabled" -IgnoreMissing) { $servicesDisabled++ }
                }
            }
        }
        if ($env:LOCALAPPDATA) {
            $pkgRoot = Join-Path $env:LOCALAPPDATA "Packages"
            if (Test-Path -LiteralPath $pkgRoot) {
                try {
                    foreach ($xd in @(Get-ChildItem -LiteralPath $pkgRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "Microsoft.Xbox*" -or $_.Name -like "Microsoft.GamingApp*" })) {
                        $null = Remove-WinForgeLeftoverPath -Path $xd.FullName -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
                    }
                } catch { <# Skip inaccessible Xbox Packages directory #> $null = $_ }
            }
        }
    }

    $total = $foldersRemoved + $shortcutsRemoved + $tasksDisabled + $regCleaned + $servicesDisabled
    if ($total -gt 0 -and -not $DryRun) {
        Write-WinForgeLog -Level "OK" -Component "Cleanup" -Message "Automatic leftover cleanup done (folders: $foldersRemoved, shortcuts: $shortcutsRemoved, tasks: $tasksDisabled, startup entries: $regCleaned, services: $servicesDisabled)."
    }

    return [PSCustomObject]@{
        FoldersRemoved   = $foldersRemoved
        ShortcutsRemoved = $shortcutsRemoved
        TasksDisabled    = $tasksDisabled
        RegCleaned       = $regCleaned
        ServicesDisabled = $servicesDisabled
        TotalActions     = $total
    }
}

function New-WinForgeUndoState {
    <# Captures a comprehensive pre-apply undo state file covering Registry snapshot, Hosts, DNS, Power Plan, Services, Hibernation & Optional Components. #>
    param(
        [string]$RegistrySnapshotPath = "",
        [object[]]$QueuedServices = @(),
        [bool]$HostsGuardPlanned = $false,
        [bool]$DnsChangePlanned = $false,
        [bool]$PowerPlanPlanned = $false,
        [bool]$HibernationPlanned = $false,
        [bool]$RemoveOneDrive = $false,
        [bool]$RemoveEdge = $false,
        [bool]$DisableDefender = $false,
        [bool]$RemoveXbox = $false,
        [string[]]$RemovedAppxIds = @()
    )

    try {
        $dir = Get-WinForgeTweakSnapshotDir
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
        }

        # Capture current active power plan GUID
        $prevPowerGuid = ""
        if ($PowerPlanPlanned -and (Get-Command Get-WinForgeActivePowerPlan -ErrorAction SilentlyContinue)) {
            $ap = Get-WinForgeActivePowerPlan
            if ($ap -and $ap.Guid) { $prevPowerGuid = [string]$ap.Guid }
        }

        # Capture current service start modes before modifying them
        $prevServices = @()
        $svcNamesToSnap = New-Object System.Collections.Generic.HashSet[string]([StringComparer]::OrdinalIgnoreCase)
        foreach ($qs in @($QueuedServices)) {
            if ($qs -and $qs.Name) { $null = $svcNamesToSnap.Add([string]$qs.Name) }
        }
        if ($RemoveXbox) {
            foreach ($xs in @("XblAuthManager", "XblGameSave", "XboxNetApiSvc", "XboxGipSvc")) { $null = $svcNamesToSnap.Add($xs) }
        }
        if ($RemoveEdge) {
            foreach ($es in @("edgeupdate", "edgeupdatem", "MicrosoftEdgeElevationService")) { $null = $svcNamesToSnap.Add($es) }
        }
        foreach ($sn in $svcNamesToSnap) {
            try {
                $svc = Get-Service -Name $sn -ErrorAction SilentlyContinue
                if ($svc) {
                    $mode = switch ([string]$svc.StartType) {
                        "Automatic" { "Automatic" }
                        "Manual"    { "Manual" }
                        "Disabled"  { "Disabled" }
                        default     { "Manual" }
                    }
                    $prevServices += [PSCustomObject]@{ Name = $sn; StartMode = $mode }
                }
            } catch { <# Skip inaccessible service during snapshot #> $null = $_ }
        }

        # Capture per-adapter DNS config before changing DNS
        $prevDns = @()
        if ($DnsChangePlanned -and (Get-Command Get-WinForgeTargetDnsAdapters -ErrorAction SilentlyContinue) -and (Get-Command Get-DnsClientServerAddress -ErrorAction SilentlyContinue)) {
            try {
                foreach ($ad in @(Get-WinForgeTargetDnsAdapters)) {
                    $v4 = Get-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
                    $v6 = Get-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv6 -ErrorAction SilentlyContinue
                    $v4Addrs = if ($v4 -and $v4.ServerAddresses) { @($v4.ServerAddresses) } else { @() }
                    $v6Addrs = if ($v6 -and $v6.ServerAddresses) { @($v6.ServerAddresses) } else { @() }
                    $prevDns += [PSCustomObject]@{
                        InterfaceAlias = [string]$ad.Name
                        IPv4           = $v4Addrs
                        IPv6           = $v6Addrs
                        IsDhcp         = ($v4Addrs.Count -eq 0 -and $v6Addrs.Count -eq 0)
                    }
                }
            } catch { <# Fall back to DHCP reset on undo if DNS query fails #> $null = $_ }
        }

        $prevHib = $null
        if ($HibernationPlanned -and (Get-Command Test-WinForgeHibernationEnabled -ErrorAction SilentlyContinue)) {
            try { $prevHib = [bool](Test-WinForgeHibernationEnabled) } catch { <# Unknown hibernation state #> $null = $_ }
        }

        $stateObj = [PSCustomObject]@{
            CreatedAt             = [DateTime]::Now.ToString("yyyy-MM-dd HH:mm:ss")
            RegistrySnapshotPath  = $RegistrySnapshotPath
            HostsGuardApplied     = $HostsGuardPlanned
            DnsChangePlanned      = $DnsChangePlanned
            PreviousDns           = @($prevDns)
            PreviousPowerPlanGuid = $prevPowerGuid
            PreviousServices      = @($prevServices)
            PreviousHibernation   = $prevHib
            RemovedOptional       = [PSCustomObject]@{
                OneDrive = $RemoveOneDrive
                Edge     = $RemoveEdge
                Defender = $DisableDefender
                Xbox     = $RemoveXbox
            }
            RemovedAppxIds        = @($RemovedAppxIds)
        }

        $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
        $outPath = Join-Path $dir "undo_state_$stamp.json"
        $idx = 1
        while (Test-Path -LiteralPath $outPath) {
            $outPath = Join-Path $dir "undo_state_${stamp}_${idx}.json"
            $idx++
        }
        $json = $stateObj | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($outPath, $json, [System.Text.Encoding]::UTF8)
        Write-WinForgeLog -Level "OK" -Component "Undo" -Message "Saved full undo state -> $outPath"
        return $outPath
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Undo" -Message "Could not save full undo state: $($_.Exception.Message)"
        return ""
    }
}

function Restore-WinForgeUndoState {
    <# Reverts everything captured in an undo_state_*.json file: Registry, HostsGuard, DNS, Power Plan, Services, Hibernation, and optional component policies. #>
    param(
        [Parameter(Mandatory = $true)][string]$UndoStatePath,
        [switch]$DryRun
    )

    $regRestored = 0; $regFailed = 0; $hostsOk = $false; $dnsOk = $false; $powerOk = $false; $svcRestored = 0; $optRestored = 0; $failed = 0
    $manualNotes = @()

    if (-not (Test-Path -LiteralPath $UndoStatePath)) {
        Write-WinForgeLog -Level "ERROR" -Component "Undo" -Message "Undo state file not found: $UndoStatePath"
        return [PSCustomObject]@{ RegistryRestored = 0; RegistryFailed = 0; HostsRestored = $false; DnsRestored = $false; PowerRestored = $false; ServicesRestored = 0; OptionalRestored = 0; ManualNotes = @(); Failed = 1 }
    }

    try {
        $state = [System.IO.File]::ReadAllText($UndoStatePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Undo" -Message "Failed to parse undo state: $($_.Exception.Message)"
        return [PSCustomObject]@{ RegistryRestored = 0; RegistryFailed = 0; HostsRestored = $false; DnsRestored = $false; PowerRestored = $false; ServicesRestored = 0; OptionalRestored = 0; ManualNotes = @(); Failed = 1 }
    }

    # 1. Registry snapshot
    if ($state.RegistrySnapshotPath -and (Test-Path -LiteralPath $state.RegistrySnapshotPath)) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Restore registry snapshot: $($state.RegistrySnapshotPath)"
            $regRestored = 1
        } elseif (Get-Command Restore-WinForgeTweakSnapshot -ErrorAction SilentlyContinue) {
            $rRes = Restore-WinForgeTweakSnapshot -SnapshotPath ([string]$state.RegistrySnapshotPath)
            if ($rRes) {
                $regRestored = [int]$rRes.Restored
                $regFailed = [int]$rRes.Failed
                $failed += $regFailed
            }
        }
    }

    # 2. HostsGuard fenced entries
    if ($state.HostsGuardApplied) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Remove WinForge block from Windows hosts"
            $hostsOk = $true
        } elseif (Get-Command Invoke-WinForgeHostsTelemetryGuard -ErrorAction SilentlyContinue) {
            if (Invoke-WinForgeHostsTelemetryGuard -Enable $false) { $hostsOk = $true } else { $failed++ }
        }
    }

    # 3. DNS per adapter (or reset to DHCP)
    if ($state.DnsChangePlanned) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Restore previous DNS configuration"
            $dnsOk = $true
        } elseif (Test-WinForgeAdmin -and (Get-Command Set-DnsClientServerAddress -ErrorAction SilentlyContinue)) {
            $prevList = @($state.PreviousDns)
            if ($prevList.Count -gt 0) {
                $anyDnsErr = $false
                foreach ($ad in $prevList) {
                    try {
                        if ($ad.IsDhcp -or (@($ad.IPv4).Count -eq 0 -and @($ad.IPv6).Count -eq 0)) {
                            Set-DnsClientServerAddress -InterfaceAlias ([string]$ad.InterfaceAlias) -ResetServerAddresses -ErrorAction Stop
                        } else {
                            $combined = @($ad.IPv4) + @($ad.IPv6)
                            Set-DnsClientServerAddress -InterfaceAlias ([string]$ad.InterfaceAlias) -ServerAddresses $combined -ErrorAction Stop
                        }
                    } catch {
                        $anyDnsErr = $true
                        Write-WinForgeLog -Level "WARN" -Component "Undo" -Message "Failed to restore DNS on '$($ad.InterfaceAlias)': $($_.Exception.Message)"
                    }
                }
                Clear-DnsClientCache -ErrorAction SilentlyContinue
                $dnsOk = (-not $anyDnsErr)
                if ($anyDnsErr) { $failed++ }
            } elseif (Get-Command Invoke-WinForgePhysicalAdaptersDns -ErrorAction SilentlyContinue) {
                if (Invoke-WinForgePhysicalAdaptersDns -Reset) { $dnsOk = $true } else { $failed++ }
            }
        } else {
            $manualNotes += "DNS"
        }
    }

    # 4. Power Plan
    if ($state.PreviousPowerPlanGuid) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Restore power plan: $($state.PreviousPowerPlanGuid)"
            $powerOk = $true
        } elseif (Get-Command Set-WinForgePowerPlan -ErrorAction SilentlyContinue) {
            if (Set-WinForgePowerPlan -PlanGuidOrAlias ([string]$state.PreviousPowerPlanGuid)) { $powerOk = $true } else { $failed++ }
        }
    }

    # 5. Services
    foreach ($ps in @($state.PreviousServices)) {
        if (-not $ps -or -not $ps.Name -or -not $ps.StartMode) { continue }
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Restore service $($ps.Name) -> $($ps.StartMode)"
            $svcRestored++
        } elseif (Get-Command Set-WinForgeServiceStartMode -ErrorAction SilentlyContinue) {
            if (Set-WinForgeServiceStartMode -ServiceName ([string]$ps.Name) -StartMode ([string]$ps.StartMode) -IgnoreMissing) { $svcRestored++ } else { $failed++ }
        }
    }

    # 6. Hibernation
    if ($null -ne $state.PreviousHibernation) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Restore hibernation -> $([bool]$state.PreviousHibernation)"
        } elseif (Get-Command Set-WinForgeHibernationEnabled -ErrorAction SilentlyContinue) {
            $null = Set-WinForgeHibernationEnabled -Enabled ([bool]$state.PreviousHibernation)
        }
    }

    # 7. Optional Windows Component policy reversals + honest reinstall notes
    $opt = $state.RemovedOptional
    if ($opt) {
        if ($opt.OneDrive) {
            if ($DryRun) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Re-enable OneDrive policy & Explorer nav pane"
            } elseif (Test-WinForgeAdmin) {
                Remove-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive" -Name "DisableFileSyncNGSC" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKCU:\Software\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}" -Name "System.IsPinnedToNameSpaceTree" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKCU:\Software\Classes\WOW6432Node\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}" -Name "System.IsPinnedToNameSpaceTree" -Force -ErrorAction SilentlyContinue
                $optRestored++
            }
            $manualNotes += "OneDrive (Microsoft Store / OneDriveSetup.exe)"
        }
        if ($opt.Edge) {
            if ($DryRun) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Remove EdgeUpdate block policy"
            } elseif (Test-WinForgeAdmin) {
                Remove-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\EdgeUpdate" -Name "DoNotUpdateToEdgeWithChromium" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate" -Name "InstallDefault" -Force -ErrorAction SilentlyContinue
                $optRestored++
            }
            $manualNotes += "Microsoft Edge (winget install Microsoft.Edge)"
        }
        if ($opt.Defender) {
            if ($DryRun) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Re-enable Windows Defender & SmartScreen policies"
            } elseif (Test-WinForgeAdmin) {
                Remove-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender" -Name "DisableAntiSpyware" -Force -ErrorAction SilentlyContinue
                $rtKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection"
                foreach ($dn in @("DisableRealtimeMonitoring", "DisableBehaviorMonitoring", "DisableOnAccessProtection", "DisableScanOnDownload")) {
                    Remove-ItemProperty -LiteralPath $rtKey -Name $dn -Force -ErrorAction SilentlyContinue
                }
                Remove-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet" -Name "SpynetReporting" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet" -Name "SubmitSamplesConsent" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications" -Name "DisableNotifications" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System" -Name "EnableSmartScreen" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System" -Name "ShellSmartScreenLevel" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKCU:\Software\Microsoft\Windows\CurrentVersion\AppHost" -Name "EnableWebContentEvaluation" -Force -ErrorAction SilentlyContinue
                if (Get-Command Set-MpPreference -ErrorAction SilentlyContinue) {
                    try { Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableBlockAtFirstSeen $false -DisableIOAVProtection $false -DisableScriptScanning $false -ErrorAction SilentlyContinue } catch { <# Tamper Protection may manage Defender state #> $null = $_ }
                }
                $optRestored++
            }
            $manualNotes += "Windows Defender (verify Real-Time Protection in Windows Security)"
        }
        if ($opt.Xbox) {
            if ($DryRun) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Re-enable Xbox GameDVR/Game Bar policies"
            } else {
                Remove-ItemProperty -LiteralPath "HKCU:\System\GameConfigStore" -Name "GameDVR_Enabled" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR" -Name "AppCaptureEnabled" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKCU:\Software\Microsoft\Windows\GameDVR" -Name "UseNexusForGameBarEnabled" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKCU:\Software\Microsoft\GameBar" -Name "ShowStartupPanel" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -LiteralPath "HKCU:\Software\Microsoft\GameBar" -Name "UseNexusForGameBarEnabled" -Force -ErrorAction SilentlyContinue
                if (Test-WinForgeAdmin) {
                    Remove-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR" -Name "AllowGameDVR" -Force -ErrorAction SilentlyContinue
                }
                $optRestored++
            }
            $manualNotes += "Xbox apps (Microsoft Store)"
        }
    }

    $appxCnt = @($state.RemovedAppxIds).Count
    if ($appxCnt -gt 0) {
        $manualNotes += "$appxCnt Appx (Microsoft Store)"
    }

    if (-not $DryRun) {
        if (Get-Command Invoke-WinForgeAutoShellRefresh -ErrorAction SilentlyContinue) {
            Invoke-WinForgeAutoShellRefresh
        }
        Write-WinForgeLog -Level "OK" -Component "Undo" -Message "Full undo completed (registry: $regRestored restored / $regFailed failed, hosts: $hostsOk, dns: $dnsOk, power: $powerOk, services: $svcRestored, optional policies: $optRestored)."
    }

    return [PSCustomObject]@{
        RegistryRestored = $regRestored
        RegistryFailed   = $regFailed
        HostsRestored    = $hostsOk
        DnsRestored      = $dnsOk
        PowerRestored    = $powerOk
        ServicesRestored = $svcRestored
        OptionalRestored = $optRestored
        ManualNotes      = @($manualNotes)
        Failed           = $failed
    }
}
