# Package Recipes (`D-02`)

Declarative bash `.recipe` files sourced by [scripts/build/run-recipe.sh](../../scripts/build/run-recipe.sh):
- `config/recipes/ch8/*.recipe` — 80 LFS 13.1 Chapter 8 base-system packages pinned in `config/versions.env` (`STAMP_DIR=/var/lib/lfs-build/stamps`, run by `06-base-system.sh`).
- `config/recipes/blfs/*.recipe` — BLFS 13.1 console, TLS/PKI, networking, `sudo`, OpenSSH, and developer packages pinned in `config/blfs-versions.env` (`STAMP_DIR=/var/lib/lfs-build/blfs-stamps`, run by `09-blfs-system.sh`).
- `config/recipes/m6/*.recipe` — M6 Wayland graphics stack, fonts, `seatd`, `libinput`, `Mesa`, `wlroots`, `Labwc`, `foot`, and `fuzzel` pinned in `config/m6-versions.env` (`STAMP_DIR=/var/lib/lfs-build/m6-stamps`, run by `11-graphical-env.sh`).
- `config/recipes/m9/*.recipe` — M9 installer dependencies (`dosfstools`) pinned in `config/m9-versions.env` (`STAMP_DIR=/var/lib/lfs-build/m9-stamps`, run by `14-prepare-live-rootfs.sh`).
- `config/recipes/apps-a/*.recipe`, `apps-b1/*.recipe`, `apps-b2/*.recipe` — Everyday BLFS applications (`Neovim`, `PipeWire`, `GTK3`, `Evince`, `ePDFView`, `Xarchiver`, `LLVM`, `Rust`, `Node.js`, `Firefox`, `Gnumeric`) pinned in `config/apps-{a,b1,b2}-versions.env`.
- `config/kde-versions.env`, `config/kde-frameworks-6.29.0.md5`, `config/kde-plasma-6.7.4.md5` — Pinned `Qt 6.11.2`, `KF6 6.29.0`, `Plasma 6.7.4`, `SDDM 0.21.0`, `Konsole`, and `Dolphin` (`STAMP_DIR=/var/lib/lfs-build/kde-stamps`, run by `22-fetch-kde.sh` & `23-build-kde.sh`).

## Required variables
- `PKG_NAME`: package name
- `PKG_VERSION`: pinned version from `config/versions.env` or `config/blfs-versions.env`
- `PKG_TARBALL`: source archive filename from the version manifest
- `PKG_SRCDIR`: directory created inside `/sources` when extracting `PKG_TARBALL`
- `PKG_TEST_LEVEL`: one of `none`, `fast`, `standard`, `critical`

## Required functions
- `pkg_build`: configure and compile inside `/sources/${PKG_SRCDIR}`
- `pkg_check`: run the upstream test suite (optional if `PKG_TEST_LEVEL=none`)
- `pkg_install`: install files, configs, and symlinks into `/` inside chroot

## M8 binary packaging support
`D-02` selects a hybrid package model: M3/M5/M6 run recipes inside the chroot, and M8 extends `run-recipe.sh` (`PKG_OUT_DIR`, `PKG_UPGRADE_OUT_DIR`, `PKG_RELEASE`, `PKG_PRIV_KEY`) to stage into `DESTDIR` (stripping `/usr/share/info/dir`) and build Ed25519-signed `.lfspkg` binary archives with `lfspkg pack`.
