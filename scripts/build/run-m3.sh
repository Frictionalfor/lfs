#!/usr/bin/env bash
set -euo pipefail

# Runs the full M3 base-system build (LFS 13.1 Chapters 8-9) inside the builder VM
# on top of the M2 disk and executes tests/acceptance-m3.sh.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
RUN_TESTS="${RUN_TESTS:-standard}"
FORCE_REBUILD="${FORCE_REBUILD:-0}"

exec "${REPO_ROOT}/scripts/vm/exec-builder.sh" \
    "RUN_TESTS=${RUN_TESTS} FORCE_REBUILD=${FORCE_REBUILD} bash /mnt/repo/scripts/build/06-base-system.sh && \
     bash /mnt/repo/scripts/build/07-system-config.sh && \
     bash /mnt/repo/tests/acceptance-m3.sh"
