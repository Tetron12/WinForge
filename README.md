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

<p align="center">
  <img src="assets/preview_home.png" alt="WinForge Home Role Selector" width="49%" />
  <img src="assets/preview_apps.png" alt="WinForge Step 1 Applications" width="49%" />
</p>

## Capabilities

- **Home Role Selector & Guided Step-by-Step Wizard**: Opens directly onto a fast role selector with **Standard** and **Developer** profiles (where **Developer** dynamically extends **Standard** with Python, Node.js, Git, VS Code, Terminal, PowerShell 7, GitHub CLI, `uv`, and engineering tweaks). Apply a profile immediately or step through **Apps -> GPU & Runtimes -> App Cleanup & AI -> System Tweaks & DNS -> Review & Apply**.
- **Instant Startup & Background Scanners**: Renders the Home view immediately while hardware telemetry and per-step system scanners run asynchronously in the background. Navigation into any step whose background scan is still running is safely guarded until detection completes.
- **Curated Applications (102 Apps / 9 Categories)**: Includes Microsoft Store packages and open-source tools (such as FxSound, FFmpeg, Kdenlive, BleachBit, QuickLook, and Flow Launcher) with semantic per-app icons, automatic installed-app detection, automatic exclusion of already-installed apps from preset selections, installed/selected filters, and silent Winget deployment.
- **Automatic GPU & Driver Advisor**: Inspects multi-GPU PCI Vendor/Device IDs (`NVIDIA 10DE`, `AMD 1002`, `Intel 8086`), driver age, and Windows Update driver offers; detects fallback Microsoft Basic Display Adapters, provides a one-click Windows Update GPU driver block guard, links official driver portals, and auto-detects core runtimes (`VC++ x64/x86`, `DirectX`, `.NET 8`).
- **App Cleanup & AI Control (163 Targets)**: Scans installed Appx packages live, highlights safe cleanup candidates, includes an installed-only view filter, Windows AI / Copilot / Recall toggles, and OneDrive detection & removal.
- **System Tweaks & DNS (108 Tweaks / 8 DoH Presets)**: Scans current registry state (`Applied` vs `Default`) in the background, supports desktop-aware power tuning, full rollback, `WM_SETTINGCHANGE` shell refresh, and one-click DNS + Windows 11 DoH switching (`Google`, `Cloudflare`, `Quad9`, `AdGuard`, `OpenDNS`, or DHCP reset).
- **50-Language Localization & Portable Profiles**: Auto-detects the OS display language (`CultureInfo.CurrentUICulture`), switches locales live at runtime (including RTL layouts for `ar-SA`, `he-IL`, `fa-IR`, `ur-PK`), exports/imports JSON setup profiles from Step 5 or `-Config`, and logs diagnostics both inline and to `%TEMP%\WinForge\winforge.log`.

## Usage

### Quick Launch (Recommended)

1. Download [`dist/WinForge.ps1`](dist/WinForge.ps1) (from the repository or the latest GitHub Release).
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
├── functions/       # Modular PowerShell + WPF logic modules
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

## Contributing, Security & License

- See [CONTRIBUTING.md](CONTRIBUTING.md) for development conventions and pull request checks.
- See [SECURITY.md](SECURITY.md) for script verification (`Get-FileHash`) and vulnerability reporting.
- Licensed under the [MIT License](LICENSE).
