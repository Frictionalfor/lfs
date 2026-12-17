#!/usr/bin/env bash
set -euo pipefail

# Uniform recipe runner for LFS 13.1 Chapter 8 (runs inside chroot).
# Usage: run-recipe.sh <path-to-recipe>

if [[ $# -ne 1 ]]; then
    echo "Usage: $(basename "$0") <recipe-file>" >&2
    exit 1
fi

RECIPE_FILE="$1"
[[ -f "${RECIPE_FILE}" ]] || { echo "ERROR: Recipe not found: ${RECIPE_FILE}" >&2; exit 1; }

REPO_ROOT="${REPO_ROOT:-/mnt/repo}"
if [[ ! -f "${REPO_ROOT}/config/versions.env" ]]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
fi

# shellcheck disable=SC1091
set -a
source "${REPO_ROOT}/config/versions.env"
if [[ -f "${REPO_ROOT}/config/blfs-versions.env" ]]; then
    source "${REPO_ROOT}/config/blfs-versions.env"
fi
if [[ -f "${REPO_ROOT}/config/m6-versions.env" ]]; then
    source "${REPO_ROOT}/config/m6-versions.env"
fi
if [[ -f "${REPO_ROOT}/config/m9-versions.env" ]]; then
    source "${REPO_ROOT}/config/m9-versions.env"
fi
if [[ -f "${REPO_ROOT}/config/apps-a-versions.env" ]]; then
    source "${REPO_ROOT}/config/apps-a-versions.env"
fi
if [[ -f "${REPO_ROOT}/config/apps-b1-versions.env" ]]; then
    source "${REPO_ROOT}/config/apps-b1-versions.env"
fi
if [[ -f "${REPO_ROOT}/config/apps-b2-versions.env" ]]; then
    source "${REPO_ROOT}/config/apps-b2-versions.env"
fi
set +a

# Validate critical config variables are defined after sourcing
validate_config_vars() {
    local required_vars=(
        "LFS_VERSION" "LFS_VARIANT" "LFS_TARGET"
        "LINUX_VERSION" "LINUX_TARBALL" "LINUX_MD5" "LINUX_URL"
        "GCC_VERSION" "GCC_TARBALL" "GCC_MD5" "GCC_URL"
        "GLIBC_VERSION" "GLIBC_TARBALL" "GLIBC_MD5" "GLIBC_URL"
        "BINUTILS_VERSION" "BINUTILS_TARBALL" "BINUTILS_MD5" "BINUTILS_URL"
    )
    local missing=0
    for var in "${required_vars[@]}"; do
        if [[ -z "${!var:-}" ]]; then
            echo "ERROR: Required config variable ${var} is not set" >&2
            missing=1
        fi
    done

    # Validate LFS_SOURCES_LIST array exists and is non-empty
    if [[ -z "${LFS_SOURCES_LIST:-}" ]] || [[ ${#LFS_SOURCES_LIST[@]} -eq 0 ]]; then
        echo "ERROR: LFS_SOURCES_LIST array is empty or not defined" >&2
        missing=1
    fi

    if [[ "${missing}" -ne 0 ]]; then
        echo "ERROR: One or more required config variables missing. Check config/*.env files." >&2
        exit 1
    fi
}
validate_config_vars

RUN_TESTS="${RUN_TESTS:-standard}"   # none | critical | standard | all
FORCE_REBUILD="${FORCE_REBUILD:-0}"
STAMP_DIR="${STAMP_DIR:-/var/lib/lfs-build/stamps}"
PKG_OUT_DIR="${PKG_OUT_DIR:-}"
PKG_UPGRADE_OUT_DIR="${PKG_UPGRADE_OUT_DIR:-}"
PKG_RELEASE="${PKG_RELEASE:-1}"
PKG_PRIV_KEY="${PKG_PRIV_KEY:-}"
LOG_DIR="/var/log/lfs-build"
mkdir -p "${STAMP_DIR}" "${LOG_DIR}"

RECIPE_ID="$(basename "${RECIPE_FILE}" .recipe)"
STAMP_FILE="${STAMP_DIR}/${RECIPE_ID}"

if [[ -z "${PKG_OUT_DIR}" && "${FORCE_REBUILD}" -ne 1 && -f "${STAMP_FILE}" ]]; then
    echo "[SKIP] ${RECIPE_ID} already built (stamp present)"
    exit 0
fi

PKG_NAME=""
PKG_VERSION=""
PKG_TARBALL=""
PKG_SRCDIR=""
PKG_TEST_LEVEL="none"
pkg_build() { :; }
pkg_check() { :; }
pkg_install() { :; }

# shellcheck disable=SC1090
source "${RECIPE_FILE}"

for var in PKG_NAME PKG_VERSION PKG_TARBALL PKG_SRCDIR; do
    if [[ -z "${!var}" ]]; then
        echo "ERROR: ${RECIPE_FILE} did not set ${var}" >&2
        exit 1
    fi
done

should_run_tests() {
    case "${RUN_TESTS}" in
        none)     return 1 ;;
        critical) [[ "${PKG_TEST_LEVEL}" == "critical" ]] ;;
        standard) [[ "${PKG_TEST_LEVEL}" == "critical" || "${PKG_TEST_LEVEL}" == "fast" ]] ;;
        all)      [[ "${PKG_TEST_LEVEL}" != "none" ]] ;;
        *)        echo "ERROR: Unknown RUN_TESTS=${RUN_TESTS}" >&2; exit 1 ;;
    esac
}

echo "============================================================"
echo "=== Building ${RECIPE_ID}: ${PKG_NAME}-${PKG_VERSION} ==="
echo "============================================================"

cd /sources
rm -rf "/sources/${PKG_SRCDIR}"
tar -xf "/sources/${PKG_TARBALL}" -C /sources
cd "/sources/${PKG_SRCDIR}"

pkg_build

if should_run_tests; then
    echo "--- Running tests (${PKG_TEST_LEVEL}) for ${PKG_NAME}-${PKG_VERSION} ---"
    set +e
    ( set -euo pipefail; pkg_check ) 2>&1 | tee "${LOG_DIR}/${RECIPE_ID}.test.log"
    test_rc=${PIPESTATUS[0]}
    set -e
    if [[ "${test_rc}" -ne 0 ]]; then
        echo "ERROR: Tests failed for ${RECIPE_ID} (rc=${test_rc}); see ${LOG_DIR}/${RECIPE_ID}.test.log" >&2
        exit "${test_rc}"
    fi
else
    echo "--- Skipping tests (PKG_TEST_LEVEL=${PKG_TEST_LEVEL}, RUN_TESTS=${RUN_TESTS}) ---"
fi

if [[ -n "${PKG_OUT_DIR}" ]]; then
    STAGE_DIR="$(mktemp -d -t lfspkg-stage.XXXXXX)"
    export DESTDIR="${STAGE_DIR}"
    pkg_install
    unset DESTDIR
    rm -f "${STAGE_DIR}/usr/share/info/dir"

    sign_args=()
    if [[ -n "${PKG_PRIV_KEY}" ]]; then
        sign_args+=(--priv-key "${PKG_PRIV_KEY}")
    fi

    lfspkg pack \
        --stage "${STAGE_DIR}" \
        --name "${PKG_NAME}" \
        --version "${PKG_VERSION}" \
        --release "${PKG_RELEASE}" \
        --description "Built from ${RECIPE_ID}.recipe" \
        --out-dir "${PKG_OUT_DIR}" \
        "${sign_args[@]}"

    if [[ -n "${PKG_UPGRADE_OUT_DIR}" ]]; then
        up_rel=$((PKG_RELEASE + 1))
        mkdir -p "${STAGE_DIR}/usr/share/doc/lfspkg-meta"
        printf '%s %s-%s\n' "${PKG_NAME}" "${PKG_VERSION}" "${up_rel}" \
            > "${STAGE_DIR}/usr/share/doc/lfspkg-meta/${PKG_NAME}.release"
        lfspkg pack \
            --stage "${STAGE_DIR}" \
            --name "${PKG_NAME}" \
            --version "${PKG_VERSION}" \
            --release "${up_rel}" \
            --description "Built from ${RECIPE_ID}.recipe (release ${up_rel})" \
            --out-dir "${PKG_UPGRADE_OUT_DIR}" \
            "${sign_args[@]}"
    fi

    rm -rf "${STAGE_DIR}"
    cd /sources
    rm -rf "/sources/${PKG_SRCDIR}"
    echo "[OK] Packaged ${PKG_NAME}-${PKG_VERSION}-${PKG_RELEASE}"
else
    pkg_install

    cd /sources
    rm -rf "/sources/${PKG_SRCDIR}"
    date -u +"%Y-%m-%dT%H:%M:%SZ ${PKG_NAME}=${PKG_VERSION}" > "${STAMP_FILE}"
    echo "[OK] Installed ${PKG_NAME}-${PKG_VERSION}"
fi
