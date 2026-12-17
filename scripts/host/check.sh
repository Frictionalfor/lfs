#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_FILE="${SCRIPT_DIR}/packages.txt"

if [[ ! -f "${PKG_FILE}" ]]; then
    echo "ERROR: package list not found at ${PKG_FILE}" >&2
    exit 1
fi

if ! command -v pacman >/dev/null 2>&1; then
    echo "ERROR: pacman not found; this check targets Arch Linux hosts (see docs/DEV-ENVIRONMENT.md)." >&2
    exit 1
fi

missing_required=0
missing_optional=0

echo "Checking host packages from ${PKG_FILE}..."
while IFS= read -r raw_line || [[ -n "${raw_line}" ]]; do
    line="${raw_line%%#*}"
    line="$(echo "${line}" | xargs)"
    [[ -z "${line}" ]] && continue

    pkg="${line%% *}"
    flag="${line#"$pkg"}"
    flag="$(echo "${flag}" | xargs)"

    if resolved="$(pacman -Q "${pkg}" 2>/dev/null)"; then
        echo "  [OK] ${pkg} (${resolved})"
    elif [[ "${flag}" == "optional" ]]; then
        echo "  [WARN] ${pkg} (optional) is not installed"
        missing_optional=$((missing_optional + 1))
    else
        echo "  [MISSING] ${pkg}" >&2
        missing_required=$((missing_required + 1))
    fi
done < "${PKG_FILE}"

echo "Checking virtualization prerequisites..."
for bin in qemu-system-x86_64 qemu-img g++; do
    if command -v "${bin}" >/dev/null 2>&1; then
        echo "  [OK] ${bin}: $(command -v "${bin}")"
    else
        echo "  [MISSING] ${bin}" >&2
        missing_required=$((missing_required + 1))
    fi
done

if [[ -r /usr/include/openssl/evp.h ]]; then
    echo "  [OK] OpenSSL headers (/usr/include/openssl/evp.h)"
else
    echo "  [MISSING] OpenSSL development headers (/usr/include/openssl/evp.h)" >&2
    missing_required=$((missing_required + 1))
fi

# Verify pkg-config can find openssl (needed for assistant C++20 build)
if pkg-config --exists openssl 2>/dev/null; then
    echo "  [OK] pkg-config finds openssl: $(pkg-config --modversion openssl)"
else
    echo "  [MISSING] pkg-config cannot find openssl (needed for assistant build)" >&2
    missing_required=$((missing_required + 1))
fi

if [[ -r /dev/kvm && -w /dev/kvm ]]; then
    echo "  [OK] /dev/kvm is readable and writable"
else
    echo "  [MISSING] /dev/kvm is not accessible (check KVM module and kvm group)" >&2
    missing_required=$((missing_required + 1))
fi

ovmf_found=0
for dir in /usr/share/edk2/x64 /usr/share/ovmf/x64; do
    if [[ -r "${dir}/OVMF_CODE.4m.fd" && -r "${dir}/OVMF_VARS.4m.fd" ]]; then
        echo "  [OK] OVMF firmware found in ${dir}"
        ovmf_found=1
        break
    fi
done

if [[ "${ovmf_found}" -eq 0 ]]; then
    echo "  [MISSING] OVMF_CODE.4m.fd / OVMF_VARS.4m.fd not found under /usr/share/edk2/x64 or /usr/share/ovmf/x64" >&2
    missing_required=$((missing_required + 1))
fi

if [[ "${missing_required}" -gt 0 ]]; then
    echo "FAILED: ${missing_required} required item(s) missing. Install packages manually (not done by this script)." >&2
    exit 1
fi

echo "PASS: all required host packages and virtualization checks succeeded (${missing_optional} optional missing)."
