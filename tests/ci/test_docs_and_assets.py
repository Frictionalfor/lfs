#!/usr/bin/env python3
"""CI validation for Markdown relative links, README images, and brand assets."""

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
MD_LINK_RE = re.compile(r"!?\[[^\]]*\]\(([^)]+)\)")
HTML_SRC_RE = re.compile(r'<img\b[^>]*\bsrc=["\']([^"\']+)["\']', re.IGNORECASE)
PNG_MAGIC = b"\x89PNG\r\n\x1a\n"


def check_target(md_file: pathlib.Path, raw_target: str, errors: list[str]) -> None:
    target = raw_target.strip().split()[0]
    if not target or target.startswith(("http://", "https://", "mailto:", "#", "file://")):
        return
    target = target.split("#", 1)[0]
    if not target:
        return
    resolved = (md_file.parent / target).resolve()
    if not resolved.exists():
        errors.append(f"{md_file.relative_to(ROOT)}: broken link/image '{raw_target}' -> {resolved}")


def main() -> int:
    errors: list[str] = []

    md_files = [
        ROOT / "README.md",
        ROOT / "CONTRIBUTING.md",
        ROOT / "SECURITY.md",
        ROOT / "assistant" / "README.md",
        ROOT / "assistant" / "policy" / "README.md",
        *sorted((ROOT / "docs").glob("*.md")),
    ]
    for md in md_files:
        text = md.read_text(encoding="utf-8")
        # Strip fenced code blocks before scanning links
        stripped = re.sub(r"```.*?```", "", text, flags=re.DOTALL)
        for match in MD_LINK_RE.findall(stripped):
            check_target(md, match, errors)
        for match in HTML_SRC_RE.findall(stripped):
            check_target(md, match, errors)

    required_assets = [
        ROOT / "assets" / "logos" / "InatorTuxLogo.png",
        ROOT / "assets" / "wallpapers" / "InatorTuxDesktopWallpaper.png",
    ]
    for asset in required_assets:
        if not asset.is_file():
            errors.append(f"Missing brand asset: {asset.relative_to(ROOT)}")
            continue
        header = asset.read_bytes()[:8]
        if header != PNG_MAGIC:
            errors.append(f"Invalid PNG header in {asset.relative_to(ROOT)}")

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    print(f"PASS: validated {len(md_files)} markdown docs and {len(required_assets)} PNG brand assets")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
