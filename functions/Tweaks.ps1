# WinForge Tweaks & DNS Engine - Live Registry Scanner, Reversible Apply/Revert, DNS Switcher

function Initialize-WinForgeRegistryHive {
    <# Mounts HKCR: PSDrive when registry rules target HKEY_CLASSES_ROOT. #>
    param([string]$Path)
    if ($Path -like 'HKCR:*' -and -not (Test-Path -LiteralPath 'HKCR:\')) {
        $null = New-PSDrive -Name 'HKCR' -PSProvider Registry -Root 'HKEY_CLASSES_ROOT' -Scope Global -ErrorAction SilentlyContinue
    }
}

function Get-WinForgeHideTokens {
    param([string]$RawText)
    if ($RawText -match '^hide:(.+)$') {
        return @($Matches[1] -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim().ToLowerInvariant() })
    }
    return @()
}

function Convert-WinForgeRegValue {
    param(
        [string]$ValueText,
        [string]$ValueType
    )

    $t = if ($ValueType) { $ValueType.ToLowerInvariant() } else { "dword" }
    switch ($t) {
        "dword" {
            if ($ValueText -match '^0x([0-9A-Fa-f]+)$') {
                return [BitConverter]::ToInt32([BitConverter]::GetBytes([Convert]::ToUInt32($Matches[1], 16)), 0)
            }
            $u32 = [uint32]0
            if ([uint32]::TryParse($ValueText, [ref]$u32)) {
                return [BitConverter]::ToInt32([BitConverter]::GetBytes($u32), 0)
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
        Initialize-WinForgeRegistryHive -Path $path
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
            if ($name -eq "SettingsPageVisibility" -and $applyRaw -match '^hide:') {
                $reqTokens = Get-WinForgeHideTokens -RawText $applyRaw
                $curTokens = Get-WinForgeHideTokens -RawText "$actual"
                foreach ($tk in $reqTokens) {
                    if ($curTokens -notcontains $tk) { $allMatch = $false; break }
                }
                if (-not $allMatch) { break }
            } elseif ($expected -is [byte[]]) {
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

function Get-WinForgeOsBuildNumber {
    <# Returns current Windows build number (overridable in tests via $sync.OverrideOsBuild). #>
    if ($sync -and $sync.ContainsKey("OverrideOsBuild") -and $null -ne $sync.OverrideOsBuild) {
        return [int]$sync.OverrideOsBuild
    }
    try {
        return [int][System.Environment]::OSVersion.Version.Build
    } catch {
        return 19045
    }
}

function Invoke-WinForgeTweak {
    param(
        [Parameter(Mandatory = $true)]$Tweak,
        [ValidateSet("Apply", "Revert")]
        [string]$Action = "Apply"
    )

    if ($Tweak.MinBuild) {
        $osBuild = Get-WinForgeOsBuildNumber
        if ($osBuild -lt [int]$Tweak.MinBuild) {
            Write-WinForgeLog -Level "INFO" -Component "Tweaks" -Message "Skipped '$($Tweak.Title)' (requires Windows build $($Tweak.MinBuild)+, current: $osBuild)."
            return $true
        }
    }

    $isAdmin = Test-WinForgeAdmin
    $needsAdmin = $false
    if ($Tweak.Registry) {
        foreach ($r in $Tweak.Registry) {
            if ($r.Path -match '^HKLM:|^HKCR:|\\Policies\\') { $needsAdmin = $true; break }
        }
    }
    $scriptCheckList = if ($Action -eq "Apply") { $Tweak.ApplyScript } else { $Tweak.UndoScript }
    if (-not $needsAdmin -and $scriptCheckList) {
        $joined = ($scriptCheckList -join "`n")
        if ($joined -match 'Set-MpPreference|Set-Service|Disable-WindowsOptionalFeature|Disable-NetAdapterBinding|powercfg|\x27Machine\x27|Remove-AppxPackage\s+-AllUsers|\bsc(?:\.exe)?\s+(?:config|stop|delete)|\bbcdedit(?:\.exe)?\b|\bschtasks(?:\.exe)?\b|\breg(?:\.exe)?\s+(?:add|delete)\s+HK(?:LM|CR)|\bDISM(?:\.exe)?\b') {
            $needsAdmin = $true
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
                Initialize-WinForgeRegistryHive -Path $path

                if ($name -eq "SettingsPageVisibility") {
                    $ownTokens = Get-WinForgeHideTokens -RawText ([string]$r.ApplyValue)
                    $curRaw = if (Test-Path -LiteralPath $path) { (Get-ItemProperty -LiteralPath $path -Name $name -ErrorAction SilentlyContinue).$name } else { "" }
                    $curList = New-Object System.Collections.Generic.List[string]
                    foreach ($ct in (Get-WinForgeHideTokens -RawText "$curRaw")) { if (-not $curList.Contains($ct)) { $curList.Add($ct) } }
                    if ($Action -eq "Apply") {
                        foreach ($ot in $ownTokens) { if (-not $curList.Contains($ot)) { $curList.Add($ot) } }
                        Set-WinForgeRegistryValue -Path $path -Name $name -Value ("hide:" + ($curList -join ';')) -Type "String"
                    } else {
                        $rem = @($curList | Where-Object { $ownTokens -notcontains $_ })
                        if ($rem.Count -gt 0) {
                            Set-WinForgeRegistryValue -Path $path -Name $name -Value ("hide:" + ($rem -join ';')) -Type "String"
                        } elseif (Test-Path -LiteralPath $path) {
                            Remove-ItemProperty -LiteralPath $path -Name $name -Force -ErrorAction SilentlyContinue
                        }
                    }
                    continue
                }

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

function Get-WinForgeCurrentDnsSummary {
    <# Reads active physical adapter IPv4 DNS servers for clear display in Step 4 DNS selector. #>
    try {
        $adapters = @(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq "Up" -and -not $_.Virtual })
        if ($adapters.Count -eq 0) { return "" }
        $ips = New-Object System.Collections.Generic.List[string]
        foreach ($ad in $adapters) {
            $cfg = Get-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if ($cfg -and $cfg.ServerAddresses) {
                foreach ($addr in $cfg.ServerAddresses) {
                    if ($addr -and (-not $ips.Contains($addr))) { $ips.Add([string]$addr) }
                }
            }
        }
        if ($ips.Count -eq 0) { return "DHCP" }
        return [string]$ips[0]
    } catch {
        return ""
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
                $appliedAddrs = @($addrs4) + @($addrs6)
                if ($appliedAddrs.Count -gt 0) {
                    $dnsApplied = $false
                    try {
                        Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ServerAddresses $appliedAddrs -ErrorAction Stop
                        $dnsApplied = $true
                    } catch {
                        # Fallback to IPv4-only when IPv6 is disabled on the adapter
                        if ($addrs4.Count -gt 0) {
                            try {
                                Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ServerAddresses $addrs4 -ErrorAction Stop
                                $appliedAddrs = @($addrs4)
                                $dnsApplied = $true
                            } catch { }
                        }
                    }
                    if ($dnsApplied -and $dnsCfg.DohTemplate -and (Get-Command Add-DnsClientDohServerAddress -ErrorAction SilentlyContinue)) {
                        foreach ($dAddr in $appliedAddrs) {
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

function Get-WinForgeDnsVerification {
    <# Inspects active physical adapters' current DNS servers and Windows 11 DoH encryption bindings. #>
    try {
        $adapters = Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq "Up" -and -not $_.Virtual }
        if (-not $adapters) {
            return [PSCustomObject]@{ ServersText = "-"; DohText = "-"; Adapters = @() }
        }
        $serverList = @()
        $dohMatched = @()
        $hasDohCmd = ($null -ne (Get-Command Get-DnsClientDohServerAddress -ErrorAction SilentlyContinue))
        foreach ($ad in $adapters) {
            $cfg4 = Get-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if ($cfg4 -and $cfg4.ServerAddresses) {
                $serverList += @($cfg4.ServerAddresses)
            }
        }
        $uniq = @($serverList | Select-Object -Unique)
        if ($hasDohCmd -and $uniq.Count -gt 0) {
            foreach ($ip in $uniq) {
                try {
                    $doh = Get-DnsClientDohServerAddress -ServerAddress $ip -ErrorAction SilentlyContinue
                    if ($doh -and $doh.DohTemplate) {
                        $dohMatched += "$ip -> $($doh.DohTemplate)"
                    }
                } catch { }
            }
        }
        $srvText = if ($uniq.Count -gt 0) { $uniq -join ", " } else { "DHCP / Auto" }
        $dohText = if ($dohMatched.Count -gt 0) { ($dohMatched -join "; ") } else { "Off / Standard" }
        return [PSCustomObject]@{ ServersText = $srvText; DohText = $dohText; Adapters = @($adapters.Name) }
    } catch {
        return [PSCustomObject]@{ ServersText = "-"; DohText = "-"; Adapters = @() }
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
