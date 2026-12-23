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

**WinForge** brings automated post-install workstation provisioning, curated Winget package deployment, hardware-aware GPU driver diagnostics, pre-installed app cleanup, and reversible system tweaks together in a single self-contained, gzip-compressed Windows script ([`dist/WinForge.cmd`](dist/WinForge.cmd), ~`2.3 MB`).

## Preview

![WinForge Home — Recommended Setup & Custom Mode](assets/preview_home.png)

![WinForge Unified Obsidian-Glass Applications Step](assets/preview_apps.png)

## Capabilities

- **Win11Debloat-Style Guided 3-Step Flow (Compact & Centered)**: Opens in a compact, screen-centered `980×620` matte-graphite window (`#111317` canvas, `#181B21` panels, zero shadows, zero gradients, zero distracting animations) with a single **Recommended Setup** flow: **1. Optional Windows Components** (Edge / OneDrive / Defender / Xbox) -> **2. Select Applications** (141 curated Winget apps) -> **3. Review & Apply** (smart summary, reboot reasons, Dry-Run preview, one-click rollback, and keyboard shortcuts `Ctrl+F`, `Ctrl+L`, `Ctrl+1..3`, `Space`, `Esc`, `Alt+Left/Right/Home`).
- **Instant Startup, Compact Bundle & Smart Caching**: Compiles deterministically into a single `~2.3 MB` `dist/WinForge.cmd` via `LF`-normalized gzip+Base64 config compression (cleaning up its temp runtime file safely on exit without racing UAC elevation). Renders immediately while cached hardware telemetry (including TPM 2.0 & Secure Boot status), current DNS inspection, and per-step system scanners run asynchronously via a thread-safe UI pump (`ConcurrentQueue`). Winget/dependency downloads disable PowerShell progress bar rendering (`$ProgressPreference = 'SilentlyContinue'`) to prevent PS 5.1 throttling.
- **Curated Applications (141 Apps / 11 Categories)**: Focuses strictly on transformative non-built-in power tools with embedded PNG brand icons, a unified frosted Category Accordion starting with **Recommended Picks** (29 curated power tools), **bilingual EN/TR diacritic-insensitive semantic search** (e.g., `tarayici`, `pdf`, `zip`, `sifre`, `muzik`, `oyun`), automatic installed-app detection, custom Winget ID input, live Winget search, PC installed app import, official Winget JSON export/import, Winget scope `user`/`machine`, offline bundle download, bulk uninstall, and automatic transient Winget retry.
- **Automatic GPU & Driver Advisor**: Inspects multi-GPU PCI Vendor/Device IDs (`NVIDIA 10DE`, `AMD 1002`, `Intel 8086`), driver age, and automatically queries Windows Update driver offers in the background (plus AMD/Intel Winget version checks); detects fallback Microsoft Basic Display Adapters, provides a one-click Windows Update GPU driver block guard, displays recommended GPU driver tools & diagnostics (`DDU`, `GPU-Z`), links official driver portals, and shows 5 core runtimes (`VC++ x64/x86`, `DirectX`, `.NET 8`, `.NET 9`) as 2-column selection cards.
- **Cleanup & Services Engine (163 Debloat Targets / 14 Curated Services)**: Unified 2x2 icon-plate quick toggles for **OneDrive**, **Microsoft Edge** (preserving WebView2), **Windows Defender & SmartScreen** (with live Tamper Protection detection), and **Xbox & Game Bar**, plus automatic safe bloatware cleanup, preset telemetry service tuning, and post-setup cache cleanup inside **Recommended Setup**.
- **System Tweaks, Live Update Policy, Maintenance & Auto-DNS Advisor (121 Tweaks / 8 DoH Presets)**: Scans current registry state (`Applied` vs `Default`), reads the active Windows Update policy automatically (`Get-WinForgeWindowsUpdatePolicy`), creates pre-apply Registry Snapshots with **History & Diff** and one-click/auto rollback, includes Windows **Computer Name** rename & validation, Power Plan / Hibernation controls, Hosts Telemetry Guard, Smart Maintenance (`DISM + SFC Repair`, `Winget Reset`, `DNS & Winsock Flush`), and continuously benchmarks upstream DNS providers (`Cloudflare`, `Google`, `Quad9`, `OpenDNS`, `AdGuard`) with live Windows 11 DoH verification.
- **24-Language Localization, Accessibility, Drag & Drop & UAC Continuity**: Auto-detects the OS display language, switches across all 24 locales (`412` keys) live at runtime (including RTL layout for `ar-SA`), provides `AutomationProperties.Name` + tooltips across icon-only controls, supports smart `.json` drag-and-drop summaries (reporting new uninstalled apps + tweaks/cleanup queued), preserves selections across UAC elevation, and exports single-file dark HTML setup reports.

## Usage

### Quick Download & Launch (Verify SHA-256)

Download `WinForge.cmd` and `WinForge.cmd.sha256` from the [GitHub Release page](https://github.com/Tetron12/WinForge/releases/latest) (recommended), or grab the latest build from `main` and verify its hash before running:

```powershell
# Download from Releases (recommended) and verify SHA-256:
Get-FileHash .\WinForge.cmd -Algorithm SHA256
Get-Content .\WinForge.cmd.sha256
.\WinForge.cmd
```

*(Note: Unverified remote download inside UAC elevation is disabled; `WinForge.cmd` must be present locally to elevate.)*

### Quick Local Launch (Single-File `WinForge.cmd`)

1. Download [`WinForge.cmd`](dist/WinForge.cmd) (and optionally `WinForge.cmd.sha256`) from the [GitHub Release page](https://github.com/Tetron12/WinForge/releases/latest).
2. *(Optional)* Verify file integrity in PowerShell:
   ```powershell
   Get-FileHash .\WinForge.cmd -Algorithm SHA256
   Get-Content .\WinForge.cmd.sha256
   ```
3. **Double-click `WinForge.cmd`** (bypasses Windows 11's default `Restricted` PowerShell execution policy and Mark-of-the-Web block automatically).
4. Accept the Windows UAC Administrator prompt when asked. WinForge elevates automatically (or continues cleanly in Standard User mode if UAC is declined) and launches the WPF interface on a dedicated STA runspace.

### Headless CLI

```powershell
# Launch the GUI directly
.\dist\WinForge.cmd

# Preview planned actions safely without modifying Windows (-DryRun)
.\dist\WinForge.cmd -Headless -Preset DeveloperWorkstation -DryRun

# Apply a setup preset headlessly (EssentialFresh | DeveloperWorkstation | GamingLowLatency | MinimalPrivacy), revert tweaks, or list presets
.\dist\WinForge.cmd -Headless -Preset DeveloperWorkstation
.\dist\WinForge.cmd -Headless -Preset EssentialFresh -Revert
.\dist\WinForge.cmd -Headless -Config .\winforge-profile.json -WingetScope user -SkipRestorePoint
.\dist\WinForge.cmd -ListPresets

# Maintenance, computer rename, power plans, snapshots, locale & CLI help
.\dist\WinForge.cmd -Headless -PowerPlan ULTIMATE -Maintenance SystemHealth -ComputerName WORKSTATION-01
.\dist\WinForge.cmd -Headless -RestoreSnapshot
.\dist\WinForge.cmd -Locale tr-TR -NoElevation
.\dist\WinForge.cmd -Help
```

## Project Structure

```text
WinForge/
├── assets/          # Embedded icon and header artwork
├── config/          # Declarative JSON catalogs (apps, tweaks, debloat, services, DNS, GPU, presets, 24 locales)
├── dist/            # Compiled standalone WinForge.cmd (generated by Compile.ps1)
├── functions/       # Modular PowerShell + WPF logic modules (including Automation.ps1)
├── scripts/         # CLI entrypoint and dedicated STA UI runner
├── tests/           # Automated validation suite (PowerShell 5.1 & 7+)
├── xaml/            # Fluent dark WPF MainWindow layout
└── Compile.ps1      # Deterministic single-file builder
```

## Building & Testing from Source

WinForge compiles deterministically into a single standalone [`dist/WinForge.cmd`](dist/WinForge.cmd):

```powershell
# Rebuild dist/WinForge.cmd
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Compile.ps1

# Run automated validation suite (PowerShell 5.1 and PowerShell 7+)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
```

## Security & License

- See [SECURITY.md](SECURITY.md) for script verification (`Get-FileHash`) and vulnerability reporting.
- Licensed under the [MIT License](LICENSE).
