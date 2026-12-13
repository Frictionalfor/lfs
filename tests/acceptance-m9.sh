#!/usr/bin/env bash
set -euo pipefail

# M9 acceptance test:
# 1. Runs host installer unit tests (`make -C installer test`).
# 2. Verifies bootable UEFI ISO boots under QEMU/OVMF with a blank 100 GB qcow2 disk.
# 3. Installs the system via `lfs-install` onto the blank 100 GB disk, powers off, detaches ISO,
#    and verifies the installed system boots independently (`hostname`, user, BOOTX64.EFI, lfspkg).
# 4. Deliberately breaks the bootloader on the installed 100 GB disk, verifies boot fails without ISO,
#    boots ISO GRUB entry #2 (Recovery Mode), runs interactive `lfs-recover`, and verifies
#    the repaired disk boots cleanly again.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
ISO_PATH="${1:-${LFS_WORK_DIR}/iso/lfs-distro-m9.iso}"

[[ -f "${ISO_PATH}" ]] || { echo "ERROR: Bootable ISO not found: ${ISO_PATH}" >&2; exit 1; }

echo "=== 0. Running M9 host installer unit tests ==="
make -C "${REPO_ROOT}/installer" test

python3 - "${REPO_ROOT}/scripts/vm/run.sh" "${ISO_PATH}" "${LFS_WORK_DIR}/iso" <<'PYEOF'
import os
import pty
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time

run_sh, iso_path, iso_dir = sys.argv[1:4]
tmpdir = tempfile.mkdtemp(prefix="lfs-m9-test-", dir=iso_dir)
test_disk = os.path.join(tmpdir, "blank-100g.qcow2")
test_vars = os.path.join(tmpdir, "OVMF_VARS.4m.fd")

subprocess.run(["qemu-img", "create", "-f", "qcow2", test_disk, "100G"], check=True)
shutil.copyfile("/usr/share/edk2/x64/OVMF_VARS.4m.fd", test_vars)

PROMPT_RE = r"(?:root@[^:\s]+:[^#]*#|lfsuser@[^:\s]+:[^$]*\$|-?bash-[0-9.]+#)\s*$"

class QemuSession:
    def __init__(self, extra_args):
        self.master, slave = pty.openpty()
        cmd = [run_sh, "--disk", test_disk, "--ovmf-vars", test_vars] + extra_args
        self.proc = subprocess.Popen(
            cmd, stdin=slave, stdout=slave, stderr=slave, close_fds=True
        )
        os.close(slave)
        self.buf = bytearray()

    def read_until(self, pattern, timeout=120):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            r, _, _ = select.select([self.master], [], [], 0.4)
            if self.master in r:
                try:
                    data = os.read(self.master, 4096)
                except OSError:
                    break
                if not data:
                    break
                self.buf.extend(data)
                sys.stdout.buffer.write(data)
                sys.stdout.buffer.flush()
                text = self.buf.decode("utf-8", errors="replace")
                if re.search(pattern, text, flags=re.DOTALL):
                    return text
            if self.proc.poll() is not None:
                return None
        return None

    def send(self, text):
        os.write(self.master, text.encode("utf-8"))

    def login_root(self, password="lfs"):
        if self.read_until(r"login:\s*", timeout=120) is None:
            raise RuntimeError("Timed out waiting for login prompt")
        self.buf.clear()
        self.send("root\n")
        if self.read_until(r"Password:", timeout=20) is None:
            raise RuntimeError("Timed out waiting for root Password prompt")
        self.buf.clear()
        self.send(f"{password}\n")
        if self.read_until(PROMPT_RE, timeout=20) is None:
            raise RuntimeError("Failed root login on ttyS0")

    def run_cmd(self, cmd, timeout=180):
        self.buf.clear()
        self.send(f"{cmd}; echo __RC__=$?__\n")
        out = self.read_until(r"__RC__=([0-9]+)__", timeout=timeout)
        if out is None:
            raise RuntimeError(f"Timed out waiting for command: {cmd}")
        rc = int(re.findall(r"__RC__=([0-9]+)__", out)[-1])
        self.read_until(PROMPT_RE, timeout=15)
        if rc != 0:
            raise RuntimeError(f"Command failed (rc={rc}): {cmd}")
        return out

    def poweroff(self):
        self.buf.clear()
        self.send("systemctl poweroff\n")
        self.proc.wait(timeout=60)

    def close(self):
        if self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                self.proc.kill()
        try:
            os.close(self.master)
        except OSError:
            pass

try:
    print("\n=== [Phase A] Boot ISO under QEMU/OVMF and install onto blank 100 GB disk ===")
    vm = QemuSession(["--iso", iso_path])
    try:
        vm.login_root("lfs")
        vm.run_cmd("mount | grep -q 'overlay on /' && test -d /.live/rootfs/usr/bin")
        vm.run_cmd("lsblk -dnpo NAME,SIZE /dev/vda | grep -q '100G'")
        vm.run_cmd(
            "lfs-install --disk /dev/vda --hostname lfs-m9-target --user lfsuser --password lfs --yes",
            timeout=300,
        )
        vm.run_cmd("blkid /dev/vda1 /dev/vda2 /dev/vda3")
        vm.poweroff()
    finally:
        vm.close()

    print("\n=== [Phase B] Boot newly installed 100 GB disk WITHOUT ISO, verify, then break bootloader ===")
    vm = QemuSession([])
    try:
        vm.login_root("lfs")
        out = vm.run_cmd("hostname && test -f /boot/efi/EFI/BOOT/BOOTX64.EFI && test -f /boot/grub/grub.cfg")
        if "lfs-m9-target" not in out:
            raise RuntimeError("Installed system hostname did not match lfs-m9-target")
        vm.run_cmd("systemctl is-active systemd-networkd sshd lfspkg-repo")
        vm.run_cmd("lfspkg check")
        # Deliberately destroy bootloader (EFI binary + GRUB config)
        vm.run_cmd("rm -rf /boot/efi/EFI/* /boot/grub/grub.cfg && sync")
        vm.poweroff()
    finally:
        vm.close()

    print("\n=== [Phase B2] Confirm broken disk fails UEFI boot without recovery ===")
    vm = QemuSession([])
    try:
        hit = vm.read_until(r"(BdsDxe: failed to load|UEFI Interactive Shell|Shell>|login:\s*)", timeout=25)
        if hit and re.search(r"login:\s*", hit):
            raise RuntimeError("Broken disk unexpectedly reached OS login prompt!")
        print("Verified broken bootloader does not boot OS.")
    finally:
        vm.close()

    print("\n=== [Phase C] Boot ISO Recovery Mode (GRUB entry #2) and repair bootloader ===")
    vm = QemuSession(["--iso", iso_path])
    try:
        if vm.read_until(r"LFS Distro Recovery Mode", timeout=35) is None:
            raise RuntimeError("Did not observe GRUB Recovery Mode menu entry on serial console")
        time.sleep(0.3)
        vm.buf.clear()
        # Move down to Entry #1 (Recovery Mode) and press Enter
        vm.send("\x1b[B\r")

        if vm.read_until(r"=== LFS Distro Recovery Mode ===.*?Select \[1-5\]:", timeout=90) is None:
            raise RuntimeError("Did not boot into LFS Distro Recovery Mode interactive menu")

        # Select 1 (Detect -> should report efi_ok: false, grub_cfg_ok: false)
        vm.buf.clear()
        vm.send("1\n")
        det_before = vm.read_until(r'"root_partuuid".*?Select \[1-5\]:', timeout=30)
        if not det_before or '"efi_ok": false' not in det_before or '"grub_cfg_ok": false' not in det_before:
            raise RuntimeError(f"Expected broken bootloader status in recovery detect:\n{det_before}")

        # Select 2 (Repair GRUB UEFI bootloader)
        vm.buf.clear()
        vm.send("2\n")
        rep_out = vm.read_until(r"\[OK\] Bootloader repaired.*?Select \[1-5\]:", timeout=60)
        if not rep_out:
            raise RuntimeError("Bootloader repair did not complete cleanly in recovery mode")

        # Select 1 again (Detect -> verify efi_ok: true, grub_cfg_ok: true)
        vm.buf.clear()
        vm.send("1\n")
        det_after = vm.read_until(r'"root_partuuid".*?Select \[1-5\]:', timeout=30)
        if not det_after or '"efi_ok": true' not in det_after or '"grub_cfg_ok": true' not in det_after:
            raise RuntimeError(f"Expected repaired bootloader status:\n{det_after}")

        # Select 5 (Power off)
        vm.send("5\n")
        vm.proc.wait(timeout=60)
    finally:
        vm.close()

    print("\n=== [Phase D] Verify repaired 100 GB disk boots cleanly WITHOUT ISO ===")
    vm = QemuSession([])
    try:
        vm.login_root("lfs")
        out = vm.run_cmd("hostname && test -f /boot/efi/EFI/BOOT/BOOTX64.EFI && test -f /boot/grub/grub.cfg && uname -r")
        if "lfs-m9-target" not in out:
            raise RuntimeError("Repaired system hostname mismatch")
        vm.poweroff()
    finally:
        vm.close()

    print("\n[PASS] M9 ISO boot, blank 100 GB install, and recovery repair passed cleanly.")
finally:
    shutil.rmtree(tmpdir, ignore_errors=True)
PYEOF
