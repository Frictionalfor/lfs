#!/usr/bin/env bash
# Install native C++20 Inator AI Assistant (+ Qt6 GUI) and Veda/KDE Plasma 6 ricing into /mnt/lfs.
set -euo pipefail

REPO_DIR="${REPO_DIR:-/mnt/repo}"
LFS="${LFS:-/mnt/lfs}"

bash "${REPO_DIR}/scripts/build/mount-lfs.sh" --chroot
mkdir -p "${LFS}/mnt/repo"
mountpoint -q "${LFS}/mnt/repo" || mount --bind "${REPO_DIR}" "${LFS}/mnt/repo"

chroot "${LFS}" /usr/bin/env -i PATH=/opt/qt6/bin:/usr/bin:/usr/sbin /bin/bash -euo pipefail << 'CHROOT_EOF'
bash /mnt/repo/assistant/install.sh /
install -d -m 0755 -o 1000 -g 1000 /home/lfsuser/assistant-workspace /home/lfsuser/.config

# Crazy KDE Plasma 6 ricing + Veda-style Super+A (Meta+A) Agentic Mode shortcut
cat > /home/lfsuser/.config/kwinrc << 'EOF'
[Desktops]
Number=4
Rows=1

[Plugins]
blurEnabled=true
kwin4_effect_translucencyEnabled=true
kwin4_effect_glideEnabled=true
wobblywindowsEnabled=true

[Effect-blur]
BlurStrength=12
NoiseStrength=4

[org.kde.kdecoration2]
library=org.kde.kwin.aurorae
theme=__aurorae__svg__Sweet-Dark-transparent-Custom
EOF

cat > /home/lfsuser/.config/kglobalshortcutsrc << 'EOF'
[inator-ai.desktop]
_k_friendly_name=Inator AI Assistant
_launch=Meta+A,none,Inator AI Assistant (Agentic Mode)
EOF

chown -R 1000:1000 /home/lfsuser/.config /home/lfsuser/assistant-workspace
CHROOT_EOF

echo "[PASS] 24-install-assistant.sh complete."
