#!/usr/bin/env python3
"""CI validation that all shell scripts under scripts/ have a bash shebang and strict mode."""

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]


def main() -> int:
    errors: list[str] = []
    scripts = sorted((ROOT / "scripts").rglob("*.sh"))
    for s in scripts:
        lines = s.read_text(encoding="utf-8", errors="replace").splitlines()
        if not lines or not lines[0].startswith("#!/") or "bash" not in lines[0]:
            errors.append(f"{s.relative_to(ROOT)}: missing bash shebang on line 1")
            continue
        head = "\n".join(lines[:15])
        if "set -e" not in head:
            errors.append(f"{s.relative_to(ROOT)}: missing 'set -e' / 'set -euo pipefail' in header")

    if errors:
        for e in errors:
            print(f"FAIL: {e}", file=sys.stderr)
        return 1

    print(f"PASS: validated bash shebang and strict mode across {len(scripts)} scripts")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
