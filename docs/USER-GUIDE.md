# Inator User Guide

**Inator** is an `x86_64` Linux distribution built from scratch on **Linux From Scratch (LFS)** and **Beyond Linux From Scratch (BLFS)**, featuring a **Labwc** Wayland desktop, **Material You** desktop widgets (`lfs-widgets`), and **Inventory (`inv`)**, an Ed25519-signed package manager.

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

## 2. Desktop Environment & Keybindings

Inator uses **Labwc** (a lightweight Wayland stacking compositor) with server-side decorations, rounded corners (`cornerRadius=8`), window shadows, and a 6px window gap (`config/desktop/labwc/rc.xml`).

On session start (`config/desktop/labwc/autostart`), Labwc launches:
- `swaybg` with the Inator default wallpaper (`/usr/share/lfs-desktop/wallpapers/inator-default.png`)
- `lfs-panel` (top bar with `Apps` menu, active windows, RAM/IP/clock status pill)
- `lfs-notifyd` (desktop notification daemon)
- `lfs-widgets` (Material You floating dashboard cards: clock/vitals, activity heatmap, and spectrum bars)

### Keyboard Shortcuts

| Shortcut | Action | Command |
| :--- | :--- | :--- |
| `Super + Return` / `Alt + Return` | Open terminal | `foot` |
| `Super + D` / `Alt + F2` | Open application launcher | `lfs-open-launcher` |
| `Super + E` / `Super + F` | Open file manager | `lfs-files` |
| `Super + B` | Open web browser (Firefox) | `lfs-open-app browser` |
| `Super + S` | Open desktop settings | `lfs-settings` |
| `Super + W` | Toggle Material You widgets | `lfs-toggle-widgets` |
| `Print` | Take screenshot | `lfs-open-app screenshot` |
| `Super + Left` / `Super + Right` | Snap window left / right | `SnapToEdge` |
| `Super + Up` | Maximize / restore window | `ToggleMaximize` |
| `Alt + Tab` / `Alt + Shift + Tab` | Cycle open windows | `NextWindow` / `PreviousWindow` |
| `Alt + F4` | Close focused window | `Close` |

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

Inside the builder VM, commands can be run safely with:

```bash
./scripts/vm/exec-builder.sh "bash /mnt/repo/scripts/build/<script>.sh"
```

---

## 7. Related Documentation
- [Troubleshooting & Recovery Guide](TROUBLESHOOTING.md) — what can fail and how to fix it
- [Development Environment](DEV-ENVIRONMENT.md) — host setup and `~/lfs-work` layout
- [Milestones](MILESTONES.md) — acceptance gates M0–M9
- [Decisions](DECISIONS.md) — architectural decisions
- [Journal](JOURNAL.md) — chronological build and verification log
