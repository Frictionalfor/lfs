#!/usr/bin/env bash
set -euo pipefail

# Stage B2 fetch script: download LLVM, Rust (+ 1.96.0 stage0), Node.js,
# cbindgen, cargo-c, librsvg, Firefox ESR, and GOffice/Gnumeric into
# ~/lfs-work/sources/apps-b2/, generate offline cargo vendor tarballs for
# Rust crates, and pack ~/lfs-work/vm/apps-b2-sources.img.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LFS_WORK_DIR="${LFS_WORK_DIR:-${HOME}/lfs-work}"
SRC_DIR="${LFS_WORK_DIR}/sources/apps-b2"
OUT_IMG="${LFS_WORK_DIR}/vm/apps-b2-sources.img"
JOBS="${JOBS:-4}"

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/apps-b2-versions.env"

mkdir -p "${SRC_DIR}/rust-stage0" "$(dirname "${OUT_IMG}")"

fetch_md5_one() {
    local entry="$1"
    IFS='|' read -r expected_md5 filename url <<< "${entry}"
    local dst="${SRC_DIR}/${filename}"
    if [[ ! -s "${dst}" ]] || [[ "${expected_md5}" != "-" && "$(md5sum "${dst}" | awk '{print $1}')" != "${expected_md5}" ]]; then
        echo "Fetching ${filename}..."
        curl --http1.1 -fL --retry 5 --retry-all-errors --connect-timeout 15 -C - -sS -o "${dst}.tmp" "${url}"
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
export SRC_DIR
export -f fetch_md5_one

printf '%s\n' "${APPS_B2_DOWNLOADS[@]}" | xargs -P "${JOBS}" -I{} bash -c 'fetch_md5_one "$@"' _ {}

for entry in "${RUSTC_STAGE0_ARCHIVES[@]}"; do
    IFS='|' read -r filename url expected_sha <<< "${entry}"
    dst="${SRC_DIR}/rust-stage0/${filename}"
    if [[ ! -s "${dst}" ]] || [[ "$(sha256sum "${dst}" | awk '{print $1}')" != "${expected_sha}" ]]; then
        echo "Fetching Rust stage0 ${filename}..."
        curl --http1.1 -fL --retry 5 --retry-all-errors --connect-timeout 15 -C - -sS -o "${dst}.tmp" "${url}"
        mv -f "${dst}.tmp" "${dst}"
    fi
    actual_sha="$(sha256sum "${dst}" | awk '{print $1}')"
    if [[ "${actual_sha}" != "${expected_sha}" ]]; then
        echo "ERROR: SHA-256 mismatch on ${dst} (${actual_sha} != ${expected_sha})" >&2
        exit 1
    fi
done

# Unpack host stage0 cargo temporarily to pre-vendor offline crate tarballs
WORK_TMP="$(mktemp -d -t apps-b2-vendor.XXXXXX)"
cleanup_tmp() { rm -rf "${WORK_TMP}"; }
trap cleanup_tmp EXIT

tar -xf "${SRC_DIR}/rust-stage0/cargo-${RUSTC_STAGE0_VERSION}-x86_64-unknown-linux-gnu.tar.xz" -C "${WORK_TMP}"
CARGO_HOST_BIN="$(find "${WORK_TMP}" -type f -name cargo -perm -111 | head -n1)"
[[ -x "${CARGO_HOST_BIN}" ]] || { echo "ERROR: Could not locate cargo binary in stage0 archive" >&2; exit 1; }

vendor_crate() {
    local tarball="$1"
    local srcdir="$2"
    local out_vendor_tgz="$3"
    local lockfile="${4:-}"
    if [[ -s "${out_vendor_tgz}" ]]; then
        echo "[SKIP] $(basename "${out_vendor_tgz}") already exists"
        return 0
    fi
    echo "Vendoring offline crates for ${srcdir}..."
    local vtmp="${WORK_TMP}/v_${srcdir}"
    mkdir -p "${vtmp}"
    tar -xf "${tarball}" -C "${vtmp}"
    if [[ -n "${lockfile}" ]]; then
        cp -f "${lockfile}" "${vtmp}/${srcdir}/Cargo.lock"
    fi
    (
        cd "${vtmp}/${srcdir}"
        mkdir -p .cargo
        "${CARGO_HOST_BIN}" vendor --locked vendor > .cargo/config.toml
        printf '\n[net]\noffline = true\n' >> .cargo/config.toml
        tar -czf "${out_vendor_tgz}.tmp" .cargo vendor
        mv -f "${out_vendor_tgz}.tmp" "${out_vendor_tgz}"
    )
    rm -rf "${vtmp}"
}

vendor_crate "${SRC_DIR}/${CBINDGEN_TARBALL}" "cbindgen-${CBINDGEN_VERSION}" "${SRC_DIR}/cbindgen-${CBINDGEN_VERSION}-vendor.tar.gz"
vendor_crate "${SRC_DIR}/${CARGO_C_TARBALL}" "cargo-c-${CARGO_C_VERSION}" "${SRC_DIR}/cargo-c-${CARGO_C_VERSION}-vendor.tar.gz" "${SRC_DIR}/cargo-c-${CARGO_C_VERSION}-Cargo.lock"
vendor_crate "${SRC_DIR}/${LIBRSVG_TARBALL}" "librsvg-${LIBRSVG_VERSION}" "${SRC_DIR}/librsvg-${LIBRSVG_VERSION}-vendor.tar.gz"

src_mb="$(du -sm "${SRC_DIR}" | awk '{print $1}')"
img_mb=$((src_mb + 256))
echo "=== Packing ${OUT_IMG} (${img_mb}M) ==="
rm -f "${OUT_IMG}.tmp"
truncate -s "${img_mb}M" "${OUT_IMG}.tmp"
mke2fs -t ext4 -d "${SRC_DIR}" -L APPS-B2-SRC -q -F "${OUT_IMG}.tmp"
mv -f "${OUT_IMG}.tmp" "${OUT_IMG}"
ls -lh "${OUT_IMG}"
echo "[PASS] Packed ${OUT_IMG}"
