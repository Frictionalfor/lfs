#!/usr/bin/env bash
set -euo pipefail

# Runs the full M2 toolchain stage (LFS 13.1 Chapters 4-7) from scratch inside the builder VM
# and executes tests/acceptance-m2.sh.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

"${REPO_ROOT}/scripts/host/check.sh"
"${REPO_ROOT}/scripts/vm/create.sh"
"${REPO_ROOT}/scripts/vm/setup-builder.sh"
"${REPO_ROOT}/scripts/build/01-fetch-sources.sh"

exec "${REPO_ROOT}/scripts/vm/exec-builder.sh" \
    "bash /mnt/repo/scripts/build/02-prepare-disk.sh && \
     su lfs -c 'env -i HOME=/home/lfs TERM=xterm-256color FROM_STEP=all bash /mnt/repo/scripts/build/03-cross-toolchain.sh' && \
     su lfs -c 'env -i HOME=/home/lfs TERM=xterm-256color FROM_STEP=all bash /mnt/repo/scripts/build/04-temp-tools.sh' && \
     bash /mnt/repo/scripts/build/05-chroot-tools.sh && \
     bash /mnt/repo/tests/acceptance-m2.sh"
