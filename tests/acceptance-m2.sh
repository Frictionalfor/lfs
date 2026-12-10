#!/usr/bin/env bash
set -euo pipefail

# M2 acceptance check: runs inside the builder VM (or invokes exec-builder.sh from host).
# Verifies:
# 1. Toolchain & temporary tool binaries exist inside /mnt/lfs and /tools was cleaned up.
# 2. A compiled C and C++ test program links and runs inside isolated chroot using only the new toolchain.
# 3. Toolchain versions inside chroot match config/versions.env.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [[ ! -d /mnt/lfs/usr && -x "${REPO_ROOT}/scripts/vm/exec-builder.sh" ]]; then
    exec "${REPO_ROOT}/scripts/vm/exec-builder.sh" "bash /mnt/repo/tests/acceptance-m2.sh"
fi

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/versions.env"

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot

echo "=== M2 Acceptance Check inside isolated chroot ==="
chroot /mnt/lfs /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    EXP_GCC="${GCC_VERSION}" \
    EXP_BINUTILS="${BINUTILS_VERSION}" \
    EXP_GLIBC="${GLIBC_VERSION}" \
    EXP_BASH="${GNU_BASH_VERSION}" \
    EXP_PYTHON="${PYTHON_VERSION}" \
    EXP_BISON="${BISON_VERSION}" \
    EXP_MAKE="${MAKE_VERSION}" \
    /bin/bash --login -euo pipefail -s << 'CHROOT_CHECK'

if [[ -e /tools ]]; then
    echo "ERROR: /tools still exists after Chapter 7.15 cleanup" >&2
    exit 1
fi

echo "--- Checking toolchain versions against config/versions.env ---"
gcc_v="$(gcc -dumpversion)"
ld_v="$(ld --version | head -n1)"
glibc_v="$(/usr/lib/libc.so.6 | head -n1)"
bash_v="$(bash --version | head -n1)"
py_v="$(python3 --version)"
bison_v="$(bison --version | head -n1)"
make_v="$(make --version | head -n1)"

echo "gcc:     ${gcc_v} (expected ${EXP_GCC})"
echo "ld:      ${ld_v} (expected ${EXP_BINUTILS})"
echo "glibc:   ${glibc_v} (expected ${EXP_GLIBC})"
echo "bash:    ${bash_v} (expected ${EXP_BASH})"
echo "python3: ${py_v} (expected ${EXP_PYTHON})"
echo "bison:   ${bison_v} (expected ${EXP_BISON})"
echo "make:    ${make_v} (expected ${EXP_MAKE})"

[[ "${gcc_v}" == "${EXP_GCC}"* ]]
[[ "${ld_v}" == *"${EXP_BINUTILS}"* ]]
[[ "${glibc_v}" == *"${EXP_GLIBC}"* ]]
[[ "${bash_v}" == *"${EXP_BASH}"* ]]
[[ "${py_v}" == *"${EXP_PYTHON}"* ]]
[[ "${bison_v}" == *"${EXP_BISON}"* ]]
[[ "${make_v}" == *"${EXP_MAKE}"* ]]

echo "--- Compiling, linking, and running C and C++ test programs using new toolchain ---"
workdir="$(mktemp -d /tmp/m2-test.XXXXXX)"
trap 'rm -rf "${workdir}"' EXIT

cat > "${workdir}/hello.c" << 'EOF'
#include <stdio.h>
#include <gnu/libc-version.h>
int main(void) {
    printf("M2_C_OK glibc=%s\n", gnu_get_libc_version());
    return 0;
}
EOF

cat > "${workdir}/hello.cpp" << 'EOF'
#include <iostream>
#include <string>
int main() {
    std::string msg = "M2_CXX_OK";
    std::cout << msg << std::endl;
    return 0;
}
EOF

cc -Wall -Werror "${workdir}/hello.c" -o "${workdir}/hello_c"
g++ -Wall -Werror "${workdir}/hello.cpp" -o "${workdir}/hello_cpp"

readelf -l "${workdir}/hello_c" | grep -q "/lib64/ld-linux-x86-64.so.2"
ldd "${workdir}/hello_c"
ldd "${workdir}/hello_cpp"

c_out="$("${workdir}/hello_c")"
cxx_out="$("${workdir}/hello_cpp")"
echo "${c_out}"
echo "${cxx_out}"
[[ "${c_out}" == "M2_C_OK glibc=${EXP_GLIBC}" ]]
[[ "${cxx_out}" == "M2_CXX_OK" ]]
CHROOT_CHECK

echo "[PASS] M2 acceptance checks passed."
