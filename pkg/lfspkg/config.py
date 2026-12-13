"""Path configuration and error types for lfspkg."""

from dataclasses import dataclass
from pathlib import Path


class LfsPkgError(Exception):
    """Base exception for all lfspkg operations."""


class SignatureError(LfsPkgError):
    """Raised when cryptographic signature verification fails or a signature is missing."""


class IntegrityError(LfsPkgError):
    """Raised when archive hashes, manifests, or installed files fail checks."""


class ConflictError(LfsPkgError):
    """Raised when package dependencies or file ownership conflict."""


class TransactionError(LfsPkgError):
    """Raised when an install, remove, or upgrade fails."""


class RollbackError(TransactionError):
    """Raised after a failed upgrade is rolled back to its previous state."""


@dataclass(frozen=True)
class Paths:
    """Resolved filesystem paths under a target root directory."""

    root: Path

    @classmethod
    def from_root(cls, root: str | Path = "/") -> "Paths":
        return cls(root=Path(root).resolve())

    @property
    def db_path(self) -> Path:
        return self.root / "var/lib/lfspkg/db.sqlite"

    @property
    def state_dir(self) -> Path:
        return self.root / "var/lib/lfspkg"

    @property
    def cache_dir(self) -> Path:
        return self.root / "var/cache/lfspkg"

    @property
    def keys_dir(self) -> Path:
        return self.root / "etc/lfspkg/keys"

    @property
    def repos_conf(self) -> Path:
        return self.root / "etc/lfspkg/repos.conf"

    @property
    def repo_dir(self) -> Path:
        return self.root / "var/cache/lfspkg/repo"


def ensure_safe_relpath(raw_path: str) -> str:
    """Validate and normalize a relative archive/manifest path without leading slash."""
    if not raw_path or "\x00" in raw_path:
        raise IntegrityError(f"Invalid empty or null path: {raw_path!r}")
    norm = raw_path.lstrip("/")
    if not norm:
        return "."
    parts = norm.split("/")
    if any(p in ("", ".", "..") for p in parts):
        raise IntegrityError(f"Unsafe path traversal component in {raw_path!r}")
    return "/".join(parts)
