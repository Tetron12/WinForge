# WinForge Startup Manager - Non-destructive Windows Logon Startup Inspection & Toggle Engine

function Get-WinForgeStartupApprovedState {
    <# Reads Windows StartupApproved binary value (0x02/even = enabled, 0x03/0x01/odd = disabled). #>
    param(
        [Parameter(Mandatory = $true)][string]$ApprovedRegPath,
        [Parameter(Mandatory = $true)][string]$ValueName
    )
    try {
        if (-not (Test-Path -LiteralPath $ApprovedRegPath)) { return $true }
        $props = Get-ItemProperty -LiteralPath $ApprovedRegPath -ErrorAction SilentlyContinue
        if (-not $props) { return $true }
        $prop = $props.PSObject.Properties[$ValueName]
        if (-not $prop -or $null -eq $prop.Value) { return $true }
        $bytes = [byte[]]$prop.Value
        if ($bytes.Length -ge 1) {
            return (($bytes[0] % 2) -eq 0)
        }
    } catch { }
    return $true
}

function Get-WinForgeStartupItems {
    <# Enumerates active and disabled Windows Run registry startup entries cleanly for user/system hives. #>
    $sources = @(
        @{
            Scope        = "HKCU"
            Label        = "Current User"
            RunPath      = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
            ApprovedPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run"
            RequiresAdm  = $false
        },
        @{
            Scope        = "HKLM64"
            Label        = "Local Machine"
            RunPath      = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run"
            ApprovedPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run"
            RequiresAdm  = $true
        },
        @{
            Scope        = "HKLM32"
            Label        = "Local Machine (x86)"
            RunPath      = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"
            ApprovedPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32"
            RequiresAdm  = $true
        }
    )

    $items = @()
    $skipProps = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($sp in @("PSPath", "PSParentPath", "PSChildName", "PSDrive", "PSProvider")) { $null = $skipProps.Add($sp) }

    foreach ($src in $sources) {
        if (-not (Test-Path -LiteralPath $src.RunPath)) { continue }
        try {
            $props = Get-ItemProperty -LiteralPath $src.RunPath -ErrorAction SilentlyContinue
            if (-not $props) { continue }
            foreach ($p in $props.PSObject.Properties) {
                if ($skipProps.Contains($p.Name)) { continue }
                $cmd = [string]$p.Value
                if ([string]::IsNullOrWhiteSpace($cmd)) { continue }
                $enabled = Get-WinForgeStartupApprovedState -ApprovedRegPath $src.ApprovedPath -ValueName $p.Name
                $items += [PSCustomObject]@{
                    Id           = "$($src.Scope)::$($p.Name)"
                    Name         = $p.Name
                    Command      = $cmd
                    Scope        = $src.Scope
                    ScopeLabel   = $src.Label
                    RunPath      = $src.RunPath
                    ApprovedPath = $src.ApprovedPath
                    RequiresAdm  = [bool]$src.RequiresAdm
                    IsEnabled    = [bool]$enabled
                }
            }
        } catch { }
    }

    return ($items | Sort-Object Name, ScopeLabel)
}

function Set-WinForgeStartupItemState {
    <# Enables or disables a Run startup entry non-destructively via Windows StartupApproved\Run binary flags. #>
    param(
        [Parameter(Mandatory = $true)]$StartupItem,
        [Parameter(Mandatory = $true)][bool]$Enabled
    )

    if (-not $StartupItem -or -not $StartupItem.ApprovedPath -or -not $StartupItem.Name) {
        return $false
    }
    if ($StartupItem.RequiresAdm -and (-not (Test-WinForgeAdmin))) {
        Write-WinForgeLog -Level "WARN" -Component "Startup" -Message "Administrator rights required to change system-wide startup entry '$($StartupItem.Name)'."
        return $false
    }

    try {
        if (-not (Test-Path -LiteralPath $StartupItem.ApprovedPath)) {
            $null = New-Item -Path $StartupItem.ApprovedPath -Force -ErrorAction Stop
        }
        [byte[]]$payload = New-Object byte[] 12
        $payload[0] = if ($Enabled) { 0x02 } else { 0x03 }
        if (-not $Enabled) {
            $ftBytes = [BitConverter]::GetBytes([DateTime]::UtcNow.ToFileTimeUtc())
            [Array]::Copy($ftBytes, 0, $payload, 4, 8)
        }
        Set-ItemProperty -LiteralPath $StartupItem.ApprovedPath -Name $StartupItem.Name -Value $payload -Type Binary -Force -ErrorAction Stop
        $stateWord = if ($Enabled) { "Enabled" } else { "Disabled" }
        Write-WinForgeLog -Level "OK" -Component "Startup" -Message "$stateWord startup entry '$($StartupItem.Name)' ($($StartupItem.ScopeLabel))."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Startup" -Message "Failed updating startup entry '$($StartupItem.Name)': $($_.Exception.Message)"
        return $false
    }
}
