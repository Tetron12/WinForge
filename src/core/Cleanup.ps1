# === WinForge Unified Cleanup Engine & Full Undo State ===
# Single source of truth for ALL leftover, cache, shortcut, temp, orphan, and undo-state operations.

function Get-WinForgeCacheCleanupTargets {
    <# Returns structured safe Windows junk/cache cleanup targets (Temp, WU, Delivery Optimization, WER, CrashDumps, WinGet, D3DSCache, Thumbnails). #>
    param([bool]$IsAdmin = (Test-WinForgeAdmin))

    $targets = @()
    $wfTemp = (Get-WinForgeTempDir).TrimEnd('\')
    if (-not [string]::IsNullOrWhiteSpace($env:TEMP)) {
        $targets += [PSCustomObject]@{ Label = "User Temp"; Path = $env:TEMP; Filter = ""; ExcludePath = $wfTemp; ServiceName = ""; AdminOnly = $false }
    }
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $targets += [PSCustomObject]@{ Label = "WER Report Queue (User)"; Path = (Join-Path $env:LOCALAPPDATA "Microsoft\Windows\WER\ReportQueue"); Filter = ""; ExcludePath = ""; ServiceName = ""; AdminOnly = $false }
        $targets += [PSCustomObject]@{ Label = "WER Report Archive (User)"; Path = (Join-Path $env:LOCALAPPDATA "Microsoft\Windows\WER\ReportArchive"); Filter = ""; ExcludePath = ""; ServiceName = ""; AdminOnly = $false }
        $targets += [PSCustomObject]@{ Label = "User CrashDumps"; Path = (Join-Path $env:LOCALAPPDATA "CrashDumps"); Filter = ""; ExcludePath = ""; ServiceName = ""; AdminOnly = $false }
        $targets += [PSCustomObject]@{ Label = "WinGet Download Cache"; Path = (Join-Path $env:LOCALAPPDATA "Temp\WinGet"); Filter = ""; ExcludePath = ""; ServiceName = ""; AdminOnly = $false }
        $targets += [PSCustomObject]@{ Label = "DirectX Shader Cache"; Path = (Join-Path $env:LOCALAPPDATA "D3DSCache"); Filter = ""; ExcludePath = ""; ServiceName = ""; AdminOnly = $false }
        $targets += [PSCustomObject]@{ Label = "Explorer Thumbnail Cache"; Path = (Join-Path $env:LOCALAPPDATA "Microsoft\Windows\Explorer"); Filter = "thumbcache_*.db"; ExcludePath = ""; ServiceName = ""; AdminOnly = $false }
    }
    if ($IsAdmin) {
        if (-not [string]::IsNullOrWhiteSpace($env:SystemRoot)) {
            $targets += [PSCustomObject]@{ Label = "Windows Temp"; Path = (Join-Path $env:SystemRoot "Temp"); Filter = ""; ExcludePath = ""; ServiceName = ""; AdminOnly = $true }
            $targets += [PSCustomObject]@{ Label = "Windows Update Download Cache"; Path = (Join-Path $env:SystemRoot "SoftwareDistribution\Download"); Filter = ""; ExcludePath = ""; ServiceName = "wuauserv"; AdminOnly = $true }
            $targets += [PSCustomObject]@{ Label = "Delivery Optimization Cache"; Path = (Join-Path $env:SystemRoot "ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache"); Filter = ""; ExcludePath = ""; ServiceName = "DoSvc"; AdminOnly = $true }
            $targets += [PSCustomObject]@{ Label = "Delivery Optimization Legacy Cache"; Path = (Join-Path $env:SystemRoot "SoftwareDistribution\DeliveryOptimization\Cache"); Filter = ""; ExcludePath = ""; ServiceName = "DoSvc"; AdminOnly = $true }
        }
        if (-not [string]::IsNullOrWhiteSpace($env:ProgramData)) {
            $targets += [PSCustomObject]@{ Label = "WER Report Queue (System)"; Path = (Join-Path $env:ProgramData "Microsoft\Windows\WER\ReportQueue"); Filter = ""; ExcludePath = ""; ServiceName = ""; AdminOnly = $true }
            $targets += [PSCustomObject]@{ Label = "WER Report Archive (System)"; Path = (Join-Path $env:ProgramData "Microsoft\Windows\WER\ReportArchive"); Filter = ""; ExcludePath = ""; ServiceName = ""; AdminOnly = $true }
        }
    }
    return $targets
}

function Test-WinForgeSamePath {
    <# Compares two Windows paths case-insensitively, falling back to 8.3 short-path canonicalization when needed (e.g., RUNNER~1 vs runneradmin). #>
    param(
        [string]$PathA,
        [string]$PathB
    )
    if ([string]::IsNullOrWhiteSpace($PathA) -or [string]::IsNullOrWhiteSpace($PathB)) { return $false }
    $normA = $PathA.TrimEnd('\')
    $normB = $PathB.TrimEnd('\')
    if ($normA.Equals($normB, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    $leafA = [System.IO.Path]::GetFileName($normA)
    $leafB = [System.IO.Path]::GetFileName($normB)
    if ($leafA -and $leafB -and ($leafA -ieq $leafB) -and (Test-Path -LiteralPath $normA) -and (Test-Path -LiteralPath $normB)) {
        $fso = $null
        try {
            $fso = New-Object -ComObject Scripting.FileSystemObject
            $sa = if (Test-Path -LiteralPath $normA -PathType Container) { $fso.GetFolder($normA).ShortPath } else { $fso.GetFile($normA).ShortPath }
            $sb = if (Test-Path -LiteralPath $normB -PathType Container) { $fso.GetFolder($normB).ShortPath } else { $fso.GetFile($normB).ShortPath }
            return $sa.Equals($sb, [StringComparison]::OrdinalIgnoreCase)
        } catch {
            $null = $_
        } finally {
            if ($fso) { try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($fso) } catch { $null = $_ } }
        }
    }
    return $false
}

function Clear-WinForgeDirectoryContents {
    <# Safely clears files/subfolders inside a cache folder, skipping locked/in-use items without throwing. #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$Filter = "",
        [string]$ExcludePath = ""
    )
    if ([string]::IsNullOrWhiteSpace($Path) -or (-not (Test-Path -LiteralPath $Path))) { return 0 }
    $cleared = 0
    $items = if (-not [string]::IsNullOrWhiteSpace($Filter)) {
        @(Get-ChildItem -LiteralPath $Path -Filter $Filter -File -Force -ErrorAction SilentlyContinue)
    } else {
        @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue)
    }
    foreach ($item in $items) {
        if (-not $item) { continue }
        if ($ExcludePath -and (Test-WinForgeSamePath -PathA $item.FullName -PathB $ExcludePath)) { continue }
        try {
            Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
            $cleared++
        } catch { <# In-use temp/cache files are expected to fail deletion #> $null = $_ }
    }
    return $cleared
}

function Invoke-WinForgePostCacheCleanup {
    <# Clears stale Temp, Windows Update, Delivery Optimization, WER, CrashDumps, WinGet cache, DirectX D3DSCache, and Explorer thumbnail caches safely. #>
    param([switch]$DryRun)

    $isAdmin = Test-WinForgeAdmin
    $targets = @(Get-WinForgeCacheCleanupTargets -IsAdmin $isAdmin)

    if ($DryRun) {
        foreach ($t in $targets) {
            $scopeNote = if ($t.Filter) { "$($t.Path)\$($t.Filter)" } else { $t.Path }
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [CacheClean] $($t.Label): $scopeNote"
        }
        return $true
    }

    $removed = 0
    $stoppedSvcs = New-Object System.Collections.Generic.List[string]
    try {
        foreach ($t in $targets) {
            if ([string]::IsNullOrWhiteSpace($t.Path) -or (-not (Test-Path -LiteralPath $t.Path))) { continue }
            if ($t.ServiceName -and (-not $stoppedSvcs.Contains($t.ServiceName))) {
                $svc = Get-Service -Name $t.ServiceName -ErrorAction SilentlyContinue
                if ($svc -and $svc.Status -eq "Running") {
                    try {
                        Stop-Service -Name $t.ServiceName -Force -ErrorAction Stop
                        $null = $stoppedSvcs.Add($t.ServiceName)
                    } catch {
                        Write-WinForgeLog -Level "WARN" -Component "Cleanup" -Message "Could not stop service '$($t.ServiceName)' before cache cleanup: $($_.Exception.Message)"
                    }
                }
            }
            $removed += [int](Clear-WinForgeDirectoryContents -Path $t.Path -Filter $t.Filter -ExcludePath $t.ExcludePath)
        }
        Write-WinForgeLog -Level "OK" -Component "Cleanup" -Message "Post-setup cache cleanup finished ($removed items cleared across Temp, WU, DO, WER, CrashDumps, WinGet, D3DSCache, Thumbnails)."
        return $true
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Cleanup" -Message "Partial cache cleanup completed ($removed items cleared)."
        return $true
    } finally {
        foreach ($svcName in $stoppedSvcs) {
            try {
                Start-Service -Name $svcName -ErrorAction Stop
            } catch {
                Write-WinForgeLog -Level "WARN" -Component "Cleanup" -Message "Could not restart service '$svcName' after cache cleanup: $($_.Exception.Message)"
            }
        }
    }
}

function Get-WinForgeDesktopShortcutSnapshot {
    <# Captures existing .lnk and .url shortcut file paths across User and Public Desktop folders. #>
    param([string[]]$DesktopDirs = @())

    $dirs = @($DesktopDirs | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($dirs.Count -eq 0) {
        $uDesk = [Environment]::GetFolderPath("Desktop")
        if (-not [string]::IsNullOrWhiteSpace($uDesk)) { $dirs += $uDesk }
        if (-not [string]::IsNullOrWhiteSpace($env:PUBLIC)) {
            $dirs += (Join-Path $env:PUBLIC "Desktop")
        }
    }

    $paths = New-Object System.Collections.Generic.List[string]
    foreach ($d in ($dirs | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $d)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $d -File -ErrorAction SilentlyContinue)) {
            if ($f -and ($f.Extension -in @(".lnk", ".url"))) {
                $null = $paths.Add($f.FullName)
            }
        }
    }
    return @($paths)
}

function Remove-WinForgeNewDesktopShortcuts {
    <# Removes only newly created .lnk/.url Desktop shortcuts that were not present in BaselinePaths. #>
    param(
        [string[]]$BaselinePaths = @(),
        [switch]$DryRun,
        [string[]]$DesktopDirs = @()
    )

    $baseSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($bp in @($BaselinePaths)) {
        if (-not [string]::IsNullOrWhiteSpace($bp)) { $null = $baseSet.Add($bp.Trim()) }
    }

    $current = @(Get-WinForgeDesktopShortcutSnapshot -DesktopDirs $DesktopDirs)
    $removedPaths = New-Object System.Collections.Generic.List[string]
    foreach ($p in $current) {
        if ($baseSet.Contains($p)) { continue }
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Shortcuts] Would remove new desktop shortcut: $p"
            $null = $removedPaths.Add($p)
        } else {
            try {
                if (Test-Path -LiteralPath $p) {
                    Remove-Item -LiteralPath $p -Force -ErrorAction Stop
                    $null = $removedPaths.Add($p)
                }
            } catch {
                Write-WinForgeLog -Level "WARN" -Component "Cleanup" -Message "Could not remove desktop shortcut '$p': $($_.Exception.Message)"
            }
        }
    }
    if (-not $DryRun -and $removedPaths.Count -gt 0) {
        Write-WinForgeLog -Level "OK" -Component "Cleanup" -Message "Removed $($removedPaths.Count) newly added desktop shortcut(s)."
    }
    return [PSCustomObject]@{
        RemovedCount = $removedPaths.Count
        RemovedPaths = @($removedPaths)
        DryRun       = [bool]$DryRun
    }
}

function Remove-WinForgeLeftoverPath {
    <# Safely removes a leftover file or directory (never touches user profile root, Windows/Program Files roots, or synced OneDrive docs). #>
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
        if ($g -and (Test-WinForgeSamePath -PathA $norm -PathB $g)) {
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

function Remove-WinForgeLeftoverKey {
    <# Safely deletes a leftover uninstall/shell registry key if present. #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$DryRun,
        [ref]$CleanedCount
    )
    if ([string]::IsNullOrWhiteSpace($Path) -or (-not (Test-Path -LiteralPath $Path))) { return $false }
    if ($DryRun) {
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [LeftoverCleanup] Remove registry key: $Path"
        if ($CleanedCount) { $CleanedCount.Value++ }
        return $true
    }
    try {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
        if ($CleanedCount) { $CleanedCount.Value++ }
        return $true
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Cleanup" -Message "Could not remove registry key '$Path': $($_.Exception.Message)"
        return $false
    }
}

function Remove-WinForgeTempPatternMatches {
    <# Cleans leftover temp files/folders matching filename patterns (e.g. OneDrive*, MicrosoftEdge*). #>
    param(
        [Parameter(Mandatory = $true)][string[]]$Patterns,
        [switch]$DryRun,
        [ref]$RemovedCount
    )
    $tempDirs = @()
    if (-not [string]::IsNullOrWhiteSpace($env:TEMP)) { $tempDirs += $env:TEMP }
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) { $tempDirs += (Join-Path $env:LOCALAPPDATA "Temp") }
    foreach ($td in ($tempDirs | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $td)) { continue }
        foreach ($pat in $Patterns) {
            try {
                foreach ($item in @(Get-ChildItem -LiteralPath $td -Filter $pat -Force -ErrorAction SilentlyContinue)) {
                    if ($item) {
                        $null = Remove-WinForgeLeftoverPath -Path $item.FullName -DryRun:$DryRun -RemovedCount $RemovedCount
                    }
                }
            } catch { <# Skip inaccessible temp match #> $null = $_ }
        }
    }
}

function Clear-WinForgeStaleRuntimeFiles {
    <# Removes stale winforge_runtime*.ps1 temp files left by previously crashed runs (never deletes current script). #>
    param(
        [switch]$DryRun,
        [ref]$RemovedCount
    )
    $wfDir = Get-WinForgeTempDir
    if (-not $wfDir -or (-not (Test-Path -LiteralPath $wfDir))) { return }
    $selfPath = if ($script:WinForgeSelfRuntimeFile) { $script:WinForgeSelfRuntimeFile.TrimEnd('\') } else { "" }
    try {
        $cutoff = [DateTime]::UtcNow.AddMinutes(-5)
        foreach ($rf in @(Get-ChildItem -LiteralPath $wfDir -Filter "winforge_runtime*.ps1" -File -ErrorAction SilentlyContinue)) {
            if (-not $rf) { continue }
            if ($selfPath -and (Test-WinForgeSamePath -PathA $rf.FullName -PathB $selfPath)) { continue }
            if ($rf.LastWriteTimeUtc -gt $cutoff) { continue }
            $null = Remove-WinForgeLeftoverPath -Path $rf.FullName -DryRun:$DryRun -RemovedCount $RemovedCount
        }
    } catch { <# Skip stale runtime probe error #> $null = $_ }
}

function Disable-WinForgeScheduledTaskByPattern {
    <# Disables scheduled tasks matching name/path patterns (safe and reversible via Enable-ScheduledTask). #>
    param(
        [Parameter(Mandatory = $true)][string[]]$Patterns,
        [string[]]$ExcludePatterns = @(),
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
            $excluded = $false
            foreach ($ex in $ExcludePatterns) {
                if ($full -like $ex -or $t.TaskName -like $ex) { $excluded = $true; break }
            }
            if ($excluded) { continue }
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
    <# Removes Start Menu, Desktop, and Taskbar pinned .lnk shortcuts whose filename matches any pattern. #>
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
    if ($env:APPDATA) {
        $dirs += (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs")
        $dirs += (Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar")
    }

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

function Remove-WinForgeBrokenShortcuts {
    <# Removes dead .lnk shortcuts pointing to deleted local executables (skips shell, URI, System32, and WindowsApps targets). #>
    param(
        [switch]$DryRun,
        [ref]$RemovedCount,
        [string[]]$ShortcutDirs = @()
    )
    $dirs = @($ShortcutDirs | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($dirs.Count -eq 0) {
        $uDesk = [Environment]::GetFolderPath("Desktop")
        if ($uDesk) { $dirs += $uDesk }
        if ($env:PUBLIC) { $dirs += (Join-Path $env:PUBLIC "Desktop") }
        if ($env:APPDATA) { $dirs += (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs") }
        if ($env:ProgramData -and (Test-WinForgeAdmin)) { $dirs += (Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs") }
    }
    $sh = $null
    try {
        $sh = New-Object -ComObject WScript.Shell
        foreach ($d in ($dirs | Select-Object -Unique)) {
            if (-not (Test-Path -LiteralPath $d)) { continue }
            foreach ($lnk in @(Get-ChildItem -LiteralPath $d -Filter "*.lnk" -Recurse -File -ErrorAction SilentlyContinue)) {
                $sc = $null
                try {
                    $sc = $sh.CreateShortcut($lnk.FullName)
                    $target = [string]$sc.TargetPath
                    if ([string]::IsNullOrWhiteSpace($target)) { continue }
                    if ($target -notmatch '^[A-Za-z]:\\') { continue }
                    if ($target -match '\\WindowsApps\\|\\System32\\|\\SysWOW64\\') { continue }
                    try {
                        $drv = [System.IO.DriveInfo]::new($target.Substring(0, 3))
                        if ((-not $drv.IsReady) -or ($drv.DriveType -ne [System.IO.DriveType]::Fixed)) { continue }
                    } catch { <# Skip shortcut pointing to unavailable or non-standard drive #> $null = $_; continue }
                    if (-not (Test-Path -LiteralPath $target)) {
                        $null = Remove-WinForgeLeftoverPath -Path $lnk.FullName -DryRun:$DryRun -RemovedCount $RemovedCount
                    }
                } catch { <# Skip malformed shortcut #> $null = $_ }
                finally {
                    if ($sc) { try { [System.Runtime.InteropServices.Marshal]::ReleaseComObject($sc) | Out-Null } catch { <# Best-effort COM release #> $null = $_ } }
                }
            }
        }
    } catch { <# WScript.Shell unavailable #> $null = $_ }
    finally {
        if ($sh) { try { [System.Runtime.InteropServices.Marshal]::ReleaseComObject($sh) | Out-Null } catch { <# Best-effort COM release #> $null = $_ } }
    }
}

function Invoke-WinForgeDeepLeftoverCleanup {
    <# Automatic background leftover cleaner for removed Appx packages, optional Windows components, stale runtime files, and broken shortcuts.
       Preserves WebView2 runtime and personal OneDrive synced files (%USERPROFILE%\OneDrive). #>
    param(
        [string[]]$RemovedAppxIds = @(),
        [switch]$OneDrive,
        [switch]$Edge,
        [switch]$Defender,
        [switch]$Xbox,
        [switch]$GeneralLeftovers,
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
        Remove-WinForgeTempPatternMatches -Patterns @("OneDrive*") -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
        $null = Remove-WinForgeLeftoverKey -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe" -DryRun:$DryRun -CleanedCount ([ref]$regCleaned)
        if ($isAdmin) {
            $null = Remove-WinForgeLeftoverKey -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe" -DryRun:$DryRun -CleanedCount ([ref]$regCleaned)
            $null = Remove-WinForgeLeftoverKey -Path "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe" -DryRun:$DryRun -CleanedCount ([ref]$regCleaned)
        }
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

    # 3. Microsoft Edge deep leftovers (STRICTLY preserves EdgeWebView, EdgeCore, and EdgeUpdate so WebView2 keeps receiving security updates)
    if ($Edge) {
        Disable-WinForgeScheduledTaskByPattern -Patterns @("*MicrosoftEdge*") -ExcludePatterns @("*MicrosoftEdgeUpdate*") -DryRun:$DryRun -DisabledCount ([ref]$tasksDisabled)
        Remove-WinForgeRunValueMatches -Patterns @("*MicrosoftEdgeAutoLaunch*", "*msedge*") -IncludeMachine:$isAdmin -DryRun:$DryRun -CleanedCount ([ref]$regCleaned)
        Remove-WinForgeMatchingShortcuts -NamePatterns @("Microsoft Edge") -DryRun:$DryRun -RemovedCount ([ref]$shortcutsRemoved)
        Remove-WinForgeTempPatternMatches -Patterns @("MicrosoftEdge*", "msedge*") -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
        if ($isAdmin) {
            if ($DryRun) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [LeftoverCleanup] Disable service: MicrosoftEdgeElevationService"
                $servicesDisabled++
            } elseif (Get-Command Set-WinForgeServiceStartMode -ErrorAction SilentlyContinue) {
                if (Set-WinForgeServiceStartMode -ServiceName "MicrosoftEdgeElevationService" -StartMode "Disabled" -IgnoreMissing) { $servicesDisabled++ }
            }
        }
        $edgePaths = @()
        if ($env:LOCALAPPDATA) { $edgePaths += (Join-Path $env:LOCALAPPDATA "Microsoft\Edge") }
        if ($isAdmin) {
            if (${env:ProgramFiles(x86)}) {
                $edgePaths += (Join-Path ${env:ProgramFiles(x86)} "Microsoft\Edge\Application")
            }
            if ($env:ProgramFiles) {
                $edgePaths += (Join-Path $env:ProgramFiles "Microsoft\Edge\Application")
            }
        }
        foreach ($ep in $edgePaths) {
            $null = Remove-WinForgeLeftoverPath -Path $ep -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
        }
        if (-not $DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "Cleanup" -Message "Edge leftovers cleaned (WebView2 runtime and EdgeUpdate updater preserved for WebView2 security updates)."
        }
    }

    # 4. Windows Defender & SmartScreen leftovers (keeps binaries intact so undo/restore remains possible)
    if ($Defender) {
        Disable-WinForgeScheduledTaskByPattern -Patterns @("*Windows Defender*") -DryRun:$DryRun -DisabledCount ([ref]$tasksDisabled)
        Remove-WinForgeRunValueMatches -Patterns @("SecurityHealth", "*SecurityHealthSystray*") -IncludeMachine:$isAdmin -DryRun:$DryRun -CleanedCount ([ref]$regCleaned)
        $defDirs = @()
        if ($env:LOCALAPPDATA) { $defDirs += (Join-Path $env:LOCALAPPDATA "Microsoft\Windows Defender\History") }
        if ($isAdmin -and $env:ProgramData) {
            $defDirs += (Join-Path $env:ProgramData "Microsoft\Windows Defender\Scans\History\Service")
            $defDirs += (Join-Path $env:ProgramData "Microsoft\Windows Defender\Support")
        }
        foreach ($dp in $defDirs) {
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

    # 5. Xbox & Game Bar deep leftovers
    if ($Xbox) {
        Disable-WinForgeScheduledTaskByPattern -Patterns @("*XblGameSaveTask*", "*Xbox*") -DryRun:$DryRun -DisabledCount ([ref]$tasksDisabled)
        Remove-WinForgeMatchingShortcuts -NamePatterns @("Xbox", "Xbox Console Companion", "Xbox Game Bar", "Gaming Services") -DryRun:$DryRun -RemovedCount ([ref]$shortcutsRemoved)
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
                    foreach ($xd in @(Get-ChildItem -LiteralPath $pkgRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "Microsoft.Xbox*" -or $_.Name -like "Microsoft.GamingApp*" -or $_.Name -like "Microsoft.GamingServices*" })) {
                        $null = Remove-WinForgeLeftoverPath -Path $xd.FullName -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
                    }
                } catch { <# Skip inaccessible Xbox Packages directory #> $null = $_ }
            }
            foreach ($xp in @((Join-Path $env:LOCALAPPDATA "Microsoft\GameDVR"))) {
                $null = Remove-WinForgeLeftoverPath -Path $xp -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
            }
            $msDir = Join-Path $env:LOCALAPPDATA "Microsoft"
            if (Test-Path -LiteralPath $msDir) {
                try {
                    foreach ($xm in @(Get-ChildItem -LiteralPath $msDir -Directory -Filter "Xbox*" -ErrorAction SilentlyContinue)) {
                        $null = Remove-WinForgeLeftoverPath -Path $xm.FullName -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
                    }
                } catch { <# Skip inaccessible Xbox AppData folder #> $null = $_ }
            }
        }
        if ($isAdmin -and $env:ProgramData) {
            $null = Remove-WinForgeLeftoverPath -Path (Join-Path $env:ProgramData "Microsoft\XboxLive") -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
        }
    }

    # 6. General automatic leftovers (stale WinForge temp runtimes & broken shortcuts)
    if ($GeneralLeftovers) {
        Clear-WinForgeStaleRuntimeFiles -DryRun:$DryRun -RemovedCount ([ref]$foldersRemoved)
        Remove-WinForgeBrokenShortcuts -DryRun:$DryRun -RemovedCount ([ref]$shortcutsRemoved)
    }

    $total = $foldersRemoved + $shortcutsRemoved + $tasksDisabled + $regCleaned + $servicesDisabled
    if ($total -gt 0 -and -not $DryRun) {
        Write-WinForgeLog -Level "OK" -Component "Cleanup" -Message "Automatic leftover cleanup done (folders: $foldersRemoved, shortcuts: $shortcutsRemoved, tasks: $tasksDisabled, registry: $regCleaned, services: $servicesDisabled)."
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

function Clear-WinForgeOldBackups {
    <# Prunes old snapshot_*.json or undo_state_*.json backup files, keeping the newest KeepCount items. #>
    param(
        [Parameter(Mandatory = $true)][string]$Pattern,
        [int]$KeepCount = 10
    )
    $pruned = 0
    if ($KeepCount -lt 1) { return 0 }
    try {
        $dir = Get-WinForgeTweakSnapshotDir
        if (-not $dir -or (-not (Test-Path -LiteralPath $dir))) { return 0 }
        $oldFiles = @(Get-ChildItem -LiteralPath $dir -Filter $Pattern -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending | Select-Object -Skip $KeepCount)
        foreach ($f in $oldFiles) {
            try {
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                $pruned++
            } catch { <# Best-effort old backup retention cleanup #> $null = $_ }
        }
    } catch { <# Skip retention error when backups dir is inaccessible #> $null = $_ }
    return $pruned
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

        $prevPowerGuid = ""
        if ($PowerPlanPlanned -and (Get-Command Get-WinForgeActivePowerPlan -ErrorAction SilentlyContinue)) {
            $ap = Get-WinForgeActivePowerPlan
            if ($ap -and $ap.Guid) { $prevPowerGuid = [string]$ap.Guid }
        }

        $prevServices = @()
        $svcNamesToSnap = New-Object System.Collections.Generic.HashSet[string]([StringComparer]::OrdinalIgnoreCase)
        foreach ($qs in @($QueuedServices)) {
            if ($qs -and $qs.Name) { $null = $svcNamesToSnap.Add([string]$qs.Name) }
        }
        if ($RemoveXbox) {
            foreach ($xs in @("XblAuthManager", "XblGameSave", "XboxNetApiSvc", "XboxGipSvc")) { $null = $svcNamesToSnap.Add($xs) }
        }
        if ($RemoveEdge) {
            $null = $svcNamesToSnap.Add("MicrosoftEdgeElevationService")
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

        $prevEnabledTasks = @()
        $taskPats = @()
        if ($RemoveOneDrive) { $taskPats += "*OneDrive*" }
        if ($RemoveEdge) { $taskPats += "*MicrosoftEdge*" }
        if ($DisableDefender) { $taskPats += "*Windows Defender*" }
        if ($RemoveXbox) { $taskPats += @("*XblGameSaveTask*", "*Xbox*") }
        if ($taskPats.Count -gt 0 -and (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) {
            try {
                foreach ($tk in @(Get-ScheduledTask -ErrorAction SilentlyContinue)) {
                    if (-not $tk -or -not $tk.TaskName -or $tk.State -eq "Disabled") { continue }
                    $full = "$($tk.TaskPath)$($tk.TaskName)"
                    $hit = $false
                    foreach ($tp in $taskPats) {
                        if ($full -like $tp -or $tk.TaskName -like $tp) { $hit = $true; break }
                    }
                    if ($hit -and ($full -notlike "*MicrosoftEdgeUpdate*")) {
                        $prevEnabledTasks += [PSCustomObject]@{ TaskPath = [string]$tk.TaskPath; TaskName = [string]$tk.TaskName }
                    }
                }
            } catch { <# Skip task snapshot when ScheduledTasks module fails #> $null = $_ }
        }

        $prevDns = @()
        $prevDohServers = @()
        if ($DnsChangePlanned -and (Get-Command Get-WinForgeTargetDnsAdapters -ErrorAction SilentlyContinue) -and (Get-Command Get-DnsClientServerAddress -ErrorAction SilentlyContinue)) {
            try {
                foreach ($ad in @(Get-WinForgeTargetDnsAdapters)) {
                    $v4 = Get-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
                    $v6 = Get-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv6 -ErrorAction SilentlyContinue
                    $v4Addrs = if ($v4 -and $v4.ServerAddresses) { @($v4.ServerAddresses | Where-Object { $_ } | ForEach-Object { [string]$_ }) } else { @() }
                    $v6Addrs = if ($v6 -and $v6.ServerAddresses) { @($v6.ServerAddresses | Where-Object { $_ } | ForEach-Object { [string]$_ }) } else { @() }
                    $prevDns += [PSCustomObject]@{
                        InterfaceAlias = [string]$ad.Name
                        IPv4           = $v4Addrs
                        IPv6           = $v6Addrs
                        IsDhcp         = ($v4Addrs.Count -eq 0 -and $v6Addrs.Count -eq 0)
                    }
                }
                if (Get-Command Get-DnsClientDohServerAddress -ErrorAction SilentlyContinue) {
                    foreach ($ds in @(Get-DnsClientDohServerAddress -ErrorAction SilentlyContinue)) {
                        if ($ds -and $ds.ServerAddress) {
                            $prevDohServers += [PSCustomObject]@{
                                ServerAddress      = [string]$ds.ServerAddress
                                DohTemplate        = [string]$ds.DohTemplate
                                AllowFallbackToUdp = [bool]$ds.AllowFallbackToUdp
                                AutoUpgrade        = [bool]$ds.AutoUpgrade
                            }
                        }
                    }
                }
            } catch { <# Fall back to DHCP reset on undo if DNS query fails #> $null = $_ }
        }

        $prevWingetDl = $null
        if ($env:LOCALAPPDATA) {
            $wgSettings = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState\settings.json"
            if (Test-Path -LiteralPath $wgSettings) {
                try {
                    $wgRaw = [System.IO.File]::ReadAllText($wgSettings, [System.Text.Encoding]::UTF8)
                    $wgClean = if (Get-Command ConvertFrom-WinForgeJsonc -ErrorAction SilentlyContinue) { ConvertFrom-WinForgeJsonc -Text $wgRaw } else { [regex]::Replace($wgRaw, '(?m)^\s*//.*$', '') }
                    $wgObj = $wgClean | ConvertFrom-Json -ErrorAction Stop
                    if ($wgObj -and $wgObj.PSObject.Properties["network"] -and $wgObj.network -and $wgObj.network.PSObject.Properties["downloader"]) {
                        $prevWingetDl = [string]$wgObj.network.downloader
                    } else {
                        $prevWingetDl = "__UNSET__"
                    }
                } catch { <# Skip Winget settings backup when JSON cannot be parsed #> $null = $_ }
            } else {
                $prevWingetDl = "__FILE_ABSENT__"
            }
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
            PreviousDohServers    = @($prevDohServers)
            PreviousPowerPlanGuid = $prevPowerGuid
            PreviousServices      = @($prevServices)
            PreviousEnabledTasks  = @($prevEnabledTasks)
            PreviousWingetDownloader = $prevWingetDl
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
        $null = Clear-WinForgeOldBackups -Pattern "undo_state_*.json" -KeepCount 10
        Write-WinForgeLog -Level "OK" -Component "Undo" -Message "Saved full undo state -> $outPath"
        return $outPath
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Undo" -Message "Could not save full undo state: $($_.Exception.Message)"
        return ""
    }
}

function Get-WinForgeLatestUndoState {
    <# Returns the newest undo_state_*.json file in the backups folder, or empty string if none exists. #>
    try {
        $dir = Get-WinForgeTweakSnapshotDir
        if (-not $dir -or (-not (Test-Path -LiteralPath $dir))) { return "" }
        $latest = Get-ChildItem -LiteralPath $dir -Filter "undo_state_*.json" -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTimeUtc -Descending |
            Select-Object -First 1
        if ($latest) { return $latest.FullName }
    } catch { <# Return empty string when backups folder cannot be enumerated #> $null = $_ }
    return ""
}

function Update-WinForgeUndoState {
    <# Updates an existing undo_state_*.json with actually confirmed removed Appx IDs and succeeded optional components. #>
    param(
        [Parameter(Mandatory = $true)][string]$UndoStatePath,
        [AllowNull()][string[]]$RemovedAppxIds = $null,
        [bool]$RemovedOneDrive = $false,
        [bool]$RemovedEdge = $false,
        [bool]$DisabledDefender = $false,
        [bool]$RemovedXbox = $false,
        [switch]$HasOptionalOutcomes
    )
    if ([string]::IsNullOrWhiteSpace($UndoStatePath) -or (-not (Test-Path -LiteralPath $UndoStatePath))) { return $false }
    try {
        $state = [System.IO.File]::ReadAllText($UndoStatePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
        if (-not $state) { return $false }
        if ($null -ne $RemovedAppxIds) {
            $state.RemovedAppxIds = @($RemovedAppxIds | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }
        if ($HasOptionalOutcomes) {
            $state.RemovedOptional = [PSCustomObject]@{
                OneDrive = [bool]$RemovedOneDrive
                Edge     = [bool]$RemovedEdge
                Defender = [bool]$DisabledDefender
                Xbox     = [bool]$RemovedXbox
            }
        }
        $json = $state | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($UndoStatePath, $json, [System.Text.UTF8Encoding]::new($false))
        return $true
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Undo" -Message "Could not update undo state '$UndoStatePath': $($_.Exception.Message)"
        return $false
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

    if ($state.HostsGuardApplied) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Remove WinForge block from Windows hosts"
            $hostsOk = $true
        } elseif (Get-Command Invoke-WinForgeHostsTelemetryGuard -ErrorAction SilentlyContinue) {
            if (Invoke-WinForgeHostsTelemetryGuard -Enable $false) { $hostsOk = $true } else { $failed++ }
        }
    }

    if ($state.DnsChangePlanned) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Restore previous DNS configuration"
            $dnsOk = $true
        } elseif (Test-WinForgeAdmin -and (Get-Command Set-DnsClientServerAddress -ErrorAction SilentlyContinue)) {
            $prevList = @($state.PreviousDns)
            if ($prevList.Count -gt 0) {
                $anyDnsErr = $false
                foreach ($ad in $prevList) {
                    $alias = [string]$ad.InterfaceAlias
                    $v4Prev = @($ad.IPv4 | Where-Object { ($_ -is [string]) -and (-not [string]::IsNullOrWhiteSpace($_)) })
                    $v6Prev = @($ad.IPv6 | Where-Object { ($_ -is [string]) -and (-not [string]::IsNullOrWhiteSpace($_)) })
                    try {
                        if ($ad.IsDhcp -or ($v4Prev.Count -eq 0 -and $v6Prev.Count -eq 0)) {
                            try {
                                Set-DnsClientServerAddress -InterfaceAlias $alias -ResetServerAddresses -ErrorAction Stop
                            } catch {
                                $global:LASTEXITCODE = 0
                                $null = & netsh.exe interface ipv4 set dnsservers "name=$alias" source=dhcp 2>$null
                                $rc4 = $LASTEXITCODE
                                $global:LASTEXITCODE = 0
                                $null = & netsh.exe interface ipv6 set dnsservers "name=$alias" source=dhcp 2>$null
                                if ($rc4 -ne 0 -and $LASTEXITCODE -ne 0) { throw }
                            }
                        } else {
                            # Restore IPv4 and IPv6 separately so clearing one family never leaves stale DNS from the other
                            if ($v4Prev.Count -gt 0) {
                                try {
                                    Set-DnsClientServerAddress -InterfaceAlias $alias -ServerAddresses $v4Prev -ErrorAction Stop
                                } catch {
                                    $global:LASTEXITCODE = 0
                                    $null = & netsh.exe interface ipv4 set dnsservers "name=$alias" static $v4Prev[0] primary 2>$null
                                    if ($LASTEXITCODE -ne 0) { throw }
                                    if ($v4Prev.Count -gt 1) {
                                        $null = & netsh.exe interface ipv4 add dnsservers "name=$alias" $v4Prev[1] index=2 2>$null
                                    }
                                }
                            } else {
                                $global:LASTEXITCODE = 0
                                $null = & netsh.exe interface ipv4 set dnsservers "name=$alias" source=dhcp 2>$null
                            }
                            if ($v6Prev.Count -gt 0) {
                                try {
                                    Set-DnsClientServerAddress -InterfaceAlias $alias -ServerAddresses $v6Prev -ErrorAction Stop
                                } catch {
                                    $global:LASTEXITCODE = 0
                                    $null = & netsh.exe interface ipv6 set dnsservers "name=$alias" static $v6Prev[0] primary 2>$null
                                    if ($v6Prev.Count -gt 1) {
                                        $null = & netsh.exe interface ipv6 add dnsservers "name=$alias" $v6Prev[1] index=2 2>$null
                                    }
                                }
                            } else {
                                $global:LASTEXITCODE = 0
                                $null = & netsh.exe interface ipv6 set dnsservers "name=$alias" source=dhcp 2>$null
                            }
                        }
                    } catch {
                        $anyDnsErr = $true
                        Write-WinForgeLog -Level "WARN" -Component "Undo" -Message "Failed to restore DNS on '$alias': $($_.Exception.Message)"
                    }
                }
                Clear-DnsClientCache -ErrorAction SilentlyContinue
                $dnsOk = (-not $anyDnsErr)
                if ($anyDnsErr) { $failed++ }
            } elseif (Get-Command Invoke-WinForgePhysicalAdaptersDns -ErrorAction SilentlyContinue) {
                if (Invoke-WinForgePhysicalAdaptersDns -Reset) { $dnsOk = $true } else { $failed++ }
            }
            if ($state.PSObject.Properties["PreviousDohServers"] -and $state.PreviousDohServers -and (Get-Command Get-DnsClientDohServerAddress -ErrorAction SilentlyContinue)) {
                $prevDohMap = @{}
                foreach ($pd in @($state.PreviousDohServers)) {
                    if ($pd -and $pd.ServerAddress) { $prevDohMap[[string]$pd.ServerAddress] = $pd }
                }
                foreach ($curDoh in @(Get-DnsClientDohServerAddress -ErrorAction SilentlyContinue)) {
                    if (-not $curDoh -or -not $curDoh.ServerAddress) { continue }
                    $addr = [string]$curDoh.ServerAddress
                    try {
                        if (-not $prevDohMap.ContainsKey($addr)) {
                            Remove-DnsClientDohServerAddress -ServerAddress $addr -ErrorAction SilentlyContinue
                        } else {
                            $origDoh = $prevDohMap[$addr]
                            if (([string]$curDoh.DohTemplate -ne [string]$origDoh.DohTemplate) -or ([bool]$curDoh.AutoUpgrade -ne [bool]$origDoh.AutoUpgrade) -or ([bool]$curDoh.AllowFallbackToUdp -ne [bool]$origDoh.AllowFallbackToUdp)) {
                                Set-DnsClientDohServerAddress -ServerAddress $addr -DohTemplate ([string]$origDoh.DohTemplate) -AllowFallbackToUdp ([bool]$origDoh.AllowFallbackToUdp) -AutoUpgrade ([bool]$origDoh.AutoUpgrade) -ErrorAction SilentlyContinue | Out-Null
                            }
                        }
                    } catch {
                        $failed++
                        Write-WinForgeLog -Level "WARN" -Component "Undo" -Message "Could not restore DoH entry for '$addr': $($_.Exception.Message)"
                    }
                }
            }
        } else {
            $manualNotes += "DNS"
        }
    }

    if ($state.PreviousPowerPlanGuid) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Restore power plan: $($state.PreviousPowerPlanGuid)"
            $powerOk = $true
        } elseif (Get-Command Set-WinForgePowerPlan -ErrorAction SilentlyContinue) {
            if (Set-WinForgePowerPlan -PlanGuidOrAlias ([string]$state.PreviousPowerPlanGuid)) { $powerOk = $true } else { $failed++ }
        }
    }

    foreach ($ps in @($state.PreviousServices)) {
        if (-not $ps -or -not $ps.Name -or -not $ps.StartMode) { continue }
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Restore service $($ps.Name) -> $($ps.StartMode)"
            $svcRestored++
        } elseif (Get-Command Set-WinForgeServiceStartMode -ErrorAction SilentlyContinue) {
            if (Set-WinForgeServiceStartMode -ServiceName ([string]$ps.Name) -StartMode ([string]$ps.StartMode) -IgnoreMissing) { $svcRestored++ } else { $failed++ }
        }
    }

    if ($state.PSObject.Properties["PreviousEnabledTasks"] -and $state.PreviousEnabledTasks) {
        foreach ($pt in @($state.PreviousEnabledTasks)) {
            if (-not $pt -or -not $pt.TaskName) { continue }
            $tPath = if ($pt.TaskPath) { [string]$pt.TaskPath } else { "\" }
            if ($DryRun) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Re-enable scheduled task: $tPath$($pt.TaskName)"
            } elseif (Get-Command Enable-ScheduledTask -ErrorAction SilentlyContinue) {
                try {
                    Enable-ScheduledTask -TaskPath $tPath -TaskName ([string]$pt.TaskName) -ErrorAction Stop | Out-Null
                } catch {
                    $failed++
                    Write-WinForgeLog -Level "WARN" -Component "Undo" -Message "Could not re-enable scheduled task '$tPath$($pt.TaskName)': $($_.Exception.Message)"
                }
            }
        }
    }

    if ($state.PSObject.Properties["PreviousWingetDownloader"] -and $null -ne $state.PreviousWingetDownloader -and $env:LOCALAPPDATA) {
        $prevDl = [string]$state.PreviousWingetDownloader
        $wgSettings = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState\settings.json"
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Restore Winget network.downloader -> $prevDl"
        } elseif (Test-Path -LiteralPath $wgSettings) {
            try {
                $wgRaw = [System.IO.File]::ReadAllText($wgSettings, [System.Text.Encoding]::UTF8)
                $wgClean = if (Get-Command ConvertFrom-WinForgeJsonc -ErrorAction SilentlyContinue) { ConvertFrom-WinForgeJsonc -Text $wgRaw } else { [regex]::Replace($wgRaw, '(?m)^\s*//.*$', '') }
                $wgObj = $wgClean | ConvertFrom-Json -ErrorAction Stop
                if ($prevDl -eq "__FILE_ABSENT__") {
                    $topProps = @($wgObj.PSObject.Properties.Name)
                    $onlyWinForgeTop = (@($topProps | Where-Object { $_ -notin @('$schema', 'network') }).Count -eq 0)
                    $netProps = @(if ($wgObj.PSObject.Properties["network"] -and $wgObj.network) { $wgObj.network.PSObject.Properties | ForEach-Object { $_.Name } })
                    if ($onlyWinForgeTop -and $netProps.Count -eq 1 -and $netProps[0] -eq "downloader" -and ([string]$wgObj.network.downloader -eq "wininet")) {
                        Remove-Item -LiteralPath $wgSettings -Force -ErrorAction Stop
                    } elseif ($wgObj -and $wgObj.PSObject.Properties["network"] -and $wgObj.network -and ([string]$wgObj.network.downloader -eq "wininet")) {
                        $wgObj.network.PSObject.Properties.Remove("downloader")
                        if (@($wgObj.network.PSObject.Properties).Count -eq 0) { $wgObj.PSObject.Properties.Remove("network") }
                        [System.IO.File]::WriteAllText($wgSettings, ($wgObj | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
                    }
                } elseif ($wgObj -and $wgObj.PSObject.Properties["network"] -and $wgObj.network) {
                    if ($prevDl -eq "__UNSET__") {
                        $wgObj.network.PSObject.Properties.Remove("downloader")
                        if (@($wgObj.network.PSObject.Properties).Count -eq 0) { $wgObj.PSObject.Properties.Remove("network") }
                    } else {
                        $wgObj.network | Add-Member -MemberType NoteProperty -Name "downloader" -Value $prevDl -Force
                    }
                    [System.IO.File]::WriteAllText($wgSettings, ($wgObj | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
                }
            } catch {
                $failed++
                Write-WinForgeLog -Level "WARN" -Component "Undo" -Message "Could not restore Winget settings.json: $($_.Exception.Message)"
            }
        }
    }

    if ($null -ne $state.PreviousHibernation) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Undo] Restore hibernation -> $([bool]$state.PreviousHibernation)"
        } elseif (Get-Command Set-WinForgeHibernationEnabled -ErrorAction SilentlyContinue) {
            if (-not (Set-WinForgeHibernationEnabled -Enabled ([bool]$state.PreviousHibernation))) { $failed++ }
        }
    }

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
            $snapTweaks = @()
            if ($state.RegistrySnapshotPath -and (Test-Path -LiteralPath $state.RegistrySnapshotPath) -and $sync -and $sync.configs -and $sync.configs.tweaks) {
                try {
                    $snapMeta = [System.IO.File]::ReadAllText([string]$state.RegistrySnapshotPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                    if ($snapMeta -and $snapMeta.PSObject.Properties["TweakIds"] -and $snapMeta.TweakIds) {
                        $snapIdSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                        foreach ($sidItem in @($snapMeta.TweakIds)) { if ($sidItem) { $null = $snapIdSet.Add([string]$sidItem) } }
                        $snapTweaks = @($sync.configs.tweaks | Where-Object { $snapIdSet.Contains([string]$_.Id) })
                    }
                } catch { <# Fall back to setting broadcast only when snapshot metadata cannot be parsed #> $null = $_ }
            }
            Invoke-WinForgeAutoShellRefresh -Tweaks $snapTweaks -ForceExplorerRestart:($optRestored -gt 0)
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
