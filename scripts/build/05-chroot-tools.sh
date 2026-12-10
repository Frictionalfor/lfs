#!/usr/bin/env bash
set -euo pipefail

# LFS 13.1 Chapter 7: Entering Chroot and Building Additional Temporary Tools
# Runs as root inside the builder VM.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
# shellcheck disable=SC1091
set -a
source "${REPO_ROOT}/config/versions.env"
set +a

export LFS="${LFS:-/mnt/lfs}"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "ERROR: 05-chroot-tools.sh must run as root." >&2
    exit 1
fi

echo "=== 7.2 Changing ownership to root:root ==="
chown --from lfs -R root:root "${LFS}"/{usr,var,etc,tools,lib64}

echo "=== 7.3 Preparing virtual kernel filesystems ==="
mkdir -pv "${LFS}"/{dev,proc,sys,run}
mountpoint -q "${LFS}/dev"     || mount -v --bind /dev "${LFS}/dev"
mountpoint -q "${LFS}/dev/pts" || mount -vt devpts devpts -o gid=5,mode=0620 "${LFS}/dev/pts"
mountpoint -q "${LFS}/proc"    || mount -vt proc proc "${LFS}/proc"
mountpoint -q "${LFS}/sys"     || mount -vt sysfs sysfs "${LFS}/sys"
mountpoint -q "${LFS}/run"     || mount -vt tmpfs tmpfs "${LFS}/run"
if [[ -h "${LFS}/dev/shm" ]]; then
    install -v -d -m 1777 "${LFS}$(realpath /dev/shm)"
else
    mountpoint -q "${LFS}/dev/shm" || mount -vt tmpfs -o nosuid,nodev tmpfs "${LFS}/dev/shm"
fi

echo "=== Running Chapters 7.5-7.15 inside chroot ==="
chroot "${LFS}" /usr/bin/env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/bin:/usr/sbin \
    MAKEFLAGS="-j$(nproc)" \
    TESTSUITEFLAGS="-j$(nproc)" \
    GETTEXT_TARBALL="${GETTEXT_TARBALL}" GETTEXT_VERSION="${GETTEXT_VERSION}" \
    BISON_TARBALL="${BISON_TARBALL}" BISON_VERSION="${BISON_VERSION}" \
    PERL_TARBALL="${PERL_TARBALL}" PERL_VERSION="${PERL_VERSION}" \
    ZLIB_TARBALL="${ZLIB_TARBALL}" ZLIB_VERSION="${ZLIB_VERSION}" \
    MPDECIMAL_TARBALL="${MPDECIMAL_TARBALL}" MPDECIMAL_VERSION="${MPDECIMAL_VERSION}" \
    PYTHON_TARBALL="${PYTHON_TARBALL}" PYTHON_VERSION="${PYTHON_VERSION}" \
    TEXINFO_TARBALL="${TEXINFO_TARBALL}" TEXINFO_VERSION="${TEXINFO_VERSION}" \
    UTIL_LINUX_TARBALL="${UTIL_LINUX_TARBALL}" UTIL_LINUX_VERSION="${UTIL_LINUX_VERSION}" \
    /bin/bash --login -euo pipefail -s << 'CHROOT_EOF'

echo "=== 7.5 Creating Directories ==="
mkdir -pv /{boot,home,mnt,opt,srv}
mkdir -pv /etc/{opt,sysconfig}
mkdir -pv /lib/firmware
mkdir -pv /media/{floppy,cdrom}
mkdir -pv /usr/{,local/}{include,src}
mkdir -pv /usr/lib/locale
mkdir -pv /usr/local/{bin,lib,sbin}
mkdir -pv /usr/{,local/}share/{color,dict,doc,info,locale,man}
mkdir -pv /usr/{,local/}share/{misc,terminfo,zoneinfo}
mkdir -pv /usr/{,local/}share/man/man{1..8}
mkdir -pv /var/{cache,local,log,mail,opt,spool}
mkdir -pv /var/lib/{color,misc,locate}

ln -sfv /run /var/run
ln -sfv /run/lock /var/lock

install -dv -m 0750 /root
install -dv -m 1777 /tmp /var/tmp

echo "=== 7.6 Creating Essential Files and Symlinks ==="
ln -sfv /proc/self/mounts /etc/mtab

cat > /etc/hosts << EOF
127.0.0.1  localhost $(hostname)
::1        localhost
EOF

cat > /etc/passwd << "EOF"
root:x:0:0:root:/root:/bin/bash
bin:x:1:1:bin:/dev/null:/usr/bin/false
daemon:x:6:6:Daemon User:/dev/null:/usr/bin/false
messagebus:x:18:18:D-Bus Message Daemon User:/run/dbus:/usr/bin/false
systemd-journal-gateway:x:73:73:systemd Journal Gateway:/:/usr/bin/false
systemd-journal-remote:x:74:74:systemd Journal Remote:/:/usr/bin/false
systemd-journal-upload:x:75:75:systemd Journal Upload:/:/usr/bin/false
systemd-network:x:76:76:systemd Network Management:/:/usr/bin/false
systemd-resolve:x:77:77:systemd Resolver:/:/usr/bin/false
systemd-timesync:x:78:78:systemd Time Synchronization:/:/usr/bin/false
systemd-coredump:x:79:79:systemd Core Dumper:/:/usr/bin/false
uuidd:x:80:80:UUID Generation Daemon User:/dev/null:/usr/bin/false
systemd-oom:x:81:81:systemd Out Of Memory Daemon:/:/usr/bin/false
nobody:x:65534:65534:Unprivileged User:/dev/null:/usr/bin/false
EOF

cat > /etc/group << "EOF"
root:x:0:
bin:x:1:daemon
sys:x:2:
kmem:x:3:
tape:x:4:
tty:x:5:
daemon:x:6:
floppy:x:7:
disk:x:8:
lp:x:9:
dialout:x:10:
audio:x:11:
video:x:12:
utmp:x:13:
clock:x:14:
cdrom:x:15:
adm:x:16:
messagebus:x:18:
systemd-journal:x:23:
input:x:24:
mail:x:34:
kvm:x:61:
systemd-journal-gateway:x:73:
systemd-journal-remote:x:74:
systemd-journal-upload:x:75:
systemd-network:x:76:
systemd-resolve:x:77:
systemd-timesync:x:78:
systemd-coredump:x:79:
uuidd:x:80:
systemd-oom:x:81:
wheel:x:97:
users:x:999:
nogroup:x:65534:
EOF

echo "tester:x:101:101::/home/tester:/bin/bash" >> /etc/passwd
echo "tester:x:101:" >> /etc/group
install -o tester -d /home/tester

touch /var/log/{btmp,lastlog,faillog,wtmp}
chgrp -v utmp /var/log/lastlog
chmod -v 664 /var/log/lastlog
chmod -v 600 /var/log/btmp

build_chroot_pkg() {
    local tarball="$1"
    local src_dir="$2"
    shift 2
    rm -rf "/sources/${src_dir}"
    tar -xf "/sources/${tarball}" -C /sources
    pushd "/sources/${src_dir}" >/dev/null
    "$@"
    popd >/dev/null
    rm -rf "/sources/${src_dir}"
}

echo "=== 7.7 Gettext-${GETTEXT_VERSION} ==="
build_chroot_pkg "${GETTEXT_TARBALL}" "gettext-${GETTEXT_VERSION}" bash -euo pipefail -c '
./configure --disable-shared
make
cp -v gettext-tools/src/{msgfmt,msgmerge,xgettext} /usr/bin
'

echo "=== 7.8 Bison-${BISON_VERSION} ==="
build_chroot_pkg "${BISON_TARBALL}" "bison-${BISON_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr --docdir="/usr/share/doc/bison-${BISON_VERSION}"
make
make install
'

echo "=== 7.9 Perl-${PERL_VERSION} ==="
build_chroot_pkg "${PERL_TARBALL}" "perl-${PERL_VERSION}" bash -euo pipefail -c '
sh Configure -des \
             -D prefix=/usr \
             -D vendorprefix=/usr \
             -D useshrplib \
             -D privlib=/usr/lib/perl5/5.44/core_perl \
             -D archlib=/usr/lib/perl5/5.44/core_perl \
             -D sitelib=/usr/lib/perl5/5.44/site_perl \
             -D sitearch=/usr/lib/perl5/5.44/site_perl \
             -D vendorlib=/usr/lib/perl5/5.44/vendor_perl \
             -D vendorarch=/usr/lib/perl5/5.44/vendor_perl
make
make install
'

echo "=== 7.10 Zlib-${ZLIB_VERSION} ==="
build_chroot_pkg "${ZLIB_TARBALL}" "zlib-${ZLIB_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr
make
make install
rm -fv /usr/lib/libz.a
'

echo "=== 7.11 mpdecimal-${MPDECIMAL_VERSION} ==="
build_chroot_pkg "${MPDECIMAL_TARBALL}" "mpdecimal-${MPDECIMAL_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr --disable-static --docdir="/usr/share/doc/mpdecimal-${MPDECIMAL_VERSION}"
make
make install
'

echo "=== 7.12 Python-${PYTHON_VERSION} ==="
build_chroot_pkg "${PYTHON_TARBALL}" "Python-${PYTHON_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr --enable-shared --without-ensurepip --without-static-libpython
make
make install
'

echo "=== 7.13 Texinfo-${TEXINFO_VERSION} ==="
build_chroot_pkg "${TEXINFO_TARBALL}" "texinfo-${TEXINFO_VERSION}" bash -euo pipefail -c '
./configure --prefix=/usr
make
make install
'

echo "=== 7.14 Util-linux-${UTIL_LINUX_VERSION} ==="
mkdir -pv /var/lib/hwclock
build_chroot_pkg "${UTIL_LINUX_TARBALL}" "util-linux-${UTIL_LINUX_VERSION}" bash -euo pipefail -c '
./configure --libdir=/usr/lib \
            --runstatedir=/run \
            --disable-chfn-chsh \
            --disable-login \
            --disable-nologin \
            --disable-su \
            --disable-setpriv \
            --disable-runuser \
            --disable-pylibmount \
            --disable-static \
            --disable-liblastlog2 \
            --without-python \
            ADJTIME_PATH=/var/lib/hwclock/adjtime \
            --docdir="/usr/share/doc/util-linux-${UTIL_LINUX_VERSION}"
make
make install
'

echo "=== 7.15 Cleaning up temporary system ==="
rm -rf /usr/share/{info,man,doc}/*
find /usr/{lib,libexec} -name \*.la -delete
rm -rf /tools
CHROOT_EOF

echo "[PASS] 05-chroot-tools.sh (Chapter 7) complete."
