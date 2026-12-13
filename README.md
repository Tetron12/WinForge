<div align="center">
  <img src="assets/winforge_logo.png" alt="WinForge Logo" width="84" />
  <h1>WinForge</h1>
  <p><strong>Post-Installation Workstation Setup, Batch App Installer, GPU Advisor, and System Optimization Suite for Windows 10 &amp; 11</strong></p>

  <p>
    <img src="https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D6?style=flat-square&logo=windows" alt="Windows 10 / 11" />
    <img src="https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-5391FE?style=flat-square&logo=powershell" alt="PowerShell 5.1 and 7+" />
    <img src="https://img.shields.io/badge/Languages-24%20Locales-34D399?style=flat-square" alt="24 Locales" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-FBBF24?style=flat-square" alt="MIT License" /></a>
  </p>
</div>

---

**WinForge** brings automated post-install workstation provisioning, curated Winget package deployment, hardware-aware GPU driver diagnostics, pre-installed app cleanup, and reversible system tweaks together in a single self-contained PowerShell + WPF script ([`dist/WinForge.ps1`](dist/WinForge.ps1)).

## Preview

![WinForge Home Role Selector](assets/preview_home.png)

![WinForge Step 1 Applications](assets/preview_apps.png)

## Capabilities

- **Home Role Selector & Guided 5-Step Wizard**: Opens directly onto a fast role selector with **4 setup profiles** — **Standard** (`EssentialFresh`), **Developer** (`DeveloperWorkstation`), **Gaming** (`GamingLowLatency`), and **Minimal Privacy** (`MinimalPrivacy`), where **Developer** and **Gaming** dynamically extend **Standard**. Both **Standard** and **Minimal Privacy** pre-select full automatic non-essential Windows telemetry, bloat, ad, AI, Edge-junk, tracking, and safe background service shutdown (while keeping subjective UI preferences optional). Apply a profile immediately, start from a **Clean Slate** (**Custom Setup**), reload your last profile, or step through **1. Apps -> 2. GPU & Runtimes -> 3. Cleanup, Startup & Services -> 4. Tweaks & DNS -> 5. Review & Execute** (with clickable Review summary cards, Dry-Run command preview, animated live `[3/8]` per-package execution progress, human-readable Winget error diagnostics, post-setup new Startup & Desktop shortcut cleanup, Post-Apply Restart/Shutdown options, single-file dark HTML setup report export, and keyboard shortcuts `Ctrl+F`, `Ctrl+L`, `Ctrl+1..5`, `Space`, `Esc`, `Alt+Left/Right/Home`).
- **Instant Startup, Crash-Free UI Pump & Background Scanners**: Renders the Home view immediately while hardware telemetry (including TPM 2.0 & Secure Boot status), current DNS inspection, and per-step system scanners run asynchronously in the background via a thread-safe UI pump (`ConcurrentQueue`, zero cross-runspace Dispatcher traps). Navigation into any step whose background scan is still running is safely guarded until detection completes.
- **Curated Applications (141 Apps / 11 Categories)**: Focuses strictly on transformative non-built-in power tools Windows and modern browsers lack (such as `FxSound`, `Twinkle Tray`, `Flow Launcher`, `CopyQ`, `Windhawk`, `Bitwarden`, `yt-dlp`, `FFmpeg`, `LosslessCut`, `ZoomIt`, `Notion`, `Figma`) rather than redundant image viewers, media players, PDF readers, or screenshot tools already covered by Windows/Edge. Displays applications in a high-density collapsible Category Accordion starting with an expanded **Recommended Picks** section (29 curated power tools) above 11 expandable category groups, with embedded PNG brand icons, rich hover tooltips, one-click Expand/Collapse All, auto-expand on search/filter, automatic installed-app detection, custom Winget ID input, live Winget search, PC installed app import, official Winget JSON export/import, Winget scope `user`/`machine`, offline bundle download, bulk uninstall, automatic transient Winget retry, and search/installed/selected filters.
- **Automatic GPU & Driver Advisor**: Inspects multi-GPU PCI Vendor/Device IDs (`NVIDIA 10DE`, `AMD 1002`, `Intel 8086`), driver age, and automatically queries Windows Update driver offers in the background (plus AMD/Intel Winget version checks); detects fallback Microsoft Basic Display Adapters, provides a one-click Windows Update GPU driver block guard, displays recommended GPU driver tools & diagnostics (`DDU`, `GPU-Z`), links official driver portals, and auto-detects 5 core runtimes (`VC++ x64/x86`, `DirectX`, `.NET 8`, `.NET 9`).
- **Cleanup, Startup & Services (163 Debloat Targets / 14 Curated Services)**: Features a top quick-actions bar for **OneDrive**, **Microsoft Edge** (preserving WebView2), **Windows Defender & SmartScreen** (with live Tamper Protection detection and one-click restore/security links), and **Xbox & Game Bar**, plus 3 sub-tabs: **App Cleanup & AI** (auto-selecting non-essential OEM/Bing/AI/sponsored bloat while keeping core Windows utilities like Store, Photos, Snipping Tool, Calculator, Paint, Notepad, Terminal, Camera, Sound Recorder, and Clock intact/optional, plus risk filtering and expanded post-setup Temp, Windows Update, Delivery Optimization, WER, DirectX Shader & Thumbnail cache cleanup and optional post-install new Startup & Desktop shortcut cleanup), **Startup Manager** (enable/disable/delete/orphan detection across 32/64-bit `Run`/`RunOnce`, Startup folders & Scheduled Tasks), and **Services Manager** (preset-backed safe defaults & restore, including NVIDIA & Diagnostics Hub telemetry services).
- **System Tweaks, Computer Name, Maintenance & Automatic DNS Advisor (121 Tweaks / 8 DoH Presets)**: Scans current registry state (`Applied` vs `Default`) in the background, creates pre-apply Registry Snapshots with a live **History & Diff** viewer and one-click restore, includes Windows **Computer Name** rename & validation, Windows Update Policy & Power Plan / Hibernation controls, Hosts Telemetry Guard, Maintenance tools (`DISM + SFC Repair`, `Winget Reset`, `DNS & Winsock Flush`), and continuously benchmarks upstream DNS providers (`Cloudflare`, `Google`, `Quad9`, `OpenDNS`, `AdGuard`) to recommend the fastest resolver live with Windows 11 DoH switching and verification.
- **24-Language Localization, Drag & Drop & UAC Continuity**: Auto-detects the OS display language (`CultureInfo.CurrentUICulture`), switches across all 24 locales live at runtime (including RTL layout for `ar-SA`), supports dragging and dropping exported `.json` profiles anywhere onto the window, preserves selections plus active step across UAC elevation (including in-memory `irm | iex` runs), lets you retry failed apps in one click, and keeps zero persistent config footprint outside optional session logs and snapshots in `%TEMP%\WinForge`.

## Usage

### One-Line Launch (PowerShell)

```powershell
irm https://raw.githubusercontent.com/Tetron12/WinForge/main/dist/WinForge.ps1 | iex
```

### Quick Local Launch (Single-File `WinForge.cmd`)

1. Download **only [`WinForge.cmd`](dist/WinForge.cmd)** (and optionally `WinForge.cmd.sha256`) from the [GitHub Release page](https://github.com/Tetron12/WinForge/releases/latest) — it is completely self-contained and does not require `WinForge.ps1` beside it.
2. *(Optional)* Verify integrity in PowerShell:
   ```powershell
   Get-FileHash .\WinForge.cmd -Algorithm SHA256
   Get-Content .\WinForge.cmd.sha256
   ```
3. **Double-click `WinForge.cmd`** (bypasses Windows 11's default `Restricted` PowerShell execution policy cleanly, or pass CLI flags like `WinForge.cmd -Headless -Preset DeveloperWorkstation`).
4. Accept the Windows UAC Administrator prompt when asked. WinForge elevates automatically (or continues cleanly in Standard User mode if UAC is declined) and launches the WPF interface on a dedicated STA runspace.

> **Note:** Fresh Windows 11 installs block unsigned `.ps1` files under **Right-click -> Run with PowerShell**. The standalone [`dist/WinForge.cmd`](dist/WinForge.cmd) solves that in one click, while [`dist/WinForge.ps1`](dist/WinForge.ps1) remains available for `irm ... | iex` and direct PowerShell CLI workflows.

### PowerShell & Headless CLI

```powershell
# Launch the GUI directly
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1

# Preview planned actions safely without modifying Windows (-DryRun)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -Preset DeveloperWorkstation -DryRun

# Apply a setup preset headlessly (EssentialFresh | DeveloperWorkstation | GamingLowLatency | MinimalPrivacy), revert tweaks, or list presets
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -Preset DeveloperWorkstation
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -Preset EssentialFresh -Revert
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -Config .\winforge-profile.json -WingetScope user -SkipRestorePoint
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -ListPresets

# Maintenance, computer rename, power plans, snapshots, locale & CLI help
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -PowerPlan ULTIMATE -Maintenance SystemHealth -ComputerName WORKSTATION-01
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -RestoreSnapshot
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Locale tr-TR -NoElevation
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Help
```

## Project Structure

```text
WinForge/
├── assets/          # Embedded icon and header artwork
├── config/          # Declarative JSON catalogs (apps, tweaks, debloat, services, DNS, GPU, presets, 24 locales)
├── dist/            # Compiled standalone WinForge.ps1 (generated by Compile.ps1)
├── functions/       # Modular PowerShell + WPF logic modules (including Automation.ps1)
├── scripts/         # CLI entrypoint and dedicated STA UI runner
├── tests/           # Automated validation suite (PowerShell 5.1 & 7+)
├── xaml/            # Fluent dark WPF MainWindow layout
└── Compile.ps1      # Deterministic single-file builder (UTF-8 BOM)
```

## Building & Testing from Source

WinForge compiles deterministically into a single standalone [`dist/WinForge.ps1`](dist/WinForge.ps1):

```powershell
# Rebuild dist/WinForge.ps1 (UTF-8 BOM for PowerShell 5.1 & 7+ compatibility)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Compile.ps1

# Run automated validation suite (PowerShell 5.1 and PowerShell 7+)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
```

## Security & License

- See [SECURITY.md](SECURITY.md) for script verification (`Get-FileHash`) and vulnerability reporting.
- Licensed under the [MIT License](LICENSE).
