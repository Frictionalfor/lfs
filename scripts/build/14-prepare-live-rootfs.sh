#!/usr/bin/env bash
set -euo pipefail

# M9: Inside builder VM, install dosfstools, rebuild Linux kernel with SquashFS/OverlayFS/
# USB/ISO9660 support, install lfs-install & lfs-recover + systemd recovery target,
# build LFS-pure initrd.img, and export vmlinuz, initrd.img, and rootfs.tar to LFS-EXPORT.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export LFS="${LFS:-/mnt/lfs}"
SOURCES_DEV="${SOURCES_DEV:-/dev/vdc}"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: 14-prepare-live-rootfs.sh must run as root." >&2
    exit 1
fi

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/versions.env"
# shellcheck disable=SC1091
source "${REPO_ROOT}/config/m9-versions.env"

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot

mkdir -pv /mnt/sources
if [[ -b "${SOURCES_DEV}" ]] && ! mountpoint -q /mnt/sources; then
    mount -o ro "${SOURCES_DEV}" /mnt/sources
fi

EXPORT_DEV="$(blkid -L LFS-EXPORT || true)"
[[ -n "${EXPORT_DEV}" && -b "${EXPORT_DEV}" ]] || {
    echo "ERROR: Missing LFS-EXPORT read-write export disk (--rw-disk)." >&2
    exit 1
}
mkdir -pv /mnt/export
mountpoint -q /mnt/export || mount "${EXPORT_DEV}" /mnt/export

mkdir -pv "${LFS}/mnt/repo"
if ! mountpoint -q "${LFS}/mnt/repo"; then
    mount --bind "${REPO_ROOT}" "${LFS}/mnt/repo"
    mount -o remount,ro,bind "${LFS}/mnt/repo"
fi

copied_tarballs=()
cleanup() {
    for f in "${copied_tarballs[@]:-}"; do
        rm -f "${f}" || true
    done
    if mountpoint -q "${LFS}/mnt/repo"; then
        umount "${LFS}/mnt/repo" || true
    fi
    if mountpoint -q /mnt/export; then
        umount /mnt/export || true
    fi
}
trap cleanup EXIT

mkdir -pv "${LFS}/sources"
for tb in "${DOSFSTOOLS_TARBALL}" "${LINUX_TARBALL}"; do
    dst="${LFS}/sources/${tb}"
    if [[ ! -f "${dst}" ]]; then
        src="/mnt/sources/${tb}"
        [[ -f "${src}" ]] || { echo "ERROR: Missing ${tb} on ${SOURCES_DEV}" >&2; exit 1; }
        cp -v "${src}" "${dst}"
        copied_tarballs+=("${dst}")
    fi
done

echo "=== [1/5] Installing dosfstools inside chroot ==="
chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    MAKEFLAGS="-j$(nproc)" \
    /bin/bash --login -euo pipefail -s << 'CHROOT_DOSFS'
REPO_ROOT=/mnt/repo \
RUN_TESTS=none \
STAMP_DIR=/var/lib/lfs-build/m9-stamps \
    bash /mnt/repo/scripts/build/run-recipe.sh /mnt/repo/config/recipes/m9/01-dosfstools.recipe
command -v mkfs.fat
CHROOT_DOSFS

echo "=== [2/5] Ensuring Linux-${LINUX_VERSION} has SquashFS + OverlayFS + USB ==="
if [[ "${FORCE_KERNEL:-0}" -ne 1 ]] \
    && grep -q "^CONFIG_SQUASHFS=y" "${LFS}/boot/config-${LINUX_VERSION}" 2>/dev/null \
    && grep -q "^CONFIG_OVERLAY_FS=y" "${LFS}/boot/config-${LINUX_VERSION}" 2>/dev/null; then
    echo "[SKIP] Kernel ${LINUX_VERSION} already includes SquashFS and OverlayFS."
else
    bash "${REPO_ROOT}/scripts/build/kernel.sh"
fi

# kernel.sh unmounts ${LFS}/mnt/repo in its EXIT trap; ensure it stays bound
mkdir -pv "${LFS}/mnt/repo"
if ! mountpoint -q "${LFS}/mnt/repo"; then
    mount --bind "${REPO_ROOT}" "${LFS}/mnt/repo"
    mount -o remount,ro,bind "${LFS}/mnt/repo"
fi

echo "=== [3/5] Installing lfs-install / lfs-recover and systemd recovery target ==="
chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    /bin/bash --login -euo pipefail -s << 'CHROOT_INST'
rm -rf /tmp/lfs-inst-build
cp -a /mnt/repo/installer /tmp/lfs-inst-build
make -C /tmp/lfs-inst-build test
make -C /tmp/lfs-inst-build PREFIX=/usr install
rm -rf /tmp/lfs-inst-build

mkdir -p /.live/medium /.live/rootfs

cat > /usr/lib/systemd/system/lfs-recovery.target << 'EOF'
[Unit]
Description=LFS Distro Recovery Mode
Documentation=man:systemd.special(7)
Requires=systemd-udevd.service systemd-journald.service lfs-recovery@ttyS0.service lfs-recovery@tty1.service
After=systemd-udevd.service systemd-journald.service
AllowIsolate=yes
EOF

cat > /usr/lib/systemd/system/lfs-recovery@.service << 'EOF'
[Unit]
Description=LFS Recovery Console on %I
BindsTo=dev-%i.device
After=dev-%i.device systemd-udevd.service
IgnoreOnIsolate=yes

[Service]
Type=idle
ExecStart=/usr/sbin/lfs-recover menu
Restart=always
StandardInput=tty
StandardOutput=tty
StandardError=tty
TTYPath=/dev/%I
TTYReset=yes
TTYVHangup=yes
KillMode=process

[Install]
WantedBy=lfs-recovery.target
EOF

command -v lfs-install
command -v lfs-recover
mkdir -p /var/lib/lfs-build/m9-stamps
date -u +"%Y-%m-%dT%H:%M:%SZ m9-installer=installed" > /var/lib/lfs-build/m9-stamps/installer
CHROOT_INST

echo "=== [4/5] Building LFS-pure initramfs (initrd.img) ==="
chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    PATH=/usr/bin:/usr/sbin \
    /bin/bash --login -euo pipefail -s << 'CHROOT_INITRD'
rm -rf /tmp/initrd-root /tmp/initrd.img
mkdir -p /tmp/initrd-root/{bin,sbin,etc,lib,lib64,usr/bin,usr/sbin,usr/lib,proc,sys,dev,run,newroot}
ln -s /usr/bin/bash /tmp/initrd-root/bin/sh

copy_bin() {
    local b="$1"
    local real_b
    real_b="$(readlink -f "$b")"
    install -Dm755 "$real_b" "/tmp/initrd-root/usr/bin/$(basename "$b")"
    ln -sf "../usr/bin/$(basename "$b")" "/tmp/initrd-root/bin/$(basename "$b")" 2>/dev/null || true
    ln -sf "../usr/bin/$(basename "$b")" "/tmp/initrd-root/sbin/$(basename "$b")" 2>/dev/null || true

    local dep
    while IFS= read -r dep; do
        [[ -n "$dep" && -e "$dep" ]] || continue
        local dst="/tmp/initrd-root${dep}"
        if [[ ! -e "$dst" ]]; then
            mkdir -p "$(dirname "$dst")"
            cp -L "$dep" "$dst"
            chmod 755 "$dst"
        fi
    done < <(ldd "$real_b" 2>/dev/null | grep -oE '/[^[:space:]]+' || true)
}

for tool in /usr/bin/bash /usr/bin/mount /usr/bin/umount /usr/sbin/losetup \
            /usr/sbin/blkid /usr/sbin/switch_root /usr/bin/mkdir /usr/bin/sleep \
            /usr/bin/cat /usr/bin/ls /usr/bin/seq /usr/bin/head /usr/bin/dmesg; do
    copy_bin "$tool"
done

cat > /tmp/initrd-root/init << 'EOF'
#!/bin/sh
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev 2>/dev/null || true
mkdir -p /dev/pts /run/live/medium /run/live/rootfs /run/live/overlay /newroot
mount -t devpts devpts /dev/pts 2>/dev/null || true

LIVE_DEV=""
for _ in $(seq 1 60); do
    LIVE_DEV="$(blkid -L LFS_LIVE 2>/dev/null | head -n1 || true)"
    if [ -n "$LIVE_DEV" ] && [ -b "$LIVE_DEV" ]; then
        break
    fi
    for dev in /dev/sr0 /dev/sr1 /dev/vd* /dev/sd* /dev/nvme*; do
        [ -b "$dev" ] || continue
        if mount -t iso9660 -o ro "$dev" /run/live/medium 2>/dev/null; then
            if [ -f /run/live/medium/live/filesystem.squashfs ]; then
                LIVE_DEV="$dev"
                umount /run/live/medium 2>/dev/null || true
                break 2
            fi
            umount /run/live/medium 2>/dev/null || true
        fi
    done
    sleep 0.25
done

if [ -z "$LIVE_DEV" ]; then
    echo "FATAL: Live medium (LFS_LIVE) not found."
    exec /bin/sh
fi

mount -t iso9660 -o ro "$LIVE_DEV" /run/live/medium
mount -t squashfs -o loop,ro /run/live/medium/live/filesystem.squashfs /run/live/rootfs
mount -t tmpfs -o size=1G tmpfs /run/live/overlay
mkdir -p /run/live/overlay/upper /run/live/overlay/work
mount -t overlay overlay -o lowerdir=/run/live/rootfs,upperdir=/run/live/overlay/upper,workdir=/run/live/overlay/work /newroot

mkdir -p /newroot/.live/medium /newroot/.live/rootfs
mount --move /run/live/medium /newroot/.live/medium
mount --move /run/live/rootfs /newroot/.live/rootfs

exec switch_root /newroot /sbin/init
EOF
chmod 755 /tmp/initrd-root/init

chroot /tmp/initrd-root /bin/sh -c "echo INITRD_SANITY_OK"

python3 - <<'PYCPIO'
import gzip, os, stat
from pathlib import Path

root = Path("/tmp/initrd-root")
buf = bytearray()
ino = 1

def pad4(n):
    return (-n) % 4

def write_entry(arcname: str, st_mode: int, mtime: int, nlink: int, data: bytes):
    global ino
    name_b = arcname.encode("utf-8") + b"\x00"
    hdr = (
        f"070701{ino:08x}{st_mode:08x}{0:08x}{0:08x}"
        f"{nlink:08x}{mtime:08x}{len(data):08x}"
        f"{0:08x}{0:08x}{0:08x}{0:08x}{len(name_b):08x}{0:08x}"
    ).encode("ascii")
    buf.extend(hdr)
    buf.extend(name_b)
    buf.extend(b"\x00" * pad4(len(hdr) + len(name_b)))
    buf.extend(data)
    buf.extend(b"\x00" * pad4(len(data)))
    ino += 1

for dirpath, dirs, files in os.walk(root, topdown=True, followlinks=False):
    dirs.sort()
    files.sort()
    rel_dir = Path(dirpath).relative_to(root).as_posix()
    for name in dirs + files:
        p = Path(dirpath) / name
        arc = name if rel_dir == "." else f"{rel_dir}/{name}"
        st = p.lstat()
        if stat.S_ISLNK(st.st_mode):
            write_entry(arc, stat.S_IFLNK | 0o777, int(st.st_mtime), 1, os.readlink(p).encode())
        elif stat.S_ISDIR(st.st_mode):
            write_entry(arc, stat.S_IFDIR | stat.S_IMODE(st.st_mode), int(st.st_mtime), 2, b"")
        elif stat.S_ISREG(st.st_mode):
            write_entry(arc, stat.S_IFREG | stat.S_IMODE(st.st_mode), int(st.st_mtime), 1, p.read_bytes())

write_entry("TRAILER!!!", 0, 0, 1, b"")
with gzip.open("/tmp/initrd.img", "wb") as gz:
    gz.write(bytes(buf))
PYCPIO
ls -lh /tmp/initrd.img
CHROOT_INITRD

echo "=== [5/5] Exporting vmlinuz, initrd.img, and rootfs.tar to /mnt/export ==="
rm -f /mnt/export/vmlinuz /mnt/export/initrd.img /mnt/export/rootfs.tar

# Find vmlinuz using glob pattern (avoids hardcoded version)
vmlinuz_path=$(ls -1 "${LFS}/boot/vmlinuz-"* 2>/dev/null | head -n1)
[[ -n "${vmlinuz_path}" && -f "${vmlinuz_path}" ]] || { echo "ERROR: No vmlinuz found in ${LFS}/boot/" >&2; exit 1; }
cp -v "${vmlinuz_path}" /mnt/export/vmlinuz

mv -v "${LFS}/tmp/initrd.img" /mnt/export/initrd.img
rm -rf "${LFS}/tmp/initrd-root"

tar --numeric-owner --one-file-system -C "${LFS}" \
    --exclude='./sources/*' \
    --exclude='./tmp/*' \
    --exclude='./var/tmp/*' \
    --exclude='./run/*' \
    --exclude='./proc/*' \
    --exclude='./sys/*' \
    --exclude='./dev/*' \
    --exclude='./mnt/*' \
    --exclude='./boot/efi/*' \
    --exclude='./.live/medium/*' \
    --exclude='./.live/rootfs/*' \
    --exclude='./etc/fstab' \
    --exclude='./etc/machine-id' \
    -cf /mnt/export/rootfs.tar .

rm -rf /tmp/live-etc
mkdir -p /tmp/live-etc/etc
printf '# Live ISO fstab (ephemeral overlay root)\n' > /tmp/live-etc/etc/fstab
printf 'uninitialized\n' > /tmp/live-etc/etc/machine-id
chmod 644 /tmp/live-etc/etc/fstab /tmp/live-etc/etc/machine-id
tar --numeric-owner -C /tmp/live-etc -rf /mnt/export/rootfs.tar ./etc/fstab ./etc/machine-id
rm -rf /tmp/live-etc

sync
ls -lh /mnt/export/

fstrim -v "${LFS}" || true
echo "[PASS] 14-prepare-live-rootfs.sh complete."
