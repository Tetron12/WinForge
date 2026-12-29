## Summary

<!-- Describe what changed and why. Link related issues if applicable (e.g. Fixes #123). -->

## Type of Change

- [ ] Bug fix (`fix`)
- [ ] Feature or enhancement (`feat`)
- [ ] Tweaks / catalog / i18n update
- [ ] Refactor / cleanup (`refactor`)
- [ ] Documentation / CI / tooling (`docs` / `ci` / `chore`)

## Checklist

- [ ] Modular `.ps1` files remain pure ASCII (no raw non-ASCII literals)
- [ ] No empty `catch` blocks added (`PSAvoidUsingEmptyCatchBlock`)
- [ ] All 24 locales in `config/locales.json` updated (if any UI keys changed)
- [ ] `tools/Compile.ps1` builds `dist/WinForge.cmd` cleanly (do not commit `dist/`)
- [ ] `python tools/audit.py --strict-keys --fail-unused` and `python tools/generate_tweaks_doc.py --check` pass
- [ ] `tests/WinForge.Tests.ps1` passed on both PowerShell 5.1 and PowerShell 7+
- [ ] `docs/TWEAKS.md` and `CHANGELOG.md` updated (if applicable)
