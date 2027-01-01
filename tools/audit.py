#!/usr/bin/env python3
"""Static hygiene audit for WinForge (ASCII, missing/unused keys, dead functions, i18n parity, defaults conflicts)."""

import json
import pathlib
import re
import sys


def strip_ps_comments(text: str) -> str:
    """Strip PowerShell # line and <# ... #> block comments outside quoted strings/here-strings."""
    out = []
    i = 0
    n = len(text)
    in_sq = False
    in_dq = False
    in_here_sq = False
    in_here_dq = False
    while i < n:
        ch = text[i]
        if in_here_sq:
            out.append(ch)
            if ch == "'" and i + 1 < n and text[i + 1] == "@" and (i == 0 or text[i - 1] in "\r\n"):
                out.append("@")
                i += 2
                in_here_sq = False
                continue
            i += 1
            continue
        if in_here_dq:
            out.append(ch)
            if ch == '"' and i + 1 < n and text[i + 1] == "@" and (i == 0 or text[i - 1] in "\r\n"):
                out.append("@")
                i += 2
                in_here_dq = False
                continue
            i += 1
            continue
        if in_sq:
            out.append(ch)
            if ch == "'":
                if i + 1 < n and text[i + 1] == "'":
                    out.append("'")
                    i += 2
                    continue
                in_sq = False
            i += 1
            continue
        if in_dq:
            out.append(ch)
            if ch == "`" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == '"':
                in_dq = False
            i += 1
            continue
        if ch == "@" and i + 1 < n and text[i + 1] == "'" and (i + 2 >= n or text[i + 2] in "\r\n"):
            out.append("@'")
            i += 2
            in_here_sq = True
            continue
        if ch == "@" and i + 1 < n and text[i + 1] == '"' and (i + 2 >= n or text[i + 2] in "\r\n"):
            out.append('@"')
            i += 2
            in_here_dq = True
            continue
        if ch == "'":
            out.append(ch)
            in_sq = True
            i += 1
            continue
        if ch == '"':
            out.append(ch)
            in_dq = True
            i += 1
            continue
        if ch == "<" and i + 1 < n and text[i + 1] == "#":
            end = text.find("#>", i + 2)
            if end == -1:
                break
            out.append(" ")
            i = end + 2
            continue
        if ch == "#":
            while i < n and text[i] not in "\r\n":
                i += 1
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def main() -> int:
    root = pathlib.Path(__file__).resolve().parent.parent
    strict_keys = "--strict-keys" in sys.argv

    ps1_files = sorted(
        list((root / "src").rglob("*.ps1")) + [root / "tools" / "Compile.ps1"]
    )
    all_ps = ""
    all_ps_nc = ""
    high_bytes = []
    for path in ps1_files:
        raw = path.read_bytes()
        hb = [b for b in raw if b > 127]
        if hb:
            high_bytes.append((str(path.relative_to(root)), len(hb)))
        decoded = raw.decode("utf-8")
        all_ps += "\n" + decoded
        all_ps_nc += "\n" + strip_ps_comments(decoded)

    # Verify tests/WinForge.Tests.ps1 is valid UTF-8 with BOM (required by PS 5.1 for Turkish assertions)
    tests_path = root / "tests" / "WinForge.Tests.ps1"
    tests_raw = tests_path.read_bytes()
    tests_bom_ok = tests_raw.startswith(b"\xef\xbb\xbf")
    tests_utf8_ok = True
    try:
        tests_raw.decode("utf-8-sig")
    except UnicodeDecodeError:
        tests_utf8_ok = False

    xaml = (root / "src" / "MainWindow.xaml").read_text(encoding="utf-8")
    locs = json.loads((root / "config" / "locales.json").read_text(encoding="utf-8"))
    en_keys = list(locs["en-US"].keys())
    en_set = set(en_keys)

    # 1. Production-only references (excluding comments & tests/ so real dead code is never masked)
    xaml_nc = re.sub(r"<!--[\s\S]*?-->", " ", xaml)
    prod_ref = all_ps_nc + "\n" + xaml_nc
    fns = re.findall(r"(?m)^function\s+([A-Za-z0-9_-]+)", all_ps_nc)
    dead_fns_prod = [fn for fn in fns if len(re.findall(r"\b" + re.escape(fn) + r"\b", prod_ref)) < 2]

    # 1b. Undefined *-WinForge* function calls and hidden empty catch blocks (including inside strings/here-strings)
    defined_fn_set = set(fns)
    undef_wf_calls = []
    empty_catches = []
    stray_event_vars = []
    for path in ps1_files:
        txt = path.read_text(encoding="utf-8")
        rel = str(path.relative_to(root))
        for m in re.finditer(r"\bcatch\s*\{\s*\}", txt):
            ln = txt.count("\n", 0, m.start()) + 1
            empty_catches.append(f"{rel}:{ln}")
        for m in re.finditer(r"\$e\.Handled\b", strip_ps_comments(txt)):
            ln = strip_ps_comments(txt).count("\n", 0, m.start()) + 1
            stray_event_vars.append(f"{rel}:{ln}")
        for m in re.finditer(r"\b((?:Get|Set|New|Remove|Clear|Invoke|Test|Start|Stop|Resolve|Convert(?:From|To)?|Enable|Disable|Repair|Restart|Send|Sync|Save|Restore|Update|Initialize|Close|Add|Show|Find|Format|Export|Import|Select)-WinForge[A-Za-z0-9]+)\b", txt):
            cname = m.group(1)
            if cname not in defined_fn_set:
                ln = txt.count("\n", 0, m.start()) + 1
                undef_wf_calls.append(f"{rel}:{ln}:{cname}")
    undef_wf_calls = sorted(set(undef_wf_calls))

    # 2. Missing locale keys used in production code (Get-WinForgeText -Key, loc:, tip:)
    used_gwt = set(re.findall(r'Get-WinForgeText\s+-Key\s+["\']([A-Za-z0-9_]+)["\']', all_ps))
    used_loc = set(re.findall(r'Tag="(?:loc|tip):([A-Za-z0-9_]+)"', xaml))
    missing_keys = sorted((used_gwt | used_loc) - en_set)

    # 3. Unused locale keys in production (excluding Cat_* dynamic category lookups)
    unused_keys_prod = sorted(
        k for k in en_keys
        if not (re.search(r"\b" + re.escape(k) + r"\b", prod_ref) or k.startswith("Cat_"))
    )

    # 4. Unused XAML resources
    xaml_res = re.findall(r'x:Key="([^"]+)"', xaml)
    unused_res = [
        r for r in xaml_res
        if len(re.findall(r"\b" + re.escape(r) + r"\b", xaml + "\n" + all_ps)) < 2
    ]

    # 5. 24-locale key parity
    locale_drift = {}
    for loc_name, loc_dict in locs.items():
        missing = sorted(en_set - set(loc_dict.keys()))
        extra = sorted(set(loc_dict.keys()) - en_set)
        if missing or extra:
            locale_drift[loc_name] = {"missing": missing, "extra": extra}

    # 6. Per-language config/i18n/*.json parity
    apps = json.loads((root / "config" / "applications.json").read_text(encoding="utf-8"))
    tweaks = json.loads((root / "config" / "tweaks.json").read_text(encoding="utf-8"))
    app_ids = {str(a["Id"]) for a in apps}
    tweak_ids = {str(t["Id"]) for t in tweaks}
    i18n_files = sorted((root / "config" / "i18n").glob("*.json"))
    i18n_drift = {}
    for lf in i18n_files:
        payload = json.loads(lf.read_text(encoding="utf-8"))
        miss_apps = sorted(app_ids - set(payload.get("Apps", {}).keys()))
        miss_tw = sorted(tweak_ids - set(payload.get("Tweaks", {}).keys()))
        extra_apps = sorted(set(payload.get("Apps", {}).keys()) - app_ids)
        extra_tw = sorted(set(payload.get("Tweaks", {}).keys()) - tweak_ids)
        if miss_apps or miss_tw or extra_apps or extra_tw:
            i18n_drift[lf.stem] = {
                "miss_apps": miss_apps[:5], "miss_tw": miss_tw[:5],
                "extra_apps": extra_apps[:5], "extra_tw": extra_tw[:5],
            }

    # 7. Contradictory registry and Set-Service values inside config/defaults.json
    defaults = json.loads((root / "config" / "defaults.json").read_text(encoding="utf-8"))
    tw_by_id = {str(t["Id"]): t for t in tweaks}
    reg_seen = {}
    svc_seen = {}
    defaults_conflicts = []
    svc_mode_map = {"automatic": "2", "auto": "2", "manual": "3", "disabled": "4"}
    for tid in defaults.get("Tweaks", []):
        tw = tw_by_id.get(tid)
        if not tw:
            defaults_conflicts.append(f"UNKNOWN_TWEAK:{tid}")
            continue
        for r in tw.get("Registry", []) or []:
            if str(r.get("Name", "")).lower() == "settingspagevisibility":
                # Token-merged by design in src/core/Tweaks.ps1 (hide:home;aicomponents)
                continue
            rpath = str(r.get("Path", ""))
            rname = str(r.get("Name", ""))
            val = str(r.get("ApplyValue", ""))
            key = f"{rpath}\\{rname}".lower()
            if key in reg_seen and reg_seen[key][1] != val:
                defaults_conflicts.append(f"{key}: {reg_seen[key][0]}={reg_seen[key][1]} vs {tid}={val}")
            else:
                reg_seen[key] = (tid, val)
            m_svc = re.match(r"^hklm:\\system\\currentcontrolset\\services\\([^\\]+)$", rpath, re.I)
            if m_svc and rname.lower() == "start":
                sname = m_svc.group(1).lower()
                if sname in svc_seen and svc_seen[sname][1] != val:
                    defaults_conflicts.append(f"service:{sname}: {svc_seen[sname][0]}={svc_seen[sname][1]} vs {tid}={val}")
                else:
                    svc_seen[sname] = (tid, val)
        scripts = tw.get("ApplyScript") or []
        if isinstance(scripts, str):
            scripts = [scripts]
        for sc in scripts:
            for sname, smode in re.findall(r"Set-Service\s+-Name\s+['\"]?([A-Za-z0-9_.-]+)['\"]?\s+-StartupType\s+([A-Za-z]+)", str(sc), re.I):
                sk = sname.lower()
                sv = svc_mode_map.get(smode.lower(), smode.lower())
                if sk in svc_seen and svc_seen[sk][1] != sv:
                    defaults_conflicts.append(f"service:{sk}: {svc_seen[sk][0]}={svc_seen[sk][1]} vs {tid}={sv}")
                else:
                    svc_seen[sk] = (tid, sv)

    print(
        f"HighByte={high_bytes} TestsBOM={tests_bom_ok} TestsUTF8={tests_utf8_ok} "
        f"MissingKeys={missing_keys} UnusedRes={unused_res} LocaleDrift={locale_drift} "
        f"I18nCount={len(i18n_files)} I18nDrift={i18n_drift} "
        f"DefaultsConflicts={defaults_conflicts} "
        f"ProdDeadFnsCount={len(dead_fns_prod)} ProdUnusedKeysCount={len(unused_keys_prod)} "
        f"EmptyCatches={empty_catches} UndefWfCalls={undef_wf_calls} StrayEventVars={stray_event_vars}"
    )
    if strict_keys and dead_fns_prod:
        print(f"ProdDeadFns(info)={dead_fns_prod}")

    fail_unused = "--fail-unused" in sys.argv
    failed = (
        bool(high_bytes)
        or (not tests_bom_ok)
        or (not tests_utf8_ok)
        or bool(missing_keys)
        or bool(unused_res)
        or bool(locale_drift)
        or (len(i18n_files) != 23)
        or bool(i18n_drift)
        or bool(defaults_conflicts)
        or bool(empty_catches)
        or bool(undef_wf_calls)
        or bool(stray_event_vars)
        or (fail_unused and (bool(dead_fns_prod) or bool(unused_keys_prod)))
    )
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
