# Decisions

Format: each entry has a status, the decision or question, the reasoning, and the milestone by which
it must be closed. Closed decisions are never deleted; superseded ones are marked and linked to the replacement.

---

## Open

### D-05 — Assistant model: local or remote
- **Status:** open. Needed by A1 (after M5).
- **Trade-offs:** privacy and offline use vs. capability and cost. The policy layer is designed to
  work with either.

### D-07 — Physical hardware targets for M9
- **Status:** open (target hardware recorded; awaiting physical USB boot confirmation by owner).
- **Target hardware recorded:** Host workstation **Lenovo `82XQ` (`LNVNB161216`)** — `x86_64` UEFI, `AMD Ryzen 5 7520U with Radeon Graphics` (`Mendocino / Radeon 610M`, `DRM_SIMPLEDRM=y`), `Micron 2400 NVMe SSD` (`CONFIG_BLK_DEV_NVME=y`), AMD `xHCI` USB 3.x (`CONFIG_USB_XHCI_HCD=y`, `CONFIG_USB_STORAGE=y`, `CONFIG_USB_HID=y`), Realtek `RTL8852BE` PCIe WLAN, plus `CONFIG_SQUASHFS=y`/`CONFIG_OVERLAY_FS=y`/`CONFIG_ISO9660_FS=y` compiled into Linux `7.1.8` in [lfs-x86_64.fragment](../config/kernel/lfs-x86_64.fragment).
- **Verification note:** `~/lfs-work/iso/lfs-distro-m9.iso` was built and verified under QEMU/OVMF UEFI; bare-metal USB boot on the physical Lenovo `82XQ` cannot be automated inside the agent session and awaits owner USB test.

---

## Closed

### D-01 — Project name
- **Status:** closed (owner-approved).
- **Decision:** Name the distribution **Inator**, with official mascot logo (`assets/logos/InatorTuxLogo.png`) and default desktop wallpaper (`assets/wallpapers/InatorTuxDesktopWallpaper.png`).
- **Reasoning:** Approved by the repository owner prior to M10 to establish final distribution branding across docs and desktop integration.

### D-02 — Package manager design (source-based vs. binary)
- **Status:** closed (owner-approved prior to M3).
- **Decision:** Hybrid — declarative source recipes in `config/recipes/ch8/*.recipe` executed by a uniform recipe runner (`scripts/build/run-recipe.sh`) for M3, extensible to produce signed binary packages in M8.
- **Reasoning:** Keeps every base-system package reproducible and auditable from source in M3 while providing a clean metadata boundary (`PKG_NAME`, `PKG_VERSION`, `PKG_TARBALL`, `PKG_SRCDIR`, `pkg_build`, `pkg_check`, `pkg_install`) for M8's signed package archive ecosystem.

### D-03 — Init system
- **Status:** closed (owner-approved prior to M3).
- **Decision:** `systemd` (LFS 13.1 `stable-systemd` target, as outlined in `VISION.md`).
- **Reasoning:** Matches `VISION.md` and `config/versions.env` (`LFS_VARIANT="systemd"`, `SYSTEMD_VERSION="261.2"`).

### D-08 — VM shared folder mechanism and host path
- **Status:** closed (decided in M1).
- **Decision:** Use QEMU's built-in `virtio-9p` (`-virtfs local,path=<repo>,mount_tag=lfs-repo,security_model=none,readonly=on`) sharing the repository root read-only.
- **Reasoning:** `virtiofsd` is not installed on the host, while `qemu-full` includes `virtio-9p` out of the box with no extra daemon. Mounting the single documented shared folder `readonly=on` enforces `DEV-ENVIRONMENT.md` ("one, read-only from the VM, for passing scripts in") and guarantees the host filesystem is not writable from the VM.

### D-09 — Live ISO for M1 UEFI boot verification
- **Status:** closed (decided in M1).
- **Decision:** Use Alpine Linux `alpine-virt` (`x86_64`) ISO cached under `~/lfs-work/sources/` for M1 UEFI/OVMF boot verification.
- **Reasoning:** `alpine-virt` is minimal (~60 MB), supports UEFI (OVMF), `virtio-9p`, `virtio-net`, and `ttyS0` serial console out of the box. For M2 (which needs a glibc toolchain build host), we will evaluate installing a glibc environment onto the VM disk or using an Arch/Debian ISO in a separate M2 decision.

### D-10 — VM networking, display default, and RAM allocation
- **Status:** closed (decided in M1).
- **Decision:**
  - Use QEMU user-mode SLIRP networking (`-netdev user,id=net0 -device virtio-net-pci,netdev=net0`, with optional `hostfwd=tcp:127.0.0.1:<port>-:22` for M5 SSH).
  - Attach `-device virtio-gpu-pci` and `-serial mon:stdio`, defaulting to `-display none` for headless/scripted serial tests with `--gui` enabling `-display gtk`.
  - Keep 4 vCPUs, 6 GB (`6144M`) RAM, and a 100 GB dynamically allocated `qcow2` disk as specified in `DEV-ENVIRONMENT.md`, overridable via `VM_CPUS` and `VM_RAM` if host memory is constrained.
- **Reasoning:** Matches `DEV-ENVIRONMENT.md` and `MILESTONES.md` M1 acceptance without requiring host bridge/root configuration.

### D-11 — LFS book version and isolated VM build-host strategy
- **Status:** closed (owner-approved; implemented in commits `fc61fce`, `e95c373`, `39d03fb`).
- **Decision:** Pin `LFS 13.1` (`stable-systemd`) in `config/versions.env`, use `~/lfs-work/vm/builder.qcow2` (`debian-13-nocloud-amd64.qcow2`, SHA-512 verified) as the isolated build host, and pass verified sources via read-only `~/lfs-work/vm/sources.img`.
- **Reasoning:** Satisfies LFS Chapter 2.2 GNU host requirements cleanly without modifying the Arch host or polluting the target `lfs-disk.qcow2`.

### D-12 — Target disk GPT partition layout
- **Status:** closed (owner-approved; implemented in commit `39d03fb`).
- **Decision:** Partition `lfs-disk.qcow2` (`/dev/vdb`) as GPT with `p1` 512 MiB FAT32 ESP (`LFS-EFI`), `p2` 4 GiB swap (`LFS-SWAP`), and `p3` remaining ~95.5 GiB ext4 (`LFS-ROOT`).
- **Reasoning:** Matches OVMF UEFI boot requirements (M4) and 6 GB VM RAM.

### D-06 — Sudo-equivalent policy for the base user
- **Status:** closed (owner-approved prior to M5).
- **Decision:** Use standard BLFS `sudo` with members of the `wheel` group granted privilege escalation via `/etc/sudoers` (or `/etc/sudoers.d/wheel`), creating a non-root base user (`lfsuser` in `wheel`).
- **Reasoning:** Matches standard Linux/BLFS conventions, works cleanly with future M6–M8 desktop and package-management tooling, and enforces least privilege compared to direct root sessions.

### D-13 — Default desktop environment & display manager (KDE Plasma 6 + SDDM)
- **Status:** closed (owner-approved; supersedes D-04 for distribution desktop).
- **Decision:** Use **KDE Plasma 6** (with **KWin**, **SDDM** display manager, **Konsole**, and **Dolphin**) built from BLFS `13.1-systemd` (`Qt 6` + `KDE Frameworks 6` + `Plasma 6`) as Inator's default desktop environment, replacing the custom Labwc/`lfs-desktop` rice.
- **Reasoning:** Explicitly requested by the repository owner as the complete default desktop environment for Inator.

---

## Superseded

### D-04 — Desktop compositor (Superseded by D-13)
- **Status:** superseded by **D-13**.
- **Decision:** Use **Labwc** (a `wlroots`-based stacking/floating Wayland compositor) for M6, with `seatd` + `libinput` + Mesa/Wayland graphics stack and upstream terminal + launcher packages.
- **Reasoning:** Originally chosen for M6/M7 lightweight Wayland shell; superseded by owner decision **D-13** to ship full KDE Plasma 6 + SDDM.
