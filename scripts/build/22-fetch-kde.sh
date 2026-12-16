#!/usr/bin/env bash
set -euo pipefail

# Fetch and MD5-verify Qt 6, KDE Frameworks 6, KDE Plasma 6, SDDM, Konsole, and Dolphin
# from BLFS 13.1-systemd, and pack ~/lfs-work/vm/kde-sources.img.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
SRC_DIR="${LFS_WORK_DIR}/sources-kde"
VM_DIR="${LFS_WORK_DIR}/vm"
IMG_PATH="${VM_DIR}/kde-sources.img"

# shellcheck source=../../config/kde-versions.env
source "${REPO_ROOT}/config/kde-versions.env"

mkdir -p "${SRC_DIR}/kf6" "${SRC_DIR}/plasma" "${VM_DIR}"
trap 'rm -f "${SRC_DIR}"/*.part "${SRC_DIR}"/*/*.part' EXIT

fetch_and_check() {
    local url="$1"
    local file="$2"
    local md5="$3"
    local dest="${SRC_DIR}/${file}"

    if [[ -f "${dest}" ]]; then
        local got
        got="$(md5sum "${dest}" | awk '{print $1}')"
        if [[ "${got}" == "${md5}" ]]; then
            return 0
        fi
        rm -f "${dest}"
    fi

    echo "Downloading ${file}..."
    curl -fSL --connect-timeout 30 --retry 3 -o "${dest}.part" "${url}"
    mv "${dest}.part" "${dest}"
    local got
    got="$(md5sum "${dest}" | awk '{print $1}')"
    if [[ "${got}" != "${md5}" ]]; then
        echo "ERROR: MD5 mismatch for ${file}: expected ${md5}, got ${got}" >&2
        rm -f "${dest}"
        exit 1
    fi
}

# 1. Core prerequisites, Qt6, SDDM, Konsole, Dolphin
fetch_and_check "${DUKTAPE_URL}" "${DUKTAPE_TARBALL}" "${DUKTAPE_MD5}"
fetch_and_check "${POLKIT_URL}" "${POLKIT_TARBALL}" "${POLKIT_MD5}"
fetch_and_check "${DOUBLE_CONVERSION_URL}" "${DOUBLE_CONVERSION_TARBALL}" "${DOUBLE_CONVERSION_MD5}"
fetch_and_check "${BOOST_URL}" "${BOOST_TARBALL}" "${BOOST_MD5}"
fetch_and_check "${VULKAN_HEADERS_URL}" "${VULKAN_HEADERS_TARBALL}" "${VULKAN_HEADERS_MD5}"
fetch_and_check "${VULKAN_LOADER_URL}" "${VULKAN_LOADER_TARBALL}" "${VULKAN_LOADER_MD5}"
fetch_and_check "${XCB_UTIL_IMAGE_URL}" "${XCB_UTIL_IMAGE_TARBALL}" "${XCB_UTIL_IMAGE_MD5}"
fetch_and_check "${XCB_UTIL_KEYSYMS_URL}" "${XCB_UTIL_KEYSYMS_TARBALL}" "${XCB_UTIL_KEYSYMS_MD5}"
fetch_and_check "${XCB_UTIL_RENDERUTIL_URL}" "${XCB_UTIL_RENDERUTIL_TARBALL}" "${XCB_UTIL_RENDERUTIL_MD5}"
fetch_and_check "${XCB_UTIL_WM_URL}" "${XCB_UTIL_WM_TARBALL}" "${XCB_UTIL_WM_MD5}"
fetch_and_check "${XCB_UTIL_CURSOR_URL}" "${XCB_UTIL_CURSOR_TARBALL}" "${XCB_UTIL_CURSOR_MD5}"
fetch_and_check "${QT6_URL}" "${QT6_TARBALL}" "${QT6_MD5}"
fetch_and_check "${POLKIT_QT_URL}" "${POLKIT_QT_TARBALL}" "${POLKIT_QT_MD5}"
fetch_and_check "${PHONON_URL}" "${PHONON_TARBALL}" "${PHONON_MD5}"
fetch_and_check "${PLASMA_WAYLAND_PROTOCOLS_URL}" "${PLASMA_WAYLAND_PROTOCOLS_TARBALL}" "${PLASMA_WAYLAND_PROTOCOLS_MD5}"
fetch_and_check "${SDDM_URL}" "${SDDM_TARBALL}" "${SDDM_MD5}"
fetch_and_check "${KONSOLE_URL}" "${KONSOLE_TARBALL}" "${KONSOLE_MD5}"
fetch_and_check "${DOLPHIN_URL}" "${DOLPHIN_TARBALL}" "${DOLPHIN_MD5}"

# 2. KDE Frameworks 6 (KF6)
while read -r md5 tarball; do
    [[ -z "${md5}" || "${md5}" == \#* ]] && continue
    fetch_and_check "${KF6_BASE_URL}/${tarball}" "kf6/${tarball}" "${md5}"
done < "${REPO_ROOT}/config/kde-frameworks-6.29.0.md5"

# 3. KDE Plasma 6
while read -r md5 tarball; do
    [[ -z "${md5}" || "${md5}" == \#* ]] && continue
    fetch_and_check "${PLASMA_BASE_URL}/${tarball}" "plasma/${tarball}" "${md5}"
done < "${REPO_ROOT}/config/kde-plasma-6.7.4.md5"

echo "=== Packing ${IMG_PATH} ==="
BYTES="$(du -sb "${SRC_DIR}" | awk '{print $1}')"
SIZE_MB=$(( (BYTES / 1024 / 1024) + 256 ))
rm -f "${IMG_PATH}"
truncate -s "${SIZE_MB}M" "${IMG_PATH}"
mkfs.ext4 -q -F -d "${SRC_DIR}" "${IMG_PATH}"
ls -lh "${IMG_PATH}"
echo "[PASS] 22-fetch-kde.sh complete."
