<div align="center">
  <img src="assets/winforge_logo.png" alt="WinForge Logo" width="84" />
  <h1>WinForge</h1>
  <p><strong>Post-Installation Workstation Setup, Batch App Installer, GPU Advisor, and System Optimization Suite for Windows 10 &amp; 11</strong></p>

  <p>
    <img src="https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D6?style=flat-square&logo=windows" alt="Windows 10 / 11" />
    <img src="https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-5391FE?style=flat-square&logo=powershell" alt="PowerShell 5.1 and 7+" />
    <img src="https://img.shields.io/badge/Languages-50%20Locales-34D399?style=flat-square" alt="50 Locales" />
    <img src="https://img.shields.io/badge/License-MIT-FBBF24?style=flat-square" alt="MIT License" />
  </p>
</div>

---

**WinForge** brings automated post-install workstation provisioning, curated package deployment, hardware-aware GPU driver diagnostics, pre-installed app cleanup, and reversible system tweaks together in a single self-contained PowerShell + WPF script ([`dist/WinForge.ps1`](dist/WinForge.ps1)).

## Capabilities

- **Home Role Selector & Guided Step-by-Step Wizard**: Launch directly onto a Win11Debloat-inspired role chooser with **Standard** and **Developer** profiles (where **Developer** includes everything in **Standard** plus Python, Node.js, Git, VS Code, Terminal, PowerShell 7, GitHub CLI, `uv`, and engineering tweaks) — apply immediately or walk step by step through **Apps → GPU & Runtimes → App Cleanup & AI → System Tweaks & DNS → Review & Apply**.
- **Applications**: 102 curated applications (including Store apps and open-source essentials like FxSound, FFmpeg, Kdenlive, BleachBit, QuickLook, and Flow Launcher) across 9 localized categories with semantic app icons, automatic installed-app scanning, installed/selected filters, and silent Winget deployment with live step progress.
- **Automatic GPU & Driver Advisor**: Inspects multi-GPU PCI Vendor/Device IDs (`NVIDIA 10DE`, `AMD 1002`, `Intel 8086`), driver age, and Windows Update driver offers; includes a one-click Windows Update GPU driver block guard, detects fallback Microsoft Basic Display Adapters, links official driver portals, and auto-detects core runtimes (`VC++ x64/x86`, `DirectX`, `.NET 8`).
- **App Cleanup & AI Control**: 163 pre-installed and sponsored Appx targets with live installation detection, an installed-only view filter, smart pre-selection of safe cleanup targets, Windows AI / Copilot / Recall toggles, and clean OneDrive detection & removal.
- **System Tweaks & DNS**: 108 registry and system tweaks (including desktop-aware power tuning) with automatic background state scanning (`Applied` vs `Default`), full rollback support, `WM_SETTINGCHANGE` live shell refresh, and one-click DNS + Windows 11 DoH switching (`Google`, `Cloudflare`, `Quad9`, `AdGuard`, `OpenDNS`, or DHCP reset).
- **Portable Profiles & Diagnostics**: Save or load custom JSON setup profiles directly from Step 5 (or via `-Config`), copy/clear live logs inline, and inspect clear completion summaries.
- **50-Language Localization**: Automatically detects the OS display language (`CultureInfo.CurrentUICulture`), switches languages live at runtime, translates categories and statuses, and supports RTL layouts (`ar-SA`, `he-IL`, `fa-IR`, `ur-PK`).
- **Live Diagnostic Console**: Keeps the PowerShell host console open alongside the GUI so `winget` downloads, registry changes, and errors remain visible in real time.

## Usage

### Quick Launch (Recommended)
1. Download or navigate to `dist\WinForge.ps1`.
2. **Right-click `WinForge.ps1` → Run with PowerShell**.
3. Accept the Windows UAC Administrator prompt. WinForge elevates automatically and launches the WPF interface on a dedicated STA thread while keeping the PowerShell console visible for live diagnostics.

> **Note:** Windows opens `.ps1` files in Notepad on double-click and blocks unsigned scripts under the default `Restricted` execution policy. Using **Right-click → Run with PowerShell** (or setting `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once) is the standard, policy-safe launch path.

### PowerShell & Headless CLI
```powershell
# Launch the GUI directly
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1

# Execute directly in memory
& ([scriptblock]::Create((Get-Content .\dist\WinForge.ps1 -Raw)))

# Preview planned actions safely without modifying Windows (-DryRun)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -Preset DeveloperWorkstation -DryRun

# Apply a setup preset headlessly (EssentialFresh | DeveloperWorkstation) or load a saved profile JSON
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -Preset DeveloperWorkstation
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dist\WinForge.ps1 -Headless -Config .\winforge-profile.json
```

## Building & Testing from Source

WinForge is organized into modular scripts, JSON catalogs, and XAML resources that compile deterministically into [`dist/WinForge.ps1`](dist/WinForge.ps1):

```powershell
# Rebuild dist\WinForge.ps1 (UTF-8 BOM for PowerShell 5.1 & 7+ compatibility)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Compile.ps1

# Run automated validation suite (PowerShell 5.1 and PowerShell 7+)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
```

## Security & License

- To report a security concern or verify script integrity, see [SECURITY.md](SECURITY.md).
- Licensed under the [MIT License](LICENSE).

---

**Topics:** `windows` · `windows-11` · `windows-10` · `powershell` · `wpf` · `winget` · `workstation-setup` · `post-install` · `gpu-drivers` · `privacy` · `system-tweaks` · `localization`
