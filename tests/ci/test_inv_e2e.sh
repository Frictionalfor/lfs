#!/usr/bin/env bash
# End-to-end CLI smoke test for Inator's inv package manager (and lfspkg symlink).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INV="${REPO_ROOT}/pkg/bin/inv"
LFSPKG="${REPO_ROOT}/pkg/bin/lfspkg"

if [ ! -x "${INV}" ]; then
    echo "FAIL: ${INV} is missing or not executable" >&2
    exit 1
fi
if [ ! -L "${LFSPKG}" ]; then
    echo "FAIL: ${LFSPKG} should be a symlink to inv" >&2
    exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

STAGE="${WORK}/stage"
REPO="${WORK}/repo"
ROOT="${WORK}/root"
mkdir -p "${STAGE}/usr/bin" "${REPO}" "${ROOT}/etc/lfspkg/keys"

cat > "${STAGE}/usr/bin/hello-inator" <<'EOF'
#!/bin/sh
echo "hello from inator"
EOF
chmod 0755 "${STAGE}/usr/bin/hello-inator"

"${LFSPKG}" --help >/dev/null
"${INV}" keygen --priv "${WORK}/priv.pem" --pub "${ROOT}/etc/lfspkg/keys/test.pub"
"${INV}" pack \
    --stage "${STAGE}" \
    --name "hello-inator" \
    --version "1.0.0" \
    --out-dir "${REPO}" \
    --priv-key "${WORK}/priv.pem"

PKG_FILE="$(find "${REPO}" -maxdepth 1 -name '*.lfspkg' | head -n1)"
"${INV}" repo-index "${REPO}" --priv-key "${WORK}/priv.pem"
"${INV}" verify --root "${ROOT}" "${PKG_FILE}"
"${INV}" install --root "${ROOT}" "${PKG_FILE}"

test -x "${ROOT}/usr/bin/hello-inator"
"${INV}" list --root "${ROOT}" | grep -q "hello-inator"
"${INV}" check --root "${ROOT}" "hello-inator"
"${INV}" history --root "${ROOT}" | grep -q "install"
"${INV}" remove --root "${ROOT}" "hello-inator"
test ! -e "${ROOT}/usr/bin/hello-inator"

echo "PASS: inv end-to-end CLI smoke test passed"
