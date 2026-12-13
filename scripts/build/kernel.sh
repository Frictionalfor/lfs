#!/usr/bin/env bash
set -euo pipefail

# LFS 13.1 Chapter 10.3: Build and install the Linux kernel inside chroot.
# Runs as root inside the builder VM.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export LFS="${LFS:-/mnt/lfs}"
KERNEL_FRAGMENT="${REPO_ROOT}/config/kernel/lfs-x86_64.fragment"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: kernel.sh must run as root inside the builder VM." >&2
    exit 1
fi

[[ -f "${KERNEL_FRAGMENT}" ]] || { echo "ERROR: Missing ${KERNEL_FRAGMENT}" >&2; exit 1; }

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/versions.env"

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

echo "=== Building Linux-${LINUX_VERSION} inside chroot ==="
chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    MAKEFLAGS="-j$(nproc)" \
    LINUX_VERSION="${LINUX_VERSION}" \
    LINUX_TARBALL="${LINUX_TARBALL}" \
    LFS_VERSION="${LFS_VERSION}" \
    LFS_VARIANT="${LFS_VARIANT}" \
    /bin/bash --login -euo pipefail -s << 'CHROOT_KERNEL'

cd /sources
rm -rf "/sources/linux-${LINUX_VERSION}"
tar -xf "/sources/${LINUX_TARBALL}" -C /sources
cd "/sources/linux-${LINUX_VERSION}"

make mrproper
make defconfig
./scripts/kconfig/merge_config.sh -m .config /mnt/repo/config/kernel/lfs-x86_64.fragment
make olddefconfig

make
make modules_install

cp -iv arch/x86/boot/bzImage "/boot/vmlinuz-${LINUX_VERSION}-lfs-${LFS_VERSION}-${LFS_VARIANT}"
cp -iv System.map "/boot/System.map-${LINUX_VERSION}"
cp -iv .config "/boot/config-${LINUX_VERSION}"
install -d "/usr/share/doc/linux-${LINUX_VERSION}"
cp -r Documentation/* "/usr/share/doc/linux-${LINUX_VERSION}/" || true

cd /sources
rm -rf "/sources/linux-${LINUX_VERSION}"
mkdir -p /var/lib/lfs-build/stamps
date -u +"%Y-%m-%dT%H:%M:%SZ linux=${LINUX_VERSION}" > /var/lib/lfs-build/stamps/kernel
CHROOT_KERNEL

echo "[PASS] kernel.sh (Linux-${LINUX_VERSION}) complete."
