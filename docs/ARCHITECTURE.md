# WinForge Architecture

This document summarizes how WinForge is built from modular sources, how it elevates safely, and how configuration changes are applied and rolled back.

## Build & Release Pipeline

WinForge keeps development modular under `src/` and `config/` while shipping a single auditable `WinForge.cmd` artifact on GitHub Releases (`dist/` is gitignored).

```mermaid
flowchart LR
    Src["src/ (PS1 + XAML)"] --> Compile["tools/Compile.ps1"]
    Cfg["config/ (JSON catalogs + 23 i18n overlays)"] --> Compile
    Logo[".github/logo.png"] --> Compile
    Compile --> Bundle["dist/WinForge.cmd"]
    Bundle --> CI["CI: smoke test, audit.py, PSScriptAnalyzer, PS 5.1 & 7+ tests"]
    CI --> Rel["Release: SHA-256 + Build Provenance Attestation"]
```

- **Minification & Lazy i18n:** `tools/Compile.ps1` strips insignificant JSON whitespace with a string-aware UTF-8 minifier and embeds the 23 `config/i18n/*.json` overlays separately so only the active locale is loaded at runtime.
- **Non-GUI Fast Path:** CLI modes (`-Headless`, `-Help`, `-DryRun`, `-RestoreSnapshot`, `-RestoreUndo`, etc.) skip loading UI icons, visual assets, and unused translation overlays.

## Runtime & Elevation Flow

```mermaid
flowchart TD
    Launch["User runs WinForge.cmd"] --> Check["src/start.ps1: parse flags, verify FullLanguage"]
    Check --> Admin{"Elevated?"}
    Admin -- No --> Mode{"DryRun / DryRunGui / NoElevation / Help?"}
    Mode -- No --> UAC["Request UAC with SHA-256-pinned payload"]
    UAC -- Approved --> Stage["Stage in %ProgramData%\\WinForge\\runtime\\ (SYSTEM/Admins ACL, ReparsePoint check)"]
    Stage --> Verify["Re-verify payload & elevate_state.json SHA-256"]
    Verify --> Run["Execute src/main.ps1"]
    UAC -- Declined --> Fallback["Interactive: locked Test mode / Headless: exit 1"]
    Mode -- Yes --> Run
    Admin -- Yes --> Run
```

- **No `%TEMP%` TOCTOU:** Elevated execution never runs an unverified copy left in `%TEMP%`. It stages fresh bytes into `%ProgramData%\WinForge\runtime\` with protected `S-1-5-18` (SYSTEM) and `S-1-5-32-544` (Administrators) ACLs and rejects symlinks/junctions (`ReparsePoint`).

## Module Responsibilities

| Area | Files | Responsibility |
| --- | --- | --- |
| Bootstrap | `src/start.ps1` | CLI parsing, LanguageMode guard, SHA-256-pinned elevation staging, self-runtime cleanup |
| Entrypoint | `src/main.ps1` | STA WPF runspace setup and unified headless/GUI execution order |
| Core Engine | `src/core/Core.ps1` | Logging queue, Winget detection/repair (Authenticode-verified), Hosts Guard, DNS/DoH, restore points |
| Localization | `src/core/Localization.ps1` | 24-language resolution, fallback lookup, and WPF binding updates via `ConditionalWeakTable` |
| Tweaks & Services | `src/core/Tweaks.ps1`, `ServicesManager.ps1`, `StartupManager.ps1` | 121 registry tweaks, ID alias compatibility, power plans, 14 managed services, startup entries |
| Cleanup & Undo | `src/core/Cleanup.ps1`, `Debloat.ps1` | 163 Appx rules, deep leftover cleanup, broken shortcut pruning, backup retention, full undo state |
| Apps & GPU | `src/core/Apps.ps1`, `GpuAdvisor.ps1`, `Automation.ps1` | Winget browser installs, JSONC settings helper, GPU driver diagnostics, scheduled maintenance |
| UI Layer | `src/MainWindow.xaml`, `src/ui/*.ps1` | Compact `840×540` WPF wizard, search/filtering, keyboard shortcuts, slide-up log drawer, undo UX |

## Safety & Rollback Model

Before modifying Windows, both GUI and headless execution capture recoverable state under `%TEMP%\WinForge\backups\` (retaining the newest 10 files of each type):

1. **System Restore Point** — Created unless `-SkipRestorePoint` is specified.
2. **Registry Snapshot (`snapshot_*.json`)** — Prior registry values for every targeted tweak (restorable via **Undo Registry Only** or `-RestoreSnapshot`).
3. **Full Undo State (`undo_state_*.json`)** — Captures registry snapshot, Hosts Guard, per-adapter DNS & DoH AutoUpgrade entries, power plan, services, disabled scheduled tasks, hibernation state, Winget `settings.json` (including `__FILE_ABSENT__` tracking), confirmed removed Appx IDs, and optional component policies (restorable via **Undo All** or `-RestoreUndo`).

## Verification & Hygiene Gates

Every push and pull request runs `.github/workflows/ci.yml`:

- Compiles `dist/WinForge.cmd` on Windows PowerShell 5.1.
- Smoke-tests `dist/WinForge.cmd -Help` and `-Headless -DryRun`.
- Verifies `docs/TWEAKS.md` matches `config/tweaks.json` and `config/defaults.json` (`tools/generate_tweaks_doc.py --check`).
- Runs `tools/audit.py --strict-keys --fail-unused` (pure ASCII in `.ps1`, no missing/unused locale keys, zero dead functions, zero empty `catch` blocks, zero undefined `*-WinForge*` calls, 23-overlay parity).
- Runs `PSScriptAnalyzer` (`Error` and `Warning` severities via `tools/PSScriptAnalyzerSettings.psd1`).
- Executes `tests/WinForge.Tests.ps1` on both **Windows PowerShell 5.1** and **PowerShell 7+**.
