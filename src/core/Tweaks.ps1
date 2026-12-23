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
                return [BitConverter]::ToInt64([BitConverter]::GetBytes([Convert]::ToUInt64($Matches[1], 16)), 0)
            }
            $u64 = [uint64]0
            if ([uint64]::TryParse($ValueText, [ref]$u64)) {
                return [BitConverter]::ToInt64([BitConverter]::GetBytes($u64), 0)
            }
            return [long]$ValueText
        }
        "binary" {
            $parts = @($ValueText -split '[\s,]+' | Where-Object { $_ -ne "" })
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

    if ([string]$Tweak.Id -eq "WinForge_UltimatePerformance" -and (Get-Command Get-WinForgeActivePowerPlan -ErrorAction SilentlyContinue)) {
        $actPlan = Get-WinForgeActivePowerPlan
        if ($actPlan -and (Test-WinForgeIsUltimatePowerScheme -Guid $actPlan.Guid -Name $actPlan.Name)) {
            return "Applied"
        }
        return "Default"
    }

    if (-not $Tweak.PSObject.Properties["Registry"] -or -not $Tweak.Registry -or $Tweak.Registry.Count -eq 0) {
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
            $regValName = if ($name -eq "(Default)") { "" } else { $name }
            $itemKey = Get-Item -LiteralPath $path -ErrorAction Stop
            $actual = $itemKey.GetValue($regValName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($null -eq $actual) {
                $allMatch = $false
                break
            }
            $expected = Convert-WinForgeRegValue -ValueText $applyRaw -ValueType ([string]$r.Type)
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

function Test-WinForgeTweakSupported {
    <# Returns true when the current OS build satisfies any MinBuild and MaxBuild constraints on a tweak. #>
    param([Parameter(Mandatory = $true)]$Tweak)
    $osBuild = Get-WinForgeOsBuildNumber
    if ($Tweak.PSObject.Properties["MinBuild"] -and $Tweak.MinBuild -and ($osBuild -lt [int]$Tweak.MinBuild)) {
        return $false
    }
    if ($Tweak.PSObject.Properties["MaxBuild"] -and $Tweak.MaxBuild -and ($osBuild -gt [int]$Tweak.MaxBuild)) {
        return $false
    }
    return $true
}

function Invoke-WinForgeTweak {
    param(
        [Parameter(Mandatory = $true)]$Tweak,
        [ValidateSet("Apply", "Revert")]
        [string]$Action = "Apply"
    )

    if (-not (Test-WinForgeTweakSupported -Tweak $Tweak)) {
        $osBuild = Get-WinForgeOsBuildNumber
        $minTxt = if ($Tweak.PSObject.Properties["MinBuild"] -and $Tweak.MinBuild) { [string]$Tweak.MinBuild } else { "*" }
        $maxTxt = if ($Tweak.PSObject.Properties["MaxBuild"] -and $Tweak.MaxBuild) { [string]$Tweak.MaxBuild } else { "*" }
        Write-WinForgeLog -Level "INFO" -Component "Tweaks" -Message "Skipped '$($Tweak.Title)' (OS build $osBuild outside supported range [$minTxt..$maxTxt])."
        return $true
    }

    $isAdmin = Test-WinForgeAdmin
    $hasReg = ($Tweak.PSObject.Properties["Registry"] -and $Tweak.Registry)
    $needsAdmin = $false
    if ($hasReg) {
        foreach ($r in $Tweak.Registry) {
            if ($r.Path -match '^HKLM:|^HKCR:|\\Policies\\') { $needsAdmin = $true; break }
        }
    }
    $scriptCheckList = if ($Action -eq "Apply") {
        if ($Tweak.PSObject.Properties["ApplyScript"]) { $Tweak.ApplyScript } else { $null }
    } else {
        if ($Tweak.PSObject.Properties["UndoScript"]) { $Tweak.UndoScript } else { $null }
    }
    if (-not $needsAdmin -and $scriptCheckList) {
        $joined = ($scriptCheckList -join "`n")
        if ($joined -match 'Set-MpPreference|Set-Service|Disable-WindowsOptionalFeature|Enable-WindowsOptionalFeature|Disable-NetAdapterBinding|Set-NetAdapter|New-NetFirewallRule|powercfg|\x27Machine\x27|Remove-AppxPackage\s+-AllUsers|Remove-AppxProvisionedPackage|HKLM:|HKCR:|\bsc(?:\.exe)?\s+(?:config|stop|delete)|\bbcdedit(?:\.exe)?\b|\bschtasks(?:\.exe)?\b|\breg(?:\.exe)?\s+(?:add|delete)\s+HK(?:LM|CR)|\bDISM(?:\.exe)?\b') {
            $needsAdmin = $true
        }
    }

    if ($needsAdmin -and -not $isAdmin) {
        Write-WinForgeLog -Level "WARN" -Component "Tweaks" -Message "Skipped '$($Tweak.Title)' (Administrator rights required)."
        return $false
    }

    try {
        if ($hasReg) {
            foreach ($r in $Tweak.Registry) {
                $path = [string]$r.Path
                $name = [string]$r.Name
                $targetRaw = if ($Action -eq "Apply") { [string]$r.ApplyValue } else { [string]$r.DefaultValue }

                if ([string]::IsNullOrWhiteSpace($path) -or [string]::IsNullOrWhiteSpace($name)) { continue }
                Initialize-WinForgeRegistryHive -Path $path

                if ($name -eq "SettingsPageVisibility") {
                    $ownTokens = Get-WinForgeHideTokens -RawText ([string]$r.ApplyValue)
                    $curRaw = ""
                    if (Test-Path -LiteralPath $path) {
                        try {
                            $spKey = Get-Item -LiteralPath $path -ErrorAction Stop
                            $curRaw = [string]$spKey.GetValue($name, "")
                        } catch { $curRaw = "" }
                    }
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

        $scripts = $scriptCheckList
        if ($scripts) {
            foreach ($code in $scripts) {
                if (-not [string]::IsNullOrWhiteSpace($code)) {
                    $global:LASTEXITCODE = 0
                    $sb = [scriptblock]::Create($code)
                    & $sb
                    if ($global:LASTEXITCODE -and $global:LASTEXITCODE -ne 0) {
                        throw "Script tweak command exited with code $global:LASTEXITCODE."
                    }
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

function Get-WinForgeTargetDnsAdapters {
    <# Resolves target network adapters: active physical NICs first, then active USB/bridged NICs, then enabled hardware NICs even when unplugged. #>
    $all = @(Get-NetAdapter -ErrorAction Stop | Where-Object {
        $_.Name -notmatch 'Loopback' -and
        $_.InterfaceDescription -notmatch 'Loopback|Bluetooth|Kernel Debug|Teredo|6to4|ISATAP|WAN Miniport'
    })
    if ($all.Count -eq 0) { return @() }
    $upPhys = @($all | Where-Object { $_.Status -eq "Up" -and (-not $_.Virtual) })
    if ($upPhys.Count -gt 0) { return $upPhys }
    $upAny = @($all | Where-Object { $_.Status -eq "Up" })
    if ($upAny.Count -gt 0) { return $upAny }
    $enabledHw = @($all | Where-Object { $_.AdminStatus -eq "Up" -and (-not $_.Virtual) })
    if ($enabledHw.Count -gt 0) { return $enabledHw }
    return @($all | Where-Object { $_.AdminStatus -eq "Up" })
}

function Get-WinForgeCurrentDnsSummary {
    <# Reads active physical/target adapter IPv4 and IPv6 DNS servers for clear display in DNS selector. #>
    try {
        $adapters = @(Get-WinForgeTargetDnsAdapters)
        if ($adapters.Count -eq 0) { return "" }
        $ips4 = New-Object System.Collections.Generic.List[string]
        $ips6 = New-Object System.Collections.Generic.List[string]
        foreach ($ad in $adapters) {
            $cfg4 = Get-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if ($cfg4 -and $cfg4.ServerAddresses) {
                foreach ($addr in $cfg4.ServerAddresses) {
                    if ($addr -and (-not $ips4.Contains($addr))) { $ips4.Add([string]$addr) }
                }
            }
            $cfg6 = Get-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv6 -ErrorAction SilentlyContinue
            if ($cfg6 -and $cfg6.ServerAddresses) {
                foreach ($addr in $cfg6.ServerAddresses) {
                    if ($addr -and ($addr -notmatch '^fec0:') -and (-not $ips6.Contains($addr))) { $ips6.Add([string]$addr) }
                }
            }
        }
        if ($ips4.Count -eq 0 -and $ips6.Count -eq 0) { return "DHCP" }
        if ($ips4.Count -gt 0 -and $ips6.Count -gt 0) { return "$($ips4[0]) + IPv6" }
        if ($ips4.Count -gt 0) { return [string]$ips4[0] }
        return [string]$ips6[0]
    } catch {
        return ""
    }
}

function Invoke-WinForgePhysicalAdaptersDns {
    <# Applies a named DNS profile or resets target network adapters back to DHCP with IPv4 and netsh fallbacks. #>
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
        $adapters = @(Get-WinForgeTargetDnsAdapters)
        if ($adapters.Count -eq 0) {
            Write-WinForgeLog -Level "WARN" -Component "DNS" -Message "No configurable network adapters found."
            return $false
        }
        $anySuccess = $false
        $anyFailure = $false
        foreach ($ad in $adapters) {
            if ($Reset) {
                $resetOk = $false
                try {
                    Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ResetServerAddresses -ErrorAction Stop
                    $resetOk = $true
                } catch {
                    Write-WinForgeLog -Level "WARN" -Component "DNS" -Message "ResetServerAddresses failed on '$($ad.Name)', falling back to netsh: $($_.Exception.Message)"
                    $global:LASTEXITCODE = 0
                    $null = & netsh.exe interface ipv4 set dnsservers "name=$($ad.Name)" source=dhcp 2>$null
                    if ($LASTEXITCODE -eq 0) { $resetOk = $true }
                    $global:LASTEXITCODE = 0
                    $null = & netsh.exe interface ipv6 set dnsservers "name=$($ad.Name)" source=dhcp 2>$null
                    if ($LASTEXITCODE -eq 0) { $resetOk = $true }
                }
                if ($resetOk) {
                    Write-WinForgeLog -Level "OK" -Component "DNS" -Message "Reset DNS to DHCP on '$($ad.Name)'."
                    $anySuccess = $true
                } else {
                    $anyFailure = $true
                    Write-WinForgeLog -Level "ERROR" -Component "DNS" -Message "Failed to reset DNS on '$($ad.Name)'."
                }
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
                        # Fallback to IPv4-only when IPv6 is disabled or media-disconnected on the adapter
                        if ($addrs4.Count -gt 0) {
                            try {
                                Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ServerAddresses $addrs4 -ErrorAction Stop
                                $appliedAddrs = @($addrs4)
                                $dnsApplied = $true
                            } catch {
                                try {
                                    $null = & netsh.exe interface ipv4 set dnsservers "name=$($ad.Name)" static $addrs4[0] primary 2>$null
                                    if ($LASTEXITCODE -eq 0) {
                                        if ($addrs4.Count -gt 1) {
                                            $null = & netsh.exe interface ipv4 add dnsservers "name=$($ad.Name)" $addrs4[1] index=2 2>$null
                                        }
                                        $appliedAddrs = @($addrs4)
                                        $dnsApplied = $true
                                    }
                                } catch {
                                    Write-WinForgeLog -Level "WARN" -Component "DNS" -Message "netsh IPv4 DNS fallback failed on '$($ad.Name)': $($_.Exception.Message)"
                                }
                            }
                        }
                    }
                    if ($dnsApplied) {
                        $anySuccess = $true
                        if ($dnsCfg.DohTemplate -and (Get-Command Add-DnsClientDohServerAddress -ErrorAction SilentlyContinue)) {
                            $dohOk = 0
                            foreach ($dAddr in $appliedAddrs) {
                                try {
                                    $existingDoh = Get-DnsClientDohServerAddress -ServerAddress $dAddr -ErrorAction SilentlyContinue
                                    if ($existingDoh) {
                                        Set-DnsClientDohServerAddress -ServerAddress $dAddr -DohTemplate $dnsCfg.DohTemplate -AllowFallbackToUdp $true -AutoUpgrade $true -ErrorAction Stop | Out-Null
                                    } else {
                                        Add-DnsClientDohServerAddress -ServerAddress $dAddr -DohTemplate $dnsCfg.DohTemplate -AllowFallbackToUdp $true -AutoUpgrade $true -ErrorAction Stop | Out-Null
                                    }
                                    $verDoh = Get-DnsClientDohServerAddress -ServerAddress $dAddr -ErrorAction SilentlyContinue
                                    if ($verDoh -and [bool]$verDoh.AutoUpgrade) {
                                        $dohOk++
                                    } else {
                                        Write-WinForgeLog -Level "WARN" -Component "DNS" -Message "DoH registration could not be verified as AutoUpgrade for '$dAddr'."
                                    }
                                } catch {
                                    Write-WinForgeLog -Level "WARN" -Component "DNS" -Message "DoH registration skipped for '$dAddr': $($_.Exception.Message)"
                                }
                            }
                            if ($dohOk -gt 0) {
                                Write-WinForgeLog -Level "OK" -Component "DNS" -Message "Verified DoH AutoUpgrade for $dohOk/$($appliedAddrs.Count) server(s) on '$($ad.Name)'."
                            }
                        }
                        Write-WinForgeLog -Level "OK" -Component "DNS" -Message "Applied $ProviderName DNS ($($addrs4 -join ', ')) on '$($ad.Name)'."
                    } else {
                        $anyFailure = $true
                        Write-WinForgeLog -Level "ERROR" -Component "DNS" -Message "Failed to apply $ProviderName DNS on '$($ad.Name)'."
                    }
                }
            }
        }
        Clear-DnsClientCache -ErrorAction SilentlyContinue
        return ($anySuccess -and (-not $anyFailure))
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "DNS" -Message "DNS operation failed: $($_.Exception.Message)"
        return $false
    }
}

function Get-WinForgeDnsVerification {
    <# Inspects target network adapters' current DNS servers and Windows 11 DoH encryption bindings. #>
    try {
        $adapters = @(Get-WinForgeTargetDnsAdapters)
        if ($adapters.Count -eq 0) {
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

function Get-WinForgeTweakSnapshotDir {
    return (Get-WinForgeTempDir -SubFolder "backups")
}

function Get-WinForgeLatestTweakSnapshot {
    $dir = Get-WinForgeTweakSnapshotDir
    $latest = Join-Path $dir "latest_snapshot.json"
    if (Test-Path -LiteralPath $latest) { return $latest }
    return ""
}

function New-WinForgeTweakSnapshot {
    <# Captures exact pre-WinForge registry values for queued tweaks so users can revert to their true original state. #>
    param([Parameter(Mandatory = $true)][object[]]$Tweaks)

    if (-not $Tweaks -or $Tweaks.Count -eq 0) { return "" }
    try {
        $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $entries = @()
        foreach ($tw in $Tweaks) {
            if (-not $tw -or -not $tw.PSObject.Properties["Registry"] -or -not $tw.Registry) { continue }
            foreach ($r in $tw.Registry) {
                $path = [string]$r.Path
                $name = [string]$r.Name
                if ([string]::IsNullOrWhiteSpace($path) -or [string]::IsNullOrWhiteSpace($name)) { continue }
                $keyId = "$path|$name"
                if (-not $seen.Add($keyId)) { continue }
                Initialize-WinForgeRegistryHive -Path $path
                $exists = $false
                $valKind = ""
                $valStr = ""
                $keyExists = Test-Path -LiteralPath $path
                if ($keyExists) {
                    try {
                        $regValName = if ($name -eq "(Default)") { "" } else { $name }
                        $item = Get-Item -LiteralPath $path -ErrorAction Stop
                        $cur = $item.GetValue($regValName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                        if ($null -ne $cur) {
                            $exists = $true
                            $kind = $item.GetValueKind($regValName)
                            $valKind = [string]$kind
                            if ($kind -eq [Microsoft.Win32.RegistryValueKind]::Binary) {
                                $valStr = ([byte[]]$cur | ForEach-Object { $_.ToString("X2") }) -join " "
                            } else {
                                $valStr = [string]$cur
                            }
                        }
                    } catch { }
                }
                $entries += [PSCustomObject]@{
                    TweakId   = [string]$tw.Id
                    Path      = $path
                    Name      = $name
                    Existed   = $exists
                    ValueKind = $valKind
                    Value     = $valStr
                }
            }
        }
        if ($entries.Count -eq 0) { return "" }
        $dir = Get-WinForgeTweakSnapshotDir
        $ts = (Get-Date).ToString("yyyyMMdd_HHmmss")
        $snapPath = Join-Path $dir "snapshot_$ts.json"
        $snapSeq = 1
        while (Test-Path -LiteralPath $snapPath) {
            $snapPath = Join-Path $dir ("snapshot_{0}_{1}.json" -f $ts, $snapSeq)
            $snapSeq++
        }
        $latestPath = Join-Path $dir "latest_snapshot.json"
        $payload = [ordered]@{
            CreatedAt  = (Get-Date).ToString("o")
            TweakIds   = @($Tweaks | ForEach-Object { [string]$_.Id })
            EntryCount = $entries.Count
            Entries    = $entries
        }
        $json = $payload | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($snapPath, $json, [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::WriteAllText($latestPath, $json, [System.Text.UTF8Encoding]::new($false))
        Write-WinForgeLog -Level "OK" -Component "Snapshot" -Message "Saved pre-change registry snapshot ($($entries.Count) values) -> $snapPath"
        return $snapPath
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Snapshot" -Message "Unable to record pre-change snapshot: $($_.Exception.Message)"
        return ""
    }
}

function Restore-WinForgeTweakSnapshot {
    <# Restores registry entries exactly to the values captured before WinForge applied changes. #>
    param([string]$SnapshotPath = "")

    if (-not $SnapshotPath) { $SnapshotPath = Get-WinForgeLatestTweakSnapshot }
    if (-not $SnapshotPath -or -not (Test-Path -LiteralPath $SnapshotPath)) {
        Write-WinForgeLog -Level "WARN" -Component "Snapshot" -Message "No saved pre-WinForge registry snapshot found."
        return [PSCustomObject]@{ Restored = 0; Skipped = 0; Failed = 0 }
    }

    $isAdmin = Test-WinForgeAdmin
    $ok = 0; $skip = 0; $fail = 0
    try {
        $snap = [System.IO.File]::ReadAllText($SnapshotPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($ent in $snap.Entries) {
            $path = [string]$ent.Path
            $name = [string]$ent.Name
            if (($path -match '^HKLM:|^HKCR:|\\Policies\\') -and -not $isAdmin) {
                $skip++
                continue
            }
            try {
                Initialize-WinForgeRegistryHive -Path $path
                if (-not [bool]$ent.Existed) {
                    if (Test-Path -LiteralPath $path) {
                        if ($name -eq "(Default)") {
                            $baseKey = $null
                            $subKey = $null
                            try {
                                $baseKey = Get-Item -LiteralPath $path -ErrorAction Stop
                                $subKey = $baseKey.OpenSubKey("", $true)
                                if ($subKey) { $subKey.DeleteValue("", $false) }
                            } catch {
                                Write-WinForgeLog -Level "WARN" -Component "Snapshot" -Message "Failed to delete default value at '$path': $($_.Exception.Message)"
                            } finally {
                                if ($subKey) { try { $subKey.Dispose() } catch { } }
                            }
                        } else {
                            Remove-ItemProperty -LiteralPath $path -Name $name -Force -ErrorAction SilentlyContinue
                        }
                    }
                    $ok++
                } else {
                    $kNorm = switch ([string]$ent.ValueKind) {
                        "DWord"        { "DWord" }
                        "QWord"        { "QWord" }
                        "String"       { "String" }
                        "ExpandString" { "ExpandString" }
                        "Binary"       { "Binary" }
                        default        { "String" }
                    }
                    $typed = Convert-WinForgeRegValue -ValueText ([string]$ent.Value) -ValueType $kNorm.ToLowerInvariant()
                    Set-WinForgeRegistryValue -Path $path -Name $name -Value $typed -Type $kNorm
                    $ok++
                }
            } catch {
                $fail++
            }
        }
        Write-WinForgeLog -Level "OK" -Component "Snapshot" -Message "Snapshot restore finished: $ok restored, $skip skipped (admin needed), $fail failed."
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Snapshot" -Message "Failed reading snapshot '$SnapshotPath': $($_.Exception.Message)"
        $fail++
    }
    return [PSCustomObject]@{ Restored = $ok; Skipped = $skip; Failed = $fail }
}

function Get-WinForgePowerPlans {
    <# Parses available Windows power schemes via powercfg /list, highlighting the active plan. #>
    $plans = @()
    try {
        $raw = & powercfg.exe /list 2>$null
        foreach ($line in $raw) {
            if ($line -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s+\((.+?)\)\s*(\*?)\s*$') {
                $plans += [PSCustomObject]@{
                    Guid     = $Matches[1].ToLowerInvariant()
                    Name     = $Matches[2].Trim()
                    IsActive = ($Matches[3] -eq "*")
                }
            }
        }
    } catch { }
    return $plans
}

function Test-WinForgeIsUltimatePowerScheme {
    <# Detects Windows Ultimate Performance across all OS display languages via GUID, FriendlyName resource (-19), or localized label. #>
    param(
        [string]$Guid = "",
        [string]$Name = ""
    )
    $ultGuid = "e9a42b02-d5df-448d-aa00-03f14749eb61"
    if ($Guid -and ($Guid -ieq $ultGuid)) { return $true }
    if ($Name -and ($Name -match 'Ultimate|Nihai|Ultimative|Optimales|M.ximo')) { return $true }
    if ($Guid) {
        try {
            $schemeKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes\$Guid"
            if (Test-Path -LiteralPath $schemeKey) {
                $fnProps = Get-ItemProperty -LiteralPath $schemeKey -Name "FriendlyName" -ErrorAction SilentlyContinue
                if ($fnProps -and $fnProps.PSObject.Properties["FriendlyName"] -and ([string]$fnProps.FriendlyName -match 'powrprof\.dll,-19\b')) {
                    return $true
                }
            }
        } catch { }
    }
    return $false
}

function Get-WinForgeActivePowerPlan {
    <# Returns the currently active Windows power scheme GUID and localized name via powercfg /getactivescheme. #>
    try {
        $out = (& powercfg.exe /getactivescheme 2>$null) -join " "
        if ($out -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s+\((.+?)\)') {
            return [PSCustomObject]@{
                Guid = $Matches[1].ToLowerInvariant()
                Name = $Matches[2].Trim()
            }
        }
    } catch { }
    return $null
}

function Set-WinForgePowerPlan {
    <# Switches the active Windows power plan (reusing localized Ultimate Performance when present, tuning AC latency knobs, and verifying activation). #>
    param(
        [Parameter(Mandatory = $true)][string]$PlanGuidOrAlias
    )
    try {
        $tuneUltimateAc = $false
        if ($PlanGuidOrAlias -eq "ULTIMATE") {
            $tuneUltimateAc = $true
            $ultGuid = "e9a42b02-d5df-448d-aa00-03f14749eb61"
            $plans = @(Get-WinForgePowerPlans)
            $existing = $plans | Where-Object { Test-WinForgeIsUltimatePowerScheme -Guid $_.Guid -Name $_.Name } | Select-Object -First 1
            if ($existing) {
                $PlanGuidOrAlias = $existing.Guid
            } else {
                $dupOut = (& powercfg.exe -duplicatescheme $ultGuid 2>&1) -join " "
                if ($dupOut -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
                    $PlanGuidOrAlias = $Matches[1].ToLowerInvariant()
                }
            }
        }
        $null = & powercfg.exe /setactive $PlanGuidOrAlias 2>&1
        if ($LASTEXITCODE -eq 0) {
            if ($tuneUltimateAc) {
                # Tune real AC-only knobs left throttled by stock Ultimate Performance (DC battery values stay intact)
                $acKnobs = @(
                    @("2a737441-1930-4402-8d77-b2bebba308a3", "48e6b7a6-50f5-4782-a5d4-53bb8f07e226", "0"),   # USB selective suspend = Disabled
                    @("0012ee47-9041-4b5d-9b77-535fba8b1442", "6738e2c4-e8a5-4a42-b16a-e040e769756e", "0"),   # Hard disk turn off = Never
                    @("501a4d13-42af-4429-9fd1-a8218c268e20", "ee12f906-d277-404b-b6da-e5fa1a576df5", "0"),   # PCIe ASPM = Off
                    @("19cbb8fa-5279-450e-9fac-8a3d5fedd0c1", "12bbebe6-58d6-4636-95bb-3217ef867c1a", "0"),   # Wi-Fi power saving = Max Perf
                    @("54533251-82be-4824-96c1-47b60b740d00", "893dee8e-2bef-41e0-89c6-b55d0929964c", "100"), # Processor min state = 100%
                    @("54533251-82be-4824-96c1-47b60b740d00", "bc5038f7-23e0-4960-96da-33abaf5935ec", "100"), # Processor max state = 100%
                    @("54533251-82be-4824-96c1-47b60b740d00", "0cc5b647-c1df-4637-891a-dec35c318583", "100")  # Core parking min cores = 100%
                )
                foreach ($k in $acKnobs) {
                    $null = & powercfg.exe /setacvalueindex $PlanGuidOrAlias $k[0] $k[1] $k[2] 2>$null
                }
                $null = & powercfg.exe /setactive $PlanGuidOrAlias 2>&1
            }
            $activeNow = Get-WinForgeActivePowerPlan
            if ($activeNow -and ($activeNow.Guid -ieq $PlanGuidOrAlias)) {
                $note = if ($tuneUltimateAc) { " (AC USB/Disk/PCIe/Wi-Fi/CPU tuned)" } else { "" }
                Write-WinForgeLog -Level "OK" -Component "Power" -Message "Switched & verified active power plan: $($activeNow.Name) ($($activeNow.Guid))$note."
                return $true
            }
            Write-WinForgeLog -Level "WARN" -Component "Power" -Message "Requested power plan $PlanGuidOrAlias, but Windows kept active scheme '$($activeNow.Guid)'."
            return $false
        }
    } catch { }
    Write-WinForgeLog -Level "WARN" -Component "Power" -Message "Failed to switch power plan ($PlanGuidOrAlias)."
    return $false
}

function Get-WinForgeHibernationEnabled {
    try {
        $p = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Power" -Name "HibernateEnabled" -ErrorAction SilentlyContinue
        if ($p -and $p.PSObject.Properties["HibernateEnabled"] -and $null -ne $p.HibernateEnabled) { return ([int]$p.HibernateEnabled -ne 0) }
    } catch { }
    return $true
}

function Set-WinForgeHibernationEnabled {
    param([bool]$Enabled)
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Power" -Message "Administrator rights required to toggle Hibernation."
        return $false
    }
    try {
        $arg = if ($Enabled) { "on" } else { "off" }
        $null = & powercfg.exe /hibernate $arg 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-WinForgeLog -Level "OK" -Component "Power" -Message "Set Windows Hibernation -> $arg."
            return $true
        }
    } catch { }
    return $false
}

function Get-WinForgeWindowsUpdatePolicy {
    <# Inspects WinForge-managed Windows Update policy keys and returns Default, SecurityOnly, or ManualNotify. #>
    try {
        $wuPol = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
        $auPol = "$wuPol\AU"
        $wu = if (Test-Path -LiteralPath $wuPol) { Get-ItemProperty -LiteralPath $wuPol -ErrorAction SilentlyContinue } else { $null }
        $au = if (Test-Path -LiteralPath $auPol) { Get-ItemProperty -LiteralPath $auPol -ErrorAction SilentlyContinue } else { $null }
        if ($au -and $au.PSObject.Properties["AUOptions"] -and $au.AUOptions -eq 2) { return "ManualNotify" }
        if ($wu -and (($wu.PSObject.Properties["DeferFeatureUpdates"] -and $wu.DeferFeatureUpdates -eq 1) -or ($wu.PSObject.Properties["DeferFeatureUpdatesPeriodInDays"] -and $wu.DeferFeatureUpdatesPeriodInDays -ge 90))) { return "SecurityOnly" }
    } catch { }
    return "Default"
}

function Set-WinForgeWindowsUpdatePolicy {
    <# Applies a clean Windows Update policy preset (Default, SecurityOnly, or ManualNotify). #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet("Keep", "Default", "SecurityOnly", "ManualNotify")]
        [string]$PolicyMode
    )
    if ($PolicyMode -eq "Keep") { return $true }
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "Updates" -Message "Administrator rights required to update Windows Update policies."
        return $false
    }
    $wuPol = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
    $auPol = "$wuPol\AU"
    try {
        if ($PolicyMode -eq "Default") {
            if (Test-Path -LiteralPath $wuPol) {
                foreach ($n in @("DeferFeatureUpdates", "DeferFeatureUpdatesPeriodInDays", "DeferQualityUpdates", "DeferQualityUpdatesPeriodInDays", "ExcludeWUDriversInQualityUpdate", "TargetReleaseVersion", "TargetReleaseVersionInfo")) {
                    Remove-ItemProperty -LiteralPath $wuPol -Name $n -Force -ErrorAction SilentlyContinue
                }
            }
            if (Test-Path -LiteralPath $auPol) {
                Remove-ItemProperty -LiteralPath $auPol -Name "AUOptions" -Force -ErrorAction SilentlyContinue
            }
            Write-WinForgeLog -Level "OK" -Component "Updates" -Message "Reset Windows Update policies back to Windows defaults."
            return $true
        }
        if ($PolicyMode -eq "SecurityOnly") {
            Set-WinForgeRegistryValue -Path $wuPol -Name "DeferFeatureUpdates" -Value 1 -Type "DWord"
            Set-WinForgeRegistryValue -Path $wuPol -Name "DeferFeatureUpdatesPeriodInDays" -Value 365 -Type "DWord"
            Set-WinForgeRegistryValue -Path $wuPol -Name "ExcludeWUDriversInQualityUpdate" -Value 1 -Type "DWord"
            if (Test-Path -LiteralPath $auPol) { Remove-ItemProperty -LiteralPath $auPol -Name "AUOptions" -Force -ErrorAction SilentlyContinue }
            Write-WinForgeLog -Level "OK" -Component "Updates" -Message "Applied Windows Update policy: Security updates only (feature updates deferred 365 days)."
            return $true
        }
        if ($PolicyMode -eq "ManualNotify") {
            Set-WinForgeRegistryValue -Path $auPol -Name "AUOptions" -Value 2 -Type "DWord"
            Set-WinForgeRegistryValue -Path $auPol -Name "NoAutoUpdate" -Value 0 -Type "DWord"
            Set-WinForgeRegistryValue -Path $wuPol -Name "ExcludeWUDriversInQualityUpdate" -Value 1 -Type "DWord"
            Write-WinForgeLog -Level "OK" -Component "Updates" -Message "Applied Windows Update policy: Notify before download/install."
            return $true
        }
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Updates" -Message "Failed to update Windows Update policy: $($_.Exception.Message)"
        return $false
    }
    return $false
}

function Get-WinForgeTweakSnapshotList {
    <# Returns saved pre-WinForge registry snapshots ordered newest first. #>
    $list = @()
    $dir = Get-WinForgeTweakSnapshotDir
    if (-not (Test-Path -LiteralPath $dir)) { return $list }
    try {
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter "snapshot_*.json" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
            $meta = try { ([System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json } catch { $null }
            $hasCreated = ($meta -and $meta.PSObject.Properties["CreatedAt"] -and $meta.CreatedAt)
            $hasCount   = ($meta -and $meta.PSObject.Properties["EntryCount"] -and $null -ne $meta.EntryCount)
            $hasEntries = ($meta -and $meta.PSObject.Properties["Entries"] -and $meta.Entries)
            $cntVal     = if ($hasCount) { [int]$meta.EntryCount } elseif ($hasEntries) { @($meta.Entries).Count } else { 0 }
            $list += [PSCustomObject]@{
                Path       = $f.FullName
                FileName   = $f.Name
                CreatedAt  = if ($hasCreated) { [string]$meta.CreatedAt } else { $f.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss") }
                EntryCount = $cntVal
                Display    = "$($f.Name) ($cntVal)"
            }
        }
    } catch { }
    return $list
}

function Get-WinForgeTweakSnapshotDiff {
    <# Compares a saved registry snapshot against current live Windows registry state and returns readable diff rows. #>
    param([string]$SnapshotPath = "")
    if (-not $SnapshotPath) { $SnapshotPath = Get-WinForgeLatestTweakSnapshot }
    if (-not $SnapshotPath -or -not (Test-Path -LiteralPath $SnapshotPath)) { return @() }
    $rows = @()
    try {
        $snap = [System.IO.File]::ReadAllText($SnapshotPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($ent in $snap.Entries) {
            $path = [string]$ent.Path
            $name = [string]$ent.Name
            $beforeText = if ([bool]$ent.Existed) { [string]$ent.Value } else { "<absent>" }
            Initialize-WinForgeRegistryHive -Path $path
            $nowText = "<absent>"
            if (Test-Path -LiteralPath $path) {
                try {
                    $regValName = if ($name -eq "(Default)") { "" } else { $name }
                    $item = Get-Item -LiteralPath $path -ErrorAction Stop
                    $cur = $item.GetValue($regValName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                    if ($null -ne $cur) {
                        if ($item.GetValueKind($regValName) -eq [Microsoft.Win32.RegistryValueKind]::Binary) {
                            $nowText = ([byte[]]$cur | ForEach-Object { $_.ToString("X2") }) -join " "
                        } else {
                            $nowText = [string]$cur
                        }
                    }
                } catch { }
            }
            $rows += [PSCustomObject]@{
                TweakId = [string]$ent.TweakId
                Path    = $path
                Name    = $name
                Before  = $beforeText
                Current = $nowText
                Changed = ($beforeText -cne $nowText)
            }
        }
    } catch { }
    return $rows
}

function Test-WinForgeHostsGuardActive {
    $hostsPath = Join-Path $env:SystemRoot "System32\drivers\etc\hosts"
    if (-not (Test-Path -LiteralPath $hostsPath)) { return $false }
    try {
        $txt = [System.IO.File]::ReadAllText($hostsPath, [System.Text.Encoding]::UTF8)
        return ($txt -match '# BEGIN WINFORGE TELEMETRY GUARD')
    } catch { return $false }
}

function Invoke-WinForgeHostsTelemetryGuard {
    <# Safely toggles fenced telemetry/ad-block entries in Windows hosts with a pre-edit backup. #>
    param([bool]$Enable)
    if (-not (Test-WinForgeAdmin)) {
        Write-WinForgeLog -Level "WARN" -Component "HostsGuard" -Message "Administrator rights required to update Windows hosts file."
        return $false
    }
    $hostsPath = Join-Path $env:SystemRoot "System32\drivers\etc\hosts"
    if (-not (Test-Path -LiteralPath $hostsPath)) { return $false }
    try {
        $bakDir = Get-WinForgeTweakSnapshotDir
        $bakPath = Join-Path $bakDir "hosts.bak"
        if (-not (Test-Path -LiteralPath $bakPath)) {
            Copy-Item -LiteralPath $hostsPath -Destination $bakPath -Force -ErrorAction SilentlyContinue
        }
        $raw = [System.IO.File]::ReadAllText($hostsPath, [System.Text.Encoding]::UTF8)
        $cleaned = [regex]::Replace($raw, "(?s)\r?\n?# BEGIN WINFORGE TELEMETRY GUARD.*?# END WINFORGE TELEMETRY GUARD\r?\n?", "`r`n")
        if ($Enable) {
            $domains = @(
                "vortex.data.microsoft.com",
                "vortex-win.data.microsoft.com",
                "telecommand.telemetry.microsoft.com",
                "oca.telemetry.microsoft.com",
                "sqm.telemetry.microsoft.com",
                "watson.telemetry.microsoft.com",
                "watson.microsoft.com",
                "survey.watson.microsoft.com",
                "settings-win.data.microsoft.com",
                "self.events.data.microsoft.com",
                "mobile.events.data.microsoft.com",
                "umwatsonc.events.data.microsoft.com",
                "telemetry.microsoft.com",
                "telemetry.appex.bing.net",
                "diagnostics.support.microsoft.com",
                "feedback.windows.com",
                "feedback.microsoft-hohm.com",
                "activity.windows.com",
                "browser.events.data.msn.com",
                "compatexchange.cloudapp.net",
                "statsfe2.ws.microsoft.com",
                "ads.msn.com",
                "adnxs.com",
                "ceuswatcab01.blob.core.windows.net"
            )
            $blockLines = @("# BEGIN WINFORGE TELEMETRY GUARD") + ($domains | ForEach-Object { "0.0.0.0 $_" }) + @("# END WINFORGE TELEMETRY GUARD")
            $outText = ($cleaned.TrimEnd() + "`r`n`r`n" + ($blockLines -join "`r`n") + "`r`n")
            [System.IO.File]::WriteAllText($hostsPath, $outText, [System.Text.UTF8Encoding]::new($false))
            Write-WinForgeLog -Level "OK" -Component "HostsGuard" -Message "Enabled telemetry & ad hosts guard ($($domains.Count) domains)."
        } else {
            [System.IO.File]::WriteAllText($hostsPath, ($cleaned.TrimEnd() + "`r`n"), [System.Text.UTF8Encoding]::new($false))
            Write-WinForgeLog -Level "OK" -Component "HostsGuard" -Message "Removed WinForge telemetry entries from Windows hosts."
        }
        Clear-DnsClientCache -ErrorAction SilentlyContinue
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "HostsGuard" -Message "Hosts guard update failed: $($_.Exception.Message)"
        return $false
    }
}
