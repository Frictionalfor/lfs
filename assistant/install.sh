#!/usr/bin/env bash
# Build and install the native C++20 Inator AI Assistant into rootfs.
set -euo pipefail

ROOTFS="${1:-/}"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

make -C "${SRC_DIR}" all

install -d -m 0755 "${ROOTFS%/}/usr/bin"
install -d -m 0755 "${ROOTFS%/}/etc/inator-assistant/policy"
install -d -m 0755 "${ROOTFS%/}/usr/share/applications"

install -m 0755 "${SRC_DIR}/build/inator-ai" "${ROOTFS%/}/usr/bin/inator-ai"
install -m 0644 "${SRC_DIR}/policy/"*.toml "${ROOTFS%/}/etc/inator-assistant/policy/"
install -m 0644 "${SRC_DIR}/inator-ai.desktop" "${ROOTFS%/}/usr/share/applications/inator-ai.desktop"

echo "[PASS] Installed native C++20 inator-ai into ${ROOTFS}"
