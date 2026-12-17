"""Unit tests for installer disk helpers, fstab/GRUB rendering, live-medium guard, and recovery."""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

INST_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(INST_ROOT))

from lfs_installer.disk import (
    InstallerError,
    PartitionLayout,
    build_sfdisk_gpt_script,
    part_path,
    partition_and_format,
    render_fstab,
    render_grub_cfg,
)
from lfs_installer.install import detect_kernel_image, install_bootloader_in_mount, detect_source_root
from lfs_installer.recover import repair_bootloader, resolve_recovery_target


class InstallerTests(unittest.TestCase):
    def test_partition_naming_nvme_and_virtio(self) -> None:
        self.assertEqual(part_path("/dev/vda", 1), "/dev/vda1")
        self.assertEqual(part_path("/dev/sda", 3), "/dev/sda3")
        self.assertEqual(part_path("/dev/nvme0n1", 1), "/dev/nvme0n1p1")
        self.assertEqual(part_path("/dev/mmcblk0", 2), "/dev/mmcblk0p2")
        with self.assertRaises(InstallerError):
            part_path("", 1)

    def test_gpt_script_fstab_and_grub_rendering(self) -> None:
        gpt = build_sfdisk_gpt_script(efi_mib=512, swap_mib=4096)
        self.assertIn("label: gpt", gpt)
        self.assertIn("C12A7328-F81F-11D2-BA4B-00A0C93EC93B", gpt)
        self.assertIn('name="LFS-ROOT"', gpt)

        fstab = render_fstab("efi-111", "swap-222", "root-333")
        self.assertIn("PARTUUID=root-333  /            ext4", fstab)
        self.assertIn("PARTUUID=swap-222  none         swap", fstab)
        self.assertIn("PARTUUID=efi-111   /boot/efi    vfat", fstab)

        cfg = render_grub_cfg("root-333", "/boot/vmlinuz-7.1.8-lfs-13.1-systemd", root_uuid="uuid-999")
        self.assertIn("search --no-floppy --fs-uuid --set=root uuid-999", cfg)
        self.assertIn("root=PARTUUID=root-333 ro console=tty0 console=ttyS0,115200n8", cfg)

    def test_refuses_to_wipe_live_medium_disk(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fake_dev = Path(tmp) / "loop0"
            fake_dev.write_text("", encoding="utf-8")
            with mock.patch("lfs_installer.disk.live_medium_disk", return_value=str(fake_dev)):
                with self.assertRaises(InstallerError):
                    partition_and_format(str(fake_dev))

    def test_detect_kernel_and_recovery_resolution(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "boot").mkdir(parents=True)
            (root / "boot/vmlinuz-7.1.8-lfs-13.1-systemd").write_text("bzImage", encoding="utf-8")
            self.assertEqual(detect_kernel_image(root), "/boot/vmlinuz-7.1.8-lfs-13.1-systemd")

        with mock.patch("lfs_installer.recover.Path.exists", return_value=True):
            tgt = resolve_recovery_target(disk="/dev/nvme0n1")
        self.assertEqual(tgt.efi_part, "/dev/nvme0n1p1")
        self.assertEqual(tgt.swap_part, "/dev/nvme0n1p2")
        self.assertEqual(tgt.root_part, "/dev/nvme0n1p3")

    def test_detect_source_root_explicit(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            explicit = Path(tmp) / "source"
            explicit.mkdir()
            (explicit / "usr/bin").mkdir(parents=True)
            result = detect_source_root(str(explicit))
            self.assertEqual(result, explicit)

    def test_detect_source_root_fallback(self) -> None:
        # When no live rootfs dirs exist, should fall back to /
        with mock.patch("pathlib.Path.is_dir", return_value=False):
            result = detect_source_root()
            self.assertEqual(result, Path("/"))

    def test_install_bootloader_writes_grub_cfg_with_mock_chroot(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            mnt = Path(tmp) / "install"
            (mnt / "boot/efi/EFI/BOOT").mkdir(parents=True)
            (mnt / "boot/vmlinuz-7.1.8-lfs-13.1-systemd").write_text("kernel", encoding="utf-8")
            (mnt / "boot/efi/EFI/BOOT/BOOTX64.EFI").write_text("efi", encoding="utf-8")
            layout = PartitionLayout(
                disk="/dev/vda",
                efi_part="/dev/vda1",
                swap_part="/dev/vda2",
                root_part="/dev/vda3",
                efi_partuuid="efi-puuid",
                swap_partuuid="swap-puuid",
                root_partuuid="root-puuid",
                root_uuid="root-uuid",
            )
            with mock.patch("lfs_installer.install.run_cmd") as m_cmd:
                k = install_bootloader_in_mount(mnt, layout)
            self.assertEqual(k, "/boot/vmlinuz-7.1.8-lfs-13.1-systemd")
            self.assertIn("root=PARTUUID=root-puuid", (mnt / "boot/grub/grub.cfg").read_text())
            self.assertTrue(any("/usr/sbin/grub-install" in call.args[0] for call in m_cmd.call_args_list if isinstance(call.args[0], list)))

    def test_cli_help_smoke(self) -> None:
        for script in (INST_ROOT / "bin/lfs-install", INST_ROOT / "bin/lfs-recover"):
            res = subprocess.run([sys.executable, str(script), "--help"], capture_output=True, text=True, check=False)
            self.assertEqual(res.returncode, 0, res.stderr)


if __name__ == "__main__":
    unittest.main()
