#!/usr/bin/env bash
set -euo pipefail

# Stage B1 build script (runs as root inside builder VM).
# Installs Xorg client libs, GTK3, Poppler, ePDFView, Evince, Xarchiver, and
# Firefox C runtime dependencies on /mnt/lfs.

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: 19-build-apps-b1.sh must run as root." >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LFS="/mnt/lfs"
SOURCES_DEV="${SOURCES_DEV:-/dev/vdc}"

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/apps-b1-versions.env"

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot

# Ensure Stage B1 sources are mounted at ${LFS}/sources
umount "${LFS}/sources" 2>/dev/null || true
mkdir -p "${LFS}/sources"
mount -o ro "${SOURCES_DEV}" "${LFS}/sources"

cleanup_mount() {
    umount "${LFS}/sources" 2>/dev/null || true
    umount -R "${LFS}/dev" "${LFS}/proc" "${LFS}/sys" "${LFS}/run" 2>/dev/null || true
}
trap cleanup_mount EXIT

export XORG_PREFIX="/usr"
export XORG_CONFIG="--prefix=/usr --sysconfdir=/etc --localstatedir=/var --disable-static"

for recipe in "${REPO_ROOT}"/config/recipes/apps-b1/*.recipe; do
    chroot "${LFS}" /usr/bin/env -i \
        HOME=/root \
        TERM="${TERM:-xterm-256color}" \
        PS1='(lfs chroot) \u:\w\$ ' \
        PATH=/usr/bin:/usr/sbin \
        XORG_PREFIX=/usr \
        XORG_CONFIG="--prefix=/usr --sysconfdir=/etc --localstatedir=/var --disable-static" \
        RUN_TESTS=none \
        STAMP_DIR=/var/lib/lfs-build/apps-b1-stamps \
        MAKEFLAGS="-j$(nproc)" \
        NINJAFLAGS="-j$(nproc)" \
        /bin/bash /mnt/repo/scripts/build/run-recipe.sh "/mnt/repo/config/recipes/apps-b1/$(basename "${recipe}")"
done

# Configure system MIME defaults for PDF and archive handling
mkdir -p "${LFS}/etc/xdg"
cat > "${LFS}/etc/xdg/mimeapps.list" << 'EOF'
[Default Applications]
text/plain=nvim.desktop
text/markdown=nvim.desktop
application/x-shellscript=nvim.desktop
image/png=imv.desktop
image/jpeg=imv.desktop
image/webp=imv.desktop
image/gif=imv.desktop
application/pdf=org.gnome.Evince.desktop;epdfview.desktop
application/zip=xarchiver.desktop
application/x-7z-compressed=xarchiver.desktop
application/x-tar=xarchiver.desktop
application/x-compressed-tar=xarchiver.desktop
application/x-xz-compressed-tar=xarchiver.desktop
x-scheme-handler/http=firefox.desktop
x-scheme-handler/https=firefox.desktop
text/html=firefox.desktop
EOF

chroot "${LFS}" /usr/bin/env -i PATH=/usr/bin:/usr/sbin /bin/bash -c '
    update-mime-database /usr/share/mime 2>/dev/null || true
    update-desktop-database /usr/share/applications 2>/dev/null || true
    glib-compile-schemas /usr/share/glib-2.0/schemas 2>/dev/null || true
    gtk-query-immodules-3.0 --update-cache 2>/dev/null || true
    /sbin/ldconfig
'

fstrim -v "${LFS}" 2>/dev/null || true
echo "[PASS] 19-build-apps-b1.sh complete."
