"""Recovery detection and UEFI GRUB bootloader repair tools for M9."""

from contextlib import ExitStack
from dataclasses import dataclass
from pathlib import Path

from .disk import (
    InstallerError,
    PartitionLayout,
    blkid_tag,
    find_device_by_label,
    part_path,
    render_fstab,
    render_grub_cfg,
    run_cmd,
)
from .install import install_bootloader_in_mount


@dataclass(frozen=True)
class RecoveryTarget:
    """Resolved root and EFI partition paths for bootloader repair."""

    efi_part: str
    swap_part: str | None
    root_part: str


def resolve_recovery_target(
    disk: str | None = None,
    root_part: str | None = None,
    efi_part: str | None = None,
) -> RecoveryTarget:
    """Resolve target LFS root and EFI partitions from explicit args, disk, or labels."""
    if disk:
        ep = efi_part or part_path(disk, 1)
        sp = part_path(disk, 2)
        rp = root_part or part_path(disk, 3)
        return RecoveryTarget(
            efi_part=ep,
            swap_part=sp if Path(sp).exists() else None,
            root_part=rp,
        )

    rp = root_part or find_device_by_label("LFS-ROOT")
    ep = efi_part or find_device_by_label("LFS-EFI")
    sp = find_device_by_label("LFS-SWAP")
    if not rp or not ep:
        raise InstallerError(
            "Could not auto-detect LFS-ROOT and LFS-EFI partitions; specify --disk or --root-part/--efi-part"
        )
    return RecoveryTarget(efi_part=ep, swap_part=sp, root_part=rp)


def detect_system_status(mount_dir: str = "/mnt/recover-probe") -> dict[str, object]:
    """Probe partitions and report bootloader health summary."""
    target = resolve_recovery_target()
    status: dict[str, object] = {
        "efi_part": target.efi_part,
        "swap_part": target.swap_part,
        "root_part": target.root_part,
        "root_partuuid": blkid_tag(target.root_part, "PARTUUID"),
        "efi_ok": False,
        "grub_cfg_ok": False,
        "kernel_ok": False,
    }
    mnt = Path(mount_dir)
    mnt.mkdir(parents=True, exist_ok=True)
    with ExitStack() as stack:
        run_cmd(["mount", "-o", "ro", target.root_part, str(mnt)])
        stack.callback(lambda: run_cmd(["umount", str(mnt)], check=False))
        efi_mnt = mnt / "boot/efi"
        if efi_mnt.is_dir():
            run_cmd(["mount", "-o", "ro", target.efi_part, str(efi_mnt)])
            stack.callback(lambda: run_cmd(["umount", str(efi_mnt)], check=False))
        status["kernel_ok"] = any((mnt / "boot").glob("vmlinuz-*"))
        status["grub_cfg_ok"] = (mnt / "boot/grub/grub.cfg").is_file()
        status["efi_ok"] = (efi_mnt / "EFI/BOOT/BOOTX64.EFI").is_file()
    return status


def repair_bootloader(
    disk: str | None = None,
    root_part: str | None = None,
    efi_part: str | None = None,
    mount_dir: str = "/mnt/recover",
) -> str:
    """Check filesystems, repair /etc/fstab if needed, reinstall GRUB, and regenerate grub.cfg."""
    target = resolve_recovery_target(disk=disk, root_part=root_part, efi_part=efi_part)
    for dev in (target.efi_part, target.root_part):
        if not Path(dev).exists():
            raise InstallerError(f"Partition device does not exist: {dev}")

    # Run non-destructive filesystem checks before mounting
    run_cmd(["fsck.ext4", "-p", target.root_part], check=False)
    run_cmd(["fsck.fat", "-a", target.efi_part], check=False)

    root_uuid = blkid_tag(target.root_part, "UUID")
    root_partuuid = blkid_tag(target.root_part, "PARTUUID")
    efi_partuuid = blkid_tag(target.efi_part, "PARTUUID")
    swap_partuuid = blkid_tag(target.swap_part, "PARTUUID") if target.swap_part and Path(target.swap_part).exists() else ""

    layout = PartitionLayout(
        disk=disk or "",
        efi_part=target.efi_part,
        swap_part=target.swap_part or "",
        root_part=target.root_part,
        efi_partuuid=efi_partuuid,
        swap_partuuid=swap_partuuid,
        root_partuuid=root_partuuid,
        root_uuid=root_uuid,
    )

    mnt = Path(mount_dir)
    mnt.mkdir(parents=True, exist_ok=True)
    with ExitStack() as stack:
        run_cmd(["mount", target.root_part, str(mnt)])
        stack.callback(lambda: run_cmd(["umount", str(mnt)], check=False))

        efi_mnt = mnt / "boot/efi"
        efi_mnt.mkdir(parents=True, exist_ok=True)
        run_cmd(["mount", target.efi_part, str(efi_mnt)])
        stack.callback(lambda: run_cmd(["umount", str(efi_mnt)], check=False))

        fstab = mnt / "etc/fstab"
        if not fstab.is_file() or root_partuuid not in fstab.read_text(encoding="utf-8", errors="ignore"):
            if swap_partuuid:
                fstab.parent.mkdir(parents=True, exist_ok=True)
                fstab.write_text(
                    render_fstab(efi_partuuid, swap_partuuid, root_partuuid),
                    encoding="utf-8",
                )

        kernel_image = install_bootloader_in_mount(mnt, layout)
        run_cmd(["sync"])

    print(
        f"[OK] Bootloader repaired on {target.root_part} / {target.efi_part} "
        f"(kernel={kernel_image}, PARTUUID={root_partuuid})"
    )
    return kernel_image
