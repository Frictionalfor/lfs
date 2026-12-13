# LFS Base System Package Recipes (D-02)

Each `.recipe` file under `config/recipes/ch8/` describes one LFS 13.1 Chapter 8 base-system package in a declarative bash format sourced by `scripts/build/run-recipe.sh`.

## Required variables
- `PKG_NAME`: package name (matches key prefix in `config/versions.env` where applicable)
- `PKG_VERSION`: pinned version from `config/versions.env`
- `PKG_TARBALL`: source archive filename from `config/versions.env`
- `PKG_SRCDIR`: directory created inside `/sources` when extracting `PKG_TARBALL`
- `PKG_TEST_LEVEL`: one of `none`, `fast`, `standard`, `critical` (book mandatory: Glibc, Binutils, GMP, MPFR, MPC, GCC)

## Required functions
- `pkg_build`: configure and compile inside `/sources/${PKG_SRCDIR}`
- `pkg_check`: run the upstream test suite per LFS 13.1 (optional if `PKG_TEST_LEVEL=none`)
- `pkg_install`: install files and post-install symlinks/docs into `/` inside chroot

## Future M8 extension
`D-02` selects a hybrid package model: M3 runs recipes directly inside the chroot, and M8 will extend `run-recipe.sh` to stage into `DESTDIR` and produce signed binary archives.
