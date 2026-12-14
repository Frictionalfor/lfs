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

mkdir -pv "${LFS}/mnt/repo"
if ! mountpoint -q "${LFS}/mnt/repo"; then
    mount --bind "${REPO_ROOT}" "${LFS}/mnt/repo"
    mount -o remount,ro,bind "${LFS}/mnt/repo"
fi

# Mount Stage B1 sources read-only inside chroot at /mnt-src-ro and symlink into RW /sources
mkdir -p "${LFS}/sources" "${LFS}/mnt-src-ro"
umount "${LFS}/mnt-src-ro" 2>/dev/null || true
mount -o ro "${SOURCES_DEV}" "${LFS}/mnt-src-ro"

declare -a linked_items=()
cleanup_mount() {
    for item in "${linked_items[@]:-}"; do
        [[ -n "${item}" ]] && rm -f "${item}" 2>/dev/null || true
    done
    umount "${LFS}/mnt-src-ro" 2>/dev/null || true
    rmdir "${LFS}/mnt-src-ro" 2>/dev/null || true
    mountpoint -q "${LFS}/mnt/repo" && umount "${LFS}/mnt/repo" 2>/dev/null || true
    umount -R "${LFS}/dev" "${LFS}/proc" "${LFS}/sys" "${LFS}/run" 2>/dev/null || true
}
trap cleanup_mount EXIT

for p in "${LFS}/mnt-src-ro"/*; do
    base="$(basename "${p}")"
    [[ "${base}" == "lost+found" ]] && continue
    ln -sfn "/mnt-src-ro/${base}" "${LFS}/sources/${base}"
    linked_items+=("${LFS}/sources/${base}")
done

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
    fstrim -v "${LFS}" 2>/dev/null || true
done

# Build and install desktop suite including GTK3 lfs-docview and Inator assets
chroot "${LFS}" /usr/bin/env -i PATH=/usr/bin:/usr/sbin /bin/bash -c '
    set -euo pipefail
    cp -a /mnt/repo/desktop /tmp/inator-desktop-build
    cp -a /mnt/repo/assets /tmp/assets 2>/dev/null || true
    make -C /tmp/inator-desktop-build clean
    make -C /tmp/inator-desktop-build
    make -C /tmp/inator-desktop-build install
    rm -rf /tmp/inator-desktop-build /tmp/assets
'
# Wait: install Inator branding directly from /mnt/repo/assets too since relative ../assets is used
if [[ -f "${REPO_ROOT}/assets/wallpapers/InatorTuxDesktopWallpaper.png" ]]; then
    install -Dm644 "${REPO_ROOT}/assets/wallpapers/InatorTuxDesktopWallpaper.png" \
        "${LFS}/usr/share/lfs-desktop/wallpapers/inator-default.png"
fi
if [[ -f "${REPO_ROOT}/assets/logos/InatorTuxLogo.png" ]]; then
    install -Dm644 "${REPO_ROOT}/assets/logos/InatorTuxLogo.png" \
        "${LFS}/usr/share/lfs-desktop/inator-logo.png"
    install -Dm644 "${REPO_ROOT}/assets/logos/InatorTuxLogo.png" \
        "${LFS}/usr/share/pixmaps/inator-logo.png"
fi
install -Dm644 "${REPO_ROOT}/config/system/os-release" "${LFS}/etc/os-release"
install -Dm644 "${REPO_ROOT}/config/desktop/labwc/autostart" "${LFS}/etc/xdg/labwc/autostart"
install -Dm644 "${REPO_ROOT}/config/desktop/labwc/menu.xml" "${LFS}/etc/xdg/labwc/menu.xml"

# Configure system MIME defaults for PDF, Word/Text docs, spreadsheets, and archives
mkdir -p "${LFS}/etc/xdg"
cat > "${LFS}/etc/xdg/mimeapps.list" << 'EOF'
[Default Applications]
text/plain=nvim.desktop
text/markdown=lfs-docview.desktop;nvim.desktop
application/x-shellscript=nvim.desktop
image/png=imv.desktop
image/jpeg=imv.desktop
image/webp=imv.desktop
image/gif=imv.desktop
application/pdf=org.gnome.Evince.desktop;epdfview.desktop
application/vnd.openxmlformats-officedocument.wordprocessingml.document=lfs-docview.desktop
application/vnd.oasis.opendocument.text=lfs-docview.desktop
application/msword=lfs-docview.desktop
application/rtf=lfs-docview.desktop
text/rtf=lfs-docview.desktop
application/vnd.openxmlformats-officedocument.spreadsheetml.sheet=gnumeric.desktop
application/vnd.oasis.opendocument.spreadsheet=gnumeric.desktop
application/vnd.ms-excel=gnumeric.desktop
text/csv=gnumeric.desktop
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
