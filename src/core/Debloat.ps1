# WinForge Debloat & AI Control - Appx Removal, Provisioned Cleanup, OneDrive & Windows AI Purge

function Initialize-WinForgeAppxModule {
    <# Ensures Windows Appx cmdlets are loaded under both Windows PowerShell 5.1 and PowerShell 7+. #>
    if (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue) { return $true }
    if ($PSVersionTable.PSEdition -eq 'Core') {
        try {
            Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue -ErrorAction Stop
            return ($null -ne (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue))
        } catch { <# Appx module compat shim may fail on stripped Windows images #> $null = $_ }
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
        [string[]]$PackageIds,
        [ref]$RemovedPackageIds = $null,
        [ref]$FailedPackageIds = $null
    )

    if (-not $PackageIds -or $PackageIds.Count -eq 0) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "No Appx packages selected."
        return 0
    }

    $isAdmin = Test-WinForgeAdmin
    $hasNativeAppx = Initialize-WinForgeAppxModule
    if ($hasNativeAppx -and $isAdmin -and $PSVersionTable.PSEdition -eq 'Core' -and -not (Get-Command Get-AppxProvisionedPackage -ErrorAction SilentlyContinue)) {
        try { Import-Module Dism -UseWindowsPowerShell -WarningAction SilentlyContinue -ErrorAction SilentlyContinue } catch { <# Dism compat shim optional #> $null = $_ }
    }
    $removed = 0
    $removedIds = New-Object System.Collections.Generic.List[string]
    $failedIds = New-Object System.Collections.Generic.List[string]

    foreach ($pkgId in $PackageIds) {
        $pkgFailed = $false
        $pkgRemovedCount = 0
        try {
            Write-WinForgeLog -Component "Debloat" -Message "Removing Appx package: $pkgId"
            if (-not $hasNativeAppx -and $PSVersionTable.PSEdition -eq 'Core') {
                $safePkg = $pkgId -replace "'", "''"
                $allFlag = if ($isAdmin) { "-AllUsers" } else { "" }
                $cmdText = "`$pkgs = @(Get-AppxPackage -Name '$safePkg' $allFlag -ErrorAction SilentlyContinue); `$cnt = 0; `$err = 0; foreach (`$p in `$pkgs) { try { Remove-AppxPackage -Package `$p.PackageFullName $allFlag -ErrorAction Stop; `$cnt++ } catch { `$err++; Write-Verbose `$_.Exception.Message } }; Write-Output (`"`$cnt|`$err`")"
                $outRes = (& powershell.exe -NoProfile -NonInteractive -Command $cmdText 2>$null | Select-Object -Last 1)
                $parts = "$outRes" -split '\|'
                $parsedCnt = 0; $parsedErr = 0
                if ($parts.Count -ge 1 -and [int]::TryParse($parts[0], [ref]$parsedCnt)) {
                    $removed += $parsedCnt
                    $pkgRemovedCount += $parsedCnt
                }
                if ($parts.Count -ge 2 -and [int]::TryParse($parts[1], [ref]$parsedErr) -and $parsedErr -gt 0) {
                    $pkgFailed = $true
                }
                if ($pkgFailed) { $null = $failedIds.Add($pkgId) }
                elseif ($pkgRemovedCount -gt 0) { $null = $removedIds.Add($pkgId) }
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
                    $pkgRemovedCount++
                } catch {
                    $pkgFailed = $true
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
            $pkgFailed = $true
            Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Could not fully remove $pkgId`: $($_.Exception.Message)"
        }
        if ($pkgFailed) { $null = $failedIds.Add($pkgId) }
        elseif ($pkgRemovedCount -gt 0) { $null = $removedIds.Add($pkgId) }
    }

    if ($RemovedPackageIds) { $RemovedPackageIds.Value = @($removedIds) }
    if ($FailedPackageIds) { $FailedPackageIds.Value = @($failedIds) }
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
    } catch { <# Treat inaccessible OneDrive registry key as absent #> $null = $_ }
    return $false
}

function Invoke-WinForgeOneDriveUninstall {
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Administrator rights required to uninstall OneDrive cleanly."
        return $false
    }

    try {
        Write-WinForgeLog -Component "Debloat" -Message "Stopping OneDrive and running uninstaller..."
        foreach ($odProcName in @("OneDrive", "OneDriveStandaloneUpdater", "FileCoAuth")) {
            Get-Process -Name $odProcName -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        }
        $odCandidates = @(
            (Join-Path $env:SystemRoot "SysWOW64\OneDriveSetup.exe"),
            (Join-Path $env:SystemRoot "System32\OneDriveSetup.exe")
        )
        if ($env:LOCALAPPDATA) {
            $localOdRoot = Join-Path $env:LOCALAPPDATA "Microsoft\OneDrive"
            if (Test-Path -LiteralPath $localOdRoot) {
                $localSetups = @(Get-ChildItem -LiteralPath $localOdRoot -Filter "OneDriveSetup.exe" -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
                foreach ($ls in $localSetups) { $odCandidates += $ls.FullName }
            }
        }
        $uninstaller = ($odCandidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1)

        $odExitCode = 0
        if ($uninstaller) {
            $odProc = Start-Process -FilePath $uninstaller -ArgumentList "/uninstall" -Wait -PassThru -NoNewWindow
            if ($odProc) { $odExitCode = [int]$odProc.ExitCode }
            if ($odExitCode -notin @(0, 3010, 1641)) {
                Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "OneDrive uninstaller exited with code $odExitCode."
            }
        }

        if (Initialize-WinForgeAppxModule) {
            $null = Remove-WinForgeAppxPackages -PackageIds @("Microsoft.OneDriveSync", "Microsoft.OneDrive")
        }

        # Prevent OneDrive from auto-reinstalling and hide from Explorer sidebar (32 & 64-bit)
        if ($odExitCode -notin @(0, 3010, 1641) -and (Test-WinForgeOneDrivePresent)) {
            Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "OneDrive appears still present after uninstaller exit code $odExitCode; skipping leftover deletion to avoid corrupting installation."
            return $false
        }
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive" -Name "DisableFileSyncNGSC" -Value 1 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}" -Name "System.IsPinnedToNameSpaceTree" -Value 0 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Classes\WOW6432Node\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}" -Name "System.IsPinnedToNameSpaceTree" -Value 0 -Type "DWord"

        if (Get-Command Invoke-WinForgeDeepLeftoverCleanup -ErrorAction SilentlyContinue) {
            $null = Invoke-WinForgeDeepLeftoverCleanup -OneDrive
        }
        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "OneDrive removed and disabled via policy."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "OneDrive removal failed: $($_.Exception.Message)"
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
    } catch { <# Treat failed Edge Appx probe as absent #> $null = $_ }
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
            foreach ($edgePkgName in @("Microsoft.MicrosoftEdge.Stable", "Microsoft.MicrosoftEdgeDevToolsClient")) {
                foreach ($ep in @(Get-AppxPackage -Name $edgePkgName -AllUsers -ErrorAction SilentlyContinue)) {
                    if ($ep -and $ep.PackageFullName) {
                        Remove-AppxPackage -Package $ep.PackageFullName -AllUsers -ErrorAction SilentlyContinue
                    }
                }
            }
        }

        if ($edgeExitCode -notin @(0, 19, 3010, 1641) -and (Test-WinForgeEdgePresent)) {
            Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "Microsoft Edge appears still installed after uninstaller exit code $edgeExitCode; skipping leftover deletion to avoid corrupting installation."
            return $false
        }

        # Block automatic re-push via EdgeUpdate policies and clean leftovers (preserving WebView2 & EdgeUpdate updater)
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Microsoft\EdgeUpdate" -Name "DoNotUpdateToEdgeWithChromium" -Value 1 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate" -Name "InstallDefault" -Value 0 -Type "DWord"
        if (Get-Command Invoke-WinForgeDeepLeftoverCleanup -ErrorAction SilentlyContinue) {
            $null = Invoke-WinForgeDeepLeftoverCleanup -Edge
        }
        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Microsoft Edge uninstalled (WebView2 runtime and EdgeUpdate updater preserved)."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "Microsoft Edge removal failed: $($_.Exception.Message)"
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
    } catch { <# Assume Defender is active when service probe fails #> $null = $_ }
    return $true
}

function Test-WinForgeDefenderTamperProtected {
    <# Returns true when Windows Security Tamper Protection is currently turned ON. #>
    try {
        if (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) {
            $st = Get-MpComputerStatus -ErrorAction SilentlyContinue
            if ($st) { return [bool]$st.IsTamperProtected }
        }
    } catch { <# Defender status cmdlet unavailable or denied #> $null = $_ }
    return $false
}

function Invoke-WinForgeDisableDefender {
    <# Disables Windows Defender protection & SmartScreen using documented PowerShell and Group Policy settings. #>
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Administrator rights required to configure Windows Defender policies."
        return $false
    }

    try {
        $tamperProtected = $false
        $mpPrefBlocked = $false
        if (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) {
            $st = Get-MpComputerStatus -ErrorAction SilentlyContinue
            if ($st -and $st.IsTamperProtected) {
                $tamperProtected = $true
                Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Windows Security Tamper Protection is ON. Turn off Tamper Protection in Windows Security settings first if real-time protection stays active."
            }
        }

        if (Get-Command Set-MpPreference -ErrorAction SilentlyContinue) {
            try {
                Set-MpPreference -DisableRealtimeMonitoring $true -DisableBehaviorMonitoring $true -DisableBlockAtFirstSeen $true -DisableIOAVProtection $true -DisableScriptScanning $true -DisableArchiveScanning $true -MAPSReporting Disabled -SubmitSamplesConsent NeverSend -ErrorAction Stop
            } catch {
                $mpPrefBlocked = $true
                Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Set-MpPreference was partially blocked (Tamper Protection may be active): $($_.Exception.Message)"
            }
        }

        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender" -Name "DisableAntiSpyware" -Value 1 -Type "DWord"
        $rtKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection"
        foreach ($name in @("DisableRealtimeMonitoring", "DisableBehaviorMonitoring", "DisableOnAccessProtection", "DisableScanOnDownload")) {
            Set-WinForgeRegistryValue -Path $rtKey -Name $name -Value 1 -Type "DWord"
        }
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet" -Name "SpynetReporting" -Value 0 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet" -Name "SubmitSamplesConsent" -Value 2 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications" -Name "DisableNotifications" -Value 1 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System" -Name "EnableSmartScreen" -Value 0 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System" -Name "ShellSmartScreenLevel" -Value "Off" -Type "String"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\AppHost" -Name "EnableWebContentEvaluation" -Value 0 -Type "DWord"

        if (Get-Command Invoke-WinForgeDeepLeftoverCleanup -ErrorAction SilentlyContinue) {
            $null = Invoke-WinForgeDeepLeftoverCleanup -Defender
        }

        if ($tamperProtected -and $mpPrefBlocked) {
            Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Windows Defender policies & SmartScreen settings were written, but Tamper Protection blocked live protection changes."
            return $false
        }
        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Windows Defender policies & SmartScreen disable configuration applied."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "Windows Defender configuration failed: $($_.Exception.Message)"
        return $false
    }
}

function Test-WinForgeXboxPresent {
    <# Checks whether any Xbox gaming Appx packages are installed. #>
    param([System.Collections.Generic.HashSet[string]]$InstalledSet = $null)
    $targets = @("Microsoft.GamingApp", "Microsoft.GamingServices", "Microsoft.XboxApp", "Microsoft.XboxGameOverlay", "Microsoft.XboxGamingOverlay", "Microsoft.XboxIdentityProvider", "Microsoft.XboxSpeechToTextOverlay", "Microsoft.Xbox.TCUI")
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
    } catch { <# Treat failed Xbox Appx probe as absent #> $null = $_ }
    return $false
}

function Invoke-WinForgeXboxUninstall {
    <# Removes Xbox gaming Appx packages, disables Game Bar / GameDVR, services, tasks, and cleans leftovers. #>
    $targets = @("Microsoft.GamingApp", "Microsoft.GamingServices", "Microsoft.XboxApp", "Microsoft.XboxGameOverlay", "Microsoft.XboxGamingOverlay", "Microsoft.XboxIdentityProvider", "Microsoft.XboxSpeechToTextOverlay", "Microsoft.Xbox.TCUI", "Microsoft.XboxLiveGames", "Microsoft.XboxGameCallableUI")
    $removed = [int](Remove-WinForgeAppxPackages -PackageIds $targets)
    try {
        Set-WinForgeRegistryValue -Path "HKCU:\System\GameConfigStore" -Name "GameDVR_Enabled" -Value 0 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR" -Name "AppCaptureEnabled" -Value 0 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Microsoft\Windows\GameDVR" -Name "UseNexusForGameBarEnabled" -Value 0 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Microsoft\GameBar" -Name "ShowStartupPanel" -Value 0 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Microsoft\GameBar" -Name "UseNexusForGameBarEnabled" -Value 0 -Type "DWord"
        if (Test-WinForgeAdmin) {
            Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR" -Name "AllowGameDVR" -Value 0 -Type "DWord"
        }
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Debloat" -Message "Xbox GameDVR policy update partially failed: $($_.Exception.Message)"
    }
    if (Get-Command Invoke-WinForgeDeepLeftoverCleanup -ErrorAction SilentlyContinue) {
        Write-WinForgeLog -Level "INFO" -Component "Debloat" -Message "Disabling Xbox background services (including XboxGipSvc, which is used by wireless Xbox controllers)."
        $null = Invoke-WinForgeDeepLeftoverCleanup -Xbox
    }
    Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "Xbox apps and Game Bar cleanup finished ($removed package instances removed)."
    return $true
}
