<#
.SYNOPSIS
    WinForge - Post-Install Windows Workstation Setup & Optimization Suite
.DESCRIPTION
    Unified Windows post-installation workstation setup, batch Winget application installer,
    hardware-aware GPU driver advisor, Appx app cleanup, reversible registry tweaks,
    DoH DNS configuration, and 24-language localized WPF interface.
.PARAMETER Config
    Path to an exported JSON profile file to apply headlessly.
.PARAMETER Locale
    Preferred UI/log locale code (for example, en-US, tr-TR, de-DE, ja-JP).
.PARAMETER NoElevation
    Skips automatic UAC elevation and runs in the current privilege context.
.PARAMETER Headless
    Runs setup actions without launching the graphical WPF wizard.
.PARAMETER DryRun
    Previews planned headless actions safely without modifying Windows.
.PARAMETER DryRunGui
    Launches the interactive WPF wizard with Dry-Run simulation mode pre-enabled so no changes are applied to Windows.
.PARAMETER Revert
    Reverts tweaks in the default setup or JSON configuration in headless mode.
.PARAMETER SkipRestorePoint
    Skips automatic System Restore Point creation during headless execution.
.PARAMETER WingetScope
    Optional Winget installation scope override for headless runs (user or machine).
.PARAMETER RestoreSnapshot
    Restores registry entries from the most recent pre-WinForge backup snapshot in headless mode.
.PARAMETER RestoreUndo
    Restores the most recent full pre-WinForge undo state (registry, hosts, DNS/DoH, power, services, tasks, hibernation) in headless mode.
.PARAMETER PowerPlan
    Optional Windows power plan GUID (or 'ULTIMATE') to activate in headless mode.
.PARAMETER Maintenance
    Optional one-shot maintenance repair task (SystemHealth, WingetReset, or NetworkFlush).
.PARAMETER ComputerName
    Optional Windows computer name (1-15 NetBIOS chars) to set in headless mode.
.PARAMETER Help
    Displays concise CLI usage instructions and exits cleanly.
.EXAMPLE
    .\WinForge.cmd
    Launches the interactive WPF setup wizard.
.EXAMPLE
    .\WinForge.cmd -Headless -DryRun
    Previews all default tweaks, cleanup targets, and services without changing Windows.
.EXAMPLE
    .\WinForge.cmd -Headless -Config .\winforge-profile.json -SkipRestorePoint
    Applies a custom exported profile JSON headlessly without creating a restore point.
.LINK
    https://github.com/Tetron12/WinForge
#>
[CmdletBinding()]
param(
    [string]$Config = "",
    [string]$Locale = "",
    [switch]$NoElevation,
    [switch]$Headless,
    [switch]$DryRun,
    [switch]$DryRunGui,
    [switch]$Revert,
    [switch]$SkipRestorePoint,
    [ValidateSet("", "user", "machine")]
    [string]$WingetScope = "",
    [switch]$RestoreSnapshot,
    [switch]$RestoreUndo,
    [string]$PowerPlan = "",
    [ValidateSet("", "SystemHealth", "WingetReset", "NetworkFlush")]
    [string]$Maintenance = "",
    [string]$ComputerName = "",
    [switch]$Help
)

function Test-WinForgeOwnsFileProcess {
    param(
        [string]$ScriptPath = $PSCommandPath,
        [string[]]$CommandLineArgs = [Environment]::GetCommandLineArgs()
    )

    if ([string]::IsNullOrWhiteSpace($ScriptPath)) { return $false }

    $hostOptionKinds = [ordered]@{
        Command = "Command"; EncodedCommand = "Command"; CommandWithArgs = "Command"; File = "File"
        ConfigurationFile = "Value"; ConfigurationName = "Value"; CustomPipeName = "Value"; ExecutionPolicy = "Value"
        InputFormat = "Value"; Interactive = "Switch"; Login = "Switch"; MTA = "Switch"; NoLogo = "Switch"
        NonInteractive = "Switch"; NoProfile = "Switch"; NoProfileLoadTime = "Switch"; OutputFormat = "Value"
        PSConsoleFile = "Value"; SettingsFile = "Value"; SSHServerMode = "Switch"; STA = "Switch"
        Version = "Value"; WindowStyle = "Value"; WorkingDirectory = "Value"; NoExit = "NoExit"
    }
    $hostOptionAliases = @{
        c = "Command"; cwa = "Command"; e = "Command"; ec = "Command"; f = "File"; noe = "NoExit"
        config = "Value"; ConfigName = "Value"; CustomPipe = "Value"; ep = "Value"; ex = "Value"
        i = "Switch"; Input = "Value"; In = "Value"; if = "Value"; Output = "Value"; Out = "Value"; of = "Value"
        Settings = "Value"; Window = "Value"; w = "Value"; Working = "Value"; wd = "Value"
    }

    for ($index = 1; $index -lt $CommandLineArgs.Count; $index++) {
        $arg = $CommandLineArgs[$index]
        $optionKind = $null
        if (-not [string]::IsNullOrWhiteSpace($arg) -and $arg.StartsWith("-")) {
            $optName = $arg.TrimStart("-")
            if ($hostOptionAliases.ContainsKey($optName)) {
                $optionKind = $hostOptionAliases[$optName]
            } else {
                $matchedOptions = @($hostOptionKinds.Keys | Where-Object { $_.StartsWith($optName, [StringComparison]::OrdinalIgnoreCase) })
                $kinds = @($matchedOptions | ForEach-Object { $hostOptionKinds[$_] } | Select-Object -Unique)
                if ($kinds.Count -eq 1) { $optionKind = $kinds[0] }
            }
        }
        switch ($optionKind) {
            "Command" { return $false }
            "NoExit"  { return $false }
            "Switch"  { continue }
            "File"    {
                if ($index + 1 -ge $CommandLineArgs.Count) { return $false }
                $fileTarget = $CommandLineArgs[$index + 1]
                if ([string]::IsNullOrWhiteSpace($fileTarget) -or $fileTarget -eq "-") { return $false }
                try {
                    return [string]::Equals([IO.Path]::GetFullPath($fileTarget), [IO.Path]::GetFullPath($ScriptPath), [StringComparison]::OrdinalIgnoreCase)
                } catch {
                    return $false
                }
            }
            "Value"   { $index++; continue }
        }
        if ($arg.StartsWith("-")) { continue }
        try {
            return [string]::Equals([IO.Path]::GetFullPath($arg), [IO.Path]::GetFullPath($ScriptPath), [StringComparison]::OrdinalIgnoreCase)
        } catch {
            return $false
        }
    }
    return $false
}

$script:WinForgeIsFileProcess = Test-WinForgeOwnsFileProcess

if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    Write-Host "WinForge cannot run because PowerShell LanguageMode is restricted by security policies." -ForegroundColor Red
    $global:LASTEXITCODE = 1
    if ($env:WINFORGE_HEADLESS_CHILD -eq "1" -or $script:WinForgeIsFileProcess) { exit 1 }
    return 1
}

function New-WinForgeElevationCommand {
    <# Builds a SHA-256-pinned elevated bootstrap that stages payload inside an Admin-only ProgramData directory (prevents %TEMP% TOCTOU). #>
    param(
        [string]$ScriptPath,
        [hashtable]$Parameters = @{},
        [switch]$HeadlessMode,
        [string]$StatePath = "",
        [string]$ExpectedStateHash = ""
    )

    $expectedHash = ""
    $cmdSourcePath = if ($env:WF_CMD -and (Test-Path -LiteralPath $env:WF_CMD)) { $env:WF_CMD } else { "" }
    $hashBytes = $null
    if ($cmdSourcePath) {
        try {
            $marker = '# === WINFORGE_' + 'PAYLOAD_START ==='
            $cmdText = [System.IO.File]::ReadAllText($cmdSourcePath, [System.Text.Encoding]::UTF8)
            $idx = $cmdText.IndexOf($marker)
            if ($idx -ge 0) {
                $extracted = $cmdText.Substring($idx + $marker.Length).TrimStart([char]13, [char]10)
                $bom = [byte[]](0xEF, 0xBB, 0xBF)
                $body = [System.Text.Encoding]::UTF8.GetBytes($extracted)
                $hashBytes = New-Object byte[] ($bom.Length + $body.Length)
                [Array]::Copy($bom, 0, $hashBytes, 0, $bom.Length)
                [Array]::Copy($body, 0, $hashBytes, $bom.Length, $body.Length)
            }
        } catch {
            Write-Verbose "Elevation payload read fallback: $($_.Exception.Message)"
        }
    }
    if (-not $hashBytes -and $ScriptPath -and (Test-Path -LiteralPath $ScriptPath)) {
        try { $hashBytes = [System.IO.File]::ReadAllBytes($ScriptPath) } catch { Write-Verbose "Script hash read failed: $($_.Exception.Message)" }
    }
    if ($hashBytes) {
        try {
            $sha = [System.Security.Cryptography.SHA256]::Create()
            try {
                $expectedHash = [BitConverter]::ToString($sha.ComputeHash($hashBytes)).Replace("-", "").ToLowerInvariant()
            } finally {
                $sha.Dispose()
            }
        } catch {
            Write-Verbose "SHA-256 compute skipped: $($_.Exception.Message)"
        }
    }

    $launchData = @{
        ScriptPath        = $ScriptPath
        CmdSourcePath     = $cmdSourcePath
        ExpectedHash      = $expectedHash
        Parameters        = $Parameters
        Headless          = [bool]$HeadlessMode
        StatePath         = $StatePath
        ExpectedStateHash = $ExpectedStateHash
    }
    $serialized = [System.Management.Automation.PSSerializer]::Serialize($launchData)
    $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($serialized))

    $bootstrap = @"
`$ErrorActionPreference = 'Stop'
`$launchXml = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$payload'))
`$launch = [System.Management.Automation.PSSerializer]::Deserialize(`$launchXml)
`$invokeParameters = `$launch.Parameters
if (`$launch.Headless) { `$env:WINFORGE_HEADLESS_CHILD = '1' }

`$isElevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
`$srcBytes = `$null
if (`$launch.CmdSourcePath -and (Test-Path -LiteralPath `$launch.CmdSourcePath)) {
    `$marker = '# === WINFORGE_' + 'PAYLOAD_START ==='
    `$cmdText = [System.IO.File]::ReadAllText(`$launch.CmdSourcePath, [System.Text.Encoding]::UTF8)
    `$idx = `$cmdText.IndexOf(`$marker)
    if (`$idx -ge 0) {
        `$extracted = `$cmdText.Substring(`$idx + `$marker.Length).TrimStart([char]13, [char]10)
        `$bom = [byte[]](0xEF, 0xBB, 0xBF)
        `$body = [System.Text.Encoding]::UTF8.GetBytes(`$extracted)
        `$srcBytes = New-Object byte[] (`$bom.Length + `$body.Length)
        [Array]::Copy(`$bom, 0, `$srcBytes, 0, `$bom.Length)
        [Array]::Copy(`$body, 0, `$srcBytes, `$bom.Length, `$body.Length)
    }
}
if (-not `$srcBytes -and `$launch.ScriptPath -and (Test-Path -LiteralPath `$launch.ScriptPath)) {
    `$srcBytes = [System.IO.File]::ReadAllBytes(`$launch.ScriptPath)
}
if (-not `$srcBytes) { throw 'WinForge elevation source payload not found.' }

if (-not `$launch.ExpectedHash) {
    throw 'WinForge elevation aborted: missing expected payload SHA-256 hash.'
}
`$sha = [System.Security.Cryptography.SHA256]::Create()
try {
    `$actualHash = [BitConverter]::ToString(`$sha.ComputeHash(`$srcBytes)).Replace('-', '').ToLowerInvariant()
} finally {
    `$sha.Dispose()
}
if (`$actualHash -ne `$launch.ExpectedHash) {
    throw 'WinForge elevation aborted: payload SHA-256 mismatch (file changed before elevation).'
}

`$runPath = `$launch.ScriptPath
`$cleanupPath = ''
if (`$isElevated) {
    `$secRoot = Join-Path `$env:ProgramData 'WinForge'
    `$secDir  = Join-Path `$secRoot 'runtime'
    foreach (`$d in @(`$secRoot, `$secDir)) {
        if (-not (Test-Path -LiteralPath `$d)) {
            New-Item -ItemType Directory -Force -Path `$d | Out-Null
        }
        `$dItem = Get-Item -LiteralPath `$d -Force -ErrorAction Stop
        if (`$dItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            throw "WinForge elevation aborted: staging directory '`$d' is a symlink/junction."
        }
        `$acl = New-Object System.Security.AccessControl.DirectorySecurity
        `$acl.SetAccessRuleProtection(`$true, `$false)
        `$sysSid = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-18')
        `$admSid = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')
        `$inherit = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
        `$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(`$sysSid, 'FullControl', `$inherit, 'None', 'Allow')))
        `$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(`$admSid, 'FullControl', `$inherit, 'None', 'Allow')))
        Set-Acl -LiteralPath `$d -AclObject `$acl
    }
    `$runPath = Join-Path `$secDir ('winforge_elevated_' + [guid]::NewGuid().ToString('N') + '.ps1')
    [System.IO.File]::WriteAllBytes(`$runPath, `$srcBytes)
    `$cleanupPath = `$runPath
}

`$stateCleanupPath = ''
if (`$launch.StatePath -and `$launch.ExpectedStateHash -and (Test-Path -LiteralPath `$launch.StatePath)) {
    `$stateBytes = [System.IO.File]::ReadAllBytes(`$launch.StatePath)
    `$shaSt = [System.Security.Cryptography.SHA256]::Create()
    try {
        `$actualStHash = [BitConverter]::ToString(`$shaSt.ComputeHash(`$stateBytes)).Replace('-', '').ToLowerInvariant()
    } finally {
        `$shaSt.Dispose()
    }
    if (`$actualStHash -ne `$launch.ExpectedStateHash) {
        Remove-Item -LiteralPath `$launch.StatePath -Force -ErrorAction SilentlyContinue
        throw 'WinForge elevation aborted: elevate_state.json SHA-256 mismatch (state changed before elevation).'
    }
    if (`$isElevated) {
        `$stagedState = Join-Path `$secDir ('elevate_state_' + [guid]::NewGuid().ToString('N') + '.json')
        [System.IO.File]::WriteAllBytes(`$stagedState, `$stateBytes)
        `$env:WINFORGE_ELEVATE_STATE_FILE = `$stagedState
        `$stateCleanupPath = `$stagedState
    }
}

try {
    & `$runPath @invokeParameters
} finally {
    `$env:WINFORGE_ELEVATE_STATE_FILE = `$null
    if (`$stateCleanupPath -and (Test-Path -LiteralPath `$stateCleanupPath)) {
        Remove-Item -LiteralPath `$stateCleanupPath -Force -ErrorAction SilentlyContinue
    }
    if (`$cleanupPath -and (Test-Path -LiteralPath `$cleanupPath)) {
        Remove-Item -LiteralPath `$cleanupPath -Force -ErrorAction SilentlyContinue
    }
    if (`$launch.ScriptPath -and ([IO.Path]::GetFileName(`$launch.ScriptPath) -like 'winforge_runtime*.ps1')) {
        `$tmpRoot = [IO.Path]::GetFullPath((Join-Path `$env:TEMP 'WinForge'))
        try {
            `$spFull = [IO.Path]::GetFullPath(`$launch.ScriptPath)
            if (`$spFull.StartsWith(`$tmpRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath `$spFull)) {
                Remove-Item -LiteralPath `$spFull -Force -ErrorAction SilentlyContinue
            }
        } catch { <# Ignore best-effort temp runtime cleanup failure #> `$null = `$_ }
    }
}
"@
    return [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($bootstrap))
}

$logDir = Join-Path $env:TEMP "WinForge"
if (-not (Test-Path -LiteralPath $logDir)) {
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
}

function Resolve-WinForgeElevationScript {
    param([string]$CurrentPath)
    if ($CurrentPath -and (Test-Path -LiteralPath $CurrentPath)) { return $CurrentPath }
    if ($env:WF_CMD -and (Test-Path -LiteralPath $env:WF_CMD)) { return $env:WF_CMD }
    Write-Host "WinForge elevation requires a local WinForge.cmd file (unverified remote download disabled). Download WinForge.cmd from Releases and verify its SHA-256 hash." -ForegroundColor Yellow
    return ""
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $Help -and -not $DryRun -and -not $DryRunGui -and -not $NoElevation -and -not $isAdmin) {
    $entryForElev = Resolve-WinForgeElevationScript -CurrentPath $PSCommandPath
    if ($entryForElev) {
        $elevParams = @{}
        foreach ($p in $PSBoundParameters.GetEnumerator()) {
            $elevParams[$p.Key] = if ($p.Value -is [switch]) { [bool]$p.Value } else { $p.Value }
        }
        $psCmd = if ($PSVersionTable.PSEdition -eq 'Core') { "pwsh.exe" } else { "powershell.exe" }

        if ($Headless -or $Config -or $DryRun -or $Revert -or $RestoreSnapshot -or $RestoreUndo -or $PowerPlan -or $Maintenance -or $ComputerName) {
            try {
                $enc = New-WinForgeElevationCommand -ScriptPath $entryForElev -Parameters $elevParams -HeadlessMode
                $elevProc = Start-Process -FilePath $psCmd -ArgumentList @("-ExecutionPolicy", "Bypass", "-NoProfile", "-EncodedCommand", $enc) -Verb RunAs -Wait -PassThru -ErrorAction Stop
                $global:LASTEXITCODE = $elevProc.ExitCode
                if ($script:WinForgeIsFileProcess) { exit $elevProc.ExitCode }
                return $elevProc.ExitCode
            } catch {
                Write-Host "Elevation declined or failed: $($_.Exception.Message)" -ForegroundColor Red
                $global:LASTEXITCODE = 1
                if ($script:WinForgeIsFileProcess) { exit 1 }
                return 1
            }
        }

        $script:WinForgeKeepSelfFile = $true
        try {
            $enc = New-WinForgeElevationCommand -ScriptPath $entryForElev -Parameters $elevParams
            Start-Process -FilePath $psCmd -ArgumentList @("-ExecutionPolicy", "Bypass", "-NoProfile", "-EncodedCommand", $enc) -Verb RunAs -ErrorAction Stop
            if ($script:WinForgeIsFileProcess) { exit 0 }
            return
        } catch {
            $script:WinForgeKeepSelfFile = $false
            # UAC declined; continue gracefully in Standard User mode
        }
    }
}

$script:WinForgeSelfRuntimeFile = if ($PSCommandPath -and ([System.IO.Path]::GetFileName($PSCommandPath) -like "winforge_runtime*.ps1")) { $PSCommandPath } else { "" }
function Remove-WinForgeSelfRuntime {
    <# Removes this launch's unpacked runtime script cleanly on exit unless handed off to UAC elevation. #>
    try {
        if ((-not $script:WinForgeKeepSelfFile) -and $script:WinForgeSelfRuntimeFile -and (Test-Path -LiteralPath $script:WinForgeSelfRuntimeFile)) {
            Remove-Item -LiteralPath $script:WinForgeSelfRuntimeFile -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Write-Verbose "Self-runtime cleanup skipped: $($_.Exception.Message)"
    }
}

$ErrorActionPreference = "Continue"

if (-not $sync) {
    $sync = [Hashtable]::Synchronized(@{})
}
if (-not $sync.PendingLogQueue) {
    $sync.PendingLogQueue = [System.Collections.Concurrent.ConcurrentQueue[hashtable]]::new()
}
$sync.RequestedLocale = $Locale
$sync.EntryScriptPath = if ($PSCommandPath) { $PSCommandPath } elseif ($env:WF_CMD -and (Test-Path -LiteralPath $env:WF_CMD)) { $env:WF_CMD } else { "" }
$sync.LogFile = Join-Path $logDir "winforge.log"
if ($DryRunGui) { $sync.StartInDryRun = $true }

try {
    $Host.UI.RawUI.WindowTitle = "WinForge"
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
} catch {
    Write-Verbose "Console title/encoding skipped: $($_.Exception.Message)"
}

# Hide console window smoothly when launching interactive WPF GUI (CLI modes keep stdout intact)
if (-not $Help -and -not $Headless -and -not $DryRun -and -not $Revert -and -not $RestoreSnapshot -and -not $RestoreUndo -and -not $PowerPlan -and -not $Maintenance -and -not $ComputerName -and -not $Config) {
    try {
        Add-Type -Namespace WinForgeNative -Name ConsoleUtil -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll")]
public static extern System.IntPtr GetConsoleWindow();
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
'@ -ErrorAction SilentlyContinue
        $hwnd = [WinForgeNative.ConsoleUtil]::GetConsoleWindow()
        if ($hwnd -ne [IntPtr]::Zero) {
            $null = [WinForgeNative.ConsoleUtil]::ShowWindow($hwnd, 0)
        }
    } catch {
        Write-Verbose "Console hide skipped: $($_.Exception.Message)"
    }
}

if (-not $sync.configs) {
    $sync.configs = @{}
}
