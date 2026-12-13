#!/usr/bin/env bash
set -euo pipefail

# LFS 13.1 Chapter 8: Installing Basic System Software + Stripping/Cleanup
# Runs as root inside the builder VM.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export LFS="${LFS:-/mnt/lfs}"
export RUN_TESTS="${RUN_TESTS:-standard}"
export FORCE_REBUILD="${FORCE_REBUILD:-0}"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: 06-base-system.sh must run as root." >&2
    exit 1
fi

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot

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

echo "=== Running Chapter 8 base-system recipes (RUN_TESTS=${RUN_TESTS}) ==="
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
    /bin/bash --login -euo pipefail -s << 'CHROOT_CH8'

shopt -s nullglob
recipes=(/mnt/repo/config/recipes/ch8/*.recipe)
if [[ "${#recipes[@]}" -ne 80 ]]; then
    echo "ERROR: Expected 80 Chapter 8 recipes, found ${#recipes[@]}" >&2
    exit 1
fi

for recipe in "${recipes[@]}"; do
    bash /mnt/repo/scripts/build/run-recipe.sh "${recipe}"
done

if [[ ! -f /var/lib/lfs-build/stamps/85-cleanup || "${FORCE_REBUILD}" -eq 1 ]]; then
    echo "=== 8.84 Stripping ==="
    save_usrlib="$(cd /usr/lib; ls ld-linux*[^g] 2>/dev/null || true)
                 libc.so.6
                 libthread_db.so.1
                 $(cd /usr/lib; ls libquadmath.so.0.* libstdc++.so.6.0.* libitm.so.1.0.* libatomic.so.1.2.* 2>/dev/null | grep -v '\.dbg$' || true)"

    cd /usr/lib
    for LIB in $save_usrlib; do
        [[ -f "$LIB" ]] || continue
        objcopy --only-keep-debug --compress-debug-sections=zstd "$LIB" "$LIB.dbg" || true
        cp "$LIB" "/tmp/$LIB"
        strip --strip-unneeded "/tmp/$LIB"
        objcopy --add-gnu-debuglink="$LIB.dbg" "/tmp/$LIB" || true
        install -vm755 "/tmp/$LIB" /usr/lib
        rm -f "/tmp/$LIB"
    done

    online_usrbin="bash find strip"
    online_usrlib="$(cd /usr/lib; ls libbfd-*.so libsframe.so.* libhistory.so.* libncursesw.so.* libm.so.6 libreadline.so.* libz.so.1.* libzstd.so.1.* libnss*.so* 2>/dev/null | grep -v '\.dbg$' | grep -v '\.a$' || true)"

    for BIN in $online_usrbin; do
        [[ -f "/usr/bin/$BIN" ]] || continue
        cp "/usr/bin/$BIN" "/tmp/$BIN"
        strip --strip-unneeded "/tmp/$BIN"
        install -vm755 "/tmp/$BIN" /usr/bin
        rm -f "/tmp/$BIN"
    done

    for LIB in $online_usrlib; do
        [[ -f "/usr/lib/$LIB" ]] || continue
        cp "/usr/lib/$LIB" "/tmp/$LIB"
        strip --strip-unneeded "/tmp/$LIB"
        install -vm755 "/tmp/$LIB" /usr/lib
        rm -f "/tmp/$LIB"
    done

    skip_list=" $(echo "$online_usrbin $online_usrlib $save_usrlib" | tr '\n' ' ') "
    for i in $(find /usr/lib -type f -name '*.so*' ! -name '*dbg') \
             $(find /usr/lib -type f -name '*.a') \
             $(find /usr/{bin,sbin,libexec} -type f); do
        base="$(basename "$i")"
        case "$base" in
            libbfd*.so*|libopcodes*.so*|libsframe*.so*|libctf*.so*) continue ;;
        esac
        case "$skip_list" in
            *" $base "* ) continue ;;
        esac
        # Strip a copy on the same filesystem and atomically rename so a failed
        # strip or an mmap'd shared object never truncates $i or raises SIGBUS.
        tmp_strip="${i}.strip-tmp"
        if cp -a "$i" "$tmp_strip" 2>/dev/null && strip --strip-unneeded "$tmp_strip" 2>/dev/null; then
            mv -f "$tmp_strip" "$i"
        else
            rm -f "$tmp_strip"
        fi
    done

    echo "=== 8.85 Cleaning Up ==="
    find /tmp -mindepth 1 -delete || true
    find /usr/lib /usr/libexec -name '*.la' -delete
    find /usr -depth -name "$(uname -m)-lfs-linux-gnu*" -exec rm -rf {} +
    if id tester >/dev/null 2>&1; then
        userdel -r tester
    fi
    date -u +"%Y-%m-%dT%H:%M:%SZ cleanup=done" > /var/lib/lfs-build/stamps/85-cleanup
fi
CHROOT_CH8

echo "[PASS] 06-base-system.sh (Chapter 8) complete."
