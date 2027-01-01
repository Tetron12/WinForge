# Changelog

All notable changes to WinForge follow [Semantic Versioning](https://semver.org/).

## [1.0.5] - 2027-01-01

### Added
- Added `Save-WinForgeDownload` streaming downloader in `src/core/Core.ps1` using built-in `curl.exe` (`--retry 2 --connect-timeout 15 --speed-time 30 --speed-limit 10240`) with strict 0-byte rejection and `Invoke-WebRequest` fallback, wired into `Repair-WinForgeWinget`.
- Added `StrayEventVars` check to `tools/audit.py` flagging stray `$e.Handled` references outside comments.
- Added comprehensive regression & edge-case test waves **Wave 73–80** in `tests/WinForge.Tests.ps1` (`145` assertions passing on both Windows PowerShell 5.1 and PowerShell 7+): ephemeral HTTP `HttpListener` download tests, AST-extracted elevation bootstrap SHA-256 tamper tests, full 121-tweak AST/schema verification, real `HKCU` registry type & 7-entry snapshot matrices, 3-token `SettingsPageVisibility` merge/revert, concurrent 4-thread mutex test, UI log caps (300 rows / 256 KB), 163 Appx schema audit, full HTML report XSS escaping, and 13-function `Set-StrictMode -Version Latest` sweep.

### Changed
- Accelerated `tools/Compile.ps1` (~7x faster internal / ~6.5x faster wall time): replaced pure-PowerShell JSON minifier loop with RFC 8259 .NET `[regex]`, prepended the `WinForge.cmd` header before payload assembly (eliminating the 1.2 MB `StringBuilder.Insert(0)` shift), switched to `[IO.Directory]::GetFiles` / in-memory `SHA256` / direct assets JSON serialization, and added a deterministic content-addressed `%TEMP%\WinForge\build_cache` with metadata index (`index.tsv`).
- Accelerated `tests/WinForge.Tests.ps1` (~2x faster wall time even with 6 new test waves): added in-memory gzip decompression caching inside the pooled dist runspace, shared parsed `[xml]` XAML window loader, Latin-1 regex ASCII check, runspace execution in place of redundant child processes, and a 4-thread live OS/CLI prefetch pool overlapping CIM/Defender/Winget/DNS/CMD calls with CPU tests.
- Hardened `src/core/ServicesManager.ps1` WQL filter escaping (backslashes escaped before single quotes) and `src/core/Tweaks.ps1` `$baseKey.Dispose()` on `(Default)` snapshot cleanup.
- Updated `src/core/Apps.ps1` `Test-WinForgeWingetPackageInstalled` to always check Uninstall registry `PSChildName` before falling back to `winget.exe`.

### Fixed
- Fixed stray `$e.Handled = $true` event variable bugs in `src/ui/UI.Apps.ps1` and `src/ui/UI.ps1` (→ `$evtArgs.Handled = $true`), added `$evtArgs.OriginalSource` fallback in `PreviewKeyDown`, and reused `CopyAiResetTimer` on repeated copy clicks.
- Fixed PS 5.1 `ParameterBindingArgumentTransformationException` in `src/core/Debloat.ps1` by removing `= $null` defaults on `[ref]` parameters in `Remove-WinForgeAppxPackages`.
- Fixed IPv4/IPv6 DNS Undo leak and PS 5.1 `{}` empty-array serialization bug in `src/core/Cleanup.ps1` (separate IPv4/IPv6 restore with `netsh ... source=dhcp` fallback and `$_ -is [string]` guard), plus tracked failures in `PreviousDohServers`, `PreviousEnabledTasks`, `PreviousWingetDownloader`, and `PreviousHibernation`, refreshed Explorer after optional policy reverts, and removed empty `"network": {}` when restoring `PreviousWingetDownloader = "__UNSET__"`.
- Fixed `src/start.ps1` elevation bootstrap to fail closed when `ExpectedHash` is missing/empty.
- Fixed `src/core/Core.ps1` mutex scope (`Local\WinForgeLogMutex`), `Export-WinForgeHtmlReport` fallback rendering HTML-escaped `DetailedReport`, and single-element array unrolling in `Import-WinForgeConfig` (`@($rawRt)` / `@($rawCust)`).
- Fixed `src/core/Tweaks.ps1` `Set-StrictMode` null dereference in `Invoke-WinForgePhysicalAdaptersDns` for unknown DNS providers.
- Fixed `src/ui/UI.Apps.ps1` `"Browsers"` search keywords so `"zen"` matches only Zen Browser and `"edge"` matches 0 browsers (`"tarayici"` still matches all 6).
- Fixed duplicate `Set-WinForgePowerPlan -PlanGuidOrAlias ULTIMATE` execution on desktop Express defaults and added `-ExpectedName` lookup for GPU tools before `Test-WinForgeWingetPackageInstalled` in `src/ui/UI.Wizard.ps1` and `src/main.ps1`.
- Fixed `WPFTweaksWindowsAI` `UndoScript` in `config/tweaks.json` to also clear `MicrosoftWindows.Client.CoreAI*` `EndOfLife` entries and re-enable `Recall` when disabled.

## [1.0.4] - 2026-12-29

### Added
- Added headless `-RestoreUndo` support with full `New-WinForgeUndoState` / `Update-WinForgeUndoState` parity across `src/start.ps1` and `src/main.ps1`.
- Added string-aware `ConvertFrom-WinForgeJsonc` helper in `src/core/Apps.ps1` for Winget `settings.json` JSONC comments, plus `__FILE_ABSENT__` tracking so undo cleans up files created by WinForge without touching user-added settings.
- Added `Get-WinForgeLatestUndoState` and `Update-WinForgeUndoState` in `src/core/Cleanup.ps1` so undo records confirmed removed Appx IDs and actually succeeded optional components.
- Added SHA-256 pinning and Admin-only staging (`WINFORGE_ELEVATE_STATE_FILE`) for `elevate_state.json`, plus `ReparsePoint` (symlink/junction) checks on `%ProgramData%\WinForge` staging directories.
- Added string-aware PowerShell/XAML comment stripping in `tools/audit.py`, SHA-256 output in `tools/Compile.ps1`, and Wave 71 & Wave 72 regression tests (`137` assertions on PS 5.1 and PS 7+).

### Changed
- `Invoke-WinForgeSmartMaintenance` now runs `winget source update` when Winget is healthy but stale (>12h), falling back to `winget source reset --force` only when Winget is broken or update fails.
- `Invoke-WinForgeMaintenanceTask -TaskKind NetworkFlush` now logs a reboot-recommended note after `netsh winsock reset`.
- `tools/Compile.ps1` skips loading `app_icons`, `catalog_i18n_*`, and visual assets in all non-GUI CLI modes (not only `-Headless`) and uses consistent `GZipStream(..., $true)` disposal.
- `GpuAdvisor.ps1` releases Windows Update COM objects in `finally` and adds `--source winget`, `$LASTEXITCODE`, and UTF-8 encoding handling to `Get-WinForgeWingetPackageLatestVersion`.
- `Localization.ps1` replaces `HashSet[int]` / `RuntimeHelpers.GetHashCode` with `ConditionalWeakTable[object, object]` for collision-free WPF reference tracking.
- `StartupManager.ps1` separates Startup Folder and Scheduled Task enumeration error logs.
- `UI.ps1` keeps undo buttons visible when a rollback reports partial failures (`Failed > 0`) and logs rejected drag-and-drop JSON files.
- `docs/TWEAKS.md` header references `-RestoreUndo`.

### Fixed
- Fixed `Write-WinForgeLog` queueing bug in `src/core/Core.ps1` so UI-thread logs are no longer duplicated and background runspace logs now reach the UI log drawer.
- Fixed retry mode (`RetryAppIds`) in `src/ui/UI.Wizard.ps1` overwriting `LastSetupUndoStatePath` / `LastSetupSnapshotPath` with an empty undo state.
- Fixed `GpuIds` install loops in `src/ui/UI.Wizard.ps1` and `src/main.ps1` to verify installations with `Test-WinForgeWingetPackageInstalled`.
- Fixed `Repair-WinForgeWinget` to enforce Microsoft Authenticode signature verification on extracted `deps.zip` `.appx`/`.msix` dependencies.
- Fixed `Invoke-WinForgeDisableDefender` to return `$false` and log a warning when Tamper Protection blocks `Set-MpPreference`.
- Fixed `Restore-WinForgeUndoState` DoH `AllowFallbackToUdp` comparison, DNS IPv4/`netsh` restore fallback, and PS 5.1 single-item array unrolling / empty property count bugs for `settings.json`.
- Fixed `Import-WinForgeConfig` to reject unrelated JSON files without wiping current selections.
- Fixed `Resolve-WinForgeAutoWinget` to check `$LASTEXITCODE` before marking `WingetSourceUpdated = $true`.

## [1.0.3] - 2026-12-28

### Added
- Implemented `Test-WinForgeHibernationEnabled` in **[src/core/Tweaks.ps1](src/core/Tweaks.ps1)** so `New-WinForgeUndoState` genuinely captures and restores Windows hibernation state.
- Added `Test-WinForgeDownloadedPackage` in **[src/core/Core.ps1](src/core/Core.ps1)** to validate optional GitHub API `sha256:` digests and require a valid Microsoft Authenticode signature on downloaded Winget `.msixbundle` packages during `Repair-WinForgeWinget`.
- Added `Clear-WinForgeOldBackups` retention helper in **[src/core/Cleanup.ps1](src/core/Cleanup.ps1)** keeping the newest 10 `snapshot_*.json` and `undo_state_*.json` files.
- Added `-ExcludePatterns` support to `Disable-WinForgeScheduledTaskByPattern` and expanded `New-WinForgeUndoState` / `Restore-WinForgeUndoState` to also save and restore disabled scheduled tasks (`PreviousEnabledTasks`), DoH AutoUpgrade entries (`PreviousDohServers`), and Winget `network.downloader` settings (`PreviousWingetDownloader`).
- Added string-aware UTF-8 JSON minifier (`Remove-WinForgeJsonWhitespace`) in **[tools/Compile.ps1](tools/Compile.ps1)** (shrinking `dist/WinForge.cmd` to `1,178.4 KB` without PS 5.1 `\uXXXX` expansion).
- Added CI smoke test step (`.\dist\WinForge.cmd -Help` and `.\dist\WinForge.cmd -Headless -DryRun`) in `.github/workflows/ci.yml`, dynamic GPU Winget ID extraction in `.github/workflows/catalog-check.yml`, and VirusTotal lookup link output in `.github/workflows/release.yml`.
- Upgraded `tools/audit.py` to detect empty `catch { }` blocks inside strings/here-strings and undefined `*-WinForge*` function calls.
- Added `AutomationProperties.Name` to the 4 optional-component toggle switches and browser card checkbox in `src/MainWindow.xaml` (`6` → `11`).
- Added `Wave 69` and `Wave 70` regression tests in `tests/WinForge.Tests.ps1` (`135` assertions passing on PS 5.1 and PS 7+).

### Changed
- Preserved `Microsoft\EdgeUpdate`, `edgeupdate`/`edgeupdatem` services, and `*MicrosoftEdgeUpdate*` scheduled tasks during Edge leftover cleanup so **WebView2 Runtime** continues receiving security updates.
- Guarded `Remove-WinForgeBrokenShortcuts` with `DriveType::Fixed` and `IsReady` checks so shortcuts pointing to disconnected USB, external, or network drives are never removed.
- Restored `SystemRestorePointCreationFrequency` to its previous state (or removed it if unset) in `finally` inside `New-WinForgeRestorePoint`.
- Updated `Remove-WinForgeAppxPackages` with optional `[ref]$RemovedPackageIds` and `[ref]$FailedPackageIds` (keeping `[int]` return compatibility) and passed only confirmed removed Appx IDs to `Invoke-WinForgeDeepLeftoverCleanup`.
- Moved OneDrive and Edge leftover cleanup to execute only after uninstaller exit-code / presence verification succeeds.
- Logged `Enable-WinForgeFastWingetNetwork` changes to Winget `settings.json`, removed the obsolete `clink` branch inside `Invoke-WinForgePostAppConfig`, logged an `XboxGipSvc` wireless controller note in `Invoke-WinForgeXboxUninstall`, and updated `README.md` bundle size (`~1.7 MB` → `~1.15 MB`).

### Fixed
- Fixed nonexistent `Get-WinForgeGpuInfo` call in `src/main.ps1` → `Get-WinForgeGpuDiagnostics` (restoring headless `GpuPrimaryTool` support).
- Fixed `$reg.Name` / `$reg.Path` typo in `New-WinForgeTweakSnapshot` warning log → `$r.Name` / `$r.Path`.
- Fixed stale `-WorkDir $workDir` argument passed to `Resolve-WinForgeElevationScript` in `src/ui/UI.Chrome.ps1` and removed the unpinned elevation fallback.
- Eliminated the last 2 empty `catch { }` blocks hidden inside string literals (`src/start.ps1` and `src/core/Debloat.ps1`).
- Added `Microsoft.GamingServices` to `Test-WinForgeXboxPresent` to match `Invoke-WinForgeXboxUninstall`.

## [1.0.2] - 2026-12-25

### Added
- Unified **[src/core/Cleanup.ps1](src/core/Cleanup.ps1)** module consolidating all cache, temp, shortcut, leftover, and undo-state logic in one place (`Debloat.ps1` now contains zero cleanup functions).
- Deep automatic leftover cleanup (`Invoke-WinForgeDeepLeftoverCleanup`) for removed Appx packages (`%LOCALAPPDATA%\Packages\<PackageId>_*`), OneDrive, Microsoft Edge, Windows Defender & SmartScreen, Xbox & Game Bar, stale `winforge_runtime*.ps1` files, and broken `.lnk` shortcuts (`User CrashDumps` and `WinGet Download Cache` added to cache cleanup targets).
- Full pre-apply undo state snapshot (`New-WinForgeUndoState` / `Restore-WinForgeUndoState`) covering Registry snapshot, Hosts Guard, per-adapter DNS, Power Plan, Services, Hibernation, and optional component policies.
- Dedicated **`BorderReviewCleanupSummary`** panel and **two compact hero-style undo buttons** (`BtnReviewUndoAll` / `BtnReviewRollback`, matching `PrimaryBtn`) in the completion banner across all 24 languages (`194` active keys).
- Added 3 safe, zero-animation-impact Explorer cleanup tweaks to `config/defaults.json` (`76` → `79`): `FC_HideGalleryfromNavigationPane`, `FC_RemoveGiveAccessTofromContextMenu`, `FC_RemoveIncludeinLibraryfromContextMenu`.
- Added `Wave 67` and `Wave 68` regression tests covering protected path guards, deep leftover cleanup, undo state roundtrip, unified `Cleanup.ps1` consolidation, and broken shortcut cleanup.

### Changed
- Eliminated all **94 empty `catch` blocks** across `src/` (logging real errors via `Write-WinForgeLog -Level "WARN"`, adding `Write-Verbose` in `src/start.ps1`, and documenting intentional benign ignores with `<# reason #> $null = $_`), and enforced `PSAvoidUsingEmptyCatchBlock` in `tools/PSScriptAnalyzerSettings.psd1`.
- Switched `tools/Compile.ps1` output from `Write-Host` to `Write-Output`.
- Hardened `Invoke-WinForgeOneDriveUninstall`, `Invoke-WinForgeEdgeUninstall`, `Invoke-WinForgeDisableDefender`, and `Invoke-WinForgeXboxUninstall` to perform full component teardown while strictly preserving `%USERPROFILE%\OneDrive` personal files and `EdgeWebView` / `WebView2`.

## [1.0.1] - 2026-12-25

### Changed
- Trimmed `config/applications.json`, `config/app_icons.json`, and all 23 `config/i18n/*.json` overlays to the **6 GUI browsers** (`brave`, `chrome`, `firefox`, `opera`, `tor`, `ZenBrowser`), shrinking `dist/WinForge.cmd` from `1,710.2 KB` down to `1,110.3 KB` (~35% smaller).
- Inlined the `edge` component icon directly into `tools/Compile.ps1` (`EdgePng`) for `ImgExpressEdge` to maintain exact 6-to-6 parity between applications, icons, and i18n overlays.
- Pruned **85 unused keys** from `config/locales.json` across all 24 languages (`274` → `189` entries, `188` excluding `_meta`), including unused `Cat_*` category keys (keeping `Cat_Utilities` for custom Winget entries).
- Removed unused `DescKey` field from all 14 entries in `config/services.json`.
- Enabled `--fail-unused` in `.github/workflows/ci.yml` (`python tools/audit.py --strict-keys --fail-unused`) to prevent dead functions or unused locale keys from regressing.
- Added `tools/PSScriptAnalyzerSettings.psd1` and upgraded the CI `PSScriptAnalyzer` check to enforce `-Severity Error,Warning`.
- Upgraded pinned GitHub Actions SHAs across `ci.yml`, `release.yml`, and `catalog-check.yml` to Node 24-native releases (`actions/checkout@v7.0.1`, `actions/attest-build-provenance@v4.2.2`, `softprops/action-gh-release@v3.1.1`).
- Added VirusTotal / SHA-256 verification transparency note to `README.md`.

### Fixed
- Resolved all real `PSScriptAnalyzer` warnings: renamed `$args` shadowing in `src/core/Apps.ps1` and `src/ui/UI.Chrome.ps1`, dropped unused `$dismOut` in `src/core/ServicesManager.ps1`, removed unused `$WorkDir` / `$wingetId` parameters in `src/start.ps1` and `src/ui/UI.Wizard.ps1`, and cleaned up WPF handler `$sender`/`$e` warnings in `src/ui/UI.Apps.ps1` and `src/ui/UI.ps1`.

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
- Embedded window/component icons directly inside `Compile.ps1`, removed the `assets/` folder, and moved `winforge_logo.png` to the repository root (for `README.md` and compilation).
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

[Unreleased]: https://github.com/Tetron12/WinForge/compare/v1.0.5...HEAD
[1.0.5]: https://github.com/Tetron12/WinForge/compare/v1.0.4...v1.0.5
[1.0.4]: https://github.com/Tetron12/WinForge/compare/v1.0.3...v1.0.4
[1.0.3]: https://github.com/Tetron12/WinForge/compare/v1.0.2...v1.0.3
[1.0.2]: https://github.com/Tetron12/WinForge/compare/v1.0.1...v1.0.2
[1.0.1]: https://github.com/Tetron12/WinForge/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/Tetron12/WinForge/releases/tag/v1.0.0
