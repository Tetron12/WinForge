# WinForge Tweaks & DNS Engine - Live Registry Scanner, Reversible Apply/Revert, DNS Switcher

function Convert-WinForgeRegValue {
    param(
        [string]$ValueText,
        [string]$ValueType
    )

    $t = if ($ValueType) { $ValueType.ToLowerInvariant() } else { "dword" }
    switch ($t) {
        "dword" {
            if ($ValueText -match '^0x([0-9A-Fa-f]+)$') {
                return [int][Convert]::ToInt32($Matches[1], 16)
            }
            return [int]$ValueText
        }
        "qword" {
            if ($ValueText -match '^0x([0-9A-Fa-f]+)$') {
                return [long][Convert]::ToInt64($Matches[1], 16)
            }
            return [long]$ValueText
        }
        "binary" {
            $parts = ($ValueText -split '[\s,]+') | Where-Object { $_ -ne "" }
            $bytes = New-Object byte[] $parts.Count
            for ($i = 0; $i -lt $parts.Count; $i++) {
                $bytes[$i] = [Convert]::ToByte($parts[$i], 16)
            }
            return ,$bytes
        }
        default {
            return [string]$ValueText
        }
    }
}

function Get-WinForgePsRegType {
    param([string]$ValueType)
    $t = if ($ValueType) { $ValueType.ToLowerInvariant() } else { "dword" }
    switch ($t) {
        "dword"        { return "DWord" }
        "qword"        { return "QWord" }
        "string"       { return "String" }
        "expandstring" { return "ExpandString" }
        "binary"       { return "Binary" }
        default        { return "DWord" }
    }
}

function Test-WinForgeTweakState {
    param([Parameter(Mandatory = $true)]$Tweak)

    if (-not $Tweak.Registry -or $Tweak.Registry.Count -eq 0) {
        return "Custom"
    }

    $allMatch = $true
    foreach ($r in $Tweak.Registry) {
        $path = [string]$r.Path
        $name = [string]$r.Name
        $applyRaw = [string]$r.ApplyValue
        if (-not $path) {
            $allMatch = $false
            break
        }
        $exists = Test-Path -LiteralPath $path
        if ($applyRaw -eq "<delete>") {
            if ($exists) { $allMatch = $false; break }
            continue
        }
        if ($applyRaw -eq "<deletevalue>" -or $applyRaw -eq "<RemoveEntry>") {
            if (-not $exists) { continue }
            try {
                $item = Get-ItemProperty -LiteralPath $path -ErrorAction Stop
                $propName = if ($name -eq "(Default)") { "(default)" } else { $name }
                if ($item.PSObject.Properties[$propName]) { $allMatch = $false; break }
                continue
            } catch {
                continue
            }
        }
        if (-not $exists) {
            $allMatch = $false
            break
        }
        try {
            $item = Get-ItemProperty -LiteralPath $path -ErrorAction Stop
            $propName = if ($name -eq "(Default)") { "(default)" } else { $name }
            $prop = $item.PSObject.Properties[$propName]
            if (-not $prop) {
                $allMatch = $false
                break
            }
            $expected = Convert-WinForgeRegValue -ValueText $applyRaw -ValueType ([string]$r.Type)
            $actual = $prop.Value
            if ($expected -is [byte[]]) {
                if (-not ($actual -is [byte[]]) -or ([BitConverter]::ToString($actual) -ne [BitConverter]::ToString($expected))) {
                    $allMatch = $false
                    break
                }
            } else {
                if ("$actual" -ne "$expected") {
                    $allMatch = $false
                    break
                }
            }
        } catch {
            $allMatch = $false
            break
        }
    }

    if ($allMatch) { return "Applied" }
    return "Default"
}

function Invoke-WinForgeTweak {
    param(
        [Parameter(Mandatory = $true)]$Tweak,
        [ValidateSet("Apply", "Revert")]
        [string]$Action = "Apply"
    )

    $isAdmin = Test-WinForgeAdmin
    $needsAdmin = $false
    if ($Tweak.Registry) {
        foreach ($r in $Tweak.Registry) {
            if ($r.Path -match '^HKLM:|^HKCR:|\\Policies\\') { $needsAdmin = $true; break }
        }
    }

    if ($needsAdmin -and -not $isAdmin) {
        Write-WinForgeLog -Level "WARN" -Component "Tweaks" -Message "Skipped '$($Tweak.Title)' (Administrator rights required)."
        return $false
    }

    try {
        if ($Tweak.Registry) {
            foreach ($r in $Tweak.Registry) {
                $path = [string]$r.Path
                $name = [string]$r.Name
                $targetRaw = if ($Action -eq "Apply") { [string]$r.ApplyValue } else { [string]$r.DefaultValue }

                if ([string]::IsNullOrWhiteSpace($path) -or [string]::IsNullOrWhiteSpace($name)) { continue }

                if ($targetRaw -eq "<delete>") {
                    if (Test-Path -LiteralPath $path) {
                        Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
                    }
                    continue
                }
                if ($targetRaw -eq "<deletevalue>" -or $targetRaw -eq "<RemoveEntry>") {
                    if (Test-Path -LiteralPath $path) {
                        Remove-ItemProperty -LiteralPath $path -Name $name -Force -ErrorAction SilentlyContinue
                    }
                    continue
                }

                $typedVal = Convert-WinForgeRegValue -ValueText $targetRaw -ValueType ([string]$r.Type)
                $regType = Get-WinForgePsRegType -ValueType ([string]$r.Type)
                Set-WinForgeRegistryValue -Path $path -Name $name -Value $typedVal -Type $regType
            }
        }

        $scripts = if ($Action -eq "Apply") { $Tweak.ApplyScript } else { $Tweak.UndoScript }
        if ($scripts) {
            foreach ($code in $scripts) {
                if (-not [string]::IsNullOrWhiteSpace($code)) {
                    $sb = [scriptblock]::Create($code)
                    & $sb
                }
            }
        }

        Write-WinForgeLog -Level "OK" -Component "Tweaks" -Message "$Action succeeded: $($Tweak.Title)"
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Tweaks" -Message "$Action failed for '$($Tweak.Title)': $($_.Exception.Message)"
        return $false
    }
}

function Invoke-WinForgePhysicalAdaptersDns {
    <# Applies a named DNS profile or resets active physical network adapters back to DHCP. #>
    param(
        [string]$ProviderName = "",
        [switch]$Reset
    )

    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "DNS" -Message "Administrator rights required to modify network adapter DNS."
        return $false
    }

    $dnsCfg = $null
    if (-not $Reset) {
        $dnsCfg = $sync.configs.dns.PSObject.Properties[$ProviderName].Value
        if (-not $dnsCfg) {
            Write-WinForgeLog -Level "ERROR" -Component "DNS" -Message "Unknown DNS provider: $ProviderName"
            return $false
        }
    }

    try {
        $adapters = Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq "Up" -and -not $_.Virtual }
        if (-not $adapters) {
            Write-WinForgeLog -Level "WARN" -Component "DNS" -Message "No active physical network adapters found."
            return $false
        }
        foreach ($ad in $adapters) {
            if ($Reset) {
                Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ResetServerAddresses -ErrorAction SilentlyContinue
                Write-WinForgeLog -Level "OK" -Component "DNS" -Message "Reset DNS to DHCP on '$($ad.Name)'."
            } else {
                $addrs4 = @($dnsCfg.Primary, $dnsCfg.Secondary) | Where-Object { $_ }
                $addrs6 = @($dnsCfg.Primary6, $dnsCfg.Secondary6) | Where-Object { $_ }
                $allAddrs = @($addrs4) + @($addrs6)
                if ($allAddrs.Count -gt 0) {
                    Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ServerAddresses $allAddrs -ErrorAction SilentlyContinue
                    if ($dnsCfg.DohTemplate -and (Get-Command Add-DnsClientDohServerAddress -ErrorAction SilentlyContinue)) {
                        foreach ($dAddr in $allAddrs) {
                            try {
                                $existingDoh = Get-DnsClientDohServerAddress -ServerAddress $dAddr -ErrorAction SilentlyContinue
                                if ($existingDoh) {
                                    Set-DnsClientDohServerAddress -ServerAddress $dAddr -DohTemplate $dnsCfg.DohTemplate -AllowFallbackToUdp $true -AutoUpgrade $true -ErrorAction SilentlyContinue | Out-Null
                                } else {
                                    Add-DnsClientDohServerAddress -ServerAddress $dAddr -DohTemplate $dnsCfg.DohTemplate -AllowFallbackToUdp $true -AutoUpgrade $true -ErrorAction SilentlyContinue | Out-Null
                                }
                            } catch { }
                        }
                    }
                }
                Write-WinForgeLog -Level "OK" -Component "DNS" -Message "Applied $ProviderName DNS ($($addrs4 -join ', ')) on '$($ad.Name)'."
            }
        }
        Clear-DnsClientCache -ErrorAction SilentlyContinue
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "DNS" -Message "DNS operation failed: $($_.Exception.Message)"
        return $false
    }
}

function Send-WinForgeShellSettingChange {
    try {
        if (-not ('WinForge.ShellNotify' -as [type])) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace WinForge {
    public static class ShellNotify {
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, IntPtr wParam, string lParam, uint flags, uint timeout, out IntPtr result);
    }
}
"@ -ErrorAction SilentlyContinue
        }
        $res = [IntPtr]::Zero
        $null = [WinForge.ShellNotify]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [IntPtr]::Zero, "ImmersiveColorSet", 2, 100, [ref]$res)
    } catch { }
}

function Restart-WinForgeExplorer {
    try {
        Write-WinForgeLog -Component "Shell" -Message "Restarting Windows Explorer..."
        Get-Process -Name "explorer" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 500
        if (-not (Get-Process -Name "explorer" -ErrorAction SilentlyContinue)) {
            Start-Process "explorer.exe"
        }
        Write-WinForgeLog -Level "OK" -Component "Shell" -Message "Explorer restarted."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Shell" -Message "Failed to restart Explorer: $($_.Exception.Message)"
        return $false
    }
}
