"""Unit and integration tests for lfspkg (crypto, archive, HTTP repo, 20+ pkg lifecycle, rollback)."""

import http.server
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

PKG_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PKG_ROOT))

from lfspkg.archive import build_package, read_manifest
from lfspkg.config import ConflictError, IntegrityError, Paths, RollbackError, SignatureError
from lfspkg.crypto import generate_keypair, sha256_file, sign_file, verify_file
from lfspkg.manager import PackageManager
from lfspkg.repo import build_repo_index


class _QuietHandler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, directory=None, **kwargs):
        super().__init__(*args, directory=directory, **kwargs)

    def log_message(self, format, *args):
        pass


class LfsPkgTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="lfspkg-test-")
        self.base = Path(self.tmp.name)
        self.root = self.base / "target-root"
        self.repo_dir = self.base / "repo"
        self.stage_dir = self.base / "stage"
        self.keys_dir = self.base / "signing-keys"

        self.root.mkdir(parents=True)
        self.repo_dir.mkdir(parents=True)
        self.stage_dir.mkdir(parents=True)
        self.keys_dir.mkdir(parents=True)

        self.priv = self.keys_dir / "repo.priv.pem"
        self.pub = self.keys_dir / "repo.pub"
        generate_keypair(self.priv, self.pub)

        target_keys = Paths.from_root(self.root).keys_dir
        target_keys.mkdir(parents=True, exist_ok=True)
        (target_keys / "repo.pub").write_text(self.pub.read_text(encoding="utf-8"), encoding="utf-8")

        self.mgr = PackageManager(self.root)

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def _make_pkg(
        self,
        name: str,
        version: str,
        release: int = 1,
        files: dict[str, str] | None = None,
        symlinks: dict[str, str] | None = None,
        depends: list[str] | None = None,
        hooks: dict[str, str] | None = None,
        sign: bool = True,
        priv_key: Path | None = None,
        out_dir: Path | None = None,
    ) -> Path:
        st = self.stage_dir / f"{name}-{version}-{release}"
        st.mkdir(parents=True, exist_ok=True)
        for rel, content in (files or {f"usr/bin/{name}": f"#!/bin/sh\necho {name}-{version}-{release}\n"}).items():
            p = st / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(content, encoding="utf-8")
            p.chmod(0o755 if rel.startswith("usr/bin/") else 0o644)
        for rel, target in (symlinks or {}).items():
            p = st / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            if p.exists() or p.is_symlink():
                p.unlink()
            os.symlink(target, p)

        pkg_path = build_package(
            st,
            name=name,
            version=version,
            release=release,
            description=f"Test package {name}",
            depends=depends,
            hooks=hooks,
            out_dir=out_dir or self.repo_dir,
        )
        if sign:
            sign_file(pkg_path, priv_key or self.priv)
        return pkg_path

    def test_signature_rejects_unsigned_tampered_and_untrusted(self) -> None:
        unsigned = self._make_pkg("hello", "1.0", sign=False)
        with self.assertRaises(SignatureError):
            self.mgr.install(str(unsigned))
        self.assertIsNone(self.mgr.db.get_package("hello"))
        self.assertFalse((self.root / "usr/bin/hello").exists())

        signed = self._make_pkg("signedpkg", "1.0", sign=True)
        # Tamper a byte in the signed archive
        raw = bytearray(signed.read_bytes())
        raw[10] ^= 0xFF
        tampered = self.base / "tampered.lfspkg"
        tampered.write_bytes(bytes(raw))
        (self.base / "tampered.lfspkg.sig").write_bytes((Path(f"{signed}.sig")).read_bytes())
        with self.assertRaises(SignatureError):
            self.mgr.install(str(tampered))

        # Untrusted signer key
        rogue_priv = self.keys_dir / "rogue.priv.pem"
        rogue_pub = self.keys_dir / "rogue.pub"
        generate_keypair(rogue_priv, rogue_pub)
        rogue_pkg = self._make_pkg("rogue", "1.0", sign=True, priv_key=rogue_priv)
        with self.assertRaises(SignatureError):
            self.mgr.install(str(rogue_pkg))

    def test_rejects_unsigned_and_tampered_repo_metadata(self) -> None:
        self._make_pkg("alpha", "1.0", sign=True)
        build_repo_index(self.repo_dir, self.priv)

        repo_conf = Paths.from_root(self.root).repos_conf
        repo_conf.parent.mkdir(parents=True, exist_ok=True)
        repo_conf.write_text(f"{self.repo_dir.as_uri()}\n", encoding="utf-8")

        # Valid signed index succeeds
        count = self.mgr.update_repos()
        self.assertEqual(count, 1)

        # Delete repo.json.sig -> rejected
        sig = self.repo_dir / "repo.json.sig"
        saved_sig = sig.read_bytes()
        sig.unlink()
        with self.assertRaises(SignatureError):
            self.mgr.update_repos()

        # Tamper repo.json with old sig -> rejected
        sig.write_bytes(saved_sig)
        idx = self.repo_dir / "repo.json"
        data = json.loads(idx.read_text(encoding="utf-8"))
        data["packages"][0]["version"] = "9.9.9"
        idx.write_text(json.dumps(data), encoding="utf-8")
        with self.assertRaises(SignatureError):
            self.mgr.update_repos()

    def test_failed_upgrade_rollback_restores_exact_state(self) -> None:
        v1 = self._make_pkg(
            "demo",
            "1.0",
            release=1,
            files={
                "usr/bin/demo": "v1-binary\n",
                "etc/demo.conf": "mode=v1\n",
                "usr/share/demo/old-only.txt": "keep-on-rollback\n",
            },
            symlinks={"usr/bin/demo-link": "demo"},
        )
        self.mgr.install(str(v1))
        old_sha = sha256_file(self.root / "usr/bin/demo")

        # 1. Fail via real non-zero post_upgrade hook
        v2_bad_hook = self._make_pkg(
            "demo",
            "2.0",
            release=1,
            files={
                "usr/bin/demo": "v2-broken-binary\n",
                "etc/demo.conf": "mode=v2\n",
                "usr/share/demo/new-only.txt": "must-disappear\n",
            },
            symlinks={"usr/bin/demo-link": "other"},
            hooks={"post_upgrade": "echo simulated failure >&2; exit 42"},
        )
        with self.assertRaises(RollbackError):
            self.mgr.upgrade(str(v2_bad_hook))

        self.assertEqual((self.root / "usr/bin/demo").read_text(), "v1-binary\n")
        self.assertEqual(sha256_file(self.root / "usr/bin/demo"), old_sha)
        self.assertEqual((self.root / "etc/demo.conf").read_text(), "mode=v1\n")
        self.assertEqual((self.root / "usr/share/demo/old-only.txt").read_text(), "keep-on-rollback\n")
        self.assertFalse((self.root / "usr/share/demo/new-only.txt").exists())
        self.assertEqual(os.readlink(self.root / "usr/bin/demo-link"), "demo")

        pkg_rec = self.mgr.db.get_package("demo")
        self.assertIsNotNone(pkg_rec)
        self.assertEqual(pkg_rec["version"], "1.0")
        self.assertEqual(self.mgr.check("demo"), [])

        # 2. Fail mid-apply before DB commit
        v2_mid_fail = self._make_pkg(
            "demo",
            "2.1",
            release=1,
            files={"usr/bin/demo": "v2.1-binary\n"},
        )
        with self.assertRaises(RollbackError):
            self.mgr.upgrade(str(v2_mid_fail), fail_stage="after_apply")
        self.assertEqual((self.root / "usr/bin/demo").read_text(), "v1-binary\n")
        self.assertEqual(self.mgr.db.get_package("demo")["version"], "1.0")
        self.assertEqual(self.mgr.check("demo"), [])

        hist = self.mgr.db.get_history(limit=10)
        self.assertTrue(any(h["action"] == "upgrade" and h["status"] == "ROLLED_BACK" for h in hist))

    def test_22_packages_http_install_upgrade_remove_and_conflicts(self) -> None:
        names = [f"app-{i:02d}" for i in range(1, 23)]
        for i, name in enumerate(names):
            deps = [names[i - 1]] if i == 5 else []
            self._make_pkg(name, "1.0", release=1, depends=deps)
        build_repo_index(self.repo_dir, self.priv)

        handler = lambda *a, **kw: _QuietHandler(*a, directory=str(self.repo_dir), **kw)
        httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        port = httpd.server_address[1]
        thread = threading.Thread(target=httpd.serve_forever, daemon=True)
        thread.start()

        try:
            repo_conf = Paths.from_root(self.root).repos_conf
            repo_conf.parent.mkdir(parents=True, exist_ok=True)
            repo_conf.write_text(f"http://127.0.0.1:{port}\n", encoding="utf-8")

            self.assertEqual(self.mgr.update_repos(), 22)
            for name in names:
                if not self.mgr.db.get_package(name):
                    self.mgr.install(name)
            self.assertEqual(len(self.mgr.db.list_packages()), 22)
            self.assertEqual(self.mgr.check(), [])

            # Dependency protection on remove
            with self.assertRaises(ConflictError):
                self.mgr.remove(names[4])

            # Publish v2 upgrades for all 22 packages
            for name in names:
                self._make_pkg(
                    name,
                    "2.0",
                    release=1,
                    files={
                        f"usr/bin/{name}": f"#!/bin/sh\necho {name}-2.0-1\n",
                        f"usr/share/{name}/NOTES": f"upgraded {name} to 2.0\n",
                    },
                )
            build_repo_index(self.repo_dir, self.priv)
            self.mgr.update_repos()
            for name in names:
                self.mgr.upgrade(name)
            self.assertEqual(self.mgr.check(), [])
            for name in names:
                self.assertEqual(self.mgr.db.get_package(name)["version"], "2.0")
                self.assertIn("2.0", (self.root / f"usr/bin/{name}").read_text())

            # File conflict between different packages rejected
            conflict_pkg = self._make_pkg(
                "collider",
                "1.0",
                files={"usr/bin/app-01": "hijack\n"},
                out_dir=self.base / "extra",
            )
            with self.assertRaises(ConflictError):
                self.mgr.install(str(conflict_pkg))

            # Clean remove of all 22 packages
            for name in reversed(names):
                self.mgr.remove(name)
            self.assertEqual(self.mgr.db.list_packages(), [])
            for name in names:
                self.assertFalse((self.root / f"usr/bin/{name}").exists())
        finally:
            httpd.shutdown()
            httpd.server_close()

    def test_cli_entrypoint_smoke(self) -> None:
        cli_inv = PKG_ROOT / "bin/inv"
        cli_compat = PKG_ROOT / "bin/lfspkg"
        pkg = self._make_pkg("cliapp", "1.2", release=1, sign=True)
        res = subprocess.run(
            [sys.executable, str(cli_inv), "install", "--root", str(self.root), str(pkg)],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        res_chk = subprocess.run(
            [sys.executable, str(cli_compat), "check", "--root", str(self.root)],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(res_chk.returncode, 0, res_chk.stdout + res_chk.stderr)


if __name__ == "__main__":
    unittest.main()
