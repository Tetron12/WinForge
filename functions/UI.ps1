# WinForge WPF UI Controller - Window Initialization, Control Binding & Event Dispatch

function Find-WinForgeVisualChild {
    <# Searches the WPF visual tree breadth/depth-first for the first child of the requested control type. #>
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

function Register-WinForgeCardClick {
    <# Toggles the card CheckBox cleanly when clicking anywhere on a 3-column grid card outside the CheckBox itself. #>
    param(
        [Parameter(Mandatory = $true)][string]$ListName,
        [Parameter(Mandatory = $true)][scriptblock]$OnChanged
    )
    $lb = $sync.Controls[$ListName]
    if (-not $lb) { return }
    $lb.Tag = $OnChanged
    $lb.Add_MouseLeftButtonUp({
        param($sender, $e)
        $cur = $e.OriginalSource
        $container = $null
        while ($cur -is [System.Windows.DependencyObject]) {
            if ($cur -is [System.Windows.Controls.CheckBox]) { return }
            if ($cur -is [System.Windows.Controls.ListBoxItem]) { $container = $cur; break }
            $cur = [System.Windows.Media.VisualTreeHelper]::GetParent($cur)
        }
        if ($container) {
            $chk = Find-WinForgeVisualChild -Parent $container -TargetType ([System.Windows.Controls.CheckBox])
            if ($chk) {
                $chk.IsChecked = (-not [bool]$chk.IsChecked)
                if ($sender.Tag) { & $sender.Tag }
            }
        }
    })
}

function Register-WinForgeCardKeyboardToggle {
    <# Toggles the focused card CheckBox when pressing Space inside a card grid ListBox. #>
    param(
        [Parameter(Mandatory = $true)][string]$ListName,
        [Parameter(Mandatory = $true)][scriptblock]$OnChanged
    )
    $lb = $sync.Controls[$ListName]
    if (-not $lb) { return }
    $lb.Add_PreviewKeyDown(({
        param($sender, $e)
        if ($e.Key -ne [System.Windows.Input.Key]::Space) { return }
        $focused = [System.Windows.Input.Keyboard]::FocusedElement
        if ($focused -is [System.Windows.Controls.CheckBox]) { return }
        $cur = $focused -as [System.Windows.DependencyObject]
        $container = $null
        while ($cur -is [System.Windows.DependencyObject]) {
            if ($cur -is [System.Windows.Controls.ListBoxItem]) { $container = $cur; break }
            $cur = [System.Windows.Media.VisualTreeHelper]::GetParent($cur)
        }
        if ($container) {
            $chk = Find-WinForgeVisualChild -Parent $container -TargetType ([System.Windows.Controls.CheckBox])
            if ($chk) {
                $chk.IsChecked = (-not [bool]$chk.IsChecked)
                if ($OnChanged) { & $OnChanged }
                $e.Handled = $true
            }
        }
    }).GetNewClosure())
}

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
    $sync.LogBox = $sync.Controls["LogBox"]
    $sync.StatusText = $sync.Controls["StatusText"]
    $sync.ProgressBar = $sync.Controls["ProgressBar"]

    if ($sync.configs.assets) {
        if ($sync.configs.assets.LogoPng) {
            $logoImg = ConvertFrom-WinForgeBase64Image $sync.configs.assets.LogoPng
            if ($logoImg) {
                if ($sync.Controls["ImgLogo"]) { $sync.Controls["ImgLogo"].Source = $logoImg }
                if ($sync.Controls["ImgHomeLogo"]) { $sync.Controls["ImgHomeLogo"].Source = $logoImg }
            }
        }
        if ($sync.configs.assets.HeaderJpg -and $sync.Controls["ImgHeaderBg"]) {
            $hdrImg = ConvertFrom-WinForgeBase64Image $sync.configs.assets.HeaderJpg
            if ($hdrImg) { $sync.Controls["ImgHeaderBg"].Source = $hdrImg }
        }
        if ($sync.configs.assets.LogoIco) {
            $icoImg = ConvertFrom-WinForgeBase64Image $sync.configs.assets.LogoIco
            if ($icoImg) { $window.Icon = $icoImg }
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
            $sync.StatusText.Text = Get-WinForgeText -Key "StatusReady"
        }
    })

    $sync.Controls["BtnToggleLogs"].Add_Click({
        $lc = $sync.Controls["BorderLogContainer"]
        if ($lc.Visibility -eq [System.Windows.Visibility]::Visible) {
            $lc.Visibility = [System.Windows.Visibility]::Collapsed
            $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnShowLogs"
        } else {
            $lc.Visibility = [System.Windows.Visibility]::Visible
            $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnHideLogs"
        }
    })
    if ($sync.Controls["BtnCopyLogs"]) {
        $sync.Controls["BtnCopyLogs"].Add_Click({
            if ($sync.LogBox -and -not [string]::IsNullOrEmpty($sync.LogBox.Text)) {
                try {
                    [System.Windows.Clipboard]::SetText($sync.LogBox.Text)
                    if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgLogsCopied" }
                } catch { }
            }
        })
    }
    if ($sync.Controls["BtnClearLogs"]) {
        $sync.Controls["BtnClearLogs"].Add_Click({
            if ($sync.LogBox) { $sync.LogBox.Clear() }
        })
    }
    if ($sync.Controls["BtnOpenLogFile"]) {
        $sync.Controls["BtnOpenLogFile"].Add_Click({
            if ($sync.LogFile -and (Test-Path -LiteralPath $sync.LogFile)) {
                try { Start-Process -FilePath "notepad.exe" -ArgumentList @($sync.LogFile) } catch { }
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

    $sync.UserOverrodeSelections = $false
    $sync.UserTouchedApps = $false
    $sync.NoDefaultAppsInGui = $true
    $sync.UserTouchedRestartExplorer = $false
    $sync.SelectedHomeProfile = "EssentialFresh"
    $sync.StepScanning = @{ 1 = $true; 2 = $true; 3 = $true; 4 = $true }
    New-WinForgeHomeProfiles
    Set-WinForgeWizardStep 0

    if ($sync.Controls["TelHost"]) { $sync.Controls["TelHost"].Text = $env:COMPUTERNAME }
    if ($sync.Controls["TelPS"]) { $sync.Controls["TelPS"].Text = "PS $($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor)" }
    Set-WinForgeAdminHeaderUi -IsAdmin (Test-WinForgeAdmin)

    if ($sync.Controls["HomeProfileItems"]) {
        $sync.Controls["HomeProfileItems"].AddHandler(
            [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
            [System.Windows.RoutedEventHandler]{
                param($sender, $e)
                $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
                if ($btn -and $btn.Tag) { Select-WinForgeHomeProfile -ProfileKey ([string]$btn.Tag) }
            }
        )
    }

    $sync.Controls["BtnHomeStartWizard"].Add_Click({
        $sync.IsExpressMode = $false
        Set-WinForgeExpressHomeView -ShowModules $false
        $prof = if ($sync.SelectedHomeProfile) { $sync.SelectedHomeProfile } else { "EssentialFresh" }
        if ($prof -ne "Custom" -and (-not $sync.UserOverrodeSelections) -and ($sync.LastAppliedProfileKey -ne $prof)) {
            Set-WinForgePresetSelections -ProfileKey $prof
        }
        Set-WinForgeWizardStep 3
    })
    if ($sync.Controls["BtnHomeExpressStart"]) {
        $sync.Controls["BtnHomeExpressStart"].Add_Click({
            $prof = if ($sync.SelectedHomeProfile -and $sync.SelectedHomeProfile -ne "Custom") { $sync.SelectedHomeProfile } else { "EssentialFresh" }
            $sync.SelectedHomeProfile = $prof
            $sync.IsExpressMode = $true
            Set-WinForgeExpressRecommendedDefaults -ProfileKey $prof
            Sync-WinForgeExpressModuleChecks -Source "Queue"
            Set-WinForgeExpressHomeView -ShowModules $true
        })
    }
    if ($sync.Controls["BtnExpressBackHome"]) {
        $sync.Controls["BtnExpressBackHome"].Add_Click({
            $sync.IsExpressMode = $false
            Set-WinForgeExpressHomeView -ShowModules $false
        })
    }
    if ($sync.Controls["BtnExpressToApps"]) {
        $sync.Controls["BtnExpressToApps"].Add_Click({
            $sync.IsExpressMode = $true
            Sync-WinForgeExpressModuleChecks -Source "Express"
            Set-WinForgeWizardStep 1
        })
    }
    foreach ($advBtn in @("BtnExpressSwitchAdvanced", "BtnExpressNavAdvanced")) {
        if ($sync.Controls[$advBtn]) {
            $sync.Controls[$advBtn].Add_Click({
                $sync.IsExpressMode = $false
                Set-WinForgeExpressHomeView -ShowModules $false
                Set-WinForgeWizardStep 3
            })
        }
    }
    if ($sync.Controls["BtnHomeCustomSetup"]) {
        $sync.Controls["BtnHomeCustomSetup"].ToolTip = Get-WinForgeText -Key "TipHomeCustomSetup"
        $sync.Controls["BtnHomeCustomSetup"].Add_Click({
            Clear-WinForgeCustomSetupSelections
            if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgCustomSetupLoaded" }
            Set-WinForgeWizardStep 1
        })
    }
    if ($sync.Controls["BtnHomeQuickApply"]) {
        $sync.Controls["BtnHomeQuickApply"].Add_Click({
            $prof = if ($sync.SelectedHomeProfile) { $sync.SelectedHomeProfile } else { "EssentialFresh" }
            if ($prof -eq "Custom") {
                Set-WinForgeWizardStep 5
                Invoke-WinForgeQueuedSetup -SkipConfirm
                return
            }
            if (-not (Test-WinForgeStepReady -StepIndex 5)) {
                if (Confirm-WinForgeHomeQuickApply -ProfileKey $prof) {
                    if (-not $sync.UserOverrodeSelections) {
                        Set-WinForgeExpressRecommendedDefaults -ProfileKey $prof
                    }
                    $sync.PendingStepJump = 5
                    $sync.PendingQuickApply = $true
                    if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgStepScanningWait" }
                }
                return
            }
            if (Confirm-WinForgeHomeQuickApply -ProfileKey $prof) {
                if (-not $sync.UserOverrodeSelections) {
                    Set-WinForgeExpressRecommendedDefaults -ProfileKey $prof
                }
                Set-WinForgeWizardStep 5
                Invoke-WinForgeQueuedSetup -SkipConfirm
            }
        })
    }
    foreach ($qChk in @("ChkQuickApps", "ChkQuickCleanup", "ChkQuickTweaks")) {
        Register-WinForgeCheckBoxChanged -ControlName $qChk -Handler {
            $prof = if ($sync.SelectedHomeProfile) { $sync.SelectedHomeProfile } else { "EssentialFresh" }
            if ($prof -ne "Custom") {
                $sync.UserTouchedApps = $false
                Set-WinForgePresetSelections -ProfileKey $prof -InitialSync
            }
        }
    }

    $sync.Controls["BtnWizardBack"].Add_Click({
        $cur = if ($null -ne $sync.CurrentWizardStep) { [int]$sync.CurrentWizardStep } else { 0 }
        if ($sync.IsExpressMode -and $cur -eq 1) {
            Set-WinForgeExpressHomeView -ShowModules $true
            Set-WinForgeWizardStep 0
            return
        }
        $prevStep = Get-WinForgeAdjacentWizardStep -CurrentStep $cur -Direction "Back"
        Set-WinForgeWizardStep $prevStep
    })
    $sync.Controls["BtnWizardNext"].Add_Click({
        $cur = if ($null -ne $sync.CurrentWizardStep) { [int]$sync.CurrentWizardStep } else { 0 }
        if ($sync.IsExpressMode -and $cur -eq 1) {
            if (Test-WinForgeStepReady -StepIndex 5) {
                Set-WinForgeWizardStep 5
                Invoke-WinForgeQueuedSetup -SkipConfirm
            } else {
                $sync.PendingStepJump = 5
                $sync.PendingQuickApply = $true
                if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgStepScanningWait" }
            }
            return
        }
        $nextStep = Get-WinForgeAdjacentWizardStep -CurrentStep $cur -Direction "Next"
        Set-WinForgeWizardStep $nextStep
    })
    $sync.Controls["BtnWizardHome"].Add_Click({
        $sync.IsExpressMode = $false
        Set-WinForgeExpressHomeView -ShowModules $false
        Set-WinForgeWizardStep 0
    })
    for ($snIdx = 0; $snIdx -le 5; $snIdx++) {
        $sNav = $sync.Controls["BtnSideNav$snIdx"]
        if ($sNav) {
            $sNav.Add_Click({
                param($sender, $e)
                if ($null -ne $sender.Tag) {
                    $sync.IsExpressMode = $false
                    Set-WinForgeExpressHomeView -ShowModules $false
                    Set-WinForgeWizardStep ([int]$sender.Tag)
                }
            })
        }
    }
    if ($sync.Controls["BtnSidePreview"]) {
        $sync.Controls["BtnSidePreview"].Add_Click({
            Set-WinForgeWizardStep 5
            Show-WinForgeDryRunPreview
        })
    }
    if ($sync.Controls["BtnSideApply"]) {
        $sync.Controls["BtnSideApply"].Add_Click({
            Set-WinForgeWizardStep 5
            Invoke-WinForgeQueuedSetup
        })
    }
    for ($dotIdx = 1; $dotIdx -le 5; $dotIdx++) {
        $dCtrl = $sync.Controls["StepDot$dotIdx"]
        if ($dCtrl) {
            $dCtrl.Tag = $dotIdx
            $dCtrl.Add_MouseLeftButtonUp({
                param($sender, $e)
                if ($sender.Tag) { Set-WinForgeWizardStep ([int]$sender.Tag) }
            })
        }
        $navBtn = $sync.Controls["BtnStepNav$dotIdx"]
        if ($navBtn) {
            $navBtn.Tag = $dotIdx
            $navBtn.Add_Click({
                param($sender, $e)
                if ($sender.Tag) { Set-WinForgeWizardStep ([int]$sender.Tag) }
            })
        }
    }
    $reviewCardSteps = @{
        "BtnReviewCardApps"    = 1
        "BtnReviewCardGpu"     = 2
        "BtnReviewCardCleanup" = 3
        "BtnReviewCardTweaks"  = 4
    }
    foreach ($rcName in $reviewCardSteps.Keys) {
        $rcBtn = $sync.Controls[$rcName]
        if ($rcBtn) {
            $rcBtn.Tag = $reviewCardSteps[$rcName]
            $rcBtn.Add_Click({
                param($sender, $e)
                if ($sender.Tag) { Set-WinForgeWizardStep ([int]$sender.Tag) }
            })
        }
    }
    $sync.Controls["BtnApplyAllSetup"].Add_Click({ Invoke-WinForgeQueuedSetup })
    if ($sync.Controls["BtnElevateAdmin"]) {
        $sync.Controls["BtnElevateAdmin"].Add_Click({ $null = Invoke-WinForgeElevate })
    }
    if ($sync.Controls["BtnReviewElevate"]) {
        $sync.Controls["BtnReviewElevate"].Add_Click({ $null = Invoke-WinForgeElevate })
    }
    if ($sync.Controls["BtnReviewCopySummary"]) {
        $sync.Controls["BtnReviewCopySummary"].Add_Click({
            try {
                [System.Windows.Clipboard]::SetText((Get-WinForgeDiagnosticSummary))
                if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgSummaryCopied" }
            } catch { }
        })
    }
    $invokeProfileSave = {
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Filter = "JSON Files (*.json)|*.json"
        $dlg.FileName = "winforge-profile.json"
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            if (Export-WinForgeConfig -FilePath $dlg.FileName) {
                if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgProfileSaved" -FormatArgs @([System.IO.Path]::GetFileName($dlg.FileName)) }
            }
        }
    }
    $invokeProfileLoad = {
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = "JSON Files (*.json)|*.json"
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            if (Import-WinForgeConfig -FilePath $dlg.FileName) {
                if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgProfileLoaded" -FormatArgs @([System.IO.Path]::GetFileName($dlg.FileName)) }
            }
        }
    }
    foreach ($saveBtn in @("BtnReviewSaveCfg", "BtnHomeSaveCfg")) {
        if ($sync.Controls[$saveBtn]) { $sync.Controls[$saveBtn].Add_Click($invokeProfileSave) }
    }
    foreach ($loadBtn in @("BtnReviewLoadCfg", "BtnHomeLoadCfg")) {
        if ($sync.Controls[$loadBtn]) { $sync.Controls[$loadBtn].Add_Click($invokeProfileLoad) }
    }
    $lastProfPath = Get-WinForgeLastProfilePath
    if ($sync.Controls["BtnHomeReloadLast"]) {
        if ($lastProfPath) {
            $sync.Controls["BtnHomeReloadLast"].Visibility = [System.Windows.Visibility]::Visible
            $sync.Controls["BtnHomeReloadLast"].ToolTip = $lastProfPath
        }
        $sync.Controls["BtnHomeReloadLast"].Add_Click({
            $p = Get-WinForgeLastProfilePath
            if ($p -and (Import-WinForgeConfig -FilePath $p)) {
                if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgProfileLoaded" -FormatArgs @([System.IO.Path]::GetFileName($p)) }
            }
        })
    }
    if ($sync.Controls["BtnPreviewPlan"]) {
        $sync.Controls["BtnPreviewPlan"].Add_Click({
            Show-WinForgeDryRunPreview
        })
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
            } catch { }
        })
    }
    if ($sync.Controls["BtnOpenSetupLog"]) {
        $sync.Controls["BtnOpenSetupLog"].Add_Click({
            if ($sync.LogFile -and (Test-Path -LiteralPath $sync.LogFile)) {
                try { Start-Process -FilePath "notepad.exe" -ArgumentList @($sync.LogFile) } catch { }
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
                } catch { }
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
                        Profile        = $(if ($sync.SelectedHomeProfile) { $sync.SelectedHomeProfile } else { "Custom" })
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
    if ($sync.Controls["BtnReviewRestartExplorer"]) {
        $sync.Controls["BtnReviewRestartExplorer"].Add_Click({
            Restart-WinForgeExplorer
        })
    }
    foreach ($postOptChk in @("ChkPostCleanup", "ChkPostDisableNewStartup", "ChkPostCleanShortcuts")) {
        Register-WinForgeCheckBoxChanged -ControlName $postOptChk -Handler {
            if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
        }
    }
    Register-WinForgeCheckBoxChanged -ControlName "ChkBlockWuDrivers" -Handler {
        if ($sync.UpdatingDriverGuard) { return }
        $sync.UserOverrodeSelections = $true
        $tw = $sync.TweakItems | Where-Object { $_.Id -eq "FC_DoNotncludeDriversinUpdates" } | Select-Object -First 1
        if ($tw) {
            $tw.IsSelected = [bool]$sync.Controls["ChkBlockWuDrivers"].IsChecked
            Update-WinForgeTweaksView
        }
    }

    $sync.Controls["BtnGpuScanOnline"].Add_Click({ Update-WinForgeGpuCards -CheckWindowsUpdate })
    Register-WinForgeListCheckHandler -ListName "LstRuntimes" -OnChanged {
        $sync.UserOverrodeSelections = $true
        Sync-WinForgeRuntimeSelection -FromRuntimes
    }
    $sync.Controls["LstGpus"].AddHandler(
        [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
        [System.Windows.RoutedEventHandler]{
            param($sender, $e)
            $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
            if ($btn -and $btn.Name -eq "BtnGpuPortal" -and $btn.Tag) { Start-Process ([string]$btn.Tag) }
        }
    )

    $sync.Controls["TxtDebloatSearch"].Add_TextChanged({ Update-WinForgeDebloatView })
    if ($sync.Controls["BtnDebloatSearchClear"]) {
        $sync.Controls["BtnDebloatSearchClear"].Add_Click({
            $sync.Controls["TxtDebloatSearch"].Text = ""
            Update-WinForgeDebloatView
        })
    }
    if ($sync.Controls["BtnDebloatResetFilters"]) {
        $sync.Controls["BtnDebloatResetFilters"].Add_Click({
            $sync.Controls["TxtDebloatSearch"].Text = ""
            if ($sync.Controls["CmbDebloatRisk"]) { $sync.Controls["CmbDebloatRisk"].SelectedIndex = 0 }
            if ($sync.Controls["ChkDebloatInstalledOnly"]) { $sync.Controls["ChkDebloatInstalledOnly"].IsChecked = $false }
            if ($sync.Controls["ChkDebloatSelectedOnly"]) { $sync.Controls["ChkDebloatSelectedOnly"].IsChecked = $false }
            Update-WinForgeDebloatView
        })
    }
    if ($sync.Controls["CmbDebloatRisk"]) {
        $sync.Controls["CmbDebloatRisk"].Add_SelectionChanged({
            if (-not $sync.UpdatingRiskCombo) { Update-WinForgeDebloatView }
        })
    }
    Register-WinForgeCheckBoxChanged -ControlName "ChkDebloatInstalledOnly" -Handler { Update-WinForgeDebloatView }
    Register-WinForgeCheckBoxChanged -ControlName "ChkDebloatSelectedOnly" -Handler { Update-WinForgeDebloatView }
    foreach ($topCleanupCtrl in @("ChkQueueOneDrive", "ChkQueueRemoveEdge", "ChkQueueDisableDefender", "ChkQueueRemoveXbox")) {
        Register-WinForgeCheckBoxChanged -ControlName $topCleanupCtrl -Handler {
            if (-not $sync.SyncingExpressChecks) { $sync.UserOverrodeSelections = $true }
            Sync-WinForgeExpressModuleChecks -Source "Queue"
            Update-WinForgeDebloatSelectionCount
            Sync-WinForgeDefenderTamperBanner
        }
    }
    foreach ($expChkCtrl in @("ChkExpressOneDrive", "ChkExpressEdge", "ChkExpressDefender", "ChkExpressXbox")) {
        if ($sync.Controls[$expChkCtrl]) {
            Register-WinForgeCheckBoxChanged -ControlName $expChkCtrl -Handler {
                if (-not $sync.SyncingExpressChecks) { $sync.UserOverrodeSelections = $true }
                Sync-WinForgeExpressModuleChecks -Source "Express"
                Update-WinForgeDebloatSelectionCount
            }
        }
    }
    foreach ($secBtnName in @("BtnOpenSecurity", "BtnExpressOpenSecurity")) {
        if ($sync.Controls[$secBtnName]) {
            $sync.Controls[$secBtnName].Add_Click({
                try { Start-Process "windowsdefender://threatsettings" } catch {
                    try { Start-Process "ms-settings:windowsdefender" } catch { }
                }
            })
        }
    }
    $wireStep3Restore = {
        param([string]$BtnName, [string]$ConfirmKey, [string]$DoneKey, [string]$FnName)
        if (-not $sync.Controls[$BtnName]) { return }
        $sync.Controls[$BtnName].Add_Click({
            $msg = Get-WinForgeText -Key $ConfirmKey
            if ([System.Windows.MessageBox]::Show($sync.Form, $msg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::Yes) { return }
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ TargetFn = $FnName } -ScriptBlock {
                param($TargetFn)
                return (& $TargetFn)
            } -OnComplete ({
                param($ok)
                if ($ok -and $sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key $DoneKey }
                Start-WinForgeAutoDebloatScan
            }.GetNewClosure())
        }.GetNewClosure())
    }
    & $wireStep3Restore "BtnRestoreDefender" "MsgConfirmRestoreDefender" "MsgDefenderRestored" "Invoke-WinForgeEnableDefender"
    & $wireStep3Restore "BtnRestoreOneDrive" "MsgConfirmRestoreOneDrive" "MsgOneDriveRestored" "Invoke-WinForgeRestoreOneDrive"
    & $wireStep3Restore "BtnRestoreEdge"     "MsgConfirmRestoreEdge"     "MsgEdgeRestored"     "Invoke-WinForgeRestoreEdge"
    & $wireStep3Restore "BtnRestoreXbox"     "MsgConfirmRestoreXbox"     "MsgXboxRestored"     "Invoke-WinForgeRestoreXbox"
    if ($sync.Controls["BtnStep3TabAppx"]) {
        $sync.Controls["BtnStep3TabAppx"].Add_Click({
            $sync.Step3ActiveTab = "Appx"
            Sync-WinForgeStep3TabsUi
        })
    }
    if ($sync.Controls["BtnStep3TabStartup"]) {
        $sync.Controls["BtnStep3TabStartup"].Add_Click({
            $sync.Step3ActiveTab = "Startup"
            if (-not $sync.StartupItems) { Start-WinForgeAutoStartupScan }
            Sync-WinForgeStep3TabsUi
        })
    }
    if ($sync.Controls["BtnStep3TabServices"]) {
        $sync.Controls["BtnStep3TabServices"].Add_Click({
            $sync.Step3ActiveTab = "Services"
            if (-not $sync.ServiceItems) { Start-WinForgeAutoServicesScan }
            Sync-WinForgeStep3TabsUi
        })
    }
    if ($sync.Controls["BtnStep3TabCache"]) {
        $sync.Controls["BtnStep3TabCache"].Add_Click({
            $sync.Step3ActiveTab = "Cache"
            if (-not $sync.CacheTargetItems) { Start-WinForgeAutoCacheScan }
            Sync-WinForgeStep3TabsUi
        })
    }
    if ($sync.Controls["BtnCacheRefresh"]) {
        $sync.Controls["BtnCacheRefresh"].Add_Click({ Start-WinForgeAutoCacheScan })
    }
    if ($sync.Controls["BtnCleanCacheNow"]) {
        $sync.Controls["BtnCleanCacheNow"].Add_Click({
            if ($sync.Controls["ChkDryRunGui"] -and $sync.Controls["ChkDryRunGui"].IsChecked) {
                $null = Invoke-WinForgePostCacheCleanup -DryRun
                if ($sync.Controls["BorderLogContainer"]) { $sync.Controls["BorderLogContainer"].Visibility = [System.Windows.Visibility]::Visible }
                if ($sync.Controls["BtnToggleLogs"]) { $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnHideLogs" }
                if ($sync.StatusText) { $sync.StatusText.Text = "[DRY-RUN] " + (Get-WinForgeText -Key "LblCleanCacheShort") }
                return
            }
            $msg = Get-WinForgeText -Key "MsgConfirmCleanCache"
            if ([System.Windows.MessageBox]::Show($window, $msg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::Yes) { return }
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
                return (Invoke-WinForgePostCacheCleanup)
            } -OnComplete {
                Start-WinForgeAutoCacheScan
                if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgMaintDone" }
            }
        })
    }
    if ($sync.Controls["TxtServicesSearch"]) {
        $sync.Controls["TxtServicesSearch"].Add_TextChanged({ Update-WinForgeServicesView })
    }
    if ($sync.Controls["BtnServicesSearchClear"]) {
        $sync.Controls["BtnServicesSearchClear"].Add_Click({
            $sync.Controls["TxtServicesSearch"].Text = ""
            Update-WinForgeServicesView
        })
    }
    if ($sync.Controls["BtnServicesResetFilters"]) {
        $sync.Controls["BtnServicesResetFilters"].Add_Click({
            $sync.Controls["TxtServicesSearch"].Text = ""
            Update-WinForgeServicesView
        })
    }
    if ($sync.Controls["BtnServicesRefresh"]) {
        $sync.Controls["BtnServicesRefresh"].Add_Click({ Start-WinForgeAutoServicesScan })
    }
    if ($sync.Controls["BtnServicesApplySafe"]) {
        $sync.Controls["BtnServicesApplySafe"].Add_Click({
            if (-not $sync.ServiceItems) { return }
            $targets = @($sync.ServiceItems | Where-Object { $_.Present -and $_.Recommendation -eq "safe" -and $_.StartMode -ne $_.TargetMode })
            if ($targets.Count -eq 0) { return }
            $msg = Get-WinForgeText -Key "MsgConfirmServicesSafe" -FormatArgs @($targets.Count)
            if ([System.Windows.MessageBox]::Show($window, $msg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::Yes) { return }
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ Items = $targets } -ScriptBlock {
                param($Items)
                foreach ($it in $Items) { $null = Set-WinForgeServiceStartMode -ServiceName $it.Name -StartMode $it.TargetMode }
            } -OnComplete { Start-WinForgeAutoServicesScan }
        })
    }
    if ($sync.Controls["BtnServicesRestoreDefaults"]) {
        $sync.Controls["BtnServicesRestoreDefaults"].Add_Click({
            $msg = Get-WinForgeText -Key "MsgConfirmServicesRestore"
            if ([System.Windows.MessageBox]::Show($window, $msg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::Yes) { return }
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
                return (Restore-WinForgeServicesSnapshot)
            } -OnComplete {
                param($ok)
                if ($ok -and $sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgServicesRestored" }
                Start-WinForgeAutoServicesScan
            }
        })
    }
    if ($sync.Controls["LstServices"]) {
        $sync.Controls["LstServices"].AddHandler(
            [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
            [System.Windows.RoutedEventHandler]{
                param($sender, $e)
                $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
                if ($btn -and $btn.DataContext -and $btn.DataContext.Raw) {
                    $svc = $btn.DataContext.Raw
                    $newMode = switch ($btn.Name) {
                        "BtnSvcAuto"    { "Automatic" }
                        "BtnSvcManual"  { "Manual" }
                        "BtnSvcDisable" { "Disabled" }
                        default         { "" }
                    }
                    if ($newMode -and $svc.StartMode -ne $newMode) {
                        $btn.IsEnabled = $false
                        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ SvcName = $svc.Name; Mode = $newMode } -ScriptBlock {
                            param($SvcName, $Mode)
                            return (Set-WinForgeServiceStartMode -ServiceName $SvcName -StartMode $Mode)
                        } -OnComplete {
                            Start-WinForgeAutoServicesScan
                        }
                    }
                }
            }
        )
    }
    if ($sync.Controls["TxtStartupSearch"]) {
        $sync.Controls["TxtStartupSearch"].Add_TextChanged({ Update-WinForgeStartupView })
    }
    if ($sync.Controls["BtnStartupSearchClear"]) {
        $sync.Controls["BtnStartupSearchClear"].Add_Click({
            $sync.Controls["TxtStartupSearch"].Text = ""
            Update-WinForgeStartupView
        })
    }
    if ($sync.Controls["BtnStartupResetFilters"]) {
        $sync.Controls["BtnStartupResetFilters"].Add_Click({
            $sync.Controls["TxtStartupSearch"].Text = ""
            Update-WinForgeStartupView
        })
    }
    if ($sync.Controls["BtnStartupRefresh"]) {
        $sync.Controls["BtnStartupRefresh"].Add_Click({ Start-WinForgeAutoStartupScan })
    }
    if ($sync.Controls["LstStartup"]) {
        $sync.Controls["LstStartup"].AddHandler(
            [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
            [System.Windows.RoutedEventHandler]{
                param($sender, $e)
                $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
                if ($btn -and $btn.DataContext -and $btn.DataContext.Raw) {
                    $stItem = $btn.DataContext.Raw
                    if ($btn.Name -eq "BtnToggleStartupItem") {
                        $targetState = (-not [bool]$stItem.IsEnabled)
                        $btn.IsEnabled = $false
                        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ Item = $stItem; State = $targetState } -ScriptBlock {
                            param($Item, $State)
                            return (Set-WinForgeStartupItemState -StartupItem $Item -Enabled $State)
                        } -OnComplete {
                            Start-WinForgeAutoStartupScan
                        }
                    } elseif ($btn.Name -eq "BtnOpenStartupLocation") {
                        $null = Open-WinForgeStartupLocation -StartupItem $stItem
                    } elseif ($btn.Name -eq "BtnDeleteStartupItem") {
                        $delMsg = Get-WinForgeText -Key "MsgConfirmDeleteStartup" -FormatArgs @($stItem.Name)
                        if ([System.Windows.MessageBox]::Show($window, $delMsg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning) -eq [System.Windows.MessageBoxResult]::Yes) {
                            $btn.IsEnabled = $false
                            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ Item = $stItem } -ScriptBlock {
                                param($Item)
                                return (Remove-WinForgeStartupItem -StartupItem $Item)
                            } -OnComplete {
                                Start-WinForgeAutoStartupScan
                            }
                        }
                    }
                }
            }
        )
    }
    Register-WinForgeListCheckHandler -ListName "LstDebloat" -OnChanged {
        $sync.UserOverrodeSelections = $true
        Update-WinForgeDebloatSelectionCount
    }
    if ($sync.Controls["BtnDebloatSelectVisible"]) {
        $sync.Controls["BtnDebloatSelectVisible"].Add_Click({
            $sync.UserOverrodeSelections = $true
            $visible = $sync.Controls["LstDebloat"].ItemsSource
            if ($visible) {
                foreach ($d in $visible) {
                    if ($d.StatusKey -ne "StatusAbsent") { $d.IsSelected = $true }
                }
            }
            Update-WinForgeDebloatView
        })
    }
    $sync.Controls["BtnDebloatRec"].Add_Click({
        $sync.UserOverrodeSelections = $true
        foreach ($d in $sync.DebloatItems) {
            $isPres = if ($sync.InstalledAppxSet) { $sync.InstalledAppxSet.Contains($d.PackageId) } else { $true }
            $d.IsSelected = ($d.SelectedByDefault -and $isPres)
        }
        Update-WinForgeDebloatView
    })
    $sync.Controls["BtnDebloatClear"].Add_Click({
        $sync.UserOverrodeSelections = $true
        foreach ($d in $sync.DebloatItems) { $d.IsSelected = $false }
        foreach ($topCtrl in @("ChkQueueOneDrive", "ChkQueueRemoveEdge", "ChkQueueDisableDefender", "ChkQueueRemoveXbox")) {
            if ($sync.Controls[$topCtrl]) { $sync.Controls[$topCtrl].IsChecked = $false }
        }
        Update-WinForgeDebloatView
    })
    $sync.Controls["BtnDebloatScan"].Add_Click({ Start-WinForgeAutoDebloatScan })

    $sync.Controls["TxtTweakSearch"].Add_TextChanged({ Update-WinForgeTweaksView })
    if ($sync.Controls["BtnTweakSearchClear"]) {
        $sync.Controls["BtnTweakSearchClear"].Add_Click({
            $sync.Controls["TxtTweakSearch"].Text = ""
            Update-WinForgeTweaksView
        })
    }
    if ($sync.Controls["BtnTweaksResetFilters"]) {
        $sync.Controls["BtnTweaksResetFilters"].Add_Click({
            $sync.Controls["TxtTweakSearch"].Text = ""
            if ($sync.Controls["CmbTweakCategory"] -and $sync.Controls["CmbTweakCategory"].Items.Count -gt 0) { $sync.Controls["CmbTweakCategory"].SelectedIndex = 0 }
            if ($sync.Controls["CmbTweakRisk"] -and $sync.Controls["CmbTweakRisk"].Items.Count -gt 0) { $sync.Controls["CmbTweakRisk"].SelectedIndex = 0 }
            if ($sync.Controls["ChkTweaksSelectedOnly"]) { $sync.Controls["ChkTweaksSelectedOnly"].IsChecked = $false }
            if ($sync.Controls["ChkTweaksAppliedOnly"]) { $sync.Controls["ChkTweaksAppliedOnly"].IsChecked = $false }
            Update-WinForgeTweaksView
        })
    }
    $sync.Controls["CmbTweakCategory"].Add_SelectionChanged({
        if (-not $sync.UpdatingCategoryCombo) { Update-WinForgeTweaksView }
    })
    if ($sync.Controls["CmbTweakRisk"]) {
        $sync.Controls["CmbTweakRisk"].Add_SelectionChanged({
            if (-not $sync.UpdatingRiskCombo) { Update-WinForgeTweaksView }
        })
    }
    Register-WinForgeCheckBoxChanged -ControlName "ChkTweaksSelectedOnly" -Handler { Update-WinForgeTweaksView }
    Register-WinForgeCheckBoxChanged -ControlName "ChkTweaksAppliedOnly" -Handler { Update-WinForgeTweaksView }
    Register-WinForgeListCheckHandler -ListName "LstTweaks" -OnChanged {
        $sync.UserOverrodeSelections = $true
        Sync-WinForgeDriverGuardCheckbox
        Update-WinForgeTweakSelectionCount
    }
    if ($sync.Controls["BtnTweaksSelectVisible"]) {
        $sync.Controls["BtnTweaksSelectVisible"].Add_Click({
            $sync.UserOverrodeSelections = $true
            $visible = $sync.Controls["LstTweaks"].ItemsSource
            if ($visible) {
                foreach ($t in $visible) {
                    if ($t.StateKey -ne "StatusApplied") { $t.IsSelected = $true }
                }
            }
            Update-WinForgeTweaksView
            Sync-WinForgeDriverGuardCheckbox
        })
    }
    $sync.Controls["BtnTweaksRec"].Add_Click({
        $sync.UserOverrodeSelections = $true
        foreach ($t in $sync.TweakItems) { $t.IsSelected = ($t.DefaultSelected -and ($t.StateKey -ne "StatusApplied")) }
        Update-WinForgeTweaksView
        Sync-WinForgeDriverGuardCheckbox
    })
    $sync.Controls["BtnTweaksClear"].Add_Click({
        $sync.UserOverrodeSelections = $true
        foreach ($t in $sync.TweakItems) { $t.IsSelected = $false }
        Update-WinForgeTweaksView
        Sync-WinForgeDriverGuardCheckbox
    })
    $sync.Controls["BtnTweaksScan"].Add_Click({ Start-WinForgeAutoTweaksScan })
    $sync.Controls["BtnTweaksRevert"].Add_Click({
        $selected = @($sync.TweakItems | Where-Object { $_.IsSelected } | ForEach-Object { $_.Raw })
        if ($selected.Count -eq 0) { return }
        $revMsg = Get-WinForgeText -Key "MsgConfirmRevertTweaks" -FormatArgs @($selected.Count)
        if ([System.Windows.MessageBox]::Show($window, $revMsg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::Yes) {
            return
        }
        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ List = $selected } -ScriptBlock {
            param($List)
            $tot = $List.Count
            $cur = 0
            foreach ($tw in $List) {
                $cur++
                Set-WinForgeProgress -Current $cur -Total $tot -Message $tw.Title
                $null = Invoke-WinForgeTweak -Tweak $tw -Action "Revert"
            }
            Invoke-WinForgeAutoShellRefresh -Tweaks $List
        } -OnComplete { Start-WinForgeAutoTweaksScan }
    })

    $dnsModels = @(
        (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "__KEEP__"; Display = (Get-WinForgeText -Key "DnsKeepCurrent") })),
        (Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "__AUTO__"; Display = (Get-WinForgeText -Key "DnsAutoFastest") }))
    )
    foreach ($dn in $sync.configs.dns.PSObject.Properties.Name) {
        $dnsModels += Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = $dn; Display = $dn })
    }
    $dnsModels += Set-WinForgeDisplayToString ([PSCustomObject]@{ RawKey = "__DHCP__"; Display = (Get-WinForgeText -Key "DnsResetDhcp") })
    $sync.DnsItems = $dnsModels
    $sync.Controls["CmbDnsProvider"].ItemsSource = $dnsModels
    $sync.Controls["CmbDnsProvider"].SelectedIndex = 0
    $sync.Controls["CmbDnsProvider"].Add_SelectionChanged({
        Update-WinForgeDnsBenchmarkUi
        Sync-WinForgeSidebarUi
    })

    if ($sync.Controls["BtnDnsRecommended"]) {
        $sync.Controls["BtnDnsRecommended"].Add_Click({
            if ($sync.DnsBenchmark -and $sync.DnsBenchmark.WinnerKey -and $sync.DnsItems) {
                for ($di = 0; $di -lt $sync.DnsItems.Count; $di++) {
                    if ($sync.DnsItems[$di].RawKey -eq $sync.DnsBenchmark.WinnerKey) {
                        $sync.Controls["CmbDnsProvider"].SelectedIndex = $di
                        break
                    }
                }
            }
        })
    }
    if ($sync.Controls["BtnBenchmarkDnsNow"]) {
        $sync.Controls["BtnBenchmarkDnsNow"].Add_Click({
            $sync.CancelDnsBenchmark = $true
            if ($sync.DnsBenchmarkTask) {
                try { $null = $sync.DnsBenchmarkTask.PowerShell.BeginStop($null, $null) } catch { }
                try { $null = $sync.DnsBenchmarkTask.Runspace.BeginClose($null, $null) } catch { }
                $sync.DnsBenchmarkTask = $null
            }
            $null = Start-WinForgeAutoDnsBenchmark -DurationSeconds 20 -IntervalSeconds 5
        })
    }
    if ($sync.Controls["BtnVerifyDns"]) {
        $sync.Controls["BtnVerifyDns"].Add_Click({
            $v = Get-WinForgeDnsVerification
            $msg = Get-WinForgeText -Key "MsgDnsVerified" -FormatArgs @($v.ServersText, $v.DohText)
            if ($sync.StatusText) { $sync.StatusText.Text = $msg }
            Write-WinForgeLog -Level "INFO" -Component "DNS" -Message $msg
        })
    }
    $sync.Controls["BtnResetDns"].Add_Click({
        if ($sync.Controls["ChkDryRunGui"] -and $sync.Controls["ChkDryRunGui"].IsChecked) {
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [DNS] Would reset DNS servers to DHCP."
            if ($sync.StatusText) { $sync.StatusText.Text = "[DRY-RUN] DNS -> DHCP" }
            return
        }
        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
            $ok = Invoke-WinForgePhysicalAdaptersDns -Reset
            $cur = if (Get-Command Get-WinForgeCurrentDnsSummary -ErrorAction SilentlyContinue) { Get-WinForgeCurrentDnsSummary } else { "" }
            return @{ Ok = $ok; CurrentDns = $cur }
        } -OnComplete {
            param($res)
            if ($res -and $res.ContainsKey("CurrentDns")) {
                $sync.CurrentDnsSummary = [string]$res.CurrentDns
                if ($sync.Controls["CmbDnsProvider"] -and $sync.DnsItems) {
                    for ($di = 0; $di -lt $sync.DnsItems.Count; $di++) {
                        if ($sync.DnsItems[$di].RawKey -eq "__KEEP__") {
                            $sync.Controls["CmbDnsProvider"].SelectedIndex = $di
                            break
                        }
                    }
                }
                Update-WinForgeDnsBenchmarkUi
            }
        }
    })

    Sync-WinForgeUpdateAndPowerUi

    if ($sync.Controls["CmbUpdatePolicy"]) {
        $sync.Controls["CmbUpdatePolicy"].Add_SelectionChanged({
            if ($sync.UpdatingUpdateCombo) { return }
            $sel = $sync.Controls["CmbUpdatePolicy"].SelectedItem
            $sync.SelectedUpdatePolicy = if ($sel) { [string]$sel.RawKey } else { "Keep" }
            if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
            Sync-WinForgeSidebarUi
        })
    }
    if ($sync.Controls["CmbPowerPlan"]) {
        $sync.Controls["CmbPowerPlan"].Add_SelectionChanged({
            if ($sync.UpdatingPowerCombo) { return }
            $sel = $sync.Controls["CmbPowerPlan"].SelectedItem
            if ($sel -and $sel.RawKey) { $sync.SelectedPowerPlanGuid = [string]$sel.RawKey }
            if ($sync.CurrentWizardStep -eq 5) { Update-WinForgeReviewSummary }
            Sync-WinForgeSidebarUi
        })
    }
    if ($sync.Controls["BtnApplyPowerPlan"]) {
        $sync.Controls["BtnApplyPowerPlan"].Add_Click({
            $sel = if ($sync.Controls["CmbPowerPlan"]) { $sync.Controls["CmbPowerPlan"].SelectedItem } else { $null }
            if ($sel -and $sel.RawKey) {
                if ($sync.Controls["ChkDryRunGui"] -and $sync.Controls["ChkDryRunGui"].IsChecked) {
                    Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [PowerPlan] Would activate power plan: $($sel.Display) ($($sel.RawKey))"
                    if ($sync.StatusText) { $sync.StatusText.Text = "[DRY-RUN] PowerPlan -> $($sel.Display)" }
                    return
                }
                if (Set-WinForgePowerPlan -PlanGuidOrAlias ([string]$sel.RawKey)) {
                    Sync-WinForgeUpdateAndPowerUi
                    if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgPowerPlanApplied" }
                }
            }
        })
    }
    if ($sync.Controls["ChkPowerHibernate"]) {
        Register-WinForgeCheckBoxChanged -ControlName "ChkPowerHibernate" -Handler {
            if ($sync.UpdatingHiber) { return }
            $want = [bool]$sync.Controls["ChkPowerHibernate"].IsChecked
            if (-not (Set-WinForgeHibernationEnabled -Enabled $want)) {
                $sync.UpdatingHiber = $true
                try { $sync.Controls["ChkPowerHibernate"].IsChecked = (Get-WinForgeHibernationEnabled) } finally { $sync.UpdatingHiber = $false }
            }
        }
    }

    $restoreSnapAction = {
        $msg = Get-WinForgeText -Key "MsgConfirmRestoreSnapshot"
        if ([System.Windows.MessageBox]::Show($window, $msg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::Yes) { return }
        $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -ScriptBlock {
            $res = Restore-WinForgeTweakSnapshot
            Invoke-WinForgeAutoShellRefresh
            return $res
        } -OnComplete {
            param($res)
            if ($sync.StatusText -and $res) {
                $sync.StatusText.Text = Get-WinForgeText -Key "MsgSnapshotRestored" -FormatArgs @([int]$res.Restored, [int]$res.Failed)
            }
            Start-WinForgeAutoTweaksScan
        }
    }
    if ($sync.Controls["BtnTweaksRestoreSnapshot"]) { $sync.Controls["BtnTweaksRestoreSnapshot"].Add_Click($restoreSnapAction) }
    if ($sync.Controls["BtnMaintRestoreSnapshot"])  { $sync.Controls["BtnMaintRestoreSnapshot"].Add_Click($restoreSnapAction) }
    if ($sync.Controls["BtnTweaksSnapshotDiff"]) {
        $sync.Controls["BtnTweaksSnapshotDiff"].Add_Click({ Show-WinForgeSnapshotDiffModal })
    }
    if ($sync.Controls["BtnCloseSnapshotDiff"]) {
        $sync.Controls["BtnCloseSnapshotDiff"].Add_Click({
            if ($sync.Controls["BorderSnapshotDiffOverlay"]) { $sync.Controls["BorderSnapshotDiffOverlay"].Visibility = [System.Windows.Visibility]::Collapsed }
        })
    }
    if ($sync.Controls["CmbSnapshotPicker"]) {
        $sync.Controls["CmbSnapshotPicker"].Add_SelectionChanged({ Update-WinForgeSnapshotDiffView })
    }
    if ($sync.Controls["BtnRestorePickedSnapshot"]) {
        $sync.Controls["BtnRestorePickedSnapshot"].Add_Click({
            $sel = if ($sync.Controls["CmbSnapshotPicker"]) { $sync.Controls["CmbSnapshotPicker"].SelectedItem } else { $null }
            if (-not $sel -or -not $sel.Path) { return }
            $msg = Get-WinForgeText -Key "MsgConfirmRestoreSnapshot"
            if ([System.Windows.MessageBox]::Show($window, $msg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::Yes) { return }
            $p = $sel.Path
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ Path = $p } -ScriptBlock {
                param($Path)
                $res = Restore-WinForgeTweakSnapshot -SnapshotPath $Path
                Invoke-WinForgeAutoShellRefresh
                return $res
            } -OnComplete {
                param($res)
                if ($sync.Controls["BorderSnapshotDiffOverlay"]) { $sync.Controls["BorderSnapshotDiffOverlay"].Visibility = [System.Windows.Visibility]::Collapsed }
                if ($sync.StatusText -and $res) {
                    $sync.StatusText.Text = Get-WinForgeText -Key "MsgSnapshotRestored" -FormatArgs @([int]$res.Restored, [int]$res.Failed)
                }
                Start-WinForgeAutoTweaksScan
            }
        })
    }
    if ($sync.Controls["TxtComputerName"]) {
        $sync.Controls["TxtComputerName"].Add_TextChanged({
            if ($sync.Controls["HintComputerName"]) {
                $sync.Controls["HintComputerName"].Visibility = if ([string]::IsNullOrEmpty($sync.Controls["TxtComputerName"].Text)) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
        })
        $sync.Controls["TxtComputerName"].Add_KeyDown({
            param($sender, $e)
            if ($e.Key -eq [System.Windows.Input.Key]::Enter -and $sync.Controls["BtnApplyComputerName"]) {
                $sync.Controls["BtnApplyComputerName"].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                $e.Handled = $true
            }
        })
    }
    if ($sync.Controls["BtnApplyComputerName"]) {
        $sync.Controls["BtnApplyComputerName"].Add_Click({
            $newPc = if ($sync.Controls["TxtComputerName"]) { $sync.Controls["TxtComputerName"].Text.Trim() } else { "" }
            $isValid = if (Get-Command Test-WinForgeComputerName -ErrorAction SilentlyContinue) {
                Test-WinForgeComputerName -Name $newPc
            } else {
                ($newPc -match '^(?![0-9]+$)[A-Za-z0-9](?:[A-Za-z0-9-]{0,13}[A-Za-z0-9])?$')
            }
            if (-not $isValid) {
                [System.Windows.MessageBox]::Show($window, (Get-WinForgeText -Key "MsgComputerNameInvalid"), "WinForge", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
                if ($sync.Controls["TxtComputerName"]) { $null = $sync.Controls["TxtComputerName"].Focus() }
                return
            }
            if ($newPc -ieq $env:COMPUTERNAME) {
                if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key "MsgComputerNameApplied" -FormatArgs @($newPc) }
                return
            }
            $sync.Controls["BtnApplyComputerName"].IsEnabled = $false
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ TargetName = $newPc } -ScriptBlock {
                param($TargetName)
                if (Get-Command Set-WinForgeComputerName -ErrorAction SilentlyContinue) {
                    return (Set-WinForgeComputerName -NewName $TargetName)
                }
                return $null
            } -OnComplete ({
                param($res)
                if ($sync.Controls["BtnApplyComputerName"]) { $sync.Controls["BtnApplyComputerName"].IsEnabled = $true }
                if ($res -and ($res -eq $true -or ($res.PSObject.Properties["Success"] -and $res.Success) -or ($res.PSObject.Properties["Changed"] -and $res.Changed))) {
                    $needReb = ($res.PSObject.Properties["RebootRequired"] -and [bool]$res.RebootRequired) -or ($res -is [bool] -and $res)
                    $msgKey = if ($needReb) { "MsgComputerNameReboot" } else { "MsgComputerNameApplied" }
                    if ($sync.StatusText) { $sync.StatusText.Text = Get-WinForgeText -Key $msgKey -FormatArgs @($newPc) }
                }
            }.GetNewClosure())
        })
    }
    if ($sync.Controls["BtnToggleHostsGuard"]) {
        $sync.Controls["BtnToggleHostsGuard"].Add_Click({
            $want = (-not (Test-WinForgeHostsGuardActive))
            if ($sync.Controls["ChkDryRunGui"] -and $sync.Controls["ChkDryRunGui"].IsChecked) {
                $sync.SelectedHostsGuard = $want
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [HostsGuard] Would set Hosts Telemetry Guard -> $want"
                if ($sync.StatusText) { $sync.StatusText.Text = "[DRY-RUN] HostsGuard -> $want" }
                return
            }
            if (Invoke-WinForgeHostsTelemetryGuard -Enable $want) {
                $sync.SelectedHostsGuard = $want
                Sync-WinForgeUpdateAndPowerUi
                if ($sync.StatusText) {
                    $sync.StatusText.Text = Get-WinForgeText -Key $(if ($want) { "MsgHostsGuardEnabled" } else { "MsgHostsGuardDisabled" })
                }
            }
        })
    }

    $runMaintAction = {
        param([string]$BtnName, [string]$TaskKind, [string]$DoneKey)
        if (-not $sync.Controls[$BtnName]) { return }
        $sync.Controls[$BtnName].Add_Click({
            if ($sync.Controls["BorderLogContainer"]) { $sync.Controls["BorderLogContainer"].Visibility = [System.Windows.Visibility]::Visible }
            if ($sync.Controls["BtnToggleLogs"]) { $sync.Controls["BtnToggleLogs"].Content = Get-WinForgeText -Key "BtnHideLogs" }
            if ($sync.Controls["ChkDryRunGui"] -and $sync.Controls["ChkDryRunGui"].IsChecked) {
                Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "[DRY-RUN] [Maintenance] Would run task: $TaskKind"
                if ($sync.StatusText) { $sync.StatusText.Text = "[DRY-RUN] Maintenance: $TaskKind" }
                return
            }
            $null = Start-WinForgeJob -JobName (Get-WinForgeText -Key "StatusWorking") -Parameters @{ Kind = $TaskKind } -ScriptBlock {
                param($Kind)
                return (Invoke-WinForgeMaintenanceTask -TaskKind $Kind)
            } -OnComplete ({
                param($ok)
                if ($sync.StatusText) {
                    $sync.StatusText.Text = Get-WinForgeText -Key $(if ($ok) { $DoneKey } else { "StatusReady" })
                }
            }.GetNewClosure())
        }.GetNewClosure())
    }
    & $runMaintAction "BtnMaintHealth"      "SystemHealth" "MsgMaintDone"
    & $runMaintAction "BtnMaintWingetReset" "WingetReset"  "MsgMaintDone"
    & $runMaintAction "BtnMaintNetFlush"    "NetworkFlush" "MsgMaintDone"

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(120)
    $timer.Add_Tick({
        try {
            Invoke-WinForgeUiPump
        } catch {
            Write-WinForgeLog -Level "ERROR" -Component "UI" -Message "UI pump error: $($_.Exception.Message)"
        }
        if (-not $sync.ActiveJobs -or $sync.ActiveJobs.Count -eq 0) { return }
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
    $sync.StatusText.Text = Get-WinForgeText -Key "StatusReady"

    $sync.ContentRenderedDone = $false
    $window.Add_ContentRendered({
        if ($sync.ContentRenderedDone) { return }
        $sync.ContentRenderedDone = $true

        Initialize-WinForgeCatalogModels
        Register-WinForgeAppsEvents
        if ($sync.Controls["CmbTweakCategory"] -and $sync.TweakCatItems) {
            $sync.Controls["CmbTweakCategory"].ItemsSource = $sync.TweakCatItems
            $sync.Controls["CmbTweakCategory"].SelectedIndex = 0
        }
        New-WinForgeLocalizedRuntimes
        $elevState = Join-Path (Get-WinForgeTempDir) "elevate_state.json"
        if (Test-Path -LiteralPath $elevState) {
            $null = Import-WinForgeConfig -FilePath $elevState
            Remove-Item -LiteralPath $elevState -Force -ErrorAction SilentlyContinue
            if ($null -ne $sync.ImportedWizardStep -and [int]$sync.ImportedWizardStep -gt 0) {
                $sync.PendingStepJump = [int]$sync.ImportedWizardStep
            }
        } else {
            Select-WinForgeHomeProfile -ProfileKey $sync.SelectedHomeProfile -InitialSync
        }

        Start-WinForgeAutoStartup

        if ($sync.StartInDryRun) {
            if ($sync.Controls["ChkDryRunGui"]) { $sync.Controls["ChkDryRunGui"].IsChecked = $true }
            if ($sync.Controls["TxtAdminBadge"]) { $sync.Controls["TxtAdminBadge"].Text = "$($sync.Controls['TxtAdminBadge'].Text) | DRY-RUN" }
            if ($sync.StatusText) { $sync.StatusText.Text = "[DRY-RUN] " + (Get-WinForgeText -Key "OptDryRunGui") }
            Write-WinForgeLog -Level "INFO" -Component "DryRun" -Message "Launched GUI in Dry-Run simulation mode (-DryRunGui). No changes will be written to Windows."
        }

        $initMsg = Get-WinForgeText -Key "MsgInitialized" -FormatArgs @($sync.CurrentLocale, [System.Globalization.CultureInfo]::CurrentUICulture.Name)
        Write-WinForgeLog -Level "OK" -Component "WinForge" -Message $initMsg
    })

    Register-WinForgeCardClick -ListName "LstDebloat" -OnChanged { Update-WinForgeDebloatSelectionCount }
    Register-WinForgeCardClick -ListName "LstTweaks" -OnChanged {
        Sync-WinForgeDriverGuardCheckbox
        Update-WinForgeTweakSelectionCount
    }
    Register-WinForgeCardKeyboardToggle -ListName "LstApps" -OnChanged {
        $sync.UserTouchedApps = $true
        $sync.UserOverrodeSelections = $true
        Sync-WinForgeRuntimeSelection -FromApps
        Update-WinForgeAppSelectionCount
    }
    Register-WinForgeCardKeyboardToggle -ListName "LstDebloat" -OnChanged { Update-WinForgeDebloatSelectionCount }
    Register-WinForgeCardKeyboardToggle -ListName "LstTweaks" -OnChanged {
        Sync-WinForgeDriverGuardCheckbox
        Update-WinForgeTweakSelectionCount
    }
    foreach ($respCtrl in @("GridTopCleanup", "LstDebloat", "LstStartup", "LstServices", "LstCacheTargets", "LstTweaks")) {
        if ($sync.Controls[$respCtrl]) {
            $sync.Controls[$respCtrl].Add_SizeChanged({ Sync-WinForgeResponsiveCardGrids })
            $sync.Controls[$respCtrl].Add_Loaded({ Sync-WinForgeResponsiveCardGrids })
        }
    }

    $window.Add_PreviewKeyDown({
        param($sender, $e)
        $mods = [System.Windows.Input.Keyboard]::Modifiers
        if ($e.Key -eq [System.Windows.Input.Key]::F -and (($mods -band [System.Windows.Input.ModifierKeys]::Control) -eq [System.Windows.Input.ModifierKeys]::Control)) {
            $step3Box = switch ($sync.Step3ActiveTab) { "Startup" { "TxtStartupSearch" } "Services" { "TxtServicesSearch" } default { "TxtDebloatSearch" } }
            $map = @{ 1 = "TxtAppSearch"; 3 = $step3Box; 4 = "TxtTweakSearch" }
            $step = [int]$sync.CurrentWizardStep
            if ($map.ContainsKey($step) -and $sync.Controls[$map[$step]]) {
                $null = $sync.Controls[$map[$step]].Focus()
                $e.Handled = $true
            }
        } elseif ($e.Key -eq [System.Windows.Input.Key]::L -and (($mods -band [System.Windows.Input.ModifierKeys]::Control) -eq [System.Windows.Input.ModifierKeys]::Control)) {
            if ($sync.Controls["BtnToggleLogs"]) {
                $sync.Controls["BtnToggleLogs"].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                $e.Handled = $true
            }
        } elseif ((($mods -band [System.Windows.Input.ModifierKeys]::Control) -eq [System.Windows.Input.ModifierKeys]::Control) -and ($e.Key -in @([System.Windows.Input.Key]::D1, [System.Windows.Input.Key]::D2, [System.Windows.Input.Key]::D3, [System.Windows.Input.Key]::D4, [System.Windows.Input.Key]::D5))) {
            $targetStep = ([int]$e.Key - [int][System.Windows.Input.Key]::D0)
            Set-WinForgeWizardStep $targetStep
            $e.Handled = $true
        } elseif ($e.Key -eq [System.Windows.Input.Key]::Escape) {
            if ($sync.Controls["BorderSnapshotDiffOverlay"] -and $sync.Controls["BorderSnapshotDiffOverlay"].Visibility -eq [System.Windows.Visibility]::Visible) {
                $sync.Controls["BorderSnapshotDiffOverlay"].Visibility = [System.Windows.Visibility]::Collapsed
                $e.Handled = $true
                return
            }
            if ($sync.Controls["BorderWingetSearchResults"] -and $sync.Controls["BorderWingetSearchResults"].Visibility -eq [System.Windows.Visibility]::Visible) {
                $sync.Controls["BorderWingetSearchResults"].Visibility = [System.Windows.Visibility]::Collapsed
                $e.Handled = $true
                return
            }
            $focused = [System.Windows.Input.Keyboard]::FocusedElement
            if ($focused -is [System.Windows.Controls.TextBox] -and ($focused.Name -in @("TxtAppSearch", "TxtDebloatSearch", "TxtTweakSearch", "TxtStartupSearch", "TxtServicesSearch")) -and -not [string]::IsNullOrEmpty($focused.Text)) {
                $focused.Text = ""
                $e.Handled = $true
            }
        } elseif (($mods -band [System.Windows.Input.ModifierKeys]::Alt) -eq [System.Windows.Input.ModifierKeys]::Alt) {
            $cur = if ($null -ne $sync.CurrentWizardStep) { [int]$sync.CurrentWizardStep } else { 0 }
            $realKey = if ($e.Key -eq [System.Windows.Input.Key]::System) { $e.SystemKey } else { $e.Key }
            if ($realKey -eq [System.Windows.Input.Key]::Home) {
                Set-WinForgeWizardStep 0
                $e.Handled = $true
            } elseif ($cur -ge 1 -and $realKey -eq [System.Windows.Input.Key]::Left) {
                Set-WinForgeWizardStep ([Math]::Max(0, $cur - 1))
                $e.Handled = $true
            } elseif ($cur -ge 1 -and $cur -lt 5 -and $realKey -eq [System.Windows.Input.Key]::Right) {
                Set-WinForgeWizardStep ([Math]::Min(5, $cur + 1))
                $e.Handled = $true
            }
        }
    })

    $window.Add_DragOver({
        param($sender, $e)
        $okDrop = $false
        if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
            $files = @($e.Data.GetData([System.Windows.DataFormats]::FileDrop))
            if ($files.Count -gt 0 -and $files[0] -match '\.json$') { $okDrop = $true }
        }
        $e.Effects = if ($okDrop) { [System.Windows.DragDropEffects]::Copy } else { [System.Windows.DragDropEffects]::None }
        $e.Handled = $true
    })
    $window.Add_Drop({
        param($sender, $e)
        if (-not $e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) { return }
        $files = @($e.Data.GetData([System.Windows.DataFormats]::FileDrop))
        if ($files.Count -gt 0 -and ($files[0] -match '\.json$') -and (Test-Path -LiteralPath $files[0])) {
            if (Import-WinForgeConfig -FilePath $files[0]) {
                if ($sync.StatusText) {
                    $sync.StatusText.Text = Get-WinForgeText -Key "MsgProfileDropped" -FormatArgs @([System.IO.Path]::GetFileName($files[0]))
                }
                if (Test-WinForgeStepReady -StepIndex 5) { Set-WinForgeWizardStep 5 } else { $sync.PendingStepJump = 5 }
            }
        }
    })
    $window.Add_Closing({
        param($sender, $e)
        if ($sync.IsApplyingSetup) {
            $closeMsg = Get-WinForgeText -Key "MsgConfirmCloseBusy"
            $ans = [System.Windows.MessageBox]::Show($sender, $closeMsg, "WinForge", [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
            if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { $e.Cancel = $true }
        }
    })
    $window.Dispatcher.Add_UnhandledException({
        param($sender, $e)
        $e.Handled = $true
        $msg = if ($e.Exception) { $e.Exception.Message } else { "Unknown UI error" }
        Write-WinForgeLog -Level "ERROR" -Component "UI" -Message "Handled UI exception: $msg"
    })
    $window.Add_Closed({ Close-WinForgeRunspacePool })
    $null = $window.ShowDialog()
}
