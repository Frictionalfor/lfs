#!/usr/bin/env bash
set -euo pipefail

# Fetches and MD5-verifies all M6 Wayland/Mesa/Labwc/foot/fuzzel sources into
# ~/lfs-work/sources/m6 and packs LFS + M5 + M6 sources into ~/lfs-work/vm/sources.img.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
LFS_SRC_DIR="${LFS_WORK_DIR}/sources/lfs-13.1"
BLFS_SRC_DIR="${LFS_WORK_DIR}/sources/blfs-13.1"
M6_SRC_DIR="${LFS_WORK_DIR}/sources/m6"
VM_DIR="${LFS_WORK_DIR}/vm"
SOURCES_IMG="${VM_DIR}/sources.img"
STAGE_DIR="${LFS_WORK_DIR}/sources/.sources-stage"
JOBS="${FETCH_JOBS:-6}"

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/versions.env"
# shellcheck disable=SC1091
source "${REPO_ROOT}/config/blfs-versions.env"
# shellcheck disable=SC1091
source "${REPO_ROOT}/config/m6-versions.env"

mkdir -p "${M6_SRC_DIR}" "${VM_DIR}"

echo "Fetching and verifying ${#M6_SOURCES_LIST[@]} M6 graphics & Wayland source files (jobs=${JOBS})..."

fetch_m6_one() {
    local entry="$1"
    local expected_md5 filename url target actual_md5
    IFS='|' read -r expected_md5 filename url <<< "${entry}"
    target="${M6_SRC_DIR}/${filename}"

    if [[ -f "${target}" ]]; then
        actual_md5="$(md5sum "${target}" | awk '{print $1}')"
        if [[ "${actual_md5}" == "${expected_md5}" ]]; then
            return 0
        fi
        echo "[WARN] Checksum mismatch for cached ${filename}; re-downloading..."
        rm -f "${target}"
    fi

    echo "Downloading ${filename}..."
    if ! wget -q --tries=3 --timeout=60 -O "${target}" "${url}"; then
        echo "ERROR: Failed to download ${filename} from ${url}" >&2
        rm -f "${target}"
        return 1
    fi

    actual_md5="$(md5sum "${target}" | awk '{print $1}')"
    if [[ "${actual_md5}" != "${expected_md5}" ]]; then
        echo "ERROR: MD5 mismatch for ${filename} (got ${actual_md5}, expected ${expected_md5})" >&2
        rm -f "${target}"
        return 1
    fi
}

export M6_SRC_DIR
export -f fetch_m6_one

printf '%s\n' "${M6_SOURCES_LIST[@]}" | xargs -P "${JOBS}" -I{} bash -c 'fetch_m6_one "$@"' _ {}

: > "${M6_SRC_DIR}/md5sums"
for entry in "${M6_SOURCES_LIST[@]}"; do
    IFS='|' read -r expected_md5 filename _ <<< "${entry}"
    printf '%s  %s\n' "${expected_md5}" "${filename}" >> "${M6_SRC_DIR}/md5sums"
done

(cd "${M6_SRC_DIR}" && md5sum -c md5sums >/dev/null)
echo "[OK] All ${#M6_SOURCES_LIST[@]} M6 source files verified."

for d in "${LFS_SRC_DIR}" "${BLFS_SRC_DIR}"; do
    [[ -d "${d}" ]] || { echo "ERROR: ${d} missing." >&2; exit 1; }
done

rm -rf "${STAGE_DIR}"
mkdir -p "${STAGE_DIR}"
cp -al "${LFS_SRC_DIR}"/. "${STAGE_DIR}/"
rm -f "${STAGE_DIR}/md5sums"
cp -al "${BLFS_SRC_DIR}"/. "${STAGE_DIR}/"
rm -f "${STAGE_DIR}/md5sums"
cp -al "${M6_SRC_DIR}"/. "${STAGE_DIR}/"
rm -f "${STAGE_DIR}/md5sums"
cp -a "${LFS_SRC_DIR}/md5sums" "${STAGE_DIR}/lfs.md5sums"
cp -a "${BLFS_SRC_DIR}/md5sums" "${STAGE_DIR}/blfs.md5sums"
cp -a "${M6_SRC_DIR}/md5sums" "${STAGE_DIR}/m6.md5sums"
cat "${LFS_SRC_DIR}/md5sums" "${BLFS_SRC_DIR}/md5sums" "${M6_SRC_DIR}/md5sums" > "${STAGE_DIR}/md5sums"

src_kb="$(du -sk "${STAGE_DIR}" | awk '{print $1}')"
img_mb=$(( (src_kb / 1024) + 128 ))
tmp_img="${SOURCES_IMG}.tmp"
rm -f "${tmp_img}"
truncate -s "${img_mb}M" "${tmp_img}"
mkfs.ext4 -q -d "${STAGE_DIR}" -L "LFS-SOURCES" "${tmp_img}"
mv "${tmp_img}" "${SOURCES_IMG}"
rm -rf "${STAGE_DIR}"
echo "[OK] Built combined read-only sources image: ${SOURCES_IMG} (${img_mb}M)"
