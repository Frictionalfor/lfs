#!/usr/bin/env bash
set -euo pipefail

# Stage A fetch script: download Stage A sources and Neovim offline deps into
# ~/lfs-work/sources/apps-a/ and pack ~/lfs-work/vm/apps-a-sources.img.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
SRC_DIR="${LFS_WORK_DIR}/sources/apps-a"
OUT_IMG="${LFS_WORK_DIR}/vm/apps-a-sources.img"

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/apps-a-versions.env"

mkdir -p "${SRC_DIR}/nvim-deps" "$(dirname "${OUT_IMG}")"

for entry in "${APPS_A_DOWNLOADS[@]}"; do
    IFS='|' read -r filename url <<< "${entry}"
    dst="${SRC_DIR}/${filename}"
    if [[ ! -s "${dst}" ]]; then
        echo "Fetching ${filename}..."
        curl -fL --retry 3 -o "${dst}.tmp" "${url}"
        mv -f "${dst}.tmp" "${dst}"
    fi
done

for entry in "${NEOVIM_BUNDLED_DEPS[@]}"; do
    IFS='|' read -r filename url expected_sha <<< "${entry}"
    dst="${SRC_DIR}/nvim-deps/${filename}"
    if [[ ! -s "${dst}" ]] || [[ "$(sha256sum "${dst}" | awk '{print $1}')" != "${expected_sha}" ]]; then
        echo "Fetching nvim dep ${filename}..."
        curl -fL --retry 3 -o "${dst}.tmp" "${url}"
        mv -f "${dst}.tmp" "${dst}"
    fi
    actual_sha="$(sha256sum "${dst}" | awk '{print $1}')"
    if [[ "${actual_sha}" != "${expected_sha}" ]]; then
        echo "ERROR: SHA-256 mismatch on ${dst} (${actual_sha} != ${expected_sha})" >&2
        exit 1
    fi
done

echo "=== Packing ${OUT_IMG} ==="
rm -f "${OUT_IMG}.tmp"
truncate -s 600M "${OUT_IMG}.tmp"
mke2fs -t ext4 -d "${SRC_DIR}" -L APPS-A-SRC -q -F "${OUT_IMG}.tmp"
mv -f "${OUT_IMG}.tmp" "${OUT_IMG}"
ls -lh "${OUT_IMG}"
echo "[PASS] Packed ${OUT_IMG}"
