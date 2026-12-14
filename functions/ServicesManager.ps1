# WinForge Windows Services Manager & System Maintenance Engine

function Get-WinForgeServicesBackupPath {
    $dir = Get-WinForgeTempDir -SubFolder "backups"
    return (Join-Path $dir "services_snapshot.json")
}

function Save-WinForgeServiceOriginalMode {
    <# Persists each service's initial StartMode once before WinForge modifies it so defaults can be restored cleanly. #>
    param(
        [Parameter(Mandatory = $true)][string]$ServiceName,
        [Parameter(Mandatory = $true)][string]$OriginalMode
    )
    if ([string]::IsNullOrWhiteSpace($ServiceName) -or [string]::IsNullOrWhiteSpace($OriginalMode)) { return }
    try {
        $path = Get-WinForgeServicesBackupPath
        $map = @{}
        if (Test-Path -LiteralPath $path) {
            $raw = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            if ($raw) {
                foreach ($p in $raw.PSObject.Properties) { $map[$p.Name] = [string]$p.Value }
            }
        }
        if (-not $map.ContainsKey($ServiceName)) {
            $map[$ServiceName] = $OriginalMode
            $json = $map | ConvertTo-Json -Depth 4
            [System.IO.File]::WriteAllText($path, $json, [System.Text.UTF8Encoding]::new($false))
        }
    } catch { }
}

function Get-WinForgeServiceItems {
    <# Scans configured Windows optional services for live status and startup mode. #>
    $results = @()
    if (-not ($sync -and $sync.configs -and $sync.configs.services)) { return $results }

    $liveByName = @{}
    try {
        $cimSvcs = Get-CimInstance Win32_Service -ErrorAction Stop
        foreach ($cs in $cimSvcs) {
            if ($cs.Name) { $liveByName[$cs.Name] = $cs }
        }
    } catch {
        try {
            foreach ($gs in (Get-Service -ErrorAction SilentlyContinue)) {
                $sm = try { [string]$gs.StartType } catch { "Unknown" }
                if ($sm -eq "Automatic") { $sm = "Auto" }
                $liveByName[$gs.Name] = [PSCustomObject]@{
                    Name        = $gs.Name
                    DisplayName = $gs.DisplayName
                    State       = [string]$gs.Status
                    StartMode   = $sm
                }
            }
        } catch { }
    }

    foreach ($svcDef in $sync.configs.services) {
        $live = $liveByName[$svcDef.Name]
        $present = ($null -ne $live)
        $rawMode = if ($present -and $live.StartMode) { [string]$live.StartMode } else { "Absent" }
        $normMode = switch ($rawMode) {
            "Auto"      { "Automatic" }
            "Automatic" { "Automatic" }
            "Manual"    { "Manual" }
            "Disabled"  { "Disabled" }
            default     { $rawMode }
        }
        $stateText = if ($present -and $live.State) { [string]$live.State } else { "Absent" }
        $results += [PSCustomObject]@{
            Name           = [string]$svcDef.Name
            DisplayName    = if ($present -and $live.DisplayName) { [string]$live.DisplayName } else { [string]$svcDef.DisplayName }
            Category       = [string]$svcDef.Category
            TargetMode     = [string]$svcDef.TargetMode
            Recommendation = [string]$svcDef.Recommendation
            DescKey        = [string]$svcDef.DescKey
            Present        = $present
            IsRunning      = ($stateText -eq "Running")
            StateText      = $stateText
            StartMode      = $normMode
        }
    }
    return $results
}

function Set-WinForgeServiceStartMode {
    <# Changes a Windows service StartupType safely (recording pre-WinForge StartMode) and stops it when disabling. #>
    param(
        [Parameter(Mandatory = $true)][string]$ServiceName,
        [Parameter(Mandatory = $true)][ValidateSet("Automatic", "Manual", "Disabled")][string]$StartMode,
        [switch]$IgnoreMissing
    )

    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Services" -Message "Administrator rights required to change service '$ServiceName'."
        return $false
    }

    try {
        $cim = try { Get-CimInstance Win32_Service -Filter "Name='$($ServiceName -replace "'", "''")'" -ErrorAction Stop } catch { $null }
        $orig = ""
        if ($cim) {
            $orig = switch ([string]$cim.StartMode) { "Auto" { "Automatic" } default { [string]$cim.StartMode } }
        } else {
            $gs = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
            if (-not $gs) {
                if ($IgnoreMissing) {
                    Write-WinForgeLog -Level "INFO" -Component "Services" -Message "Skipped optional service '$ServiceName' (not present on this system)."
                    return $true
                }
                Write-WinForgeLog -Level "WARN" -Component "Services" -Message "Service '$ServiceName' not present on this Windows build."
                return $false
            }
            $orig = try { [string]$gs.StartType } catch { "" }
        }
        if ($orig -in @("Automatic", "Manual", "Disabled")) {
            Save-WinForgeServiceOriginalMode -ServiceName $ServiceName -OriginalMode $orig
        }
        Set-Service -Name $ServiceName -StartupType $StartMode -ErrorAction Stop
        if ($StartMode -eq "Disabled") {
            $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
            if ($svc -and $svc.Status -eq "Running") {
                try { Stop-Service -Name $ServiceName -Force -ErrorAction SilentlyContinue } catch { }
            }
        }
        Write-WinForgeLog -Level "OK" -Component "Services" -Message "Set service '$ServiceName' startup mode to '$StartMode'."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Services" -Message "Failed to update service '$ServiceName': $($_.Exception.Message)"
        return $false
    }
}

function Restore-WinForgeServicesSnapshot {
    <# Restores previously modified Windows services back to their pre-WinForge StartMode snapshot. #>
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Services" -Message "Administrator rights required to restore service startup defaults."
        return $false
    }
    $path = Get-WinForgeServicesBackupPath
    if (-not (Test-Path -LiteralPath $path)) {
        Write-WinForgeLog -Level "WARN" -Component "Services" -Message "No Windows service snapshot found yet."
        return $false
    }
    try {
        $raw = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $restored = 0
        foreach ($p in $raw.PSObject.Properties) {
            if ($p.Value -in @("Automatic", "Manual", "Disabled")) {
                if (Set-WinForgeServiceStartMode -ServiceName $p.Name -StartMode ([string]$p.Value) -IgnoreMissing) { $restored++ }
            }
        }
        Write-WinForgeLog -Level "OK" -Component "Services" -Message "Restored startup modes for $restored services from snapshot."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Services" -Message "Service snapshot restore failed: $($_.Exception.Message)"
        return $false
    }
}

function Test-WinForgeSystemHealthNeeded {
    <# Runs fast DISM /CheckHealth (~1s) to detect whether deep DISM RestoreHealth + SFC repair is actually needed. #>
    if (-not (Test-WinForgeAdmin)) { return $false }
    try {
        $out = (& dism.exe /Online /Cleanup-Image /CheckHealth 2>&1) -join " "
        if ($LASTEXITCODE -ne 0) { return $true }
        if ($out -match 'repairable|corrupted|component store corruption') { return $true }
        return $false
    } catch {
        return $false
    }
}

function Invoke-WinForgeMaintenanceTask {
    <# Runs built-in Windows maintenance repairs (SystemHealth DISM/SFC, WingetReset, or NetworkFlush) cleanly. #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet("SystemHealth", "WingetReset", "NetworkFlush")]
        [string]$TaskKind
    )

    try {
        switch ($TaskKind) {
            "SystemHealth" {
                if (-not (Test-WinForgeAdmin)) {
                    Write-WinForgeLog -Level "WARN" -Component "Maintenance" -Message "Administrator rights required for DISM and SFC system repair."
                    return $false
                }
                Write-WinForgeLog -Component "Maintenance" -Message "Running DISM /Online /Cleanup-Image /RestoreHealth..."
                $dismOut = & dism.exe /Online /Cleanup-Image /RestoreHealth 2>&1
                $dismCode = $LASTEXITCODE
                if ($dismCode -ne 0) {
                    Write-WinForgeLog -Level "WARN" -Component "Maintenance" -Message "DISM exited with code $dismCode."
                } else {
                    Write-WinForgeLog -Level "OK" -Component "Maintenance" -Message "DISM image repair completed."
                }
                Write-WinForgeLog -Component "Maintenance" -Message "Running sfc /scannow..."
                $null = & sfc.exe /scannow 2>&1
                $sfcCode = $LASTEXITCODE
                $sfcLvl = if ($sfcCode -eq 0) { "OK" } else { "WARN" }
                Write-WinForgeLog -Level $sfcLvl -Component "Maintenance" -Message "SFC system file verification finished (ExitCode: $sfcCode)."
                return ($dismCode -eq 0 -and $sfcCode -eq 0)
            }
            "WingetReset" {
                if (-not (Test-WinForgeWinget)) {
                    $null = Resolve-WinForgeAutoWinget
                }
                if (-not (Test-WinForgeWinget)) {
                    Write-WinForgeLog -Level "ERROR" -Component "Maintenance" -Message "Winget is not available to reset."
                    return $false
                }
                Write-WinForgeLog -Component "Maintenance" -Message "Resetting and updating Winget package sources..."
                $null = Invoke-WinForgeWingetCommand -ArgumentList @("source", "reset", "--force", "--disable-interactivity") -Label "WingetReset" -LogSummary
                $code = Invoke-WinForgeWingetCommand -ArgumentList @("source", "update", "--disable-interactivity") -Label "WingetSourceUpdate" -LogSummary
                $wgLvl = if ($code -eq 0) { "OK" } else { "WARN" }
                Write-WinForgeLog -Level $wgLvl -Component "Maintenance" -Message "Winget sources reset and refreshed (ExitCode: $code)."
                return ($code -eq 0)
            }
            "NetworkFlush" {
                Write-WinForgeLog -Component "Maintenance" -Message "Flushing DNS resolver cache..."
                $null = & ipconfig.exe /flushdns 2>&1
                $ipCode = $LASTEXITCODE
                $wsCode = 0
                if (Test-WinForgeAdmin) {
                    Write-WinForgeLog -Component "Maintenance" -Message "Resetting Winsock catalog..."
                    $null = & netsh.exe winsock reset 2>&1
                    $wsCode = $LASTEXITCODE
                }
                $netOk = ($ipCode -eq 0 -and $wsCode -eq 0)
                $netLvl = if ($netOk) { "OK" } else { "WARN" }
                Write-WinForgeLog -Level $netLvl -Component "Maintenance" -Message "DNS cache & network stack reset finished (ipconfig=$ipCode, netsh=$wsCode)."
                return $netOk
            }
        }
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Maintenance" -Message "Maintenance task '$TaskKind' failed: $($_.Exception.Message)"
        return $false
    }
    return $false
}

function Invoke-WinForgeSmartMaintenance {
    <# Automatically runs Winget repair/reset or DISM+SFC only when health checks detect a problem, then flushes DNS cache. #>
    param(
        [switch]$DryRun,
        [switch]$SkipSystemImageCheck
    )

    $wingetFixed = $false
    $sysFixed = $false
    $dnsFlushed = $false

    $wgOk = if (Get-Command Test-WinForgeWinget -ErrorAction SilentlyContinue) { Test-WinForgeWinget } else { $true }
    $hasNet = if (Get-Command Test-WinForgeInternetConnection -ErrorAction SilentlyContinue) { Test-WinForgeInternetConnection } else { $true }
    $wgFresh = if ($wgOk -and (Get-Command Test-WinForgeWingetSourceFresh -ErrorAction SilentlyContinue)) { Test-WinForgeWingetSourceFresh -MaxAgeHours 12 } else { $wgOk }
    if (-not $wgOk -or ((-not $wgFresh) -and $hasNet)) {
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [SmartMaint] Winget repair/source reset needed (Ready=$wgOk, Fresh=$wgFresh)"
            $wingetFixed = $true
        } else {
            Write-WinForgeLog -Component "Maintenance" -Message "Smart Maintenance: refreshing or repairing Winget..."
            $wingetFixed = [bool](Invoke-WinForgeMaintenanceTask -TaskKind "WingetReset")
        }
    } else {
        Write-WinForgeLog -Level "INFO" -Component "Maintenance" -Message "Smart Maintenance: Winget is healthy; source reset skipped."
    }

    if (-not $SkipSystemImageCheck) {
        if (-not (Test-WinForgeAdmin)) {
            Write-WinForgeLog -Level "INFO" -Component "Maintenance" -Message "Smart Maintenance: skipping DISM/SFC image check (admin rights required)."
        } elseif ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [SmartMaint] Fast DISM /CheckHealth -> run RestoreHealth + SFC only if corruption detected"
        } elseif (Test-WinForgeSystemHealthNeeded) {
            Write-WinForgeLog -Level "WARN" -Component "Maintenance" -Message "Smart Maintenance: image health issue detected; running DISM + SFC repair..."
            $sysFixed = [bool](Invoke-WinForgeMaintenanceTask -TaskKind "SystemHealth")
        } else {
            Write-WinForgeLog -Level "INFO" -Component "Maintenance" -Message "Smart Maintenance: Windows component store is healthy; DISM RestoreHealth & SFC skipped."
        }
    }

    if ($DryRun) {
        Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [SmartMaint] Clear DNS resolver cache (ipconfig /flushdns)"
        $dnsFlushed = $true
    } else {
        try {
            if (Get-Command Clear-DnsClientCache -ErrorAction SilentlyContinue) { Clear-DnsClientCache -ErrorAction SilentlyContinue }
            $null = & ipconfig.exe /flushdns 2>$null
            $dnsFlushed = ($LASTEXITCODE -eq 0)
        } catch { }
    }

    return [PSCustomObject]@{
        Success        = $true
        WingetRepaired = $wingetFixed
        SystemRepaired = $sysFixed
        DnsFlushed     = $dnsFlushed
    }
}
