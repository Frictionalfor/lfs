#!/usr/bin/env bash
set -euo pipefail

# LFS 13.1 Chapter 6: Cross Compiling Temporary Tools
# Runs as user 'lfs' inside the builder VM.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
# shellcheck disable=SC1091
set -a
source "${REPO_ROOT}/config/versions.env"
set +a

set +h
umask 022
export LFS="${LFS:-/mnt/lfs}"
export LC_ALL=POSIX
export LFS_TGT="${LFS_TGT:-$(uname -m)-lfs-linux-gnu}"
export PATH="${LFS}/tools/bin:/usr/bin:/bin"
export CONFIG_SITE="${LFS}/usr/share/config.site"
export MAKEFLAGS="${MAKEFLAGS:--j$(nproc)}"

if [[ "$(id -un)" != "lfs" ]]; then
    echo "ERROR: 04-temp-tools.sh must run as user 'lfs'." >&2
    exit 1
fi

cd "${LFS}/sources"
FROM_STEP="${FROM_STEP:-all}"

build_pkg() {
    local tarball="$1"
    local src_dir="$2"
    shift 2
    rm -rf "${LFS}/sources/${src_dir}"
    tar -xf "${LFS}/sources/${tarball}" -C "${LFS}/sources"
    pushd "${LFS}/sources/${src_dir}" >/dev/null
    "$@"
    popd >/dev/null
    rm -rf "${LFS}/sources/${src_dir}"
}

if [[ "${FROM_STEP}" == "all" ]]; then
echo "=== 6.2 M4-${M4_VERSION} ==="
mkdir -pv "${LFS}/usr/share"
cat > "${LFS}/usr/share/config.site" << 'EOF'
ac_cv_func_posix_spawn_file_actions_addchdir=yes
ac_cv_func_posix_spawn_file_actions_addfchdir=yes
EOF
build_pkg "${M4_TARBALL}" "m4-${M4_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr \
            --host="$LFS_TGT" \
            --build="$(build-aux/config.guess)"
make
make DESTDIR="$LFS" install
'

echo "=== 6.3 Ncurses-${NCURSES_VERSION} ==="
build_pkg "${NCURSES_TARBALL}" "ncurses-${NCURSES_VERSION}" bash -euo pipefail -c '
mkdir build
pushd build
  ../configure --prefix="$LFS/tools" AWK=gawk
  make -C include
  make -C progs tic
  install progs/tic "$LFS/tools/bin"
popd
./configure --prefix=/usr \
            --host="$LFS_TGT" \
            --build="$(./config.guess)" \
            --mandir=/usr/share/man \
            --with-manpage-format=normal \
            --with-shared \
            --without-normal \
            --with-cxx-shared \
            --without-debug \
            --without-ada \
            --disable-stripping \
            AWK=gawk
make
make DESTDIR="$LFS" install
ln -sfv libncursesw.so "$LFS/usr/lib/libncurses.so"
sed -e "s/^#if.*XOPEN.*$/#if 1/" -i "$LFS/usr/include/curses.h"
'

echo "=== 6.4 Bash-${GNU_BASH_VERSION} ==="
build_pkg "${GNU_BASH_TARBALL}" "bash-${GNU_BASH_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr \
            --build="$(sh support/config.guess)" \
            --host="$LFS_TGT" \
            --without-bash-malloc \
            --docdir="/usr/share/doc/bash-${GNU_BASH_VERSION}"
make
make DESTDIR="$LFS" install
ln -sfv bash "$LFS/bin/sh"
'

echo "=== 6.5 Coreutils-${COREUTILS_VERSION} ==="
build_pkg "${COREUTILS_TARBALL}" "coreutils-${COREUTILS_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr \
            --host="$LFS_TGT" \
            --build="$(build-aux/config.guess)" \
            --enable-install-program=hostname
make
make DESTDIR="$LFS" install
mv -v "$LFS/usr/bin/chroot" "$LFS/usr/sbin"
mkdir -pv "$LFS/usr/share/man/man8"
mv -v "$LFS/usr/share/man/man1/chroot.1" "$LFS/usr/share/man/man8/chroot.8"
sed -i "s/\"1\"/\"8\"/" "$LFS/usr/share/man/man8/chroot.8"
'

echo "=== 6.6 Diffutils-${DIFFUTILS_VERSION} ==="
build_pkg "${DIFFUTILS_TARBALL}" "diffutils-${DIFFUTILS_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr \
            --host="$LFS_TGT" \
            gl_cv_func_strcasecmp_works=yes \
            --build="$(./build-aux/config.guess)"
make
make DESTDIR="$LFS" install
'

echo "=== 6.7 File-${FILE_VERSION} ==="
build_pkg "${FILE_TARBALL}" "file-${FILE_VERSION}" bash -euo pipefail -c '
mkdir build
pushd build
  ../configure --disable-bzlib \
               --disable-libseccomp \
               --disable-xzlib \
               --disable-zlib
  make
popd
./configure --prefix=/usr --host="$LFS_TGT" --build="$(./config.guess)"
make FILE_COMPILE="$(pwd)/build/src/file"
make DESTDIR="$LFS" install
rm -v "$LFS/usr/lib/libmagic.la"
'

echo "=== 6.8 Findutils-${FINDUTILS_VERSION} ==="
build_pkg "${FINDUTILS_TARBALL}" "findutils-${FINDUTILS_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr \
            --localstatedir=/var/lib/locate \
            --host="$LFS_TGT" \
            --build="$(build-aux/config.guess)"
make
make DESTDIR="$LFS" install
'

echo "=== 6.9 Gawk-${GAWK_VERSION} ==="
build_pkg "${GAWK_TARBALL}" "gawk-${GAWK_VERSION}" bash -euo pipefail -c '
sed -i "s/extras//" Makefile.in
./configure --prefix=/usr \
            --host="$LFS_TGT" \
            --build="$(build-aux/config.guess)"
make
make DESTDIR="$LFS" install
'

echo "=== 6.10 Grep-${GREP_VERSION} ==="
build_pkg "${GREP_TARBALL}" "grep-${GREP_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr \
            --host="$LFS_TGT" \
            --build="$(./build-aux/config.guess)"
make
make DESTDIR="$LFS" install
'

echo "=== 6.11 Gzip-${GZIP_VERSION} ==="
build_pkg "${GZIP_TARBALL}" "gzip-${GZIP_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr --host="$LFS_TGT"
make
make DESTDIR="$LFS" install
'

echo "=== 6.12 Make-${MAKE_VERSION} ==="
build_pkg "${MAKE_TARBALL}" "make-${MAKE_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr \
            --host="$LFS_TGT" \
            --build="$(build-aux/config.guess)"
make
make DESTDIR="$LFS" install
'

echo "=== 6.13 Patch-${PATCH_VERSION} ==="
build_pkg "${PATCH_TARBALL}" "patch-${PATCH_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr \
            --host="$LFS_TGT" \
            --build="$(build-aux/config.guess)"
make
make DESTDIR="$LFS" install
'

echo "=== 6.14 Sed-${SED_VERSION} ==="
build_pkg "${SED_TARBALL}" "sed-${SED_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr \
            --host="$LFS_TGT" \
            --build="$(./build-aux/config.guess)"
make
make DESTDIR="$LFS" install
'

echo "=== 6.15 Tar-${TAR_VERSION} ==="
build_pkg "${TAR_TARBALL}" "tar-${TAR_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr \
            --host="$LFS_TGT" \
            --build="$(build-aux/config.guess)"
make
make DESTDIR="$LFS" install
'

echo "=== 6.16 Xz-${XZ_VERSION} ==="
build_pkg "${XZ_TARBALL}" "xz-${XZ_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr \
            --host="$LFS_TGT" \
            --build="$(build-aux/config.guess)" \
            --disable-static \
            --docdir="/usr/share/doc/xz-${XZ_VERSION}"
make
make DESTDIR="$LFS" install
rm -v "$LFS/usr/lib/liblzma.la"
'

echo "=== 6.17 Binutils-${BINUTILS_VERSION} - Pass 2 ==="
build_pkg "${BINUTILS_TARBALL}" "binutils-${BINUTILS_VERSION}" bash -euo pipefail -c '
sed "6031s/\$add_dir//" -i ltmain.sh
mkdir -v build
cd build
../configure \
    --prefix=/usr \
    --build="$(../config.guess)" \
    --host="$LFS_TGT" \
    --disable-nls \
    --enable-shared \
    --enable-gprofng=no \
    --disable-werror \
    --enable-64-bit-bfd \
    --enable-new-dtags \
    --enable-default-hash-style=gnu
make
make DESTDIR="$LFS" install
rm -v "$LFS"/usr/lib/lib{bfd,ctf,ctf-nobfd,opcodes,sframe}.{a,la}
'
fi

echo "=== 6.18 GCC-${GCC_VERSION} - Pass 2 ==="
build_pkg "${GCC_TARBALL}" "gcc-${GCC_VERSION}" bash -euo pipefail -c '
tar -xf "../${MPFR_TARBALL}"
mv -v "mpfr-${MPFR_VERSION}" mpfr
tar -xf "../${GMP_TARBALL}"
mv -v "gmp-${GMP_VERSION}" gmp
tar -xf "../${MPC_TARBALL}"
mv -v "mpc-${MPC_VERSION}" mpc

sed -e "/m64=/s/lib64/lib/" -i.orig gcc/config/i386/t-linux64

mkdir -v build
cd build
../configure \
    --build="$(../config.guess)" \
    --host="$LFS_TGT" \
    --target="$LFS_TGT" \
    --prefix=/usr \
    --with-build-sysroot="$LFS" \
    --enable-default-pie \
    --enable-default-ssp \
    --disable-fixincludes \
    --disable-nls \
    --disable-multilib \
    --disable-libatomic \
    --disable-libgomp \
    --disable-libquadmath \
    --disable-libsanitizer \
    --disable-libssp \
    --disable-libvtv \
    --enable-languages=c,c++ \
    CXX_FOR_TARGET="$LFS_TGT-gcc -nostdinc++" \
    LDFLAGS_FOR_TARGET="-L$PWD/$LFS_TGT/libgcc" \
    target_configargs="gcc_cv_target_thread_file=posix"
make
make DESTDIR="$LFS" install
ln -sfv gcc "$LFS/usr/bin/cc"
'

echo "[PASS] 04-temp-tools.sh (Chapter 6) complete."
