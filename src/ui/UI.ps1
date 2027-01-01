# WinForge WPF UI Controller - Window Initialization, Express Flow Wiring & Lifecycle

# === 1. Visual Tree Helpers ===

function Find-WinForgeVisualChild {
    <# Searches the WPF visual tree for the first child matching TargetType. #>
    param(
        [System.Windows.DependencyObject]$Parent,
        [Type]$TargetType
    )
    if (-not $Parent) { return $null }
    $cnt = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($Parent)
    for ($i = 0; $i -lt $cnt; $i++) {
        $ch = [System.Windows.Media.VisualTreeHelper]::GetChild($Parent, $i)
        if ($ch -is $TargetType) { return $ch }
        $sub = Find-WinForgeVisualChild -Parent $ch -TargetType $TargetType
        if ($sub) { return $sub }
    }
    return $null
}

# === 2. Window Initialization, Assets & Locale ===

function Show-WinForgeUI {
    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase
    Add-Type -AssemblyName System.Windows.Forms

    $reader = New-Object System.Xml.XmlNodeReader ([xml]$sync.XamlText)
    $window = [System.Windows.Markup.XamlReader]::Load($reader)
    Set-WinForgeWindowChrome -Window $window
    $sync.Form = $window
    $sync.Controls = @{}

    $queue = New-Object System.Collections.Queue
    $queue.Enqueue($window)
    while ($queue.Count -gt 0) {
        $el = $queue.Dequeue()
        if ($el -is [System.Windows.FrameworkElement] -and -not [string]::IsNullOrWhiteSpace($el.Name)) {
            $sync.Controls[$el.Name] = $el
        }
        if ($el -is [System.Windows.DependencyObject]) {
            foreach ($child in [System.Windows.LogicalTreeHelper]::GetChildren($el)) {
                if ($child -is [System.Windows.DependencyObject]) { $queue.Enqueue($child) }
            }
        }
    }

    Register-WinForgeChromeControls -Window $window
    $sync.StatusText = $sync.Controls["StatusText"]
    $sync.ProgressBar = $sync.Controls["ProgressBar"]
    $sync.LogEntries = New-Object System.Collections.ObjectModel.ObservableCollection[object]
    $sync.LogPlainBuffer = New-Object System.Text.StringBuilder
    if ($sync.Controls["LstLogEntries"]) {
        $sync.Controls["LstLogEntries"].ItemsSource = $sync.LogEntries
    }

    if ($sync.configs.assets) {
        if ($sync.configs.assets.LogoPng) {
            $logoImg = ConvertFrom-WinForgeBase64Image $sync.configs.assets.LogoPng
            if ($logoImg -and $sync.Controls["ImgHomeLogo"]) {
                $sync.Controls["ImgHomeLogo"].Source = $logoImg
            }
        }
        if ($sync.configs.assets.LogoIco) {
            $icoImg = ConvertFrom-WinForgeBase64Image $sync.configs.assets.LogoIco
            if ($icoImg) { $window.Icon = $icoImg }
        }
        $expressIconMap = @{
            "ImgExpressOneDrive" = $sync.configs.assets.OneDrivePng
            "ImgExpressDefender" = $sync.configs.assets.DefenderPng
            "ImgExpressXbox"     = $sync.configs.assets.XboxPng
            "ImgExpressEdge"     = $sync.configs.assets.EdgePng
        }
        foreach ($ik in $expressIconMap.Keys) {
            $b64 = $expressIconMap[$ik]
            if ($b64 -and $sync.Controls[$ik]) {
                $eImg = ConvertFrom-WinForgeBase64Image $b64
                if ($eImg) { $sync.Controls[$ik].Source = $eImg }
            }
        }
    }

    $sync.RefreshLocalizedLists = { Update-WinForgeLocalizedDynamicContent }

    $locales = Get-WinForgeAvailableLocales
    $sync.Controls["CmbLocale"].ItemsSource = $locales
    $detected = Resolve-WinForgeLocale -RequestedLocale $sync.RequestedLocale
    $sync.CurrentLocale = $detected
    $sync.Controls["CmbLocale"].SelectedValue = $detected
    $sync.Controls["CmbLocale"].Add_SelectionChanged({
        $sel = [string]$sync.Controls["CmbLocale"].SelectedValue
        if ($sel) {
            $null = Set-WinForgeLocale -LocaleCode $sel
            if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "StatusReady" }
        }
    })

    # === 3. Log Drawer & Cancellation Controls ===

    $setLogDrawerOpen = {
        param([bool]$Open)
        $overlay  = $sync.Controls["GridLogOverlay"]
        $drawer   = $sync.Controls["BorderLogContainer"]
        $backdrop = $sync.Controls["BorderLogBackdrop"]
        if (-not $overlay -or -not $drawer) { return }
        $shift = $drawer.RenderTransform -as [System.Windows.Media.TranslateTransform]
        if (-not $shift) {
            $shift = New-Object System.Windows.Media.TranslateTransform(0, 240)
            $drawer.RenderTransform = $shift
        }

        $shift.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $null)
        if ($backdrop) { $backdrop.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null) }
        $travel = if ($drawer.Height -gt 0) { [double]$drawer.Height } else { 240.0 }

        if ($Open) {
            $overlay.Visibility = [System.Windows.Visibility]::Visible
            $drawer.Visibility  = [System.Windows.Visibility]::Visible
            $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnHideLogs"
            if ($sync.Controls["ScrollLogs"]) { $sync.Controls["ScrollLogs"].ScrollToEnd() }
            $ease = New-Object System.Windows.Media.Animation.CubicEase
            $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
            $aY = New-Object System.Windows.Media.Animation.DoubleAnimation($travel, 0.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(220)))
            $aY.EasingFunction = $ease
            $shift.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $aY)
            if ($backdrop) {
                $aOp = New-Object System.Windows.Media.Animation.DoubleAnimation(0.0, 1.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(180)))
                $backdrop.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $aOp)
            }
        } else {
            $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnShowLogs"
            $ease = New-Object System.Windows.Media.Animation.CubicEase
            $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseIn
            $aY = New-Object System.Windows.Media.Animation.DoubleAnimation(0.0, $travel, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(175)))
            $aY.EasingFunction = $ease
            $aY.Add_Completed({
                if ($sync.Controls["GridLogOverlay"]) { $sync.Controls["GridLogOverlay"].Visibility = [System.Windows.Visibility]::Collapsed }
            }.GetNewClosure())
            $shift.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $aY)
            if ($backdrop) {
                $aOp = New-Object System.Windows.Media.Animation.DoubleAnimation(1.0, 0.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(150)))
                $backdrop.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $aOp)
            }
        }
    }
    $sync["SetLogDrawerOpen"] = $setLogDrawerOpen
    $sync.Controls["BtnToggleLogs"].Add_Click({
        $isOpen = ($sync.Controls["GridLogOverlay"] -and $sync.Controls["GridLogOverlay"].Visibility -eq [System.Windows.Visibility]::Visible)
        if ($sync["SetLogDrawerOpen"]) { & $sync["SetLogDrawerOpen"] (-not $isOpen) }
    })
    if ($sync.Controls["BtnCloseLogsOverlay"]) {
        $sync.Controls["BtnCloseLogsOverlay"].Add_Click({
            if ($sync["SetLogDrawerOpen"]) { & $sync["SetLogDrawerOpen"] $false }
        })
    }
    if ($sync.Controls["BorderLogBackdrop"]) {
        $sync.Controls["BorderLogBackdrop"].Add_MouseLeftButtonUp({
            if ($sync["SetLogDrawerOpen"]) { & $sync["SetLogDrawerOpen"] $false }
        })
    }
    if ($sync.Controls["BtnCopyLogs"]) {
        $sync.Controls["BtnCopyLogs"].Add_Click({
            $txt = if ($sync["LogPlainBuffer"]) { $sync["LogPlainBuffer"].ToString() } else { "" }
            if (-not [string]::IsNullOrEmpty($txt)) {
                try {
                    [System.Windows.Clipboard]::SetText($txt)
                    if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgLogsCopied" }
                } catch {
                    Write-WinForgeLog -Level "WARN" -Component "UI" -Message "Failed to copy logs to clipboard: $($_.Exception.Message)"
                }
            }
        })
    }
    if ($sync.Controls["BtnOpenLogFile"]) {
        $sync.Controls["BtnOpenLogFile"].Add_Click({
            if ($sync.LogFile -and (Test-Path -LiteralPath $sync.LogFile)) {
                try { Start-Process -FilePath "notepad.exe" -ArgumentList @($sync.LogFile) } catch {
                    Write-WinForgeLog -Level "WARN" -Component "UI" -Message "Failed to open log file: $($_.Exception.Message)"
                }
            }
        })
    }

    $cancelAction = {
        $sync.CancelSetupRequested = $true
        foreach ($cBtn in @("BtnCancelSetup", "BtnReviewCancel")) {
            if ($sync.Controls[$cBtn]) { $sync.Controls[$cBtn].IsEnabled = $false }
        }
        Write-WinForgeLog -Level "WARN" -Component "WinForge" -Message "Cancellation requested; finishing current step..."
    }
    foreach ($cBtn in @("BtnCancelSetup", "BtnReviewCancel")) {
        if ($sync.Controls[$cBtn]) { $sync.Controls[$cBtn].Add_Click($cancelAction) }
    }

    # === 4. Express Flow Navigation (Home -> Components -> Apps -> Review) ===

    $sync.UserOverrodeSelections = $false
    $sync.UserTouchedApps = $false
    $sync.NoDefaultAppsInGui = $true
    $sync.UserTouchedRestartExplorer = $false
    $sync.IsExpressMode = $true
    $sync.StepScanning = @{ 1 = $true; 2 = $true; 3 = $true; 4 = $true }
    Set-WinForgeWizardStep 0

    if ($sync.Controls["BtnHomeExpressStart"]) {
        $sync.Controls["BtnHomeExpressStart"].Add_Click({
            $sync.IsExpressMode = $true
            Set-WinForgeExpressRecommendedDefaults
            Set-WinForgeExpressHomeView -ShowModules $true
            if ((-not $sync.DnsBenchmarkStarted) -and (Get-Command Start-WinForgeAutoDnsBenchmark -ErrorAction SilentlyContinue)) {
                $sync.DnsBenchmarkStarted = $true
                $null = Start-WinForgeAutoDnsBenchmark -DurationSeconds 6 -IntervalSeconds 3
            }
        })
    }
    if ($sync.Controls["BtnExpressBackHome"]) {
        $sync.Controls["BtnExpressBackHome"].Add_Click({
            Set-WinForgeExpressHomeView -ShowModules $false
        })
    }
    if ($sync.Controls["BtnExpressToApps"]) {
        $sync.Controls["BtnExpressToApps"].Add_Click({
            $sync.IsExpressMode = $true
            Set-WinForgeWizardStep 1
        })
    }

    foreach ($expChkCtrl in @("ChkExpressOneDrive", "ChkExpressEdge", "ChkExpressDefender", "ChkExpressXbox")) {
        Register-WinForgeCheckBoxChanged -ControlName $expChkCtrl -Handler {
            param($evtSrc)
            if (-not $sync.SyncingExpressChecks) {
                if ($evtSrc -and $evtSrc.Name -eq "ChkExpressDefender" -and $evtSrc.IsChecked -and (-not $sync.ConfirmingDefender)) {
                    $sync.ConfirmingDefender = $true
                    try {
                        $warnMsg = Get-WinForgeText -Key "MsgConfirmDisableDefender"
                        $ans = [System.Windows.MessageBox]::Show($sync.Form, $warnMsg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning, [System.Windows.MessageBoxResult]::No)
                        if ($ans -ne [System.Windows.MessageBoxResult]::Yes) {
                            $evtSrc.IsChecked = $false
                            Sync-WinForgeDefenderTamperBanner
                            return
                        }
                    } finally {
                        $sync.ConfirmingDefender = $false
                    }
                }
                $sync.UserOverrodeSelections = $true
            }
            Sync-WinForgeDefenderTamperBanner
        }
    }

    # Whole-card click toggles the associated Optional Windows Component switch (skips clicks originating on the switch itself)
    $expressCardMap = @{
        "CardExpressOneDrive" = "ChkExpressOneDrive"
        "CardExpressEdge"     = "ChkExpressEdge"
        "CardExpressDefender" = "ChkExpressDefender"
        "CardExpressXbox"     = "ChkExpressXbox"
    }
    foreach ($cardKey in $expressCardMap.Keys) {
        $cardEl = $sync.Controls[$cardKey]
        $chkKey = $expressCardMap[$cardKey]
        if ($cardEl -and $sync.Controls[$chkKey]) {
            $cardEl.Add_MouseLeftButtonUp({
                param($evtSrc, $evtArgs)
                $cur = $evtArgs.OriginalSource -as [System.Windows.DependencyObject]
                while ($cur -and $cur -ne $evtSrc) {
                    if ($cur -is [System.Windows.Controls.Primitives.ToggleButton]) { return }
                    if (-not ($cur -is [System.Windows.Media.Visual] -or $cur -is [System.Windows.Media.Media3D.Visual3D])) {
                        $cur = [System.Windows.LogicalTreeHelper]::GetParent($cur)
                    } else {
                        $cur = [System.Windows.Media.VisualTreeHelper]::GetParent($cur)
                    }
                }
                $cb = $sync.Controls[$chkKey]
                if ($cb -and $cb.IsEnabled) {
                    $cb.IsChecked = -not [bool]$cb.IsChecked
                    $evtArgs.Handled = $true
                }
            }.GetNewClosure())
        }
    }
    if ($sync.Controls["BtnExpressOpenSecurity"]) {
        $sync.Controls["BtnExpressOpenSecurity"].Add_Click({
            try { Start-Process "windowsdefender://threatsettings" } catch {
                try { Start-Process "ms-settings:windowsdefender" } catch {
                    Write-WinForgeLog -Level "WARN" -Component "UI" -Message "Failed to open Windows Security settings: $($_.Exception.Message)"
                }
            }
        })
    }

    if ($sync.Controls["BtnWizardBack"]) {
        $sync.Controls["BtnWizardBack"].Add_Click({
            $cur = if ($null -ne $sync.CurrentWizardStep) { [int]$sync.CurrentWizardStep } else { 0 }
            if ($cur -eq 1) {
                Set-WinForgeExpressHomeView -ShowModules $true
                Set-WinForgeWizardStep 0
                return
            }
            Set-WinForgeWizardStep (Get-WinForgeAdjacentWizardStep -CurrentStep $cur -Direction "Back")
        })
    }
    if ($sync.Controls["BtnWizardNext"]) {
        $sync.Controls["BtnWizardNext"].Add_Click({
            $cur = if ($null -ne $sync.CurrentWizardStep) { [int]$sync.CurrentWizardStep } else { 0 }
            if ($cur -eq 1) {
                if (Test-WinForgeStepReady -StepIndex 5) {
                    Set-WinForgeWizardStep 5
                } else {
                    $sync.PendingStepJump = 5
                    $sync.PendingQuickApply = $false
                    if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgStepScanningWait" }
                }
                return
            }
            Set-WinForgeWizardStep (Get-WinForgeAdjacentWizardStep -CurrentStep $cur -Direction "Next")
        })
    }
    if ($sync.Controls["BtnWizardHome"]) {
        $sync.Controls["BtnWizardHome"].Add_Click({
            Set-WinForgeExpressHomeView -ShowModules $false
            Set-WinForgeWizardStep 0
        })
    }

    # === 5. Review, Apply, Export & Recovery Actions ===

    if ($sync.Controls["BtnApplyAllSetup"]) {
        $sync.Controls["BtnApplyAllSetup"].Add_Click({ Invoke-WinForgeQueuedSetup })
    }
    if ($sync.Controls["BtnReviewCopyAi"]) {
        $sync.Controls["BtnReviewCopyAi"].Add_Click({
            $promptTxt = if (Get-Command New-WinForgeAiReviewPrompt -ErrorAction SilentlyContinue) {
                New-WinForgeAiReviewPrompt
            } else {
                New-WinForgeDryRunCommandReport
            }
            try {
                [System.Windows.Clipboard]::SetText($promptTxt)
                if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgAiPromptCopied" }
                $btn = $sync.Controls["BtnReviewCopyAi"]
                $txt = $sync.Controls["TxtReviewCopyAi"]
                $ico = $sync.Controls["IconReviewCopyAi"]
                $bc  = [System.Windows.Media.BrushConverter]::new()
                if ($txt) { $txt.Text = Get-WinForgeText -Key "LblReviewCopied" }
                if ($ico) { $ico.Text = [string][char]0xE73E; $ico.Foreground = $bc.ConvertFromString("#4ADE80") }
                $btn.BorderBrush = $bc.ConvertFromString("#246348")
                if ($sync["CopyAiResetTimer"]) { $sync["CopyAiResetTimer"].Stop() }
                $resetTimer = New-Object System.Windows.Threading.DispatcherTimer
                $resetTimer.Interval = [TimeSpan]::FromMilliseconds(1800)
                $resetTimer.Add_Tick(({
                    param($s)
                    $s.Stop()
                    if ($sync.Controls["TxtReviewCopyAi"]) { $sync.Controls["TxtReviewCopyAi"].Text = Get-WinForgeText -Key "BtnCopyForAi" }
                    if ($sync.Controls["IconReviewCopyAi"]) {
                        $sync.Controls["IconReviewCopyAi"].Text = [string][char]0xE8C8
                        $sync.Controls["IconReviewCopyAi"].Foreground = ([System.Windows.Media.BrushConverter]::new()).ConvertFromString("#94A3B8")
                    }
                    if ($sync.Controls["BtnReviewCopyAi"]) {
                        $sync.Controls["BtnReviewCopyAi"].BorderBrush = ([System.Windows.Media.BrushConverter]::new()).ConvertFromString("#262B35")
                    }
                }).GetNewClosure())
                $sync["CopyAiResetTimer"] = $resetTimer
                $resetTimer.Start()
            } catch {
                Write-WinForgeLog -Level "WARN" -Component "UI" -Message "Failed to copy AI review prompt: $($_.Exception.Message)"
            }
        })
    }
    Register-WinForgeCheckBoxChanged -ControlName "ChkDryRunGui" -Handler {
        if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
    }
    if ($sync.Controls["BtnReviewElevate"]) {
        $sync.Controls["BtnReviewElevate"].Add_Click({ $null = Invoke-WinForgeElevate })
    }
    if ($sync.Controls["BtnRetryFailed"]) {
        $sync.Controls["BtnRetryFailed"].Add_Click({
            if ($sync.LastFailedAppIds -and $sync.LastFailedAppIds.Count -gt 0) {
                Invoke-WinForgeQueuedSetup -SkipConfirm -RetryAppIds @($sync.LastFailedAppIds)
            }
        })
    }
    if ($sync.Controls["BtnCopySetupReport"]) {
        $sync.Controls["BtnCopySetupReport"].Add_Click({
            $reportTxt = if ($sync.LastSetupReportText) { $sync.LastSetupReportText } else { Get-WinForgeDiagnosticSummary }
            try {
                [System.Windows.Clipboard]::SetText($reportTxt)
                if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgReportCopied" }
            } catch {
                Write-WinForgeLog -Level "WARN" -Component "UI" -Message "Failed to copy setup report: $($_.Exception.Message)"
            }
        })
    }
    if ($sync.Controls["BtnOpenSetupLog"]) {
        $sync.Controls["BtnOpenSetupLog"].Add_Click({
            if ($sync.LogFile -and (Test-Path -LiteralPath $sync.LogFile)) {
                try { Start-Process -FilePath "notepad.exe" -ArgumentList @($sync.LogFile) } catch {
                    Write-WinForgeLog -Level "WARN" -Component "UI" -Message "Failed to open log file: $($_.Exception.Message)"
                }
            }
        })
    }
    if ($sync.Controls["BtnExportSetupReport"]) {
        $sync.Controls["BtnExportSetupReport"].Add_Click({
            $reportTxt = if ($sync.LastSetupReportText) { $sync.LastSetupReportText } else { Get-WinForgeDiagnosticSummary }
            $dlg = New-Object System.Windows.Forms.SaveFileDialog
            $dlg.Filter = "Text Report (*.txt)|*.txt"
            $dlg.FileName = "winforge-setup-report.txt"
            if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                try {
                    [System.IO.File]::WriteAllText($dlg.FileName, $reportTxt, [System.Text.Encoding]::UTF8)
                    if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgReportSaved" }
                } catch {
                    Write-WinForgeLog -Level "WARN" -Component "UI" -Message "Failed to save setup report: $($_.Exception.Message)"
                }
            }
        })
    }
    if ($sync.Controls["BtnExportHtmlReport"]) {
        $sync.Controls["BtnExportHtmlReport"].Add_Click({
            if (-not (Get-Command Export-WinForgeHtmlReport -ErrorAction SilentlyContinue)) { return }
            $dlg = New-Object System.Windows.Forms.SaveFileDialog
            $dlg.Filter = "HTML Report (*.html)|*.html"
            $dlg.FileName = "winforge-setup-report.html"
            if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $model = if ($sync.LastSetupReportModel) {
                    $sync.LastSetupReportModel
                } else {
                    [PSCustomObject]@{
                        DetailedReport = $(if ($sync.LastSetupReportText) { $sync.LastSetupReportText } else { Get-WinForgeDiagnosticSummary })
                        Profile        = "WinForge"
                        Locale         = $sync.CurrentLocale
                        ComputerName   = $env:COMPUTERNAME
                    }
                }
                if (Export-WinForgeHtmlReport -Path $dlg.FileName -ReportModel $model) {
                    if ($sync.StatusText) {
                        $sync.StatusText.Text = Get-WinForgeText -Key "MsgHtmlReportSaved" -FormatArgs @($dlg.FileName)
                    }
                }
            }
        })
    }
    if ($sync.Controls["BtnRebootNow"]) {
        $sync.Controls["BtnRebootNow"].Add_Click({
            $msg = Get-WinForgeText -Key "MsgConfirmReboot"
            if ([System.Windows.MessageBox]::Show($window, $msg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -eq [System.Windows.MessageBoxResult]::Yes) {
                Restart-Computer -Force
            }
        })
    }
    if ($sync.Controls["BtnReviewUndoAll"]) {
        $sync.Controls["BtnReviewUndoAll"].Add_Click({
            $undoPath = [string]$sync["LastSetupUndoStatePath"]
            if (-not $undoPath -or -not (Test-Path -LiteralPath $undoPath)) { return }
            $msg = Get-WinForgeText -Key "MsgConfirmUndoAll"
            if ([System.Windows.MessageBox]::Show($window, $msg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::Yes) { return }
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ Path = $undoPath } -ScriptBlock {
                param($Path)
                return (Restore-WinForgeUndoState -UndoStatePath $Path)
            } -OnComplete {
                param($res)
                if ($sync.StatusText -and $res) {
                    $note = if ($res.ManualNotes -and @($res.ManualNotes).Count -gt 0) { " | " + (@($res.ManualNotes) -join ", ") } else { "" }
                    $sync.StatusText.Text = (Get-WinForgeText -Key "MsgUndoAllDone" -FormatArgs @([int]$res.RegistryRestored, [int]$res.ServicesRestored, [int]$res.OptionalRestored, [int]$res.Failed)) + $note
                }
                if ($res -and [int]$res.Failed -eq 0) {
                    if ($sync.Controls["BtnReviewUndoAll"]) { $sync.Controls["BtnReviewUndoAll"].Visibility = [System.Windows.Visibility]::Collapsed }
                    if ($sync.Controls["BtnReviewRollback"]) { $sync.Controls["BtnReviewRollback"].Visibility = [System.Windows.Visibility]::Collapsed }
                }
                Start-WinForgeAutoTweaksScan
            }
        })
    }
    if ($sync.Controls["BtnReviewRollback"]) {
        $sync.Controls["BtnReviewRollback"].Add_Click({
            $snap = [string]$sync["LastSetupSnapshotPath"]
            if (-not $snap -or -not (Test-Path -LiteralPath $snap)) { return }
            $msg = Get-WinForgeText -Key "MsgConfirmRestoreSnapshot"
            if ([System.Windows.MessageBox]::Show($window, $msg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::Yes) { return }
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ Path = $snap } -ScriptBlock {
                param($Path)
                $res = Restore-WinForgeTweakSnapshot -SnapshotPath $Path
                Invoke-WinForgeAutoShellRefresh
                return $res
            } -OnComplete {
                param($res)
                if ($sync.StatusText -and $res) {
                    $sync.StatusText.Text = Get-WinForgeText -Key "MsgSnapshotRestored" -FormatArgs @([int]$res.Restored, [int]$res.Failed)
                }
                if ($res -and [int]$res.Failed -eq 0 -and $sync.Controls["BtnReviewRollback"]) { $sync.Controls["BtnReviewRollback"].Visibility = [System.Windows.Visibility]::Collapsed }
                Start-WinForgeAutoTweaksScan
            }
        })
    }
    if ($sync.Controls["BtnReviewRestartExplorer"]) {
        $sync.Controls["BtnReviewRestartExplorer"].Add_Click({ Restart-WinForgeExplorer })
    }

    # === 6. Background Job Pump & ContentRendered Bootstrap ===

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(120)
    $timer.Add_Tick({
        try {
            Invoke-WinForgeUiPump
        } catch {
            Write-WinForgeLog -Level "ERROR" -Component "UI" -Message "UI pump error: $($_.Exception.Message)"
        }
        if (-not $sync.ActiveJobs -or $sync.ActiveJobs.Count -eq 0) {
            if ($sync.JobTimer -and $sync.JobTimer.Interval.TotalMilliseconds -lt 110) {
                $sync.JobTimer.Interval = [TimeSpan]::FromMilliseconds(120)
            }
            return
        }
        if ($sync.JobTimer -and $sync.JobTimer.Interval.TotalMilliseconds -gt 60) {
            $sync.JobTimer.Interval = [TimeSpan]::FromMilliseconds(50)
        }
        $done = @()
        $beforeCompleteStatus = if ($sync.StatusText) { [string]$sync.StatusText.Text } else { "" }
        foreach ($j in @($sync.ActiveJobs)) {
            if ($j.Handle.IsCompleted) {
                $done += $j
                try {
                    $result = $j.PowerShell.EndInvoke($j.Handle)
                    if ($j.OnComplete) { & $j.OnComplete $result }
                } catch {
                    Write-WinForgeLog -Level "ERROR" -Component "Job" -Message "Task error: $($_.Exception.Message)"
                } finally {
                    $j.PowerShell.Dispose()
                }
            }
        }
        foreach ($d in $done) { $sync.ActiveJobs.Remove($d) }
        if ($null -ne $sync.PendingStepJump -and (Test-WinForgeStepReady -StepIndex ([int]$sync.PendingStepJump))) {
            $targetJump = [int]$sync.PendingStepJump
            $runQuick = [bool]$sync.PendingQuickApply
            $sync.PendingStepJump = $null
            $sync.PendingQuickApply = $false
            Set-WinForgeWizardStep $targetJump
            if ($runQuick -and $targetJump -eq 5) {
                Invoke-WinForgeQueuedSetup -SkipConfirm
            }
        }
        if ($sync.ActiveJobs.Count -eq 0) {
            if ($sync.StepScanning) {
                foreach ($k in @($sync.StepScanning.Keys)) { $sync.StepScanning[$k] = $false }
            }
            if ($sync.IsApplyingSetup) { Set-WinForgeApplyButtonsEnabled -Enabled $true }
            $afterCompleteStatus = if ($sync.StatusText) { [string]$sync.StatusText.Text } else { "" }
            $workingLbl = Get-WinForgeText -Key "StatusWorking"
            $isWorkingOrBlank = [string]::IsNullOrWhiteSpace($afterCompleteStatus) -or ($afterCompleteStatus -eq $workingLbl) -or ($afterCompleteStatus -eq $beforeCompleteStatus -and $afterCompleteStatus -eq $workingLbl)
            $readyLbl = if ($isWorkingOrBlank) { Get-WinForgeText -Key "StatusReady" } else { $afterCompleteStatus }
            Set-WinForgeBusyState -IsBusy $false -Label $readyLbl
        }
    })
    $timer.Start()
    $sync.JobTimer = $timer

    $null = Set-WinForgeLocale -LocaleCode $detected
    if ($sync.StatusText) { $sync.StatusText.Text = "" }

    $sync.ContentRenderedDone = $false
    $window.Add_ContentRendered({
        if ($sync.ContentRenderedDone) { return }
        $sync.ContentRenderedDone = $true

        if ($sync.CurrentLocale -and $sync.CurrentLocale -ne "en-US" -and (Get-Command Import-WinForgeCatalogI18n -ErrorAction SilentlyContinue)) {
            $null = Import-WinForgeCatalogI18n -LocaleCode $sync.CurrentLocale
        }

        Initialize-WinForgeCatalogModels
        Register-WinForgeAppsEvents
        New-WinForgeLocalizedRuntimes

        $elevStateTemp = Join-Path (Get-WinForgeTempDir) "elevate_state.json"
        $elevStateVerified = if ($env:WINFORGE_ELEVATE_STATE_FILE -and (Test-Path -LiteralPath $env:WINFORGE_ELEVATE_STATE_FILE)) { $env:WINFORGE_ELEVATE_STATE_FILE } else { "" }
        if ($elevStateVerified) {
            $null = Import-WinForgeConfig -FilePath $elevStateVerified
            Remove-Item -LiteralPath $elevStateVerified -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $elevStateTemp) { Remove-Item -LiteralPath $elevStateTemp -Force -ErrorAction SilentlyContinue }
            $env:WINFORGE_ELEVATE_STATE_FILE = $null
            if ($null -ne $sync.ImportedWizardStep -and [int]$sync.ImportedWizardStep -gt 0) {
                $sync.PendingStepJump = [int]$sync.ImportedWizardStep
            }
            if ($sync.ImportedAutoApply) {
                $sync.PendingStepJump = 5
                $sync.PendingQuickApply = $true
                $sync.ImportedAutoApply = $false
            }
        } elseif (Test-Path -LiteralPath $elevStateTemp) {
            # Unverified fallback state file: ignore AutoApply to prevent temp-file TOCTOU execution
            $null = Import-WinForgeConfig -FilePath $elevStateTemp
            Remove-Item -LiteralPath $elevStateTemp -Force -ErrorAction SilentlyContinue
            $sync.ImportedAutoApply = $false
            if ($null -ne $sync.ImportedWizardStep -and [int]$sync.ImportedWizardStep -gt 0) {
                $sync.PendingStepJump = [int]$sync.ImportedWizardStep
            }
        } else {
            Set-WinForgeDefaultSelections -InitialSync
        }

        Start-WinForgeAutoStartup

        Sync-WinForgeDryRunToggleByAdmin -ApplyDefault
        if ($sync.StartInDryRun) {
            if ($sync.StatusText) { $sync.StatusText.Text = "" }
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "Launched GUI in Dry-Run simulation mode (-DryRunGui). No changes will be written to Windows."
        }
    })

    # === 7. Keyboard Shortcuts, Drag-Drop & Window Lifecycle ===

    $window.Add_PreviewKeyDown({
        param($evtSrc, $evtArgs)
        $null = $evtSrc
        $mods = [System.Windows.Input.Keyboard]::Modifiers
        $ctrlDown = (($mods -band [System.Windows.Input.ModifierKeys]::Control) -eq [System.Windows.Input.ModifierKeys]::Control)
        $altDown  = (($mods -band [System.Windows.Input.ModifierKeys]::Alt) -eq [System.Windows.Input.ModifierKeys]::Alt)

        if ($ctrlDown -and $evtArgs.Key -eq [System.Windows.Input.Key]::F) {
            if ([int]$sync.CurrentWizardStep -eq 1 -and $sync.Controls["TxtAppSearch"]) {
                $null = $sync.Controls["TxtAppSearch"].Focus()
                $evtArgs.Handled = $true
            }
        } elseif ($ctrlDown -and $evtArgs.Key -eq [System.Windows.Input.Key]::L) {
            if ($sync.Controls["BtnToggleLogs"]) {
                $sync.Controls["BtnToggleLogs"].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                $evtArgs.Handled = $true
            }
        } elseif ($ctrlDown -and ($evtArgs.Key -in @([System.Windows.Input.Key]::D1, [System.Windows.Input.Key]::D2, [System.Windows.Input.Key]::D3))) {
            $kNum = ([int]$evtArgs.Key - [int][System.Windows.Input.Key]::D0)
            if (-not $sync.UserOverrodeSelections -and (-not $sync.SelectedDns -or $sync.SelectedDns -eq "__KEEP__")) {
                Set-WinForgeExpressRecommendedDefaults
            }
            if ((-not $sync.DnsBenchmarkStarted) -and (Get-Command Start-WinForgeAutoDnsBenchmark -ErrorAction SilentlyContinue)) {
                $sync.DnsBenchmarkStarted = $true
                $null = Start-WinForgeAutoDnsBenchmark -DurationSeconds 6 -IntervalSeconds 3
            }
            if ($kNum -eq 1) {
                $sync.IsExpressMode = $true
                Set-WinForgeExpressHomeView -ShowModules $true
                Set-WinForgeWizardStep 0
            } elseif ($kNum -eq 2) {
                Set-WinForgeWizardStep 1
            } else {
                Set-WinForgeWizardStep 5
            }
            $evtArgs.Handled = $true
        } elseif ($evtArgs.Key -eq [System.Windows.Input.Key]::Escape) {
            if ($sync.Controls["GridLogOverlay"] -and $sync.Controls["GridLogOverlay"].Visibility -eq [System.Windows.Visibility]::Visible) {
                if ($sync["SetLogDrawerOpen"]) { & $sync["SetLogDrawerOpen"] $false }
                $evtArgs.Handled = $true
            } else {
                $focused = [System.Windows.Input.Keyboard]::FocusedElement
                if ($focused -is [System.Windows.Controls.TextBox] -and $focused.Name -eq "TxtAppSearch" -and -not [string]::IsNullOrEmpty($focused.Text)) {
                    $focused.Text = ""
                    $evtArgs.Handled = $true
                }
            }
        } elseif ($altDown) {
            $cur = if ($null -ne $sync.CurrentWizardStep) { [int]$sync.CurrentWizardStep } else { 0 }
            $realKey = if ($evtArgs.Key -eq [System.Windows.Input.Key]::System) { $evtArgs.SystemKey } else { $evtArgs.Key }
            if ($realKey -eq [System.Windows.Input.Key]::Home) {
                Set-WinForgeExpressHomeView -ShowModules $false
                Set-WinForgeWizardStep 0
                $evtArgs.Handled = $true
            } elseif ($cur -ge 1 -and $realKey -eq [System.Windows.Input.Key]::Left) {
                if ($cur -eq 1) {
                    Set-WinForgeExpressHomeView -ShowModules $true
                    Set-WinForgeWizardStep 0
                } else {
                    Set-WinForgeWizardStep (Get-WinForgeAdjacentWizardStep -CurrentStep $cur -Direction "Back")
                }
                $evtArgs.Handled = $true
            } elseif ($cur -ge 1 -and $cur -lt 5 -and $realKey -eq [System.Windows.Input.Key]::Right) {
                Set-WinForgeWizardStep (Get-WinForgeAdjacentWizardStep -CurrentStep $cur -Direction "Next")
                $evtArgs.Handled = $true
            }
        }
    })

    $window.Add_DragOver({
        param($evtSrc, $evtArgs)
        $null = $evtSrc
        $okDrop = $false
        if ($evtArgs.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
            $files = @($evtArgs.Data.GetData([System.Windows.DataFormats]::FileDrop))
            if ($files.Count -gt 0 -and $files[0] -match '\.json$') { $okDrop = $true }
        }
        $evtArgs.Effects = if ($okDrop) { [System.Windows.DragDropEffects]::Copy } else { [System.Windows.DragDropEffects]::None }
        $evtArgs.Handled = $true
    })
    $window.Add_Drop({
        param($evtSrc, $evtArgs)
        $null = $evtSrc
        if (-not $evtArgs.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) { return }
        $files = @($evtArgs.Data.GetData([System.Windows.DataFormats]::FileDrop))
        if ($files.Count -gt 0 -and ($files[0] -match '\.json$') -and (Test-Path -LiteralPath $files[0])) {
            if (Import-WinForgeConfig -FilePath $files[0]) {
                if ($sync.StatusText) {
                    $newAppCnt = if ($sync.AppItems) { @($sync.AppItems | Where-Object { $_.IsSelected -and (-not (Test-WinForgeAppInstalled $_)) }).Count } else { 0 }
                    $twCnt = if ($sync.TweakItems) { @($sync.TweakItems | Where-Object { $_.IsSelected }).Count } else { 0 }
                    $debCnt = if ($sync.DebloatItems) { @($sync.DebloatItems | Where-Object { $_.IsSelected }).Count } else { 0 }
                    $sync.StatusText.Text = Get-WinForgeText -Key "MsgProfileDroppedSummary" -FormatArgs @([System.IO.Path]::GetFileName($files[0]), $newAppCnt, ($twCnt + $debCnt))
                }
                if (Test-WinForgeStepReady -StepIndex 5) { Set-WinForgeWizardStep 5 } else { $sync.PendingStepJump = 5 }
            } else {
                Write-WinForgeLog -Level "WARN" -Component "Config" -Message "Dropped JSON file was not a recognized WinForge profile: $($files[0])"
            }
        }
    })
    $window.Add_Closing({
        param($evtSrc, $evtArgs)
        if ($sync.IsApplyingSetup) {
            $closeMsg = Get-WinForgeText -Key "MsgConfirmCloseBusy"
            $ans = [System.Windows.MessageBox]::Show($evtSrc, $closeMsg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
            if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { $evtArgs.Cancel = $true }
        }
    })
    $window.Dispatcher.Add_UnhandledException({
        param($evtSrc, $evtArgs)
        $null = $evtSrc
        $evtArgs.Handled = $true
        $msg = if ($evtArgs.Exception) { $evtArgs.Exception.Message } else { "Unknown UI error" }
        Write-WinForgeLog -Level "ERROR" -Component "UI" -Message "Handled UI exception: $msg"
    })
    $window.Add_Closed({ Close-WinForgeRunspacePool })
    $null = $window.ShowDialog()
}
