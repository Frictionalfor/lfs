#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
SRC_DIR="${LFS_WORK_DIR}/sources/lfs-13.1"
VM_DIR="${LFS_WORK_DIR}/vm"
SOURCES_IMG="${VM_DIR}/sources.img"
JOBS="${FETCH_JOBS:-6}"

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/versions.env"

mkdir -p "${SRC_DIR}" "${VM_DIR}"
trap 'rm -f "${SRC_DIR}"/*.part' EXIT

echo "Fetching and verifying ${#LFS_SOURCES_LIST[@]} LFS ${LFS_VERSION} (${LFS_VARIANT}) source files (jobs=${JOBS})..."

fetch_one() {
    local entry="$1"
    local expected_md5 filename url target actual_md5 mirror_url
    IFS='|' read -r expected_md5 filename url <<< "${entry}"
    target="${SRC_DIR}/${filename}"

    if [[ -f "${target}" ]]; then
        actual_md5="$(md5sum "${target}" | awk '{print $1}')"
        if [[ "${actual_md5}" == "${expected_md5}" ]]; then
            return 0
        fi
        echo "[WARN] Checksum mismatch for cached ${filename}; re-downloading..."
        rm -f "${target}"
    fi

    echo "Downloading ${filename}..."
    mirror_url="https://ftp.osuosl.org/pub/lfs/lfs-packages/${LFS_VERSION}/${filename}"
    if ! wget -q --tries=2 --timeout=30 -O "${target}.part" "${mirror_url}" \
       && ! wget -q --tries=2 --timeout=30 -O "${target}.part" "${url}"; then
        echo "ERROR: Failed to download ${filename} from ${mirror_url} or ${url}" >&2
        rm -f "${target}.part"
        return 1
    fi
    mv -f "${target}.part" "${target}"

    actual_md5="$(md5sum "${target}" | awk '{print $1}')"
    if [[ "${actual_md5}" != "${expected_md5}" ]]; then
        echo "ERROR: MD5 mismatch for ${filename} (got ${actual_md5}, expected ${expected_md5})" >&2
        rm -f "${target}"
        return 1
    fi
}

export SRC_DIR LFS_VERSION
export -f fetch_one

printf '%s\n' "${LFS_SOURCES_LIST[@]}" | xargs -P "${JOBS}" -I{} bash -c 'fetch_one "$@"' _ {}

: > "${SRC_DIR}/md5sums"
for entry in "${LFS_SOURCES_LIST[@]}"; do
    IFS='|' read -r expected_md5 filename _ <<< "${entry}"
    printf '%s  %s\n' "${expected_md5}" "${filename}" >> "${SRC_DIR}/md5sums"
done

(cd "${SRC_DIR}" && md5sum -c md5sums >/dev/null)
echo "[OK] All ${#LFS_SOURCES_LIST[@]} LFS ${LFS_VERSION} tarballs and patches verified."

src_kb="$(du -sk "${SRC_DIR}" | awk '{print $1}')"
img_mb=$(( (src_kb / 1024) + 128 ))
tmp_img="${SOURCES_IMG}.tmp"
rm -f "${tmp_img}"
truncate -s "${img_mb}M" "${tmp_img}"
mkfs.ext4 -q -d "${SRC_DIR}" -L "LFS-SOURCES" "${tmp_img}"
mv "${tmp_img}" "${SOURCES_IMG}"
echo "[OK] Built read-only sources image: ${SOURCES_IMG} (${img_mb}M)"
