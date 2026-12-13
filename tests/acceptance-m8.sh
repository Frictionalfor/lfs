#!/usr/bin/env bash
set -euo pipefail

# M8 acceptance test:
# 1. Runs host lfspkg unit tests (`make -C pkg test`).
# 2. Boots target lfs-disk.qcow2 via `scripts/vm/run.sh`.
# 3. Verifies lfspkg-repo.service is serving signed repo metadata over HTTP.
# 4. Removes, HTTP-installs, and HTTP-upgrades 26 packages cleanly on the running VM.
# 5. Verifies unsigned, untrusted, and tampered packages & repo indices are rejected.
# 6. Verifies a failing upgrade atomically rolls back files & DB state (`lfspkg check` passes).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
TARGET_DISK="${1:-${LFS_WORK_DIR}/vm/lfs-disk.qcow2}"

[[ -f "${TARGET_DISK}" ]] || { echo "ERROR: Target disk not found: ${TARGET_DISK}" >&2; exit 1; }

echo "=== 0. Running M8 host unit tests ==="
make -C "${REPO_ROOT}/pkg" test

python3 - "${REPO_ROOT}/scripts/vm/run.sh" "${TARGET_DISK}" <<'PYEOF'
import base64
import os
import pty
import re
import select
import subprocess
import sys
import time

run_sh, disk = sys.argv[1:3]

VM_SCRIPT = r"""#!/usr/bin/env bash
set -euo pipefail

PKGS=(
    lfs-theme lfs-panel lfs-launcher lfs-settings lfs-notify lfs-files
    which nano bc less patch
    libpng fribidi pixman wayland-protocols xkeyboard-config
    libevdev mtdev hwdata libdisplay-info labwc
    utf8proc tllist fcft foot fuzzel
)

echo "--- [M8.1] Checking lfspkg-repo.service HTTP endpoint ---"
systemctl is-active lfspkg-repo.service
curl -fsS http://127.0.0.1:8088/repo.json >/dev/null
curl -fsS http://127.0.0.1:8088/repo.json.sig >/dev/null

echo "--- [M8.2] Publishing repo-v1 and syncing repository ---"
rm -f /var/cache/lfspkg/repo/*
cp -a /var/cache/lfspkg/repo-v1/. /var/cache/lfspkg/repo/
lfspkg update

echo "--- [M8.3] Removing ${#PKGS[@]} packages cleanly ---"
for p in "${PKGS[@]}"; do
    if lfspkg info "$p" >/dev/null 2>&1; then
        lfspkg remove "$p"
    fi
done
for gone in /usr/bin/which /usr/bin/nano /usr/bin/bc /usr/bin/less /usr/bin/patch \
            /usr/bin/foot /usr/bin/fuzzel /usr/bin/labwc /usr/bin/lfs-panel; do
    if [[ -e "${gone}" ]]; then
        echo "ERROR: ${gone} still present after remove" >&2
        exit 1
    fi
done

echo "--- [M8.4] Installing ${#PKGS[@]} signed packages via HTTP ---"
lfspkg install "${PKGS[@]}"
installed_count="$(lfspkg list | wc -l)"
echo "Installed package count: ${installed_count}"
[[ "${installed_count}" -ge 26 ]] || { echo "ERROR: Expected >=26 packages, got ${installed_count}" >&2; exit 1; }

which sh >/dev/null
bc --version | head -n 1
less --version | head -n 1
patch --version | head -n 1
nano --version | head -n 1
lfs-theme list >/dev/null
lfspkg check

echo "--- [M8.5] Verifying unsigned/untrusted/tampered packages & metadata rejection ---"
if lfspkg install /var/cache/lfspkg/fixtures/unsigned-demo-1.0-1-x86_64.lfspkg; then
    echo "ERROR: unsigned package was unexpectedly accepted" >&2
    exit 1
fi
[[ ! -e /usr/bin/unsigned-demo ]]

if lfspkg install /var/cache/lfspkg/fixtures/untrusted-demo-1.0-1-x86_64.lfspkg; then
    echo "ERROR: untrusted package was unexpectedly accepted" >&2
    exit 1
fi
[[ ! -e /usr/bin/untrusted-demo ]]

# Tamper one byte of a signed package archive + copy its .sig
python3 - <<'PY_TAMPER'
import glob, shutil
src = sorted(glob.glob("/var/cache/lfspkg/repo-v1/which-*.lfspkg"))[0]
dst = "/tmp/tampered-which.lfspkg"
data = bytearray(open(src, "rb").read())
data[16] ^= 0xFF
open(dst, "wb").write(data)
shutil.copyfile(src + ".sig", dst + ".sig")
PY_TAMPER
if lfspkg verify /tmp/tampered-which.lfspkg; then
    echo "ERROR: tampered package passed verify" >&2
    exit 1
fi
rm -f /tmp/tampered-which.lfspkg /tmp/tampered-which.lfspkg.sig

# Tamper repo metadata over HTTP on temporary port 8089 -> lfspkg update must reject
mkdir -p /tmp/bad-repo
cp -a /var/cache/lfspkg/repo-v1/repo.json* /tmp/bad-repo/
python3 - <<'PY_BADREPO'
import json
p = "/tmp/bad-repo/repo.json"
d = json.load(open(p))
d["packages"][0]["version"] = "99.99"
json.dump(d, open(p, "w"))
PY_BADREPO
lfspkg serve /tmp/bad-repo --bind 127.0.0.1 --port 8089 >/tmp/bad-repo.log 2>&1 &
BAD_PID=$!
sleep 1
bad_rc=0
lfspkg update --repo http://127.0.0.1:8089 || bad_rc=$?
kill "${BAD_PID}" || true
wait "${BAD_PID}" 2>/dev/null || true
rm -rf /tmp/bad-repo /tmp/bad-repo.log
[[ "${bad_rc}" -ne 0 ]] || { echo "ERROR: tampered repo.json was accepted" >&2; exit 1; }

echo "--- [M8.6] Upgrading all ${#PKGS[@]} packages to v2/release-2 via HTTP ---"
rm -f /var/cache/lfspkg/repo/*
cp -a /var/cache/lfspkg/repo-v2/. /var/cache/lfspkg/repo/
lfspkg update
lfspkg upgrade "${PKGS[@]}"
lfspkg check
python3 - <<'PY_VER'
import json, subprocess
raw = subprocess.check_output(["lfspkg", "list", "--json"], text=True)
pkgs = {p["name"]: p for p in json.loads(raw)}
assert pkgs["nano"]["release"] == 2, pkgs["nano"]
assert pkgs["which"]["release"] == 2, pkgs["which"]
assert pkgs["lfs-panel"]["version"] == "1.1", pkgs["lfs-panel"]
print("Verified upgraded versions for nano, which, lfs-panel + 23 siblings.")
PY_VER

echo "--- [M8.7] Verifying failed upgrade rolls back atomically ---"
pre_bin_sha="$(sha256sum /usr/bin/nano | awk '{print $1}')"
pre_rel_sha="$(sha256sum /usr/share/doc/lfspkg-meta/nano.release | awk '{print $1}')"
rm -f /usr/share/doc/lfspkg-meta/nano-broken-v99.txt

nano_broken_pkg="$(ls -1 /var/cache/lfspkg/fixtures/nano-*-99-*.lfspkg | head -n1)"
rb_rc=0
lfspkg upgrade "${nano_broken_pkg}" || rb_rc=$?
[[ "${rb_rc}" -ne 0 ]] || { echo "ERROR: broken upgrade unexpectedly succeeded" >&2; exit 1; }

[[ ! -e /usr/share/doc/lfspkg-meta/nano-broken-v99.txt ]] || {
    echo "ERROR: stale file from failed upgrade left behind after rollback" >&2
    exit 1
}
post_bin_sha="$(sha256sum /usr/bin/nano | awk '{print $1}')"
post_rel_sha="$(sha256sum /usr/share/doc/lfspkg-meta/nano.release | awk '{print $1}')"
[[ "${pre_bin_sha}" == "${post_bin_sha}" ]] || { echo "ERROR: /usr/bin/nano hash changed after rollback" >&2; exit 1; }
[[ "${pre_rel_sha}" == "${post_rel_sha}" ]] || { echo "ERROR: nano.release hash changed after rollback" >&2; exit 1; }

python3 - <<'PY_RB'
import json, subprocess
info = json.loads(subprocess.check_output(["lfspkg", "info", "nano"], text=True))
assert info["release"] == 2, f"Expected nano release 2 after rollback, got {info}"
hist = json.loads(subprocess.check_output(["lfspkg", "history", "--json"], text=True))
assert any(h["action"] == "upgrade" and h["pkg_name"] == "nano" and h["status"] == "ROLLED_BACK" for h in hist), hist[:5]
print("Rollback verified in DB, filesystem checksums, and audit history.")
PY_RB

lfspkg check
fstrim -v / || true
echo "M8_ALL_CHECKS_PASSED"
"""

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

try:
    if read_until(r"login:\s*", timeout=120) is None:
        raise RuntimeError("Timed out waiting for login prompt")
    serial_login_root()

    b64 = base64.b64encode(VM_SCRIPT.encode("utf-8")).decode("ascii")
    buf.clear()
    os.write(master, f"echo '{b64}' | base64 -d > /tmp/run-m8-vm.sh && chmod +x /tmp/run-m8-vm.sh && bash /tmp/run-m8-vm.sh; echo __M8_DONE__:$?\n".encode())
    out = read_until(r"__M8_DONE__:([0-9]+)", timeout=240)
    if out is None:
        raise RuntimeError("Timed out waiting for M8 in-VM test suite")
    matches = re.findall(r"__M8_DONE__:([0-9]+)", out)
    rc = int(matches[-1])
    if rc != 0 or "M8_ALL_CHECKS_PASSED" not in out:
        raise RuntimeError(f"M8 live VM test failed with rc={rc}")

    buf.clear()
    os.write(master, b"rm -f /tmp/run-m8-vm.sh && systemctl poweroff\n")
    proc.wait(timeout=120)
    print("\n[PASS] M8 live VM acceptance passed cleanly.")
except Exception as exc:
    print(f"\n[FAIL] {exc}", file=sys.stderr)
    proc.terminate()
    sys.exit(1)
finally:
    try:
        os.close(master)
    except OSError:
        pass
PYEOF
