#!/usr/bin/env bash
set -euo pipefail

# Stage B2 build script (runs as root inside builder VM).
# Installs LLVM/Clang, Rust, Node.js, cbindgen, cargo-c, librsvg, Firefox ESR,
# and GOffice/Gnumeric on /mnt/lfs.

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: 21-build-apps-b2.sh must run as root." >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LFS="/mnt/lfs"
SOURCES_DEV="${SOURCES_DEV:-/dev/vdc}"

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/apps-b2-versions.env"

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot

# Ensure Stage B2 sources are mounted at ${LFS}/sources
umount "${LFS}/sources" 2>/dev/null || true
mkdir -p "${LFS}/sources"
mount -o ro "${SOURCES_DEV}" "${LFS}/sources"

cleanup_mount() {
    umount "${LFS}/sources" 2>/dev/null || true
    umount -R "${LFS}/dev" "${LFS}/proc" "${LFS}/sys" "${LFS}/run" 2>/dev/null || true
}
trap cleanup_mount EXIT

for recipe in "${REPO_ROOT}"/config/recipes/apps-b2/*.recipe; do
    chroot "${LFS}" /usr/bin/env -i \
        HOME=/root \
        TERM="${TERM:-xterm-256color}" \
        PS1='(lfs chroot) \u:\w\$ ' \
        PATH=/opt/rustc/bin:/usr/bin:/usr/sbin \
        RUN_TESTS=none \
        STAMP_DIR=/var/lib/lfs-build/apps-b2-stamps \
        MAKEFLAGS="-j$(nproc)" \
        NINJAFLAGS="-j$(nproc)" \
        /bin/bash /mnt/repo/scripts/build/run-recipe.sh "/mnt/repo/config/recipes/apps-b2/$(basename "${recipe}")"
    fstrim -v "${LFS}" 2>/dev/null || true
done

# Ensure Firefox + Gnumeric + GDK pixbuf caches are up to date
chroot "${LFS}" /usr/bin/env -i PATH=/opt/rustc/bin:/usr/bin:/usr/sbin /bin/bash -c '
    gdk-pixbuf-query-loaders --update-cache 2>/dev/null || true
    update-mime-database /usr/share/mime 2>/dev/null || true
    update-desktop-database /usr/share/applications 2>/dev/null || true
    glib-compile-schemas /usr/share/glib-2.0/schemas 2>/dev/null || true
    /sbin/ldconfig
'

fstrim -v "${LFS}" 2>/dev/null || true
echo "[PASS] 21-build-apps-b2.sh complete."
