#!/usr/bin/env bash
# Build and install the native C++20 Inator AI Assistant (+ Qt6 GUI if Qt6 is present) into rootfs.
set -euo pipefail

ROOTFS="${1:-/}"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

make -C "${SRC_DIR}" all

install -d -m 0755 "${ROOTFS%/}/usr/bin"
install -d -m 0755 "${ROOTFS%/}/etc/inator-assistant/policy"
install -d -m 0755 "${ROOTFS%/}/usr/share/applications"
install -d -m 0755 "${ROOTFS%/}/usr/lib/systemd/user"

install -m 0755 "${SRC_DIR}/build/inator-ai" "${ROOTFS%/}/usr/bin/inator-ai"
install -m 0644 "${SRC_DIR}/policy/"*.toml "${ROOTFS%/}/etc/inator-assistant/policy/"
install -m 0644 "${SRC_DIR}/inator-ai.desktop" "${ROOTFS%/}/usr/share/applications/inator-ai.desktop"
install -m 0644 "${SRC_DIR}/inator-aid.service" "${ROOTFS%/}/usr/lib/systemd/user/inator-aid.service"

if command -v cmake >/dev/null 2>&1 && { [ -d /opt/qt6/lib/cmake/Qt6 ] || [ -d /usr/lib/cmake/Qt6 ]; }; then
  cmake -S "${SRC_DIR}/gui_qt" -B "${SRC_DIR}/build/gui_qt" -DCMAKE_PREFIX_PATH="/opt/qt6"
  cmake --build "${SRC_DIR}/build/gui_qt" -j"$(nproc)"
  install -m 0755 "${SRC_DIR}/build/gui_qt/inator-ai-gui" "${ROOTFS%/}/usr/bin/inator-ai-gui"
  echo "[PASS] Installed native Qt6 GUI inator-ai-gui into ${ROOTFS}"
fi

echo "[PASS] Installed native C++20 inator-ai into ${ROOTFS}"
