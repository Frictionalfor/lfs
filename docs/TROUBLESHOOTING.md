# Inator Troubleshooting & Recovery Guide

This guide documents what can fail in **Inator** (host setup, QEMU VM, LFS/BLFS builds, `inv` package manager, Wayland desktop, and GitHub CI) and how to fix each issue cleanly.

---

## 1. Host & VM Issues

### `scripts/host/check.sh` reports missing tools or no KVM
- **Symptom:** `check.sh` fails on `qemu-system-x86_64`, `OVMF_CODE.fd`, or `/dev/kvm`.
- **Fix:**
  1. Check `scripts/host/packages.txt` for required host packages.
  2. Ensure hardware virtualization (VT-x / AMD-V) is enabled in BIOS/UEFI and your user belongs to the `kvm` group.
  3. Never run `scripts/vm/create.sh` or `run.sh` with `sudo` unless explicitly configured; fix permissions on `/dev/kvm` instead.

### Host disk gets full (`~/lfs-work/vm/` bloat)
- **Symptom:** Host runs out of disk space during or after large builds (e.g., LLVM, Rust, Firefox).
- **Fix:**
  1. Reclaim deleted blocks inside the sparse `qcow2` VM disk by trimming `/mnt/lfs` inside the builder VM:
     ```bash
     ./scripts/vm/exec-builder.sh "fstrim -v /mnt/lfs"
     ```
  2. Delete finished temporary source `.img` files under `~/lfs-work/vm/` (such as `apps-a-sources.img`, `apps-b1-sources.img`, `apps-b2-sources.img`) once their corresponding build stage has passed and stamped.
  3. Clean `/sources` build directories inside `/mnt/lfs` after a stage completes.

### Builder VM hangs or fails to execute `exec-builder.sh`
- **Symptom:** `exec-builder.sh` times out or reports a stale lock / unresponsive QEMU process.
- **Fix:**
  1. Check if another `qemu-system-x86_64` process is already holding `lfs-disk.qcow2` (two QEMU instances must never write to the same `qcow2` disk simultaneously).
  2. Inspect `~/lfs-work/vm/` logs and stop any orphaned QEMU process before re-running `exec-builder.sh`.

---

## 2. Build & Recipe Failures

### Resuming an interrupted or failed build stage
- **Symptom:** A long stage (`17-build-apps-a.sh`, `19-build-apps-b1.sh`, `21-build-apps-b2.sh`) fails partway through.
- **Fix:**
  - `scripts/build/run-recipe.sh` records a stamp file per completed recipe (in `/mnt/lfs/var/lib/lfs-stamps/` or stage stamp directory).
  - Fix the failing recipe, then **re-run the same build script** — already-stamped packages are skipped automatically.
  - To force a single recipe to rebuild, remove only that package's stamp file.

### Editing scripts/recipes while a VM build is running (`9p` mount hazard)
- **Symptom:** Shell syntax errors or half-read scripts inside a running `exec-builder.sh` task.
- **Cause:** The repository is mounted live inside the builder VM via VirtFS (`9p`). Editing a script or recipe currently being executed changes bytes underneath Bash.
- **Fix:** Never edit `scripts/build/*.sh` or `config/recipes/*` for a stage while that stage is actively running in the VM. Wait for the task to finish or stop it first.

### GCC 15 C23 default breaks legacy C packages (e.g. `zip`)
- **Symptom:** Old C code fails with `conflicting types` or `too many arguments to function` (empty parameter lists `()` treated as `(void)` in C23).
- **Fix:** Pass `CC="gcc -std=gnu89"` in the recipe's `make` invocation (see `config/recipes/apps-a/13-zip.recipe`).

### Missing `xmlto` during `xdg-utils` build
- **Symptom:** `xdg-utils` fails looking for `xmlto` to generate manpages.
- **Fix:** Provide a lightweight `xmlto` stub or skip docs if manpage generation is not required (implemented in `config/recipes/apps-a/11-xdg-utils.recipe`).

### Missing `gl.pc` or `cairo-xlib.pc` for GTK3 / Xorg apps
- **Symptom:** `meson` / `configure` for GTK3 or Poppler/Evince fails with `Dependency 'gl' not found` or `cairo-xlib not found`.
- **Fix:** Ensure Mesa (`08b-mesa-gl.recipe`) and Cairo (`13b-cairo-xlib.recipe`) are built with X11 + Wayland support enabled before GTK3.

---

## 3. Package Manager (`inv`) Failures

### `ERROR: Untrusted or invalid signature`
- **Symptom:** `inv install` or `inv update` refuses a package or `repo.json`.
- **Fix:**
  1. Ensure the matching Ed25519 `.pub` key is installed in `/etc/lfspkg/keys/` (or `<root>/etc/lfspkg/keys/`).
  2. Verify the `.sig` file exists beside the `.lfspkg` or `repo.json` (`inv verify <file.lfspkg>`).
  3. Re-sign if you rebuilt the package locally (`inv sign <file.lfspkg> --priv-key <priv.pem>`).

### File conflict during `inv install`
- **Symptom:** `inv install` aborts because a target file already exists on disk without package ownership.
- **Fix:** If the file came from a base-system build script and should be adopted by `inv`, run:
  ```bash
  inv install --overwrite <package>
  ```

### `inv remove` blocked by reverse dependencies
- **Symptom:** Removing a package fails because another installed package depends on it.
- **Fix:** Remove dependent packages first, or override only if intentional:
  ```bash
  inv remove --force <package>
  ```

### Suspected file corruption or accidental deletion
- **Symptom:** An installed binary or config behaves unexpectedly.
- **Fix:** Verify recorded SHA-256 hashes against the filesystem:
  ```bash
  inv check            # Check all installed packages
  inv check <package>  # Check a single package
  ```

---

## 4. Wayland Desktop & GUI Issues

### Wallpaper, Panel, Notifications, or Widgets missing on login
- **Symptom:** Labwc starts, but `swaybg`, `lfs-panel`, `lfs-notifyd`, or `lfs-widgets` is missing.
- **Fix:**
  1. Check the per-component startup logs written by `config/desktop/labwc/autostart`:
     - `/tmp/swaybg.log`
     - `/tmp/lfs-panel.log`
     - `/tmp/lfs-notifyd.log`
     - `/tmp/lfs-widgets.log`
  2. Verify `XDG_RUNTIME_DIR` is set and Seatd / Wayland socket is active.
  3. Manually toggle widgets with `Super + W` or `lfs-toggle-widgets`.

### Broken theme or unreadable terminal colors
- **Symptom:** `foot` or Labwc window borders look wrong after editing a theme.
- **Fix:** Reset cleanly to upstream defaults:
  ```bash
  lfs-theme reset
  ```
  Then re-apply a built-in preset (`lfs-theme apply midnight`, `daylight`, or `amber`).

---

## 4b. KDE Plasma 6, Qt 6 & SDDM Issues

### SDDM fails to start or shows a blank screen
- **Symptom:** `sddm.service` is active/failed or GUI boot stays on `tty1`.
- **Fix:**
  1. Check `journalctl -u sddm -b` and `/var/log/sddm.log`.
  2. Verify `/opt/qt6/lib` is listed in `/etc/ld.so.conf` and `/sbin/ldconfig` has been run.
  3. Verify `sddm` user/group (`uid=64`, `gid=64`) and `/var/lib/sddm` ownership (`chown -R sddm:sddm /var/lib/sddm`).

### Resuming an interrupted KDE build (`23-build-kde.sh`)
- **Symptom:** Qt 6, KF6, or Plasma 6 fails partway through.
- **Fix:** `23-build-kde.sh` records per-package stamps in `/var/lib/lfs-build/kde-stamps/`. Fix the issue and re-run `23-build-kde.sh`; already-stamped packages are skipped automatically. Remove a single stamp file to force rebuilding that package.

### KDE Plasma theme or wallpaper not applied for existing user
- **Symptom:** Default Breeze theme appears instead of `ROUNDED-COLOR-OPAQUE-CUSTOM` / `InatorTuxDesktopWallpaper.png`.
- **Fix:** Ensure `/etc/xdg/{kdeglobals,plasmarc,kwinrc,kscreenlockerrc,plasma-org.kde.plasma.desktop-appletsrc}` are copied to `~/.config/` and `ROUNDED-COLOR-OPAQUE-CUSTOM` + `Sweet-Dark-transparent-Custom` exist in `/usr/share/plasma/desktoptheme/` and `/usr/share/aurorae/themes/`.

---

## 5. GitHub & CI Failures

### `CI/Build desktop and run tests` fails on Wayland protocol enums
- **Symptom:** `gcc` with `-Wall -Wextra -Werror` fails on `wlr-layer-shell-unstable-v1-client-protocol.h` symbols.
- **Fix:**
  - Layer enum values use `ZWLR_LAYER_SHELL_V1_LAYER_*`.
  - Anchor and keyboard-interactivity enum values use `ZWLR_LAYER_SURFACE_V1_ANCHOR_*` and `ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_*`.
  - Run `make -C desktop test` locally before pushing; if Wayland headers are installed locally, also run `make -C desktop all`.

### GitHub Secret Scanning alerts on upstream build recipes
- **Symptom:** GitHub opens a secret leak alert for a public placeholder API key copied from BLFS (for example in Chromium/Firefox build docs).
- **Fix:** Never commit even public upstream API key literals in recipes; remove them or load from an untracked environment file if ever needed.

### Direct commits to `main`
- **Rule:** Per `AGENT.md`, always work on a feature/fix branch, open a Pull Request, wait for GitHub CI to pass, and merge via PR.

---

## 7. Qt 6 (`qtopcua`) & Inator AI Assistant Recovery

### Qt 6.11.2 `qtopcua` OpenSSL 4.x Error
- **Symptom:** `invalid use of incomplete type 'const ASN1_TIME'` in `qtopcua/src/opcua/x509/openssl_symbols.cpp`.
- **Fix:** Ensure `-skip qtopcua` is passed to Qt 6 `configure` (already set in `scripts/build/23-build-kde.sh`), remove `/var/lib/lfs-build/kde-stamps/08-qt6` if `/opt/qt6/lib/cmake/Qt6/Qt6Config.cmake` is absent, and re-run `23-build-kde.sh`.

### `inator-ai` Kill Switch & Audit Chain Recovery
- **Kill Switch active (`kill switch is active`):** Inspect why it was triggered, then clear it with `inator-ai unkill`.
- **Verify SHA-256 audit log integrity:** Run `inator-ai audit verify` (any tampered line reports `entry_hash tampered` or `prev_hash mismatch`).
