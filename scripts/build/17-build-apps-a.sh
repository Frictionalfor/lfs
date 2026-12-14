#!/usr/bin/env bash
set -euo pipefail

# Stage A apps builder: installs CMake, NASM, Lua, image libs, ICU, MIME/XDG tools,
# 7zip, Zip, htop, wl-clipboard, grim, ALSA/PipeWire/WirePlumber, gdk-pixbuf, swaybg,
# imv image viewer, and NeoVim inside the LFS chroot.
# Runs as root inside the builder VM with apps-a-sources.img attached as /dev/vdc.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export LFS="${LFS:-/mnt/lfs}"
export RUN_TESTS="${RUN_TESTS:-none}"
export FORCE_REBUILD="${FORCE_REBUILD:-0}"
SOURCES_DEV="${SOURCES_DEV:-/dev/vdc}"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: 17-build-apps-a.sh must run as root." >&2
    exit 1
fi

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/apps-a-versions.env"

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot

mkdir -pv /mnt/sources
if [[ -b "${SOURCES_DEV}" ]] && ! mountpoint -q /mnt/sources; then
    mount -o ro "${SOURCES_DEV}" /mnt/sources
fi

mkdir -pv "${LFS}/mnt/repo"
if ! mountpoint -q "${LFS}/mnt/repo"; then
    mount --bind "${REPO_ROOT}" "${LFS}/mnt/repo"
    mount -o remount,ro,bind "${LFS}/mnt/repo"
fi

copied_items=()
cleanup() {
    for p in "${copied_items[@]:-}"; do
        rm -rf "${p}" || true
    done
    if mountpoint -q "${LFS}/mnt/repo"; then
        umount "${LFS}/mnt/repo" || true
    fi
}
trap cleanup EXIT

mkdir -pv "${LFS}/sources/nvim-deps"
for entry in "${APPS_A_DOWNLOADS[@]}"; do
    IFS='|' read -r filename _ <<< "${entry}"
    src="/mnt/sources/${filename}"
    dst="${LFS}/sources/${filename}"
    [[ -f "${src}" ]] || { echo "ERROR: Missing ${src} on ${SOURCES_DEV}" >&2; exit 1; }
    if [[ ! -f "${dst}" ]]; then
        cp -v "${src}" "${dst}"
        copied_items+=("${dst}")
    fi
done

for entry in "${NEOVIM_BUNDLED_DEPS[@]}"; do
    IFS='|' read -r filename _ expected_sha <<< "${entry}"
    src="/mnt/sources/nvim-deps/${filename}"
    dst="${LFS}/sources/nvim-deps/${filename}"
    [[ -f "${src}" ]] || { echo "ERROR: Missing ${src} on ${SOURCES_DEV}" >&2; exit 1; }
    cp -f "${src}" "${dst}"
done
copied_items+=("${LFS}/sources/nvim-deps")

echo "=== Building Stage A everyday desktop & developer apps inside chroot ==="
chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    MAKEFLAGS="-j$(nproc)" \
    RUN_TESTS="${RUN_TESTS}" \
    FORCE_REBUILD="${FORCE_REBUILD}" \
    STAMP_DIR=/var/lib/lfs-build/apps-a-stamps \
    /bin/bash --login -euo pipefail -s << 'CHROOT_APPS_A'

for recipe in /mnt/repo/config/recipes/apps-a/*.recipe; do
    REPO_ROOT=/mnt/repo bash /mnt/repo/scripts/build/run-recipe.sh "${recipe}"
done

# Enable PipeWire / WirePlumber systemd user sockets/services globally
mkdir -p /etc/systemd/user/default.target.wants /etc/systemd/user/sockets.target.wants
for unit in pipewire.socket pipewire-pulse.socket; do
    if [[ -f "/usr/lib/systemd/user/${unit}" ]]; then
        ln -sf "/usr/lib/systemd/user/${unit}" "/etc/systemd/user/sockets.target.wants/${unit}"
    fi
done
if [[ -f /usr/lib/systemd/user/wireplumber.service ]]; then
    ln -sf /usr/lib/systemd/user/wireplumber.service /etc/systemd/user/default.target.wants/wireplumber.service
fi

# Refresh XDG MIME and desktop entry caches + configure default viewers
update-mime-database /usr/share/mime || true
update-desktop-database /usr/share/applications || true
mkdir -p /etc/xdg
cat > /etc/xdg/mimeapps.list << 'EOF'
[Default Applications]
image/png=imv.desktop
image/jpeg=imv.desktop
image/webp=imv.desktop
image/tiff=imv.desktop
image/gif=imv.desktop
text/plain=nvim.desktop
text/x-csrc=nvim.desktop
text/x-python=nvim.desktop
text/markdown=nvim.desktop
application/x-shellscript=nvim.desktop
inode/directory=lfs-files.desktop
EOF

# Verify core Stage A binaries
for cmd in cmake nasm lua htop 7z zip wl-copy wl-paste grim swaybg imv nvim xdg-open pipewire wireplumber; do
    command -v "${cmd}" >/dev/null || { echo "ERROR: Missing Stage A binary: ${cmd}" >&2; exit 1; }
done
nvim --version | head -n 2
CHROOT_APPS_A

fstrim -v "${LFS}" || true
echo "[PASS] 17-build-apps-a.sh complete."
