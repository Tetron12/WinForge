# Changelog

All notable changes to WinForge follow [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-24

### Added
- SHA-256-pinned UAC elevation staging into an Admin-only `%ProgramData%\WinForge\runtime\` directory (`S-1-5-18` / `S-1-5-32-544`) to eliminate `%TEMP%` TOCTOU risks.
- Explicit confirmation prompt (`MsgConfirmDisableDefender`, 24 locales) before toggling Windows Defender & SmartScreen removal ON.
- `Resolve-WinForgeTweakIdAlias` backward-compatibility map for 17 legacy tweak IDs missing the letter `I` (GUI import & headless `-Config`).
- Weekly scheduled Winget catalog check workflow (`.github/workflows/catalog-check.yml`), standalone `tools/audit.py --strict-keys`, `PSScriptAnalyzer` CI step, and build provenance attestation (`actions/attest-build-provenance`) in `release.yml`.
- Auto-generated tweak reference table in [`docs/TWEAKS.md`](docs/TWEAKS.md).
- Battery-aware guard skipping `WinForge_UltimatePerformance` on laptops in headless runs.
- `Test mode` (`ChkDryRunGui`) automatically locks ON and grayed out when running without elevation; defaults OFF and interactive when elevated.

### Changed
- Pruned 159 unused `locales.json` keys (`272` active keys across 24 locales, `0` drift, `audit.py --strict-keys` green).
- Added `WARN` logging to critical system-changing `catch` blocks across `Tweaks.ps1`, `Debloat.ps1`, and `ServicesManager.ps1`.
- Replaced `config/presets.json` and the `-Preset` / `-ListPresets` CLI flags with neutral `config/defaults.json` (`77` tweaks, `DebloatDefaultSafe: true`, `9` services).
- Embedded window/component icons directly inside `Compile.ps1` and removed unused screenshots and loose icon files from `assets/` (retaining only `assets/winforge_logo.png` for `README.md`).
- Updated `README.md`, `SECURITY.md`, and issue/PR templates for Windows 11 positioning, `Languages: 24`, and `dist/WinForge.cmd`.
- Renamed 17 `FC_*` tweak IDs missing the letter `I` across `config/tweaks.json`, `config/catalog_i18n.json`, and tests.
- Switched `Compile.ps1` gzip compression from `Fastest` to `Optimal` (`dist/WinForge.cmd` ~`1.7 MB`).
- Hidden console window automatically when launching interactive GUI mode (CLI flags retain full stdout/stderr).
- Kept `FC_DisableStorageSense` and `WPFTweaksDisableBGapps` optional rather than enabled by default.
- Updated `FC_SpeedUpShutdown` (`WaitToKillServiceTimeout`) from `1000 ms` to `2500 ms` and kept local Paint `Remove Background` enabled in `FC_DisablePaintAIFeatures`.
- Moved footer progress bar to a full-width top hairline edge, redesigned the Review confirmation hero & matte-graphite admin elevation banner, and removed the intro sentence from copied review output.
- Pinned GitHub Actions in `ci.yml`, `release.yml`, and `catalog-check.yml` to immutable commit SHAs.

### Fixed
- Fixed `Test-WinForgeSystemHealthNeeded` false positive on healthy Windows 11 (`"No component store corruption detected."` matched `'component store corruption'`), now locale-independent via `dism /English`.
- Skipped 317 MB `AppInstaller` / `Winget` bootstrap download inside `Invoke-WinForgeSmartMaintenance` when zero apps or GPU tools are queued (`-SkipWinget`).
- Made `Set-MpPreference` failure in `WPFTweaksTelemetry` non-fatal (logs warning and continues on Tamper Protection / `0x80004005`).
- Prevented `Set-WinForgeServiceStartMode -SkipIfDisabled` and `Get-WinForgeQueuedServiceModes` from re-enabling already-disabled services (e.g., `WerSvc`).
- Sorted `Microsoft.DesktopAppInstaller` packages by version descending before re-registering in `Repair-WinForgeWinget`.
- Fixed duplicate `Space` key toggle on `LstApps`, disabled toggle knob position, stray `MinHeight="380"` scrollbars, and GPU-composited bottom-sheet log drawer animation.
