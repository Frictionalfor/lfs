#!/usr/bin/env bash
set -euo pipefail

# M9 orchestrator: unit-tests installer, fetches M9 sources, builds UEFI bootable
# live ISO, and executes automated QEMU/OVMF ISO boot, blank-disk install, and recovery checks.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

make -C "${REPO_ROOT}/installer" test
bash "${REPO_ROOT}/scripts/build/14-fetch-m9-sources.sh"
bash "${REPO_ROOT}/scripts/build/15-build-iso.sh"
exec "${REPO_ROOT}/tests/acceptance-m9.sh"
