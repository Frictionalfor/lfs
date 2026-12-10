#!/usr/bin/env bash
set -euo pipefail

LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
BUILDER_CACHE="${LFS_WORK_DIR}/sources/builder"
VM_DIR="${LFS_WORK_DIR}/vm"
VM_CONF="${VM_DIR}/vm.conf"

IMAGE_NAME="debian-13-nocloud-amd64.qcow2"
BASE_URL="https://cloud.debian.org/images/cloud/trixie/latest"
BUILDER_DISK="${VM_DIR}/builder.qcow2"
BUILDER_VARS="${VM_DIR}/builder-OVMF_VARS.4m.fd"
BUILDER_SIZE="${BUILDER_SIZE:-20G}"

if [[ ! -f "${VM_CONF}" ]]; then
    echo "ERROR: ${VM_CONF} not found. Run scripts/vm/create.sh first." >&2
    exit 1
fi

# shellcheck disable=SC1090
source "${VM_CONF}"

mkdir -p "${BUILDER_CACHE}" "${VM_DIR}"

echo "Fetching Debian 13 (trixie) nocloud SHA512SUMS..."
wget -q -O "${BUILDER_CACHE}/SHA512SUMS" "${BASE_URL}/SHA512SUMS"
expected_sha="$(awk -v img="${IMAGE_NAME}" '$2 == img {print $1}' "${BUILDER_CACHE}/SHA512SUMS")"
if [[ -z "${expected_sha}" ]]; then
    echo "ERROR: Could not find ${IMAGE_NAME} in SHA512SUMS" >&2
    exit 1
fi

cached_img="${BUILDER_CACHE}/${IMAGE_NAME}"
if [[ -f "${cached_img}" ]]; then
    actual_sha="$(sha512sum "${cached_img}" | awk '{print $1}')"
    if [[ "${actual_sha}" == "${expected_sha}" ]]; then
        echo "[OK] Cached ${IMAGE_NAME} checksum matches."
    else
        echo "[WARN] Cached ${IMAGE_NAME} checksum mismatch; re-downloading..."
        wget -O "${cached_img}" "${BASE_URL}/${IMAGE_NAME}"
    fi
else
    echo "Downloading ${IMAGE_NAME}..."
    wget -O "${cached_img}" "${BASE_URL}/${IMAGE_NAME}"
fi

echo "${expected_sha}  ${cached_img}" | sha512sum -c -

if [[ ! -f "${BUILDER_DISK}" ]]; then
    cp "${cached_img}" "${BUILDER_DISK}"
    qemu-img resize "${BUILDER_DISK}" "${BUILDER_SIZE}"
    echo "[OK] Created builder disk ${BUILDER_DISK} (${BUILDER_SIZE})"
else
    echo "[OK] Existing builder disk preserved: ${BUILDER_DISK}"
fi

if [[ ! -f "${BUILDER_VARS}" ]]; then
    src_vars="$(dirname "${OVMF_CODE_PATH}")/OVMF_VARS.4m.fd"
    cp "${src_vars}" "${BUILDER_VARS}"
    chmod 644 "${BUILDER_VARS}"
    echo "[OK] Created builder OVMF vars: ${BUILDER_VARS}"
else
    echo "[OK] Existing builder OVMF vars preserved: ${BUILDER_VARS}"
fi
