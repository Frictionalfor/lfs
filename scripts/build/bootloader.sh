#!/usr/bin/env bash
set -euo pipefail

# LFS 13.1 Chapter 10.4: Install GRUB for x86_64 UEFI and generate /boot/grub/grub.cfg.
# Runs as root inside the builder VM.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export LFS="${LFS:-/mnt/lfs}"
TARGET_DEV="${TARGET_DEV:-/dev/vdb}"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: bootloader.sh must run as root inside the builder VM." >&2
    exit 1
fi

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/versions.env"

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot
trap 'bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --umount' EXIT

root_partuuid="$(blkid -s PARTUUID -o value "${TARGET_DEV}3")"
[[ -n "${root_partuuid}" ]] || { echo "ERROR: Could not resolve PARTUUID for ${TARGET_DEV}3" >&2; exit 1; }

KERNEL_IMAGE="/boot/vmlinuz-${LINUX_VERSION}-lfs-${LFS_VERSION}-${LFS_VARIANT}"
[[ -f "${LFS}${KERNEL_IMAGE}" ]] || { echo "ERROR: Kernel image missing at ${LFS}${KERNEL_IMAGE}. Run kernel.sh first." >&2; exit 1; }

echo "=== Installing GRUB ${GRUB_VERSION} (x86_64-efi --removable) and writing grub.cfg ==="
chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    LINUX_VERSION="${LINUX_VERSION}" \
    LFS_VERSION="${LFS_VERSION}" \
    LFS_VARIANT="${LFS_VARIANT}" \
    GRUB_VERSION="${GRUB_VERSION}" \
    ROOT_PARTUUID="${root_partuuid}" \
    KERNEL_IMAGE="${KERNEL_IMAGE}" \
    /bin/bash --login -euo pipefail -s << 'CHROOT_GRUB'

grub-install \
    --target=x86_64-efi \
    --efi-directory=/boot/efi \
    --bootloader-id=LFS \
    --removable \
    --recheck

mkdir -pv /boot/grub
cat > /boot/grub/grub.cfg << EOF
# Begin /boot/grub/grub.cfg
serial --unit=0 --speed=115200 --word=8 --parity=no --stop=1
terminal_input console serial
terminal_output console serial

set default=0
set timeout=2

insmod part_gpt
insmod ext2
search --no-floppy --label LFS-ROOT --set=root

menuentry "LFS Distro (Linux ${LINUX_VERSION}-lfs-${LFS_VERSION}-${LFS_VARIANT}, GRUB ${GRUB_VERSION})" {
        linux ${KERNEL_IMAGE} root=PARTUUID=${ROOT_PARTUUID} ro console=tty0 console=ttyS0,115200n8 systemd.show_status=true
}
EOF

test -f /boot/efi/EFI/BOOT/BOOTX64.EFI
mkdir -p /var/lib/lfs-build/stamps
date -u +"%Y-%m-%dT%H:%M:%SZ grub=${GRUB_VERSION}" > /var/lib/lfs-build/stamps/bootloader
CHROOT_GRUB

echo "[PASS] bootloader.sh (GRUB ${GRUB_VERSION} UEFI) complete."
