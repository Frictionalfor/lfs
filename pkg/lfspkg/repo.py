"""Signed repository indexing and HTTP/file client for lfspkg."""

import json
import re
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

from .archive import ARCHIVE_EXT, read_manifest
from .config import IntegrityError, LfsPkgError, Paths
from .crypto import sha256_file, sign_file, verify_file


def version_key(version: str, release: int = 0) -> tuple[Any, ...]:
    """Convert version + release into a comparable tuple supporting numeric segments."""
    tokens: list[tuple[int, int | str]] = []
    for part in re.split(r"([0-9]+)", str(version)):
        if not part:
            continue
        if part.isdigit():
            tokens.append((0, int(part)))
        else:
            tokens.append((1, part))
    return (tuple(tokens), int(release))


def read_repos_conf(conf_path: Path) -> list[str]:
    """Read configured repository base URLs from repos.conf."""
    if not conf_path.is_file():
        return []
    urls: list[str] = []
    for line in conf_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        urls.append(line.rstrip("/"))
    return urls


def build_repo_index(
    repo_dir: str | Path,
    priv_key: str | Path,
    sign_missing: bool = False,
) -> Path:
    """Scan *.lfspkg packages in repo_dir, ensure each has a .sig, write and sign repo.json."""
    rdir = Path(repo_dir)
    if not rdir.is_dir():
        raise IntegrityError(f"Repository directory does not exist: {rdir}")

    packages: list[dict[str, Any]] = []
    for pkg_path in sorted(rdir.iterdir()):
        if not pkg_path.is_file() or pkg_path.suffix != ARCHIVE_EXT:
            continue
        sig_path = Path(f"{pkg_path}.sig")
        if not sig_path.is_file():
            if sign_missing:
                sign_file(pkg_path, priv_key, sig_path)
            else:
                raise IntegrityError(f"Refusing to index unsigned package: {pkg_path.name}")

        manifest = read_manifest(pkg_path)
        packages.append({
            "name": manifest["name"],
            "version": str(manifest["version"]),
            "release": int(manifest["release"]),
            "arch": manifest["arch"],
            "filename": pkg_path.name,
            "sha256": sha256_file(pkg_path),
            "size": pkg_path.stat().st_size,
            "description": manifest.get("description", ""),
            "depends": manifest.get("depends", []),
        })

    index_path = rdir / "repo.json"
    payload = {"format": 1, "packages": packages}
    index_path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    sign_file(index_path, priv_key, rdir / "repo.json.sig")
    return index_path


def download_url(url: str, dest_path: Path) -> Path:
    """Fetch a file from http(s):// or file:// URL to dest_path."""
    dest_path.parent.mkdir(parents=True, exist_ok=True)
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https", "file"):
        raise LfsPkgError(f"Unsupported repository URL scheme: {url}")
    try:
        with urllib.request.urlopen(url, timeout=30) as resp:
            dest_path.write_bytes(resp.read())
    except (urllib.error.URLError, OSError) as exc:
        raise LfsPkgError(f"Failed downloading {url}: {exc}") from exc
    return dest_path


def sync_repo(repo_url: str, paths: Paths) -> list[dict[str, Any]]:
    """Download repo.json + repo.json.sig, verify signature, and return entries."""
    base = repo_url.rstrip("/")
    sync_dir = paths.cache_dir / "sync"
    sync_dir.mkdir(parents=True, exist_ok=True)

    index_tmp = sync_dir / "repo.json.tmp"
    sig_tmp = sync_dir / "repo.json.tmp.sig"
    index_tmp.unlink(missing_ok=True)
    sig_tmp.unlink(missing_ok=True)

    download_url(f"{base}/repo.json", index_tmp)
    try:
        download_url(f"{base}/repo.json.sig", sig_tmp)
    except LfsPkgError:
        sig_tmp.unlink(missing_ok=True)

    verify_file(index_tmp, paths.keys_dir, sig_tmp)

    try:
        data = json.loads(index_tmp.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise IntegrityError(f"Invalid JSON in repo.json from {base}: {exc}") from exc

    pkgs = data.get("packages")
    if not isinstance(pkgs, list):
        raise IntegrityError(f"Malformed repo.json from {base}: missing 'packages' list")
    return pkgs


def fetch_verified_package(entry: dict[str, Any], paths: Paths) -> Path:
    """Download package + .sig from repo_url, verify SHA-256 and Ed25519 signature."""
    base = entry["repo_url"].rstrip("/")
    filename = entry["filename"]
    if "/" in filename or ".." in filename:
        raise IntegrityError(f"Unsafe package filename in repo index: {filename!r}")

    dl_dir = paths.cache_dir / "downloads"
    pkg_dest = dl_dir / filename
    sig_dest = dl_dir / f"{filename}.sig"
    pkg_dest.unlink(missing_ok=True)
    sig_dest.unlink(missing_ok=True)

    download_url(f"{base}/{filename}", pkg_dest)
    try:
        download_url(f"{base}/{filename}.sig", sig_dest)
    except LfsPkgError:
        sig_dest.unlink(missing_ok=True)

    verify_file(pkg_dest, paths.keys_dir, sig_dest)

    actual_sha = sha256_file(pkg_dest)
    expected_sha = entry.get("sha256")
    if expected_sha and actual_sha != expected_sha:
        pkg_dest.unlink(missing_ok=True)
        raise IntegrityError(
            f"SHA-256 mismatch for {filename}: expected {expected_sha}, got {actual_sha}"
        )
    return pkg_dest
