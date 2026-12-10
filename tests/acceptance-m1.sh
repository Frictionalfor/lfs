#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
ISO_PATH="${1:-${LFS_WORK_DIR}/sources/alpine-virt-3.25.0-x86_64.iso}"

if [[ ! -f "${ISO_PATH}" ]]; then
    echo "ERROR: Live ISO not found at ${ISO_PATH}" >&2
    exit 1
fi

echo "=== 1. Host prerequisite check ==="
"${REPO_ROOT}/scripts/host/check.sh"

echo "=== 2. Idempotency check (create.sh twice) ==="
"${REPO_ROOT}/scripts/vm/create.sh" >/dev/null
conf_hash_1="$(sha256sum "${LFS_WORK_DIR}/vm/vm.conf" | awk '{print $1}')"
cmd_hash_1="$(sha256sum "${LFS_WORK_DIR}/vm/qemu-cmdline.txt" | awk '{print $1}')"
disk_uuid_1="$(qemu-img info "${LFS_WORK_DIR}/vm/lfs-disk.qcow2" | grep -E 'virtual size|file format|corrupt')"

"${REPO_ROOT}/scripts/vm/create.sh" >/dev/null
conf_hash_2="$(sha256sum "${LFS_WORK_DIR}/vm/vm.conf" | awk '{print $1}')"
cmd_hash_2="$(sha256sum "${LFS_WORK_DIR}/vm/qemu-cmdline.txt" | awk '{print $1}')"
disk_uuid_2="$(qemu-img info "${LFS_WORK_DIR}/vm/lfs-disk.qcow2" | grep -E 'virtual size|file format|corrupt')"

if [[ "${conf_hash_1}" != "${conf_hash_2}" || "${cmd_hash_1}" != "${cmd_hash_2}" || "${disk_uuid_1}" != "${disk_uuid_2}" ]]; then
    echo "ERROR: create.sh was not idempotent!" >&2
    exit 1
fi
echo "[PASS] create.sh is idempotent (vm.conf, qemu-cmdline.txt, and disk metadata match across runs)"

echo "=== 3. Boot VM from live ISO under OVMF and verify guest hardware, net, and 9p share ==="
python3 - "${REPO_ROOT}/scripts/vm/run.sh" "${ISO_PATH}" <<'PYEOF'
import os
import pty
import re
import select
import subprocess
import sys
import time

run_sh, iso_path = sys.argv[1], sys.argv[2]
master, slave = pty.openpty()
proc = subprocess.Popen(
    [run_sh, "--iso", iso_path],
    stdin=slave,
    stdout=slave,
    stderr=slave,
    close_fds=True,
)
os.close(slave)

buf = bytearray()

def read_until(pattern, timeout=90):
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
            sys.stdout.buffer.write(data)
            sys.stdout.buffer.flush()
            text = buf.decode("utf-8", errors="replace")
            if re.search(pattern, text):
                return text
        if proc.poll() is not None:
            return None
    return None

def run_guest(cmd, timeout=20):
    buf.clear()
    os.write(master, (cmd + "\n").encode())
    text = read_until(r"localhost:~#", timeout=timeout)
    if text is None:
        raise RuntimeError(f"Timed out waiting for prompt after: {cmd}")
    return text

try:
    if read_until(r"localhost login:", timeout=90) is None:
        raise RuntimeError("VM did not reach Alpine login prompt")

    buf.clear()
    os.write(master, b"root\n")
    if read_until(r"localhost:~#", timeout=20) is None:
        raise RuntimeError("Failed to log in as root")

    efi_out = run_guest("test -d /sys/firmware/efi && echo EFI_OK")
    assert "EFI_OK" in efi_out, "Not booted under UEFI/OVMF"

    hw_out = run_guest(
        "echo CPUS=$(nproc); "
        "awk '/MemTotal/{print \"MEM_KB=\"$2}' /proc/meminfo; "
        "echo DISK_SECTORS=$(cat /sys/block/vda/size)"
    )
    assert "CPUS=4" in hw_out, f"Expected 4 vCPUs, got:\n{hw_out}"
    mem_match = re.search(r"MEM_KB=(\d+)", hw_out)
    assert mem_match and int(mem_match.group(1)) > 5500000, f"Expected ~6 GB RAM, got:\n{hw_out}"
    assert "DISK_SECTORS=209715200" in hw_out, f"Expected 100 GiB (209715200 sectors), got:\n{hw_out}"

    net_out = run_guest("ip link set eth0 up && ip link show eth0 && udhcpc -i eth0 -n -q && ip -4 addr show eth0")
    assert "eth0" in net_out and "10.0.2." in net_out, f"Expected virtio-net SLIRP DHCP lease, got:\n{net_out}"

    share_out = run_guest(
        "mkdir -p /mnt && "
        "mount -t 9p -o trans=virtio,version=9p2000.L lfs-repo /mnt && "
        "grep -q 'LFS Distro' /mnt/README.md && echo SHARE_READ_OK && "
        "(touch /mnt/.write_test 2>&1 || echo SHARE_RO_ENFORCED)"
    )
    assert "SHARE_READ_OK" in share_out, f"Failed to read shared repo:\n{share_out}"
    assert "Read-only file system" in share_out and "SHARE_RO_ENFORCED" in share_out, (
        f"Host share was unexpectedly writable:\n{share_out}"
    )

    os.write(master, b"poweroff\n")
    proc.wait(timeout=30)
    assert proc.returncode == 0, f"QEMU exited with {proc.returncode}"
    print("\n[PASS] All M1 VM boot, hardware, networking, and host-isolation checks passed.")
except Exception as exc:
    proc.terminate()
    print(f"\n[FAIL] {exc}", file=sys.stderr)
    sys.exit(1)
PYEOF
