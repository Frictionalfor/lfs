"""Command-line entrypoints for lfs-install and lfs-recover."""

import argparse
import getpass
import json
import os
import subprocess
import sys

from .disk import InstallerError, list_candidate_disks
from .install import run_install
from .recover import detect_system_status, repair_bootloader


def _interactive_install_args() -> argparse.Namespace:
    disks = list_candidate_disks()
    print("=== LFS Distro Interactive Installer ===")
    if disks:
        print("Available target disks:")
        for d in disks:
            print(f"  {d['name']}  ({d['size']})  {d['model']}")
    default_disk = disks[0]["name"] if disks else "/dev/vda"
    disk = input(f"Target disk [{default_disk}]: ").strip() or default_disk
    hostname = input("Hostname [lfs-distro]: ").strip() or "lfs-distro"
    username = input("Username [lfsuser]: ").strip() or "lfsuser"
    password = getpass.getpass("Password [lfs]: ") or "lfs"
    return argparse.Namespace(
        disk=disk,
        hostname=hostname,
        user=username,
        password=password,
        source_root=None,
        mount_dir="/mnt/install",
        yes=False,
    )


def main_install(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="lfs-install", description="Install LFS Distro from live ISO")
    parser.add_argument("--disk", help="Target disk device (e.g. /dev/vda, /dev/nvme0n1)")
    parser.add_argument("--hostname", default="lfs-distro")
    parser.add_argument("--user", default="lfsuser")
    parser.add_argument("--password", default="lfs")
    parser.add_argument("--source-root", help="Override rootfs source directory")
    parser.add_argument("--mount-dir", default="/mnt/install")
    parser.add_argument("--yes", action="store_true", help="Skip interactive confirmation prompt")
    args = parser.parse_args(argv)

    if not args.disk:
        args = _interactive_install_args()

    try:
        run_install(
            disk=args.disk,
            hostname=args.hostname,
            username=args.user,
            password=args.password,
            source_root=args.source_root,
            mount_dir=args.mount_dir,
            assume_yes=args.yes,
        )
        return 0
    except InstallerError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


def _interactive_recovery_menu() -> int:
    while True:
        print("\n=== LFS Distro Recovery Mode ===")
        print("  1) Detect existing installation & bootloader status")
        print("  2) Repair GRUB UEFI bootloader (auto-detect LFS-ROOT / LFS-EFI)")
        print("  3) Open interactive root recovery shell (/bin/bash)")
        print("  4) Reboot")
        print("  5) Power off")
        try:
            choice = input("Select [1-5]: ").strip()
        except EOFError:
            return 0
        if choice == "1":
            try:
                print(json.dumps(detect_system_status(), indent=2))
            except InstallerError as exc:
                print(f"ERROR: {exc}", file=sys.stderr)
        elif choice == "2":
            try:
                repair_bootloader()
            except InstallerError as exc:
                print(f"ERROR: {exc}", file=sys.stderr)
        elif choice == "3":
            subprocess.run(["/bin/bash", "-l"], check=False)
        elif choice == "4":
            sys.stdout.flush()
            os.execvp("systemctl", ["systemctl", "reboot"])
        elif choice == "5":
            sys.stdout.flush()
            os.execvp("systemctl", ["systemctl", "poweroff"])


def main_recover(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="lfs-recover", description="LFS Distro UEFI recovery tools")
    sub = parser.add_subparsers(dest="command")

    p_det = sub.add_parser("detect", help="Detect LFS root/EFI partitions and bootloader state")
    p_det.add_argument("--json", action="store_true")

    p_rep = sub.add_parser("repair-grub", help="Reinstall UEFI GRUB and regenerate grub.cfg")
    p_rep.add_argument("--disk", help="Target disk device (e.g. /dev/vda)")
    p_rep.add_argument("--root-part", help="Explicit root partition device")
    p_rep.add_argument("--efi-part", help="Explicit EFI system partition device")

    sub.add_parser("menu", help="Launch interactive recovery menu")
    args = parser.parse_args(argv)

    try:
        if args.command in (None, "menu"):
            return _interactive_recovery_menu()
        if args.command == "detect":
            status = detect_system_status()
            print(json.dumps(status, indent=2))
            return 0
        if args.command == "repair-grub":
            repair_bootloader(
                disk=args.disk,
                root_part=args.root_part,
                efi_part=args.efi_part,
            )
            return 0
        return 1
    except InstallerError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
