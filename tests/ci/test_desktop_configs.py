#!/usr/bin/env python3
"""CI validation for Labwc XML configs, .desktop entries, and lfs-theme palettes."""

import pathlib
import re
import sys
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parents[2]

KNOWN_DESKTOP_COMMANDS = {
    "foot",
    "lfs-panel",
    "lfs-launcher",
    "lfs-open-launcher",
    "lfs-open-app",
    "lfs-files",
    "lfs-settings",
    "lfs-notifyd",
    "lfs-docview",
    "lfs-widgets",
    "lfs-toggle-widgets",
    "lfs-theme",
    "swaybg",
    "firefox",
    "nvim",
    "evince",
    "gnumeric",
    "xarchiver",
    "htop",
    "imv",
    "systemctl",
}

REQUIRED_THEME_KEYS = {
    "THEME_NAME",
    "BG",
    "SURFACE",
    "SURFACE_ALT",
    "FG",
    "FG_MUTED",
    "ACCENT",
    "ACCENT_FG",
    "BORDER",
}


def main() -> int:
    errors: list[str] = []

    # 1. Validate Labwc XML and check Execute commands
    for xml_path in sorted((ROOT / "config" / "desktop").rglob("*.xml")):
        try:
            tree = ET.parse(xml_path)
        except ET.ParseError as exc:
            errors.append(f"{xml_path.relative_to(ROOT)}: XML parse error: {exc}")
            continue
        for action in tree.getroot().findall(".//action[@name='Execute']"):
            cmd = (action.get("command") or "").strip()
            if not cmd:
                cmd_elem = action.find("command")
                cmd = (cmd_elem.text or "").strip() if cmd_elem is not None else ""
            if not cmd:
                errors.append(f"{xml_path.relative_to(ROOT)}: empty Execute action")
                continue
            exe = cmd.split()[0]
            if exe not in KNOWN_DESKTOP_COMMANDS:
                errors.append(f"{xml_path.relative_to(ROOT)}: unknown desktop command {exe!r}")

    # 2. Validate .desktop entries
    desktop_files = sorted((ROOT / "desktop" / "data").glob("*.desktop"))
    if not desktop_files:
        errors.append("No .desktop files found under desktop/data/")
    for df in desktop_files:
        text = df.read_text(encoding="utf-8")
        if "[Desktop Entry]" not in text:
            errors.append(f"{df.relative_to(ROOT)}: missing [Desktop Entry]")
        for key in ("Type=", "Name=", "Exec="):
            if key not in text:
                errors.append(f"{df.relative_to(ROOT)}: missing {key}")

    # 3. Validate theme palette files
    theme_files = sorted((ROOT / "desktop" / "theme" / "themes").glob("*.conf"))
    if not theme_files:
        errors.append("No theme .conf files found")
    for tf in theme_files:
        keys = set()
        for raw in tf.read_text(encoding="utf-8").splitlines():
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            k = k.strip()
            v = v.strip()
            keys.add(k)
            if k in {"BG", "SURFACE", "SURFACE_ALT", "FG", "FG_MUTED", "ACCENT", "ACCENT_FG", "BORDER"}:
                if not re.fullmatch(r"#[0-9a-fA-F]{6}", v):
                    errors.append(f"{tf.relative_to(ROOT)}: invalid hex color for {k}={v!r}")
        missing = REQUIRED_THEME_KEYS - keys
        if missing:
            errors.append(f"{tf.relative_to(ROOT)}: missing theme keys: {sorted(missing)}")

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    print(f"PASS: validated Labwc XML, {len(desktop_files)} .desktop files, and {len(theme_files)} themes")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
