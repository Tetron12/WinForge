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
    return [PSCustomObject]@{ PackageId = $trimmed; SourceArgs = @(); LookupId = $trimmed }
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
    <# Checks whether Winget exit code represents success, already-installed (0x8A15002B), or reboot-required (3010). #>
    param([int]$ExitCode)
    return ($ExitCode -eq 0 -or $ExitCode -eq -1978335189 -or $ExitCode -eq 3010)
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
    $proc = Start-Process -FilePath "winget.exe" -ArgumentList $args -Wait -PassThru -NoNewWindow
    return [int]$proc.ExitCode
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
        return [PSCustomObject]@{ Installed = 0; Skipped = 0; Failed = 0 }
    }

    if (-not (Test-WinForgeWinget)) {
        Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "Winget is not ready. Attempting automatic repair..."
        if (-not (Repair-WinForgeWinget)) {
            Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Cannot install via Winget because winget.exe is unavailable."
            return [PSCustomObject]@{ Installed = 0; Skipped = 0; Failed = $AppIds.Count }
        }
    }

    Write-WinForgeLog -Component "Apps" -Message "Scanning installed packages to skip existing apps..."
    $installedSet = Get-WinForgeInstalledWingetIds

    $catalog = @{}
    foreach ($a in $sync.configs.applications) { $catalog[$a.Id] = $a }

    $okCount = 0
    $skipCount = 0
    $failCount = 0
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
            if ($code -eq 3010) { $rebootNeed = $true }
            Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Completed '$($app.Name)'."
            $okCount++
        } else {
            Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Failed '$($app.Name)' (ExitCode: $code)."
            $failCount++
        }
    }

    Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Batch complete: $okCount installed, $skipCount skipped (up-to-date), $failCount failed."
    return [PSCustomObject]@{ Installed = $okCount; Skipped = $skipCount; Failed = $failCount; RebootRequired = $rebootNeed }
}

function Invoke-WinForgeUpgradeAll {
    if (-not (Test-WinForgeWinget)) {
        Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message "Winget is not available."
        return $false
    }
    Write-WinForgeLog -Component "Apps" -Message "Upgrading all eligible installed packages via Winget..."
    $proc = Start-Process -FilePath "winget.exe" -ArgumentList @("upgrade", "--all", "--silent", "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity") -Wait -PassThru -NoNewWindow
    Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Winget upgrade finished (ExitCode: $($proc.ExitCode))."
    return ($proc.ExitCode -eq 0)
}
