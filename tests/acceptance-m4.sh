#!/usr/bin/env bash
set -euo pipefail

# M4 acceptance test:
# 1. Boots the standalone target disk via `scripts/vm/run.sh --disk <image>` under OVMF.
# 2. Verifies GRUB, kernel, and systemd versions printed at boot match config/versions.env.
# 3. Verifies init reaches a login prompt on ttyS0, logs in as root, checks running system,
#    verifies read-only 9p repo share, and powers off cleanly.
# 4. Checks reproducibility metadata (package stamps and config files).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
TARGET_DISK="${1:-${LFS_WORK_DIR}/vm/lfs-disk.qcow2}"

[[ -f "${TARGET_DISK}" ]] || { echo "ERROR: Target disk not found: ${TARGET_DISK}" >&2; exit 1; }

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/versions.env"

echo "=== 1. Booting standalone LFS disk via scripts/vm/run.sh --disk ${TARGET_DISK} ==="
python3 - "${REPO_ROOT}/scripts/vm/run.sh" "${TARGET_DISK}" \
    "${LINUX_VERSION}" "${GRUB_VERSION}" "${SYSTEMD_VERSION}" <<'PYEOF'
import os
import pty
import re
import select
import subprocess
import sys
import time

run_sh, disk, exp_linux, exp_grub, exp_systemd = sys.argv[1:6]
exp_systemd_major = exp_systemd.split(".")[0]

master, slave = pty.openpty()
proc = subprocess.Popen(
    [run_sh, "--disk", disk],
    stdin=slave,
    stdout=slave,
    stderr=slave,
    close_fds=True,
)
os.close(slave)

buf = bytearray()
full_log = bytearray()

def read_until(pattern, timeout=120):
    end = time.time() + timeout
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.5)
        if master in r:
            try:
                data = os.read(master, 4096)
            except OSError:
                break
            if not data:
                break
            buf.extend(data)
            full_log.extend(data)
            sys.stdout.buffer.write(data)
            sys.stdout.buffer.flush()
            text = buf.decode("utf-8", errors="replace")
            if re.search(pattern, text):
                return text
        if proc.poll() is not None:
            return None
    return None

def run_guest(cmd, timeout=30):
    buf.clear()
    # %d appears literally in the echoed command, while execution emits digits.
    os.write(master, (f"( {cmd} ); printf '__M4_RC=%d__\\n' \"$?\"\n").encode())
    text = read_until(r"__M4_RC=(\d+)__", timeout=timeout)
    if text is None:
        raise RuntimeError(f"Timed out waiting for command completion after: {cmd}")
    m = re.search(r"__M4_RC=(\d+)__", text)
    if m.group(1) != "0":
        raise RuntimeError(f"Guest command failed (rc={m.group(1)}): {cmd}")
    return text

try:
    if read_until(r"lfs-distro login:", timeout=120) is None:
        raise RuntimeError("VM did not reach 'lfs-distro login:' on serial console")

    boot_text = full_log.decode("utf-8", errors="replace")
    assert f"GNU GRUB  version {exp_grub}" in boot_text or f"GRUB {exp_grub}" in boot_text, (
        f"GRUB version {exp_grub} not found in boot serial output"
    )
    assert f"Linux version {exp_linux}" in boot_text, (
        f"Kernel version {exp_linux} not found in boot serial output"
    )
    assert re.search(rf"systemd\s+{re.escape(exp_systemd_major)}(?:\.\d+|\s+\([^)]+\))?\s+running in system mode", boot_text), (
        f"systemd {exp_systemd} init banner not found in boot serial output"
    )

    buf.clear()
    os.write(master, b"root\n")
    if read_until(r"Password:", timeout=20) is None:
        raise RuntimeError("Did not see Password prompt")
    buf.clear()
    os.write(master, b"lfs\n")
    if read_until(r"(?:root@[^:\s]+:[^#]*#|root:\S+#|-?bash-[0-9.]+#)\s*$", timeout=20) is None:
        raise RuntimeError("Failed to log in as root")
    out = run_guest(
        f"test -d /sys/firmware/efi && echo EFI_OK; "
        f"uname -r; "
        f"systemctl --version | head -n1; "
        f"grub-install --version; "
        f"findmnt -no SOURCE,FSTYPE /; "
        f"ls -1 /var/lib/lfs-build/stamps | wc -l; "
        f"grep -q 'linux={exp_linux}' /var/lib/lfs-build/stamps/kernel && "
        f"grep -q 'grub={exp_grub}' /var/lib/lfs-build/stamps/bootloader && echo STAMPS_OK; "
        f"mkdir -p /mnt/repo && mount -t 9p -o trans=virtio,version=9p2000.L,ro lfs-repo /mnt/repo && "
        f"diff -u <(LC_ALL=C ls -1 /var/lib/lfs-build/stamps) <( ({{ for r in /mnt/repo/config/recipes/ch8/*.recipe; do basename \"$r\" .recipe; done; echo 85-cleanup; echo kernel; echo bootloader; }} | LC_ALL=C sort ) ) && echo STAMP_SET_MATCH && "
        f"diff -u /boot/config-{exp_linux} /mnt/repo/config/kernel/x86_64.config && echo KERNEL_CONFIG_MATCH && "
        f"diff -u /etc/hostname /mnt/repo/config/system/hostname && echo CONFIG_MATCH"
    )
    assert "EFI_OK" in out, "Not booted under UEFI/OVMF"
    assert exp_linux in out, f"uname -r did not match {exp_linux}"
    assert exp_systemd in out, f"systemctl --version did not match {exp_systemd}"
    assert exp_grub in out, f"grub-install --version did not match {exp_grub}"
    assert "ext4" in out, "Root filesystem is not ext4"
    assert "STAMPS_OK" in out, "kernel/bootloader stamps did not match versions.env"
    assert "STAMP_SET_MATCH" in out, "Installed package/build stamps did not match repo recipes + M4"
    assert "KERNEL_CONFIG_MATCH" in out, "Running kernel config did not match config/kernel/x86_64.config"
    assert "CONFIG_MATCH" in out, "/etc/hostname did not match repo config"

    os.write(master, b"umount /mnt/repo 2>/dev/null || true; poweroff\n")
    shutdown_end = time.time() + 60
    while proc.poll() is None and time.time() < shutdown_end:
        r, _, _ = select.select([master], [], [], 0.5)
        if master in r:
            try:
                data = os.read(master, 4096)
            except OSError:
                break
            if not data:
                break
            sys.stdout.buffer.write(data)
            sys.stdout.buffer.flush()
    if proc.poll() is None:
        raise RuntimeError(f"QEMU did not exit within 60s after poweroff")
    proc.wait()
    assert proc.returncode == 0, f"QEMU exited with {proc.returncode}"
    print("\n[PASS] M4 standalone boot, serial login, version match, and config checks passed.")
except Exception as exc:
    proc.terminate()
    print(f"\n[FAIL] {exc}", file=sys.stderr)
    sys.exit(1)
PYEOF
