#!/usr/bin/env bash
set -euo pipefail

# M6 orchestrator: fetches M6 sources, builds Wayland/Mesa/libinput/seatd/Labwc/foot/fuzzel
# inside the builder VM, configures auto-login desktop session, and runs tests/acceptance-m6.sh.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
RUN_TESTS="${RUN_TESTS:-standard}"
FORCE_REBUILD="${FORCE_REBUILD:-0}"

"${REPO_ROOT}/scripts/build/10-fetch-m6-sources.sh"

"${REPO_ROOT}/scripts/vm/exec-builder.sh" \
    "RUN_TESTS='${RUN_TESTS}' FORCE_REBUILD='${FORCE_REBUILD}' bash /mnt/repo/scripts/build/11-graphical-env.sh"

exec "${REPO_ROOT}/tests/acceptance-m6.sh"
