"""Disk discovery, GPT partitioning, filesystem creation, fstab, and GRUB helpers."""

import os
import re
import subprocess
import time
from dataclasses import dataclass
from pathlib import Path


class InstallerError(Exception):
    """Raised when disk partitioning, installation, or recovery fails."""


@dataclass(frozen=True)
class PartitionLayout:
    """Resolved partition device paths and GPT UUIDs/PARTUUIDs for an install target."""

    disk: str
    efi_part: str
    swap_part: str
    root_part: str
    efi_partuuid: str
    swap_partuuid: str
    root_partuuid: str
    root_uuid: str


def part_path(disk: str, part_num: int) -> str:
    """Return partition device path (e.g. /dev/vda1 or /dev/nvme0n1p1)."""
    if not disk or part_num < 1:
        raise InstallerError(f"Invalid disk or partition number: {disk!r}, {part_num}")
    if disk[-1].isdigit():
        return f"{disk}p{part_num}"
    return f"{disk}{part_num}"


def run_cmd(cmd: list[str], input_text: str | None = None, check: bool = True) -> subprocess.CompletedProcess[str]:
    """Run a system command with optional stdin text and raise InstallerError on failure."""
    try:
        res = subprocess.run(
            cmd,
            input=input_text,
            capture_output=True,
            text=True,
            check=False,
        )
    except FileNotFoundError as exc:
        if not check:
            return subprocess.CompletedProcess(cmd, 127, "", str(exc))
        raise InstallerError(f"Missing required command {cmd[0]!r}: {exc}") from exc
    if check and res.returncode != 0:
        msg = res.stderr.strip() or res.stdout.strip() or f"exit {res.returncode}"
        raise InstallerError(f"Command {' '.join(cmd)} failed: {msg}")
    return res


def live_medium_disk() -> str | None:
    """Return parent block device backing /.live/medium or /run/live/medium (if mounted)."""
    try:
        mounts = Path("/proc/mounts").read_text(encoding="utf-8").splitlines()
    except OSError:
        return None
    for line in mounts:
        parts = line.split()
        if len(parts) >= 2 and parts[1] in ("/.live/medium", "/run/live/medium"):
            dev = os.path.realpath(parts[0])
            m = re.match(r"^(/dev/(?:nvme\d+n\d+|mmcblk\d+))p\d+$", dev)
            if m:
                return m.group(1)
            m2 = re.match(r"^(/dev/[a-z]+)\d+$", dev)
            if m2:
                return m2.group(1)
            return dev
    return None


def list_candidate_disks() -> list[dict[str, str]]:
    """Return non-loop/non-cdrom writable block disks available as install targets."""
    res = run_cmd(["lsblk", "-dnpo", "NAME,SIZE,MODEL,TYPE"], check=False)
    if res.returncode != 0:
        return []
    live_dev = live_medium_disk()
    disks: list[dict[str, str]] = []
    for line in res.stdout.splitlines():
        cols = line.split(None, 3)
        if len(cols) < 2:
            continue
        name = cols[0]
        size = cols[1]
        dtype = cols[-1] if len(cols) >= 3 else "disk"
        model = cols[2] if len(cols) == 4 else ""
        if dtype != "disk" or name.startswith(("/dev/loop", "/dev/ram", "/dev/sr")):
            continue
        if live_dev and os.path.realpath(name) == os.path.realpath(live_dev):
            continue
        disks.append({"name": name, "size": size, "model": model})
    return disks


def build_sfdisk_gpt_script(efi_mib: int = 512, swap_mib: int = 4096) -> str:
    """Generate deterministic sfdisk GPT layout script: EFI, swap, and remaining root."""
    return (
        "label: gpt\n"
        f"size={efi_mib}M, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name=\"LFS-EFI\"\n"
        f"size={swap_mib}M, type=0657FD6D-A4AB-43C4-84E5-0933C84B4F4F, name=\"LFS-SWAP\"\n"
        "type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name=\"LFS-ROOT\"\n"
    )


def blkid_tag(dev: str, tag: str) -> str:
    """Read a blkid tag (UUID or PARTUUID) for a block device."""
    res = run_cmd(["blkid", "-s", tag, "-o", "value", dev])
    val = res.stdout.strip()
    if not val:
        raise InstallerError(f"Empty {tag} returned for {dev}")
    return val


def find_device_by_label(label: str) -> str | None:
    """Find block device matching filesystem LABEL or GPT PARTLABEL."""
    for flag in ("-L",):
        res = run_cmd(["blkid", flag, label], check=False)
        if res.returncode == 0 and res.stdout.strip():
            return res.stdout.strip().splitlines()[0]
    res = run_cmd(["blkid", "-t", f"PARTLABEL={label}", "-o", "device"], check=False)
    if res.returncode == 0 and res.stdout.strip():
        return res.stdout.strip().splitlines()[0]
    return None


def _unmount_disk_children(disk: str) -> None:
    """Unmount any mounted partitions and swapoff swap partitions belonging to disk."""
    real_disk = os.path.realpath(disk)
    try:
        mounts = Path("/proc/mounts").read_text(encoding="utf-8").splitlines()
    except OSError:
        mounts = []
    targets: list[str] = []
    for line in mounts:
        cols = line.split()
        if len(cols) >= 2 and cols[0].startswith("/dev/"):
            if os.path.realpath(cols[0]).startswith(real_disk):
                targets.append(cols[1])
    for mnt in sorted(set(targets), key=len, reverse=True):
        run_cmd(["umount", mnt], check=False)

    try:
        swaps = Path("/proc/swaps").read_text(encoding="utf-8").splitlines()[1:]
    except OSError:
        swaps = []
    for line in swaps:
        dev = line.split()[0]
        if os.path.realpath(dev).startswith(real_disk):
            run_cmd(["swapoff", dev], check=False)


def _wait_for_partitions(paths: list[str], timeout_s: float = 10.0) -> None:
    run_cmd(["udevadm", "settle"], check=False)
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        if all(Path(p).exists() for p in paths):
            return
        time.sleep(0.2)
    raise InstallerError(f"Timed out waiting for partition nodes: {', '.join(paths)}")


def partition_and_format(disk: str) -> PartitionLayout:
    """Wipe disk, write GPT (EFI/swap/root), format filesystems, and return PARTUUIDs."""
    if not Path(disk).exists():
        raise InstallerError(f"Target disk does not exist: {disk}")
    live_dev = live_medium_disk()
    if live_dev and os.path.realpath(disk) == os.path.realpath(live_dev):
        raise InstallerError(f"Refusing to overwrite active live ISO medium: {disk}")

    _unmount_disk_children(disk)
    run_cmd(["wipefs", "-af", disk], check=False)
    run_cmd(["sfdisk", "--wipe", "always", disk], input_text=build_sfdisk_gpt_script())
    run_cmd(["blockdev", "--rereadpt", disk], check=False)

    p1 = part_path(disk, 1)
    p2 = part_path(disk, 2)
    p3 = part_path(disk, 3)
    _wait_for_partitions([p1, p2, p3])

    run_cmd(["mkfs.fat", "-F32", "-n", "LFS-EFI", p1])
    run_cmd(["mkswap", "-L", "LFS-SWAP", p2])
    run_cmd(["mkfs.ext4", "-F", "-L", "LFS-ROOT", p3])
    run_cmd(["udevadm", "settle"], check=False)

    return PartitionLayout(
        disk=disk,
        efi_part=p1,
        swap_part=p2,
        root_part=p3,
        efi_partuuid=blkid_tag(p1, "PARTUUID"),
        swap_partuuid=blkid_tag(p2, "PARTUUID"),
        root_partuuid=blkid_tag(p3, "PARTUUID"),
        root_uuid=blkid_tag(p3, "UUID"),
    )


def render_fstab(efi_partuuid: str, swap_partuuid: str, root_partuuid: str) -> str:
    """Render /etc/fstab matching LFS 13.1 GPT PARTUUID mount layout."""
    return (
        "# Begin /etc/fstab\n\n"
        "# file system             mount-point  type      options                                           dump  fsck\n"
        f"PARTUUID={root_partuuid}  /            ext4      defaults                                          1     1\n"
        f"PARTUUID={swap_partuuid}  none         swap      pri=1                                             0     0\n"
        f"PARTUUID={efi_partuuid}   /boot/efi    vfat      rw,relatime,codepage=437,iocharset=iso8859-1      0     2\n\n"
        "# End /etc/fstab\n"
    )


def render_grub_cfg(
    root_partuuid: str,
    kernel_image: str,
    root_uuid: str | None = None,
    title: str = "LFS Distro",
) -> str:
    """Render UEFI GRUB configuration booting root by GPT PARTUUID."""
    if root_uuid:
        search_line = f"search --no-floppy --fs-uuid --set=root {root_uuid}"
    else:
        search_line = "search --no-floppy --label LFS-ROOT --set=root"
    return (
        "# Begin /boot/grub/grub.cfg\n"
        "serial --unit=0 --speed=115200 --word=8 --parity=no --stop=1\n"
        "terminal_input console serial\n"
        "terminal_output console serial\n\n"
        "set default=0\n"
        "set timeout=2\n\n"
        "insmod part_gpt\n"
        "insmod fat\n"
        "insmod ext2\n"
        f"{search_line}\n\n"
        f'menuentry "{title}" {{\n'
        f"        linux {kernel_image} root=PARTUUID={root_partuuid} ro console=tty0 console=ttyS0,115200n8 systemd.show_status=true\n"
        "}\n"
    )
