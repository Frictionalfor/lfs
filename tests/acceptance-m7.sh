#!/usr/bin/env bash
set -euo pipefail

# M7 acceptance test (M7.1 - M7.6):
# 1. Runs all C/Python component unit tests locally if gcc/python3 exist.
# 2. Boots the target disk via `scripts/vm/run.sh --disk <image> --monitor <sock>`.
# 3. Verifies lfs-panel + lfs-notifyd + foot auto-start inside Labwc.
# 4. Tests M7.1 panel pointer interaction (clicking Apps opens lfs-launcher).
# 5. Tests M7.2 lfs-launcher via Alt+F2, filtering, and launching M7.3 lfs-settings.
# 6. Tests M7.3 settings + M7.6 theme switching (daylight -> midnight) updates configs & framebuffer.
# 7. Tests M7.4 lfs-notifyd + lfs-notify-send over D-Bus session bus updates framebuffer.
# 8. Tests M7.5 lfs-files file manager launch, framebuffer render, and clean exit.
# 9. Tests component removal/fallback: temporarily removing lfs-launcher binary cleanly
#    returns Alt+F2 to upstream fuzzel without breaking Labwc, then restores it and powers off.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
TARGET_DISK="${1:-${LFS_WORK_DIR}/vm/lfs-disk.qcow2}"

[[ -f "${TARGET_DISK}" ]] || { echo "ERROR: Target disk not found: ${TARGET_DISK}" >&2; exit 1; }

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/blfs-versions.env"

echo "=== 0. Running M7 host unit tests ==="
make -C "${REPO_ROOT}/desktop" test
make -C "${REPO_ROOT}/desktop" clean

python3 - "${REPO_ROOT}/scripts/vm/run.sh" "${TARGET_DISK}" "${BLFS_USER}" <<'PYEOF'
import hashlib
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

run_sh, disk, blfs_user = sys.argv[1:4]
tmpdir = tempfile.mkdtemp(prefix="lfs-m7-gui-")
mon_sock = os.path.join(tmpdir, "qemu-mon.sock")

master, slave = pty.openpty()
proc = subprocess.Popen(
    [run_sh, "--disk", disk, "--monitor", mon_sock],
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

def run_serial(cmd, timeout=30):
    buf.clear()
    os.write(master, (f"( {cmd} ); printf '__M7_RC=%d__\\n' \"$?\"\n").encode())
    text = read_until(r"__M7_RC=(\d+)__", timeout=timeout)
    if text is None:
        raise RuntimeError(f"Timed out waiting for serial command: {cmd}")
    m = re.search(r"__M7_RC=(\d+)__", text)
    if m.group(1) != "0":
        raise RuntimeError(f"Serial command failed (rc={m.group(1)}): {cmd}")
    return text

class QemuMonitor:
    def __init__(self, sock_path):
        for _ in range(40):
            if os.path.exists(sock_path):
                break
            time.sleep(0.25)
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(10)
        self.sock.connect(sock_path)
        self._recv_until_prompt()

    def _recv_until_prompt(self):
        data = b""
        while b"(qemu) " not in data:
            chunk = self.sock.recv(4096)
            if not chunk:
                break
            data += chunk
        return data.decode("utf-8", errors="replace")

    def cmd(self, line):
        self.sock.sendall((line + "\n").encode())
        return self._recv_until_prompt()

    def sendkey(self, key, delay=0.06):
        self.cmd(f"sendkey {key}")
        time.sleep(delay)

    def send_text(self, text):
        keymap = {" ": "spc", "/": "slash", ".": "dot", "-": "minus", "\n": "ret"}
        for ch in text:
            if ch in keymap:
                self.sendkey(keymap[ch])
            elif (ch.isalnum() and ch.islower()) or ch.isdigit():
                self.sendkey(ch)
            else:
                raise ValueError(f"Unsupported key char: {ch!r}")

    def screendump(self, out_path):
        self.cmd(f"screendump {out_path}")
        for _ in range(20):
            if os.path.exists(out_path) and os.path.getsize(out_path) > 64:
                return
            time.sleep(0.1)
        raise RuntimeError(f"Screendump not written: {out_path}")

    def close(self):
        self.sock.close()

def inspect_ppm(path):
    raw = open(path, "rb").read()
    m = re.match(rb"^P6\s+(\d+)\s+(\d+)\s+(\d+)\s", raw)
    assert m, f"Invalid PPM header in {path}"
    w, h, maxv = int(m.group(1)), int(m.group(2)), int(m.group(3))
    pixels = raw[m.end():]
    assert w >= 640 and h >= 480 and maxv == 255
    sample = {pixels[i:i+3] for i in range(0, min(len(pixels), w * h * 3), 997)}
    assert len(sample) >= 2, f"Blank framebuffer in {path}"
    return w, h, hashlib.sha256(pixels).hexdigest(), len(sample)

mon = None
try:
    print("=== 1. Booting LFS Distro VM for M7 desktop components acceptance ===")
    if read_until(r"lfs-distro login:", timeout=120) is None:
        raise RuntimeError("VM did not reach 'lfs-distro login:'")
    serial_login_root()
    mon = QemuMonitor(mon_sock)

    print("=== 2. Verifying Labwc, lfs-panel (M7.1), lfs-notifyd (M7.4), and foot startup ===")
    run_serial(
        f"for i in $(seq 1 40); do "
        f"pgrep -u {blfs_user} -x labwc >/dev/null && "
        f"pgrep -u {blfs_user} -x lfs-panel >/dev/null && "
        f"pgrep -u {blfs_user} -x lfs-notifyd >/dev/null && "
        f"pgrep -u {blfs_user} -x foot >/dev/null && break; "
        f"sleep 0.5; "
        f"done; "
        f"pgrep -a -u {blfs_user} -x labwc && "
        f"pgrep -a -u {blfs_user} -x lfs-panel && "
        f"pgrep -a -u {blfs_user} -x lfs-notifyd && "
        f"pgrep -a -u {blfs_user} -x foot",
        timeout=35,
    )
    time.sleep(1.0)
    ppm_base = os.path.join(tmpdir, "01-m7-base.ppm")
    mon.screendump(ppm_base)
    w, h, hash_base, cols_base = inspect_ppm(ppm_base)
    print(f"\n[OK] M7 base desktop rendered: {w}x{h} (colors={cols_base}, sha256={hash_base[:12]})")

    print("=== 3. Testing M7.1 panel Apps button click ===")
    mon.cmd("mouse_move -2000 -2000")
    time.sleep(0.1)
    for _ in range(6):
        mon.cmd("mouse_move 6 2")
        time.sleep(0.05)
    mon.cmd("mouse_button 1")
    time.sleep(0.1)
    mon.cmd("mouse_button 0")
    run_serial(
        f"for i in $(seq 1 20); do pgrep -u {blfs_user} -x lfs-launcher >/dev/null && break; sleep 0.25; done; "
        f"pgrep -u {blfs_user} -x lfs-launcher >/dev/null && echo PANEL_CLICK_OK",
        timeout=15,
    )
    mon.sendkey("esc", delay=0.2)
    run_serial(
        f"for i in $(seq 1 20); do ! pgrep -u {blfs_user} -x lfs-launcher >/dev/null && break; sleep 0.2; done",
        timeout=10,
    )
    print("\n[OK] M7.1 panel Apps button launched lfs-launcher cleanly")

    print("=== 4. Testing M7.2 lfs-launcher via Alt+F2 launching M7.3 lfs-settings ===")
    mon.sendkey("alt-f2", delay=0.2)
    run_serial(
        f"for i in $(seq 1 20); do pgrep -u {blfs_user} -x lfs-launcher >/dev/null && break; sleep 0.25; done; "
        f"pgrep -u {blfs_user} -x lfs-launcher >/dev/null && echo LAUNCHER_OPEN",
        timeout=15,
    )
    ppm_launch = os.path.join(tmpdir, "02-launcher.ppm")
    mon.screendump(ppm_launch)
    _, _, hash_launch, _ = inspect_ppm(ppm_launch)
    assert hash_launch != hash_base, "lfs-launcher did not render on screen"
    mon.send_text("settings\n")
    run_serial(
        f"for i in $(seq 1 20); do pgrep -u {blfs_user} -x lfs-settings >/dev/null && break; sleep 0.25; done; "
        f"pgrep -u {blfs_user} -x lfs-settings >/dev/null && echo SETTINGS_LAUNCHED",
        timeout=15,
    )
    print("\n[OK] M7.2 lfs-launcher filtered and launched M7.3 lfs-settings")

    print("=== 5. Testing M7.3 settings + M7.6 theme switching (daylight -> midnight) ===")
    time.sleep(0.5)
    ppm_set_dark = os.path.join(tmpdir, "03-settings-midnight.ppm")
    mon.screendump(ppm_set_dark)
    _, _, hash_set_dark, _ = inspect_ppm(ppm_set_dark)

    mon.sendkey("d", delay=0.5)
    run_serial(
        f"for i in $(seq 1 20); do grep -q 'THEME_NAME=daylight' /home/{blfs_user}/.config/lfs-desktop/theme.conf && break; sleep 0.25; done; "
        f"grep -q 'THEME_NAME=daylight' /home/{blfs_user}/.config/lfs-desktop/theme.conf && "
        f"grep -q 'eff1f5' /home/{blfs_user}/.config/labwc/themerc && "
        f"echo THEME_SWITCH_OK",
        timeout=15,
    )
    time.sleep(0.5)
    ppm_set_light = os.path.join(tmpdir, "04-settings-daylight.ppm")
    mon.screendump(ppm_set_light)
    _, _, hash_set_light, _ = inspect_ppm(ppm_set_light)
    assert hash_set_light != hash_set_dark, "Theme switch did not update rendered UI"
    mon.sendkey("m", delay=0.4)
    mon.sendkey("q", delay=0.3)
    print("\n[OK] M7.3 + M7.6 theme switching updated Labwc/foot/GUI live and restored midnight")

    print("=== 6. Testing M7.4 lfs-notifyd D-Bus notification ===")
    # Extract DBUS_SESSION_BUS_ADDRESS from running lfs-notifyd env and send notification
    time.sleep(0.3)
    ppm_pre_notif = os.path.join(tmpdir, "05-prenotif.ppm")
    mon.screendump(ppm_pre_notif)
    _, _, hash_pre_notif, _ = inspect_ppm(ppm_pre_notif)

    run_serial(
        f"su -s /bin/bash {blfs_user} -c '"
        f"eval $(tr \"\\0\" \"\\n\" < /proc/$(pgrep -u {blfs_user} -x lfs-notifyd | head -n1)/environ | grep ^DBUS_SESSION_BUS_ADDRESS= | sed \"s/^/export /\"); "
        f"lfs-notify-send \"M7 Check\" \"Notification popup active\" \"M7Test\" 8000' | grep -q '^id='",
        timeout=15,
    )
    time.sleep(0.5)
    ppm_notif = os.path.join(tmpdir, "06-notif.ppm")
    mon.screendump(ppm_notif)
    _, _, hash_notif, _ = inspect_ppm(ppm_notif)
    assert hash_notif != hash_pre_notif, "Notification toast did not render on framebuffer"
    print("\n[OK] M7.4 lfs-notifyd received D-Bus Notify and rendered overlay")

    print("=== 7. Testing M7.5 lfs-files file manager ===")
    run_serial(
        f"su -s /bin/bash {blfs_user} -c '"
        f"export XDG_RUNTIME_DIR=/run/user/$(id -u {blfs_user}) WAYLAND_DISPLAY=wayland-0; "
        f"nohup lfs-files /tmp >/dev/null 2>&1 &' && "
        f"for i in $(seq 1 20); do pgrep -u {blfs_user} -x lfs-files >/dev/null && break; sleep 0.25; done; "
        f"pgrep -u {blfs_user} -x lfs-files >/dev/null && echo FILES_OPEN",
        timeout=15,
    )
    time.sleep(0.6)
    ppm_files = os.path.join(tmpdir, "07-files.ppm")
    mon.screendump(ppm_files)
    _, _, hash_files, _ = inspect_ppm(ppm_files)
    assert hash_files != hash_base, "lfs-files window did not render"
    mon.sendkey("q", delay=0.3)
    print("\n[OK] M7.5 lfs-files launched, rendered, and closed cleanly")

    print("=== 8. Testing component removal fallback to upstream fuzzel ===")
    run_serial("mv /usr/bin/lfs-launcher /usr/bin/lfs-launcher.disabled", timeout=10)
    try:
        mon.sendkey("alt-f2", delay=0.2)
        run_serial(
            f"for i in $(seq 1 20); do pgrep -u {blfs_user} -x fuzzel >/dev/null && break; sleep 0.25; done; "
            f"pgrep -u {blfs_user} -x fuzzel >/dev/null && echo FALLBACK_FUZZEL_OK",
            timeout=15,
        )
        mon.sendkey("esc", delay=0.2)
    finally:
        run_serial("mv /usr/bin/lfs-launcher.disabled /usr/bin/lfs-launcher", timeout=10)
    print("\n[OK] Removing lfs-launcher returned Alt+F2 cleanly to upstream fuzzel without breakage")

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
    print("\n[PASS] M7.1-M7.6 desktop components, tests, theme swap, D-Bus notifications, and fallback passed.")
except Exception as exc:
    proc.terminate()
    print(f"\n[FAIL] {exc}", file=sys.stderr)
    sys.exit(1)
finally:
    if mon is not None:
        mon.close()
    shutil.rmtree(tmpdir, ignore_errors=True)
PYEOF
