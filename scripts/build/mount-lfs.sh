#!/usr/bin/env bash
set -euo pipefail

# Mounts the target LFS disk (/dev/vdb) at /mnt/lfs (and virtual kernel FS if --chroot is given).
# Runs as root inside the builder VM.

TARGET_DEV="${TARGET_DEV:-/dev/vdb}"
LFS="${LFS:-/mnt/lfs}"
WITH_CHROOT_MOUNTS=0
if [[ "${1:-}" == "--chroot" ]]; then
    WITH_CHROOT_MOUNTS=1
fi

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
