#!/usr/bin/env bash
set -euo pipefail

# M9: Download and MD5-verify dosfstools source into ~/lfs-work/sources and
# inject it cleanly into ~/lfs-work/vm/sources.img (if not already present).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
SRC_DIR="${LFS_WORK_DIR}/sources"
SOURCES_IMG="${LFS_WORK_DIR}/vm/sources.img"

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/m9-versions.env"

mkdir -p "${SRC_DIR}"
trap 'rm -f "${SRC_DIR}"/*.part' EXIT

for entry in "${M9_SOURCES_LIST[@]}"; do
    IFS='|' read -r expected_md5 filename url <<< "${entry}"
    dst="${SRC_DIR}/${filename}"
    if [[ ! -f "${dst}" ]] || [[ "$(md5sum "${dst}" | awk '{print $1}')" != "${expected_md5}" ]]; then
        curl -fsSL --connect-timeout 30 --retry 3 -o "${dst}.part" "${url}"
        mv -f "${dst}.part" "${dst}"
    fi
    actual_md5="$(md5sum "${dst}" | awk '{print $1}')"
    if [[ "${actual_md5}" != "${expected_md5}" ]]; then
        echo "ERROR: MD5 mismatch on ${dst} (${actual_md5} != ${expected_md5})" >&2
        exit 1
    fi
    if [[ -f "${SOURCES_IMG}" ]]; then
        if ! debugfs -R "stat /${filename}" "${SOURCES_IMG}" 2>/dev/null | grep -q "Inode:"; then
            debugfs -w -R "write ${dst} ${filename}" "${SOURCES_IMG}"
            e2fsck -fy "${SOURCES_IMG}" >/dev/null 2>&1 || true
        fi
    fi
    echo "[OK] Verified ${filename} (${actual_md5})"
done
