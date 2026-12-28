#!/usr/bin/env python3
"""Generate docs/TWEAKS.md deterministically from config/tweaks.json and config/defaults.json."""

import json
import pathlib
import sys


def main() -> int:
    root = pathlib.Path(__file__).resolve().parent.parent
    tweaks_path = root / "config" / "tweaks.json"
    defaults_path = root / "config" / "defaults.json"
    out_path = root / "docs" / "TWEAKS.md"

    tweaks = json.loads(tweaks_path.read_text(encoding="utf-8"))
    default_ids = set()
    if defaults_path.exists():
        defaults = json.loads(defaults_path.read_text(encoding="utf-8"))
        default_ids = set(defaults.get("Tweaks", []))

    rows = sorted(
        tweaks,
        key=lambda t: (str(t.get("Category", "")).lower(), str(t.get("Id", "")).lower()),
    )

    lines = [
        "# WinForge Tweaks Reference",
        "",
        f"Auto-generated from `config/tweaks.json` ({len(rows)} tweaks) via `python tools/generate_tweaks_doc.py`. Every registry change is backed up to `%TEMP%\\WinForge\\backups\\` before applying and can be rolled back with `-RestoreSnapshot`, `-RestoreUndo`, or `-Revert`.",
        "",
        "| ID | Category | Title | Default | Reversible | Description |",
        "| --- | --- | --- | :---: | :---: | --- |",
    ]
    for tw in rows:
        tw_id = str(tw.get("Id", "")).strip()
        cat = str(tw.get("Category", "")).replace("|", "\\|").strip()
        title = str(tw.get("Title", "")).replace("|", "\\|").strip()
        desc = " ".join(str(tw.get("Description", "")).split()).replace("|", "\\|")
        is_def = "Yes" if tw_id in default_ids else "No"
        # Tweaks with Registry DefaultValues or explicit UndoScript/RevertScript are reversible
        reg_entries = tw.get("Registry") or []
        has_reg = bool(reg_entries) and all("DefaultValue" in r and str(r.get("DefaultValue", "")) != "" for r in reg_entries)
        undo_raw = tw.get("UndoScript") or tw.get("RevertScript")
        has_undo = (isinstance(undo_raw, str) and bool(undo_raw.strip())) or (isinstance(undo_raw, list) and any(str(x).strip() for x in undo_raw))
        reversible = "Yes" if (has_reg or has_undo) else "No"
        lines.append(f"| `{tw_id}` | {cat} | {title} | {is_def} | {reversible} | {desc} |")

    content = "\n".join(lines) + "\n"
    if "--check" in sys.argv:
        existing = out_path.read_text(encoding="utf-8") if out_path.exists() else ""
        if existing != content:
            print("docs/TWEAKS.md is out of date. Run: python tools/generate_tweaks_doc.py")
            return 1
        print(f"docs/TWEAKS.md is up to date ({len(rows)} tweaks).")
        return 0

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(content, encoding="utf-8")
    print(f"Generated docs/TWEAKS.md ({len(rows)} tweaks).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
