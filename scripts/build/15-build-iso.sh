#!/usr/bin/env bash
set -euo pipefail

# M9: Host-side ISO assembler.
# 1. Creates temporary export.img (ext4, label LFS-EXPORT), runs 14-prepare-live-rootfs.sh in builder VM.
# 2. Extracts vmlinuz, initrd.img, and rootfs.tar without root using debugfs.
# 3. Packs live/filesystem.squashfs via sqfstar (-comp zstd) preserving root ownership/modes.
# 4. Generates hybrid UEFI bootable ISO ~/lfs-work/iso/lfs-distro-m9.iso (+ .sha256) with grub-mkrescue.
# 5. Deletes temporary export.img, rootfs.tar, and staging files immediately to keep host disk lean.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
ISO_DIR="${LFS_WORK_DIR}/iso"
OUT_ISO="${1:-${ISO_DIR}/lfs-distro-m9.iso}"

for tool in debugfs sqfstar grub-mkrescue mke2fs sha256sum; do
    command -v "${tool}" >/dev/null 2>&1 || { echo "ERROR: Missing required host tool '${tool}'" >&2; exit 1; }
done

mkdir -p "${ISO_DIR}"
EXPORT_IMG="${ISO_DIR}/export.img"
STAGE_DIR="$(mktemp -d -t iso-stage.XXXXXX)"
ROOTFS_TAR="${STAGE_DIR}/rootfs.tar"

cleanup() {
    rm -rf "${STAGE_DIR}" "${EXPORT_IMG}"
}
trap cleanup EXIT

mkdir -p "${STAGE_DIR}/iso/boot/grub" "${STAGE_DIR}/iso/live"
rm -f "${EXPORT_IMG}"
truncate -s 6G "${EXPORT_IMG}"
mke2fs -t ext4 -L LFS-EXPORT -q -F "${EXPORT_IMG}"

echo "=== Preparing rootfs, kernel, installer, and initrd in builder VM ==="
RW_DISK="${EXPORT_IMG}" "${REPO_ROOT}/scripts/vm/exec-builder.sh" \
    "bash /mnt/repo/scripts/build/14-prepare-live-rootfs.sh"

echo "=== Extracting vmlinuz, initrd.img, and rootfs.tar from export.img ==="
debugfs -R "dump /vmlinuz ${STAGE_DIR}/iso/boot/vmlinuz" "${EXPORT_IMG}" || { echo "ERROR: debugfs failed to extract vmlinuz" >&2; exit 1; }
debugfs -R "dump /initrd.img ${STAGE_DIR}/iso/boot/initrd.img" "${EXPORT_IMG}" || { echo "ERROR: debugfs failed to extract initrd.img" >&2; exit 1; }
debugfs -R "dump /rootfs.tar ${ROOTFS_TAR}" "${EXPORT_IMG}" || { echo "ERROR: debugfs failed to extract rootfs.tar" >&2; exit 1; }

# Verify extraction succeeded
for f in "${STAGE_DIR}/iso/boot/vmlinuz" "${STAGE_DIR}/iso/boot/initrd.img" "${ROOTFS_TAR}"; do
    [[ -f "${f}" && -s "${f}" ]] || { echo "ERROR: Extraction failed or file is empty: ${f}" >&2; exit 1; }
done

rm -f "${EXPORT_IMG}"

echo "=== Building SquashFS live image with sqfstar ==="
sqfstar -comp zstd -no-progress "${STAGE_DIR}/iso/live/filesystem.squashfs" < "${ROOTFS_TAR}"
rm -f "${ROOTFS_TAR}"

cat > "${STAGE_DIR}/iso/boot/grub/grub.cfg" << 'EOF'
serial --unit=0 --speed=115200 --word=8 --parity=no --stop=1
terminal_input console serial
terminal_output console serial

set default=0
set timeout=5

menuentry "LFS Distro Live & Installer (Linux 7.1.8)" {
    linux /boot/vmlinuz console=tty0 console=ttyS0,115200n8 systemd.show_status=true
    initrd /boot/initrd.img
}

menuentry "LFS Distro Recovery Mode (Repair Tools)" {
    linux /boot/vmlinuz console=tty0 console=ttyS0,115200n8 systemd.unit=lfs-recovery.target lfs.mode=recovery
    initrd /boot/initrd.img
}
EOF

echo "=== Creating UEFI bootable ISO: ${OUT_ISO} ==="
rm -f "${OUT_ISO}" "${OUT_ISO}.sha256"
grub-mkrescue -o "${OUT_ISO}" "${STAGE_DIR}/iso" -- -volid LFS_LIVE
(
    cd "$(dirname "${OUT_ISO}")"
    sha256sum "$(basename "${OUT_ISO}")" > "$(basename "${OUT_ISO}").sha256"
)

ls -lh "${OUT_ISO}" "${OUT_ISO}.sha256"
echo "[PASS] Built bootable ISO: ${OUT_ISO}"
