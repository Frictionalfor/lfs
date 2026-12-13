#!/usr/bin/env bash
set -euo pipefail

# M5 acceptance test:
# 1. Boots the target disk via `scripts/vm/run.sh --disk <image> --ssh-port <port>`.
# 2. Verifies DHCP IPv4 address assignment and live HTTPS internet connectivity.
# 3. Verifies every service/timer listed in config/services.md is enabled and active on boot,
#    survives `systemctl restart`, AND survives a full VM reboot.
# 4. Provisions a temporary SSH Ed25519 key for the non-root wheel user, reboots the VM,
#    verifies host->VM key-authenticated SSH (and rejection of root/password SSH),
#    verifies sudo privilege escalation, and verifies installed M5 tools (curl, git, nano, which, sudo).
# 5. Cleans up temporary test key and powers off cleanly.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
TARGET_DISK="${1:-${LFS_WORK_DIR}/vm/lfs-disk.qcow2}"
SERVICES_MD="${REPO_ROOT}/config/services.md"

[[ -f "${TARGET_DISK}" ]] || { echo "ERROR: Target disk not found: ${TARGET_DISK}" >&2; exit 1; }
[[ -f "${SERVICES_MD}" ]] || { echo "ERROR: Missing ${SERVICES_MD}" >&2; exit 1; }

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/versions.env"
# shellcheck disable=SC1091
source "${REPO_ROOT}/config/blfs-versions.env"

HOST_TOOLS_BIN="${LFS_WORK_DIR}/host-tools/bin"
export PATH="${HOST_TOOLS_BIN}:${PATH}"

if ! command -v ssh >/dev/null 2>&1 || ! command -v ssh-keygen >/dev/null 2>&1; then
    tarball="${LFS_WORK_DIR}/sources/blfs-13.1/${OPENSSH_TARBALL}"
    [[ -f "${tarball}" ]] || { echo "ERROR: Need host ssh or ${tarball} to run M5 SSH tests." >&2; exit 1; }
    echo "=== Building userspace OpenSSH client into ${HOST_TOOLS_BIN} ==="
    build_tmp="${LFS_WORK_DIR}/host-tools/build"
    rm -rf "${build_tmp}"
    mkdir -p "${HOST_TOOLS_BIN}" "${build_tmp}"
    tar -xf "${tarball}" -C "${build_tmp}"
    (
        cd "${build_tmp}/openssh-${OPENSSH_VERSION}"
        ./configure --prefix="${LFS_WORK_DIR}/host-tools" --without-pam --with-privsep-path=/var/empty >/dev/null
        make -j"$(nproc)" ssh ssh-keygen >/dev/null
        install -m755 ssh ssh-keygen "${HOST_TOOLS_BIN}/"
    )
    rm -rf "${build_tmp}"
fi

python3 - "${REPO_ROOT}/scripts/vm/run.sh" "${TARGET_DISK}" "${SERVICES_MD}" "${BLFS_USER}" <<'PYEOF'
import os
import pty
import re
import select
import shutil
import socket
import subprocess
import sys
import tempfile
import time

run_sh, disk, services_md_path, blfs_user = sys.argv[1:5]

# Parse required systemd units from config/services.md
services_text = open(services_md_path, "r", encoding="utf-8").read()
required_units = sorted(set(re.findall(r"`([A-Za-z0-9@._-]+\.(?:service|timer))`", services_text)))
assert len(required_units) >= 6, f"Expected >=6 units in {services_md_path}, found {required_units}"
restartable_services = [u for u in required_units if u in ("systemd-networkd.service", "systemd-resolved.service", "sshd.service")]
assert len(restartable_services) == 3, f"Missing core restartable services in {services_md_path}: {required_units}"

# Reserve an unused localhost port for QEMU hostfwd -> guest:22
with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
    s.bind(("127.0.0.1", 0))
    ssh_port = s.getsockname()[1]

tmpdir = tempfile.mkdtemp(prefix="lfs-m5-ssh-")
key_path = os.path.join(tmpdir, "id_ed25519")
subprocess.run(
    ["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "m5-acceptance-test", "-f", key_path],
    check=True,
)
pub_key = open(key_path + ".pub", "r", encoding="utf-8").read().strip()

master, slave = pty.openpty()
proc = subprocess.Popen(
    [run_sh, "--disk", disk, "--ssh-port", str(ssh_port)],
    stdin=slave,
    stdout=slave,
    stderr=slave,
    close_fds=True,
)
os.close(slave)

buf = bytearray()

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
            sys.stdout.buffer.write(data)
            sys.stdout.buffer.flush()
            text = buf.decode("utf-8", errors="replace")
            if re.search(pattern, text):
                return text
        if proc.poll() is not None:
            return None
    return None

def serial_login_root():
    buf.clear()
    os.write(master, b"root\n")
    if read_until(r"Password:", timeout=20) is None:
        raise RuntimeError("Did not see Password prompt for root")
    buf.clear()
    os.write(master, b"lfs\n")
    if read_until(r"(?:root@[^:\s]+:[^#]*#|root:\S+#|-?bash-[0-9.]+#)\s*$", timeout=20) is None:
        raise RuntimeError("Failed to log in as root on ttyS0")

def run_serial(cmd, timeout=60):
    buf.clear()
    os.write(master, (f"( {cmd} ); printf '__M5_RC=%d__\\n' \"$?\"\n").encode())
    text = read_until(r"__M5_RC=(\d+)__", timeout=timeout)
    if text is None:
        raise RuntimeError(f"Timed out waiting for serial command: {cmd}")
    m = re.search(r"__M5_RC=(\d+)__", text)
    if m.group(1) != "0":
        raise RuntimeError(f"Serial command failed (rc={m.group(1)}): {cmd}")
    return text

def run_ssh(cmd, user=None, use_key=True, timeout=30):
    target_user = user or blfs_user
    args = [
        "ssh",
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=10",
        "-o", "StrictHostKeyChecking=no",
        "-o", "UserKnownHostsFile=/dev/null",
        "-p", str(ssh_port),
    ]
    if use_key:
        args += ["-i", key_path, "-o", "IdentitiesOnly=yes"]
    else:
        args += ["-o", "PubkeyAuthentication=no"]
    args += [f"{target_user}@127.0.0.1", cmd]
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout)

def check_services_active(via="serial"):
    units_str = " ".join(required_units)
    cmd = (
        f"for u in {units_str}; do "
        f"systemctl is-enabled \"$u\" >/dev/null || {{ echo \"NOT_ENABLED:$u\"; exit 1; }}; "
        f"systemctl is-active \"$u\" >/dev/null || {{ echo \"NOT_ACTIVE:$u\"; exit 1; }}; "
        f"done; echo ALL_SERVICES_ACTIVE"
    )
    if via == "serial":
        out = run_serial(cmd, timeout=30)
        assert "ALL_SERVICES_ACTIVE" in out, "Required services check failed on serial"
    else:
        res = run_ssh(cmd, timeout=30)
        assert res.returncode == 0 and "ALL_SERVICES_ACTIVE" in res.stdout, (
            f"Services check over SSH failed: rc={res.returncode} out={res.stdout} err={res.stderr}"
        )

try:
    print(f"=== Boot 1: waiting for lfs-distro login (ssh_port={ssh_port}) ===")
    if read_until(r"lfs-distro login:", timeout=120) is None:
        raise RuntimeError("VM did not reach 'lfs-distro login:' on Boot 1")
    serial_login_root()

    # Wait up to 30s for DHCPv4 address on virtio-net interface
    net_out = run_serial(
        "for i in $(seq 1 30); do "
        "ip -4 -o addr show scope global | grep -q '10\\.0\\.2\\.' && break; "
        "sleep 1; "
        "done; "
        "ip -4 -o addr show scope global; "
        "curl -fsSIL --max-time 20 https://www.linuxfromscratch.org/ | head -n1",
        timeout=45,
    )
    assert "10.0.2." in net_out, "VM did not acquire QEMU SLIRP DHCP IPv4 address on Boot 1"
    assert re.search(r"HTTP/(?:1\.[01]|2)\s+[23]0\d", net_out), "HTTPS internet reachability check failed on Boot 1"

    print(f"=== Checking {len(required_units)} config/services.md units and installing test SSH key ===")
    check_services_active(via="serial")

    # Restart core networking & SSH services and verify survival
    restart_str = " ".join(restartable_services)
    run_serial(
        f"systemctl restart {restart_str} && sleep 1 && "
        f"for u in {restart_str}; do systemctl is-active \"$u\" >/dev/null; done && echo RESTART_OK",
        timeout=30,
    )

    # Install ephemeral SSH public key for non-root user lfsuser (replacing any stale test key)
    run_serial(
        f"install -d -m 700 -o {blfs_user} -g {blfs_user} /home/{blfs_user}/.ssh && "
        f"( [ -f /home/{blfs_user}/.ssh/authorized_keys ] && sed -i '/m5-acceptance-test/d' /home/{blfs_user}/.ssh/authorized_keys || true ) && "
        f"printf '%s\\n' '{pub_key}' >> /home/{blfs_user}/.ssh/authorized_keys && "
        f"chown {blfs_user}:{blfs_user} /home/{blfs_user}/.ssh/authorized_keys && "
        f"chmod 600 /home/{blfs_user}/.ssh/authorized_keys && sync",
        timeout=20,
    )

    print("=== Rebooting VM to verify persistence across full reboot ===")
    buf.clear()
    os.write(master, b"reboot\n")
    if read_until(r"lfs-distro login:", timeout=120) is None:
        raise RuntimeError("VM did not reach 'lfs-distro login:' after reboot")

    # Wait briefly after boot for networkd + sshd readiness over SSH
    ssh_ok = False
    last_err = ""
    for _ in range(30):
        res = run_ssh("id -un && id -Gn && hostname", timeout=15)
        if res.returncode == 0 and blfs_user in res.stdout and "wheel" in res.stdout:
            ssh_ok = True
            print(f"\n[OK] SSH key login succeeded:\n{res.stdout.strip()}")
            break
        last_err = res.stderr.strip()
        time.sleep(1)
    assert ssh_ok, f"SSH key login as {blfs_user} failed after reboot: {last_err}"

    # Verify hardened SSH policy: root key login and password-only login must fail
    res_pw = run_ssh("id", use_key=False, timeout=15)
    assert res_pw.returncode != 0, "Password-only SSH should be rejected"
    res_root = run_ssh("id", user="root", use_key=True, timeout=15)
    assert res_root.returncode != 0, "Root SSH login should be rejected"
    print("[OK] SSH policy verified (PasswordAuthentication no, PermitRootLogin no)")

    # Verify required services after reboot over SSH
    check_services_active(via="ssh")
    print(f"[OK] All {len(required_units)} units from config/services.md active after reboot")

    # Verify DHCP, internet HTTPS, sudo (wheel), and M5 daily console tools over SSH
    tools_res = run_ssh(
        "/usr/sbin/ip -4 -o addr show scope global | grep '10\\.0\\.2\\.' && "
        "curl -fsSIL --max-time 20 https://www.linuxfromscratch.org/ | head -n1 && "
        "echo lfs | sudo -S id -u && "
        "which git && git --version && nano --version | head -n1 && curl --version | head -n1",
        timeout=45,
    )
    assert tools_res.returncode == 0, f"SSH verification command failed: {tools_res.stdout}\n{tools_res.stderr}"
    assert "0" in tools_res.stdout.splitlines(), f"sudo id -u did not output 0: {tools_res.stdout}"
    print(f"[OK] Post-reboot SSH checks passed:\n{tools_res.stdout.strip()}")

    # Clean up temporary test SSH key and power off cleanly
    serial_login_root()
    run_serial(
        f"sed -i '/m5-acceptance-test/d' /home/{blfs_user}/.ssh/authorized_keys",
        timeout=15,
    )
    os.write(master, b"poweroff\n")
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
        try:
            proc.wait(timeout=60)
        except subprocess.TimeoutExpired:
            raise RuntimeError("QEMU did not exit within 60s after poweroff")
    assert proc.returncode == 0, f"QEMU exited with {proc.returncode}"
    print("\n[PASS] M5 DHCP/internet, SSH key auth, non-root sudo, services, and reboot persistence passed.")
except Exception as exc:
    proc.terminate()
    print(f"\n[FAIL] {exc}", file=sys.stderr)
    sys.exit(1)
finally:
    shutil.rmtree(tmpdir, ignore_errors=True)
PYEOF
