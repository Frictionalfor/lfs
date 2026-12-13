"""Ed25519 signing, verification, and SHA-256 hashing via OpenSSL."""

import hashlib
import subprocess
from pathlib import Path

from .config import IntegrityError, SignatureError


def sha256_file(path: str | Path) -> str:
    """Compute hex SHA-256 digest of a file."""
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        while chunk := fh.read(65536):
            h.update(chunk)
    return h.hexdigest()


def generate_keypair(priv_path: str | Path, pub_path: str | Path) -> None:
    """Generate an Ed25519 private/public PEM keypair."""
    priv = Path(priv_path)
    pub = Path(pub_path)
    priv.parent.mkdir(parents=True, exist_ok=True)
    pub.parent.mkdir(parents=True, exist_ok=True)

    res = subprocess.run(
        ["openssl", "genpkey", "-algorithm", "ed25519", "-out", str(priv)],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        raise SignatureError(f"Failed to generate Ed25519 private key: {res.stderr.strip()}")
    priv.chmod(0o600)

    res = subprocess.run(
        ["openssl", "pkey", "-in", str(priv), "-pubout", "-out", str(pub)],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        raise SignatureError(f"Failed to derive Ed25519 public key: {res.stderr.strip()}")
    pub.chmod(0o644)


def sign_file(target_path: str | Path, priv_key: str | Path, sig_path: str | Path | None = None) -> Path:
    """Create a detached Ed25519 signature (<target>.sig) for a file."""
    target = Path(target_path)
    priv = Path(priv_key)
    sig = Path(sig_path) if sig_path else Path(f"{target}.sig")
    if not target.is_file():
        raise IntegrityError(f"Cannot sign missing file: {target}")
    if not priv.is_file():
        raise SignatureError(f"Private signing key not found: {priv}")

    res = subprocess.run(
        [
            "openssl",
            "pkeyutl",
            "-sign",
            "-inkey",
            str(priv),
            "-rawin",
            "-in",
            str(target),
            "-out",
            str(sig),
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0 or not sig.is_file() or sig.stat().st_size == 0:
        raise SignatureError(f"Signing failed for {target}: {res.stderr.strip()}")
    return sig


def verify_file(
    target_path: str | Path,
    keys_dir: str | Path,
    sig_path: str | Path | None = None,
) -> Path:
    """Verify a detached Ed25519 signature against trusted *.pub keys in keys_dir.

    Returns the public key path that verified the signature. Raises SignatureError
    if the file is unsigned, has an empty signature, no trusted keys exist, or no
    trusted key matches.
    """
    target = Path(target_path)
    sig = Path(sig_path) if sig_path else Path(f"{target}.sig")
    kdir = Path(keys_dir)

    if not target.is_file():
        raise IntegrityError(f"Target file missing: {target}")
    if not sig.is_file() or sig.stat().st_size == 0:
        raise SignatureError(f"Unsigned artifact rejected (missing signature): {sig}")
    if not kdir.is_dir():
        raise SignatureError(f"Trusted key directory missing: {kdir}")

    pub_keys = sorted(p for p in kdir.iterdir() if p.is_file() and p.suffix == ".pub")
    if not pub_keys:
        raise SignatureError(f"No trusted public keys (*.pub) configured in {kdir}")

    for pub in pub_keys:
        res = subprocess.run(
            [
                "openssl",
                "pkeyutl",
                "-verify",
                "-pubin",
                "-inkey",
                str(pub),
                "-rawin",
                "-in",
                str(target),
                "-sigfile",
                str(sig),
            ],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode == 0:
            return pub

    raise SignatureError(f"Signature verification failed for {target.name}: untrusted or invalid signature")
