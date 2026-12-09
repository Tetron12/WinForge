# WinForge App Suite - Unattended Batch Installer & Winget Engine

function Resolve-WinForgeWingetTarget {
    <# Normalizes Winget package IDs, separating msstore: prefixes into explicit --source msstore arguments. #>
    param([string]$RawId)

    if ([string]::IsNullOrWhiteSpace($RawId)) {
        return [PSCustomObject]@{ PackageId = ""; SourceArgs = @(); LookupId = "" }
    }
    $trimmed = $RawId.Trim()
    if ($trimmed -match '^msstore:(.+)$') {
        $storeId = $Matches[1].Trim()
        return [PSCustomObject]@{ PackageId = $storeId; SourceArgs = @("--source", "msstore"); LookupId = $storeId }
    }
    if ($trimmed -cmatch '^(9[A-Z0-9]{11}|XP[A-Z0-9]{12})$') {
        return [PSCustomObject]@{ PackageId = $trimmed; SourceArgs = @("--source", "msstore"); LookupId = $trimmed }
    }
    return [PSCustomObject]@{ PackageId = $trimmed; SourceArgs = @("--source", "winget"); LookupId = $trimmed }
}

function Get-WinForgeInstalledWingetIds {
    $installed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not (Test-WinForgeWinget)) { return $installed }

    try {
        $raw = & winget.exe list --accept-source-agreements --disable-interactivity 2>$null
        $pastHeader = $false
        $sawSep = @($raw | Where-Object { [string]$_ -match '^\s*-{5,}' }).Count -gt 0
        foreach ($line in $raw) {
            $s = [string]$line
            if ($sawSep) {
                if ($s -match '^\s*-{5,}') { $pastHeader = $true; continue }
                if (-not $pastHeader) { continue }
            }
            # Match Vendor.PackageName tokens OR Microsoft Store alphanumeric product IDs (9.../XP...)
            if ($s -cmatch '\s([A-Za-z0-9_+-]+\.[A-Za-z0-9_.+-]+)\s') {
                $null = $installed.Add($Matches[1])
            } elseif ($s -cmatch '\s(9[A-Z0-9]{11}|XP[A-Z0-9]{12})\s') {
                $null = $installed.Add($Matches[1])
            }
        }
    } catch { }
    return $installed
}

function Get-WinForgeInstalledWingetPackageObjects {
    <# Parses installed Winget packages into Name/Id objects so non-catalog PC apps can be imported into profiles. #>
    $results = @()
    if (-not (Test-WinForgeWinget)) { return $results }
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try {
        $raw = & winget.exe list --source winget --accept-source-agreements --disable-interactivity 2>$null
        $pastHeader = $false
        foreach ($line in $raw) {
            $s = [string]$line
            if ($s -match '^\s*-{5,}') { $pastHeader = $true; continue }
            if (-not $pastHeader) { continue }
            if ($s -cmatch '^\s*(.+?)\s{2,}([A-Za-z0-9][A-Za-z0-9_+.-]*\.[A-Za-z0-9_+.-]+)\s+') {
                $name = $Matches[1].Trim()
                $id = $Matches[2].Trim()
                if ($id -and $seen.Add($id)) {
                    $results += [PSCustomObject]@{ Name = $name; Id = $id }
                }
            }
        }
    } catch { }
    return $results
}

function Test-WinForgeWingetSuccessCode {
    <# Checks whether Winget exit code represents success, already-installed (0x8A15002B/0x8A150061), or reboot-required (3010/1641). #>
    param([int]$ExitCode)
    return ($ExitCode -eq 0 -or $ExitCode -eq -1978335189 -or $ExitCode -eq -1978335135 -or $ExitCode -eq 3010 -or $ExitCode -eq 1641)
}

function Format-WinForgeProcessArguments {
    <# Quotes individual CLI arguments safely for Start-Process across Windows PowerShell 5.1 and PowerShell 7+. #>
    param([string[]]$ArgumentList)
    $quoted = foreach ($a in $ArgumentList) {
        $s = [string]$a
        if ($s -eq "") {
            '""'
        } elseif ($s -match '[\s"]') {
            $escaped = $s -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1'
            "`"$escaped`""
        } else {
            $s
        }
    }
    return ($quoted -join " ")
}

function Invoke-WinForgeWingetCommand {
    <# Runs winget.exe without buffer deadlocks and forwards meaningful output lines into WinForge logging. #>
    param(
        [Parameter(Mandatory = $true)][string[]]$ArgumentList,
        [string]$Label = "Winget",
        [switch]$LogSummary
    )

    $tmpDir = Get-WinForgeTempDir
    $uid = [Guid]::NewGuid().ToString("N")
    $outPath = Join-Path $tmpDir "winget_out_$uid.txt"
    $errPath = Join-Path $tmpDir "winget_err_$uid.txt"
    $argStr = Format-WinForgeProcessArguments -ArgumentList $ArgumentList
    $proc = $null

    try {
        $proc = Start-Process -FilePath "winget.exe" -ArgumentList $argStr -PassThru -NoNewWindow -RedirectStandardOutput $outPath -RedirectStandardError $errPath
        while (-not $proc.WaitForExit(200)) {
            if ($sync -and $sync["CancelSetupRequested"]) {
                try { $proc.Kill(); $null = $proc.WaitForExit(1000) } catch { }
                Write-WinForgeLog -Level "WARN" -Component "Winget" -Message "[$Label] Cancelled active winget process."
                return -1073741510
            }
        }
        $code = [int]$proc.ExitCode
        $captured = @()
        foreach ($p in @($outPath, $errPath)) {
            if (Test-Path -LiteralPath $p) {
                $raw = try { [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8) } catch { "" }
                foreach ($seg in ($raw -split "[\r\n]+")) {
                    $clean = $seg.Trim()
                    if ([string]::IsNullOrWhiteSpace($clean)) { continue }
                    if ($clean -match '^[-\\|/]+$' -or $clean -match '^\s*\d+(\.\d+)?\s*(KB|MB|GB|B)\s*/\s*\d+' -or $clean -match '^\s*\d+%\s*$') { continue }
                    $captured += $clean
                }
            }
        }
        $isOkCode = Test-WinForgeWingetSuccessCode -ExitCode $code
        if ($captured.Count -gt 0 -and ($LogSummary -or (-not $isOkCode))) {
            $lvl = if ($isOkCode) { "INFO" } else { "WARN" }
            $tail = @($captured | Select-Object -Last 4)
            foreach ($line in $tail) {
                Write-WinForgeLog -Level $lvl -Component "Winget" -Message "[$Label] $line"
            }
        }
        return $code
    } finally {
        if ($proc) { try { $proc.Dispose() } catch { } }
        Remove-Item -LiteralPath $outPath, $errPath -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-WinForgeWingetInstallById {
    <# Installs a single normalized Winget ID (handling msstore: sources and optional --scope cleanly). Returns Winget exit code. #>
    param(
        [Parameter(Mandatory = $true)][string]$RawId,
        [string]$DisplayName = "",
        [string]$Scope = ""
    )

    $target = Resolve-WinForgeWingetTarget -RawId $RawId
    if (-not $target.PackageId) { return -1 }

    $effectiveScope = if ($Scope) { $Scope.Trim().ToLowerInvariant() } elseif ($sync -and $sync["WingetScope"]) { [string]$sync["WingetScope"] } else { "" }
    $scopeArgs = if ($effectiveScope -in @("user", "machine")) { @("--scope", $effectiveScope) } else { @() }

    $label = if ($DisplayName) { $DisplayName } else { $target.PackageId }
    $args = @("install", "--id", $target.PackageId, "--exact") + $target.SourceArgs + $scopeArgs + @(
        "--silent", "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity"
    )
    Write-WinForgeLog -Component "Apps" -Message "Installing '$label' via Winget ($($target.PackageId))..."
    $code = Invoke-WinForgeWingetCommand -ArgumentList $args -Label $label
    # Retry once automatically on transient network/installer lock failures (skip package-not-found 0x8A150014 and user cancel)
    if ((-not (Test-WinForgeWingetSuccessCode -ExitCode $code)) -and ($code -ne -1978335212) -and (-not ($sync -and $sync["CancelSetupRequested"]))) {
        Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "Transient failure installing '$label' (ExitCode: $code). Retrying once..."
        Start-Sleep -Seconds 2
        $code = Invoke-WinForgeWingetCommand -ArgumentList $args -Label $label
    }
    return $code
}

function Get-WinForgeWingetFailureReason {
    <# Maps Winget / MSI exit codes to localized diagnostic reason keys and readable messages. #>
    param([Parameter(Mandatory = $true)][int]$ExitCode)

    $reasonKey = switch ($ExitCode) {
        { $_ -in @(-1073741510, -1978335197, 1602) } { "ErrWingetCancelled" }
        { $_ -in @(-1978335212, -1978335216, -1978335205) } { "ErrWingetNotFound" }
        { $_ -in @(-1978335215, -1978335199, -1978335181, -1978335167, -2147012889, -2147012867) } { "ErrWingetNetwork" }
        { $_ -in @(-1978335214, -1978335209, -1978335186) } { "ErrWingetHash" }
        { $_ -in @(-1978335174, -1978335173, -1978335180, -2147024891, 5, 1625) } { "ErrWingetAdmin" }
        { $_ -in @(-1978335196, -1978335171, -1978335184, 1618, 3017) } { "ErrWingetInUse" }
        default { "ErrWingetGeneric" }
    }
    $fallbackMap = @{
        ErrWingetCancelled = "Installation cancelled by user."
        ErrWingetNotFound  = "Package or compatible installer not found in Winget source."
        ErrWingetNetwork   = "Network or download failure while fetching installer."
        ErrWingetHash      = "Installer hash or signature verification mismatch."
        ErrWingetAdmin     = "Administrator rights or policy clearance required."
        ErrWingetInUse     = "Installer or target application is currently in use / locked."
        ErrWingetGeneric   = "Installer exited with an error."
    }
    $reasonText = $fallbackMap[$reasonKey]
    if (Get-Command Get-WinForgeText -ErrorAction SilentlyContinue) {
        try {
            $locText = Get-WinForgeText -Key $reasonKey
            if (-not [string]::IsNullOrWhiteSpace($locText) -and $locText -ne $reasonKey) {
                $reasonText = $locText
            }
        } catch { }
    }
    return [PSCustomObject]@{
        ExitCode  = $ExitCode
        ReasonKey = $reasonKey
        Reason    = $reasonText
    }
}

function Install-WinForgeApps {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$AppIds,
        [int]$ProgressOffset = 0,
        [int]$ProgressTotal = 0,
        [string]$Scope = "",
        [scriptblock]$OnItemProgress = $null
    )

    if (-not $AppIds -or $AppIds.Count -eq 0) {
        Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "No applications selected."
        return [PSCustomObject]@{ Installed = 0; Skipped = 0; Failed = 0; SuccessCount = 0; FailedCount = 0; RebootRequired = $false; InstalledNames = @(); SkippedNames = @(); FailedNames = @(); FailedIds = @(); FailureDetails = @() }
    }

    if (-not (Resolve-WinForgeAutoWinget)) {
        Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Cannot install via Winget because winget.exe is unavailable."
        $wingetDiag = Get-WinForgeWingetFailureReason -ExitCode -1
        $noWgDetails = @($AppIds | ForEach-Object { [PSCustomObject]@{ Name = [string]$_; WingetId = [string]$_; ExitCode = -1; ReasonKey = $wingetDiag.ReasonKey; Reason = $wingetDiag.Reason } })
        return [PSCustomObject]@{ Installed = 0; Skipped = 0; Failed = $AppIds.Count; SuccessCount = 0; FailedCount = $AppIds.Count; RebootRequired = $false; InstalledNames = @(); SkippedNames = @(); FailedNames = @($AppIds); FailedIds = @($AppIds); FailureDetails = $noWgDetails }
    }

    Write-WinForgeLog -Component "Apps" -Message "Scanning installed packages to skip existing apps..."
    $installedSet = Get-WinForgeInstalledWingetIds

    $catalog = @{}
    foreach ($a in $sync.configs.applications) {
        $catalog[$a.Id] = $a
        if ($a.WingetId -and -not $catalog.ContainsKey($a.WingetId)) {
            $catalog[$a.WingetId] = $a
        }
    }

    $okCount = 0
    $skipCount = 0
    $failCount = 0
    $installedNames = @()
    $skippedNames = @()
    $failedNames = @()
    $failedIds = @()
    $failureDetails = @()
    $rebootNeed = $false
    $stepIdx = 0
    $batchTotal = $AppIds.Count

    foreach ($id in $AppIds) {
        if ($sync -and $sync["CancelSetupRequested"]) {
            Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "App installation batch cancelled by user."
            break
        }
        $stepIdx++
        $app = $catalog[$id]
        if (-not $app -and ($id -cmatch '^([A-Za-z0-9][A-Za-z0-9_+.-]*\.[A-Za-z0-9_+.-]+|(?i:msstore):.+|9[A-Z0-9]{11}|XP[A-Z0-9]{12})$')) {
            $app = [PSCustomObject]@{ Id = $id; Name = $id; WingetId = $id }
        }
        $curProg = $ProgressOffset + $stepIdx
        if ($ProgressTotal -gt 0 -and $app) {
            $progMsg = Get-WinForgeText -Key "ProgressInstallingApp" -FormatArgs @($app.Name)
            Set-WinForgeProgress -Current $curProg -Total $ProgressTotal -Message $progMsg
        }
        if (-not $app -or -not $app.WingetId) {
            Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "Unknown or unsupported app ID '$id' skipped."
            $skipCount++
            continue
        }

        if ($OnItemProgress) {
            try { & $OnItemProgress $stepIdx $batchTotal ([string]$app.Name) ([string]$app.WingetId) } catch { }
        }

        $target = Resolve-WinForgeWingetTarget -RawId $app.WingetId
        if ($target.LookupId -and $installedSet.Contains($target.LookupId)) {
            Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Skipped '$($app.Name)' ($($target.PackageId)) - already installed."
            $skipCount++
            $skippedNames += [string]$app.Name
            continue
        }

        $code = Invoke-WinForgeWingetInstallById -RawId $app.WingetId -DisplayName $app.Name -Scope $Scope
        if (Test-WinForgeWingetSuccessCode -ExitCode $code) {
            if ($code -eq 3010 -or $code -eq 1641) { $rebootNeed = $true }
            Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Completed '$($app.Name)'."
            $okCount++
            $installedNames += [string]$app.Name
            Invoke-WinForgePostAppConfig -App $app
        } else {
            $diag = Get-WinForgeWingetFailureReason -ExitCode ([int]$code)
            Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Failed '$($app.Name)' (ExitCode: $code - $($diag.Reason))."
            $failCount++
            $failedNames += [string]$app.Name
            $failedIds += [string]$id
            $failureDetails += [PSCustomObject]@{
                Name      = [string]$app.Name
                WingetId  = [string]$app.WingetId
                ExitCode  = [int]$code
                ReasonKey = [string]$diag.ReasonKey
                Reason    = [string]$diag.Reason
            }
        }
    }

    if ($okCount -gt 0) { Sync-WinForgeEnvironmentPath }
    Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Batch complete: $okCount installed, $skipCount skipped (already installed), $failCount failed."
    return [PSCustomObject]@{ Installed = $okCount; Skipped = $skipCount; Failed = $failCount; SuccessCount = $okCount; FailedCount = $failCount; RebootRequired = $rebootNeed; InstalledNames = @($installedNames); SkippedNames = @($skippedNames); FailedNames = @($failedNames); FailedIds = @($failedIds); FailureDetails = @($failureDetails) }
}

function Sync-WinForgeEnvironmentPath {
    <# Refreshes the active PowerShell PATH from Machine and User registry values after new CLI installs. #>
    try {
        $mach = [Environment]::GetEnvironmentVariable("Path", "Machine")
        $usr  = [Environment]::GetEnvironmentVariable("Path", "User")
        $parts = @($mach, $usr) -join ";" -split ";" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique
        if ($parts.Count -gt 0) { $env:PATH = ($parts -join ";") }
    } catch { }
}

function Invoke-WinForgePostAppConfig {
    <# Applies clean post-install integration for CLI developer tools (e.g., Clink cmd.exe autorun hook). #>
    param([Parameter(Mandatory = $true)]$App)
    if ($App.Id -eq "clink" -or $App.WingetId -eq "chrisant996.Clink") {
        Sync-WinForgeEnvironmentPath
        $candidates = @(
            (Join-Path $env:ProgramFiles "clink\clink_x64.exe"),
            (Join-Path $env:ProgramFiles "clink\clink.exe"),
            (Join-Path ${env:ProgramFiles(x86)} "clink\clink_x64.exe"),
            (Join-Path $env:LOCALAPPDATA "Programs\clink\clink_x64.exe")
        )
        $clinkCmd = Get-Command clink -ErrorAction SilentlyContinue
        if ($clinkCmd) { $candidates = @($clinkCmd.Source) + $candidates }
        foreach ($exe in $candidates) {
            if ($exe -and (Test-Path -LiteralPath $exe)) {
                try {
                    & $exe autorun install --quiet 2>$null | Out-Null
                    Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Configured Clink autorun integration for cmd.exe."
                } catch { }
                break
            }
        }
    }
}

function Uninstall-WinForgeAppsById {
    <# Uninstalls specific selected Winget package IDs cleanly with cancel support and PATH refresh. #>
    param([Parameter(Mandatory = $true)][string[]]$WingetIds)

    if (-not (Test-WinForgeWinget)) {
        Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "Winget is not available for uninstalling applications."
        return [PSCustomObject]@{ Uninstalled = 0; Failed = $WingetIds.Count }
    }

    $ok = 0; $fail = 0; $cur = 0; $tot = $WingetIds.Count
    foreach ($rawId in $WingetIds) {
        if ($sync -and $sync["CancelSetupRequested"]) {
            Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "Uninstall batch cancelled by user."
            break
        }
        $cur++
        $target = Resolve-WinForgeWingetTarget -RawId $rawId
        if (-not $target.PackageId) { $fail++; continue }
        Set-WinForgeProgress -Current $cur -Total $tot -Message $target.PackageId
        $args = @("uninstall", "--id", $target.PackageId, "--exact", "--silent", "--accept-source-agreements", "--disable-interactivity")
        Write-WinForgeLog -Component "Apps" -Message "Uninstalling '$($target.PackageId)' via Winget..."
        $code = Invoke-WinForgeWingetCommand -ArgumentList $args -Label $target.PackageId -LogSummary
        if (Test-WinForgeWingetSuccessCode -ExitCode $code) {
            $ok++
        } else {
            $fail++
        }
    }
    if ($ok -gt 0) { Sync-WinForgeEnvironmentPath }
    Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Uninstall batch complete: $ok uninstalled, $fail failed."
    return [PSCustomObject]@{ Uninstalled = $ok; Failed = $fail }
}

function Search-WinForgeWingetPackages {
    <# Queries Winget repository by keyword and returns structured candidate packages. #>
    param(
        [Parameter(Mandatory = $true)][string]$Query,
        [int]$Limit = 8
    )

    $results = @()
    if ([string]::IsNullOrWhiteSpace($Query) -or (-not (Test-WinForgeWinget))) { return $results }
    try {
        $raw = & winget.exe search --query ($Query.Trim()) --source winget --accept-source-agreements --disable-interactivity 2>$null
        $pastHeader = $false
        foreach ($line in $raw) {
            $s = [string]$line
            if ($s -match '^\s*-{5,}') { $pastHeader = $true; continue }
            if (-not $pastHeader) { continue }
            if ($s -cmatch '^\s*(.+?)\s{2,}([A-Za-z0-9][A-Za-z0-9_+.-]*\.[A-Za-z0-9_+.-]+|9[A-Z0-9]{11}|XP[A-Z0-9]{12})\s+([^\s]+)') {
                $results += [PSCustomObject]@{
                    Name    = $Matches[1].Trim()
                    Id      = $Matches[2].Trim()
                    Version = $Matches[3].Trim()
                }
                if ($results.Count -ge $Limit) { break }
            }
        }
    } catch { }
    return $results
}

function Save-WinForgeOfflineWingetPackages {
    <# Downloads Winget installers without installing so they can be archived or copied to USB drives. #>
    param(
        [Parameter(Mandatory = $true)][string[]]$WingetIds,
        [Parameter(Mandatory = $true)][string]$DestinationDir
    )
    if (-not (Test-WinForgeWinget)) {
        return [PSCustomObject]@{ Downloaded = 0; Failed = $WingetIds.Count }
    }
    if (-not (Test-Path -LiteralPath $DestinationDir)) {
        New-Item -ItemType Directory -Force -Path $DestinationDir | Out-Null
    }
    $ok = 0; $fail = 0; $cur = 0; $tot = $WingetIds.Count
    foreach ($rawId in $WingetIds) {
        if ($sync -and $sync["CancelSetupRequested"]) { break }
        $cur++
        $target = Resolve-WinForgeWingetTarget -RawId $rawId
        if (-not $target.PackageId) { $fail++; continue }
        Set-WinForgeProgress -Current $cur -Total $tot -Message $target.PackageId
        $args = @("download", "--id", $target.PackageId, "--exact") + $target.SourceArgs + @(
            "--directory", $DestinationDir, "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity"
        )
        Write-WinForgeLog -Component "Apps" -Message "Downloading offline installer for '$($target.PackageId)' -> $DestinationDir"
        $code = Invoke-WinForgeWingetCommand -ArgumentList $args -Label "Offline:$($target.PackageId)" -LogSummary
        if ($code -eq 0) { $ok++ } else { $fail++ }
    }
    return [PSCustomObject]@{ Downloaded = $ok; Failed = $fail; Directory = $DestinationDir }
}
