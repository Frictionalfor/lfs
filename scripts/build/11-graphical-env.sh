#!/usr/bin/env bash
set -euo pipefail

# M6: Build Wayland, Mesa, libinput, seatd, fonts, wlroots, Labwc, foot, and fuzzel
# inside the LFS chroot, and configure auto-login graphical session on tty1.
# Runs as root inside the builder VM.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export LFS="${LFS:-/mnt/lfs}"
export RUN_TESTS="${RUN_TESTS:-standard}"
export FORCE_REBUILD="${FORCE_REBUILD:-0}"
SOURCES_DEV="${SOURCES_DEV:-/dev/vdc}"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: 11-graphical-env.sh must run as root." >&2
    exit 1
fi

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/blfs-versions.env"
# shellcheck disable=SC1091
source "${REPO_ROOT}/config/m6-versions.env"

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot

mkdir -pv /mnt/sources
if ! mountpoint -q /mnt/sources; then
    mount -o ro "${SOURCES_DEV}" /mnt/sources
fi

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

echo "=== Syncing and verifying ${#M6_SOURCES_LIST[@]} M6 sources into ${LFS}/sources ==="
mkdir -pv "${LFS}/sources"
chmod a+wt "${LFS}/sources"
for entry in "${M6_SOURCES_LIST[@]}"; do
    IFS='|' read -r expected_md5 filename _ <<< "${entry}"
    src="/mnt/sources/${filename}"
    dst="${LFS}/sources/${filename}"
    [[ -f "${src}" ]] || { echo "ERROR: Missing ${src} on ${SOURCES_DEV}. Run 10-fetch-m6-sources.sh first." >&2; exit 1; }
    if [[ ! -f "${dst}" ]] || [[ "$(md5sum "${dst}" | awk '{print $1}')" != "${expected_md5}" ]]; then
        cp -av "${src}" "${dst}"
    fi
    actual_md5="$(md5sum "${dst}" | awk '{print $1}')"
    if [[ "${actual_md5}" != "${expected_md5}" ]]; then
        echo "ERROR: MD5 mismatch on ${dst} (${actual_md5} != ${expected_md5})" >&2
        exit 1
    fi
done
echo "[OK] Verified ${#M6_SOURCES_LIST[@]} M6 sources in ${LFS}/sources"

echo "=== Building M6 graphics/Wayland stack inside chroot (RUN_TESTS=${RUN_TESTS}) ==="
chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    MAKEFLAGS="-j$(nproc)" \
    TESTSUITEFLAGS="-j$(nproc)" \
    NINJAJOBS="$(nproc)" \
    REPO_ROOT=/mnt/repo \
    RUN_TESTS="${RUN_TESTS}" \
    FORCE_REBUILD="${FORCE_REBUILD}" \
    STAMP_DIR=/var/lib/lfs-build/m6-stamps \
    BLFS_USER="${BLFS_USER}" \
    /bin/bash --login -euo pipefail -s << 'CHROOT_M6'

shopt -s nullglob
recipes=(/mnt/repo/config/recipes/m6/*.recipe)
if [[ "${#recipes[@]}" -ne 35 ]]; then
    echo "ERROR: Expected 35 M6 recipes, found ${#recipes[@]}" >&2
    exit 1
fi

for recipe in "${recipes[@]}"; do
    bash /mnt/repo/scripts/build/run-recipe.sh "${recipe}"
done

echo "=== Configuring Wayland session, seatd permissions, tty1 autologin, and Labwc ==="
ldconfig
find /usr/lib /usr/libexec -name '*.la' -delete

for grp in seat video input render; do
    if getent group "${grp}" >/dev/null; then
        usermod -aG "${grp}" "${BLFS_USER}"
    fi
done

uid_num="$(id -u "${BLFS_USER}")"
gid_num="$(id -g "${BLFS_USER}")"

mkdir -pv /etc/tmpfiles.d
cat > /etc/tmpfiles.d/user-runtime.conf << EOF
d /run/user/${uid_num} 0700 ${BLFS_USER} ${BLFS_USER} -
EOF

mkdir -pv /etc/systemd/system/getty@tty1.service.d
cat > /etc/systemd/system/getty@tty1.service.d/autologin.conf << EOF
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin ${BLFS_USER} --noclear %I \$TERM
EOF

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

install -d -m 755 -o "${BLFS_USER}" -g "${BLFS_USER}" \
    "/home/${BLFS_USER}/.config/labwc" \
    "/home/${BLFS_USER}/.config/foot"

install -m 755 -o "${BLFS_USER}" -g "${BLFS_USER}" \
    /mnt/repo/config/desktop/labwc/autostart \
    "/home/${BLFS_USER}/.config/labwc/autostart"
install -m 644 -o "${BLFS_USER}" -g "${BLFS_USER}" \
    /mnt/repo/config/desktop/labwc/rc.xml \
    "/home/${BLFS_USER}/.config/labwc/rc.xml"
install -m 644 -o "${BLFS_USER}" -g "${BLFS_USER}" \
    /mnt/repo/config/desktop/labwc/menu.xml \
    "/home/${BLFS_USER}/.config/labwc/menu.xml"
install -m 644 -o "${BLFS_USER}" -g "${BLFS_USER}" \
    /mnt/repo/config/desktop/foot/foot.ini \
    "/home/${BLFS_USER}/.config/foot/foot.ini"
chown -R "${uid_num}:${gid_num}" "/home/${BLFS_USER}/.bash_profile" "/home/${BLFS_USER}/.config"

systemctl is-enabled seatd.service
labwc --version
foot --version
fuzzel --version
fc-list | head -n5
CHROOT_M6

echo "[PASS] 11-graphical-env.sh (M6 graphics stack & Labwc session) complete."
