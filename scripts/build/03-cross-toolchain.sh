#!/usr/bin/env bash
set -euo pipefail

# LFS 13.1 Chapter 5: Compiling a Cross-Toolchain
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
    echo "ERROR: 03-cross-toolchain.sh must run as user 'lfs'." >&2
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
echo "=== 5.2 Binutils-${BINUTILS_VERSION} - Pass 1 ==="
build_pkg "${BINUTILS_TARBALL}" "binutils-${BINUTILS_VERSION}" bash -euo pipefail -c '
mkdir -v build
cd build
../configure --prefix="$LFS/tools" \
             --with-sysroot="$LFS" \
             --target="$LFS_TGT" \
             --disable-nls \
             --enable-gprofng=no \
             --disable-werror \
             --enable-new-dtags \
             --enable-default-hash-style=gnu
make
make install
'

echo "=== 5.3 GCC-${GCC_VERSION} - Pass 1 ==="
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
    --target="$LFS_TGT" \
    --prefix="$LFS/tools" \
    --with-glibc-version="$GLIBC_VERSION" \
    --with-sysroot="$LFS" \
    --with-newlib \
    --without-headers \
    --enable-default-pie \
    --enable-default-ssp \
    --disable-fixincludes \
    --disable-nls \
    --disable-shared \
    --disable-multilib \
    --disable-threads \
    --disable-libatomic \
    --disable-libgomp \
    --disable-libquadmath \
    --disable-libssp \
    --disable-libvtv \
    --disable-libstdcxx \
    --enable-languages=c,c++
make
make install

cd ..
cat gcc/limitx.h gcc/glimits.h gcc/limity.h > \
    "$("$LFS_TGT-gcc" -print-file-name=include)/limits.h"
'

echo "=== 5.4 Linux-${LINUX_VERSION} API Headers ==="
build_pkg "${LINUX_TARBALL}" "linux-${LINUX_VERSION}" bash -euo pipefail -c '
make mrproper
make headers
find usr/include -type f ! -name "*.h" -delete
cp -rv usr/include "$LFS/usr"
'

echo "=== 5.5 Glibc-${GLIBC_VERSION} ==="
build_pkg "${GLIBC_TARBALL}" "glibc-${GLIBC_VERSION}" bash -euo pipefail -c '
ln -sfv ../lib/ld-linux-x86-64.so.2 "$LFS/lib64"
ln -sfv ../lib/ld-linux-x86-64.so.2 "$LFS/lib64/ld-lsb-x86-64.so.3"

patch -Np1 -i "../${GLIBC_FHS_1_PATCH_FILE}"
patch -Np1 -i "../${GLIBC_2_44_UPSTREAM_FIXES_1_PATCH_FILE}"

mkdir -v build
cd build
echo "rootsbindir=/usr/sbin" > configparms
../configure \
    --prefix=/usr \
    --host="$LFS_TGT" \
    --build="$(../scripts/config.guess)" \
    --disable-nscd \
    libc_cv_slibdir=/usr/lib \
    --enable-kernel=5.10
make
make DESTDIR="$LFS" install
sed "/RTLDLIST=/s@/usr@@g" -i "$LFS/usr/bin/ldd"

echo "=== 5.5 Glibc toolchain sanity check ==="
echo "int main(){}" | "$LFS_TGT-gcc" -x c - -v -Wl,--verbose &> dummy.log
"$LFS_TGT-readelf" -l a.out | grep ": /lib" | tee interp.log
grep -q "/lib64/ld-linux-x86-64.so.2" interp.log
grep -E -o "$LFS/lib.*/S?crt[1in].*succeeded" dummy.log
grep -B3 "^ $LFS/usr/include" dummy.log
grep "SEARCH.*/usr/lib" dummy.log | sed "s|; |\n|g"
grep "/lib.*/libc.so.6 " dummy.log
grep -q "found ld-linux-x86-64.so.2" dummy.log
rm -v a.out dummy.log interp.log
'
fi

if [[ "${FROM_STEP}" == "glibc-check" ]]; then
    echo "=== 5.5 Glibc toolchain sanity check (standalone) ==="
    rm -rf "${LFS}/sources/glibc-${GLIBC_VERSION}"
    workdir="$(mktemp -d -t glibc-check.XXXXXX)"
    pushd "${workdir}" >/dev/null
    echo "int main(){}" | "${LFS_TGT}-gcc" -x c - -v -Wl,--verbose &> dummy.log
    "${LFS_TGT}-readelf" -l a.out | grep ": /lib" | tee interp.log
    grep -q "/lib64/ld-linux-x86-64.so.2" interp.log
    grep -E -o "${LFS}/lib.*/S?crt[1in].*succeeded" dummy.log
    grep -B3 "^ ${LFS}/usr/include" dummy.log
    grep "SEARCH.*/usr/lib" dummy.log | sed "s|; |\n|g"
    grep "/lib.*/libc.so.6 " dummy.log
    grep -q "found ld-linux-x86-64.so.2" dummy.log
    popd >/dev/null
    rm -rf "${workdir}"
fi

echo "=== 5.6 Libstdc++ from GCC-${GCC_VERSION} ==="
build_pkg "${GCC_TARBALL}" "gcc-${GCC_VERSION}" bash -euo pipefail -c '
mkdir -v build
cd build
../libstdc++-v3/configure \
    --host="$LFS_TGT" \
    --build="$(../config.guess)" \
    CXX="$LFS_TGT-gcc" \
    --prefix=/usr \
    --disable-multilib \
    --disable-nls \
    --disable-libstdcxx-pch \
    --with-gxx-include-dir="/tools/$LFS_TGT/include/c++/${GCC_VERSION}"
make
make DESTDIR="$LFS" install
rm -v "$LFS"/usr/lib/lib{stdc++{,exp,fs},supc++}.la
'

echo "[PASS] 03-cross-toolchain.sh (Chapter 5) complete."
