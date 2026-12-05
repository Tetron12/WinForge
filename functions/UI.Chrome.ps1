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
        "positive" { return @{ Bg = "#16261D"; Dot = "#4ADE80"; Fg = "#86EFAC" } }
        "warn"     { return @{ Bg = "#2A2013"; Dot = "#FBBF24"; Fg = "#FDE68A" } }
        "danger"   { return @{ Bg = "#2A1719"; Dot = "#F87171"; Fg = "#FCA5A5" } }
        "info"     { return @{ Bg = "#182538"; Dot = "#60A5FA"; Fg = "#93C5FD" } }
        default    { return @{ Bg = "#26262C"; Dot = "#71717A"; Fg = "#A1A1AA" } }
    }
}

function Refresh-WinForgeTelemetry {
    $t = Get-WinForgeSystemTelemetry
    if (-not $t) { return }
    $sync.LastTelemetry = $t

    $sep = [char]0x00B7
    $sync.Controls["TelOS"].Text = $t.OSCaption
    $sync.Controls["TelBuild"].Text = $t.OSBuild
    $sync.Controls["TelCPU"].Text = $t.CPUName
    $sync.Controls["TelHost"].Text = "$($t.ComputerName)  $sep  $($t.UptimeText)"
    $sync.Controls["TelRAM"].Text = "$($t.RAMTotalGB) GB RAM"
    $sync.Controls["TelDisk"].Text = "$($t.DiskDrive) $($t.DiskFreeGB) / $($t.DiskTotalGB) GB"
    $sync.Controls["TelWinget"].Text = if ($t.WingetReady) { Get-WinForgeText -Key "TelWingetReady" } else { Get-WinForgeText -Key "TelWingetMissing" }
    $sync.Controls["TelWinget"].Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($(if ($t.WingetReady) { "#4ADE80" } else { "#FBBF24" }))
    $sync.Controls["TelPS"].Text = "PS $($t.PSVersion)"

    $badge = $sync.Controls["BadgeAdmin"]
    $txtAdmin = $sync.Controls["TxtAdminBadge"]
    if ($t.IsAdmin) {
        $txtAdmin.Text = Get-WinForgeText -Key "BadgeAdmin"
    } else {
        $txtAdmin.Text = Get-WinForgeText -Key "BadgeStandardUser"
        $txtAdmin.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#FBBF24")
        $badge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#2A2013")
        $badge.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#784F16")
    }
    $btnElev = $sync.Controls["BtnElevateAdmin"]
    if ($btnElev) {
        $canElev = (-not $t.IsAdmin) -and $sync.EntryScriptPath -and (Test-Path -LiteralPath $sync.EntryScriptPath)
        $btnElev.Visibility = if ($canElev) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
}

function Invoke-WinForgeElevate {
    <# Relaunches WinForge with UAC elevation using the active locale when started from a script file. #>
    if (-not $sync.EntryScriptPath -or -not (Test-Path -LiteralPath $sync.EntryScriptPath)) {
        Write-WinForgeLog -Level "WARN" -Component "Elevation" -Message "Restart as Administrator is only available when running from a script file."
        return $false
    }
    try {
        $psCmd = if ($PSVersionTable.PSEdition -eq 'Core') { "pwsh.exe" } else { "powershell.exe" }
        $locArg = if ($sync.CurrentLocale) { $sync.CurrentLocale } else { "en-US" }
        $safeScript = $sync.EntryScriptPath -replace "'", "''"
        $safeLoc = $locArg -replace "'", "''"
        $encCmd = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes("& '$safeScript' -Locale '$safeLoc'"))
        $args = @("-ExecutionPolicy", "Bypass", "-NoProfile", "-EncodedCommand", $encCmd)
        $null = Start-Process -FilePath $psCmd -ArgumentList $args -Verb RunAs -ErrorAction Stop
        if ($sync.Form) { $sync.Form.Close() }
        return $true
    } catch {
        Write-WinForgeLog -Level "WARN" -Component "Elevation" -Message "Elevation cancelled or failed: $($_.Exception.Message)"
        return $false
    }
}
