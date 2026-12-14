#!/usr/bin/env bash
# Install Inator AI Assistant into /mnt/lfs inside the builder VM.
set -euo pipefail

REPO_DIR="${REPO_DIR:-/mnt/repo}"
LFS="${LFS:-/mnt/lfs}"

bash "${REPO_DIR}/scripts/build/mount-lfs.sh"
bash "${REPO_DIR}/assistant/install.sh" "${LFS}"

# Ensure default workspace directory exists for lfsuser
install -d -m 0755 -o 1000 -g 1000 "${LFS}/home/lfsuser/assistant-workspace"
echo "[PASS] 24-install-assistant.sh complete."
