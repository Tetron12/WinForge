## Summary

<!-- Describe what changed and why. -->

## Checklist

- [ ] Modular `.ps1` files remain pure ASCII (no raw non-ASCII literals)
- [ ] All 24 locales in `config/locales.json` updated (if any UI keys changed)
- [ ] `tools/Compile.ps1` builds `dist/WinForge.cmd` cleanly (do not commit `dist/`)
- [ ] `python tools/audit.py --strict-keys` and `python tools/generate_tweaks_doc.py --check` pass
- [ ] `tests/WinForge.Tests.ps1` passed on both PowerShell 5.1 and PowerShell 7+
