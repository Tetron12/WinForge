<div align="center">
  <img src="assets/winforge_logo.png" alt="WinForge Logo" width="76" />
  <h1>WinForge</h1>
  <p><strong>Post-install Windows 11 setup, safe debloat, tweaks, and browser installer in one standalone script.</strong></p>

  <p>
    <img src="https://img.shields.io/badge/Platform-Windows%2011-0078D6?style=flat-square&logo=windows" alt="Windows 11" />
    <img src="https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-5391FE?style=flat-square&logo=powershell" alt="PowerShell 5.1 and 7+" />
    <img src="https://img.shields.io/badge/Languages-24-34D399?style=flat-square" alt="24 Languages" />
    <a href="https://github.com/Tetron12/WinForge/releases/latest"><img src="https://img.shields.io/github/v/release/Tetron12/WinForge?style=flat-square&label=Release&color=6366F1" alt="Latest Release" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-FBBF24?style=flat-square" alt="MIT License" /></a>
  </p>
</div>

---

WinForge packages post-install Windows provisioning, reversible registry tweaks, safe Appx bloatware cleanup, telemetry service tuning, Hosts telemetry blocking, DNS benchmarking, and Winget app installation into a single compiled file: [`dist/WinForge.cmd`](dist/WinForge.cmd) (~`1.7 MB`).

## Guided Flow (GUI)

WinForge opens in a compact, centered `840×540` matte-graphite window with 3 steps:

1. **Optional Windows Components** — Choose whether to remove **OneDrive**, **Microsoft Edge** (keeps WebView2), **Xbox & Game Bar**, or disable **Windows Defender & SmartScreen** (all OFF by default).
2. **Select Browsers** — Clean grid of mainstream browsers (`Chrome`, `Firefox`, `Brave`, `Opera`, `Zen Browser`, `Tor Browser`). Already-installed apps are hidden automatically.
3. **Confirm & Apply** — Creates a System Restore Point and pre-change Registry Snapshot automatically. Includes **Test mode** (locked ON when not elevated; OFF by default when running as Administrator), **Copy changes** (exact commands for review), and a slide-up color-coded **Logs** drawer.

Keyboard shortcuts: `Ctrl+F` (search), `Ctrl+L` (toggle logs), `Ctrl+1..3` (jump step), `Esc` (close logs / clear search), `Alt+Left/Right/Home` (navigate).

> **Security Notice — Windows Defender:** The *Disable Windows Defender & SmartScreen* toggle is **never enabled by default** in any preset and requires an extra confirmation prompt. Disabling real-time protection leaves your PC exposed unless another antivirus is installed. Because this script includes optional Defender-disabling logic, some security scanners may flag it heuristically; inspect the source and verify checksums/attestation before running.

## Download & Verify

Download `WinForge.cmd` and `WinForge.cmd.sha256` from the [Releases page](https://github.com/Tetron12/WinForge/releases/latest), then verify integrity before launching:

```powershell
# Verify SHA-256 checksum
Get-FileHash .\WinForge.cmd -Algorithm SHA256
Get-Content .\WinForge.cmd.sha256

# Verify GitHub build provenance attestation (requires GitHub CLI)
gh attestation verify .\WinForge.cmd --repo Tetron12/WinForge
```

Double-click `WinForge.cmd` to start. UAC elevation re-extracts and verifies the payload SHA-256 inside an Admin-only `%ProgramData%\WinForge\runtime\` directory before executing. *(If UAC is declined, WinForge stays open in locked Test mode.)*

## Headless CLI

```powershell
# Launch GUI (or preview safely in Test mode)
.\dist\WinForge.cmd
.\dist\WinForge.cmd -DryRunGui

# Built-in presets: EssentialFresh | DeveloperWorkstation | GamingLowLatency | MinimalPrivacy
.\dist\WinForge.cmd -ListPresets
.\dist\WinForge.cmd -Headless -Preset EssentialFresh -DryRun
.\dist\WinForge.cmd -Headless -Preset DeveloperWorkstation
.\dist\WinForge.cmd -Headless -Preset EssentialFresh -Revert

# Custom profile JSON, rollback, maintenance & help
.\dist\WinForge.cmd -Headless -Config .\winforge-profile.json -WingetScope user -SkipRestorePoint
.\dist\WinForge.cmd -Headless -RestoreSnapshot
.\dist\WinForge.cmd -Headless -Maintenance SystemHealth
.\dist\WinForge.cmd -Help
```

## Documentation

- [`docs/TWEAKS.md`](docs/TWEAKS.md) — Complete table of all tweaks, categories, defaults, and reversibility.
- [`CHANGELOG.md`](CHANGELOG.md) — Release and change history.
- [`SECURITY.md`](SECURITY.md) — Verification and vulnerability reporting.

## Project Structure

```text
WinForge/
├── assets/          # Logo, ICO, and component PNG icons
├── config/          # JSON catalogs (apps, tweaks, debloat, services, DNS, GPU, presets, 24 locales)
├── dist/            # Compiled standalone WinForge.cmd
├── docs/            # Auto-generated reference docs (TWEAKS.md)
├── functions/       # Modular PowerShell + WPF logic
├── scripts/         # CLI bootstrap (start.ps1) and entrypoint (main.ps1)
├── tests/           # Automated test suite (PS 5.1 & PS 7+)
├── tools/           # Static hygiene & locale parity audit (audit.py)
├── xaml/            # WPF MainWindow layout
└── Compile.ps1      # Deterministic single-file builder
```

## Build & Test from Source

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Compile.ps1
python tools/audit.py
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
```

## License

[MIT License](LICENSE)
