# Changelog

All notable changes to WinForge follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- SHA-256-pinned UAC elevation staging into an Admin-only `%ProgramData%\WinForge\runtime\` directory (`S-1-5-18` / `S-1-5-32-544`) to eliminate `%TEMP%` TOCTOU risks.
- Explicit confirmation prompt (`MsgConfirmDisableDefender`, 24 locales) before toggling Windows Defender & SmartScreen removal ON.
- `Resolve-WinForgeTweakIdAlias` backward-compatibility map for 17 legacy tweak IDs missing the letter `I`.
- Weekly scheduled Winget catalog check workflow (`.github/workflows/catalog-check.yml`), standalone `tools/audit.py`, `PSScriptAnalyzer` CI step, and build provenance attestation (`actions/attest-build-provenance`) in `release.yml`.
- Auto-generated tweak reference table in [`docs/TWEAKS.md`](docs/TWEAKS.md).
- Battery-aware guard skipping `WinForge_UltimatePerformance` on laptops in headless `GamingLowLatency` runs.
- `Test mode` (`ChkDryRunGui`) automatically locks ON and grayed out when running without elevation; defaults OFF and interactive when elevated.

### Changed
- Renamed 17 `FC_*` tweak IDs missing the letter `I` across `config/tweaks.json`, `config/presets.json`, `config/catalog_i18n.json`, and tests.
- Switched `Compile.ps1` gzip compression from `Fastest` to `Optimal` (`dist/WinForge.cmd` ~`1.8 MB`).
- Hidden console window automatically when launching interactive GUI mode (CLI flags retain full stdout/stderr).
- Removed `FC_DisableStorageSense` and `WPFTweaksDisableBGapps` from the `MinimalPrivacy` preset.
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
