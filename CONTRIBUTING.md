# Contributing to WinForge

Thank you for your interest in improving WinForge! Contributions are welcome—whether you are fixing a bug, proposing a safe Windows 11 tweak, refining a translation, or tightening tests and documentation.

## Repository Layout

| Path | Purpose |
| --- | --- |
| `src/start.ps1` | CLI bootstrap, parameter parsing, and SHA-256-pinned UAC elevation staging |
| `src/main.ps1` | Entrypoint coordinating the STA WPF runspace and unified headless/GUI execution |
| `src/core/` | Core engine, localization, apps, debloat, cleanup/undo, tweaks, services, startup, GPU advisor, automation |
| `src/ui/` & `src/MainWindow.xaml` | Matte-graphite WPF interface, chrome, scanners, and 3-step guided wizard |
| `config/` | JSON catalogs (`applications.json`, `tweaks.json`, `appx_debloat.json`, `services.json`, `dns.json`, `gpu_drivers.json`, `defaults.json`, `locales.json`, `app_icons.json`) |
| `config/i18n/` | 23 per-language catalog overlay files (lazy-loaded for the active locale) |
| `docs/` | Auto-generated tweaks reference (`TWEAKS.md`) and architecture overview (`ARCHITECTURE.md`) |
| `tools/` | Compiler (`Compile.ps1`), static hygiene audit (`audit.py`), doc generator (`generate_tweaks_doc.py`), and `PSScriptAnalyzerSettings.psd1` |
| `tests/` | Automated test suite (`WinForge.Tests.ps1`) verified on both PowerShell 5.1 and 7+ |

> **Note:** `dist/WinForge.cmd` is gitignored and published via GitHub Releases. Never commit files under `dist/`.

## Development Prerequisites

- Windows 11 (or Windows 10 for non-Win11-specific checks)
- **Windows PowerShell 5.1** (built in) and **PowerShell 7+** (`pwsh`)
- **Python 3.10+** (for `tools/audit.py` and `tools/generate_tweaks_doc.py`)
- Optional: `PSScriptAnalyzer` module (`Install-Module -Name PSScriptAnalyzer -Scope CurrentUser`)

## Coding Standards

1. **Pure ASCII in PowerShell files:** Keep all `.ps1` files under `src/` pure ASCII (no raw non-ASCII characters). User-facing localized text belongs in `config/locales.json` or `config/i18n/*.json`.
2. **No empty `catch` blocks:** `tools/PSScriptAnalyzerSettings.psd1` enforces `PSAvoidUsingEmptyCatchBlock`. Log real failures with `Write-WinForgeLog -Level "WARN"`, use `Write-Verbose` in `src/start.ps1`, or annotate intentional benign ignores with `<# reason #> $null = $_`.
3. **Safety & reversibility first:** Every new tweak in `config/tweaks.json` should provide `DefaultValue` entries for registry modifications (or an explicit `UndoScript`/`RevertScript`) so rollback stays complete.
4. **Preserve user data & critical runtimes:** Never remove `%USERPROFILE%\OneDrive` user files, `WebView2` / `EdgeUpdate`, or shortcuts pointing to disconnected removable/network drives.
5. **Localization parity:** If you add, remove, or rename a UI string key in `config/locales.json`, update **all 24 locales** so `audit.py --strict-keys --fail-unused` stays clean.
6. **Generated docs:** Whenever `config/tweaks.json` or `config/defaults.json` changes, regenerate `docs/TWEAKS.md`:
   ```powershell
   python tools/generate_tweaks_doc.py
   ```

## Local Verification Checklist

Run the same checks enforced by [CI](.github/workflows/ci.yml) before opening a pull request:

```powershell
# 1. Build standalone WinForge.cmd
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\Compile.ps1

# 2. Smoke test compiled output
.\dist\WinForge.cmd -Help
.\dist\WinForge.cmd -Headless -DryRun

# 3. Verify generated tweak reference & static hygiene
python tools/generate_tweaks_doc.py --check
python tools/audit.py --strict-keys --fail-unused

# 4. Run PSScriptAnalyzer (errors and warnings)
pwsh -NoProfile -Command '
  $findings = @()
  foreach ($p in @("src", "tools\Compile.ps1")) {
    $findings += @(Invoke-ScriptAnalyzer -Path $p -Recurse -Settings tools\PSScriptAnalyzerSettings.psd1)
  }
  if ($findings) { $findings | Format-Table -AutoSize; exit 1 }
'

# 5. Run the test suite on both PowerShell 5.1 and PowerShell 7+
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
```

## Pull Request Workflow

1. Fork the repository and create a descriptive branch from `main` (for example, `fix/dns-restore`, `feat/tweak-example`, or `docs/readme-update`).
2. Keep changes focused and small; include regression assertions in `tests/WinForge.Tests.ps1` for bug fixes or new behavior.
3. Use clear [Conventional Commit](https://www.conventionalcommits.org/) style messages (`feat:`, `fix:`, `docs:`, `refactor:`, `chore:`, `test:`).
4. Complete the checklist in the pull request template and wait for CI to pass.

## Reporting Bugs, Ideas & Security Issues

- **Bugs & feature requests:** Use the [GitHub Issue Templates](https://github.com/Tetron12/WinForge/issues/new/choose).
- **Questions & ideas:** Start a thread in [GitHub Discussions](https://github.com/Tetron12/WinForge/discussions).
- **Security vulnerabilities:** Follow [`SECURITY.md`](SECURITY.md) and report privately via the repository's **Security -> Advisories** tab.

Thank you for helping keep WinForge fast, safe, and transparent!
