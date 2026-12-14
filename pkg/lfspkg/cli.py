"""Command-line interface for lfspkg."""

import argparse
import functools
import http.server
import json
import signal
import sys
from pathlib import Path

from .archive import build_package, read_manifest
from .config import LfsPkgError
from .crypto import generate_keypair, sign_file
from .manager import PackageManager
from .repo import build_repo_index


def _add_common_flags(parser: argparse.ArgumentParser) -> None:
    parser.add_argument(
        "--root",
        default="/",
        help="Target filesystem root directory (default: /)",
    )


def _print_json(data: object) -> None:
    print(json.dumps(data, indent=2, sort_keys=True))


def cmd_keygen(args: argparse.Namespace) -> int:
    generate_keypair(args.priv, args.pub)
    print(f"Generated Ed25519 keypair: priv={args.priv} pub={args.pub}")
    return 0


def cmd_pack(args: argparse.Namespace) -> int:
    hooks = {}
    if args.hooks_file:
        hooks = json.loads(Path(args.hooks_file).read_text(encoding="utf-8"))
    out = build_package(
        stage_dir=args.stage,
        name=args.name,
        version=args.version,
        release=args.release,
        arch=args.arch,
        description=args.description,
        depends=args.depends,
        hooks=hooks,
        out_dir=args.out_dir,
        out_path=args.out_file,
    )
    if args.priv_key:
        sig = sign_file(out, args.priv_key)
        print(f"Built & signed package: {out} (+ {sig.name})")
    else:
        print(f"Built unsigned package: {out}")
    return 0


def cmd_sign(args: argparse.Namespace) -> int:
    sig = sign_file(args.file, args.priv_key, args.sig)
    print(f"Signed: {args.file} -> {sig}")
    return 0


def cmd_repo_index(args: argparse.Namespace) -> int:
    idx = build_repo_index(args.repo_dir, args.priv_key, sign_missing=args.sign_missing)
    print(f"Indexed & signed repository: {idx}")
    return 0


def cmd_verify(args: argparse.Namespace) -> int:
    mgr = PackageManager(args.root)
    pub = mgr.verify_package(args.file)
    print(f"Verified {args.file} with key {pub.name}")
    return 0


def cmd_update(args: argparse.Namespace) -> int:
    mgr = PackageManager(args.root)
    urls = [args.repo] if args.repo else None
    count = mgr.update_repos(urls)
    print(f"Synced {count} package entries")
    return 0


def cmd_install(args: argparse.Namespace) -> int:
    mgr = PackageManager(args.root)
    for target in args.targets:
        m = mgr.install(target, overwrite_unowned=args.overwrite)
        print(f"Installed {m['name']} {m['version']}-{m['release']}")
    return 0


def cmd_upgrade(args: argparse.Namespace) -> int:
    mgr = PackageManager(args.root)
    targets = args.targets
    if not targets:
        targets = [p["name"] for p in mgr.db.list_packages()]
    for target in targets:
        m = mgr.upgrade(target, allow_downgrade=args.allow_downgrade)
        print(f"Upgraded {m['name']} -> {m['version']}-{m['release']}")
    return 0


def cmd_remove(args: argparse.Namespace) -> int:
    mgr = PackageManager(args.root)
    for name in args.names:
        mgr.remove(name, force=args.force)
        print(f"Removed {name}")
    return 0


def cmd_list(args: argparse.Namespace) -> int:
    mgr = PackageManager(args.root)
    if args.available:
        rows = mgr.db.get_repo_packages()
        if args.json:
            _print_json(rows)
        else:
            for r in rows:
                print(f"{r['name']:24s} {r['version']}-{r['release']:<4d} {r['arch']:8s} {r['repo_url']}")
    else:
        rows = mgr.db.list_packages()
        if args.json:
            _print_json(rows)
        else:
            for r in rows:
                print(f"{r['name']:24s} {r['version']}-{r['release']:<4d} {r['arch']:8s} {r['description']}")
    return 0


def cmd_info(args: argparse.Namespace) -> int:
    p = Path(args.target)
    if p.is_file():
        _print_json(read_manifest(p))
        return 0
    mgr = PackageManager(args.root)
    installed = mgr.db.get_package(args.target)
    if installed:
        _print_json(installed)
        return 0
    repo_rows = mgr.db.get_repo_packages(args.target)
    if repo_rows:
        _print_json(repo_rows)
        return 0
    raise LfsPkgError(f"No package info found for {args.target!r}")


def cmd_check(args: argparse.Namespace) -> int:
    mgr = PackageManager(args.root)
    problems = mgr.check(args.name)
    if problems:
        for line in problems:
            print(f"ERROR: {line}", file=sys.stderr)
        return 1
    scope = args.name or "all installed packages"
    print(f"OK: verified {scope}")
    return 0


def cmd_history(args: argparse.Namespace) -> int:
    mgr = PackageManager(args.root)
    rows = mgr.db.get_history(limit=args.limit)
    if args.json:
        _print_json(rows)
    else:
        for r in rows:
            ver = f"{r['from_ver'] or '-'} -> {r['to_ver'] or '-'}"
            print(f"{r['timestamp']}  {r['action']:8s}  {r['pkg_name']:20s}  {r['status']:11s}  {ver}  {r['detail']}")
    return 0


class _QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format: str, *args: object) -> None:
        pass


class _RepoHTTPServer(http.server.ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True


def _raise_keyboard_interrupt(_signum: int, _frame: object) -> None:
    raise KeyboardInterrupt()


def cmd_serve(args: argparse.Namespace) -> int:
    repo_dir = Path(args.repo_dir).resolve()
    handler = functools.partial(_QuietHandler, directory=str(repo_dir))
    server = _RepoHTTPServer((args.bind, args.port), handler)
    prev_term = signal.signal(signal.SIGTERM, _raise_keyboard_interrupt)
    print(f"Serving {repo_dir} on http://{args.bind}:{server.server_address[1]}", flush=True)
    try:
        server.serve_forever(poll_interval=0.2)
    except KeyboardInterrupt:
        pass
    finally:
        signal.signal(signal.SIGTERM, prev_term)
        server.server_close()
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="inv", description="Inator Inventory (inv) signed package manager")
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("keygen", help="Generate Ed25519 signing keypair")
    p.add_argument("--priv", required=True, help="Private key PEM output path")
    p.add_argument("--pub", required=True, help="Public key PEM output path")
    p.set_defaults(func=cmd_keygen)

    p = sub.add_parser("pack", help="Pack a DESTDIR stage tree into a .lfspkg archive")
    p.add_argument("--stage", required=True, help="Staged DESTDIR directory")
    p.add_argument("--name", required=True)
    p.add_argument("--version", required=True)
    p.add_argument("--release", type=int, default=1)
    p.add_argument("--arch", default="x86_64")
    p.add_argument("--description", default="")
    p.add_argument("--depends", nargs="*", default=[])
    p.add_argument("--hooks-file", help="JSON file mapping lifecycle hooks to shell snippets")
    p.add_argument("--out-dir", default=".")
    p.add_argument("--out-file")
    p.add_argument("--priv-key", help="Optional private key to also sign the created package")
    p.set_defaults(func=cmd_pack)

    p = sub.add_parser("sign", help="Create detached Ed25519 signature (.sig)")
    p.add_argument("file", help="Target file (.lfspkg or repo.json)")
    p.add_argument("--priv-key", required=True)
    p.add_argument("--sig")
    p.set_defaults(func=cmd_sign)

    p = sub.add_parser("repo-index", help="Build and sign repo.json in a package directory")
    p.add_argument("repo_dir")
    p.add_argument("--priv-key", required=True)
    p.add_argument("--sign-missing", action="store_true")
    p.set_defaults(func=cmd_repo_index)

    p = sub.add_parser("verify", help="Verify package signature against trusted keys")
    _add_common_flags(p)
    p.add_argument("file")
    p.set_defaults(func=cmd_verify)

    p = sub.add_parser("update", help="Sync and verify configured repository metadata")
    _add_common_flags(p)
    p.add_argument("--repo", help="Optional explicit repo URL instead of repos.conf")
    p.set_defaults(func=cmd_update)

    p = sub.add_parser("install", help="Install signed package file(s) or repo package(s)")
    _add_common_flags(p)
    p.add_argument("--overwrite", action="store_true", help="Adopt pre-existing unowned files")
    p.add_argument("targets", nargs="+")
    p.set_defaults(func=cmd_install)

    p = sub.add_parser("upgrade", help="Atomically upgrade installed package(s) with rollback")
    _add_common_flags(p)
    p.add_argument("--allow-downgrade", action="store_true")
    p.add_argument("targets", nargs="*")
    p.set_defaults(func=cmd_upgrade)

    p = sub.add_parser("remove", help="Remove installed package(s)")
    _add_common_flags(p)
    p.add_argument("--force", action="store_true", help="Ignore reverse dependencies")
    p.add_argument("names", nargs="+")
    p.set_defaults(func=cmd_remove)

    p = sub.add_parser("list", help="List installed or available repo packages")
    _add_common_flags(p)
    p.add_argument("--available", action="store_true")
    p.add_argument("--json", action="store_true")
    p.set_defaults(func=cmd_list)

    p = sub.add_parser("info", help="Show manifest or DB info for a package")
    _add_common_flags(p)
    p.add_argument("target")
    p.set_defaults(func=cmd_info)

    p = sub.add_parser("check", help="Verify installed files against recorded SHA-256 hashes")
    _add_common_flags(p)
    p.add_argument("name", nargs="?")
    p.set_defaults(func=cmd_check)

    p = sub.add_parser("history", help="Show package transaction history")
    _add_common_flags(p)
    p.add_argument("--limit", type=int, default=50)
    p.add_argument("--json", action="store_true")
    p.set_defaults(func=cmd_history)

    p = sub.add_parser("serve", help="Serve a package repository over HTTP")
    p.add_argument("repo_dir")
    p.add_argument("--bind", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8088)
    p.set_defaults(func=cmd_serve)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return args.func(args)
    except LfsPkgError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
