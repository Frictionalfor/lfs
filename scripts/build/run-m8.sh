#!/usr/bin/env bash
set -euo pipefail

# M8 orchestrator: installs lfspkg, builds 27 signed packages (v1 & v2) and
# negative/rollback fixtures inside the builder VM, then runs live acceptance tests.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

"${REPO_ROOT}/scripts/vm/exec-builder.sh" \
    "bash /mnt/repo/scripts/build/13-package-ecosystem.sh"

exec "${REPO_ROOT}/tests/acceptance-m8.sh"
