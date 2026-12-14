#!/usr/bin/env bash
set -euo pipefail

# Build Qt 6, KDE Frameworks 6, KDE Plasma 6, SDDM, Konsole, and Dolphin
# inside /mnt/lfs chroot with per-package stamps and Inator branding.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

# shellcheck source=../../config/kde-versions.env
source "${REPO_ROOT}/config/kde-versions.env"

LFS="${LFS:-/mnt/lfs}"
SOURCES_DEV="${SOURCES_DEV:-/dev/vdc}"

bash "${REPO_ROOT}/scripts/build/mount-lfs.sh" --chroot

mkdir -pv "${LFS}/mnt/repo" "${LFS}/sources/kde-src" "${LFS}/var/lib/lfs-build/kde-stamps"
if ! mountpoint -q "${LFS}/mnt/repo"; then
    mount --bind "${REPO_ROOT}" "${LFS}/mnt/repo"
    mount -o remount,ro,bind "${LFS}/mnt/repo"
fi

umount "${LFS}/sources/kde-src" 2>/dev/null || true
mount -o ro "${SOURCES_DEV}" "${LFS}/sources/kde-src"

cleanup_mount() {
    umount "${LFS}/sources/kde-src" 2>/dev/null || true
    mountpoint -q "${LFS}/mnt/repo" && umount "${LFS}/mnt/repo" 2>/dev/null || true
    umount -R "${LFS}/dev" "${LFS}/proc" "${LFS}/sys" "${LFS}/run" 2>/dev/null || true
}
trap cleanup_mount EXIT

chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/opt/qt6/bin:/opt/rustc/bin:/usr/bin:/usr/sbin \
    QT6DIR=/opt/qt6 \
    QT6PREFIX=/opt/qt6 \
    KF6_PREFIX=/usr \
    PKG_CONFIG_PATH=/opt/qt6/lib/pkgconfig:/usr/lib/pkgconfig:/usr/share/pkgconfig \
    MAKEFLAGS="-j$(nproc)" \
    NINJAFLAGS="-j$(nproc)" \
    /bin/bash -euo pipefail << 'CHROOT_EOF'
source /mnt/repo/config/kde-versions.env
STAMP_DIR="/var/lib/lfs-build/kde-stamps"
SRC="/sources/kde-src"
JOBS="$(nproc)"

run_stamped() {
    local name="$1"
    shift
    if [[ -f "${STAMP_DIR}/${name}" ]]; then
        echo "[SKIP] ${name} already built"
        return 0
    fi
    echo "============================================================"
    echo "=== Building ${name} ==="
    echo "============================================================"
    "$@"
    date -u +"%Y-%m-%dT%H:%M:%SZ" > "${STAMP_DIR}/${name}"
    echo "[OK] Installed ${name}"
}

build_cmake_pkg() {
    local tarball="$1"
    shift
    local work="/tmp/kde-build-work"
    rm -rf "${work}" && mkdir -p "${work}"
    tar -xf "${tarball}" -C "${work}"
    local srcdir
    srcdir="$(find "${work}" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    mkdir -p "${srcdir}/build"
    cd "${srcdir}/build"
    cmake -D CMAKE_INSTALL_PREFIX=/usr \
          -D CMAKE_BUILD_TYPE=Release \
          -D BUILD_TESTING=OFF \
          -W no-dev \
          "$@" \
          -G Ninja ..
    ninja -j"${JOBS}"
    ninja install
    cd /tmp
    rm -rf "${work}"
}

# 1. Core prerequisites
run_stamped "01-duktape" bash -euo pipefail -c '
    rm -rf /tmp/kde-w && mkdir -p /tmp/kde-w
    tar -xf "'"${SRC}/${DUKTAPE_TARBALL}"'" -C /tmp/kde-w
    cd /tmp/kde-w/duktape-*
    sed -i "s/-Os/-O2/" src/Makefile.sharedlibrary
    make -f Makefile.sharedlibrary INSTALL_PREFIX=/usr
    make -f Makefile.sharedlibrary INSTALL_PREFIX=/usr install
    rm -rf /tmp/kde-w
'

run_stamped "02-polkit" bash -euo pipefail -c '
    getent group polkitd >/dev/null || groupadd -fg 27 polkitd
    getent passwd polkitd >/dev/null || useradd -c "PolicyKit Daemon Owner" -d /etc/polkit-1 -u 27 -g polkitd -s /bin/false polkitd
    rm -rf /tmp/kde-w && mkdir -p /tmp/kde-w
    tar -xf "'"${SRC}/${POLKIT_TARBALL}"'" -C /tmp/kde-w
    cd /tmp/kde-w/polkit-*
    mkdir build && cd build
    meson setup .. --prefix=/usr --buildtype=release -D man=false -D session_tracking=logind -D tests=false
    ninja -j'"${JOBS}"' && ninja install
    rm -rf /tmp/kde-w
'

run_stamped "03-double-conversion" build_cmake_pkg "${SRC}/${DOUBLE_CONVERSION_TARBALL}" -D BUILD_SHARED_LIBS=ON

run_stamped "04-boost" bash -euo pipefail -c '
    rm -rf /tmp/kde-w && mkdir -p /tmp/kde-w
    tar -xf "'"${SRC}/${BOOST_TARBALL}"'" -C /tmp/kde-w
    cd /tmp/kde-w/boost-*
    ./bootstrap.sh --prefix=/usr --with-python=python3
    ./b2 stage -j'"${JOBS}"' threading=multi link=shared
    ./b2 install threading=multi link=shared
    rm -rf /tmp/kde-w
'

run_stamped "05-vulkan-headers" build_cmake_pkg "${SRC}/${VULKAN_HEADERS_TARBALL}"
run_stamped "06-vulkan-loader" build_cmake_pkg "${SRC}/${VULKAN_LOADER_TARBALL}"

for xcb_pkg in "${XCB_UTIL_IMAGE_TARBALL}" "${XCB_UTIL_KEYSYMS_TARBALL}" "${XCB_UTIL_RENDERUTIL_TARBALL}" "${XCB_UTIL_WM_TARBALL}" "${XCB_UTIL_CURSOR_TARBALL}"; do
    base="${xcb_pkg%.tar.xz}"
    run_stamped "07-${base}" bash -euo pipefail -c '
        rm -rf /tmp/kde-w && mkdir -p /tmp/kde-w
        tar -xf "'"${SRC}/${xcb_pkg}"'" -C /tmp/kde-w
        cd /tmp/kde-w/*
        ./configure --prefix=/usr --sysconfdir=/etc --localstatedir=/var --disable-static
        make -j'"${JOBS}"' && make install
        rm -rf /tmp/kde-w
    '
done

# 2. Qt 6.11.2 -> /opt/qt6
[[ -f /opt/qt6/lib/cmake/Qt6/Qt6Config.cmake ]] || rm -f "${STAMP_DIR}/08-qt6"
run_stamped "08-qt6" bash -euo pipefail -c '
    rm -rf /tmp/kde-w && mkdir -p /tmp/kde-w
    tar -xf "'"${SRC}/${QT6_TARBALL}"'" -C /tmp/kde-w
    cd /tmp/kde-w/qt-everywhere-src-*
    mkdir -p build && cd build
    ../configure -prefix /opt/qt6 \
        -sysconfdir /etc/xdg \
        -confirm-license \
        -opensource \
        -dbus-linked \
        -openssl-linked \
        -system-sqlite \
        -no-rpath \
        -nomake examples \
        -nomake tests \
        -skip qtwebengine \
        -skip qtopcua \
        -skip qtquick3dphysics \
        -skip qtdatavis3d \
        -skip qtcharts \
        -skip qtgraphs
    ninja -j'"${JOBS}"'
    ninja install
    find /opt/qt6/ -name "*.prl" -exec sed -i -e "/^QMAKE_PRL_BUILD_DIR/d" {} \;
    rm -rf /tmp/kde-w
'

cat > /etc/profile.d/qt6.sh << 'EOF'
export QT6DIR=/opt/qt6
export QT6PREFIX=/opt/qt6
export PATH="/opt/qt6/bin:${PATH}"
export PKG_CONFIG_PATH="/opt/qt6/lib/pkgconfig:${PKG_CONFIG_PATH:-/usr/lib/pkgconfig:/usr/share/pkgconfig}"
EOF
grep -qxF '/opt/qt6/lib' /etc/ld.so.conf || echo '/opt/qt6/lib' >> /etc/ld.so.conf
/sbin/ldconfig

# 3. Pre-KF6 KDE deps
run_stamped "09-polkit-qt-1" build_cmake_pkg "${SRC}/${POLKIT_QT_TARBALL}" -D QT_MAJOR_VERSION=6
run_stamped "10-phonon" build_cmake_pkg "${SRC}/${PHONON_TARBALL}" -D PHONON_BUILD_QT5=OFF -D PHONON_BUILD_QT6=ON
run_stamped "11-plasma-wayland-protocols" build_cmake_pkg "${SRC}/${PLASMA_WAYLAND_PROTOCOLS_TARBALL}"

# 4. KDE Frameworks 6 (74 packages in BLFS order)
while read -r _md5 tarball; do
    [[ -z "${_md5}" || "${_md5}" == \#* ]] && continue
    pkg="${tarball%.tar.xz}"
    run_stamped "kf6-${pkg}" build_cmake_pkg "${SRC}/kf6/${tarball}" -D KDE_INSTALL_USE_QT_SYS_PATHS=ON
done < /mnt/repo/config/kde-frameworks-6.29.0.md5

# 5. KDE Plasma 6 (75 packages in BLFS order)
while read -r _md5 tarball; do
    [[ -z "${_md5}" || "${_md5}" == \#* ]] && continue
    pkg="${tarball%.tar.xz}"
    run_stamped "plasma-${pkg}" build_cmake_pkg "${SRC}/plasma/${tarball}" -D KDE_INSTALL_USE_QT_SYS_PATHS=ON
done < /mnt/repo/config/kde-plasma-6.7.4.md5

# 6. SDDM, Konsole, Dolphin
run_stamped "20-sddm" bash -euo pipefail -c '
    getent group sddm >/dev/null || groupadd -g 64 sddm
    getent passwd sddm >/dev/null || useradd -c "SDDM Daemon" -d /var/lib/sddm -u 64 -g sddm -s /bin/false sddm
    rm -rf /tmp/kde-w && mkdir -p /tmp/kde-w
    tar -xf "'"${SRC}/${SDDM_TARBALL}"'" -C /tmp/kde-w
    cd /tmp/kde-w/sddm-*
    mkdir build && cd build
    cmake -D CMAKE_INSTALL_PREFIX=/usr \
          -D CMAKE_BUILD_TYPE=Release \
          -D BUILD_WITH_QT6=ON \
          -D NO_SYSTEMD=OFF \
          -D DATA_INSTALL_DIR=/usr/share/sddm \
          -D DBUS_CONFIG_FILENAME=sddm_org.freedesktop.DisplayManager.conf \
          -G Ninja ..
    ninja -j'"${JOBS}"' && ninja install
    mkdir -p /var/lib/sddm
    chown -R sddm:sddm /var/lib/sddm
    systemctl enable sddm.service
    rm -rf /tmp/kde-w
'

run_stamped "21-konsole" build_cmake_pkg "${SRC}/${KONSOLE_TARBALL}" -D KDE_INSTALL_USE_QT_SYS_PATHS=ON
run_stamped "22-dolphin" build_cmake_pkg "${SRC}/${DOLPHIN_TARBALL}" -D KDE_INSTALL_USE_QT_SYS_PATHS=ON

# 7. Configure SDDM + Inator KDE branding + Nadir-Alishly KDE Plasma rice (with Inator wallpaper)
mkdir -p /etc/sddm.conf.d \
         /usr/share/wallpapers/Inator/contents/images \
         /usr/share/plasma/desktoptheme \
         /usr/share/aurorae/themes

if [[ -f /mnt/repo/assets/wallpapers/InatorTuxDesktopWallpaper.png ]]; then
    install -Dm644 /mnt/repo/assets/wallpapers/InatorTuxDesktopWallpaper.png \
        /usr/share/wallpapers/Inator/contents/images/2720x1530.png
fi
if [[ -f /mnt/repo/assets/logos/InatorTuxLogo.png ]]; then
    install -Dm644 /mnt/repo/assets/logos/InatorTuxLogo.png \
        /usr/share/pixmaps/inator-logo.png
fi

cp -a /mnt/repo/config/kde/themes/ROUNDED-COLOR-OPAQUE-CUSTOM /usr/share/plasma/desktoptheme/
cp -a /mnt/repo/config/kde/themes/Sweet-Dark-transparent-Custom /usr/share/aurorae/themes/

for cfg in kdeglobals plasmarc kwinrc kscreenlockerrc plasma-org.kde.plasma.desktop-appletsrc; do
    install -Dm644 "/mnt/repo/config/kde/defaults/${cfg}" "/etc/xdg/${cfg}"
done

if id lfsuser >/dev/null 2>&1; then
    mkdir -p /home/lfsuser/.config /home/lfsuser/.local/share/plasma/desktoptheme /home/lfsuser/.local/share/aurorae/themes
    cp -a /mnt/repo/config/kde/themes/ROUNDED-COLOR-OPAQUE-CUSTOM /home/lfsuser/.local/share/plasma/desktoptheme/
    cp -a /mnt/repo/config/kde/themes/Sweet-Dark-transparent-Custom /home/lfsuser/.local/share/aurorae/themes/
    for cfg in kdeglobals plasmarc kwinrc kscreenlockerrc plasma-org.kde.plasma.desktop-appletsrc; do
        install -Dm644 "/mnt/repo/config/kde/defaults/${cfg}" "/home/lfsuser/.config/${cfg}"
    done
    chown -R lfsuser:lfsuser /home/lfsuser/.config /home/lfsuser/.local
fi

cat > /etc/sddm.conf.d/inator.conf << 'EOF'
[Theme]
Current=breeze
EOF

/sbin/ldconfig
CHROOT_EOF

fstrim -v "${LFS}" 2>/dev/null || true
echo "[PASS] 23-build-kde.sh complete."
