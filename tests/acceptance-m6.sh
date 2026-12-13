#!/usr/bin/env bash
set -euo pipefail

# M6 acceptance test:
# 1. Boots the target disk via `scripts/vm/run.sh --disk <image> --monitor <sock>`.
# 2. Verifies tty1 autologin starts seatd + Labwc + an initial foot terminal window
#    with a valid, non-blank virtio-gpu-pci framebuffer screendump.
# 3. Verifies keyboard input works via QEMU `sendkey` into foot (`cd /tmp && mkdir w1`).
# 4. Verifies application launch via `fuzzel` (Alt+F2 -> foot) and window switching via
#    `Alt+Tab` back to window 1 (`mkdir w1ok` in /tmp proves focus switched back).
# 5. Verifies mouse input works (PS/2 IRQ 12 interrupts increase, desktop right-click menu
#    changes framebuffer pixels, and selecting Terminal launches a 3rd foot window).
# 6. Cleans up temp test markers and powers off cleanly.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
TARGET_DISK="${1:-${LFS_WORK_DIR}/vm/lfs-disk.qcow2}"

[[ -f "${TARGET_DISK}" ]] || { echo "ERROR: Target disk not found: ${TARGET_DISK}" >&2; exit 1; }

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/versions.env"
# shellcheck disable=SC1091
source "${REPO_ROOT}/config/blfs-versions.env"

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
tmpdir = tempfile.mkdtemp(prefix="lfs-m6-gui-")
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
    os.write(master, (f"( {cmd} ); printf '__M6_RC=%d__\\n' \"$?\"\n").encode())
    text = read_until(r"__M6_RC=(\d+)__", timeout=timeout)
    if text is None:
        raise RuntimeError(f"Timed out waiting for serial command: {cmd}")
    m = re.search(r"__M6_RC=(\d+)__", text)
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

    def sendkey(self, key, delay=0.05):
        self.cmd(f"sendkey {key}")
        time.sleep(delay)

    def send_text(self, text):
        keymap = {
            " ": "spc",
            "/": "slash",
            ".": "dot",
            "-": "minus",
            "\n": "ret",
        }
        for ch in text:
            if ch in keymap:
                self.sendkey(keymap[ch])
            elif ch.isalnum() and ch.islower() or ch.isdigit():
                self.sendkey(ch)
            else:
                raise ValueError(f"Unsupported character for send_text: {ch!r}")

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
    # P6\nW H\n255\n<rgb bytes>
    m = re.match(rb"^P6\s+(\d+)\s+(\d+)\s+(\d+)\s", raw)
    assert m, f"Invalid PPM header in {path}"
    w, h, maxv = int(m.group(1)), int(m.group(2)), int(m.group(3))
    pixels = raw[m.end():]
    assert w >= 640 and h >= 480 and maxv == 255, f"Unexpected resolution {w}x{h}"
    # Sample pixels across frame to confirm graphical output is non-blank and has >1 color
    sample = {pixels[i:i+3] for i in range(0, min(len(pixels), w * h * 3), 997)}
    assert len(sample) >= 2, f"Framebuffer appears solid/blank (colors={len(sample)})"
    return w, h, hashlib.sha256(pixels).hexdigest(), len(sample)

mon = None
try:
    print("=== 1. Booting LFS Distro VM for M6 GUI acceptance ===")
    if read_until(r"lfs-distro login:", timeout=120) is None:
        raise RuntimeError("VM did not reach 'lfs-distro login:'")
    serial_login_root()
    mon = QemuMonitor(mon_sock)

    print("=== 2. Verifying seatd, Wayland socket, Labwc, and initial foot terminal ===")
    run_serial(
        f"for i in $(seq 1 40); do "
        f"systemctl is-active seatd.service >/dev/null 2>&1 && "
        f"pgrep -u {blfs_user} -x labwc >/dev/null && "
        f"pgrep -u {blfs_user} -x foot >/dev/null && "
        f"ls /run/user/$(id -u {blfs_user})/wayland-* >/dev/null 2>&1 && break; "
        f"sleep 0.5; "
        f"done; "
        f"systemctl is-active seatd.service && "
        f"pgrep -a -u {blfs_user} -x labwc && "
        f"pgrep -a -u {blfs_user} -x foot && "
        f"ls -la /run/user/$(id -u {blfs_user})/wayland-*",
        timeout=35,
    )
    time.sleep(1.0)
    ppm_boot = os.path.join(tmpdir, "01-boot.ppm")
    mon.screendump(ppm_boot)
    w, h, hash_boot, colors_boot = inspect_ppm(ppm_boot)
    print(f"\n[OK] Graphical framebuffer active: {w}x{h} (distinct sampled colors={colors_boot}, sha256={hash_boot[:12]})")

    print("=== 3. Verifying keyboard input into focused foot terminal ===")
    mon.send_text("cd /tmp\n")
    time.sleep(0.3)
    mon.send_text("mkdir w1\n")
    run_serial("for i in $(seq 1 20); do test -d /tmp/w1 && break; sleep 0.25; done; test -d /tmp/w1 && echo KBD_OK", timeout=15)
    print("\n[OK] Keyboard input reached foot window 1 (/tmp/w1 created)")

    print("=== 4. Verifying application launcher (fuzzel) and launching 2nd window ===")
    mon.sendkey("alt-f2", delay=0.1)
    time.sleep(1.0)
    ppm_fuzzel = os.path.join(tmpdir, "02-fuzzel.ppm")
    mon.screendump(ppm_fuzzel)
    _, _, hash_fuzzel, _ = inspect_ppm(ppm_fuzzel)
    assert hash_fuzzel != hash_boot, "Opening fuzzel did not update framebuffer"
    mon.send_text("foot\n")
    run_serial(
        f"for i in $(seq 1 20); do "
        f"[ $(pgrep -u {blfs_user} -x foot | wc -l) -ge 2 ] && break; "
        f"sleep 0.25; "
        f"done; "
        f"[ $(pgrep -u {blfs_user} -x foot | wc -l) -eq 2 ] && echo LAUNCH_OK",
        timeout=20,
    )
    time.sleep(0.6)
    mon.send_text("mkdir /tmp/w2\n")
    run_serial("for i in $(seq 1 20); do test -d /tmp/w2 && break; sleep 0.25; done; test -d /tmp/w2 && echo WIN2_OK", timeout=15)
    print("\n[OK] fuzzel launched 2nd foot terminal and received keyboard input (/tmp/w2)")

    print("=== 5. Verifying window switching via Alt+Tab back to window 1 ===")
    mon.sendkey("alt-tab", delay=0.1)
    time.sleep(0.8)
    # Relative path w1ok resolves inside /tmp ONLY if focus switched back to window 1
    mon.send_text("mkdir w1ok\n")
    run_serial("for i in $(seq 1 20); do test -d /tmp/w1ok && break; sleep 0.25; done; test -d /tmp/w1ok && echo SWITCH_OK", timeout=15)
    print("\n[OK] Alt+Tab switched focus back to window 1 (/tmp/w1ok created in window 1 CWD)")

    print("=== 6. Verifying mouse input (IRQ 12 events, desktop right-click menu, 3rd terminal) ===")
    irq_before_out = run_serial("echo \"IRQ12=$(awk '/^ *12:.*i8042/{print $2+$3+$4+$5}' /proc/interrupts)\"", timeout=10)
    nums_before = re.findall(r"IRQ12=(\d+)", irq_before_out)
    irq_before = int(nums_before[-1]) if nums_before else 0

    ppm_pre_menu = os.path.join(tmpdir, "03-premenu.ppm")
    mon.screendump(ppm_pre_menu)
    _, _, hash_pre_menu, _ = inspect_ppm(ppm_pre_menu)

    # Move pointer to upper-right desktop area outside centered foot windows and right-click
    mon.cmd("mouse_move 2000 -2000")
    time.sleep(0.1)
    mon.cmd("mouse_move -120 120")
    time.sleep(0.1)
    mon.cmd("mouse_button 2")
    time.sleep(0.1)
    mon.cmd("mouse_button 0")
    time.sleep(0.8)

    ppm_menu = os.path.join(tmpdir, "04-menu.ppm")
    mon.screendump(ppm_menu)
    _, _, hash_menu, _ = inspect_ppm(ppm_menu)
    assert hash_menu != hash_pre_menu, "Mouse right-click on desktop did not open Labwc menu"

    # Launch 3rd terminal from menu first item
    mon.sendkey("down", delay=0.1)
    mon.sendkey("ret", delay=0.1)
    run_serial(
        f"for i in $(seq 1 20); do "
        f"[ $(pgrep -u {blfs_user} -x foot | wc -l) -ge 3 ] && break; "
        f"sleep 0.25; "
        f"done; "
        f"[ $(pgrep -u {blfs_user} -x foot | wc -l) -ge 3 ] && echo MENU_LAUNCH_OK",
        timeout=20,
    )
    irq_after_out = run_serial("echo \"IRQ12=$(awk '/^ *12:.*i8042/{print $2+$3+$4+$5}' /proc/interrupts)\"", timeout=10)
    nums_after = re.findall(r"IRQ12=(\d+)", irq_after_out)
    irq_after = int(nums_after[-1]) if nums_after else 0
    assert irq_after > irq_before, f"PS/2 mouse interrupts did not increase ({irq_before} -> {irq_after})"
    print(f"\n[OK] Mouse input verified (i8042 IRQ12 {irq_before}->{irq_after}, Labwc desktop menu rendered and launched terminal)")

    # Clean up test markers and power off cleanly
    run_serial("rm -rf /tmp/w1 /tmp/w2 /tmp/w1ok", timeout=10)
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
    print("\n[PASS] M6 Labwc Wayland session, keyboard/mouse input, fuzzel launcher, and window switching passed.")
except Exception as exc:
    proc.terminate()
    print(f"\n[FAIL] {exc}", file=sys.stderr)
    sys.exit(1)
finally:
    if mon is not None:
        mon.close()
    shutil.rmtree(tmpdir, ignore_errors=True)
PYEOF
