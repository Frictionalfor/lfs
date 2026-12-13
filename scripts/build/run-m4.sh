#!/usr/bin/env bash
set -euo pipefail

# Builds the Linux kernel and GRUB UEFI bootloader inside the builder VM,
# snapshots the resolved kernel config back if needed, and runs M4 acceptance.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

"${REPO_ROOT}/scripts/vm/exec-builder.sh" \
    "bash /mnt/repo/scripts/build/kernel.sh && \
     bash /mnt/repo/scripts/build/bootloader.sh"

exec "${REPO_ROOT}/tests/acceptance-m4.sh"
