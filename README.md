<div align="center">
  <img src="assets/winforge_logo.png" alt="WinForge Logo" width="84" />
  <h1>WinForge</h1>
  <p><strong>Post-Installation Workstation Setup, Batch App Installer, GPU Advisor, and System Optimization Suite for Windows 10 &amp; 11</strong></p>

  <p>
    <img src="https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D6?style=flat-square&logo=windows" alt="Windows 10 / 11" />
    <img src="https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-5391FE?style=flat-square&logo=powershell" alt="PowerShell 5.1 and 7+" />
    <img src="https://img.shields.io/badge/Languages-50%20Locales-34D399?style=flat-square" alt="50 Locales" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-FBBF24?style=flat-square" alt="MIT License" /></a>
  </p>
</div>

---

**WinForge** brings automated post-install workstation provisioning, curated Winget package deployment, hardware-aware GPU driver diagnostics, pre-installed app cleanup, and reversible system tweaks together in a single self-contained PowerShell + WPF script ([`dist/WinForge.ps1`](dist/WinForge.ps1)).

## Preview

![WinForge Home Role Selector](assets/preview_home.png)

![WinForge Step 1 Applications](assets/preview_apps.png)

## Capabilities

- **Home Role Selector & Guided Step-by-Step Wizard**: Opens directly onto a fast role selector with **Standard** and **Developer** profiles (where **Developer** dynamically extends **Standard** with Python, Node.js, Git, VS Code, Terminal, PowerShell 7, GitHub CLI, `uv`, and engineering tweaks). Apply a profile immediately or step through **Apps -> GPU & Runtimes -> App Cleanup & AI -> System Tweaks & DNS -> Review & Apply** (with clickable Review summary cards, live in-page execution progress, and keyboard navigation `Ctrl+F`, `Esc`, `Alt+Left/Right`).
- **Instant Startup, Crash-Free UI Pump & Background Scanners**: Renders the Home view immediately while hardware telemetry, current DNS inspection, and per-step system scanners run asynchronously in the background via a thread-safe UI pump (`ConcurrentQueue`, zero cross-runspace Dispatcher traps). Navigation into any step whose background scan is still running is safely guarded until detection completes.
- **Curated Applications (102 Apps / 9 Categories)**: Includes Microsoft Store packages and open-source tools (such as FxSound, FFmpeg, Kdenlive, BleachBit, QuickLook, and Flow Launcher) with embedded real PNG brand icons, automatic installed-app detection, automatic exclusion of already-installed apps from preset selections, automatic transient Winget retry, installed/selected filters, search reset empty-states, and silent Winget deployment.
- **Automatic GPU & Driver Advisor**: Inspects multi-GPU PCI Vendor/Device IDs (`NVIDIA 10DE`, `AMD 1002`, `Intel 8086`), driver age, and automatically queries Windows Update driver offers in the background; detects fallback Microsoft Basic Display Adapters, provides a one-click Windows Update GPU driver block guard, displays exact driver tools (`NVCleanstall`, `Intel DSA`, `GPU-Z`), links official driver portals, and auto-detects core runtimes (`VC++ x64/x86`, `DirectX`, `.NET 8`, `.NET 9`).
- **App Cleanup, Edge/Defender/Xbox Top Bar & AI Control (163 Targets)**: Features an opt-in (unchecked by default) top quick-actions bar for **OneDrive**, **Microsoft Edge** (preserving WebView2), **Windows Defender & SmartScreen** (with live Tamper Protection detection and a one-click Windows Security link), and **Xbox & Game Bar**, plus live Appx scanning, installed-only filtering, optional post-setup cache cleanup, and Windows AI / Copilot / Recall cleanup.
- **System Tweaks & Automatic DNS Advisor (108 Tweaks / 8 DoH Presets)**: Scans current registry state (`Applied` vs `Default`) in the background, shows your active adapter DNS, continuously benchmarks all 5 upstream DNS providers (`Cloudflare`, `Google`, `Quad9`, `OpenDNS`, `AdGuard`) in the background for 2 minutes to recommend the fastest resolver live with one-click selection, supports desktop-aware power tuning, full rollback, automatic shell & Explorer refresh, and Windows 11 DoH switching.
- **50-Language Localization, Drag & Drop & UAC Continuity**: Auto-detects the OS display language (`CultureInfo.CurrentUICulture`), switches locales live at runtime (including RTL layouts for `ar-SA`, `he-IL`, `fa-IR`, `ur-PK`), supports dragging and dropping exported `.json` profiles anywhere onto the window, preserves selections plus active step across UAC elevation (including in-memory `irm | iex` runs), lets you retry failed apps in one click, and keeps zero persistent config footprint outside optional session logs in `%TEMP%\WinForge\winforge.log`.

## Usage

### One-Line Launch (PowerShell)

```powershell
irm https://raw.githubusercontent.com/Tetron12/WinForge/main/dist/WinForge.ps1 | iex
```

### Quick Local Launch

1. Download [`dist/WinForge.ps1`](dist/WinForge.ps1).
2. **Right-click `WinForge.ps1` -> Run with PowerShell**.
3. Accept the Windows UAC Administrator prompt when asked. WinForge elevates automatically (or continues cleanly in Standard User mode if UAC is declined) and launches the WPF interface on a dedicated STA runspace.

> **Note:** Windows opens `.ps1` files in Notepad on double-click and blocks unsigned scripts under the default `Restricted` execution policy. Using **Right-click -> Run with PowerShell** (or running `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once) is the standard, policy-safe launch path.

### PowerShell & Headless CLI

```powershell
# Launch the GUI directly
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1

# Preview planned actions safely without modifying Windows (-DryRun)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -Preset DeveloperWorkstation -DryRun

# Apply a setup preset headlessly (EssentialFresh | DeveloperWorkstation), revert tweaks, or list presets
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -Preset DeveloperWorkstation
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -Preset EssentialFresh -Revert
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -Config .\winforge-profile.json
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -ListPresets
```

## Project Structure

```text
WinForge/
├── assets/          # Embedded icon and header artwork
├── config/          # Declarative JSON catalogs (apps, tweaks, debloat, DNS, GPU, presets, 50 locales)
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
