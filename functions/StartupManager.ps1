# WinForge Startup Manager - Registry Run & Startup Folder Inspection & Non-destructive Toggle Engine

function Get-WinForgeStartupApprovedState {
    <# Reads Windows StartupApproved binary value (0x02/even = enabled, 0x03/0x01/odd = disabled). #>
    param(
        [string]$ApprovedRegPath = "",
        [Parameter(Mandatory = $true)][string]$ValueName
    )
    try {
        if ([string]::IsNullOrWhiteSpace($ApprovedRegPath) -or (-not (Test-Path -LiteralPath $ApprovedRegPath))) { return $true }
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
    <# Enumerates active and disabled Windows Run registry and Startup folder entries cleanly for user/system scopes. #>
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
        },
        @{
            Scope        = "HKCU_RunOnce"
            Label        = "Current User (RunOnce)"
            RunPath      = "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce"
            ApprovedPath = ""
            RequiresAdm  = $false
        },
        @{
            Scope        = "HKLM64_RunOnce"
            Label        = "Local Machine (RunOnce)"
            RunPath      = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce"
            ApprovedPath = ""
            RequiresAdm  = $true
        },
        @{
            Scope        = "HKLM32_RunOnce"
            Label        = "Local Machine (x86 RunOnce)"
            RunPath      = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce"
            ApprovedPath = ""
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
                $isOrp = Test-WinForgeStartupTargetOrphan -Command $cmd
                $items += [PSCustomObject]@{
                    Id           = "$($src.Scope)::$($p.Name)"
                    Key          = "$($src.Scope)::$($p.Name)"
                    Name         = $p.Name
                    Command      = $cmd
                    Scope        = $src.Scope
                    ScopeLabel   = $src.Label
                    RunPath      = $src.RunPath
                    ApprovedPath = $src.ApprovedPath
                    RequiresAdm  = [bool]$src.RequiresAdm
                    IsEnabled    = [bool]$enabled
                    IsOrphan     = [bool]$isOrp
                }
            }
        } catch { }
    }

    $userStartupPath = [Environment]::GetFolderPath("Startup")
    $commonStartupPath = [Environment]::GetFolderPath("CommonStartup")
    $folderSources = @(
        @{
            Scope        = "StartupUser"
            Label        = "Startup Folder"
            FolderPath   = $userStartupPath
            ApprovedPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder"
            RequiresAdm  = $false
        },
        @{
            Scope        = "StartupCommon"
            Label        = "Startup Folder"
            FolderPath   = $commonStartupPath
            ApprovedPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder"
            RequiresAdm  = $true
        }
    )

    foreach ($fs in $folderSources) {
        if ([string]::IsNullOrWhiteSpace($fs.FolderPath) -or (-not (Test-Path -LiteralPath $fs.FolderPath))) { continue }
        try {
            foreach ($file in (Get-ChildItem -LiteralPath $fs.FolderPath -File -ErrorAction SilentlyContinue)) {
                if ($file.Name -ieq "desktop.ini") { continue }
                $enabled = Get-WinForgeStartupApprovedState -ApprovedRegPath $fs.ApprovedPath -ValueName $file.Name
                $isOrp = Test-WinForgeStartupTargetOrphan -Command $file.FullName
                $items += [PSCustomObject]@{
                    Id           = "$($fs.Scope)::$($file.Name)"
                    Key          = "$($fs.Scope)::$($file.Name)"
                    Name         = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
                    ValueName    = $file.Name
                    Command      = $file.FullName
                    Scope        = $fs.Scope
                    ScopeLabel   = $fs.Label
                    RunPath      = $fs.FolderPath
                    ApprovedPath = $fs.ApprovedPath
                    RequiresAdm  = [bool]$fs.RequiresAdm
                    IsEnabled    = [bool]$enabled
                    IsOrphan     = [bool]$isOrp
                }
            }
        } catch { }
    }

    if (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue) {
        try {
            $logonTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
                $_.TaskPath -notlike '\Microsoft\Windows\*' -and
                ($_.Triggers | Where-Object { $_.CimClass -and $_.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger' })
            })
            foreach ($tsk in $logonTasks) {
                $act = $tsk.Actions | Select-Object -First 1
                $exe = if ($act -and $act.Execute) { [string]$act.Execute } else { "" }
                $arg = if ($act -and $act.Arguments) { " $($act.Arguments)" } else { "" }
                $cmdStr = ($exe + $arg).Trim()
                if ([string]::IsNullOrWhiteSpace($cmdStr)) { $cmdStr = "$($tsk.TaskPath)$($tsk.TaskName)" }
                $isEn = ($tsk.State -ne 'Disabled')
                $isOrp = Test-WinForgeStartupTargetOrphan -Command $exe
                $items += [PSCustomObject]@{
                    Id           = "Task::$($tsk.TaskPath)$($tsk.TaskName)"
                    Key          = "Task::$($tsk.TaskPath)$($tsk.TaskName)"
                    Name         = $tsk.TaskName
                    TaskPath     = $tsk.TaskPath
                    TaskName     = $tsk.TaskName
                    Command      = $cmdStr
                    Scope        = "ScheduledTask"
                    ScopeLabel   = "Scheduled Task"
                    RunPath      = $tsk.TaskPath
                    ApprovedPath = $tsk.TaskPath
                    RequiresAdm  = ($tsk.Principal -and $tsk.Principal.RunLevel -eq 'Highest')
                    IsEnabled    = [bool]$isEn
                    IsOrphan     = [bool]$isOrp
                }
            }
        } catch { }
    }

    return @($items | Sort-Object Name, ScopeLabel)
}

function Set-WinForgeStartupItemState {
    <# Enables or disables a Run registry, Startup folder, or Scheduled Task startup entry safely. #>
    param(
        [Parameter(Mandatory = $true)]$StartupItem,
        [Parameter(Mandatory = $true)][bool]$Enabled
    )

    if (-not $StartupItem) { return $false }
    if ($StartupItem.Scope -eq "ScheduledTask") {
        if ($StartupItem.RequiresAdm -and (-not (Test-WinForgeAdmin))) {
            Write-WinForgeLog -Level "WARN" -Component "Startup" -Message "Administrator rights required to change scheduled startup task '$($StartupItem.Name)'."
            return $false
        }
        try {
            if ($Enabled) {
                Enable-ScheduledTask -TaskPath $StartupItem.TaskPath -TaskName $StartupItem.TaskName -ErrorAction Stop | Out-Null
            } else {
                Disable-ScheduledTask -TaskPath $StartupItem.TaskPath -TaskName $StartupItem.TaskName -ErrorAction Stop | Out-Null
            }
            $stateWord = if ($Enabled) { "Enabled" } else { "Disabled" }
            Write-WinForgeLog -Level "OK" -Component "Startup" -Message "$stateWord scheduled startup task '$($StartupItem.Name)'."
            return $true
        } catch {
            Write-WinForgeLog -Level "ERROR" -Component "Startup" -Message "Failed updating scheduled task '$($StartupItem.Name)': $($_.Exception.Message)"
            return $false
        }
    }

    $valName = if ($StartupItem.PSObject.Properties["ValueName"] -and $StartupItem.ValueName) { $StartupItem.ValueName } else { $StartupItem.Name }
    $approvedPath = if ($StartupItem.PSObject.Properties["ApprovedPath"]) { [string]$StartupItem.ApprovedPath } else { "" }
    if ([string]::IsNullOrWhiteSpace($approvedPath)) {
        Write-WinForgeLog -Level "WARN" -Component "Startup" -Message "Startup entry '$($StartupItem.Name)' ($($StartupItem.ScopeLabel)) does not support disable/enable toggle; remove it instead."
        return $false
    }
    if (-not $StartupItem -or -not $valName) {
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
        Set-ItemProperty -LiteralPath $StartupItem.ApprovedPath -Name $valName -Value $payload -Type Binary -Force -ErrorAction Stop
        $stateWord = if ($Enabled) { "Enabled" } else { "Disabled" }
        Write-WinForgeLog -Level "OK" -Component "Startup" -Message "$stateWord startup entry '$($StartupItem.Name)' ($($StartupItem.ScopeLabel))."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Startup" -Message "Failed updating startup entry '$($StartupItem.Name)': $($_.Exception.Message)"
        return $false
    }
}

function Get-WinForgeStartupExecutablePath {
    <# Extracts the underlying file path from a Startup registry command or resolves a .lnk shortcut target. #>
    param([string]$Command)

    if ([string]::IsNullOrWhiteSpace($Command)) { return "" }
    $raw = [Environment]::ExpandEnvironmentVariables($Command.Trim())
    $candidate = ""
    if ($raw -match '^"([^"]+)"') {
        $candidate = $Matches[1]
    } elseif ($raw -match '^([^\s]+\.(?:exe|cmd|bat|lnk|ps1|vbs|msc))\b') {
        $candidate = $Matches[1]
    } elseif ($raw -cmatch '^([A-Za-z]:\\.*?\.(?i:exe|cmd|bat|lnk|ps1|vbs|msc))(?:\s|$)') {
        $candidate = $Matches[1]
    } elseif (Test-Path -LiteralPath $raw -ErrorAction SilentlyContinue) {
        $candidate = $raw
    }

    if ($candidate -and ($candidate -match '\.lnk$') -and (Test-Path -LiteralPath $candidate)) {
        $sh = $null; $sc = $null
        try {
            $sh = New-Object -ComObject WScript.Shell
            $sc = $sh.CreateShortcut($candidate)
            if ($sc -and (-not [string]::IsNullOrWhiteSpace($sc.TargetPath))) {
                return [string]$sc.TargetPath
            }
        } catch { }
        finally {
            if ($sc) { try { [System.Runtime.InteropServices.Marshal]::ReleaseComObject($sc) | Out-Null } catch { } }
            if ($sh) { try { [System.Runtime.InteropServices.Marshal]::ReleaseComObject($sh) | Out-Null } catch { } }
        }
    }
    return $candidate
}

function Test-WinForgeStartupTargetOrphan {
    <# Returns true when a Startup entry explicitly points to a local executable/shortcut path that no longer exists on disk. #>
    param([string]$Command)
    if ([string]::IsNullOrWhiteSpace($Command)) { return $false }
    if ($Command -match '^(?:https?|ms-[a-z-]+|steam):') { return $false }
    $resolved = Get-WinForgeStartupExecutablePath -Command $Command
    if ([string]::IsNullOrWhiteSpace($resolved)) { return $false }
    if ($resolved -match '[\\/]' -or $resolved -cmatch '^[A-Za-z]:') {
        return (-not (Test-Path -LiteralPath $resolved -ErrorAction SilentlyContinue))
    }
    return ($null -eq (Get-Command $resolved -ErrorAction SilentlyContinue))
}

function Remove-WinForgeStartupItem {
    <# Removes an orphan or unwanted Run registry value, Startup folder file, or Scheduled Task startup entry. #>
    param([Parameter(Mandatory = $true)]$StartupItem)
    if (-not $StartupItem) { return $false }
    if ($StartupItem.RequiresAdm -and (-not (Test-WinForgeAdmin))) {
        Write-WinForgeLog -Level "WARN" -Component "Startup" -Message "Administrator rights required to remove startup entry '$($StartupItem.Name)'."
        return $false
    }
    try {
        if ($StartupItem.Scope -eq "ScheduledTask") {
            Unregister-ScheduledTask -TaskPath $StartupItem.TaskPath -TaskName $StartupItem.TaskName -Confirm:$false -ErrorAction Stop
        } elseif ($StartupItem.Scope -in @("StartupUser", "StartupCommon")) {
            if (Test-Path -LiteralPath $StartupItem.Command) {
                Remove-Item -LiteralPath $StartupItem.Command -Force -ErrorAction Stop
            }
        } else {
            if (Test-Path -LiteralPath $StartupItem.RunPath) {
                Remove-ItemProperty -LiteralPath $StartupItem.RunPath -Name $StartupItem.Name -Force -ErrorAction Stop
            }
            if ($StartupItem.PSObject.Properties["ApprovedPath"] -and $StartupItem.ApprovedPath -and (Test-Path -LiteralPath $StartupItem.ApprovedPath)) {
                Remove-ItemProperty -LiteralPath $StartupItem.ApprovedPath -Name $StartupItem.Name -Force -ErrorAction SilentlyContinue
            }
        }
        Write-WinForgeLog -Level "OK" -Component "Startup" -Message "Removed startup entry '$($StartupItem.Name)' ($($StartupItem.ScopeLabel))."
        return $true
    } catch {
        Write-WinForgeLog -Level "ERROR" -Component "Startup" -Message "Failed removing startup entry '$($StartupItem.Name)': $($_.Exception.Message)"
        return $false
    }
}

function Open-WinForgeStartupLocation {
    <# Opens Windows Explorer highlighting the executable or shortcut file of a startup entry. #>
    param([Parameter(Mandatory = $true)]$StartupItem)
    $path = Get-WinForgeStartupExecutablePath -Command ([string]$StartupItem.Command)
    if ($path -and (Test-Path -LiteralPath $path)) {
        Start-Process -FilePath "explorer.exe" -ArgumentList @("/select,`"$path`"")
        return $true
    }
    $dir = ""
    try {
        $probe = if ($path) { $path } else { [string]$StartupItem.Command }
        if ($probe) {
            $candDir = Split-Path $probe -Parent -ErrorAction SilentlyContinue
            if ($candDir -and (Test-Path -LiteralPath $candDir)) { $dir = $candDir }
        }
    } catch { }
    if ($dir) {
        Start-Process -FilePath "explorer.exe" -ArgumentList @("`"$dir`"")
        return $true
    }
    return $false
}

function Disable-WinForgeNewStartupEntries {
    <# Disables only newly added enabled startup entries not present in BaselineKeys captured before app installs. #>
    param(
        [string[]]$BaselineKeys = @(),
        [switch]$DryRun
    )

    $baseSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($bk in @($BaselineKeys)) {
        if (-not [string]::IsNullOrWhiteSpace($bk)) { $null = $baseSet.Add($bk.Trim()) }
    }

    $currentItems = @(Get-WinForgeStartupItems)
    $disabledKeys = New-Object System.Collections.Generic.List[string]
    foreach ($it in $currentItems) {
        if (-not $it -or (-not $it.IsEnabled)) { continue }
        $k = if ($it.PSObject.Properties["Key"] -and $it.Key) { [string]$it.Key } else { [string]$it.Id }
        if ($baseSet.Contains($k)) { continue }
        $ap = if ($it.PSObject.Properties["ApprovedPath"]) { [string]$it.ApprovedPath } else { "" }
        if ([string]::IsNullOrWhiteSpace($ap)) { continue }
        if ($DryRun) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Startup] Would disable new startup entry: $($it.Name) ($($it.ScopeLabel))"
            $null = $disabledKeys.Add($k)
        } else {
            if (Set-WinForgeStartupItemState -StartupItem $it -Enabled $false) {
                $null = $disabledKeys.Add($k)
            }
        }
    }
    if (-not $DryRun -and $disabledKeys.Count -gt 0) {
        Write-WinForgeLog -Level "OK" -Component "Startup" -Message "Disabled $($disabledKeys.Count) newly added startup entry(ies)."
    }
    return [PSCustomObject]@{
        DisabledCount = $disabledKeys.Count
        DisabledKeys  = @($disabledKeys)
        DryRun        = [bool]$DryRun
    }
}
