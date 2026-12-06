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
                } catch { }
            }
        } elseif ($PSVersionTable.PSEdition -eq 'Core') {
            $names = & powershell.exe -NoProfile -NonInteractive -Command "Get-AppxPackage -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name" 2>$null
            foreach ($n in $names) { if (-not [string]::IsNullOrWhiteSpace($n)) { $null = $set.Add($n.Trim()) } }
        }
    } catch { }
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
    $removed = 0

    foreach ($pkgId in $PackageIds) {
        try {
            Write-WinForgeLog -Component "Debloat" -Message "Removing Appx package: $pkgId"
            if (-not $hasNativeAppx -and $PSVersionTable.PSEdition -eq 'Core') {
                $safePkg = $pkgId -replace "'", "''"
                $allFlag = if ($isAdmin) { "-AllUsers" } else { "" }
                $cmdText = "Get-AppxPackage -Name '$safePkg' $allFlag -ErrorAction SilentlyContinue | Remove-AppxPackage $allFlag -ErrorAction SilentlyContinue"
                & powershell.exe -NoProfile -NonInteractive -Command $cmdText 2>$null | Out-Null
                $removed++
                continue
            }
            $userPkgs = if ($isAdmin) {
                Get-AppxPackage -Name $pkgId -AllUsers -ErrorAction SilentlyContinue
            } else {
                Get-AppxPackage -Name $pkgId -ErrorAction SilentlyContinue
            }
            foreach ($p in $userPkgs) {
                if ($isAdmin) {
                    $p | Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
                } else {
                    $p | Remove-AppxPackage -ErrorAction SilentlyContinue
                }
                $removed++
            }

            if ($isAdmin) {
                $prov = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -eq $pkgId }
                foreach ($pv in $prov) {
                    $pv | Remove-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Out-Null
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

        if ($uninstaller) {
            Start-Process -FilePath $uninstaller -ArgumentList "/uninstall" -Wait -NoNewWindow
        }

        # Prevent OneDrive from auto-reinstalling and hide from Explorer sidebar
        Set-WinForgeRegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive" -Name "DisableFileSyncNGSC" -Value 1 -Type "DWord"
        Set-WinForgeRegistryValue -Path "HKCU:\Software\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}" -Name "System.IsPinnedToNameSpaceTree" -Value 0 -Type "DWord"

        Write-WinForgeLog -Level "OK" -Component "Debloat" -Message "OneDrive removed and disabled via policy."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Debloat" -Message "OneDrive removal failed: $($_.Exception.Message)"
        return $false
    }
}
