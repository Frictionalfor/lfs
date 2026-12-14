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

mkdir -pv "${LFS}/mnt/repo"
if ! mountpoint -q "${LFS}/mnt/repo"; then
    mount --bind "${REPO_ROOT}" "${LFS}/mnt/repo"
    mount -o remount,ro,bind "${LFS}/mnt/repo"
fi

# Mount Stage B2 sources read-only inside chroot at /mnt-src-ro and symlink into RW /sources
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

# Ensure pkg (inv / lfspkg compat), Firefox + Gnumeric + GDK pixbuf caches are up to date
make -C "${REPO_ROOT}/pkg" DESTDIR="${LFS}" install
chroot "${LFS}" /usr/bin/env -i PATH=/opt/rustc/bin:/usr/bin:/usr/sbin /bin/bash -c '
    gdk-pixbuf-query-loaders --update-cache 2>/dev/null || true
    update-mime-database /usr/share/mime 2>/dev/null || true
    update-desktop-database /usr/share/applications 2>/dev/null || true
    glib-compile-schemas /usr/share/glib-2.0/schemas 2>/dev/null || true
    /sbin/ldconfig
    clang --version | head -n1
    rustc --version
    node --version
    cbindgen --version
    firefox --version
    gnumeric --version | head -n1
    inv --help >/dev/null
'

fstrim -v "${LFS}" 2>/dev/null || true
echo "[PASS] 21-build-apps-b2.sh complete."
