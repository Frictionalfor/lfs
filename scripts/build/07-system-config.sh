#!/usr/bin/env bash
set -euo pipefail

# LFS 13.1 Chapter 9 + fstab: System Configuration
# Runs as root inside the builder VM.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export LFS="${LFS:-/mnt/lfs}"
TARGET_DEV="${TARGET_DEV:-/dev/vdb}"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: 07-system-config.sh must run as root." >&2
    exit 1
fi

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot
trap 'bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --umount' EXIT

echo "=== Installing config/system files into ${LFS}/etc ==="
install -vDm644 "${REPO_ROOT}/config/system/10-eth-dhcp.network" \
    "${LFS}/etc/systemd/network/10-eth-dhcp.network"
install -vDm644 "${REPO_ROOT}/config/system/hostname" "${LFS}/etc/hostname"
install -vDm644 "${REPO_ROOT}/config/system/hosts" "${LFS}/etc/hosts"
install -vDm644 "${REPO_ROOT}/config/system/locale.conf" "${LFS}/etc/locale.conf"
install -vDm644 "${REPO_ROOT}/config/system/profile" "${LFS}/etc/profile"
install -vDm644 "${REPO_ROOT}/config/system/inputrc" "${LFS}/etc/inputrc"
install -vDm644 "${REPO_ROOT}/config/system/shells" "${LFS}/etc/shells"
install -vDm644 "${REPO_ROOT}/config/system/vconsole.conf" "${LFS}/etc/vconsole.conf"
install -vDm644 "${REPO_ROOT}/config/system/adjtime" "${LFS}/etc/adjtime"
install -vDm644 "${REPO_ROOT}/config/system/os-release" "${LFS}/etc/os-release"
install -vDm644 "${REPO_ROOT}/config/system/systemd-noclear.conf" \
    "${LFS}/etc/systemd/system/getty@tty1.service.d/noclear.conf"
install -vDm644 "${REPO_ROOT}/config/system/systemd-noclear.conf" \
    "${LFS}/etc/systemd/system/serial-getty@ttyS0.service.d/noclear.conf"

# Populate /etc/fstab with target GPT PARTUUIDs
efi_partuuid="$(blkid -s PARTUUID -o value "${TARGET_DEV}1")"
swap_partuuid="$(blkid -s PARTUUID -o value "${TARGET_DEV}2")"
root_partuuid="$(blkid -s PARTUUID -o value "${TARGET_DEV}3")"

for u in "${efi_partuuid}" "${swap_partuuid}" "${root_partuuid}"; do
    [[ -n "${u}" ]] || { echo "ERROR: Failed to read PARTUUIDs on ${TARGET_DEV}" >&2; exit 1; }
done

sed -e "s|__ROOT_PARTUUID__|${root_partuuid}|g" \
    -e "s|__SWAP_PARTUUID__|${swap_partuuid}|g" \
    -e "s|__EFI_PARTUUID__|${efi_partuuid}|g" \
    "${REPO_ROOT}/config/system/fstab.template" > "${LFS}/etc/fstab"
chmod 644 "${LFS}/etc/fstab"

echo "=== Enabling systemd services and DNS symlink inside chroot ==="
chroot "${LFS}" /usr/bin/env -i HOME=/root PATH=/usr/bin:/usr/sbin /bin/bash -euo pipefail -s << 'CHROOT_CFG'
ln -sfv /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
systemctl enable systemd-networkd.service || true
systemctl enable systemd-resolved.service || true
systemctl enable serial-getty@ttyS0.service || {
    mkdir -pv /etc/systemd/system/getty.target.wants
    ln -sfv /usr/lib/systemd/system/serial-getty@.service \
        /etc/systemd/system/getty.target.wants/serial-getty@ttyS0.service
}
CHROOT_CFG

echo "[PASS] 07-system-config.sh (Chapter 9) complete."
