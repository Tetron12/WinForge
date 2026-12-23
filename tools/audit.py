import glob
import json
import re
import sys

ps1_files = sorted(glob.glob("functions/*.ps1") + glob.glob("scripts/*.ps1") + ["Compile.ps1"])
all_ps = ""
high_bytes = []

for path in ps1_files:
    raw = open(path, "rb").read()
    hb = [b for b in raw if b > 127]
    if hb:
        high_bytes.append((path, len(hb)))
    all_ps += "\n" + raw.decode("utf-8")

xaml = open("xaml/MainWindow.xaml", encoding="utf-8").read()
locs = json.load(open("config/locales.json", encoding="utf-8"))
tests = open("tests/WinForge.Tests.ps1", encoding="utf-8").read()

ref = all_ps + "\n" + tests + "\n" + xaml
fns = re.findall(r"(?m)^function\s+([A-Za-z0-9_-]+)", all_ps)
dead_fns = [fn for fn in fns if len(re.findall(r"\b" + re.escape(fn) + r"\b", ref)) < 2]

en_keys = list(locs["en-US"].keys())
# Keys intentionally retained for backward compat / dynamic lookup
ignored_keys = {"ReportAiPromptIntro"}
unused_keys = [
    k for k in en_keys
    if k not in ignored_keys
    and not (re.search(r"\b" + re.escape(k) + r"\b", ref) or k.startswith("Cat"))
]

xaml_res = re.findall(r'x:Key="([^"]+)"', xaml)
unused_res = [
    r for r in xaml_res
    if len(re.findall(r"\b" + re.escape(r) + r"\b", xaml + "\n" + all_ps)) < 2
]

# Verify 24-locale key parity
en_set = set(en_keys)
locale_drift = {}
for loc_name, loc_dict in locs.items():
    missing = sorted(en_set - set(loc_dict.keys()))
    extra = sorted(set(loc_dict.keys()) - en_set)
    if missing or extra:
        locale_drift[loc_name] = {"missing": missing, "extra": extra}

strict_keys = "--strict-keys" in sys.argv
print(
    f"HighByte={high_bytes} DeadFns={dead_fns} UnusedRes={unused_res} "
    f"LocaleDrift={locale_drift} UnusedKeysCount={len(unused_keys)}"
)
if strict_keys and unused_keys:
    print(f"UnusedKeys={unused_keys}")
if high_bytes or dead_fns or unused_res or locale_drift or (strict_keys and unused_keys):
    sys.exit(1)
