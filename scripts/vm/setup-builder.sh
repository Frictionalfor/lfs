#!/usr/bin/env bash
set -euo pipefail

LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
BUILDER_CACHE="${LFS_WORK_DIR}/sources/builder"
VM_DIR="${LFS_WORK_DIR}/vm"
VM_CONF="${VM_DIR}/vm.conf"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

IMAGE_NAME="debian-13-nocloud-amd64.qcow2"
BASE_URL="https://cloud.debian.org/images/cloud/trixie/latest"
BUILDER_DISK="${VM_DIR}/builder.qcow2"
BUILDER_VARS="${VM_DIR}/builder-OVMF_VARS.4m.fd"
BUILDER_SIZE="${BUILDER_SIZE:-20G}"
RESET_BUILDER=0

if [[ "${1:-}" == "--reset" ]]; then
    RESET_BUILDER=1
fi

if [[ ! -f "${VM_CONF}" ]]; then
    echo "ERROR: ${VM_CONF} not found. Run scripts/vm/create.sh first." >&2
    exit 1
fi

# shellcheck disable=SC1090
source "${VM_CONF}"

mkdir -p "${BUILDER_CACHE}" "${VM_DIR}"

echo "Fetching Debian 13 (trixie) nocloud SHA512SUMS..."
wget -q -O "${BUILDER_CACHE}/SHA512SUMS" "${BASE_URL}/SHA512SUMS"
expected_sha="$(awk -v img="${IMAGE_NAME}" '$2 == img {print $1}' "${BUILDER_CACHE}/SHA512SUMS")"
if [[ -z "${expected_sha}" ]]; then
    echo "ERROR: Could not find ${IMAGE_NAME} in SHA512SUMS" >&2
    exit 1
fi

cached_img="${BUILDER_CACHE}/${IMAGE_NAME}"
if [[ -f "${cached_img}" ]]; then
    actual_sha="$(sha512sum "${cached_img}" | awk '{print $1}')"
    if [[ "${actual_sha}" == "${expected_sha}" ]]; then
        echo "[OK] Cached ${IMAGE_NAME} checksum matches."
    else
        echo "[WARN] Cached ${IMAGE_NAME} checksum mismatch; re-downloading..."
        wget -O "${cached_img}" "${BASE_URL}/${IMAGE_NAME}"
    fi
else
    echo "Downloading ${IMAGE_NAME}..."
    wget -O "${cached_img}" "${BASE_URL}/${IMAGE_NAME}"
fi

echo "${expected_sha}  ${cached_img}" | sha512sum -c -

need_firstboot=0
if [[ "${RESET_BUILDER}" -eq 1 || ! -f "${BUILDER_DISK}" ]]; then
    cp "${cached_img}" "${BUILDER_DISK}"
    qemu-img resize "${BUILDER_DISK}" "${BUILDER_SIZE}"
    echo "[OK] Created builder disk ${BUILDER_DISK} (${BUILDER_SIZE})"
    need_firstboot=1
else
    echo "[OK] Existing builder disk preserved: ${BUILDER_DISK}"
fi

if [[ "${RESET_BUILDER}" -eq 1 || ! -f "${BUILDER_VARS}" ]]; then
    src_vars="$(dirname "${OVMF_CODE_PATH}")/OVMF_VARS.4m.fd"
    cp "${src_vars}" "${BUILDER_VARS}"
    chmod 644 "${BUILDER_VARS}"
    echo "[OK] Created builder OVMF vars: ${BUILDER_VARS}"
else
    echo "[OK] Existing builder OVMF vars preserved: ${BUILDER_VARS}"
fi

if [[ "${need_firstboot}" -eq 1 ]]; then
    echo "Completing one-time systemd-firstboot on builder.qcow2..."
    python3 - "${SCRIPT_DIR}/run.sh" "${BUILDER_DISK}" "${BUILDER_VARS}" <<'PYEOF'
import os, pty, re, select, subprocess, sys, time

run_sh, disk, vars_fd = sys.argv[1], sys.argv[2], sys.argv[3]
master, slave = pty.openpty()
proc = subprocess.Popen(
    [run_sh, "--disk", disk, "--ovmf-vars", vars_fd],
    stdin=slave, stdout=slave, stderr=slave, close_fds=True,
)
os.close(slave)

buf = bytearray()
end = time.time() + 120
sent_pw = 0
logged_in = False

try:
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.5)
        if master in r:
            data = os.read(master, 4096)
            if not data:
                break
            buf.extend(data)
            sys.stdout.buffer.write(data)
            sys.stdout.buffer.flush()
            tail = buf.decode("utf-8", errors="replace")[-300:]

            if "Press any key to proceed" in tail:
                buf.clear()
                os.write(master, b" ")
            elif "Please enter the new timezone" in tail:
                buf.clear()
                os.write(master, b"\r")
            elif "Please enter the new root password" in tail:
                buf.clear()
                os.write(master, b"lfsbuild\r")
            elif "Please enter the new root password again" in tail or "again" in tail.lower() and "password" in tail.lower():
                buf.clear()
                os.write(master, b"lfsbuild\r")
            elif re.search(r"login:\s*$", tail) and not logged_in:
                buf.clear()
                os.write(master, b"root\n")
            elif re.search(r"Password:\s*$", tail) and not logged_in:
                buf.clear()
                os.write(master, b"lfsbuild\n")
                logged_in = True
            elif re.search(r"root@[^:\s]+:[^#]*#\s*$", tail):
                buf.clear()
                os.write(master, b"sync; poweroff\n")
                break
    proc.wait(timeout=45)
    sys.exit(proc.returncode or 0)
except Exception as exc:
    proc.terminate()
    sys.stderr.write(f"\n[setup-builder ERROR] {exc}\n")
    sys.exit(1)
PYEOF
    echo "[OK] Builder VM firstboot complete."
fi
