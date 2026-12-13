#!/usr/bin/env bash
set -euo pipefail

# M8: Install lfspkg, generate Ed25519 repository signing keys, build and sign
# 26 release-1 and release-2 packages (6 M7 desktop + 20 Ch8/BLFS/M6 upstream)
# plus unsigned/untrusted/failing-upgrade test fixtures, enable lfspkg-repo.service,
# and verify clean package tracking inside the LFS chroot.
# Runs as root inside the builder VM.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export LFS="${LFS:-/mnt/lfs}"
SOURCES_DEV="${SOURCES_DEV:-/dev/vdc}"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: 13-package-ecosystem.sh must run as root." >&2
    exit 1
fi

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/versions.env"
# shellcheck disable=SC1091
source "${REPO_ROOT}/config/blfs-versions.env"
# shellcheck disable=SC1091
source "${REPO_ROOT}/config/m6-versions.env"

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

copied_tarballs=()
cleanup() {
    for f in "${copied_tarballs[@]:-}"; do
        rm -f "${f}" || true
    done
    if mountpoint -q "${LFS}/mnt/repo"; then
        umount "${LFS}/mnt/repo" || true
    fi
}
trap cleanup EXIT

NEEDED_TARBALLS=(
    "${BC_TARBALL}"
    "${LESS_TARBALL}"
    "${PATCH_TARBALL}"
    "${WHICH_TARBALL}"
    "${NANO_TARBALL}"
    "${LIBPNG_TARBALL}"
    "${FRIBIDI_TARBALL}"
    "${PIXMAN_TARBALL}"
    "${WAYLAND_PROTOCOLS_TARBALL}"
    "${XKEYBOARD_CONFIG_TARBALL}"
    "${LIBEVDEV_TARBALL}"
    "${MTDEV_TARBALL}"
    "${HWDATA_TARBALL}"
    "${LIBDISPLAY_INFO_TARBALL}"
    "${LABWC_TARBALL}"
    "${UTF8PROC_TARBALL}"
    "${TLLIST_TARBALL}"
    "${FCFT_TARBALL}"
    "${FOOT_TARBALL}"
    "${FUZZEL_TARBALL}"
)

mkdir -pv "${LFS}/sources"
for tb in "${NEEDED_TARBALLS[@]}"; do
    dst="${LFS}/sources/${tb}"
    if [[ ! -f "${dst}" ]]; then
        src="/mnt/sources/${tb}"
        [[ -f "${src}" ]] || { echo "ERROR: Missing source tarball ${tb} in /sources or /mnt/sources" >&2; exit 1; }
        cp -v "${src}" "${dst}"
        copied_tarballs+=("${dst}")
    fi
done

echo "=== Installing lfspkg and packaging M8 signed repositories inside chroot ==="
chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    MAKEFLAGS="-j$(nproc)" \
    NANO_VERSION="${NANO_VERSION}" \
    /bin/bash --login -euo pipefail -s << 'CHROOT_M8'

# Sanity check: ensure core runtime binaries do not link against leaf Wayland/utility packages
for bin in /usr/bin/python3 /usr/bin/openssl /usr/bin/curl /usr/sbin/sshd; do
    if ldd "${bin}" | grep -E "libpng|libpixman|libfribidi|libevdev|libmtdev|libdisplay-info|libutf8proc|libfcft" >/dev/null; then
        echo "ERROR: Unexpected core runtime linkage on ${bin}" >&2
        exit 1
    fi
done

rm -rf /tmp/lfs-pkg-build /tmp/m8-stage
cp -a /mnt/repo/pkg /tmp/lfs-pkg-build
make -C /tmp/lfs-pkg-build test
make -C /tmp/lfs-pkg-build PREFIX=/usr install

mkdir -p /var/lib/lfspkg/signing /etc/lfspkg/keys \
    /var/cache/lfspkg/repo-v1 /var/cache/lfspkg/repo-v2 \
    /var/cache/lfspkg/repo /var/cache/lfspkg/fixtures
rm -f /var/cache/lfspkg/repo/* /var/cache/lfspkg/fixtures/*
if [[ "${FORCE_REPACK:-0}" -eq 1 ]]; then
    rm -f /var/cache/lfspkg/repo-v1/* /var/cache/lfspkg/repo-v2/*
fi

PRIV_KEY="/var/lib/lfspkg/signing/repo.priv.pem"
PUB_KEY="/etc/lfspkg/keys/lfs-release.pub"
if [[ ! -f "${PRIV_KEY}" || ! -f "${PUB_KEY}" ]]; then
    lfspkg keygen --priv "${PRIV_KEY}" --pub "${PUB_KEY}"
fi

cat > /etc/lfspkg/repos.conf << 'EOF'
http://127.0.0.1:8088
EOF

# Package lfspkg itself into repo-v1 and repo-v2 (kept installed; not removed during tests)
mkdir -p /tmp/m8-stage/lfspkg
make -C /tmp/lfs-pkg-build PREFIX=/usr DESTDIR=/tmp/m8-stage/lfspkg install
lfspkg pack --stage /tmp/m8-stage/lfspkg --name lfspkg --version 0.1.0 --release 1 \
    --description "LFS signed package manager" \
    --out-dir /var/cache/lfspkg/repo-v1 --priv-key "${PRIV_KEY}"
mkdir -p /tmp/m8-stage/lfspkg/usr/share/doc/lfspkg-meta
printf 'lfspkg 0.1.0-2\n' > /tmp/m8-stage/lfspkg/usr/share/doc/lfspkg-meta/lfspkg.release
lfspkg pack --stage /tmp/m8-stage/lfspkg --name lfspkg --version 0.1.0 --release 2 \
    --description "LFS signed package manager" \
    --out-dir /var/cache/lfspkg/repo-v2 --priv-key "${PRIV_KEY}"
rm -rf /tmp/m8-stage/lfspkg /tmp/lfs-pkg-build

# Build & package the 6 M7 desktop components (v1.0-1 and v1.1-1)
rm -rf /tmp/lfs-desktop-build
cp -a /mnt/repo/desktop /tmp/lfs-desktop-build
make -C /tmp/lfs-desktop-build clean
make -C /tmp/lfs-desktop-build -j"$(nproc)" all

for comp in theme panel launcher settings notify files; do
    stage="/tmp/m8-stage/lfs-${comp}"
    rm -rf "${stage}"
    mkdir -p "${stage}"
    make -C /tmp/lfs-desktop-build PREFIX=/usr DESTDIR="${stage}" "install-${comp}"
    mkdir -p "${stage}/usr/share/doc/lfspkg-meta"
    printf 'lfs-%s 1.0-1\n' "${comp}" > "${stage}/usr/share/doc/lfspkg-meta/lfs-${comp}.release"
    lfspkg pack --stage "${stage}" --name "lfs-${comp}" --version 1.0 --release 1 \
        --description "LFS M7 desktop component (${comp})" \
        --out-dir /var/cache/lfspkg/repo-v1 --priv-key "${PRIV_KEY}"

    printf 'lfs-%s 1.1-1\n' "${comp}" > "${stage}/usr/share/doc/lfspkg-meta/lfs-${comp}.release"
    lfspkg pack --stage "${stage}" --name "lfs-${comp}" --version 1.1 --release 1 \
        --description "LFS M7 desktop component (${comp}) update" \
        --out-dir /var/cache/lfspkg/repo-v2 --priv-key "${PRIV_KEY}"
    rm -rf "${stage}"
done
rm -rf /tmp/lfs-desktop-build

# Build & package 20 upstream Ch8/BLFS/M6 leaf recipes (v*-1 and v*-2)
UPSTREAM_RECIPES=(
    "/mnt/repo/config/recipes/ch8/15-bc.recipe"
    "/mnt/repo/config/recipes/ch8/45-less.recipe"
    "/mnt/repo/config/recipes/ch8/71-patch.recipe"
    "/mnt/repo/config/recipes/blfs/01-which.recipe"
    "/mnt/repo/config/recipes/blfs/10-nano.recipe"
    "/mnt/repo/config/recipes/m6/02-libpng.recipe"
    "/mnt/repo/config/recipes/m6/13-fribidi.recipe"
    "/mnt/repo/config/recipes/m6/14-pixman.recipe"
    "/mnt/repo/config/recipes/m6/18-wayland-protocols.recipe"
    "/mnt/repo/config/recipes/m6/19-xkeyboard-config.recipe"
    "/mnt/repo/config/recipes/m6/21-libevdev.recipe"
    "/mnt/repo/config/recipes/m6/22-mtdev.recipe"
    "/mnt/repo/config/recipes/m6/24-hwdata.recipe"
    "/mnt/repo/config/recipes/m6/25-libdisplay-info.recipe"
    "/mnt/repo/config/recipes/m6/30-labwc.recipe"
    "/mnt/repo/config/recipes/m6/31-utf8proc.recipe"
    "/mnt/repo/config/recipes/m6/32-tllist.recipe"
    "/mnt/repo/config/recipes/m6/33-fcft.recipe"
    "/mnt/repo/config/recipes/m6/34-foot.recipe"
    "/mnt/repo/config/recipes/m6/35-fuzzel.recipe"
)

for recipe in "${UPSTREAM_RECIPES[@]}"; do
    pkg_slug="$(basename "${recipe}" .recipe | sed -E 's/^[0-9]+-//')"
    existing_v1="$(ls -1 /var/cache/lfspkg/repo-v1/"${pkg_slug}"-[0-9]*.lfspkg 2>/dev/null | head -n1 || true)"
    existing_v2="$(ls -1 /var/cache/lfspkg/repo-v2/"${pkg_slug}"-[0-9]*.lfspkg 2>/dev/null | head -n1 || true)"
    if [[ -n "${existing_v1}" && -n "${existing_v2}" && -f "${existing_v1}.sig" && -f "${existing_v2}.sig" ]] \
        && ! tar -xOf "${existing_v1}" manifest.json | grep -q '"usr/share/info/dir"'; then
        echo "[SKIP] Reusing clean signed packages for ${pkg_slug}"
        continue
    fi
    rm -f /var/cache/lfspkg/repo-v1/"${pkg_slug}"-[0-9]*.lfspkg* \
          /var/cache/lfspkg/repo-v2/"${pkg_slug}"-[0-9]*.lfspkg*
    REPO_ROOT=/mnt/repo \
    RUN_TESTS=none \
    PKG_OUT_DIR=/var/cache/lfspkg/repo-v1 \
    PKG_UPGRADE_OUT_DIR=/var/cache/lfspkg/repo-v2 \
    PKG_RELEASE=1 \
    PKG_PRIV_KEY="${PRIV_KEY}" \
        bash /mnt/repo/scripts/build/run-recipe.sh "${recipe}"
done

# Build signed repo indices for v1 and v2
lfspkg repo-index /var/cache/lfspkg/repo-v1 --priv-key "${PRIV_KEY}"
lfspkg repo-index /var/cache/lfspkg/repo-v2 --priv-key "${PRIV_KEY}"

# Create negative-test & rollback fixtures (never added to active repo index)
mkdir -p /tmp/m8-stage/unsigned/usr/bin /tmp/m8-stage/untrusted/usr/bin \
    /tmp/m8-stage/rogue-keys /tmp/m8-stage/nano-broken/usr/bin \
    /tmp/m8-stage/nano-broken/usr/share/doc/lfspkg-meta

printf '#!/bin/sh\necho unsigned\n' > /tmp/m8-stage/unsigned/usr/bin/unsigned-demo
chmod 755 /tmp/m8-stage/unsigned/usr/bin/unsigned-demo
lfspkg pack --stage /tmp/m8-stage/unsigned --name unsigned-demo --version 1.0 --release 1 \
    --description "Unsigned fixture" --out-dir /var/cache/lfspkg/fixtures

printf '#!/bin/sh\necho untrusted\n' > /tmp/m8-stage/untrusted/usr/bin/untrusted-demo
chmod 755 /tmp/m8-stage/untrusted/usr/bin/untrusted-demo
lfspkg keygen --priv /tmp/m8-stage/rogue-keys/rogue.priv.pem --pub /tmp/m8-stage/rogue-keys/rogue.pub
lfspkg pack --stage /tmp/m8-stage/untrusted --name untrusted-demo --version 1.0 --release 1 \
    --description "Untrusted fixture" --out-dir /var/cache/lfspkg/fixtures \
    --priv-key /tmp/m8-stage/rogue-keys/rogue.priv.pem

# Broken upgrade fixture for nano (validly signed, overwrites binary + release marker, adds new file, fails post_upgrade)
printf '#!/bin/sh\necho BROKEN_NANO_V99\n' > /tmp/m8-stage/nano-broken/usr/bin/nano
chmod 755 /tmp/m8-stage/nano-broken/usr/bin/nano
printf 'nano %s-99\n' "${NANO_VERSION}" > /tmp/m8-stage/nano-broken/usr/share/doc/lfspkg-meta/nano.release
printf 'must-not-remain-after-rollback\n' > /tmp/m8-stage/nano-broken/usr/share/doc/lfspkg-meta/nano-broken-v99.txt
cat > /tmp/m8-stage/nano-hooks.json << 'EOF'
{"post_upgrade": "echo simulated post_upgrade failure >&2; exit 42"}
EOF
lfspkg pack --stage /tmp/m8-stage/nano-broken --name nano --version "${NANO_VERSION}" --release 99 \
    --description "Broken upgrade fixture for rollback verification" \
    --hooks-file /tmp/m8-stage/nano-hooks.json \
    --out-dir /var/cache/lfspkg/fixtures --priv-key "${PRIV_KEY}"

rm -rf /tmp/m8-stage

# Install systemd unit serving the active signed repository on loopback HTTP
cat > /usr/lib/systemd/system/lfspkg-repo.service << 'EOF'
[Unit]
Description=LFS Signed Package Repository HTTP Service
After=network.target

[Service]
Type=simple
ExecStart=/usr/bin/lfspkg serve /var/cache/lfspkg/repo --bind 127.0.0.1 --port 8088
Restart=always

[Install]
WantedBy=multi-user.target
EOF
systemctl enable lfspkg-repo.service

# Publish repo-v1 into active /var/cache/lfspkg/repo and bootstrap DB cleanly
cp -a /var/cache/lfspkg/repo-v1/. /var/cache/lfspkg/repo/
rm -f /var/lib/lfspkg/db.sqlite
for pkg in /var/cache/lfspkg/repo-v1/*.lfspkg; do
    lfspkg install --overwrite "${pkg}"
done
lfspkg check

mkdir -p /var/lib/lfs-build/m8-stamps
date -u +"%Y-%m-%dT%H:%M:%SZ m8-lfspkg=installed" > /var/lib/lfs-build/m8-stamps/ecosystem
rm -rf /tmp/lfspkg-stage.* /tmp/lfspkg-*
ls -1 /var/cache/lfspkg/repo-v1/*.lfspkg | wc -l
CHROOT_M8

fstrim -v "${LFS}" || true
echo "[PASS] 13-package-ecosystem.sh (M8) complete."
