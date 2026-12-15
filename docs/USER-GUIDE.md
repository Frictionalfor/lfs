# Inator User Guide

**Inator** is an `x86_64` Linux distribution built from scratch on **Linux From Scratch (LFS)** and **Beyond Linux From Scratch (BLFS)**, featuring **KDE Plasma 6** (`KWin` + `SDDM`, `D-13`) styled with `ROUNDED-COLOR-OPAQUE-CUSTOM` and `Sweet-Dark-transparent-Custom` alongside **Inator** branding, and **Inventory (`inv`)**, an Ed25519-signed package manager.

---

## 1. Quick Start (Running Inator in QEMU)

### Host Prerequisites
Verify that your host has QEMU, OVMF (UEFI firmware), KVM, and build tools installed:

```bash
./scripts/host/check.sh
```

Needed host packages are listed in `scripts/host/packages.txt` (do not run `sudo` blindly if anything is missing; install only the missing packages for your host distro).

### Booting the VM
Create the VM disk and OVMF variable store (idempotent — safe to re-run):

```bash
./scripts/vm/create.sh
```

Launch the VM from the created disk and UEFI firmware:

```bash
./scripts/vm/run.sh
```

> **Tip:** To exit a serial-console QEMU session cleanly, press `Ctrl+A` followed by `X`.

---

## 2. Desktop Environment (KDE Plasma 6 + SDDM)

Per Decision `D-13`, Inator boots into **SDDM** (`sddm.service`) and launches **KDE Plasma 6.7.4** (`KWin`, `Konsole`, `Dolphin`) on `Qt 6.11.2` and `KDE Frameworks 6.29.0`:

- **Default Wallpaper & Logo:** `/usr/share/wallpapers/Inator/contents/images/2720x1530.png` (`InatorTuxDesktopWallpaper.png`) and `/usr/share/pixmaps/inator-logo.png` (`InatorTuxLogo.png`).
- **Plasma Style & Window Decorations:** `ROUNDED-COLOR-OPAQUE-CUSTOM` + `Sweet-Dark-transparent-Custom` (Aurorae) with `BreezeDark` global scheme.
- **Layout (`config/kde/defaults/plasma-org.kde.plasma.desktop-appletsrc`):**
  - Top floating panel (`30px`): Application Launcher (Kickoff), Global Menu, Digital Clock, Pager (4 virtual desktops), System Tray.
  - Bottom auto-hide floating dock (`60px`): Icons-Only Task Manager pinned to Firefox, Dolphin, Konsole, System Settings, Evince, and Gnumeric.
- **Core KDE Shortcuts:** `Super` (Launcher), `Alt + Tab` (Window Switcher), `Alt + F4` (Close), `Ctrl + Alt + T` / `Konsole` (Terminal), `Super + E` (`Dolphin`).

---

## 3. Themes, Wallpapers & Widgets

### Switching Themes (`lfs-theme`)
Inator ships with three declarative theme presets in `/usr/share/lfs-desktop/themes/`:
- `midnight` (dark slate/indigo)
- `daylight` (light theme)
- `amber` (warm dark amber)

```bash
lfs-theme list                  # List available presets
lfs-theme current               # Show the currently active theme
lfs-theme apply midnight        # Apply a preset to Labwc, foot, and desktop apps
lfs-theme reset                 # Reset to upstream M6 defaults
```

### Changing Wallpaper
```bash
lfs-theme wallpaper list        # List installed wallpapers
lfs-theme wallpaper next        # Cycle to the next wallpaper
lfs-theme wallpaper /path/to/image.png
```

### Toggling Desktop Widgets
```bash
lfs-toggle-widgets              # Start or stop lfs-widgets (also bound to Super + W)
```

---

## 4. Included Applications

| Category | Application | Command / Notes |
| :--- | :--- | :--- |
| **Terminal** | `foot` | Wayland-native terminal (`Super + Return`) |
| **Browser** | Firefox | `firefox` (`Super + B`) |
| **Editor** | Neovim | `nvim` |
| **File Manager** | `lfs-files` | Lightweight Wayland file manager (`Super + E` / `Super + F`) |
| **Document / PDF Viewer** | Evince, ePDFView, `lfs-docview` | PDF and document viewing |
| **Spreadsheet** | Gnumeric | `gnumeric` |
| **Archive Manager** | Xarchiver | `xarchiver` (+ `7zip`, `zip`, `unzip`) |
| **Image Viewer** | `imv` | Wayland image viewer |
| **System Monitor** | `htop` | Interactive process viewer |
| **Screenshots & Clipboard** | `grim`, `wl-clipboard` | `wl-copy` / `wl-paste` |
| **Audio** | PipeWire + WirePlumber | PulseAudio compatibility enabled |

---

## 5. Package Manager: `inv` (Inventory)

**`inv`** is Inator's native package manager (`lfspkg` is kept as a compatibility symlink to `inv`). All packages (`.lfspkg`) and repository indexes (`repo.json`) are verified with **Ed25519** signatures.

### Everyday Commands

```bash
# Sync repository metadata
inv update
inv update --repo http://127.0.0.1:8088

# Install packages (from repo or local .lfspkg file)
inv install <package>
inv install --overwrite <package>       # Adopt pre-existing unowned files

# Upgrade one or all installed packages (atomic with rollback)
inv upgrade
inv upgrade <package>

# Remove a package
inv remove <package>
inv remove --force <package>            # Ignore reverse dependencies

# Query packages
inv list                                # List installed packages
inv list --available                    # List available repo packages
inv info <package>                      # Show manifest or DB info

# Verify integrity & history
inv verify <file.lfspkg>                # Verify signature against trusted keys
inv check [package]                     # Verify installed files against SHA-256 hashes
inv history                             # Show transaction history
```

All commands that operate on the system root accept `--root <dir>` (default `/`) and `--json` on `list` / `history`.

### Creating & Serving Packages (Maintainers)

```bash
inv keygen --priv priv.pem --pub pub.pem
inv pack --stage /tmp/stage --name myapp --version 1.0.0 --priv-key priv.pem
inv repo-index /srv/repo --priv-key priv.pem --sign-missing
inv serve /srv/repo --bind 127.0.0.1 --port 8088
```

---

## 6. Building Inator from Source

The full build pipeline is split into milestone scripts under `scripts/build/`:

| Stage | Script | Purpose |
| :--- | :--- | :--- |
| M2 | `scripts/build/run-m2.sh` | Cross-toolchain + temporary tools |
| M3 | `scripts/build/run-m3.sh` | Base LFS system inside chroot |
| M4 | `scripts/build/run-m4.sh` | Linux kernel, GRUB, first serial boot |
| M5 | `scripts/build/run-m5.sh` | BLFS networking, Python, OpenSSL, tools |
| M6 | `scripts/build/run-m6.sh` | Wayland, Mesa, Seatd, Labwc, `foot`, `lfs-desktop` |
| M7 | `scripts/build/run-m7.sh` | Desktop apps, theme system, notification daemon |
| M8 | `scripts/build/run-m8.sh` | `inv` (`lfspkg`) package manager + signed repo tests |
| M9 | `scripts/build/run-m9.sh` | Live rootfs preparation + bootable ISO (`15-build-iso.sh`) |
| Apps A | `16-fetch-apps-a.sh` / `17-build-apps-a.sh` | CMake, Lua, PipeWire, WirePlumber, Neovim, Swaybg |
| Apps B1 | `18-fetch-apps-b1.sh` / `19-build-apps-b1.sh` | Xorg libs, GTK3, Poppler, Evince, ePDFView, Xarchiver, imv |
| Apps B2 | `20-fetch-apps-b2.sh` / `21-build-apps-b2.sh` | LLVM, Rust, Node.js, librsvg, Firefox, Gnumeric, `inv` |
| KDE Plasma 6 | `22-fetch-kde.sh` / `23-build-kde.sh` | Qt 6.11.2, polkit, boost, vulkan, KF6 6.29.0, Plasma 6.7.4, SDDM, Konsole, Dolphin |
| AI Assistant | `24-install-assistant.sh` | Native C++20 `inator-ai`, Qt 6 `inator-ai-gui`, `Meta+A` shortcut, KWin ricing |

Inside the builder VM, commands can be run safely with:

```bash
./scripts/vm/exec-builder.sh "bash /mnt/repo/scripts/build/<script>.sh"
```

---

## 7. Inator AI Assistant (`inator-ai`)

Inator ships a native **C++20** policy-gated, SHA-256 hash-audited AI assistant inspired by Veda's Desktop/Agentic Mode:

- **Launch GUI (`Meta+A` / `Super+A`):** `inator-ai gui` opens the Qt 6 Desktop/Agentic Mode window (`Ctrl+Shift+A` toggles full-screen Agentic Mode) with a **Settings** tab for API key (`0600` in `~/.config/inator-assistant/secrets.env`), backend (`offline`/`ollama`/`openai`/`anthropic`), model, endpoint URL, and wake word.
- **CLI Commands:** `inator-ai ask "..."`, `inator-ai chat`, `inator-ai settings --show`, `inator-ai audit verify`, `inator-ai kill` / `unkill`.

---

## 8. Related Documentation
- [Troubleshooting & Recovery Guide](TROUBLESHOOTING.md) — what can fail and how to fix it
- [Development Environment](DEV-ENVIRONMENT.md) — host setup and `~/lfs-work` layout
- [Milestones](MILESTONES.md) — acceptance gates M0–M9
- [Decisions](DECISIONS.md) — architectural decisions
- [Journal](JOURNAL.md) — chronological build and verification log
