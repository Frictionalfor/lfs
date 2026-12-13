"""Transactional package install, remove, upgrade, verification, and rollback."""

import os
import shutil
import stat
import subprocess
import tempfile
import uuid
from pathlib import Path
from typing import Any

from .archive import ARCHIVE_EXT, extract_payload, read_manifest
from .config import (
    ConflictError,
    IntegrityError,
    LfsPkgError,
    Paths,
    RollbackError,
    TransactionError,
    ensure_safe_relpath,
)
from .crypto import sha256_file, verify_file
from .db import PackageDB
from .repo import fetch_verified_package, read_repos_conf, sync_repo, version_key

PROTECTED_DIRS = frozenset({
    "etc",
    "usr",
    "usr/bin",
    "usr/include",
    "usr/lib",
    "usr/sbin",
    "usr/share",
    "usr/share/doc",
    "var",
    "var/cache",
    "var/lib",
})


class PackageManager:
    """High-level package operations under a configurable filesystem root."""

    def __init__(self, root: str | Path = "/") -> None:
        self.paths = Paths.from_root(root)
        self.db = PackageDB(self.paths.db_path)

    def _run_hook(self, hook_name: str, hooks: dict[str, str], env_extra: dict[str, str]) -> None:
        script = hooks.get(hook_name)
        if not script:
            return
        env = os.environ.copy()
        env.update(env_extra)
        res = subprocess.run(
            ["/bin/sh", "-e", "-c", script],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode != 0:
            msg = res.stderr.strip() or res.stdout.strip() or f"exit {res.returncode}"
            raise TransactionError(f"Hook {hook_name} failed: {msg}")

    def verify_package(self, pkg_path: str | Path) -> Path:
        """Verify detached signature of a local package file against trusted keys."""
        return verify_file(pkg_path, self.paths.keys_dir)

    def update_repos(self, repo_urls: list[str] | None = None) -> int:
        """Sync all configured (or specified) signed package repositories."""
        urls = repo_urls if repo_urls is not None else read_repos_conf(self.paths.repos_conf)
        if not urls:
            raise LfsPkgError(f"No repositories configured in {self.paths.repos_conf}")
        total = 0
        for url in urls:
            entries = sync_repo(url, self.paths)
            self.db.replace_repo_index(url, entries)
            total += len(entries)
        return total

    def _latest_repo_entry(self, name: str) -> dict[str, Any]:
        candidates = self.db.get_repo_packages(name)
        if not candidates:
            raise LfsPkgError(f"Package {name!r} not found in synced repositories")
        return max(candidates, key=lambda e: version_key(e["version"], e["release"]))

    def _resolve_target(self, target: str) -> tuple[Path, bool]:
        """Resolve local .lfspkg path OR download+verify repo package by name.

        Returns (archive_path, is_local_file).
        """
        p = Path(target)
        if p.is_file() or target.endswith(ARCHIVE_EXT) or "/" in target:
            if not p.is_file():
                raise LfsPkgError(f"Package file not found: {target}")
            self.verify_package(p)
            return p, True

        entry = self._latest_repo_entry(target)
        return fetch_verified_package(entry, self.paths), False

    def _apply_staging(
        self,
        stage_dir: Path,
        entries: list[dict[str, Any]],
        created_files: list[Path],
        created_dirs: list[Path],
    ) -> None:
        """Install staged directories, files, and symlinks into self.paths.root."""
        for entry in entries:
            rel = ensure_safe_relpath(entry["path"])
            dst = self.paths.root / rel
            src = stage_dir / rel
            etype = entry["type"]
            mode = int(entry.get("mode", 0o644))

            if etype == "dir":
                if dst.is_symlink() or dst.is_file():
                    dst.unlink()
                if not dst.exists():
                    dst.mkdir(parents=True, mode=mode, exist_ok=True)
                    created_dirs.append(dst)
                os.chmod(dst, mode)
                continue

            dst.parent.mkdir(parents=True, exist_ok=True)
            existed = dst.is_symlink() or dst.exists()
            if dst.is_symlink() or dst.is_file():
                dst.unlink()
            elif dst.is_dir():
                shutil.rmtree(dst)

            if etype == "symlink":
                os.symlink(entry["linkname"], dst)
            elif etype == "file":
                tmp_dst = dst.with_name(f".{dst.name}.lfspkg-tmp-{os.getpid()}")
                shutil.copy2(src, tmp_dst)
                os.chmod(tmp_dst, mode)
                os.replace(tmp_dst, dst)
            else:
                raise IntegrityError(f"Unsupported entry type: {etype}")

            if not existed:
                created_files.append(dst)

    def _check_file_conflicts(
        self,
        pkg_name: str,
        entries: list[dict[str, Any]],
        overwrite_unowned: bool = False,
    ) -> None:
        for entry in entries:
            if entry["type"] == "dir":
                continue
            rel = ensure_safe_relpath(entry["path"])
            owners = [o for o in self.db.file_owners(rel) if o != pkg_name]
            if owners:
                raise ConflictError(
                    f"File /{rel} in {pkg_name} conflicts with installed package(s): {', '.join(owners)}"
                )
            dst = self.paths.root / rel
            if (dst.exists() or dst.is_symlink()) and not overwrite_unowned and not self.db.get_package(pkg_name):
                raise ConflictError(
                    f"File /{rel} already exists on disk (unowned); pass --overwrite to adopt"
                )

    def _resolve_deps_order(self, targets: list[str]) -> list[str]:
        """Resolve repository dependencies recursively when targets are package names."""
        ordered: list[str] = []
        visiting: set[str] = set()
        seen: set[str] = set()

        def visit(name: str) -> None:
            if name in seen or self.db.get_package(name):
                return
            if name in visiting:
                raise ConflictError(f"Circular dependency involving {name}")
            visiting.add(name)
            candidates = self.db.get_repo_packages(name)
            if candidates:
                latest = max(candidates, key=lambda e: version_key(e["version"], e["release"]))
                for dep in latest.get("depends", []):
                    visit(dep)
            visiting.remove(name)
            seen.add(name)
            ordered.append(name)

        for t in targets:
            if Path(t).is_file() or t.endswith(ARCHIVE_EXT) or "/" in t:
                ordered.append(t)
            else:
                visit(t)
        return ordered

    def install(self, target: str, overwrite_unowned: bool = False) -> dict[str, Any]:
        """Verify signature, resolve local deps if needed, extract, and record package."""
        plan = self._resolve_deps_order([target])
        last_manifest: dict[str, Any] = {}
        for item in plan:
            last_manifest = self._install_single(item, overwrite_unowned=overwrite_unowned)
        return last_manifest

    def _install_single(self, target: str, overwrite_unowned: bool = False) -> dict[str, Any]:
        archive_path, _ = self._resolve_target(target)
        self.verify_package(archive_path)
        manifest = read_manifest(archive_path)
        name = manifest["name"]
        ver_str = f"{manifest['version']}-{manifest['release']}"

        existing = self.db.get_package(name)
        if existing:
            raise ConflictError(
                f"Package {name} ({existing['version']}-{existing['release']}) is already installed; use upgrade"
            )

        for dep in manifest.get("depends", []):
            if not self.db.get_package(dep):
                raise ConflictError(f"Missing required dependency {dep!r} for {name}")

        self._check_file_conflicts(name, manifest["files"], overwrite_unowned=overwrite_unowned)
        pkg_sha = sha256_file(archive_path)
        hook_env = {
            "LFSPKG_ROOT": str(self.paths.root),
            "LFSPKG_PKG_NAME": name,
            "LFSPKG_NEW_VERSION": ver_str,
        }

        created_files: list[Path] = []
        created_dirs: list[Path] = []
        try:
            self._run_hook("pre_install", manifest.get("hooks", {}), hook_env)
            with tempfile.TemporaryDirectory(prefix="lfspkg-inst-") as tmp:
                stage = Path(tmp) / "stage"
                extract_payload(archive_path, stage)
                self._apply_staging(stage, manifest["files"], created_files, created_dirs)
            self.db.save_installed(manifest, pkg_sha)
            self._run_hook("post_install", manifest.get("hooks", {}), hook_env)
            self.db.log_history("install", name, "OK", to_ver=ver_str)
            return manifest
        except Exception as exc:
            for p in reversed(created_files):
                p.unlink(missing_ok=True)
            for d in reversed(created_dirs):
                try:
                    d.rmdir()
                except OSError:
                    pass
            self.db.delete_package(name)
            self.db.log_history("install", name, "FAILED", to_ver=ver_str, detail=str(exc))
            if isinstance(exc, LfsPkgError):
                raise
            raise TransactionError(f"Failed installing {name}: {exc}") from exc

    def _snapshot_paths(
        self,
        rel_paths: list[str],
        backup_dir: Path,
    ) -> dict[str, dict[str, Any]]:
        """Capture existing files, symlinks, and directory modes prior to upgrade."""
        snapshot: dict[str, dict[str, Any]] = {}
        for rel in sorted(set(rel_paths)):
            dst = self.paths.root / rel
            if not (dst.exists() or dst.is_symlink()):
                continue
            st = dst.lstat()
            if stat.S_ISLNK(st.st_mode):
                snapshot[rel] = {
                    "type": "symlink",
                    "linkname": os.readlink(dst),
                    "mode": stat.S_IMODE(st.st_mode),
                }
            elif stat.S_ISDIR(st.st_mode):
                snapshot[rel] = {
                    "type": "dir",
                    "mode": stat.S_IMODE(st.st_mode),
                }
            elif stat.S_ISREG(st.st_mode):
                bpath = backup_dir / rel
                bpath.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(dst, bpath)
                snapshot[rel] = {
                    "type": "file",
                    "backup": bpath,
                    "mode": stat.S_IMODE(st.st_mode),
                }
        return snapshot

    def _rollback_upgrade(
        self,
        old_pkg: dict[str, Any],
        old_files: list[dict[str, Any]],
        snapshot: dict[str, dict[str, Any]],
        created_files: list[Path],
        created_dirs: list[Path],
        new_files: list[dict[str, Any]],
    ) -> None:
        """Restore pre-upgrade filesystem paths and SQLite DB records atomically."""
        for p in reversed(created_files):
            p.unlink(missing_ok=True)

        # Also remove any file touched by new package if not in snapshot
        for entry in new_files:
            rel = ensure_safe_relpath(entry["path"])
            if entry["type"] != "dir" and rel not in snapshot:
                (self.paths.root / rel).unlink(missing_ok=True)

        # Restore backed-up dirs first, then files/symlinks
        for rel, meta in sorted(snapshot.items()):
            if meta["type"] == "dir":
                dst = self.paths.root / rel
                dst.mkdir(parents=True, exist_ok=True)
                os.chmod(dst, meta["mode"])

        for rel, meta in sorted(snapshot.items()):
            dst = self.paths.root / rel
            if meta["type"] == "dir":
                continue
            dst.parent.mkdir(parents=True, exist_ok=True)
            if dst.is_symlink() or dst.is_file():
                dst.unlink()
            if meta["type"] == "symlink":
                os.symlink(meta["linkname"], dst)
            elif meta["type"] == "file":
                tmp_dst = dst.with_name(f".{dst.name}.lfspkg-rb-{os.getpid()}")
                shutil.copy2(meta["backup"], tmp_dst)
                os.chmod(tmp_dst, meta["mode"])
                os.replace(tmp_dst, dst)

        for d in reversed(created_dirs):
            rel = d.relative_to(self.paths.root).as_posix()
            if rel not in snapshot:
                try:
                    d.rmdir()
                except OSError:
                    pass

        restored_manifest = {
            "name": old_pkg["name"],
            "version": old_pkg["version"],
            "release": old_pkg["release"],
            "arch": old_pkg["arch"],
            "description": old_pkg["description"],
            "depends": old_pkg["depends"],
            "hooks": old_pkg["hooks"],
            "files": [
                {
                    "path": f["rel_path"],
                    "type": f["file_type"],
                    "sha256": f["sha256"],
                    "mode": f["mode"],
                    "linkname": f["linkname"],
                }
                for f in old_files
            ],
        }
        self.db.save_installed(restored_manifest, old_pkg["sha256"])

    def upgrade(
        self,
        target: str,
        allow_downgrade: bool = False,
        fail_stage: str | None = None,
    ) -> dict[str, Any]:
        """Upgrade an installed package with full pre-snapshot rollback on any failure."""
        archive_path, _ = self._resolve_target(target)
        self.verify_package(archive_path)
        new_manifest = read_manifest(archive_path)
        name = new_manifest["name"]
        old_pkg = self.db.get_package(name)
        if not old_pkg:
            raise ConflictError(f"Package {name!r} is not installed; use install")

        old_ver = f"{old_pkg['version']}-{old_pkg['release']}"
        new_ver = f"{new_manifest['version']}-{new_manifest['release']}"
        if not allow_downgrade and version_key(new_manifest["version"], new_manifest["release"]) <= version_key(
            old_pkg["version"], old_pkg["release"]
        ):
            raise ConflictError(
                f"{name} is already at {old_ver} (candidate {new_ver} is not newer)"
            )

        for dep in new_manifest.get("depends", []):
            if dep != name and not self.db.get_package(dep):
                raise ConflictError(f"Missing dependency {dep!r} for {name} {new_ver}")

        self._check_file_conflicts(name, new_manifest["files"], overwrite_unowned=True)
        old_files = self.db.get_files(name)
        new_sha = sha256_file(archive_path)
        hook_env = {
            "LFSPKG_ROOT": str(self.paths.root),
            "LFSPKG_PKG_NAME": name,
            "LFSPKG_OLD_VERSION": old_ver,
            "LFSPKG_NEW_VERSION": new_ver,
        }

        fail_stage = fail_stage or os.environ.get("LFSPKG_SIMULATE_UPGRADE_FAIL") or ""

        with tempfile.TemporaryDirectory(prefix=f"lfspkg-rb-{name}-{uuid.uuid4().hex[:6]}-") as tmp:
            tmp_path = Path(tmp)
            backup_dir = tmp_path / "backup"
            stage_dir = tmp_path / "stage"

            rel_paths = [f["rel_path"] for f in old_files] + [
                ensure_safe_relpath(f["path"]) for f in new_manifest["files"]
            ]
            snapshot = self._snapshot_paths(rel_paths, backup_dir)
            created_files: list[Path] = []
            created_dirs: list[Path] = []

            try:
                self._run_hook("pre_upgrade", new_manifest.get("hooks", {}), hook_env)
                extract_payload(archive_path, stage_dir)

                new_non_dir = {
                    ensure_safe_relpath(e["path"])
                    for e in new_manifest["files"]
                    if e["type"] != "dir"
                }
                for old_entry in old_files:
                    if old_entry["file_type"] != "dir" and old_entry["rel_path"] not in new_non_dir:
                        (self.paths.root / old_entry["rel_path"]).unlink(missing_ok=True)

                self._apply_staging(stage_dir, new_manifest["files"], created_files, created_dirs)
                if fail_stage == "after_apply":
                    raise TransactionError("Simulated mid-upgrade failure after file apply")

                self.db.save_installed(new_manifest, new_sha)
                if fail_stage == "after_db":
                    raise TransactionError("Simulated failure after database update")

                self._run_hook("post_upgrade", new_manifest.get("hooks", {}), hook_env)
                if fail_stage == "post_upgrade":
                    raise TransactionError("Simulated failure after post_upgrade")

                broken = self.check(name)
                if broken:
                    raise IntegrityError(f"Post-upgrade verification failed: {'; '.join(broken)}")

                self.db.log_history("upgrade", name, "OK", from_ver=old_ver, to_ver=new_ver)
                return new_manifest
            except Exception as exc:
                self._rollback_upgrade(
                    old_pkg,
                    old_files,
                    snapshot,
                    created_files,
                    created_dirs,
                    new_manifest["files"],
                )
                self.db.log_history(
                    "upgrade",
                    name,
                    "ROLLED_BACK",
                    from_ver=old_ver,
                    to_ver=new_ver,
                    detail=str(exc),
                )
                raise RollbackError(
                    f"Upgrade of {name} ({old_ver} -> {new_ver}) failed ({exc}); rolled back cleanly to {old_ver}"
                ) from exc

    def remove(self, name: str, force: bool = False) -> None:
        """Remove an installed package, deleting its owned non-shared files."""
        pkg = self.db.get_package(name)
        if not pkg:
            raise LfsPkgError(f"Package {name!r} is not installed")

        rdeps = self.db.reverse_depends(name)
        if rdeps and not force:
            raise ConflictError(
                f"Cannot remove {name}: required by installed package(s): {', '.join(rdeps)}"
            )

        ver_str = f"{pkg['version']}-{pkg['release']}"
        hook_env = {
            "LFSPKG_ROOT": str(self.paths.root),
            "LFSPKG_PKG_NAME": name,
            "LFSPKG_OLD_VERSION": ver_str,
        }
        self._run_hook("pre_remove", pkg.get("hooks", {}), hook_env)

        files = self.db.get_files(name)
        # Delete non-directories first, only if no other installed package owns the path
        for entry in files:
            if entry["file_type"] == "dir":
                continue
            rel = entry["rel_path"]
            others = [o for o in self.db.file_owners(rel) if o != name]
            if not others:
                (self.paths.root / rel).unlink(missing_ok=True)

        # Delete deepest empty owned directories that are not protected or shared
        dirs = sorted(
            [e["rel_path"] for e in files if e["file_type"] == "dir"],
            key=lambda p: p.count("/"),
            reverse=True,
        )
        for rel in dirs:
            if rel in PROTECTED_DIRS:
                continue
            others = [o for o in self.db.file_owners(rel) if o != name]
            if not others:
                try:
                    (self.paths.root / rel).rmdir()
                except OSError:
                    pass

        self.db.delete_package(name)
        self._run_hook("post_remove", pkg.get("hooks", {}), hook_env)
        self.db.log_history("remove", name, "OK", from_ver=ver_str)

    def check(self, name: str | None = None) -> list[str]:
        """Verify on-disk existence and SHA-256/symlink targets of installed packages."""
        targets = [self.db.get_package(name)] if name else self.db.list_packages()
        if name and targets[0] is None:
            raise LfsPkgError(f"Package {name!r} is not installed")

        problems: list[str] = []
        for pkg in targets:
            assert pkg is not None
            for f in self.db.get_files(pkg["name"]):
                rel = f["rel_path"]
                dst = self.paths.root / rel
                ftype = f["file_type"]
                if ftype == "dir":
                    if not dst.is_dir():
                        problems.append(f"{pkg['name']}: missing dir /{rel}")
                elif ftype == "symlink":
                    if not dst.is_symlink():
                        problems.append(f"{pkg['name']}: missing symlink /{rel}")
                    elif os.readlink(dst) != f["linkname"]:
                        problems.append(f"{pkg['name']}: symlink target changed for /{rel}")
                elif ftype == "file":
                    if not dst.is_file() or dst.is_symlink():
                        problems.append(f"{pkg['name']}: missing file /{rel}")
                    elif f["sha256"] and sha256_file(dst) != f["sha256"]:
                        problems.append(f"{pkg['name']}: SHA-256 mismatch for /{rel}")
        return problems
