#!/usr/bin/env bash
# Install Inator AI Assistant into rootfs (/opt/inator-assistant + /usr/bin/inator-ai + desktop entry).
set -euo pipefail

ROOTFS="${1:-/}"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

install -d -m 0755 "${ROOTFS%/}/opt/inator-assistant/assistant/policy"
install -d -m 0755 "${ROOTFS%/}/usr/bin"
install -d -m 0755 "${ROOTFS%/}/usr/share/applications"

cp -r "${SRC_DIR}"/*.py "${ROOTFS%/}/opt/inator-assistant/assistant/"
cp -r "${SRC_DIR}/policy/"*.toml "${ROOTFS%/}/opt/inator-assistant/assistant/policy/"
chmod 0644 "${ROOTFS%/}/opt/inator-assistant/assistant/"*.py
chmod 0644 "${ROOTFS%/}/opt/inator-assistant/assistant/policy/"*.toml

cat > "${ROOTFS%/}/usr/bin/inator-ai" <<'EOF'
#!/usr/bin/env bash
exec env PYTHONPATH="/opt/inator-assistant${PYTHONPATH:+:${PYTHONPATH}}" python3 -m assistant.cli "$@"
EOF
chmod 0755 "${ROOTFS%/}/usr/bin/inator-ai"

install -m 0644 "${SRC_DIR}/inator-ai.desktop" "${ROOTFS%/}/usr/share/applications/inator-ai.desktop"
echo "[PASS] Installed inator-ai into ${ROOTFS}"
