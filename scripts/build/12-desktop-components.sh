#!/usr/bin/env bash
set -euo pipefail

# M7: Build, unit-test, and install our custom desktop components (theme, panel,
# launcher, settings, notification daemon, file manager) inside the LFS chroot,
# and update configuration files for Labwc/dbus-run-session without patching Labwc.
# Runs as root inside the builder VM.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export LFS="${LFS:-/mnt/lfs}"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: 12-desktop-components.sh must run as root." >&2
    exit 1
fi

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/blfs-versions.env"

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot

mkdir -pv "${LFS}/mnt/repo"
if ! mountpoint -q "${LFS}/mnt/repo"; then
    mount --bind "${REPO_ROOT}" "${LFS}/mnt/repo"
    mount -o remount,ro,bind "${LFS}/mnt/repo"
fi

cleanup() {
    if mountpoint -q "${LFS}/mnt/repo"; then
        umount "${LFS}/mnt/repo" || true
    fi
}
trap cleanup EXIT

echo "=== Building, unit-testing, and installing M7 desktop components inside chroot ==="
chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    MAKEFLAGS="-j$(nproc)" \
    BLFS_USER="${BLFS_USER}" \
    /bin/bash --login -euo pipefail -s << 'CHROOT_M7'

rm -rf /tmp/lfs-desktop-build
cp -a /mnt/repo/desktop /tmp/lfs-desktop-build
make -C /tmp/lfs-desktop-build clean
make -C /tmp/lfs-desktop-build -j"$(nproc)" all
make -C /tmp/lfs-desktop-build test
make -C /tmp/lfs-desktop-build PREFIX=/usr install
rm -rf /tmp/lfs-desktop-build

uid_num="$(id -u "${BLFS_USER}")"
gid_num="$(id -g "${BLFS_USER}")"

cat > "/home/${BLFS_USER}/.bash_profile" << 'EOF'
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
if [[ -z "${WAYLAND_DISPLAY:-}" && "$(tty 2>/dev/null || true)" == "/dev/tty1" ]]; then
    mkdir -p "${XDG_RUNTIME_DIR}"
    chmod 700 "${XDG_RUNTIME_DIR}"
    export XDG_SESSION_TYPE=wayland
    export XDG_CURRENT_DESKTOP=labwc
    export LIBSEAT_BACKEND=seatd
    if command -v dbus-run-session >/dev/null 2>&1; then
        exec dbus-run-session -- labwc >/tmp/labwc-session.log 2>&1
    fi
    exec labwc >/tmp/labwc-session.log 2>&1
fi
EOF

install -m 755 -o "${BLFS_USER}" -g "${BLFS_USER}" \
    /mnt/repo/config/desktop/labwc/autostart \
    "/home/${BLFS_USER}/.config/labwc/autostart"
install -m 644 -o "${BLFS_USER}" -g "${BLFS_USER}" \
    /mnt/repo/config/desktop/labwc/rc.xml \
    "/home/${BLFS_USER}/.config/labwc/rc.xml"
install -m 644 -o "${BLFS_USER}" -g "${BLFS_USER}" \
    /mnt/repo/config/desktop/labwc/menu.xml \
    "/home/${BLFS_USER}/.config/labwc/menu.xml"

su -s /bin/bash "${BLFS_USER}" -c "HOME=/home/${BLFS_USER} lfs-theme apply midnight"
chown -R "${uid_num}:${gid_num}" "/home/${BLFS_USER}/.bash_profile" "/home/${BLFS_USER}/.config"

mkdir -p /var/lib/lfs-build/m7-stamps
date -u +"%Y-%m-%dT%H:%M:%SZ m7-desktop=installed" > /var/lib/lfs-build/m7-stamps/desktop

ls -la /usr/bin/lfs-panel /usr/bin/lfs-launcher /usr/bin/lfs-open-launcher \
       /usr/bin/lfs-settings /usr/bin/lfs-notifyd /usr/bin/lfs-notify-send \
       /usr/bin/lfs-files /usr/bin/lfs-theme
CHROOT_M7

fstrim -v "${LFS}" || true
echo "[PASS] 12-desktop-components.sh (M7.1-M7.6) complete."
