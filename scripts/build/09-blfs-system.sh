#!/usr/bin/env bash
set -euo pipefail

# M5: Install BLFS 13.1 console, TLS/PKI, cURL, OpenSSH, Sudo, and Git packages
# and configure the non-root wheel user inside the LFS chroot.
# Runs as root inside the builder VM.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export LFS="${LFS:-/mnt/lfs}"
export RUN_TESTS="${RUN_TESTS:-standard}"
export FORCE_REBUILD="${FORCE_REBUILD:-0}"
SOURCES_DEV="${SOURCES_DEV:-/dev/vdc}"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: 09-blfs-system.sh must run as root." >&2
    exit 1
fi

# shellcheck disable=SC1091
source "${REPO_ROOT}/config/blfs-versions.env"

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot

mkdir -pv /mnt/sources
if ! mountpoint -q /mnt/sources; then
    mount -o ro "${SOURCES_DEV}" /mnt/sources
fi

mkdir -pv "${LFS}/mnt/repo"
if ! mountpoint -q "${LFS}/mnt/repo"; then
    mount --bind "${REPO_ROOT}" "${LFS}/mnt/repo"
    mount -o remount,ro,bind "${LFS}/mnt/repo"
fi

cleanup() {
    if mountpoint -q "${LFS}/mnt/repo"; then
        umount "${LFS}/mnt/repo" || true
    fi
}
trap cleanup EXIT

echo "=== Syncing and verifying M5 BLFS sources into ${LFS}/sources ==="
mkdir -pv "${LFS}/sources"
chmod a+wt "${LFS}/sources"
for entry in "${BLFS_SOURCES_LIST[@]}"; do
    IFS='|' read -r expected_md5 filename _ <<< "${entry}"
    src="/mnt/sources/${filename}"
    dst="${LFS}/sources/${filename}"
    [[ -f "${src}" ]] || { echo "ERROR: Missing ${src} on ${SOURCES_DEV}. Run 08-fetch-blfs-sources.sh first." >&2; exit 1; }
    if [[ ! -f "${dst}" ]] || [[ "$(md5sum "${dst}" | awk '{print $1}')" != "${expected_md5}" ]]; then
        cp -av "${src}" "${dst}"
    fi
    actual_md5="$(md5sum "${dst}" | awk '{print $1}')"
    if [[ "${actual_md5}" != "${expected_md5}" ]]; then
        echo "ERROR: MD5 mismatch on ${dst} (${actual_md5} != ${expected_md5})" >&2
        exit 1
    fi
done
echo "[OK] Verified ${#BLFS_SOURCES_LIST[@]} BLFS sources in ${LFS}/sources"

echo "=== Building M5 BLFS packages inside chroot (RUN_TESTS=${RUN_TESTS}) ==="
chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    MAKEFLAGS="-j$(nproc)" \
    TESTSUITEFLAGS="-j$(nproc)" \
    NINJAJOBS="$(nproc)" \
    REPO_ROOT=/mnt/repo \
    RUN_TESTS="${RUN_TESTS}" \
    FORCE_REBUILD="${FORCE_REBUILD}" \
    STAMP_DIR=/var/lib/lfs-build/blfs-stamps \
    BLFS_USER="${BLFS_USER}" \
    /bin/bash --login -euo pipefail -s << 'CHROOT_M5'

shopt -s nullglob
recipes=(/mnt/repo/config/recipes/blfs/*.recipe)
if [[ "${#recipes[@]}" -ne 11 ]]; then
    echo "ERROR: Expected 11 M5 BLFS recipes, found ${#recipes[@]}" >&2
    exit 1
fi

for recipe in "${recipes[@]}"; do
    bash /mnt/repo/scripts/build/run-recipe.sh "${recipe}"
done

echo "=== Configuring non-root user (${BLFS_USER}), wheel sudo, and services ==="
getent group wheel >/dev/null || groupadd wheel
if ! id "${BLFS_USER}" >/dev/null 2>&1; then
    useradd -m -G wheel -s /bin/bash -c "LFS Distro User" "${BLFS_USER}"
fi
usermod -aG wheel "${BLFS_USER}"
echo "${BLFS_USER}:lfs" | chpasswd

install -d -m 700 -o "${BLFS_USER}" -g "${BLFS_USER}" "/home/${BLFS_USER}/.ssh"
visudo -c
sshd -t

# Clean any .la archives added by BLFS libs
find /usr/lib /usr/libexec -name '*.la' -delete

# Verify static enablement of required units
for unit in systemd-networkd.service systemd-resolved.service sshd.service serial-getty@ttyS0.service update-pki.timer; do
    systemctl is-enabled "${unit}"
done

sudo -l -U "${BLFS_USER}" | grep -q "(ALL) ALL"
curl --version | head -n1
git --version
nano --version | head -n1
which which
ls -l /etc/ssl/certs/ | head -n5
CHROOT_M5

echo "[PASS] 09-blfs-system.sh (M5 packages, user, sudo, and SSH) complete."
