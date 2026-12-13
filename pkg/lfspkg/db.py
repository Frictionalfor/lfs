"""SQLite state database tracking installed packages, files, repos, and history."""

from contextlib import contextmanager
import json
import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterator


SCHEMA = """
CREATE TABLE IF NOT EXISTS packages (
    name TEXT PRIMARY KEY,
    version TEXT NOT NULL,
    release INTEGER NOT NULL,
    arch TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    depends TEXT NOT NULL DEFAULT '[]',
    hooks TEXT NOT NULL DEFAULT '{}',
    sha256 TEXT NOT NULL,
    installed_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS files (
    pkg_name TEXT NOT NULL,
    rel_path TEXT NOT NULL,
    file_type TEXT NOT NULL,
    sha256 TEXT,
    mode INTEGER NOT NULL,
    linkname TEXT,
    PRIMARY KEY (pkg_name, rel_path),
    FOREIGN KEY (pkg_name) REFERENCES packages(name) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_files_path ON files(rel_path);

CREATE TABLE IF NOT EXISTS repo_index (
    name TEXT NOT NULL,
    version TEXT NOT NULL,
    release INTEGER NOT NULL,
    arch TEXT NOT NULL,
    filename TEXT NOT NULL,
    sha256 TEXT NOT NULL,
    size INTEGER NOT NULL DEFAULT 0,
    description TEXT NOT NULL DEFAULT '',
    depends TEXT NOT NULL DEFAULT '[]',
    repo_url TEXT NOT NULL,
    PRIMARY KEY (name, version, release, arch)
);

CREATE TABLE IF NOT EXISTS history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    timestamp TEXT NOT NULL,
    action TEXT NOT NULL,
    pkg_name TEXT NOT NULL,
    from_ver TEXT,
    to_ver TEXT,
    status TEXT NOT NULL,
    detail TEXT NOT NULL DEFAULT ''
);
"""


def utc_now() -> str:
    """Return current UTC timestamp in ISO-8601 format."""
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


class PackageDB:
    """Transactional SQLite wrapper for package metadata and ownership."""

    def __init__(self, db_path: str | Path) -> None:
        self.db_path = Path(db_path)
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._init_schema()

    @contextmanager
    def _connect(self) -> Iterator[sqlite3.Connection]:
        conn = sqlite3.connect(self.db_path)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA foreign_keys = ON")
        try:
            with conn:
                yield conn
        finally:
            conn.close()

    def _init_schema(self) -> None:
        with self._connect() as conn:
            conn.executescript(SCHEMA)

    def get_package(self, name: str) -> dict[str, Any] | None:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM packages WHERE name = ?", (name,)).fetchone()
        if not row:
            return None
        return self._row_to_pkg(row)

    def list_packages(self) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM packages ORDER BY name ASC").fetchall()
        return [self._row_to_pkg(r) for r in rows]

    @staticmethod
    def _row_to_pkg(row: sqlite3.Row) -> dict[str, Any]:
        return {
            "name": row["name"],
            "version": row["version"],
            "release": row["release"],
            "arch": row["arch"],
            "description": row["description"],
            "depends": json.loads(row["depends"]),
            "hooks": json.loads(row["hooks"]),
            "sha256": row["sha256"],
            "installed_at": row["installed_at"],
        }

    def get_files(self, pkg_name: str) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT rel_path, file_type, sha256, mode, linkname FROM files WHERE pkg_name = ? ORDER BY rel_path",
                (pkg_name,),
            ).fetchall()
        return [dict(r) for r in rows]

    def file_owners(self, rel_path: str) -> list[str]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT pkg_name FROM files WHERE rel_path = ? ORDER BY pkg_name",
                (rel_path,),
            ).fetchall()
        return [r["pkg_name"] for r in rows]

    def reverse_depends(self, target_name: str) -> list[str]:
        """Return installed packages whose declared dependencies include target_name."""
        rdeps: list[str] = []
        for pkg in self.list_packages():
            if pkg["name"] != target_name and target_name in pkg["depends"]:
                rdeps.append(pkg["name"])
        return rdeps

    def save_installed(self, manifest: dict[str, Any], pkg_sha256: str) -> None:
        """Insert or replace installed package record and its owned file entries."""
        with self._connect() as conn:
            conn.execute("DELETE FROM packages WHERE name = ?", (manifest["name"],))
            conn.execute(
                """
                INSERT INTO packages (name, version, release, arch, description, depends, hooks, sha256, installed_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    manifest["name"],
                    str(manifest["version"]),
                    int(manifest["release"]),
                    manifest["arch"],
                    manifest.get("description", ""),
                    json.dumps(manifest.get("depends", [])),
                    json.dumps(manifest.get("hooks", {})),
                    pkg_sha256,
                    utc_now(),
                ),
            )
            conn.executemany(
                """
                INSERT INTO files (pkg_name, rel_path, file_type, sha256, mode, linkname)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                [
                    (
                        manifest["name"],
                        f["path"],
                        f["type"],
                        f.get("sha256"),
                        int(f.get("mode", 0o644)),
                        f.get("linkname"),
                    )
                    for f in manifest["files"]
                ],
            )

    def delete_package(self, name: str) -> None:
        with self._connect() as conn:
            conn.execute("DELETE FROM packages WHERE name = ?", (name,))

    def replace_repo_index(self, repo_url: str, packages: list[dict[str, Any]]) -> None:
        with self._connect() as conn:
            conn.execute("DELETE FROM repo_index WHERE repo_url = ?", (repo_url,))
            conn.executemany(
                """
                INSERT OR REPLACE INTO repo_index
                (name, version, release, arch, filename, sha256, size, description, depends, repo_url)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                [
                    (
                        p["name"],
                        str(p["version"]),
                        int(p["release"]),
                        p["arch"],
                        p["filename"],
                        p["sha256"],
                        int(p.get("size", 0)),
                        p.get("description", ""),
                        json.dumps(p.get("depends", [])),
                        repo_url,
                    )
                    for p in packages
                ],
            )

    def get_repo_packages(self, name: str | None = None) -> list[dict[str, Any]]:
        with self._connect() as conn:
            if name:
                rows = conn.execute(
                    "SELECT * FROM repo_index WHERE name = ? ORDER BY name, release",
                    (name,),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM repo_index ORDER BY name, release"
                ).fetchall()
        out = []
        for r in rows:
            item = dict(r)
            item["depends"] = json.loads(item["depends"])
            out.append(item)
        return out

    def log_history(
        self,
        action: str,
        pkg_name: str,
        status: str,
        from_ver: str | None = None,
        to_ver: str | None = None,
        detail: str = "",
    ) -> None:
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO history (timestamp, action, pkg_name, from_ver, to_ver, status, detail)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (utc_now(), action, pkg_name, from_ver, to_ver, status, detail),
            )

    def get_history(self, limit: int = 100) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM history ORDER BY id DESC LIMIT ?",
                (limit,),
            ).fetchall()
        return [dict(r) for r in rows]
