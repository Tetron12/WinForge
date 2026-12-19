<#
.SYNOPSIS
    WinForge - Post-Install Windows Workstation Setup & Optimization Suite
.DESCRIPTION
    Unified Windows post-installation workstation setup, batch Winget application installer,
    hardware-aware GPU driver advisor, Appx app cleanup, reversible registry tweaks,
    DoH DNS configuration, and 24-language localized WPF interface.
.PARAMETER Config
    Path to an exported JSON profile file to apply headlessly.
.PARAMETER Preset
    Built-in setup profile key to apply headlessly (EssentialFresh, DeveloperWorkstation, GamingLowLatency, or MinimalPrivacy).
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
    Reverts tweaks defined in the target preset or JSON configuration in headless mode.
.PARAMETER SkipRestorePoint
    Skips automatic System Restore Point creation during headless execution.
.PARAMETER ListPresets
    Lists built-in setup presets with application and tweak counts, then exits.
.PARAMETER WingetScope
    Optional Winget installation scope override for headless runs (user or machine).
.PARAMETER RestoreSnapshot
    Restores registry entries from the most recent pre-WinForge backup snapshot in headless mode.
.PARAMETER PowerPlan
    Optional Windows power plan GUID (or 'ULTIMATE') to activate in headless mode.
.PARAMETER Maintenance
    Optional one-shot maintenance repair task (SystemHealth, WingetReset, or NetworkFlush).
.PARAMETER ComputerName
    Optional Windows computer name (1-15 NetBIOS chars) to set in headless mode.
.PARAMETER Help
    Displays concise CLI usage instructions and exits cleanly.
.EXAMPLE
    .\WinForge.ps1
    Launches the interactive WPF setup wizard.
.EXAMPLE
    .\WinForge.ps1 -Headless -Preset DeveloperWorkstation -DryRun
    Previews all Developer preset applications, cleanup targets, and tweaks without changing Windows.
.EXAMPLE
    .\WinForge.ps1 -Headless -Config .\winforge-profile.json -SkipRestorePoint
    Applies a custom exported profile JSON headlessly without creating a restore point.
.LINK
    https://github.com/Tetron12/WinForge
#>
[CmdletBinding()]
param(
    [string]$Config = "",
    [ValidateSet("", "EssentialFresh", "DeveloperWorkstation", "GamingLowLatency", "MinimalPrivacy")]
    [string]$Preset = "",
    [string]$Locale = "",
    [switch]$NoElevation,
    [switch]$Headless,
    [switch]$DryRun,
    [switch]$DryRunGui,
    [switch]$Revert,
    [switch]$SkipRestorePoint,
    [switch]$ListPresets,
    [ValidateSet("", "user", "machine")]
    [string]$WingetScope = "",
    [switch]$RestoreSnapshot,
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
    param(
        [string]$ScriptPath,
        [hashtable]$Parameters = @{},
        [switch]$HeadlessMode
    )

    $launchData = @{
        ScriptPath = $ScriptPath
        Parameters = $Parameters
        Headless   = [bool]$HeadlessMode
    }
    $serialized = [System.Management.Automation.PSSerializer]::Serialize($launchData)
    $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($serialized))

    $bootstrap = @"
`$launchXml = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$payload'))
`$launch = [System.Management.Automation.PSSerializer]::Deserialize(`$launchXml)
`$invokeParameters = `$launch.Parameters
if (`$launch.Headless) { `$env:WINFORGE_HEADLESS_CHILD = '1' }
if (`$launch.ScriptPath -and (Test-Path -LiteralPath `$launch.ScriptPath)) {
    & `$launch.ScriptPath @invokeParameters
}
"@
    return [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($bootstrap))
}

$logDir = Join-Path $env:TEMP "WinForge"
if (-not (Test-Path -LiteralPath $logDir)) {
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
}
if ($env:WINFORGE_TMP_ENTRY -and (Test-Path -LiteralPath $env:WINFORGE_TMP_ENTRY)) {
    Remove-Item -LiteralPath $env:WINFORGE_TMP_ENTRY -Force -ErrorAction SilentlyContinue
    Remove-Item Env:WINFORGE_TMP_ENTRY -ErrorAction SilentlyContinue
}

function Resolve-WinForgeElevationScript {
    param([string]$CurrentPath, [string]$WorkDir)
    if ($CurrentPath -and (Test-Path -LiteralPath $CurrentPath)) { return $CurrentPath }
    $staged = Join-Path $WorkDir "winforge_uac_entry.ps1"
    $wc = $null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $wc = New-Object System.Net.WebClient
        $wc.Encoding = [System.Text.Encoding]::UTF8
        $rawCmd = $wc.DownloadString("https://raw.githubusercontent.com/Tetron12/WinForge/main/dist/WinForge.cmd")
        $marker = "# === WINFORGE_" + "PAYLOAD_START ==="
        $idx = $rawCmd.IndexOf($marker)
        if ($idx -ge 0) {
            $psBody = $rawCmd.Substring($idx + $marker.Length).TrimStart([char]13, [char]10)
            [System.IO.File]::WriteAllText($staged, $psBody, [System.Text.UTF8Encoding]::new($true))
        }
        if ((Test-Path -LiteralPath $staged) -and ((Get-Item -LiteralPath $staged).Length -gt 10000)) {
            return $staged
        }
    } catch { }
    finally {
        if ($wc) { $wc.Dispose() }
    }
    Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
    return ""
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $Help -and -not $ListPresets -and -not $NoElevation -and -not $isAdmin) {
    $entryForElev = Resolve-WinForgeElevationScript -CurrentPath $PSCommandPath -WorkDir $logDir
    if ($entryForElev) {
        $elevParams = @{}
        foreach ($p in $PSBoundParameters.GetEnumerator()) {
            $elevParams[$p.Key] = if ($p.Value -is [switch]) { [bool]$p.Value } else { $p.Value }
        }
        $psCmd = if ($PSVersionTable.PSEdition -eq 'Core') { "pwsh.exe" } else { "powershell.exe" }

        if ($Headless -or $Config -or $Preset -or $DryRun -or $Revert -or $RestoreSnapshot -or $PowerPlan -or $Maintenance -or $ComputerName) {
            try {
                $enc = New-WinForgeElevationCommand -ScriptPath $entryForElev -Parameters $elevParams -HeadlessMode
                if (-not $PSCommandPath) { $env:WINFORGE_TMP_ENTRY = $entryForElev }
                $elevProc = Start-Process -FilePath $psCmd -ArgumentList @("-ExecutionPolicy", "Bypass", "-NoProfile", "-EncodedCommand", $enc) -Verb RunAs -Wait -PassThru -ErrorAction Stop
                $global:LASTEXITCODE = $elevProc.ExitCode
                if ($script:WinForgeIsFileProcess) { exit $elevProc.ExitCode }
                return $elevProc.ExitCode
            } catch {
                if (-not $PSCommandPath) { Remove-Item -LiteralPath $entryForElev -Force -ErrorAction SilentlyContinue; Remove-Item Env:WINFORGE_TMP_ENTRY -ErrorAction SilentlyContinue }
                Write-Host "Elevation declined or failed: $($_.Exception.Message)" -ForegroundColor Red
                $global:LASTEXITCODE = 1
                if ($script:WinForgeIsFileProcess) { exit 1 }
                return 1
            }
        }

        $script:WinForgeKeepSelfFile = $true
        try {
            $enc = New-WinForgeElevationCommand -ScriptPath $entryForElev -Parameters $elevParams
            if (-not $PSCommandPath) { $env:WINFORGE_TMP_ENTRY = $entryForElev }
            Start-Process -FilePath $psCmd -ArgumentList @("-ExecutionPolicy", "Bypass", "-NoProfile", "-EncodedCommand", $enc) -Verb RunAs -ErrorAction Stop
            if ($script:WinForgeIsFileProcess) { exit 0 }
            return
        } catch {
            $script:WinForgeKeepSelfFile = $false
            if (-not $PSCommandPath) { Remove-Item -LiteralPath $entryForElev -Force -ErrorAction SilentlyContinue; Remove-Item Env:WINFORGE_TMP_ENTRY -ErrorAction SilentlyContinue }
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
    } catch { }
}

$ErrorActionPreference = "Continue"

if (-not $sync) {
    $sync = [Hashtable]::Synchronized(@{})
}
if (-not $sync.PendingLogQueue) {
    $sync.PendingLogQueue = [System.Collections.Concurrent.ConcurrentQueue[hashtable]]::new()
}
$sync.RequestedLocale = $Locale
$sync.EntryScriptPath = $PSCommandPath
$sync.LogFile = Join-Path $logDir "winforge.log"
if ($DryRunGui) { $sync.StartInDryRun = $true }

try {
    $Host.UI.RawUI.WindowTitle = "WinForge"
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
} catch { }

if (-not $sync.configs) {
    $sync.configs = @{}
}
