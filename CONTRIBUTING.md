# Contributing to WinForge

Thank you for helping improve WinForge.

## Source Layout & Conventions

- Keep all modular `.ps1` files under `functions/`, `scripts/`, `tests/`, and `Compile.ps1` **pure ASCII** (avoid raw non-ASCII literals in PowerShell code; use `[char]0x...` or `config/locales.json` instead so Windows PowerShell 5.1 parses files identically on every system code page).
- Keep all **50 locales** synchronized in [`config/locales.json`](config/locales.json) whenever adding or renaming a UI translation key.
- Treat [`dist/WinForge.ps1`](dist/WinForge.ps1) as a build artifact generated strictly by [`Compile.ps1`](Compile.ps1) — do not hand-edit `dist/WinForge.ps1`.
- Prefer reversible registry tweaks (`UndoScript` / `DefaultValue`) and verified upstream Winget package identifiers.

## Required Verification Before Opening a Pull Request

Run these commands from the repository root and confirm zero failures:

```powershell
# 1. Rebuild the standalone script
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Compile.ps1

# 2. Run the full verification suite on Windows PowerShell 5.1 and PowerShell 7+
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\WinForge.Tests.ps1
```
