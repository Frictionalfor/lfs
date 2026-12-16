#!/usr/bin/env bash
set -euo pipefail

# Mounts the target LFS disk (/dev/vdb) at /mnt/lfs (and virtual kernel FS if --chroot is given).
# Runs as root inside the builder VM.

TARGET_DEV="${TARGET_DEV:-/dev/vdb}"
LFS="${LFS:-/mnt/lfs}"
WITH_CHROOT_MOUNTS=0
DO_UMOUNT=0
if [[ "${1:-}" == "--chroot" ]]; then
    WITH_CHROOT_MOUNTS=1
elif [[ "${1:-}" == "--umount" ]]; then
    DO_UMOUNT=1
fi

if [[ "${DO_UMOUNT}" -eq 1 ]]; then
    umount -R "${LFS}/dev" "${LFS}/proc" "${LFS}/sys" "${LFS}/run" 2>/dev/null || true
    mountpoint -q "${LFS}/boot/efi" && umount "${LFS}/boot/efi" || true
    mountpoint -q "${LFS}" && umount "${LFS}" || true
    swapoff "${TARGET_DEV}2" 2>/dev/null || true
    exit 0
fi

for part in "${TARGET_DEV}1" "${TARGET_DEV}3"; do
    [[ -b "${part}" ]] || { echo "ERROR: Missing block device ${part}" >&2; exit 1; }
done

mkdir -pv "${LFS}"
if ! mountpoint -q "${LFS}"; then
    mount "${TARGET_DEV}3" "${LFS}"
fi
mkdir -pv "${LFS}/boot/efi"
if ! mountpoint -q "${LFS}/boot/efi"; then
    mount "${TARGET_DEV}1" "${LFS}/boot/efi"
fi
swapon "${TARGET_DEV}2" 2>/dev/null || true

if [[ "${WITH_CHROOT_MOUNTS}" -eq 1 ]]; then
    mkdir -pv "${LFS}"/{dev,proc,sys,run}
    mountpoint -q "${LFS}/dev"     || mount -v --bind /dev "${LFS}/dev"
    mountpoint -q "${LFS}/dev/pts" || mount -vt devpts devpts -o gid=5,mode=0620 "${LFS}/dev/pts"
    mountpoint -q "${LFS}/proc"    || mount -vt proc proc "${LFS}/proc"
    mountpoint -q "${LFS}/sys"     || mount -vt sysfs sysfs "${LFS}/sys"
    mountpoint -q "${LFS}/run"     || mount -vt tmpfs tmpfs "${LFS}/run"
    if [[ -h "${LFS}/dev/shm" ]]; then
        install -v -d -m 1777 "${LFS}$(realpath /dev/shm)"
    else
        mountpoint -q "${LFS}/dev/shm" || mount -vt tmpfs -o nosuid,nodev tmpfs "${LFS}/dev/shm"
    fi
fi
