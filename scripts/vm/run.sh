#!/usr/bin/env bash
set -euo pipefail

LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
VM_DIR="${LFS_WORK_DIR}/vm"
VM_CONF_PATH="${VM_DIR}/vm.conf"

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Launch the LFS build VM created by scripts/vm/create.sh.

Options:
  --disk <path>       Override the primary qcow2 disk path (default from vm.conf)
  --ovmf-vars <path>  Override the OVMF_VARS.4m.fd path (default from vm.conf)
  --extra-disk <path> Attach an additional read-write qcow2 disk (e.g. target lfs-disk.qcow2)
  --ro-disk <path>    Attach an additional read-only raw/ext4 disk image (e.g. sources.img)
  --rw-disk <path>    Attach an additional read-write raw disk image (e.g. M9 ISO export stage)
  --iso <path>        Attach a bootable ISO image (boots from CD-ROM first)
  --ssh-port <port>   Forward host 127.0.0.1:<port> to VM port 22
  --monitor <path>    Attach QEMU Human Monitor Unix socket at <path>
  --gui               Enable GTK graphical display alongside serial console
  --headless          Disable graphical display (default; serial mon:stdio)
  --dry-run           Print the QEMU command without launching the VM
  -h, --help          Show this help message
EOF
}

if [[ ! -f "${VM_CONF_PATH}" ]]; then
    echo "ERROR: ${VM_CONF_PATH} not found. Run scripts/vm/create.sh first." >&2
    exit 1
fi

# shellcheck disable=SC1090
source "${VM_CONF_PATH}"

OVERRIDE_DISK=""
OVERRIDE_OVMF_VARS=""
EXTRA_DISK=""
RO_DISK=""
RW_DISK=""
ISO_PATH=""
SSH_PORT=""
MONITOR_SOCK=""
DISPLAY_MODE="none"
DRY_RUN=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --disk)
            [[ $# -ge 2 ]] || { echo "ERROR: --disk requires a path" >&2; exit 1; }
            OVERRIDE_DISK="$2"
            shift 2
            ;;
        --ovmf-vars)
            [[ $# -ge 2 ]] || { echo "ERROR: --ovmf-vars requires a path" >&2; exit 1; }
            OVERRIDE_OVMF_VARS="$2"
            shift 2
            ;;
        --extra-disk)
            [[ $# -ge 2 ]] || { echo "ERROR: --extra-disk requires a path" >&2; exit 1; }
            EXTRA_DISK="$2"
            shift 2
            ;;
        --ro-disk)
            [[ $# -ge 2 ]] || { echo "ERROR: --ro-disk requires a path" >&2; exit 1; }
            RO_DISK="$2"
            shift 2
            ;;
        --rw-disk)
            [[ $# -ge 2 ]] || { echo "ERROR: --rw-disk requires a path" >&2; exit 1; }
            RW_DISK="$2"
            shift 2
            ;;
        --iso)
            [[ $# -ge 2 ]] || { echo "ERROR: --iso requires a path" >&2; exit 1; }
            ISO_PATH="$2"
            shift 2
            ;;
        --ssh-port)
            [[ $# -ge 2 ]] || { echo "ERROR: --ssh-port requires a port" >&2; exit 1; }
            SSH_PORT="$2"
            shift 2
            ;;
        --monitor)
            [[ $# -ge 2 ]] || { echo "ERROR: --monitor requires a socket path" >&2; exit 1; }
            MONITOR_SOCK="$2"
            shift 2
            ;;
        --gui)
            DISPLAY_MODE="gtk"
            shift
            ;;
        --headless)
            DISPLAY_MODE="none"
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "ERROR: Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

ACTIVE_DISK="${OVERRIDE_DISK:-${DISK_PATH}}"
ACTIVE_OVMF_VARS="${OVERRIDE_OVMF_VARS:-${OVMF_VARS_PATH}}"
if [[ ! -f "${ACTIVE_DISK}" ]]; then
    echo "ERROR: Disk image not found: ${ACTIVE_DISK}" >&2
    exit 1
fi

if [[ ! -r "${OVMF_CODE_PATH}" || ! -w "${ACTIVE_OVMF_VARS}" ]]; then
    echo "ERROR: OVMF firmware files missing or unreadable/unwritable (${OVMF_CODE_PATH}, ${ACTIVE_OVMF_VARS})." >&2
    exit 1
fi

NETDEV_OPT="user,id=net0"
if [[ -n "${SSH_PORT}" ]]; then
    if [[ ! "${SSH_PORT}" =~ ^[0-9]+$ ]] || (( SSH_PORT < 1 || SSH_PORT > 65535 )); then
        echo "ERROR: --ssh-port must be an integer between 1 and 65535 (got '${SSH_PORT}')" >&2
        exit 1
    fi
    NETDEV_OPT="${NETDEV_OPT},hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22"
fi

qemu_args=(
    qemu-system-x86_64
    -name "${VM_NAME}"
    -machine q35,accel=kvm
    -enable-kvm
    -cpu host
    -smp "${VM_CPUS}"
    -m "${VM_RAM}"
    -drive "if=pflash,format=raw,readonly=on,file=${OVMF_CODE_PATH}"
    -drive "if=pflash,format=raw,file=${ACTIVE_OVMF_VARS}"
    -drive "file=${ACTIVE_DISK},if=virtio,format=qcow2,discard=unmap"
    -device virtio-gpu-pci
    -device virtio-rng-pci
    -netdev "${NETDEV_OPT}"
    -device virtio-net-pci,netdev=net0
    -virtfs "local,path=${SHARED_DIR},mount_tag=${SHARED_TAG},security_model=none,id=fsdev0,readonly=on"
    -serial mon:stdio
    -display "${DISPLAY_MODE}"
)

if [[ -n "${EXTRA_DISK}" ]]; then
    [[ -f "${EXTRA_DISK}" ]] || { echo "ERROR: Extra disk not found: ${EXTRA_DISK}" >&2; exit 1; }
    qemu_args+=(-drive "file=${EXTRA_DISK},if=virtio,format=qcow2,discard=unmap")
fi

if [[ -n "${RO_DISK}" ]]; then
    [[ -f "${RO_DISK}" ]] || { echo "ERROR: Read-only disk image not found: ${RO_DISK}" >&2; exit 1; }
    qemu_args+=(-drive "file=${RO_DISK},if=virtio,format=raw,readonly=on")
fi

if [[ -n "${RW_DISK}" ]]; then
    [[ -f "${RW_DISK}" ]] || { echo "ERROR: Read-write disk image not found: ${RW_DISK}" >&2; exit 1; }
    qemu_args+=(-drive "file=${RW_DISK},if=virtio,format=raw")
fi

if [[ -n "${ISO_PATH}" ]]; then
    if [[ ! -f "${ISO_PATH}" ]]; then
        echo "ERROR: ISO image not found: ${ISO_PATH}" >&2
        exit 1
    fi
    qemu_args+=(
        -drive "id=cdrom0,if=none,format=raw,readonly=on,file=${ISO_PATH}"
        -device "ide-cd,drive=cdrom0,bootindex=1"
    )
fi

if [[ -n "${MONITOR_SOCK}" ]]; then
    qemu_args+=(-monitor "unix:${MONITOR_SOCK},server,nowait")
fi

if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '%q ' "${qemu_args[@]}"
    printf '\n'
    exit 0
fi

if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
    echo "ERROR: /dev/kvm is not accessible." >&2
    exit 1
fi

exec "${qemu_args[@]}"
