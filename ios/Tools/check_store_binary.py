#!/usr/bin/env python3
"""Checks a built Store app for anything only the Full edition may have: the traffic recorder and its certificate, saved
passwords, joining networks, the hashcat export, places, and an encryption library.

    check_store_binary.py <path to Spectra.app>

Looks at every file of the bundle, extensions included: its name, its strings, the symbols of a binary, property lists
and string tables as text, and the entitlements. Swift hides literals of up to 15 bytes inside the code, where `strings`
cannot see them, so the sources the Store app is built from are searched as well.

Exit codes: 0 clean, 1 something forbidden is there, 2 the check could not run.
"""
import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
STORE_SOURCES = ["Spectra", "Editions/Store", "ShareExtension", "WidgetExtension", "Packages/LocalChatKit/Sources", "Packages/LocalChatEngine/Sources"]
FORBIDDEN = {
    "traffic recorder": r"NIOSSL|NIOPosix|SpectraTunnel|TrafficProxy|TrafficFlow|LocalCertificateAuthority|TLSBridge|traffic-ca",
    "VPN": r"NETunnelProvider|NEPacketTunnel|NEVPNManager|packet-tunnel-provider",
    "joining networks and saved passwords": r"NEHotspotConfiguration|networking\.HotspotConfiguration|WiFiJoiner|KnownNetworks",
    "hashcat export": r"hc22000|WPA\*0[12]",
    "encryption library": r"sqlcipher|sqlite3_key",
    "background modes": r"UIBackgroundModes",
    "brand": r"Spectra Full",
}
# What the licence screen of both editions reads: components are filtered by `Edition.absentComponents` when shown.
LICENCES = "licenses.json"
MACH_O = {b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"}
PATTERNS = {name: re.compile(pattern) for name, pattern in FORBIDDEN.items()}


def stop(message: str) -> None:
    print(f"check_store_binary: {message}", file=sys.stderr)
    sys.exit(2)


def run(*command: object, may_fail: bool = False) -> str:
    result = subprocess.run([str(part) for part in command], capture_output=True)
    if result.returncode != 0 and not may_fail:
        stop(f"{command[0]} failed on {command[-1]}: {result.stderr.decode(errors='replace').strip()[:300]}")
    return result.stdout.decode("utf-8", errors="replace")


def texts(path: Path):
    """Every text of a file, as (where, text)."""
    data = path.read_bytes()
    if data[:4] in MACH_O:
        yield "strings", run("strings", "-a", "-n", "4", path)
        # Nothing to say about a stripped file: not an error.
        yield "symbols", run("nm", "-a", path, may_fail=True)
        yield "libraries", run("otool", "-L", path)
        yield "entitlements", run("codesign", "-d", "--entitlements", "-", "--xml", path, may_fail=True)
    elif data[:8] == b"bplist00" or path.suffix in {".plist", ".strings", ".stringsdict"}:
        # UTF-16 inside a binary list is invisible to `strings`.
        yield "property list", json.dumps(plistlib.loads(data), ensure_ascii=False, default=str, indent=0) if data else ""
    else:
        yield "text", data.decode("utf-8", errors="replace")


def search(where: str, text: str) -> list[str]:
    found = []
    for name, pattern in PATTERNS.items():
        matches = list(pattern.finditer(text))
        if matches:
            first = matches[0]
            line = text[text.rfind("\n", 0, first.start()) + 1:][:400].split("\n")[0]
            at = max(0, line.find(first.group()) - 40)
            found.append(f"{name}: {where}: {line[at:at + 120].strip()}" + (f" (and {len(matches) - 1} more)" if len(matches) > 1 else ""))
    return found


def full_only_keys() -> set[str]:
    listed = run(sys.executable, ROOT / "Tools/strip_strings.py", "--list", ROOT)
    keys = {json.loads(line) for line in listed.splitlines()}
    if not keys:
        stop("strip_strings.py names no strings of the Full edition: has the catalog moved?")
    return keys


def check_bundle(app: Path) -> list[str]:
    found, full_only = [], full_only_keys()
    # A build for tests carries the test bundle, which names what it checks for; it never ships.
    files = [f for f in sorted(app.rglob("*")) if f.is_file() and not any(p.suffix == ".xctest" for p in f.parents)]
    for file in files:
        name = str(file.relative_to(app))
        found += [f"{problem} [file name]" for problem in search(name, name)]
        if file.name == LICENCES:
            continue
        for where, text in texts(file):
            found += search(f"{name}: {where}", text)
        if file.suffix in {".strings", ".stringsdict"} and file.stem == "Localizable":
            left = sorted(full_only & plistlib.loads(file.read_bytes()).keys())
            if left:
                found.append(f"texts of the Full edition: {name}: {len(left)}, such as {left[0]!r}")
    print(f"{len(files)} files of {app.name} checked")
    return found


def check_sources() -> list[str]:
    literal = re.compile(r'"(?:[^"\\\n]|\\.)*"')
    # An unsigned build has no entitlements inside: read the ones it would be signed with.
    found = []
    for name in ("Editions/Store/Spectra.entitlements", "WidgetExtension/Widget.entitlements"):
        entitlements = ROOT / name
        if not entitlements.is_file():
            stop(f"no {entitlements}")
        found += search(name, entitlements.read_text(encoding="utf-8"))
    for folder in STORE_SOURCES:
        sources = sorted((ROOT / folder).rglob("*.swift"))
        if not sources:
            stop(f"no sources in {ROOT / folder}")
        for file in sources:
            for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
                if not line.lstrip().startswith("//"):
                    for text in literal.findall(line):
                        found += search(f"{file.relative_to(ROOT)}:{number}", text)
    return found


def main() -> None:
    if len(sys.argv) != 2:
        stop("usage: check_store_binary.py <path to .app>")
    app = Path(sys.argv[1])
    if app.suffix != ".app" or not (app / "Info.plist").is_file():
        stop(f"not an app: {app}")
    found = check_bundle(app) + check_sources()
    if found:
        print(f"{len(found)} traces of the Full edition:")
        print("\n".join(f"  {problem}" for problem in found))
        sys.exit(1)
    print("Nothing of the Full edition inside")


main()
