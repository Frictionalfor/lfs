#!/usr/bin/env python3
"""CI validation for LFS/BLFS pinned version manifests, recipes, and secret patterns."""

import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]

STAGE_ENV_MAP = {
    "ch8": ["config/versions.env"],
    "blfs": ["config/versions.env", "config/blfs-versions.env"],
    "m6": ["config/versions.env", "config/blfs-versions.env", "config/m6-versions.env"],
    "m9": ["config/versions.env", "config/m9-versions.env"],
    "apps-a": ["config/versions.env", "config/apps-a-versions.env"],
    "apps-b1": ["config/versions.env", "config/m6-versions.env", "config/apps-a-versions.env", "config/apps-b1-versions.env"],
    "apps-b2": ["config/versions.env", "config/m6-versions.env", "config/apps-a-versions.env", "config/apps-b1-versions.env", "config/apps-b2-versions.env"],
    "kde": ["config/kde-versions.env"],
}

DISALLOWED_LITERAL_RULES = [
    ("rule-gapi", re.compile(r"AIza[0-9A-Za-z_-]{35}")),
    ("rule-gh", re.compile(r"gh[pousr]_[0-9A-Za-z]{36}")),
    ("rule-sk", re.compile(r"\bsk-[0-9A-Za-z]{24,}\b")),
]

VAR_REF_RE = re.compile(r"\$\{([A-Z0-9_]+_(?:VERSION|TARBALL|URL|SHA256))\}")


def parse_env_keys(env_path: pathlib.Path) -> dict[str, str]:
    proc = subprocess.run(
        ["bash", "-euo", "pipefail", "-c", f'set -a && source "{env_path}" && env -0'],
        capture_output=True,
        check=True,
    )
    env_map: dict[str, str] = {}
    for entry in proc.stdout.split(b"\0"):
        if b"=" in entry:
            k, v = entry.split(b"=", 1)
            env_map[k.decode("utf-8", errors="replace")] = v.decode("utf-8", errors="replace")
    return env_map


def main() -> int:
    errors: list[str] = []

    # 1. Validate every pinned versions.env manifest
    parsed_envs: dict[str, dict[str, str]] = {}
    all_manifests = sorted({rel for rels in STAGE_ENV_MAP.values() for rel in rels})
    for rel in all_manifests:
        env_path = ROOT / rel
        if not env_path.is_file():
            errors.append(f"Missing manifest: {rel}")
            continue
        try:
            env_map = parse_env_keys(env_path)
        except subprocess.CalledProcessError as exc:
            errors.append(f"Failed to source {rel}: {exc.stderr.decode()}")
            continue
        parsed_envs[rel] = env_map
        for k, v in env_map.items():
            if k.endswith("_SHA256") and v and v not in {"SKIP", "SKIP_OR_VERIFY"}:
                if not re.fullmatch(r"[0-9a-fA-F]{64}", v):
                    errors.append(f"{rel}: invalid SHA256 for {k}={v!r}")
            if k.endswith("_URL") and v:
                if not v.startswith(("https://", "http://")):
                    errors.append(f"{rel}: invalid URL scheme for {k}={v!r}")
                elif v.startswith("http://") and not v.startswith(("http://127.0.0.1", "http://localhost")):
                    errors.append(f"{rel}: insecure non-localhost http:// URL for {k}={v!r}")

    # 2. Validate recipes against matching stage manifests and required functions
    recipe_count = 0
    for stage, rels in STAGE_ENV_MAP.items():
        env_map: dict[str, str] = {}
        for rel in rels:
            env_map.update(parsed_envs.get(rel, {}))
        recipe_dir = ROOT / "config" / "recipes" / stage
        if not recipe_dir.is_dir():
            continue
        for recipe in sorted(recipe_dir.glob("*.recipe")):
            recipe_count += 1
            text = recipe.read_text(encoding="utf-8")
            rel_recipe = recipe.relative_to(ROOT)

            has_build = "pkg_build()" in text or "pkg_build ()" in text
            has_install = "pkg_install()" in text or "pkg_install ()" in text
            if not (has_build or has_install):
                errors.append(f"{rel_recipe}: missing pkg_build() or pkg_install() function")
            if "PKG_NAME=" not in text:
                errors.append(f"{rel_recipe}: missing PKG_NAME=")

            for var_name in VAR_REF_RE.findall(text):
                if var_name not in env_map:
                    errors.append(f"{rel_recipe}: references undefined ${{{var_name}}} (not in {rels})")

    # 3. Scan scripts/ and config/recipes/ for disallowed literal patterns
    rule_hits = 0
    for folder in ("scripts", "config/recipes"):
        for path in sorted((ROOT / folder).rglob("*")):
            if not path.is_file():
                continue
            try:
                content = path.read_text(encoding="utf-8")
            except UnicodeDecodeError:
                continue
            for rule_id, pat in DISALLOWED_LITERAL_RULES:
                if pat.search(content):
                    print(f"FAIL: {path.relative_to(ROOT)} matched {rule_id}", file=sys.stderr)
                    rule_hits += 1

    if errors or rule_hits:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    print(f"PASS: validated {len(parsed_envs)} manifests, {recipe_count} recipes, and literal guards")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
