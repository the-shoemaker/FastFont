#!/usr/bin/env python3
"""Checks that every text in the app has a German translation.

  scripts/strings.py <folder with .stringsdata files>

The compiler writes that folder, see scripts/check.sh. The texts of Parts bring their own German.
"""
import glob, json, os, plistlib, re, sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources")
parts = {"DevTools"} | {os.path.basename(f)[:-6] for f in glob.glob(os.path.join(root, "..", "Sources", "FastFontApp", "Parts", "*.swift"))}
used = {}
for file in glob.glob(sys.argv[1] + "/**/*.stringsdata", recursive=True):
    name = os.path.basename(file).split(".")[0]
    if name in parts: continue
    for entry in json.load(open(file))["tables"].get("Localizable", []): used.setdefault(entry["key"], name)

def read(language):
    text = open(f"{root}/{language}.lproj/Localizable.strings", encoding="utf-8").read()
    un = lambda s: s.replace('\\"', '"').replace("\\n", "\n").replace("\\\\", "\\")
    plain = {un(a): un(b) for a, b in re.findall(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";', text, re.M)}
    plural = plistlib.load(open(f"{root}/{language}.lproj/Localizable.stringsdict", "rb"))
    return plain, plural

de, de_plural = read("de"); en, en_plural = read("en")
bad = 0
for key, name in sorted(used.items(), key=lambda x: x[1]):
    if key in ("", "%@"): continue
    if key not in de and key not in de_plural: print(f"no German: {name}: {key}"); bad += 1
for key in list(de) + list(de_plural):
    if key not in used: print(f"not used any more: {key}"); bad += 1
if set(de_plural) != set(en_plural): print("plurals differ:", set(de_plural) ^ set(en_plural)); bad += 1
spec = lambda s: sorted(re.sub(r"\d\$", "", x) for x in re.findall(r"%(?:\d\$)?(?:lld|@)", s))
for key, value in de.items():
    if spec(key) != spec(value): print(f"other values: {key}"); bad += 1
for value in list(de.values()) + list(en.values()) + list(used):
    if "—" in value or "–" in value: print(f"dash: {value}"); bad += 1
    if "ß" in value: print(f"ß: {value}"); bad += 1
print(f"{len(used)} texts, {bad} problems")
sys.exit(bad > 0)
