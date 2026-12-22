#!/usr/bin/env python3
"""Checks that every string in the sources has a Simplified Chinese translation.

    scripts/strings.py                 report missing and unused strings
    scripts/strings.py --add FILE      merge {"module": {"English": "中文"}} into the catalogs

For English plurals use {"en": {"one": "…", "other": "…"}, "zh-Hans": "…"} instead of "中文".

Strings are looked up with `tr("…")`, or with `LocalizedStringResource("…")` where the
system does it. The English text is the key.
"""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MODULES = {p.name: p for p in (ROOT / "Packages/FooKit/Sources").iterdir() if (p / "Resources").is_dir()}
MODULES["App"] = ROOT / "App"

CALL = re.compile(r'\b(?:tr|LocalizedStringResource)\(\s*"')
PLACEHOLDER = re.compile(r"%(?:\d+\$)?(?:@|lld|lf|\.\d+f)")


def catalog_path(module):
    return MODULES[module] / "Resources" / "Localizable.xcstrings"


def load(module):
    path = catalog_path(module)
    if path.exists():
        return json.loads(path.read_text())
    return {"sourceLanguage": "en", "strings": {}, "version": "1.0"}


def save(module, catalog):
    catalog["strings"] = dict(sorted(catalog["strings"].items()))
    text = json.dumps(catalog, ensure_ascii=False, indent=2, separators=(",", " : "))
    catalog_path(module).write_text(text + "\n")


def normalize(key):
    return PLACEHOLDER.sub("%", key)


def source_key(text, i):
    """Reads the Swift literal that starts at `i` as a key with bare placeholders."""
    out = []
    while text[i] != '"':
        if text.startswith("\\(", i):
            i = skip_interpolation(text, i + 2)
            out.append("%")
        elif text[i] == "\\":
            out.append({"n": "\n", "t": "\t"}.get(text[i + 1], text[i + 1]))
            i += 2
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


def skip_interpolation(text, i):
    """Returns the position after the closing parenthesis. Strings inside may contain parentheses."""
    depth, quoted = 1, False
    while depth:
        if text[i] == '"':
            quoted = not quoted
        elif not quoted:
            depth += {"(": 1, ")": -1}.get(text[i], 0)
        i += 1
    return i


def localization(text):
    unit = lambda value: {"stringUnit": {"state": "translated", "value": value}}
    if isinstance(text, dict):
        return {"variations": {"plural": {count: unit(value) for count, value in text.items()}}}
    return unit(text)


def add(path):
    for module, strings in json.loads(pathlib.Path(path).read_text()).items():
        catalog = load(module)
        for key, value in strings.items():
            texts = value if isinstance(value, dict) else {"zh-Hans": value}
            catalog["strings"][key] = {
                "extractionState": "manual",
                "localizations": {language: localization(text) for language, text in texts.items()},
            }
        save(module, catalog)


def check():
    problems = 0
    for module, path in sorted(MODULES.items()):
        used = {}
        for file in path.rglob("*.swift"):
            text = file.read_text()
            for match in CALL.finditer(text):
                used.setdefault(normalize(source_key(text, match.end())), file.relative_to(ROOT))
        translated = {}
        for key, entry in load(module)["strings"].items():
            value = entry.get("localizations", {}).get("zh-Hans", {}).get("stringUnit", {}).get("value")
            if value:
                translated[normalize(key)] = (key, value)
        for key in sorted(used.keys() - translated.keys()):
            print(f"{module}: missing  {json.dumps(key, ensure_ascii=False)}  ({used[key]})")
            problems += 1
        for key in sorted(translated.keys() - used.keys()):
            print(f"{module}: unused   {json.dumps(key, ensure_ascii=False)}")
            problems += 1
        for key, value in translated.values():
            if len(PLACEHOLDER.findall(key)) != len(PLACEHOLDER.findall(value)):
                print(f"{module}: placeholders differ  {json.dumps(key, ensure_ascii=False)}")
                problems += 1
    return problems


if __name__ == "__main__":
    if sys.argv[1:2] == ["--add"]:
        add(sys.argv[2])
    sys.exit(1 if check() else 0)
