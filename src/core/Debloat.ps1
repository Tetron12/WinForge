# WinForge Debloat & AI Control - Appx Removal, Provisioned Cleanup, OneDrive & Windows AI Purge

function Initialize-WinForgeAppxModule {
    <# Ensures Windows Appx cmdlets are loaded under both Windows PowerShell 5.1 and PowerShell 7+. #>
    if (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue) { return $true }
    if ($PSVersionTable.PSEdition -eq 'Core') {
        try {
            Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue -ErrorAction Stop
            return ($null -ne (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue))
        } catch { }
    }
    return $false
}

function Get-WinForgeInstalledAppxSet {
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try {
        if (Initialize-WinForgeAppxModule) {
            Get-AppxPackage -ErrorAction SilentlyContinue | ForEach-Object { $null = $set.Add($_.Name) }
            if (Test-WinForgeAdmin) {
                try {
                    if (-not (Get-Command Get-AppxProvisionedPackage -ErrorAction SilentlyContinue) -and $PSVersionTable.PSEdition -eq 'Core') {
                        Import-Module Dism -UseWindowsPowerShell -WarningAction SilentlyContinue -ErrorAction SilentlyContinue
                    }
                    Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | ForEach-Object { $null = $set.Add($_.DisplayName) }
                } catch {
                    Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Provisioned Appx query skipped: $($_.Exception.Message)"
                }
            }
        } elseif ($PSVersionTable.PSEdition -eq 'Core') {
            $names = & powershell.exe -NoProfile -NonInteractive -Command "Get-AppxPackage -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name" 2>$null
            foreach ($n in $names) { if (-not [string]::IsNullOrWhiteSpace($n)) { $null = $set.Add($n.Trim()) } }
        }
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Installed Appx scan failed: $($_.Exception.Message)"
    }
    return $set
}

function Remove-WinForgeAppxPackages {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$PackageIds
    )

    if (-not $PackageIds -or $PackageIds.Count -eq 0) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "No Appx packages selected."
        return 0
    }

    $isAdmin = Test-WinForgeAdmin
    $hasNativeAppx = Initialize-WinForgeAppxModule
    if ($hasNativeAppx -and $isAdmin -and $PSVersionTable.PSEdition -eq 'Core' -and -not (Get-Command Get-AppxProvisionedPackage -ErrorAction SilentlyContinue)) {
        try { Import-Module Dism -UseWindowsPowerShell -WarningAction SilentlyContinue -ErrorAction SilentlyContinue } catch { }
    }
    $removed = 0

    foreach ($pkgId in $PackageIds) {
        try {
            Write-WinForgeLog -Component "Debloat" -Message "Removing Appx package: $pkgId"
            if (-not $hasNativeAppx -and $PSVersionTable.PSEdition -eq 'Core') {
                $safePkg = $pkgId -replace "'", "''"
                $allFlag = if ($isAdmin) { "-AllUsers" } else { "" }
                $cmdText = "`$pkgs = @(Get-AppxPackage -Name '$safePkg' $allFlag -ErrorAction SilentlyContinue); `$cnt = 0; foreach (`$p in `$pkgs) { try { Remove-AppxPackage -Package `$p.PackageFullName $allFlag -ErrorAction Stop; `$cnt++ } catch { } }; Write-Output `$cnt"
                $outCnt = (& powershell.exe -NoProfile -NonInteractive -Command $cmdText 2>$null | Select-Object -Last 1)
                $parsedCnt = 0
                if ([int]::TryParse("$outCnt", [ref]$parsedCnt)) { $removed += $parsedCnt }
                continue
            }
            $userPkgs = if ($isAdmin) {
                @(Get-AppxPackage -Name $pkgId -AllUsers -ErrorAction SilentlyContinue)
            } else {
                @(Get-AppxPackage -Name $pkgId -ErrorAction SilentlyContinue)
            }
            foreach ($p in $userPkgs) {
                if (-not $p -or -not $p.PackageFullName) { continue }
                try {
                    if ($isAdmin) {
                        Remove-AppxPackage -Package $p.PackageFullName -AllUsers -ErrorAction Stop
                    } else {
                        Remove-AppxPackage -Package $p.PackageFullName -ErrorAction Stop
                    }
                    $removed++
                } catch {
                    Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Could not remove $($p.PackageFullName): $($_.Exception.Message)"
                }
            }

            if ($isAdmin -and (Get-Command Get-AppxProvisionedPackage -ErrorAction SilentlyContinue)) {
                $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -eq $pkgId })
                foreach ($pv in $prov) {
                    if ($pv -and $pv.PackageName) {
                        Remove-AppxProvisionedPackage -Online -PackageName $pv.PackageName -ErrorAction SilentlyContinue | Out-Null
                    }
                }
            }
        } catch {
            Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Could not fully remove $pkgId`: $($_.Exception.Message)"
        }
    }

    Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Debloat pass complete. Processed $($PackageIds.Count) targets ($removed package instances removed)."
    return $removed
}

function Test-WinForgeOneDrivePresent {
    <# Checks whether Microsoft OneDrive client is active/installed rather than removed/blocked by policy. #>
    try {
        $pol = Get-ItemProperty "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive" -ErrorAction SilentlyContinue
        if ($pol -and $pol.DisableFileSyncNGSC -eq 1) { return $false }
        if (Get-Process -Name "OneDrive" -ErrorAction SilentlyContinue) { return $true }
        foreach ($exe in @(
            (Join-Path $env:LOCALAPPDATA "Microsoft\OneDrive\OneDrive.exe"),
            (Join-Path $env:ProgramFiles "Microsoft OneDrive\OneDrive.exe"),
            (Join-Path ${env:ProgramFiles(x86)} "Microsoft OneDrive\OneDrive.exe")
        )) {
            if ($exe -and (Test-Path -LiteralPath $exe)) { return $true }
        }
        $hkcu = Get-ItemProperty "HKCU:\Software\Microsoft\OneDrive" -ErrorAction SilentlyContinue
        if ($hkcu -and ($hkcu.Version -or $hkcu.CurrentVersionPath -or $hkcu.UserFolder)) { return $true }
    } catch { }
    return $false
}

function Invoke-WinForgeOneDriveUninstall {
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Administrator rights required to uninstall OneDrive cleanly."
        return $false
    }

    try {
        Write-WinForgeLog -Component "Debloat" -Message "Stopping OneDrive and running uninstaller..."
        Get-Process -Name "OneDrive" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        $setup64 = Join-Path $env:SystemRoot "SysWOW64\OneDriveSetup.exe"
        $setup32 = Join-Path $env:SystemRoot "System32\OneDriveSetup.exe"
        $uninstaller = if (Test-Path $setup64) { $setup64 } elseif (Test-Path $setup32) { $setup32 } else { "" }

        $odExitCode = 0
        if ($uninstaller) {
            $odProc = Start-Process -FilePath $uninstaller -ArgumentList "/uninstall" -Wait -PassThru -NoNewWindow
            if ($odProc) { $odExitCode = [int]$odProc.ExitCode }
            if ($odExitCode -notin @(0, 3010, 1641)) {
                Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "OneDrive uninstaller exited with code $odExitCode."
            }
        }

        # Prevent OneDrive from auto-reinstalling and hide from Explorer sidebar
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive" -Name "DisableFileSyncNGSC" -Value 1 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}" -Name "System.IsPinnedToNameSpaceTree" -Value 0 -Type "DWord"

        if ($odExitCode -notin @(0, 3010, 1641) -and (Test-WinForgeOneDrivePresent)) {
            Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "OneDrive appears still present after uninstaller exit code $odExitCode."
            return $false
        }
        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "OneDrive removed and disabled via policy."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "OneDrive removal failed: $($_.Exception.Message)"
        return $false
    }
}

function Invoke-WinForgeRestoreOneDrive {
    <# Clears OneDrive policy blocks, restores Explorer sidebar pin, and runs OneDrive installer. #>
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Administrator rights required to restore OneDrive policies."
        return $false
    }

    try {
        $odPol = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive"
        if (Test-Path -LiteralPath $odPol) {
            Remove-ItemProperty -LiteralPath $odPol -Name "DisableFileSyncNGSC" -ErrorAction SilentlyContinue
        }
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}" -Name "System.IsPinnedToNameSpaceTree" -Value 1 -Type "DWord"

        $setup64 = Join-Path $env:SystemRoot "SysWOW64\OneDriveSetup.exe"
        $setup32 = Join-Path $env:SystemRoot "System32\OneDriveSetup.exe"
        $installer = if (Test-Path $setup64) { $setup64 } elseif (Test-Path $setup32) { $setup32 } else { "" }
        if ($installer) {
            Start-Process -FilePath $installer -ArgumentList "/silent" -Wait -NoNewWindow
        } elseif (Get-Command Invoke-WinForgeWingetInstallById -ErrorAction SilentlyContinue) {
            $null = Invoke-WinForgeWingetInstallById -RawId "Microsoft.OneDrive" -DisplayName "OneDrive"
        }

        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "OneDrive policy cleared and installer completed."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "OneDrive restore failed: $($_.Exception.Message)"
        return $false
    }
}

function Test-WinForgeEdgePresent {
    <# Checks whether Microsoft Edge browser binaries or Edge Stable AppX package are installed. #>
    try {
        foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
            if (-not $base) { continue }
            $appDir = Join-Path $base "Microsoft\Edge\Application"
            if ((Test-Path -LiteralPath $appDir) -and (Test-Path -LiteralPath (Join-Path $appDir "msedge.exe"))) {
                return $true
            }
        }
        if (Initialize-WinForgeAppxModule) {
            if (Get-AppxPackage -Name "Microsoft.MicrosoftEdge.Stable" -ErrorAction SilentlyContinue) { return $true }
        }
    } catch { }
    return $false
}

function Invoke-WinForgeEdgeUninstall {
    <# Removes Microsoft Edge via native setup.exe --force-uninstall (he3als/EdgeRemover pattern) while keeping WebView2 intact. #>
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Administrator rights required to uninstall Microsoft Edge cleanly."
        return $false
    }

    try {
        Write-WinForgeLog -Component "Debloat" -Message "Stopping Microsoft Edge processes (preserving WebView2) and unlocking uninstaller..."
        foreach ($procName in @("msedge", "MicrosoftEdgeUpdate")) {
            Get-Process -Name $procName -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        }

        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdateDev" -Name "AllowUninstall" -Value 1 -Type "DWord"

        $setupExe = $null
        foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
            if (-not $base) { continue }
            $edgeAppRoot = Join-Path $base "Microsoft\Edge\Application"
            if (Test-Path -LiteralPath $edgeAppRoot) {
                $found = Get-ChildItem -LiteralPath $edgeAppRoot -Filter "setup.exe" -File -Recurse -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
                if ($found) { $setupExe = $found.FullName; break }
            }
        }

        $edgeExitCode = 0
        if ($setupExe -and (Test-Path -LiteralPath $setupExe)) {
            $edgeProc = Start-Process -FilePath $setupExe -ArgumentList "--uninstall --system-level --verbose-logging --force-uninstall" -Wait -PassThru -NoNewWindow
            if ($edgeProc) { $edgeExitCode = [int]$edgeProc.ExitCode }
            # Chromium setup.exe returns 0 or 19 on successful uninstall, 3010/1641 on reboot-pending
            if ($edgeExitCode -notin @(0, 19, 3010, 1641)) {
                Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Edge uninstaller exited with code $edgeExitCode."
            }
        }

        if (Initialize-WinForgeAppxModule) {
            foreach ($ep in @(Get-AppxPackage -Name "Microsoft.MicrosoftEdge.Stable" -AllUsers -ErrorAction SilentlyContinue)) {
                if ($ep -and $ep.PackageFullName) {
                    Remove-AppxPackage -Package $ep.PackageFullName -AllUsers -ErrorAction SilentlyContinue
                }
            }
        }

        # Block automatic re-push via EdgeUpdate policy and remove desktop shortcuts
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Microsoft\EdgeUpdate" -Name "DoNotUpdateToEdgeWithChromium" -Value 1 -Type "DWord"
        $desktopLinks = @()
        if ($env:PUBLIC) { $desktopLinks += (Join-Path $env:PUBLIC "Desktop\Microsoft Edge.lnk") }
        $userDesktop = [Environment]::GetFolderPath("Desktop")
        if ($userDesktop) { $desktopLinks += (Join-Path $userDesktop "Microsoft Edge.lnk") }
        foreach ($lnk in $desktopLinks) {
            if ($lnk -and (Test-Path -LiteralPath $lnk)) { Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue }
        }

        if ($edgeExitCode -notin @(0, 19, 3010, 1641) -and (Test-WinForgeEdgePresent)) {
            Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "Microsoft Edge appears still installed after uninstaller exit code $edgeExitCode."
            return $false
        }
        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Microsoft Edge uninstalled (WebView2 runtime preserved)."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "Microsoft Edge removal failed: $($_.Exception.Message)"
        return $false
    }
}

function Invoke-WinForgeRestoreEdge {
    <# Clears Edge block policies and reinstalls Microsoft Edge cleanly via Winget. #>
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Administrator rights required to restore Microsoft Edge policies."
        return $false
    }
    try {
        $euPath = "HKLM:\SOFTWARE\Microsoft\EdgeUpdate"
        if (Test-Path -LiteralPath $euPath) {
            Remove-ItemProperty -LiteralPath $euPath -Name "DoNotUpdateToEdgeWithChromium" -ErrorAction SilentlyContinue
        }
        $euDevPath = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdateDev"
        if (Test-Path -LiteralPath $euDevPath) {
            Remove-ItemProperty -LiteralPath $euDevPath -Name "AllowUninstall" -ErrorAction SilentlyContinue
        }
        if (Get-Command Invoke-WinForgeWingetInstallById -ErrorAction SilentlyContinue) {
            $code = Invoke-WinForgeWingetInstallById -RawId "Microsoft.Edge" -DisplayName "Microsoft Edge"
            if (-not (Test-WinForgeWingetSuccessCode -ExitCode ([int]$code))) {
                Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Edge Winget reinstall exited with code $code."
                return $false
            }
        }
        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Microsoft Edge policies cleared and browser restored."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "Microsoft Edge restore failed: $($_.Exception.Message)"
        return $false
    }
}

function Test-WinForgeDefenderActive {
    <# Checks whether Windows Defender Antivirus real-time protection or WinDefend service is currently active. #>
    try {
        if (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) {
            $st = Get-MpComputerStatus -ErrorAction SilentlyContinue
            if ($st) { return [bool]$st.RealTimeProtectionEnabled }
        }
        $pol = Get-ItemProperty "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender" -ErrorAction SilentlyContinue
        if ($pol -and $pol.DisableAntiSpyware -eq 1) {
            $rtPol = Get-ItemProperty "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection" -ErrorAction SilentlyContinue
            if ($rtPol -and $rtPol.DisableRealtimeMonitoring -eq 1) { return $false }
        }
        $svc = Get-Service -Name "WinDefend" -ErrorAction SilentlyContinue
        return ($svc -and $svc.Status -eq "Running")
    } catch { }
    return $true
}

function Test-WinForgeDefenderTamperProtected {
    <# Returns true when Windows Security Tamper Protection is currently turned ON. #>
    try {
        if (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) {
            $st = Get-MpComputerStatus -ErrorAction SilentlyContinue
            if ($st) { return [bool]$st.IsTamperProtected }
        }
    } catch { }
    return $false
}

function Invoke-WinForgeDisableDefender {
    <# Disables Windows Defender protection & SmartScreen using documented PowerShell and Group Policy settings. #>
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Administrator rights required to configure Windows Defender policies."
        return $false
    }

    try {
        if (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) {
            $st = Get-MpComputerStatus -ErrorAction SilentlyContinue
            if ($st -and $st.IsTamperProtected) {
                Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Windows Security Tamper Protection is ON. Turn off Tamper Protection in Windows Security settings first if real-time protection stays active."
            }
        }

        if (Get-Command Set-MpPreference -ErrorAction SilentlyContinue) {
            try {
                Set-MpPreference -DisableRealtimeMonitoring $true -DisableBehaviorMonitoring $true -DisableBlockAtFirstSeen $true -DisableIOAVProtection $true -DisableScriptScanning $true -DisableArchiveScanning $true -ErrorAction Stop
            } catch {
                Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Set-MpPreference was partially blocked (Tamper Protection may be active): $($_.Exception.Message)"
            }
        }

        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender" -Name "DisableAntiSpyware" -Value 1 -Type "DWord"
        $rtKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection"
        foreach ($name in @("DisableRealtimeMonitoring", "DisableBehaviorMonitoring", "DisableOnAccessProtection", "DisableScanOnDownload")) {
            Set-WinForgeRegistryValue -Path $rtKey -Name $name -Value 1 -Type "DWord"
        }
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications" -Name "DisableNotifications" -Value 1 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System" -Name "EnableSmartScreen" -Value 0 -Type "DWord"

        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Windows Defender policies & SmartScreen disable configuration applied."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "Windows Defender configuration failed: $($_.Exception.Message)"
        return $false
    }
}

function Invoke-WinForgeEnableDefender {
    <# Re-enables Windows Defender real-time protection, SmartScreen, and clears WinForge disable policies. #>
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Administrator rights required to restore Windows Defender policies."
        return $false
    }

    try {
        $polKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender"
        if (Test-Path -LiteralPath $polKey) {
            Remove-ItemProperty -LiteralPath $polKey -Name "DisableAntiSpyware" -ErrorAction SilentlyContinue
        }
        $rtKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection"
        if (Test-Path -LiteralPath $rtKey) {
            foreach ($name in @("DisableRealtimeMonitoring", "DisableBehaviorMonitoring", "DisableOnAccessProtection", "DisableScanOnDownload")) {
                Remove-ItemProperty -LiteralPath $rtKey -Name $name -ErrorAction SilentlyContinue
            }
        }
        $notifKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications"
        if (Test-Path -LiteralPath $notifKey) {
            Remove-ItemProperty -LiteralPath $notifKey -Name "DisableNotifications" -ErrorAction SilentlyContinue
        }
        $sysKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System"
        if (Test-Path -LiteralPath $sysKey) {
            Remove-ItemProperty -LiteralPath $sysKey -Name "EnableSmartScreen" -ErrorAction SilentlyContinue
        }

        if (Get-Command Set-MpPreference -ErrorAction SilentlyContinue) {
            try {
                Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableBlockAtFirstSeen $false -DisableIOAVProtection $false -DisableScriptScanning $false -DisableArchiveScanning $false -ErrorAction Stop
            } catch {
                Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Set-MpPreference restore was partially restricted: $($_.Exception.Message)"
            }
        }
        try {
            $svc = Get-Service -Name "WinDefend" -ErrorAction SilentlyContinue
            if ($svc -and $svc.Status -ne "Running") { Start-Service -Name "WinDefend" -ErrorAction Stop }
        } catch {
            Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Could not start WinDefend service: $($_.Exception.Message)"
        }

        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Windows Defender protections and SmartScreen restored."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "Windows Defender restore failed: $($_.Exception.Message)"
        return $false
    }
}

function Test-WinForgeXboxPresent {
    <# Checks whether any Xbox gaming Appx packages are installed. #>
    param([System.Collections.Generic.HashSet[string]]$InstalledSet = $null)
    $targets = @("Microsoft.GamingApp", "Microsoft.XboxApp", "Microsoft.XboxGameOverlay", "Microsoft.XboxGamingOverlay", "Microsoft.XboxIdentityProvider", "Microsoft.XboxSpeechToTextOverlay", "Microsoft.Xbox.TCUI")
    if ($InstalledSet) {
        foreach ($t in $targets) { if ($InstalledSet.Contains($t)) { return $true } }
        return $false
    }
    try {
        if (Initialize-WinForgeAppxModule) {
            foreach ($t in $targets) {
                if (Get-AppxPackage -Name $t -ErrorAction SilentlyContinue) { return $true }
            }
        } else {
            $appxSet = Get-WinForgeInstalledAppxSet
            foreach ($t in $targets) { if ($appxSet.Contains($t)) { return $true } }
        }
    } catch { }
    return $false
}

function Invoke-WinForgeXboxUninstall {
    <# Removes Xbox gaming Appx packages and disables Xbox Game Bar / GameDVR. #>
    $targets = @("Microsoft.GamingApp", "Microsoft.XboxApp", "Microsoft.XboxGameOverlay", "Microsoft.XboxGamingOverlay", "Microsoft.XboxIdentityProvider", "Microsoft.XboxSpeechToTextOverlay", "Microsoft.Xbox.TCUI")
    $removed = [int](Remove-WinForgeAppxPackages -PackageIds $targets)
    try {
        Set-WinForgeRegistryValue -Path "HKCU:\System\GameConfigStore" -Name "GameDVR_Enabled" -Value 0 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR" -Name "AppCaptureEnabled" -Value 0 -Type "DWord"
        if (Test-WinForgeAdmin) {
            Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR" -Name "AllowGameDVR" -Value 0 -Type "DWord"
        }
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Xbox GameDVR policy update partially failed: $($_.Exception.Message)"
    }
    Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Xbox apps and Game Bar cleanup finished ($removed package instances removed)."
    return $true
}

function Invoke-WinForgeRestoreXbox {
    <# Re-enables Xbox Game Bar / GameDVR policies and restores core Xbox Gaming App packages. #>
    try {
        Set-WinForgeRegistryValue -Path "HKCU:\System\GameConfigStore" -Name "GameDVR_Enabled" -Value 1 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR" -Name "AppCaptureEnabled" -Value 1 -Type "DWord"
        if (Test-WinForgeAdmin) {
            $dvrPol = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR"
            if (Test-Path -LiteralPath $dvrPol) {
                Remove-ItemProperty -LiteralPath $dvrPol -Name "AllowGameDVR" -ErrorAction SilentlyContinue
            }
        }
        if (Get-Command Invoke-WinForgeWingetInstallById -ErrorAction SilentlyContinue) {
            $null = Invoke-WinForgeWingetInstallById -RawId "msstore:9MV0B5HZVK9Z" -DisplayName "Xbox"
            $null = Invoke-WinForgeWingetInstallById -RawId "msstore:9NZKPSTSNW4P" -DisplayName "Xbox Game Bar"
        }
        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Xbox Game Bar policies and core packages restored."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "Xbox restore failed: $($_.Exception.Message)"
        return $false
    }
}

function Get-WinForgeCacheCleanupTargets {
    <# Returns structured safe Windows junk/cache cleanup targets (Temp, WU, Delivery Optimization, WER, D3DSCache, Thumbnails). #>
    param([bool]$IsAdmin = (Test-WinForgeAdmin))

    $targets = @()
    $wfTemp = (Get-WinForgeTempDir).TrimEnd('\')
    if (-not [string]::IsNullOrWhiteSpace($env:TEMP)) {
        $targets += [PSCustomObject]@{ Label = "User Temp"; Path = $env:TEMP; Filter = ""; ExcludePath = $wfTemp; ServiceName = ""; AdminOnly = $false }
    }
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $targets += [PSCustomObject]@{ Label = "WER Report Queue (User)"; Path = (Join-Path $env:LOCALAPPDATA "Microsoft\Windows\WER\ReportQueue"); Filter = ""; ExcludePath = ""; ServiceName = ""; AdminOnly = $false }
        $targets += [PSCustomObject]@{ Label = "WER Report Archive (User)"; Path = (Join-Path $env:LOCALAPPDATA "Microsoft\Windows\WER\ReportArchive"); Filter = ""; ExcludePath = ""; ServiceName = ""; AdminOnly = $false }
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
        if ($ExcludePath -and ($item.FullName.TrimEnd('\') -ieq $ExcludePath.TrimEnd('\'))) { continue }
        try {
            Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
            $cleared++
        } catch { }
    }
    return $cleared
}

function Invoke-WinForgePostCacheCleanup {
    <# Clears stale Temp, Windows Update, Delivery Optimization, WER, DirectX D3DSCache, and Explorer thumbnail caches safely. #>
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
        Write-WinForgeLog -Level "OK" -Component "Cleanup" -Message "Post-setup cache cleanup finished ($removed items cleared across Temp, WU, DO, WER, D3DSCache, Thumbnails)."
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
