#!/usr/bin/env python3
"""Both editions share one string catalog, so the Store app would ship the texts of the Full edition: the traffic
recorder, saved passwords, the hashcat export. This keeps only the strings whose key is written somewhere in the
sources the Store app is built from.

    strip_strings.py <ios folder> <scratch folder> <app bundle>     a build phase of the Store targets
    strip_strings.py --list <ios folder>        print the keys that only the Full edition has

A key with values in it ("Older sessions: %lld") is looked for with any `\\(...)` in their places.
"""
import json
import plistlib
import re
import shutil
import subprocess
import sys
from pathlib import Path

STORE_SOURCES = ["Spectra", "Editions/Store", "ShareExtension", "WidgetExtension", "Packages/LocalChatKit/Sources", "Packages/LocalChatEngine/Sources"]
SPECIFIER = re.compile(r"%(?:\d+\$)?(?:#@\w+@|[-+0-9.]*(?:lld|llu|ld|lu|lf|d|u|f|@|s))")
INTERPOLATION = r"(?:\\\((?:[^()]|\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\))*\)|%(?:\d+\$)?(?:lld|ld|d|@|lf|[.0-9]*f))"


def unescape(text: str) -> str:
    """Source text as the keys have it: escapes undone, a multi-line literal's continued lines joined."""
    text = re.sub(r"\\\n[ \t]*", "", text)
    text = re.sub(r"\\u\{([0-9A-Fa-f]+)\}", lambda m: chr(int(m[1], 16)), text)
    return text.replace('\\"', '"').replace("\\n", "\n").replace("\\t", "\t")


def store_text(root: Path) -> str:
    files = [f for folder in STORE_SOURCES for ext in ("*.swift", "*.json", "*.tsv") for f in sorted((root / folder).rglob(ext))]
    return unescape("\n".join(f.read_text(encoding="utf-8") for f in files if f.name != "licenses.json"))


def is_used(key: str, text: str) -> bool:
    if key in text:
        return True
    parts = [p.replace("%%", "%") for p in SPECIFIER.split(key)]
    if len(parts) == 1:
        return parts[0] in text
    # The longest piece decides quickly for most keys that are not there.
    if max(parts, key=len) not in text:
        return False
    return re.search(INTERPOLATION.join(re.escape(p) for p in parts), text) is not None


def main() -> None:
    if sys.argv[1] == "--list":
        root = Path(sys.argv[2])
        keys = json.loads((root / "Spectra/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
        text = store_text(root)
        for key in sorted(keys):
            if not is_used(key, text):
                print(json.dumps(key, ensure_ascii=False))
        return

    root, compiled, bundle = map(Path, sys.argv[1:4])
    # Compiled anew each time: the tables in the bundle may be left from a build that dropped other keys.
    shutil.rmtree(compiled, ignore_errors=True)
    compiled.mkdir(parents=True)
    subprocess.run(["xcrun", "xcstringstool", "compile", root / "Spectra/Localizable.xcstrings", "--output-directory", compiled], check=True)
    text = store_text(root)
    used: dict[str, bool] = {}
    dropped = set()
    for table in sorted(compiled.rglob("*.strings*")):
        values = plistlib.loads(table.read_bytes())
        kept = {}
        for key, value in values.items():
            if key not in used:
                used[key] = is_used(key, text)
            if used[key]:
                kept[key] = value
            else:
                dropped.add(key)
        target = bundle / table.relative_to(compiled)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(plistlib.dumps(kept, fmt=plistlib.FMT_BINARY))
    if not used:
        sys.exit("error: no strings were compiled from the catalog")
    print(f"{len(used) - len(dropped)} strings kept, {len(dropped)} of the Full edition left out")


main()
