#!/usr/bin/env python3
from __future__ import annotations
import plistlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def validate_plists():
    for path in [*ROOT.rglob("*.plist"), *ROOT.rglob("*.entitlements")]:
        if ".git" in path.parts or "__pycache__" in path.parts:
            continue
        with path.open("rb") as f:
            plistlib.load(f)
        print("plist ok:", path.relative_to(ROOT))

def validate_control():
    fields = {}
    for line in (ROOT / "control").read_text(encoding="utf-8").splitlines():
        if ":" in line:
            k, v = line.split(":", 1)
            fields[k] = v.strip()
    required = {"Package", "Name", "Version", "Architecture", "Depends", "Description"}
    missing = required - fields.keys()
    if missing:
        raise SystemExit(f"control missing fields: {sorted(missing)}")
    if fields["Architecture"] != "iphoneos-arm64":
        raise SystemExit("Dopamine dpkg architecture must be iphoneos-arm64")
    if "Dopamine rootless" not in fields["Description"]:
        raise SystemExit("package description must identify Dopamine rootless")
    print("control ok")

def validate_rootless_paths():
    forbidden = []
    for path in ROOT.rglob("*"):
        if not path.is_file() or ".git" in path.parts or "__pycache__" in path.parts:
            continue
        if path.suffix in {".png", ".jpg", ".jpeg", ".deb", ".pyc"}:
            continue
        if path.name in {"README.md", "PORTING-NOTES.md", "validate_project.py"}:
            continue
        data = path.read_text(encoding="utf-8", errors="ignore").lower()
        if "roothide.h" in data or "theos_package_scheme = roothide" in data or "jbroot(" in data:
            forbidden.append(str(path.relative_to(ROOT)))
    if forbidden:
        raise SystemExit(f"RootHide-only references remain: {forbidden}")
    launchd = plistlib.loads((ROOT / "layout/Library/LaunchDaemons/com.local.prismcam.streamd.plist").read_bytes())
    args = launchd.get("ProgramArguments", [])
    if args != ["/var/jb/usr/libexec/PrismCamStreamd"]:
        raise SystemExit(f"wrong LaunchDaemon ProgramArguments: {args}")
    for rel in ("layout/DEBIAN/postinst", "layout/DEBIAN/prerm"):
        data = (ROOT / rel).read_text(encoding="utf-8")
        if "/var/jb/Library/LaunchDaemons/com.local.prismcam.streamd.plist" not in data:
            raise SystemExit(f"wrong launchd path in {rel}")
    print("Dopamine rootless path audit ok")

def validate_delimiters():
    pairs = {"}": "{", ")": "(", "]": "["}
    opening = set(pairs.values())
    for path in [*ROOT.rglob("*.m"), *ROOT.rglob("*.h"), *ROOT.rglob("*.xm")]:
        if ".git" in path.parts:
            continue
        data = path.read_text(encoding="utf-8", errors="ignore")
        stack, i, quote = [], 0, None
        while i < len(data):
            ch = data[i]
            nxt = data[i + 1] if i + 1 < len(data) else ""
            if quote:
                if ch == "\\":
                    i += 2
                    continue
                if ch == quote:
                    quote = None
                i += 1
                continue
            if ch in {'"', "'"}:
                quote = ch
                i += 1
                continue
            if ch == "/" and nxt == "/":
                end = data.find("\n", i + 2)
                i = len(data) if end < 0 else end + 1
                continue
            if ch == "/" and nxt == "*":
                end = data.find("*/", i + 2)
                if end < 0:
                    raise SystemExit(f"unclosed comment: {path.relative_to(ROOT)}")
                i = end + 2
                continue
            if ch in opening:
                stack.append(ch)
            elif ch in pairs:
                if not stack or stack.pop() != pairs[ch]:
                    raise SystemExit(f"unbalanced delimiter: {path.relative_to(ROOT)}")
            i += 1
        if stack:
            raise SystemExit(f"unclosed delimiter: {path.relative_to(ROOT)}")
    print("Objective-C/Logos delimiter audit ok")

def main():
    validate_plists()
    validate_control()
    validate_rootless_paths()
    validate_delimiters()
    relay = ROOT / "tools" / "obs_relay.py"
    compile(relay.read_text(encoding="utf-8"), str(relay), "exec")
    print("obs_relay.py syntax ok")

if __name__ == "__main__":
    main()
