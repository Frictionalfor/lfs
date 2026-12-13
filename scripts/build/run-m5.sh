#!/usr/bin/env bash
set -euo pipefail

# M5 orchestrator: fetches BLFS sources, builds M5 packages & configures user/SSH/services
# inside the builder VM, and runs tests/acceptance-m5.sh.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
RUN_TESTS="${RUN_TESTS:-standard}"
FORCE_REBUILD="${FORCE_REBUILD:-0}"

"${REPO_ROOT}/scripts/build/08-fetch-blfs-sources.sh"

"${REPO_ROOT}/scripts/vm/exec-builder.sh" \
    "RUN_TESTS='${RUN_TESTS}' FORCE_REBUILD='${FORCE_REBUILD}' bash /mnt/repo/scripts/build/09-blfs-system.sh"

exec "${REPO_ROOT}/tests/acceptance-m5.sh"
