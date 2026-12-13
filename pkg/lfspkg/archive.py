"""Package archive (.lfspkg) creation, inspection, and extraction."""

import json
import os
import stat
import subprocess
import tarfile
import tempfile
from pathlib import Path
from typing import Any

from .config import IntegrityError, ensure_safe_relpath
from .crypto import sha256_file

ARCHIVE_EXT = ".lfspkg"
REQUIRED_MANIFEST_KEYS = ("name", "version", "release", "arch", "files")


def _scan_stage(stage_dir: Path) -> list[dict[str, Any]]:
    """Collect deterministic sorted entries from a staged DESTDIR directory."""
    entries: list[dict[str, Any]] = []
    for root, dirs, files in os.walk(stage_dir, topdown=True, followlinks=False):
        dirs.sort()
        files.sort()
        rel_root = Path(root).relative_to(stage_dir)

        for dname in dirs:
            p = Path(root) / dname
            rel = ensure_safe_relpath((rel_root / dname).as_posix())
            st = p.lstat()
            if stat.S_ISLNK(st.st_mode):
                entries.append({
                    "path": rel,
                    "type": "symlink",
                    "mode": stat.S_IMODE(st.st_mode),
                    "linkname": os.readlink(p),
                    "sha256": None,
                    "size": 0,
                })
            else:
                entries.append({
                    "path": rel,
                    "type": "dir",
                    "mode": stat.S_IMODE(st.st_mode),
                    "linkname": None,
                    "sha256": None,
                    "size": 0,
                })

        for fname in files:
            p = Path(root) / fname
            rel = ensure_safe_relpath((rel_root / fname).as_posix())
            st = p.lstat()
            if stat.S_ISLNK(st.st_mode):
                entries.append({
                    "path": rel,
                    "type": "symlink",
                    "mode": stat.S_IMODE(st.st_mode),
                    "linkname": os.readlink(p),
                    "sha256": None,
                    "size": 0,
                })
            elif stat.S_ISREG(st.st_mode):
                entries.append({
                    "path": rel,
                    "type": "file",
                    "mode": stat.S_IMODE(st.st_mode),
                    "linkname": None,
                    "sha256": sha256_file(p),
                    "size": st.st_size,
                })
            else:
                raise IntegrityError(f"Unsupported special file in staging tree: {rel}")

    return entries


def build_package(
    stage_dir: str | Path,
    name: str,
    version: str,
    release: int = 1,
    arch: str = "x86_64",
    description: str = "",
    depends: list[str] | None = None,
    hooks: dict[str, str] | None = None,
    out_dir: str | Path = ".",
    out_path: str | Path | None = None,
) -> Path:
    """Pack a DESTDIR stage directory into <name>-<version>-<release>-<arch>.lfspkg."""
    stage = Path(stage_dir)
    if not stage.is_dir():
        raise IntegrityError(f"Stage directory does not exist: {stage}")

    entries = _scan_stage(stage)
    manifest: dict[str, Any] = {
        "format": 1,
        "name": name,
        "version": str(version),
        "release": int(release),
        "arch": arch,
        "description": description,
        "depends": list(depends or []),
        "hooks": dict(hooks or {}),
        "files": entries,
    }

    target = Path(out_path) if out_path else Path(out_dir) / f"{name}-{version}-{release}-{arch}{ARCHIVE_EXT}"
    target.parent.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="lfspkg-build-") as tmp:
        tmp_path = Path(tmp)
        data_tar = tmp_path / "data.tar.zst"
        manifest_path = tmp_path / "manifest.json"
        manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")

        res = subprocess.run(
            ["tar", "--zstd", "-cf", str(data_tar), "-C", str(stage), "."],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode != 0:
            raise IntegrityError(f"Failed creating payload tarball: {res.stderr.strip()}")

        with tarfile.open(target, "w") as outer:
            outer.add(manifest_path, arcname="manifest.json")
            outer.add(data_tar, arcname="data.tar.zst")

    return target


def validate_manifest(manifest: dict[str, Any]) -> dict[str, Any]:
    """Validate package manifest schema and path safety."""
    for key in REQUIRED_MANIFEST_KEYS:
        if key not in manifest:
            raise IntegrityError(f"Malformed manifest: missing key {key!r}")
    if not isinstance(manifest["files"], list):
        raise IntegrityError("Malformed manifest: 'files' must be a list")
    for entry in manifest["files"]:
        ensure_safe_relpath(entry["path"])
        if entry.get("type") not in ("file", "dir", "symlink"):
            raise IntegrityError(f"Invalid entry type in manifest: {entry!r}")
    return manifest


def read_manifest(pkg_path: str | Path) -> dict[str, Any]:
    """Read and validate manifest.json from a .lfspkg archive without unpacking payload."""
    pkg = Path(pkg_path)
    if not pkg.is_file():
        raise IntegrityError(f"Package archive not found: {pkg}")
    try:
        with tarfile.open(pkg, "r") as outer:
            member = outer.getmember("manifest.json")
            fh = outer.extractfile(member)
            if fh is None:
                raise IntegrityError("Empty manifest.json in package archive")
            data = json.loads(fh.read().decode("utf-8"))
    except (tarfile.TarError, KeyError, json.JSONDecodeError) as exc:
        raise IntegrityError(f"Invalid package archive {pkg}: {exc}") from exc
    return validate_manifest(data)


def extract_payload(pkg_path: str | Path, dest_dir: str | Path) -> dict[str, Any]:
    """Validate manifest, inspect tar entries for safety, and unpack data.tar.zst into dest_dir."""
    pkg = Path(pkg_path)
    dest = Path(dest_dir)
    dest.mkdir(parents=True, exist_ok=True)
    manifest = read_manifest(pkg)

    with tempfile.TemporaryDirectory(prefix="lfspkg-unpack-") as tmp:
        tmp_path = Path(tmp)
        with tarfile.open(pkg, "r") as outer:
            member = outer.getmember("data.tar.zst")
            fh = outer.extractfile(member)
            if fh is None:
                raise IntegrityError("Missing data.tar.zst payload")
            data_tar = tmp_path / "data.tar.zst"
            data_tar.write_bytes(fh.read())

        list_res = subprocess.run(
            ["tar", "--zstd", "-tf", str(data_tar)],
            capture_output=True,
            text=True,
            check=False,
        )
        if list_res.returncode != 0:
            raise IntegrityError(f"Corrupt zstd payload in {pkg.name}: {list_res.stderr.strip()}")
        for line in list_res.stdout.splitlines():
            line = line.rstrip("/")
            if line in ("", "."):
                continue
            cleaned = line[2:] if line.startswith("./") else line
            ensure_safe_relpath(cleaned)

        unpack_res = subprocess.run(
            ["tar", "--zstd", "-xpf", str(data_tar), "-C", str(dest)],
            capture_output=True,
            text=True,
            check=False,
        )
        if unpack_res.returncode != 0:
            raise IntegrityError(f"Payload extraction failed for {pkg.name}: {unpack_res.stderr.strip()}")

    return manifest
