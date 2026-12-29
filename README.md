<div align="center">
  <img src=".github/logo.png" alt="WinForge Logo" width="84" />
  <h1>WinForge</h1>
  <p><strong>Standalone Windows 11 post-install setup, safe debloat, reversible tweaks, DNS/DoH, and browser installer.</strong></p>
  <p>One auditable file. 24 languages. Zero third-party binaries. Built-in rollback.</p>

  <p>
    <a href="https://github.com/Tetron12/WinForge/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/Tetron12/WinForge/ci.yml?branch=main&style=flat-square&label=CI" alt="CI Status" /></a>
    <a href="https://github.com/Tetron12/WinForge/releases/latest"><img src="https://img.shields.io/github/v/release/Tetron12/WinForge?style=flat-square&label=Release&color=6366F1" alt="Latest Release" /></a>
    <a href="https://github.com/Tetron12/WinForge/releases"><img src="https://img.shields.io/github/downloads/Tetron12/WinForge/total?style=flat-square&label=Downloads&color=10B981" alt="Total Downloads" /></a>
    <img src="https://img.shields.io/badge/Platform-Windows%2011-0078D6?style=flat-square&logo=windows" alt="Windows 11" />
    <img src="https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-5391FE?style=flat-square&logo=powershell" alt="PowerShell 5.1 and 7+" />
    <img src="https://img.shields.io/badge/Languages-24-14B8A6?style=flat-square" alt="24 Languages" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-FBBF24?style=flat-square" alt="MIT License" /></a>
  </p>

  <p>
    <a href="https://github.com/Tetron12/WinForge/releases/latest"><strong>Download Latest Release</strong></a>
    ·
    <a href="docs/TWEAKS.md">Tweaks Reference</a>
    ·
    <a href="docs/ARCHITECTURE.md">Architecture</a>
    ·
    <a href="SECURITY.md">Security Policy</a>
    ·
    <a href="CONTRIBUTING.md">Contributing</a>
  </p>
</div>

---

WinForge packages post-install Windows provisioning, reversible registry tweaks, safe Appx bloatware cleanup, telemetry service tuning, Hosts telemetry blocking, DNS/DoH benchmarking, and Winget browser installation into a single compiled file published on [GitHub Releases](https://github.com/Tetron12/WinForge/releases/latest): **`WinForge.cmd`** (~`1.17 MB`). Build your own reproducible copy anytime from source with [`tools/Compile.ps1`](tools/Compile.ps1).

## At a Glance

| Capability | Included | Notes |
| --- | :---: | --- |
| **Registry Tweaks** | `121` (`79` default) | Ads, AI, Appearance, Edge, Explorer, Gaming, Performance, Privacy, System, Taskbar, Updates ([full table](docs/TWEAKS.md)) |
| **Appx Debloat Rules** | `163` (`108` default) | Safe-by-default removal + automatic leftover cleanup |
| **Windows Services** | `14` (`9` default) | Telemetry & legacy service tuning with full prior-state capture |
| **DNS / DoH Providers** | `8` | Google, Cloudflare (standard, malware, family), OpenDNS, Quad9, AdGuard (standard, family) |
| **Mainstream Browsers** | `6` | Brave, Chrome, Firefox, Opera, Tor Browser, Zen Browser via official Winget IDs |
| **Core Runtimes & GPU** | `5` runtimes | VC++ 2015–2022 (`x64`/`x86`), DirectX, .NET 8 & 9 Desktop + hardware-aware GPU Advisor |
| **Languages** | `24` | Auto-detected from OS UI culture; lazy-loaded per active locale |

## Quick Start (Download & Verify)

Download `WinForge.cmd` and `WinForge.cmd.sha256` from the [Releases page](https://github.com/Tetron12/WinForge/releases/latest), or fetch and verify directly in PowerShell:

```powershell
# Download latest WinForge.cmd and checksum
$base = "https://github.com/Tetron12/WinForge/releases/latest/download"
Invoke-WebRequest "$base/WinForge.cmd" -OutFile .\WinForge.cmd
Invoke-WebRequest "$base/WinForge.cmd.sha256" -OutFile .\WinForge.cmd.sha256

# Verify SHA-256 checksum
$expected = ((Get-Content .\WinForge.cmd.sha256 -Raw).Trim() -split '\s+')[0]
$actual   = (Get-FileHash .\WinForge.cmd -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actual -ne $expected) { throw "SHA-256 mismatch!" } else { "SHA-256 OK: $actual" }

# Optional: verify GitHub build provenance attestation (requires GitHub CLI)
gh attestation verify .\WinForge.cmd --repo Tetron12/WinForge
```

Double-click `WinForge.cmd` to launch. If not already elevated, WinForge requests UAC, re-extracts and verifies the payload SHA-256 inside an Admin-only `%ProgramData%\WinForge\runtime\` directory (with symlink/junction checks), and executes from there. If UAC is declined, WinForge stays open in locked **Test mode**.

> **Antivirus / VirusTotal Transparency:** Because `WinForge.cmd` is a standalone script that contains *optional* Defender-disabling logic (off by default, behind an extra confirmation prompt), some security scanners may flag it heuristically. Inspect the source, check the file hash on [virustotal.com](https://www.virustotal.com/), verify provenance with `gh attestation verify`, or compile locally via [`tools/Compile.ps1`](tools/Compile.ps1).

## Guided Flow (GUI)

WinForge opens in a compact, centered `840×540` matte-graphite WPF window with 3 steps:

1. **Optional Windows Components** — Optionally remove **OneDrive** (keeps `%USERPROFILE%\OneDrive` user files), **Microsoft Edge** (keeps `WebView2` & `EdgeUpdate`), **Xbox & Game Bar**, or disable **Windows Defender & SmartScreen**. All toggles are **OFF by default**.
2. **Select Browsers** — Clean card grid of mainstream browsers (`Brave`, `Chrome`, `Firefox`, `Opera`, `Tor Browser`, `Zen Browser`). Already-installed browsers are hidden automatically.
3. **Confirm & Apply** — Creates a System Restore Point, Registry Snapshot, and Full Undo State before applying. Includes **Test mode** (locked ON when un-elevated; OFF by default as Administrator), **Copy changes** (exact commands for review), a slide-up color-coded **Logs** drawer, and compact hero undo buttons (**Undo All** and **Undo Registry Only**).

**Keyboard shortcuts:** `Ctrl+F` search · `Ctrl+L` toggle logs · `Ctrl+1..3` jump to step · `Esc` close logs / clear search · `Alt+Left` / `Alt+Right` / `Alt+Home` navigate.

> **Security Notice — Windows Defender:** The *Disable Windows Defender & SmartScreen* toggle is **never enabled by default** and requires an extra confirmation prompt. Disabling real-time protection leaves your PC exposed unless another antivirus is installed.

## Safety & Rollback

- **Automatic Pre-Change Backups:** Saves a Windows System Restore Point, Registry Snapshot (`snapshot_*.json`), and Full Undo State (`undo_state_*.json`) to `%TEMP%\WinForge\backups\` (keeping the newest 10 of each).
- **Full Undo Coverage:** Restores registry values, Hosts Guard entries, per-adapter DNS/DoH settings, power plan, services, disabled scheduled tasks, hibernation state, Winget `settings.json`, and optional component policies.
- **Hardened Elevation:** Re-stages both the payload and `elevate_state.json` into Admin-only `%ProgramData%\WinForge\runtime\` (`SYSTEM` + `Administrators`), enforces SHA-256 verification, and rejects `ReparsePoint` symlinks/junctions.
- **Supply-Chain Hygiene:** Installs apps from upstream Winget package IDs (zero bundled third-party binaries). Winget repair downloads enforce Microsoft Authenticode signature checks and optional GitHub SHA-256 verification.
- **Data Preservation:** Never deletes `%USERPROFILE%\OneDrive` personal files, preserves `WebView2` / `EdgeUpdate`, and skips shortcuts pointing to disconnected removable or network drives.

## Headless CLI

```powershell
# Launch GUI (or preview safely in Test mode)
.\WinForge.cmd
.\WinForge.cmd -DryRunGui

# Preview or revert the default safe setup headlessly
.\WinForge.cmd -Headless -DryRun
.\WinForge.cmd -Headless -Revert

# Apply a custom exported JSON profile
.\WinForge.cmd -Headless -Config .\winforge-profile.json -WingetScope user -SkipRestorePoint

# Roll back changes or run maintenance tasks
.\WinForge.cmd -Headless -RestoreSnapshot
.\WinForge.cmd -Headless -RestoreUndo
.\WinForge.cmd -Headless -Maintenance SystemHealth
.\WinForge.cmd -Help
```

### CLI Reference

| Flag | Description |
| --- | --- |
| `-Headless` | Run setup actions without launching the WPF GUI |
| `-DryRun` | Preview planned headless actions without modifying Windows |
| `-DryRunGui` | Launch the interactive GUI with Test mode pre-enabled |
| `-Revert` | Revert tweaks from the default setup or `-Config` profile in headless mode |
| `-Config <path>` | Apply an exported WinForge JSON profile headlessly |
| `-RestoreSnapshot` | Restore registry entries from the newest pre-WinForge backup snapshot |
| `-RestoreUndo` | Restore the newest full undo state (registry, hosts, DNS/DoH, power, services, tasks, hibernation) |
| `-PowerPlan <id>` | Activate a Windows power plan GUID or `ULTIMATE` in headless mode |
| `-Maintenance <task>` | Run `SystemHealth`, `WingetReset`, or `NetworkFlush` |
| `-ComputerName <name>` | Rename the computer (1–15 NetBIOS characters) in headless mode |
| `-WingetScope <scope>` | Override Winget install scope (`user` or `machine`) |
| `-SkipRestorePoint` | Skip automatic System Restore Point creation in headless mode |
| `-Locale <code>` | Set preferred UI/log locale (e.g. `en-US`, `tr-TR`, `de-DE`, `ja-JP`) |
| `-NoElevation` | Skip automatic UAC elevation and run in the current privilege context |
| `-Help` | Display CLI usage instructions and exit |

## Supported Languages (24)

WinForge automatically detects your Windows UI language and lazy-loads only the active translation overlay (`config/i18n/*.json`).

<details>
<summary>View all 24 supported languages</summary>

| Code | Language | Code | Language | Code | Language |
| --- | --- | --- | --- | --- | --- |
| `ar-SA` | العربية (Arabic) | `hi-IN` | हिन्दी (Hindi) | `pt-BR` | Português (Brasil) |
| `cs-CZ` | Čeština (Czech) | `id-ID` | Bahasa Indonesia | `ro-RO` | Română (Romanian) |
| `de-DE` | Deutsch (German) | `it-IT` | Italiano (Italian) | `ru-RU` | Русский (Russian) |
| `el-GR` | Ελληνικά (Greek) | `ja-JP` | 日本語 (Japanese) | `sv-SE` | Svenska (Swedish) |
| `en-US` | English | `ko-KR` | 한국어 (Korean) | `th-TH` | ไทย (Thai) |
| `es-ES` | Español (Spanish) | `nl-NL` | Nederlands (Dutch) | `tr-TR` | Türkçe (Turkish) |
| `fr-FR` | Français (French) | `pl-PL` | Polski (Polish) | `uk-UA` | Українська (Ukrainian) |
| `vi-VN` | Tiếng Việt (Vietnamese) | `zh-CN` | 简体中文 (Chinese Simplified) | `zh-TW` | 繁體中文 (Chinese Traditional) |

</details>

## Project Structure

```text
WinForge/
├── .github/             # Logo PNG, issue/PR templates, Dependabot, release config, CI/Release workflows
├── config/              # JSON catalogs (apps, tweaks, debloat, services, DNS, GPU, defaults, locales, icons)
│   └── i18n/            # 23 per-language catalog overlays (lazy-loaded per active locale)
├── docs/                # Auto-generated TWEAKS.md reference & ARCHITECTURE.md overview
├── src/
│   ├── core/            # Core engine, localization, apps, debloat, cleanup/undo, tweaks, services, GPU, automation
│   ├── ui/              # WPF controllers, chrome, scanners, 3-step wizard flow
│   ├── MainWindow.xaml  # Matte-graphite WPF layout
│   ├── main.ps1         # Entrypoint (STA UI runspace & unified headless/GUI execution order)
│   └── start.ps1        # CLI bootstrap & SHA-256-pinned UAC elevation staging
├── tests/               # Isolated automated test suite (PowerShell 5.1 & 7+)
├── tools/               # Compile.ps1, static audit.py, generate_tweaks_doc.py, PSScriptAnalyzerSettings.psd1
├── CHANGELOG.md         # Release and change history
├── CODE_OF_CONDUCT.md   # Community standards (Contributor Covenant v2.1)
├── CONTRIBUTING.md      # Local setup, coding rules, and PR checklist
├── LICENSE              # MIT License
├── README.md            # Project overview
└── SECURITY.md          # Security model and private vulnerability reporting
```

## Build & Test from Source

```powershell
# Compile standalone dist/WinForge.cmd
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\Compile.ps1

# Static hygiene & documentation checks
python tools/audit.py --strict-keys --fail-unused
python tools/generate_tweaks_doc.py --check

# Automated test suite on both Windows PowerShell 5.1 and PowerShell 7+
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
```

## Documentation

- [`docs/TWEAKS.md`](docs/TWEAKS.md) — Complete auto-generated table of all `121` tweaks, categories, defaults, and reversibility.
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — Build pipeline, elevation security model, and undo/rollback flow.
- [`CHANGELOG.md`](CHANGELOG.md) — Versioned release history.
- [`SECURITY.md`](SECURITY.md) — Verification steps and private vulnerability reporting.
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — How to contribute tweaks, fixes, and translations.
- [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md) — Community expectations.

## License

Released under the [MIT License](LICENSE).
