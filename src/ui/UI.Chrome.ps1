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
            $Window.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual
            $Window.Left = [Math]::Round($wa.Left + (($wa.Width - $Window.Width) / 2))
            $Window.Top  = [Math]::Round($wa.Top  + (($wa.Height - $Window.Height) / 2))
        }
    } catch { <# Centering fallback handled by WPF WindowStartupLocation #> $null = $_ }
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
        } catch { <# Rounded DWM frame is optional on older builds #> $null = $_ }
    })
}

function Register-WinForgeChromeControls {
    <# Wires custom frameless titlebar buttons and maximize margin adjustment. #>
    param([Parameter(Mandatory = $true)][System.Windows.Window]$Window)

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

function Set-WinForgeTelemetryView {
    <# Stores the latest system telemetry snapshot in shared state. #>
    param([Parameter(Mandatory = $true)]$Telemetry)

    $sync.LastTelemetry = $Telemetry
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
            if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        }
        return
    }

    $t = Get-WinForgeSystemTelemetry
    if ($t) { Set-WinForgeTelemetryView -Telemetry $t }
}

function Invoke-WinForgeElevate {
    <# Relaunches WinForge with UAC elevation, preserving step, dry-run mode, AutoApply intent, and selections via %TEMP%\WinForge. #>
    param([switch]$AutoApply)

    $workDir = Get-WinForgeTempDir
    $entry = if ($sync.EntryScriptPath -and (Test-Path -LiteralPath $sync.EntryScriptPath)) {
        $sync.EntryScriptPath
    } elseif (Get-Command Resolve-WinForgeElevationScript -ErrorAction SilentlyContinue) {
        Resolve-WinForgeElevationScript -CurrentPath ""
    } else {
        ""
    }
    if (-not $entry -or -not (Test-Path -LiteralPath $entry)) {
        Write-WinForgeLog -Level "WARN" -Component "Elevation" -Message "Unable to locate or stage WinForge script for UAC elevation."
        return $false
    }
    $statePath = Join-Path $workDir "elevate_state.json"
    try {
        $sync["PendingAutoApplyAfterElevate"] = [bool]$AutoApply
        $stateHash = ""
        if (Get-Command Export-WinForgeConfig -ErrorAction SilentlyContinue) {
            $exportedOk = Export-WinForgeConfig -FilePath $statePath
            if ($exportedOk -and (Test-Path -LiteralPath $statePath)) {
                $shaSt = [System.Security.Cryptography.SHA256]::Create()
                try {
                    $stBytes = [System.IO.File]::ReadAllBytes($statePath)
                    $stateHash = [BitConverter]::ToString($shaSt.ComputeHash($stBytes)).Replace("-", "").ToLowerInvariant()
                } finally {
                    $shaSt.Dispose()
                }
            }
        }
        $psCmd = if ($PSVersionTable.PSEdition -eq 'Core') { "pwsh.exe" } else { "powershell.exe" }
        $locArg = if ($sync.CurrentLocale) { $sync.CurrentLocale } else { "en-US" }
        $isDryGui = [bool]($sync.StartInDryRun -or ($sync.Controls -and $sync.Controls["ChkDryRunGui"] -and $sync.Controls["ChkDryRunGui"].IsChecked))
        $elevParams = @{ Locale = $locArg }
        if ($isDryGui) { $elevParams["DryRunGui"] = $true }
        if (Get-Command New-WinForgeElevationCommand -ErrorAction SilentlyContinue) {
            $encCmd = New-WinForgeElevationCommand -ScriptPath $entry -Parameters $elevParams -StatePath $statePath -ExpectedStateHash $stateHash
        } else {
            Write-WinForgeLog -Level "ERROR" -Component "Elevation" -Message "SHA-256 elevation builder unavailable; aborting unpinned elevation."
            return $false
        }
        $argList = @("-ExecutionPolicy", "Bypass", "-NoProfile", "-EncodedCommand", $encCmd)
        $null = Start-Process -FilePath $psCmd -ArgumentList $argList -Verb RunAs -ErrorAction Stop
        if ($sync.Form) { $sync.Form.Close() }
        return $true
    } catch {
        $sync["PendingAutoApplyAfterElevate"] = $false
        Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
        Write-WinForgeLog -Level "WARN" -Component "Elevation" -Message "Elevation cancelled or failed: $($_.Exception.Message)"
        return $false
    }
}
