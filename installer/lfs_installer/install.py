"""System installer: partitioning, base rootfs copy, user setup, and UEFI GRUB."""

import shutil
import subprocess
from contextlib import ExitStack
from pathlib import Path

from .disk import (
    InstallerError,
    PartitionLayout,
    list_candidate_disks,
    partition_and_format,
    render_fstab,
    render_grub_cfg,
    run_cmd,
)

EXCLUDED_TOP_DIRS = (
    "./.live",
    "./dev",
    "./proc",
    "./sys",
    "./run",
    "./tmp",
    "./mnt",
    "./sources",
    "./boot/efi",
    "./var/tmp",
)


def detect_source_root(explicit: str | None = None) -> Path:
    """Select clean source rootfs directory (preferring live SquashFS mount)."""
    import time
    if explicit:
        p = Path(explicit)
        if not p.is_dir():
            raise InstallerError(f"Source root does not exist: {explicit}")
        return p
    # Retry loop for potential mount --move race condition
    # (initrd moves /run/live/rootfs -> /.live/rootfs via mount --move)
    for _ in range(10):
        for candidate in ("/.live/rootfs", "/run/live/rootfs"):
            live_ro = Path(candidate)
            if live_ro.is_dir() and (live_ro / "usr/bin").is_dir():
                return live_ro
        time.sleep(0.2)
    return Path("/")


def detect_kernel_image(root_dir: Path) -> str:
    """Locate /boot/vmlinuz-* path relative to target root."""
    boot_dir = root_dir / "boot"
    candidates = sorted(boot_dir.glob("vmlinuz-*"))
    if not candidates:
        raise InstallerError(f"No vmlinuz-* kernel image found in {boot_dir}")
    return f"/boot/{candidates[-1].name}"


def copy_rootfs(source_root: Path, target_mount: Path) -> None:
    """Copy clean base rootfs into target_mount preserving UIDs, links, and setuid modes."""
    for d in ("dev", "proc", "sys", "run", "tmp", "mnt", "boot/efi"):
        (target_mount / d).mkdir(parents=True, exist_ok=True)
    os_chmod_safe(target_mount / "tmp", 0o1777)

    tar_out_cmd = ["tar", "--numeric-owner", "--one-file-system", "-C", str(source_root)]
    for excl in EXCLUDED_TOP_DIRS:
        tar_out_cmd.extend(["--exclude", excl])
    tar_out_cmd.extend(["-cf", "-", "."])

    tar_in_cmd = ["tar", "--numeric-owner", "-C", str(target_mount), "-xpf", "-"]
    p1 = subprocess.Popen(tar_out_cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    p2 = subprocess.Popen(tar_in_cmd, stdin=p1.stdout, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    assert p1.stdout is not None
    p1.stdout.close()
    _, err2 = p2.communicate()
    _, err1 = p1.communicate()
    if p1.returncode != 0:
        raise InstallerError(f"tar read from {source_root} failed: {err1.decode(errors='replace')}")
    if p2.returncode != 0:
        raise InstallerError(f"tar extract to {target_mount} failed: {err2.decode(errors='replace')}")


def os_chmod_safe(path: Path, mode: int) -> None:
    path.mkdir(parents=True, exist_ok=True)
    path.chmod(mode)


def configure_system(
    target_mount: Path,
    layout: PartitionLayout,
    hostname: str,
    username: str,
    password: str,
) -> None:
    """Write fstab, hostname/hosts, machine-id, and user credentials inside target_mount."""
    etc = target_mount / "etc"
    etc.mkdir(parents=True, exist_ok=True)
    (etc / "fstab").write_text(
        render_fstab(layout.efi_partuuid, layout.swap_partuuid, layout.root_partuuid),
        encoding="utf-8",
    )
    (etc / "hostname").write_text(f"{hostname}\n", encoding="utf-8")

    hosts_path = etc / "hosts"
    hosts_lines = [
        "127.0.0.1 localhost",
        f"127.0.1.1 {hostname}",
        "::1       localhost ip6-localhost ip6-loopback",
    ]
    hosts_path.write_text("\n".join(hosts_lines) + "\n", encoding="utf-8")

    machine_id = etc / "machine-id"
    machine_id.unlink(missing_ok=True)
    run_cmd(["systemd-machine-id-setup", f"--root={target_mount}"], check=False)

    # Configure target user via chroot
    chk = subprocess.run(
        ["chroot", str(target_mount), "/usr/bin/id", username],
        capture_output=True,
        check=False,
    )
    if chk.returncode != 0:
        run_cmd([
            "chroot", str(target_mount),
            "/usr/sbin/useradd", "-m", "-G", "wheel,seat", "-s", "/bin/bash", username,
        ])
        # Copy Labwc desktop defaults from skeleton if present
        skel_lfs = target_mount / "home/lfsuser"
        new_home = target_mount / "home" / username
        for rel in (".bash_profile", ".config"):
            src = skel_lfs / rel
            dst = new_home / rel
            if src.exists() and not dst.exists():
                if src.is_dir():
                    shutil.copytree(src, dst)
                else:
                    shutil.copy2(src, dst)
        run_cmd(["chroot", str(target_mount), "/usr/bin/chown", "-R", f"{username}:{username}", f"/home/{username}"])

    run_cmd(
        ["chroot", str(target_mount), "/usr/sbin/chpasswd"],
        input_text=f"{username}:{password}\nroot:{password}\n",
    )


def install_bootloader_in_mount(target_mount: Path, layout: PartitionLayout) -> str:
    """Bind virtual filesystems, install UEFI GRUB (--removable), and write grub.cfg."""
    kernel_image = detect_kernel_image(target_mount)
    bind_dirs = ["dev", "dev/pts", "proc", "sys"]
    mounted: list[Path] = []
    try:
        for rel in bind_dirs:
            host_p = Path("/") / rel
            tgt_p = target_mount / rel
            tgt_p.mkdir(parents=True, exist_ok=True)
            if host_p.exists():
                run_cmd(["mount", "--bind", str(host_p), str(tgt_p)])
                mounted.append(tgt_p)

        run_cmd([
            "chroot",
            str(target_mount),
            "/usr/sbin/grub-install",
            "--target=x86_64-efi",
            "--efi-directory=/boot/efi",
            "--bootloader-id=LFS",
            "--removable",
            "--no-nvram",
            "--recheck",
        ])

        grub_dir = target_mount / "boot/grub"
        grub_dir.mkdir(parents=True, exist_ok=True)
        grub_cfg = grub_dir / "grub.cfg"
        grub_cfg.write_text(
            render_grub_cfg(
                root_partuuid=layout.root_partuuid,
                kernel_image=kernel_image,
                root_uuid=layout.root_uuid,
                title=f"LFS Distro ({Path(kernel_image).name})",
            ),
            encoding="utf-8",
        )
        efi_bin = target_mount / "boot/efi/EFI/BOOT/BOOTX64.EFI"
        if not efi_bin.is_file():
            raise InstallerError(f"GRUB EFI image missing after install: {efi_bin}")
        return kernel_image
    finally:
        for mp in reversed(mounted):
            run_cmd(["umount", str(mp)], check=False)


def run_install(
    disk: str,
    hostname: str = "lfs-distro",
    username: str = "lfsuser",
    password: str = "lfs",
    source_root: str | None = None,
    mount_dir: str = "/mnt/install",
    assume_yes: bool = False,
) -> PartitionLayout:
    """Execute full unattended or confirmed installation onto a target block disk."""
    if not assume_yes:
        candidates = list_candidate_disks()
        print("Detected disks:", candidates)
        confirm = input(f"WARNING: ALL DATA on {disk} will be erased! Type YES to proceed: ").strip()
        if confirm != "YES":
            raise InstallerError("Installation aborted by user")

    src_path = detect_source_root(source_root)
    mnt = Path(mount_dir)
    mnt.mkdir(parents=True, exist_ok=True)

    print(f"[1/5] Partitioning and formatting {disk} (GPT: 512M EFI, 4G swap, ext4 root)...")
    layout = partition_and_format(disk)

    with ExitStack() as stack:
        run_cmd(["mount", layout.root_part, str(mnt)])
        stack.callback(lambda: run_cmd(["umount", str(mnt)], check=False))

        efi_mnt = mnt / "boot/efi"
        efi_mnt.mkdir(parents=True, exist_ok=True)
        run_cmd(["mount", layout.efi_part, str(efi_mnt)])
        stack.callback(lambda: run_cmd(["umount", str(efi_mnt)], check=False))

        print(f"[2/5] Installing base system from {src_path} -> {mnt}...")
        copy_rootfs(src_path, mnt)

        print(f"[3/5] Configuring fstab, hostname ({hostname}), machine-id, and user ({username})...")
        configure_system(mnt, layout, hostname, username, password)

        print("[4/5] Installing GRUB UEFI bootloader (--removable) and grub.cfg...")
        kernel_image = install_bootloader_in_mount(mnt, layout)

        print(f"[5/5] Syncing filesystems (kernel={kernel_image})...")
        run_cmd(["sync"])

    print(f"[OK] Installation to {disk} complete. Remove ISO and reboot.")
    return layout
