#!/usr/bin/env bash
set -euo pipefail

# Stage B1 fetch script: download Xorg client libs, GTK3, PDF, Archive, and
# browser C runtime sources into ~/lfs-work/sources/apps-b1/ and pack
# ~/lfs-work/vm/apps-b1-sources.img.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
SRC_DIR="${LFS_WORK_DIR}/sources/apps-b1"
OUT_IMG="${LFS_WORK_DIR}/vm/apps-b1-sources.img"

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/m6-versions.env"
# shellcheck disable=SC1091
source "${REPO_ROOT}/config/apps-a-versions.env"
# shellcheck disable=SC1091
source "${REPO_ROOT}/config/apps-b1-versions.env"

mkdir -p "${SRC_DIR}/xorg-lib7" "$(dirname "${OUT_IMG}")"

fetch_item() {
    local expected_md5="$1"
    local dst="$2"
    local url="$3"
    if [[ ! -s "${dst}" ]] || [[ "${expected_md5}" != "-" && "$(md5sum "${dst}" | awk '{print $1}')" != "${expected_md5}" ]]; then
        echo "Fetching $(basename "${dst}")..."
        curl --http1.1 -fL --retry 5 --retry-all-errors --connect-timeout 30 --max-time 600 -C - -sS -o "${dst}.tmp" "${url}"
        mv -f "${dst}.tmp" "${dst}"
    fi
    if [[ "${expected_md5}" != "-" ]]; then
        local actual_md5
        actual_md5="$(md5sum "${dst}" | awk '{print $1}')"
        if [[ "${actual_md5}" != "${expected_md5}" ]]; then
            echo "ERROR: MD5 mismatch on ${dst} (${actual_md5} != ${expected_md5})" >&2
            exit 1
        fi
    fi
}
export -f fetch_item

# Include Mesa (gl.pc), Cairo (cairo-xlib.pc), and imv from prior stage caches
if [[ -s "${LFS_WORK_DIR}/sources/m6/${MESA_TARBALL}" ]]; then
    cp -f "${LFS_WORK_DIR}/sources/m6/${MESA_TARBALL}" "${SRC_DIR}/${MESA_TARBALL}"
else
    fetch_item "${MESA_MD5}" "${SRC_DIR}/${MESA_TARBALL}" "${MESA_URL}"
fi
if [[ -s "${LFS_WORK_DIR}/sources/m6/${CAIRO_TARBALL}" ]]; then
    cp -f "${LFS_WORK_DIR}/sources/m6/${CAIRO_TARBALL}" "${SRC_DIR}/${CAIRO_TARBALL}"
else
    fetch_item "${CAIRO_MD5}" "${SRC_DIR}/${CAIRO_TARBALL}" "${CAIRO_URL}"
fi
if [[ -s "${LFS_WORK_DIR}/sources/apps-a/${IMV_TARBALL}" ]]; then
    cp -f "${LFS_WORK_DIR}/sources/apps-a/${IMV_TARBALL}" "${SRC_DIR}/${IMV_TARBALL}"
fi

printf '%s\n' "${APPS_B1_DOWNLOADS[@]}" | xargs -P "${JOBS:-2}" -I{} bash -c '
    IFS="|" read -r expected_md5 filename url <<< "$1"
    fetch_item "${expected_md5}" "'"${SRC_DIR}"'/${filename}" "${url}"
' _ {}

printf '%s\n' "${XORG_LIB7_MD5_ENTRIES[@]}" > "${SRC_DIR}/xorg-lib7/lib-7.md5"
printf '%s\n' "${XORG_LIB7_MD5_ENTRIES[@]}" | xargs -P "${JOBS:-2}" -I{} bash -c '
    line="$1"
    expected_md5="${line%% *}"
    filename="${line##* }"
    fetch_item "${expected_md5}" "'"${SRC_DIR}"'/xorg-lib7/${filename}" "https://www.x.org/pub/individual/lib/${filename}"
' _ {}

# Pack a tarball placeholder for the Xorg lib-7 recipe so run-recipe.sh extracts xorg-lib7 cleanly
tar -C "${SRC_DIR}" -cf "${SRC_DIR}/xorg-lib7-${XORG_LIB7_VERSION}.tar" xorg-lib7

src_mb="$(du -sm "${SRC_DIR}" | awk '{print $1}')"
img_mb=$((src_mb + 128))
echo "=== Packing ${OUT_IMG} (${img_mb}M) ==="
rm -f "${OUT_IMG}.tmp"
truncate -s "${img_mb}M" "${OUT_IMG}.tmp"
mke2fs -t ext4 -d "${SRC_DIR}" -L APPS-B1-SRC -q -F "${OUT_IMG}.tmp"
mv -f "${OUT_IMG}.tmp" "${OUT_IMG}"
ls -lh "${OUT_IMG}"
echo "[PASS] Packed ${OUT_IMG}"
