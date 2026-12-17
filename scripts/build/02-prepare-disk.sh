#!/usr/bin/env bash
set -euo pipefail

# Runs inside the builder VM as root.
# Prepares host tools, partitions and formats the target LFS disk (/dev/vdb),
# populates /mnt/lfs/sources from the read-only sources disk (/dev/vdc),
# creates the Chapter 4 layout, and configures the 'lfs' build user.

TARGET_DEV="${TARGET_DEV:-/dev/vdb}"
SOURCES_DEV="${SOURCES_DEV:-/dev/vdc}"
LFS="${LFS:-/mnt/lfs}"
REPO_MOUNT="${REPO_MOUNT:-/mnt/repo}"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: Must run as root inside the builder VM." >&2
    exit 1
fi

if [[ ! -b "${TARGET_DEV}" ]]; then
    echo "ERROR: Target block device ${TARGET_DEV} not found." >&2
    exit 1
fi

if [[ ! -b "${SOURCES_DEV}" ]]; then
    echo "ERROR: Sources block device ${SOURCES_DEV} not found." >&2
    exit 1
fi

if findmnt -n "${TARGET_DEV}" >/dev/null 2>&1 || lsblk -no MOUNTPOINT "${TARGET_DEV}" | grep -q '^/$'; then
    echo "ERROR: Refusing to partition ${TARGET_DEV} because it contains active root mount." >&2
    exit 1
fi

echo "=== Installing / verifying LFS host build prerequisites in builder VM ==="
export DEBIAN_FRONTEND=noninteractive
missing_pkgs=()
for pkg in build-essential bison gawk texinfo m4 python3 parted dosfstools e2fsprogs xz-utils bzip2 file patch tar coreutils diffutils findutils grep gzip make perl sed; do
    if ! dpkg -s "${pkg}" >/dev/null 2>&1; then
        missing_pkgs+=("${pkg}")
    fi
done

if [[ "${#missing_pkgs[@]}" -gt 0 ]]; then
    apt-get update
    apt-get install -y --no-install-recommends "${missing_pkgs[@]}"
fi

# LFS Chapter 2.2 requires /bin/sh -> bash and awk -> gawk
ln -sf bash /bin/sh
if ! awk --version 2>&1 | grep -qi GNU; then
    update-alternatives --set awk /usr/bin/gawk || ln -sf /usr/bin/gawk /usr/bin/awk
fi

[ ! -e /etc/bash.bashrc ] || mv -v /etc/bash.bashrc /etc/bash.bashrc.NOUSE

echo "=== Running LFS 13.1 host version check ==="
LC_ALL=C PATH=/usr/bin:/bin bash -c '
set -e
ver_check() {
    local name="$1" bin="$2" min="$3"
    local v
    v=$($bin --version 2>&1 | grep -E -o "[0-9]+\.[0-9\.]+[a-z]*" | head -n1)
    printf "%s\n" "$min" "$v" | sort --version-sort --check
    printf "  OK: %-12s %s >= %s\n" "$name" "$v" "$min"
}
ver_check Coreutils sort 8.1
ver_check Bash bash 3.2
ver_check Binutils ld 2.13.1
ver_check Bison bison 2.7
ver_check Diffutils diff 2.8.1
ver_check Findutils find 4.2.31
ver_check Gawk gawk 4.0.1
ver_check GCC gcc 5.4
ver_check "GCC (C++)" g++ 5.4
ver_check Grep grep 2.5.1a
ver_check Gzip gzip 1.3.12
ver_check M4 m4 1.4.10
ver_check Make make 4.0
ver_check Patch patch 2.5.4
ver_check Perl perl 5.8.8
ver_check Python python3 3.4
ver_check Sed sed 4.1.5
ver_check Tar tar 1.22
ver_check Texinfo texi2any 5.0
ver_check Xz xz 5.0.0
awk --version | grep -qi GNU
yacc --version | grep -qi Bison
readlink -f /bin/sh | grep -q bash
'

echo "=== Partitioning and formatting ${TARGET_DEV} ==="
swapoff "${TARGET_DEV}2" 2>/dev/null || true
umount -R "${LFS}" 2>/dev/null || true

wipefs -a "${TARGET_DEV}"
parted -s "${TARGET_DEV}" \
    mklabel gpt \
    mkpart ESP fat32 1MiB 513MiB \
    set 1 esp on \
    mkpart swap linux-swap 513MiB 4609MiB \
    mkpart root ext4 4609MiB 100%

partprobe "${TARGET_DEV}"
udevadm settle --timeout=10

for part in "${TARGET_DEV}1" "${TARGET_DEV}2" "${TARGET_DEV}3"; do
    [[ -b "${part}" ]] || { echo "ERROR: Missing partition ${part}" >&2; exit 1; }
done

mkfs.vfat -F 32 -n LFS-EFI "${TARGET_DEV}1"
mkswap -L LFS-SWAP "${TARGET_DEV}2"
mkfs.ext4 -F -L LFS-ROOT "${TARGET_DEV}3"

swapon "${TARGET_DEV}2" || true
mkdir -pv "${LFS}"
mount "${TARGET_DEV}3" "${LFS}"
mkdir -pv "${LFS}/boot/efi"
mount "${TARGET_DEV}1" "${LFS}/boot/efi"

echo "=== Copying and verifying LFS sources ==="
mkdir -pv "${LFS}/sources"

if [[ -b "${SOURCES_DEV}" ]]; then
    # Verify sources.img filesystem integrity before mounting
    fsck.ext4 -n "${SOURCES_DEV}" >/dev/null 2>&1 || { echo "ERROR: sources.img filesystem check failed" >&2; exit 1; }
    
    # Verify sources.img has expected label
    sources_label=$(blkid -o value -s LABEL "${SOURCES_DEV}" 2>/dev/null || true)
    [[ "${sources_label}" == "LFS-SOURCES" ]] || { echo "ERROR: sources.img has unexpected label: ${sources_label} (expected LFS-SOURCES)" >&2; exit 1; }

    mkdir -pv /mnt/sources
    mountpoint -q /mnt/sources || mount -o ro "${SOURCES_DEV}" /mnt/sources
    cp -a /mnt/sources/. "${LFS}/sources/"
    chmod -v a+wt "${LFS}/sources"
    (cd "${LFS}/sources" && md5sum -c md5sums >/dev/null)
    echo "[OK] Verified all sources in ${LFS}/sources against md5sums"
else
    echo "ERROR: Sources block device ${SOURCES_DEV} not found." >&2
    exit 1
fi

echo "=== Creating Chapter 4.2 directory layout ==="
mkdir -pv "${LFS}"/{etc,var} "${LFS}"/usr/{bin,lib,sbin}
for i in bin lib sbin; do
    ln -svfn "usr/${i}" "${LFS}/${i}"
done
mkdir -pv "${LFS}/lib64"
mkdir -pv "${LFS}/tools"

echo "=== Configuring lfs user and environment (Chapters 4.3-4.4) ==="
getent group lfs >/dev/null || groupadd lfs
if ! id lfs >/dev/null 2>&1; then
    useradd -s /bin/bash -g lfs -m -k /dev/null lfs
fi

chown -v lfs "${LFS}"/{usr{,/*},var,etc,tools,lib64}

cat > /home/lfs/.bash_profile << 'EOF'
exec env -i HOME=$HOME TERM=$TERM PS1='\u:\w\$ ' /bin/bash
EOF

cat > /home/lfs/.bashrc << EOF
set +h
umask 022
LFS=${LFS}
LC_ALL=POSIX
LFS_TGT=\$(uname -m)-lfs-linux-gnu
PATH=/usr/bin
if [ ! -L /bin ]; then PATH=/bin:\$PATH; fi
PATH=\$LFS/tools/bin:\$PATH
CONFIG_SITE=\$LFS/usr/share/config.site
MAKEFLAGS=-j\$(nproc)
export LFS LC_ALL LFS_TGT PATH CONFIG_SITE MAKEFLAGS
EOF

chown lfs:lfs /home/lfs/.bash_profile /home/lfs/.bashrc
echo "[PASS] 02-prepare-disk.sh complete."
