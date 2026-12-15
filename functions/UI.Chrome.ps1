# WinForge UI Chrome & Telemetry - DWM Dark Titlebar, Image Helpers, Palette & Telemetry Strip

function Set-WinForgeWindowChrome {
    param([Parameter(Mandatory = $true)][System.Windows.Window]$Window)
    try {
        $wa = [System.Windows.SystemParameters]::WorkArea
        if ($wa.Width -gt 0 -and $wa.Height -gt 0) {
            if ($Window.Width -gt ($wa.Width - 24)) { $Window.Width = [Math]::Max(640, ($wa.Width - 24)) }
            if ($Window.Height -gt ($wa.Height - 24)) { $Window.Height = [Math]::Max(460, ($wa.Height - 24)) }
            if ($Window.MinHeight -gt $Window.Height) { $Window.MinHeight = $Window.Height }
            if ($Window.MinWidth -gt $Window.Width) { $Window.MinWidth = $Window.Width }
        }
    } catch { }
    $Window.Add_SourceInitialized({
        try {
            if (-not ('WinForge.DwmNative' -as [type])) {
                Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace WinForge {
    public static class DwmNative {
        [DllImport("dwmapi.dll")]
        public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
    }
}
"@ -ErrorAction SilentlyContinue
            }
            $helper = New-Object System.Windows.Interop.WindowInteropHelper($this)
            $hwnd = $helper.Handle
            if ($hwnd -ne [IntPtr]::Zero) {
                $dark = 1
                # DWMWA_USE_IMMUTABLE_DARK_MODE (20 on Win10 2004+/Win11, 19 on older Win10)
                $null = [WinForge.DwmNative]::DwmSetWindowAttribute($hwnd, 20, [ref]$dark, 4)
                $null = [WinForge.DwmNative]::DwmSetWindowAttribute($hwnd, 19, [ref]$dark, 4)
                # DWMWA_WINDOW_CORNER_PREFERENCE (33) -> DWMWCP_ROUND (2) on Win11
                $round = 2
                $null = [WinForge.DwmNative]::DwmSetWindowAttribute($hwnd, 33, [ref]$round, 4)
            }
        } catch { }
    })
}

function Register-WinForgeChromeControls {
    <# Wires Sparkle/Win11Debloat custom frameless titlebar buttons, maximize margin adjustment, and collapsible rail toggle. #>
    param([Parameter(Mandatory = $true)][System.Windows.Window]$Window)

    $sync.SidebarCollapsed = $false
    $updateMaxState = {
        $isMax = ($Window.WindowState -eq [System.Windows.WindowState]::Maximized)
        if ($sync.Controls["TxtWindowMaxGlyph"]) {
            $sync.Controls["TxtWindowMaxGlyph"].Text = if ($isMax) { [string][char]0xE923 } else { [string][char]0xE922 }
        }
        if ($sync.Controls["RootWindowBorder"]) {
            $sync.Controls["RootWindowBorder"].Margin = if ($isMax) { New-Object System.Windows.Thickness(7) } else { New-Object System.Windows.Thickness(0) }
        }
    }
    $Window.Add_StateChanged($updateMaxState)
    & $updateMaxState

    if ($sync.Controls["BtnWindowMin"]) {
        $sync.Controls["BtnWindowMin"].Add_Click({
            $Window.WindowState = [System.Windows.WindowState]::Minimized
        }.GetNewClosure())
    }
    if ($sync.Controls["BtnWindowMax"]) {
        $sync.Controls["BtnWindowMax"].Add_Click({
            $Window.WindowState = if ($Window.WindowState -eq [System.Windows.WindowState]::Maximized) {
                [System.Windows.WindowState]::Normal
            } else {
                [System.Windows.WindowState]::Maximized
            }
        }.GetNewClosure())
    }
    if ($sync.Controls["BtnWindowClose"]) {
        $sync.Controls["BtnWindowClose"].Add_Click({
            $Window.Close()
        }.GetNewClosure())
    }
    if ($sync.Controls["BtnToggleSidebar"]) {
        $sync.Controls["BtnToggleSidebar"].Add_Click({
            $sync.SidebarCollapsed = (-not [bool]$sync.SidebarCollapsed)
            $isCol = [bool]$sync.SidebarCollapsed
            $vis = if ($isCol) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
            if ($sync.Controls["SidebarNav"]) {
                $sync.Controls["SidebarNav"].Width = if ($isCol) { 62 } else { 232 }
            }
            foreach ($name in @("TxtSideNavSection", "BorderSideDock", "TxtSideNavLabel0", "TxtSideNavLabel1", "TxtSideNavLabel2", "TxtSideNavLabel3", "TxtSideNavLabel4", "TxtSideNavLabel5")) {
                if ($sync.Controls[$name]) { $sync.Controls[$name].Visibility = $vis }
            }
        })
    }
}

function ConvertFrom-WinForgeBase64Image {
    param([string]$Base64Text)
    if ([string]::IsNullOrWhiteSpace($Base64Text)) { return $null }
    try {
        $bytes = [Convert]::FromBase64String($Base64Text)
        $ms = New-Object System.IO.MemoryStream(, $bytes)
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bmp.StreamSource = $ms
        $bmp.EndInit()
        $bmp.Freeze()
        $ms.Dispose()
        return $bmp
    } catch {
        return $null
    }
}

function Get-WinForgeStatusPalette {
    param([string]$StatusKind)
    switch ($StatusKind) {
        "positive" { return @{ Bg = "#12261C"; Dot = "#4ADE80"; Fg = "#86EFAC" } }
        "warn"     { return @{ Bg = "#2A1F12"; Dot = "#FBBF24"; Fg = "#FDE68A" } }
        "danger"   { return @{ Bg = "#2C1619"; Dot = "#F87171"; Fg = "#FCA5A5" } }
        "info"     { return @{ Bg = "#142336"; Dot = "#38BDF8"; Fg = "#7DD3FC" } }
        default    { return @{ Bg = "#1E2633"; Dot = "#64748B"; Fg = "#94A3B8" } }
    }
}

function Set-WinForgeAdminHeaderUi {
    <# Updates header admin badge and elevation button state from an admin boolean without blocking calls. #>
    param([bool]$IsAdmin)

    $bc = [System.Windows.Media.BrushConverter]::new()
    $badge = $sync.Controls["BadgeAdmin"]
    $txtAdmin = $sync.Controls["TxtAdminBadge"]
    if ($txtAdmin -and $badge) {
        if ($IsAdmin) {
            $txtAdmin.Text = Get-WinForgeText -Key "BadgeAdmin"
            $txtAdmin.Foreground = $bc.ConvertFromString("#4ADE80")
            $badge.Background = $bc.ConvertFromString("#172A1E")
            $badge.BorderBrush = $bc.ConvertFromString("#235334")
        } else {
            $txtAdmin.Text = Get-WinForgeText -Key "BadgeStandardUser"
            $txtAdmin.Foreground = $bc.ConvertFromString("#FBBF24")
            $badge.Background = $bc.ConvertFromString("#2A2013")
            $badge.BorderBrush = $bc.ConvertFromString("#784F16")
        }
    }
    $btnElev = $sync.Controls["BtnElevateAdmin"]
    if ($btnElev) {
        $canElev = (-not $IsAdmin) -and (($sync.EntryScriptPath -and (Test-Path -LiteralPath $sync.EntryScriptPath)) -or $sync.IsCompiled)
        $btnElev.Visibility = if ($canElev) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
}

function Set-WinForgeTelemetryView {
    <# Binds a telemetry snapshot safely when telemetry labels exist in UI. #>
    param([Parameter(Mandatory = $true)]$Telemetry)

    $sync.LastTelemetry = $Telemetry
    $sep = [char]0x00B7
    if ($sync.Controls["TelOS"]) { $sync.Controls["TelOS"].Text = $Telemetry.OSCaption }
    if ($sync.Controls["TelBuild"]) { $sync.Controls["TelBuild"].Text = $Telemetry.OSBuild }
    if ($sync.Controls["TelCPU"]) { $sync.Controls["TelCPU"].Text = $Telemetry.CPUName }
    if ($sync.Controls["TelHost"]) { $sync.Controls["TelHost"].Text = "$($Telemetry.ComputerName)  $sep  $($Telemetry.UptimeText)" }
    if ($sync.Controls["TelRAM"]) { $sync.Controls["TelRAM"].Text = "$($Telemetry.RAMTotalGB) GB RAM" }
    if ($sync.Controls["TelDisk"]) { $sync.Controls["TelDisk"].Text = "$($Telemetry.DiskDrive) $($Telemetry.DiskFreeGB) / $($Telemetry.DiskTotalGB) GB" }
    if ($sync.Controls["TelWinget"]) {
        $sync.Controls["TelWinget"].Text = if ($Telemetry.WingetReady) { Get-WinForgeText -Key "TelWingetReady" } else { Get-WinForgeText -Key "TelWingetMissing" }
        $sync.Controls["TelWinget"].Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($(if ($Telemetry.WingetReady) { "#4ADE80" } else { "#FBBF24" }))
    }
    if ($sync.Controls["TelPS"]) { $sync.Controls["TelPS"].Text = "PS $($Telemetry.PSVersion)" }
    if ($sync.Controls["TelSecurity"]) {
        $tpmTxt = if ($Telemetry.TpmReady) { "TPM 2.0" } else { "TPM Off" }
        $sbTxt  = if ($Telemetry.SecureBootState) { "SB $($Telemetry.SecureBootState)" } else { "SB N/A" }
        $sync.Controls["TelSecurity"].Text = "$tpmTxt  $sep  $sbTxt"
    }

    Set-WinForgeAdminHeaderUi -IsAdmin ([bool]$Telemetry.IsAdmin)
}

function Update-WinForgeTelemetry {
    param([switch]$Async)

    if ($Async) {
        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
            return @{
                Telemetry  = (Get-WinForgeSystemTelemetry)
                CurrentDns = (Get-WinForgeCurrentDnsSummary)
            }
        } -OnComplete {
            param($res)
            $t = if ($res -and $res.Telemetry) { $res.Telemetry } else { $res }
            if ($res -and $res.ContainsKey("CurrentDns")) {
                $sync.CurrentDnsSummary = [string]$res.CurrentDns
                if (Get-Command Update-WinForgeDnsBenchmarkUi -ErrorAction SilentlyContinue) {
                    Update-WinForgeDnsBenchmarkUi
                }
            }
            if (-not $t) { return }
            Set-WinForgeTelemetryView -Telemetry $t
            if ((-not $sync.UserOverrodeSelections) -and ($sync.SelectedHomeProfile -in @("DeveloperWorkstation", "GamingLowLatency")) -and (-not $t.HasBattery) -and $sync.TweakItems) {
                $tw = $sync.TweakItems | Where-Object { $_.Id -eq "WinForge_UltimatePerformance" } | Select-Object -First 1
                if ($tw -and $tw.StateKey -ne "StatusApplied") {
                    $tw.IsSelected = $true
                    Update-WinForgeTweaksView
                }
            }
            if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        }
        return
    }

    $t = Get-WinForgeSystemTelemetry
    if ($t) { Set-WinForgeTelemetryView -Telemetry $t }
}

function Invoke-WinForgeElevate {
    <# Relaunches WinForge with UAC elevation, supporting file and in-memory iex runs while preserving step and selections via %TEMP%\WinForge. #>
    $workDir = Get-WinForgeTempDir
    $entry = if ($sync.EntryScriptPath -and (Test-Path -LiteralPath $sync.EntryScriptPath)) {
        $sync.EntryScriptPath
    } elseif (Get-Command Resolve-WinForgeElevationScript -ErrorAction SilentlyContinue) {
        Resolve-WinForgeElevationScript -CurrentPath "" -WorkDir $workDir
    } else {
        ""
    }
    if (-not $entry -or -not (Test-Path -LiteralPath $entry)) {
        Write-WinForgeLog -Level "WARN" -Component "Elevation" -Message "Unable to locate or stage WinForge script for UAC elevation."
        return $false
    }
    $isTmpEntry = ($entry -like "*winforge_uac_entry.ps1")
    $statePath = Join-Path $workDir "elevate_state.json"
    try {
        if (Get-Command Export-WinForgeConfig -ErrorAction SilentlyContinue) {
            $null = Export-WinForgeConfig -FilePath $statePath
        }
        $psCmd = if ($PSVersionTable.PSEdition -eq 'Core') { "pwsh.exe" } else { "powershell.exe" }
        $locArg = if ($sync.CurrentLocale) { $sync.CurrentLocale } else { "en-US" }
        $safeScript = $entry -replace "'", "''"
        $safeLoc = $locArg -replace "'", "''"
        $cmdLine = if ($isTmpEntry) {
            "`$env:WINFORGE_TMP_ENTRY = '$safeScript'; & '$safeScript' -Locale '$safeLoc'"
        } else {
            "& '$safeScript' -Locale '$safeLoc'"
        }
        $encCmd = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmdLine))
        $args = @("-ExecutionPolicy", "Bypass", "-NoProfile", "-EncodedCommand", $encCmd)
        $null = Start-Process -FilePath $psCmd -ArgumentList $args -Verb RunAs -ErrorAction Stop
        if ($sync.Form) { $sync.Form.Close() }
        return $true
    } catch {
        Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
        if ($isTmpEntry) { Remove-Item -LiteralPath $entry -Force -ErrorAction SilentlyContinue }
        Write-WinForgeLog -Level "WARN" -Component "Elevation" -Message "Elevation cancelled or failed: $($_.Exception.Message)"
        return $false
    }
}
