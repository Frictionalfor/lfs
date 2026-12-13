# Package Recipes (`D-02`)

Declarative bash `.recipe` files sourced by [scripts/build/run-recipe.sh](../../scripts/build/run-recipe.sh):
- `config/recipes/ch8/*.recipe` — 80 LFS 13.1 Chapter 8 base-system packages pinned in `config/versions.env` (`STAMP_DIR=/var/lib/lfs-build/stamps`, run by `06-base-system.sh`).
- `config/recipes/blfs/*.recipe` — BLFS 13.1 console, TLS/PKI, networking, `sudo`, OpenSSH, and developer packages pinned in `config/blfs-versions.env` (`STAMP_DIR=/var/lib/lfs-build/blfs-stamps`, run by `09-blfs-system.sh`).
- `config/recipes/m6/*.recipe` — M6 Wayland graphics stack, fonts, `seatd`, `libinput`, `Mesa`, `wlroots`, `Labwc`, `foot`, and `fuzzel` pinned in `config/m6-versions.env` (`STAMP_DIR=/var/lib/lfs-build/m6-stamps`, run by `11-graphical-env.sh`).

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

## Future M8 extension
`D-02` selects a hybrid package model: M3/M5 run recipes inside the chroot, and M8 will extend `run-recipe.sh` to stage into `DESTDIR` and produce signed binary archives.
