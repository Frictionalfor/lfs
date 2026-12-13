#!/usr/bin/env bash
set -euo pipefail

# M7 orchestrator: builds and tests all M7 custom desktop components inside
# the builder VM and executes live Wayland GUI + removal/fallback tests.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

"${REPO_ROOT}/scripts/vm/exec-builder.sh" \
    "bash /mnt/repo/scripts/build/12-desktop-components.sh"

exec "${REPO_ROOT}/tests/acceptance-m7.sh"
