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
    return [PSCustomObject]@{ PackageId = $trimmed; SourceArgs = @("--source", "winget"); LookupId = $trimmed }
}

function Get-WinForgeInstalledWingetIds {
    $installed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not (Test-WinForgeWinget)) { return $installed }

    try {
        $raw = & winget.exe list --accept-source-agreements --disable-interactivity 2>$null
        foreach ($line in $raw) {
            # Match Vendor.PackageName tokens OR Microsoft Store alphanumeric product IDs (e.g. 9NKSQGP7F2NH)
            if ($line -match '\s([A-Za-z0-9_+-]+\.[A-Za-z0-9_.+-]+)\s') {
                $null = $installed.Add($Matches[1])
            } elseif ($line -match '\s(9[A-Z0-9]{11})\s') {
                $null = $installed.Add($Matches[1])
            }
        }
    } catch { }
    return $installed
}

function Test-WinForgeWingetSuccessCode {
    <# Checks whether Winget exit code represents success, already-installed (0x8A15002B/0x8A150061), or reboot-required (3010/1641). #>
    param([int]$ExitCode)
    return ($ExitCode -eq 0 -or $ExitCode -eq -1978335189 -or $ExitCode -eq -1978335135 -or $ExitCode -eq 3010 -or $ExitCode -eq 1641)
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

    try {
        $proc = Start-Process -FilePath "winget.exe" -ArgumentList $ArgumentList -Wait -PassThru -NoNewWindow -RedirectStandardOutput $outPath -RedirectStandardError $errPath
        $code = [int]$proc.ExitCode
        $captured = @()
        foreach ($p in @($outPath, $errPath)) {
            if (Test-Path -LiteralPath $p) {
                $raw = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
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
        Remove-Item -LiteralPath $outPath, $errPath -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-WinForgeWingetInstallById {
    <# Installs a single normalized Winget ID (handling msstore: sources cleanly). Returns Winget exit code. #>
    param(
        [Parameter(Mandatory = $true)][string]$RawId,
        [string]$DisplayName = ""
    )

    $target = Resolve-WinForgeWingetTarget -RawId $RawId
    if (-not $target.PackageId) { return -1 }

    $label = if ($DisplayName) { $DisplayName } else { $target.PackageId }
    $args = @("install", "--id", $target.PackageId, "--exact") + $target.SourceArgs + @(
        "--silent", "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity"
    )
    Write-WinForgeLog -Component "Apps" -Message "Installing '$label' via Winget ($($target.PackageId))..."
    $code = Invoke-WinForgeWingetCommand -ArgumentList $args -Label $label
    # Retry once automatically on transient network/installer lock failures (skip package-not-found 0x8A150014 and user cancel)
    if ((-not (Test-WinForgeWingetSuccessCode -ExitCode $code)) -and ($code -ne -1978335212) -and (-not ($sync -and $sync.CancelSetupRequested))) {
        Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "Transient failure installing '$label' (ExitCode: $code). Retrying once..."
        Start-Sleep -Seconds 2
        $code = Invoke-WinForgeWingetCommand -ArgumentList $args -Label $label
    }
    return $code
}

function Install-WinForgeApps {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$AppIds,
        [int]$ProgressOffset = 0,
        [int]$ProgressTotal = 0
    )

    if (-not $AppIds -or $AppIds.Count -eq 0) {
        Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "No applications selected."
        return [PSCustomObject]@{ Installed = 0; Skipped = 0; Failed = 0; RebootRequired = $false; FailedNames = @(); FailedIds = @() }
    }

    if (-not (Resolve-WinForgeAutoWinget)) {
        Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Cannot install via Winget because winget.exe is unavailable."
        return [PSCustomObject]@{ Installed = 0; Skipped = 0; Failed = $AppIds.Count; RebootRequired = $false; FailedNames = @($AppIds); FailedIds = @($AppIds) }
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
    $failedNames = @()
    $failedIds = @()
    $rebootNeed = $false
    $stepIdx = 0

    foreach ($id in $AppIds) {
        if ($sync.CancelSetupRequested) {
            Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "App installation batch cancelled by user."
            break
        }
        $stepIdx++
        $app = $catalog[$id]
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

        $target = Resolve-WinForgeWingetTarget -RawId $app.WingetId
        if ($target.LookupId -and $installedSet.Contains($target.LookupId)) {
            Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Skipped '$($app.Name)' ($($target.PackageId)) - already installed."
            $skipCount++
            continue
        }

        $code = Invoke-WinForgeWingetInstallById -RawId $app.WingetId -DisplayName $app.Name
        if (Test-WinForgeWingetSuccessCode -ExitCode $code) {
            if ($code -eq 3010 -or $code -eq 1641) { $rebootNeed = $true }
            Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Completed '$($app.Name)'."
            $okCount++
        } else {
            Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Failed '$($app.Name)' (ExitCode: $code)."
            $failCount++
            $failedNames += [string]$app.Name
            $failedIds += [string]$id
        }
    }

    Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Batch complete: $okCount installed, $skipCount skipped (up-to-date), $failCount failed."
    return [PSCustomObject]@{ Installed = $okCount; Skipped = $skipCount; Failed = $failCount; RebootRequired = $rebootNeed; FailedNames = @($failedNames); FailedIds = @($failedIds) }
}
