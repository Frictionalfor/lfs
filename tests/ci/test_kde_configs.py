#!/usr/bin/env python3
"""CI validation for Inator KDE Plasma 6 themes, defaults, and BLFS MD5 manifests."""

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
MD5_LINE_RE = re.compile(r"^#?[0-9a-f]{32}\s+\S+\.tar\.(?:xz|gz|bz2|zst)$")


def main() -> int:
    errors: list[str] = []

    # 1. Validate KF6 and Plasma 6 MD5 manifests
    for rel in ("config/kde-frameworks-6.29.0.md5", "config/kde-plasma-6.7.4.md5"):
        p = ROOT / rel
        if not p.is_file():
            errors.append(f"Missing KDE manifest: {rel}")
            continue
        lines = [ln.strip() for ln in p.read_text(encoding="utf-8").splitlines() if ln.strip()]
        if len(lines) < 50:
            errors.append(f"{rel}: expected >= 50 entries, got {len(lines)}")
        for idx, ln in enumerate(lines, 1):
            if not MD5_LINE_RE.match(ln):
                errors.append(f"{rel}:{idx}: malformed entry {ln!r}")

    # 2. Validate custom KDE themes (and ensure no upstream wallpapers were bundled)
    for theme in ("ROUNDED-COLOR-OPAQUE-CUSTOM", "Sweet-Dark-transparent-Custom"):
        tdir = ROOT / "config" / "kde" / "themes" / theme
        if not tdir.is_dir():
            errors.append(f"Missing KDE theme directory: {tdir.relative_to(ROOT)}")
        elif not (tdir / "metadata.desktop").is_file():
            errors.append(f"Missing metadata.desktop in {tdir.relative_to(ROOT)}")

    if (ROOT / "config" / "kde" / "wallpapers").exists():
        errors.append("config/kde/wallpapers should not exist (Inator uses assets/wallpapers/)")

    # 3. Validate KDE default config files
    required_defaults = {
        "kdeglobals": "BreezeDark",
        "plasmarc": "ROUNDED-COLOR-OPAQUE-CUSTOM",
        "kwinrc": "Sweet-Dark-transparent-Custom",
        "kscreenlockerrc": "Inator/contents/images/2720x1530.png",
        "plasma-org.kde.plasma.desktop-appletsrc": "Inator/contents/images/2720x1530.png",
        "konsolerc": "Inator.profile",
        "Inator.profile": "ColorScheme=Inator",
        "Inator.colorscheme": "Blur=true",
        "kglobalshortcutsrc": "Meta+A",
    }
    for fname, marker in required_defaults.items():
        fpath = ROOT / "config" / "kde" / "defaults" / fname
        if not fpath.is_file():
            errors.append(f"Missing KDE default config: {fpath.relative_to(ROOT)}")
            continue
        if marker not in fpath.read_text(encoding="utf-8"):
            errors.append(f"{fpath.relative_to(ROOT)}: missing expected setting {marker!r}")

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    print("PASS: validated KDE MD5 manifests, custom themes, and default configs")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
