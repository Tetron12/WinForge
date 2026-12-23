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

function ConvertFrom-WinForgeWingetTable {
    <# Parses Winget table output (list/search) using header column alignment and version-safe token filtering. #>
    param([object[]]$Lines)

    $results = @()
    if (-not $Lines -or $Lines.Count -eq 0) { return $results }

    $sawSep = $false
    $headerLine = ""
    foreach ($ln in $Lines) {
        $txt = [string]$ln
        if ($txt -match '^\s*-{5,}') {
            $sawSep = $true
            break
        }
        if (-not [string]::IsNullOrWhiteSpace($txt)) {
            $headerLine = $txt
        }
    }

    $idColHint = -1
    if ($sawSep -and $headerLine) {
        $cols = [regex]::Matches($headerLine, '\S+(?:\s\S+)*')
        if ($cols.Count -ge 2) {
            $idColHint = $cols[1].Index
        }
    }

    $pastHeader = (-not $sawSep)
    $tokenPattern = '(?<=\s)([A-Za-z0-9_+-]+\.[A-Za-z0-9_.+-]+|9[A-Z0-9]{11}|XP[A-Z0-9]{12})(?=\s|$)'
    foreach ($ln in $Lines) {
        $s = [string]$ln
        if ($sawSep -and -not $pastHeader) {
            if ($s -match '^\s*-{5,}') { $pastHeader = $true }
            continue
        }
        if ([string]::IsNullOrWhiteSpace($s)) { continue }

        $matchesFound = [regex]::Matches($s, $tokenPattern)
        if ($matchesFound.Count -eq 0) { continue }

        $candidates = @()
        foreach ($m in $matchesFound) {
            $tok = $m.Groups[1].Value
            # Skip numeric/dotted version strings such as 26.06, v1.9.37, 21.0.13.1+2, or 2027.1.0
            if ($tok -cmatch '^v?\d+(?:\.\d+)+(?:[+-].*)?$') { continue }
            $twoSpacesBefore = ($m.Index -ge 2 -and $s.Substring($m.Index - 2, 2) -eq '  ')
            $dist = if ($idColHint -ge 0) { [Math]::Abs($m.Index - $idColHint) } else { 0 }
            $candidates += [PSCustomObject]@{
                Token           = $tok
                Index           = $m.Index
                Length          = $m.Length
                TwoSpacesBefore = $twoSpacesBefore
                Distance        = $dist
            }
        }
        if ($candidates.Count -eq 0) { continue }

        $picked = if ($idColHint -ge 0) {
            $candidates | Sort-Object @{ Expression = { $_.Distance } }, @{ Expression = { -not $_.TwoSpacesBefore } }, @{ Expression = { $_.Index } } | Select-Object -First 1
        } else {
            $candidates | Sort-Object @{ Expression = { -not $_.TwoSpacesBefore } }, @{ Expression = { $_.Index } } | Select-Object -First 1
        }

        $nameText = $s.Substring(0, $picked.Index).Trim()
        $tailText = $s.Substring($picked.Index + $picked.Length).Trim()
        $verText = ""
        if ($tailText -match '^([^\s]+)') { $verText = $Matches[1].Trim() }

        $results += [PSCustomObject]@{
            Name    = $nameText
            Id      = $picked.Token
            Version = $verText
        }
    }
    return $results
}

function Get-WinForgeInstalledWingetIds {
    $installed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not (Test-WinForgeWinget)) { return $installed }

    $prevEnc = $null
    try {
        try {
            $prevEnc = [Console]::OutputEncoding
            [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        } catch { }
        $raw = & winget.exe list --accept-source-agreements --disable-interactivity 2>$null
        foreach ($row in (ConvertFrom-WinForgeWingetTable -Lines $raw)) {
            if ($row -and $row.Id) { $null = $installed.Add($row.Id) }
        }
    } catch { }
    finally {
        if ($prevEnc) { try { [Console]::OutputEncoding = $prevEnc } catch { } }
    }
    return $installed
}

function Get-WinForgeInstalledWingetPackageObjects {
    <# Parses installed Winget packages into Name/Id objects so non-catalog PC apps can be imported into profiles. #>
    $results = @()
    if (-not (Test-WinForgeWinget)) { return $results }
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $prevEnc = $null
    try {
        try {
            $prevEnc = [Console]::OutputEncoding
            [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        } catch { }
        $raw = & winget.exe list --source winget --accept-source-agreements --disable-interactivity 2>$null
        foreach ($row in (ConvertFrom-WinForgeWingetTable -Lines $raw)) {
            if ($row -and $row.Name -and $row.Id -and ($row.Id -cmatch '\.') -and $seen.Add($row.Id)) {
                $results += [PSCustomObject]@{ Name = $row.Name; Id = $row.Id }
            }
        }
    } catch { }
    finally {
        if ($prevEnc) { try { [Console]::OutputEncoding = $prevEnc } catch { } }
    }
    return $results
}

function Test-WinForgeWingetSourceFresh {
    <# Returns true when Winget local source index was refreshed within the last MaxAgeHours. #>
    param([int]$MaxAgeHours = 12)
    try {
        $dbPath = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState\Microsoft.Winget.Source_8wekyb3d8bbwe\installed.db"
        if (Test-Path -LiteralPath $dbPath) {
            return (([DateTime]::UtcNow - (Get-Item -LiteralPath $dbPath).LastWriteTimeUtc).TotalHours -lt $MaxAgeHours)
        }
    } catch { }
    return $false
}

function Enable-WinForgeFastWingetNetwork {
    <# Switches Winget from throttled Delivery Optimization (do) to fast WinINet downloads when unset/default. #>
    try {
        $localState = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState"
        if (-not (Test-Path -LiteralPath $localState)) { return $false }
        $settingsPath = Join-Path $localState "settings.json"
        if (-not (Test-Path -LiteralPath $settingsPath)) {
            $payload = [ordered]@{
                '$schema' = "https://aka.ms/winget-settings.schema.json"
                network   = [ordered]@{ downloader = "wininet" }
            }
            [System.IO.File]::WriteAllText($settingsPath, ($payload | ConvertTo-Json -Depth 4), [System.Text.UTF8Encoding]::new($false))
            return $true
        }
        $raw = [System.IO.File]::ReadAllText($settingsPath, [System.Text.Encoding]::UTF8)
        $cleanJson = [regex]::Replace($raw, '(?m)^\s*//.*$', '')
        $obj = $cleanJson | ConvertFrom-Json -ErrorAction Stop
        if (-not $obj) { return $false }
        $curDl = ""
        if ($obj.PSObject.Properties["network"] -and $obj.network -and $obj.network.PSObject.Properties["downloader"]) {
            $curDl = [string]$obj.network.downloader
        }
        if ([string]::IsNullOrWhiteSpace($curDl) -or ($curDl -in @("default", "do"))) {
            if (-not $obj.PSObject.Properties["network"] -or -not $obj.network) {
                $obj | Add-Member -MemberType NoteProperty -Name "network" -Value ([PSCustomObject]@{ downloader = "wininet" }) -Force
            } else {
                $obj.network | Add-Member -MemberType NoteProperty -Name "downloader" -Value "wininet" -Force
            }
            [System.IO.File]::WriteAllText($settingsPath, ($obj | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
            return $true
        }
        return $true
    } catch {
        return $false
    }
}

function Test-WinForgeWingetPackageInstalled {
    <# Verifies that a package is genuinely installed (fast Uninstall registry lookup first, then Winget fallback). #>
    param(
        [Parameter(Mandatory = $true)][string]$RawId,
        [string]$ExpectedName = ""
    )

    $target = Resolve-WinForgeWingetTarget -RawId $RawId
    if (-not $target.PackageId) { return $false }

    $nameCandidates = @()
    if (-not [string]::IsNullOrWhiteSpace($ExpectedName)) {
        $nameCandidates += $ExpectedName.Trim()
    }
    if ($target.PackageId -eq "Google.Chrome" -and ($nameCandidates -notcontains "Google Chrome")) {
        $nameCandidates += "Google Chrome"
    }
    if ($nameCandidates.Count -gt 0) {
        foreach ($regRoot in @(
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
            "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
            "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
        )) {
            try {
                foreach ($entry in @(Get-ItemProperty $regRoot -ErrorAction SilentlyContinue)) {
                    $dn = if ($entry.PSObject.Properties["DisplayName"]) { [string]$entry.DisplayName } else { "" }
                    $keyName = if ($entry.PSObject.Properties["PSChildName"]) { [string]$entry.PSChildName } else { "" }
                    if ($keyName -and ($keyName -ieq $target.PackageId)) { return $true }
                    if (-not $dn) { continue }
                    foreach ($cand in $nameCandidates) {
                        $esc = [regex]::Escape($cand)
                        if ($dn -ieq $cand -or $dn -imatch "^$esc\s+(?:v?\d|\()") { return $true }
                    }
                }
            } catch { }
        }
    }

    $prevEnc = $null
    try {
        try {
            $prevEnc = [Console]::OutputEncoding
            [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        } catch { }
        $raw = & winget.exe list --id $target.PackageId --exact --accept-source-agreements --disable-interactivity 2>$null
        foreach ($row in (ConvertFrom-WinForgeWingetTable -Lines $raw)) {
            if ($row -and $row.Id -and ($row.Id -ieq $target.PackageId)) {
                return $true
            }
        }
    } catch { }
    finally {
        if ($prevEnc) { try { [Console]::OutputEncoding = $prevEnc } catch { } }
    }

    return $false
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
    <# Runs winget.exe without buffer deadlocks, streams live download progress to UI, and logs meaningful summary lines. #>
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
        $baseProgLabel = if ($sync -and $sync["PendingProgressState"] -and $sync["PendingProgressState"].Label) { [string]$sync["PendingProgressState"].Label } else { $Label }
        $lastProgTick = [DateTime]::UtcNow
        $lastLiveMetric = ""
        while (-not $proc.WaitForExit(200)) {
            if ($sync -and $sync["CancelSetupRequested"]) {
                try { $proc.Kill(); $null = $proc.WaitForExit(1000) } catch { }
                Write-WinForgeLog -Level "WARN" -Component "Winget" -Message "[$Label] Cancelled active winget process."
                return -1073741510
            }
            if ($sync -and $sync["Form"] -and (([DateTime]::UtcNow - $lastProgTick).TotalMilliseconds -ge 450) -and (Test-Path -LiteralPath $outPath)) {
                $lastProgTick = [DateTime]::UtcNow
                try {
                    $fs = [System.IO.File]::Open($outPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                    try {
                        $len = $fs.Length
                        if ($len -gt 0) {
                            $readLen = [int][Math]::Min(1024, $len)
                            $null = $fs.Seek($len - $readLen, [System.IO.SeekOrigin]::Begin)
                            $buf = New-Object byte[] $readLen
                            $n = $fs.Read($buf, 0, $readLen)
                            $tailTxt = [System.Text.Encoding]::UTF8.GetString($buf, 0, $n)
                            $metric = ""
                            foreach ($seg in ($tailTxt -split "[\r\n]+")) {
                                $tSeg = $seg.Trim()
                                if ($tSeg -match '(\d+(?:\.\d+)?\s*(?:KB|MB|GB|B)\s*/\s*\d+(?:\.\d+)?\s*(?:KB|MB|GB|B))') {
                                    $metric = $Matches[1]
                                } elseif ($tSeg -match '(\d{1,3}%)') {
                                    $metric = $Matches[1]
                                }
                            }
                            if ($metric -and ($metric -ne $lastLiveMetric)) {
                                $lastLiveMetric = $metric
                                $psCur = if ($sync["PendingProgressState"]) { $sync["PendingProgressState"] } else { $null }
                                if ($psCur) {
                                    $sync["PendingProgressState"] = @{
                                        IsDeterminate = [bool]$psCur.IsDeterminate
                                        IsBusy        = $true
                                        Current       = [int]$psCur.Current
                                        Total         = [int]$psCur.Total
                                        Label         = "$baseProgLabel ($metric)"
                                        Dirty         = $true
                                    }
                                }
                            }
                        }
                    } finally { $fs.Dispose() }
                } catch { }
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
    <# Installs a single normalized Winget ID with automatic scope fallback and transient retry. Returns Winget exit code. #>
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
    $baseArgs = @("install", "--id", $target.PackageId, "--exact") + $target.SourceArgs
    $tailArgs = @("--silent", "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity")
    $args = $baseArgs + $scopeArgs + $tailArgs

    Write-WinForgeLog -Component "Apps" -Message "Installing '$label' via Winget ($($target.PackageId))..."
    $code = Invoke-WinForgeWingetCommand -ArgumentList $args -Label $label

    # If a forced --scope (user/machine) had no applicable installer (0x8A15002B), retry cleanly without --scope
    if ($scopeArgs.Count -gt 0 -and ($code -in @(-1978335189, -1978335212, -1978335216)) -and (-not ($sync -and $sync["CancelSetupRequested"]))) {
        Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "'$label' did not match scope '$effectiveScope' (ExitCode: $code). Retrying with default scope..."
        $code = Invoke-WinForgeWingetCommand -ArgumentList ($baseArgs + $tailArgs) -Label $label -LogSummary
    } elseif ((-not (Test-WinForgeWingetSuccessCode -ExitCode $code)) -and ($code -ne -1978335212) -and (-not ($sync -and $sync["CancelSetupRequested"]))) {
        # Retry once automatically on transient network/installer lock failures
        Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "Transient failure installing '$label' (ExitCode: $code). Retrying once..."
        Start-Sleep -Seconds 2
        $code = Invoke-WinForgeWingetCommand -ArgumentList $args -Label $label -LogSummary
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
    $null = Enable-WinForgeFastWingetNetwork

    $installedSet = $null
    if ($sync -and $sync["InstalledWingetSet"] -and $sync["InstalledWingetScanTime"]) {
        try {
            if (([DateTime]::UtcNow - [DateTime]$sync["InstalledWingetScanTime"]).TotalSeconds -lt 120) {
                $installedSet = $sync["InstalledWingetSet"]
            }
        } catch { }
    }
    if (-not $installedSet) {
        Write-WinForgeLog -Component "Apps" -Message "Scanning installed packages to skip existing apps..."
        $installedSet = Get-WinForgeInstalledWingetIds
        if ($sync) {
            $sync["InstalledWingetSet"] = $installedSet
            $sync["InstalledWingetScanTime"] = [DateTime]::UtcNow
        }
    }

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
            $verifiedInstalled = Test-WinForgeWingetPackageInstalled -RawId $app.WingetId -ExpectedName $app.Name
            if ($verifiedInstalled) {
                if ($code -eq -1978335189 -or $code -eq -1978335135) {
                    Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Skipped '$($app.Name)' ($($target.PackageId)) - already installed."
                    $skipCount++
                    $skippedNames += [string]$app.Name
                } else {
                    if ($code -eq 3010 -or $code -eq 1641) { $rebootNeed = $true }
                    Write-WinForgeLog -Level "OK" -Component "Apps" -Message "Completed '$($app.Name)'."
                    $okCount++
                    $installedNames += [string]$app.Name
                    Invoke-WinForgePostAppConfig -App $app
                }
            } else {
                $diag = Get-WinForgeWingetFailureReason -ExitCode ([int]$code)
                $verifyMsg = "Installer exited ($code) but '$($app.Name)' was not detected after install."
                Write-WinForgeLog -Level "ERROR" -Component "Apps" -Message $verifyMsg
                $failCount++
                $failedNames += [string]$app.Name
                $failedIds += [string]$id
                $failureDetails += [PSCustomObject]@{
                    Name      = [string]$app.Name
                    WingetId  = [string]$app.WingetId
                    ExitCode  = [int]$code
                    ReasonKey = [string]$diag.ReasonKey
                    Reason    = $verifyMsg
                }
            }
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
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "Failed to refresh PATH from registry: $($_.Exception.Message)"
    }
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
                } catch {
                    Write-WinForgeLog -Level "WARN" -Component "Apps" -Message "Clink autorun configuration failed: $($_.Exception.Message)"
                }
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
    $prevEnc = $null
    try {
        try {
            $prevEnc = [Console]::OutputEncoding
            [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        } catch { }
        $raw = & winget.exe search --query ($Query.Trim()) --source winget --accept-source-agreements --disable-interactivity 2>$null
        foreach ($row in (ConvertFrom-WinForgeWingetTable -Lines $raw)) {
            if ($row -and $row.Name -and $row.Id) {
                $results += $row
                if ($results.Count -ge $Limit) { break }
            }
        }
    } catch { }
    finally {
        if ($prevEnc) { try { [Console]::OutputEncoding = $prevEnc } catch { } }
    }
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
