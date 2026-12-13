#!/usr/bin/env bash
set -euo pipefail

# M3 acceptance verification:
# 1. Verifies every Chapter 8 recipe package has its version & checksum in config/versions.env.
# 2. Verifies all 80 Chapter 8 stamps, cleanup stamp, and Chapter 9 /etc config files exist.
# 3. Opens an isolated chroot shell and runs `ls`, `gcc --version`, and `ldd /bin/ls`.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [[ ! -d /mnt/lfs/usr && -x "${REPO_ROOT}/scripts/vm/exec-builder.sh" ]]; then
    exec "${REPO_ROOT}/scripts/vm/exec-builder.sh" "bash /mnt/repo/tests/acceptance-m3.sh"
fi

# shellcheck disable=SC1091
set -a
source "${REPO_ROOT}/config/versions.env"
set +a

echo "=== 1. Verifying every Ch8 recipe package is recorded in config/versions.env ==="
recipe_count=0
for recipe in "${REPO_ROOT}"/config/recipes/ch8/*.recipe; do
    recipe_count=$((recipe_count + 1))
    PKG_NAME="" PKG_VERSION="" PKG_TARBALL="" PKG_SRCDIR="" PKG_TEST_LEVEL=""
    # shellcheck disable=SC1090
    source "${recipe}"
    [[ -n "${PKG_NAME}" && -n "${PKG_VERSION}" && -n "${PKG_TARBALL}" ]]
    found=0
    for entry in "${LFS_SOURCES_LIST[@]}"; do
        IFS='|' read -r _md5 fn _url <<< "${entry}"
        if [[ "${fn}" == "${PKG_TARBALL}" ]]; then
            found=1
            break
        fi
    done
    if [[ "${found}" -ne 1 ]]; then
        echo "ERROR: ${PKG_TARBALL} (from ${recipe}) not recorded in LFS_SOURCES_LIST" >&2
        exit 1
    fi
done
[[ "${recipe_count}" -eq 80 ]]
echo "[OK] All ${recipe_count} Chapter 8 recipes record version and MD5 checksum in config/versions.env"

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot

echo "=== 2. Verifying Chapter 8 stamps and Chapter 9 config files ==="
for recipe in "${REPO_ROOT}"/config/recipes/ch8/*.recipe; do
    rid="$(basename "${recipe}" .recipe)"
    [[ -f "/mnt/lfs/var/lib/lfs-build/stamps/${rid}" ]] || {
        echo "ERROR: Missing build stamp for ${rid}" >&2
        exit 1
    }
done
[[ -f "/mnt/lfs/var/lib/lfs-build/stamps/85-cleanup" ]] || {
    echo "ERROR: Missing 85-cleanup stamp" >&2
    exit 1
}

for cfg in /etc/fstab /etc/hostname /etc/hosts /etc/locale.conf /etc/profile /etc/inputrc \
           /etc/shells /etc/vconsole.conf /etc/adjtime /etc/os-release \
           /etc/systemd/network/10-eth-dhcp.network; do
    [[ -f "/mnt/lfs${cfg}" ]] || { echo "ERROR: Missing ${cfg} in /mnt/lfs" >&2; exit 1; }
done
echo "[OK] All 80 base-system stamps and system configuration files present."

echo "=== 3. Testing isolated chroot shell: ls, gcc --version, ldd /bin/ls ==="
chroot /mnt/lfs /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    EXP_GCC="${GCC_VERSION}" \
    /bin/bash --login -euo pipefail -s << 'CHROOT_TEST'
echo "--- ls / ---"
ls /
echo "--- gcc --version ---"
gcc --version | head -n 2
gcc --version | grep -q "${EXP_GCC}"
echo "--- ldd /bin/ls ---"
ldd /bin/ls
ldd /bin/ls | grep -q "libc.so.6"
ldd /bin/ls | grep -q "ld-linux-x86-64.so.2"
echo "--- systemd / grub check ---"
systemctl --version | head -n 2
grub-install --version
test -d /usr/lib/grub/x86_64-efi
CHROOT_TEST

echo "[PASS] M3 acceptance checks passed."
