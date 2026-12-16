#!/usr/bin/env bash
set -euo pipefail

# Boots the builder VM (with target lfs-disk.qcow2 as /dev/vdb and optional sources.img as /dev/vdc),
# mounts the repo read-only at /mnt/repo, runs the specified shell command inside the VM,
# streams output to stdout, powers off cleanly, and exits with the command's exit code.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
VM_DIR="${LFS_WORK_DIR}/vm"

BUILDER_DISK="${VM_DIR}/builder.qcow2"
BUILDER_VARS="${VM_DIR}/builder-OVMF_VARS.4m.fd"
TARGET_DISK="${TARGET_DISK:-${VM_DIR}/lfs-disk.qcow2}"
SOURCES_IMG="${SOURCES_IMG:-${VM_DIR}/sources.img}"

if [[ $# -lt 1 ]]; then
    echo "Usage: $(basename "$0") <shell-command-to-run-in-builder>" >&2
    exit 1
fi

REMOTE_CMD="$*"

for f in "${BUILDER_DISK}" "${BUILDER_VARS}" "${TARGET_DISK}"; do
    [[ -f "${f}" ]] || { echo "ERROR: Missing required VM file: ${f}" >&2; exit 1; }
done

RUN_ARGS=(
    "${SCRIPT_DIR}/run.sh"
    --disk "${BUILDER_DISK}"
    --ovmf-vars "${BUILDER_VARS}"
    --extra-disk "${TARGET_DISK}"
)
if [[ -f "${SOURCES_IMG}" ]]; then
    RUN_ARGS+=(--ro-disk "${SOURCES_IMG}")
fi
if [[ -n "${RW_DISK:-}" && -f "${RW_DISK}" ]]; then
    RUN_ARGS+=(--rw-disk "${RW_DISK}")
fi

python3 - "${REMOTE_CMD}" "${RUN_ARGS[@]}" <<'PYEOF'
import base64
import os
import pty
import re
import select
import signal
import subprocess
import sys
import time

remote_cmd = sys.argv[1]
qemu_cmd = sys.argv[2:]

master, slave = pty.openpty()
proc = subprocess.Popen(
    qemu_cmd,
    stdin=slave,
    stdout=slave,
    stderr=slave,
    close_fds=True,
)
os.close(slave)

def _cleanup_signal(signum, _frame):
    try:
        proc.terminate()
        proc.wait(timeout=5)
    except Exception:
        try:
            proc.kill()
        except Exception:
            pass
    sys.exit(128 + signum)

signal.signal(signal.SIGTERM, _cleanup_signal)
signal.signal(signal.SIGINT, _cleanup_signal)

buf = bytearray()

def read_until(pattern, timeout=180, echo=True):
    last_activity = time.monotonic()
    while (time.monotonic() - last_activity) < timeout:
        r, _, _ = select.select([master], [], [], 0.5)
        if master in r:
            try:
                data = os.read(master, 8192)
            except OSError:
                break
            if not data:
                break
            last_activity = time.monotonic()
            buf.extend(data)
            if echo:
                sys.stdout.buffer.write(data)
                sys.stdout.buffer.flush()
            text = buf.decode("utf-8", errors="replace")
            m = re.search(pattern, text)
            if m:
                return text, m
        if proc.poll() is not None:
            return None, None
    return None, None

def wait_for_prompt(timeout=30):
    return read_until(r"(?:root@[^:\s]+:[^#]*#|-bash-[0-9.]+#|builder#)\s*$", timeout=timeout)

try:
    text, m = read_until(r"(login:|(?:root@[^:\s]+:[^#]*#|-bash-[0-9.]+#)\s*$)", timeout=120)
    if text is None:
        raise RuntimeError("Builder VM did not reach login prompt")

    if "login:" in m.group(1):
        buf.clear()
        os.write(master, b"root\n")
        t2, m2 = read_until(r"(Password:|(?:root@[^:\s]+:[^#]*#|-bash-[0-9.]+#)\s*$)", timeout=30)
        if t2 is None:
            raise RuntimeError("Failed to log into builder VM as root")
        if "Password:" in m2.group(1):
            buf.clear()
            os.write(master, b"lfsbuild\n")
            if wait_for_prompt(timeout=30)[0] is None:
                raise RuntimeError("Failed root password authentication in builder VM")

    # Disable kernel console spam on ttyS0 and mount repo read-only
    prep_cmd = (
        "export PS1='builder# '; "
        "dmesg -n 1; "
        "mkdir -p /mnt/repo; "
        "mountpoint -q /mnt/repo || mount -t 9p -o trans=virtio,version=9p2000.L,ro lfs-repo /mnt/repo"
    )
    buf.clear()
    os.write(master, (prep_cmd + "\n").encode())
    if wait_for_prompt(timeout=30)[0] is None:
        raise RuntimeError("Failed to mount /mnt/repo inside builder VM")

    # Encode command in base64 to avoid serial line-wrapping or quoting issues
    b64 = base64.b64encode(remote_cmd.encode("utf-8")).decode("ascii")
    runner = (
        f"echo '{b64}' | base64 -d > /tmp/run_step.sh; "
        f"bash /tmp/run_step.sh; "
        f"__rc=$?; rm -f /tmp/run_step.sh; "
        f"printf '\\n__EXEC_RC__=%d__\\n' \"$__rc\""
    )
    buf.clear()
    os.write(master, (runner + "\n").encode())

    # Idle timeout (up to 30 min without output) using monotonic clock
    _, rc_match = read_until(r"__EXEC_RC__=(\d+)__", timeout=1800)
    if rc_match is None:
        raise RuntimeError("Timed out or lost VM while executing remote command")

    rc = int(rc_match.group(1))
    wait_for_prompt(timeout=15)

    # Cleanly sync and poweroff
    os.write(master, b"sync; poweroff\n")
    proc.wait(timeout=60)
    sys.exit(rc)
except Exception as exc:
    sys.stderr.write(f"\n[exec-builder ERROR] {exc}\n")
    try:
        proc.terminate()
    except Exception:
        pass
    sys.exit(1)
PYEOF
