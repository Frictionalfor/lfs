<p align="center">
  <img src="assets/banners/inator-hero.svg" alt="Inator OS Animated Banner" width="900">
</p>

<p align="center">
  <img src="assets/logos/InatorTuxLogo.png" alt="Inator logo" width="200">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Arch-x86__64-38bdf8?style=for-the-badge&logo=linux&logoColor=white" alt="x86_64">
  <img src="https://img.shields.io/badge/LFS-13.1--systemd-c084fc?style=for-the-badge" alt="LFS 13.1">
  <img src="https://img.shields.io/badge/Desktop-KDE%20Plasma%206-1d99f3?style=for-the-badge&logo=kde&logoColor=white" alt="KDE Plasma 6">
  <img src="https://img.shields.io/badge/Package%20Manager-inv%20(Ed25519)-22c55e?style=for-the-badge" alt="inv">
  <img src="https://github.com/Frictionalfor/lfs/actions/workflows/ci.yml/badge.svg" alt="CI Status">
</p>

# Inator

**Inator** is an `x86_64` Linux distribution built from scratch on [Linux From Scratch](https://www.linuxfromscratch.org/) (`13.1-systemd`) and [Beyond Linux From Scratch](https://www.linuxfromscratch.org/blfs/) (`13.1-systemd`), featuring **KDE Plasma 6 + SDDM** (`D-13`), the **Inventory (`inv`)** Ed25519-signed package manager, a UEFI live/installer/recovery ISO, and an upcoming audited AI assistant.

<p align="center">
  <img src="assets/banners/inator-terminal.svg" alt="Inator Terminal Showcase" width="820">
</p>

## Wallpaper

<p align="center">
  <img src="assets/wallpapers/InatorTuxDesktopWallpaper.png" alt="Inator default desktop wallpaper" width="600">
</p>

Default black desktop wallpaper featuring the Inator penguin mascot centered-left with the `INATOR` wordmark to its right.

## Highlights

- **Built 100% from Source:** Cross-toolchain, `GCC 16.2.0`, `Glibc 2.44`, `Linux 7.1.8`, `systemd 261.2`, `GRUB 2.14`, `OpenSSH`, `sudo`, `LLVM/Clang 22.1.8`, `Rust 1.97.1`, `Node.js 24.19.0`, `Qt 6.11.2`, `KDE Frameworks 6.29.0`, `Plasma 6.7.4`, and `SDDM 0.21.0`.
- **Everyday Apps Included:** `Mozilla Firefox 162.0`, `Neovim 0.13.0`, `Dolphin`, `Konsole`, `Evince`, `ePDFView`, `Gnumeric 1.12.61`, `Xarchiver`, `imv`, `PipeWire` + `WirePlumber`, and `htop`.
- **Inventory (`inv`) Package Manager:** Native `.lfspkg` packaging with Ed25519 signatures, atomic upgrades with rollback, SHA-256 verification (`inv check`), and HTTP repo server (`inv serve`).
- **UEFI Live / Installer / Recovery ISO:** Bootable SquashFS + OverlayFS ISO (`lfs-install`, `lfs-recover`) verified under QEMU/OVMF.

## Documentation

| Document | Purpose |
|---|---|
| [docs/USER-GUIDE.md](docs/USER-GUIDE.md) | Complete Inator user guide: booting, KDE Plasma 6 + SDDM, apps, and `inv` package manager |
| [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) | What can fail (host, VM, build recipes, `inv`, KDE/SDDM, CI) and how to fix it |
| [AGENT.md](AGENT.md) | Repository workflow, attribution, safety, and branch rules for AI agents |
| [docs/VISION.md](docs/VISION.md) | What Inator is building and why |
| [docs/MILESTONES.md](docs/MILESTONES.md) | M0–M10 acceptance criteria |
| [docs/AI-ASSISTANT.md](docs/AI-ASSISTANT.md) | Design of the assistant and its permission model |
| [docs/DEV-ENVIRONMENT.md](docs/DEV-ENVIRONMENT.md) | Host and VM setup (`VM_CPUS`, `~/lfs-work`) |
| [docs/DECISIONS.md](docs/DECISIONS.md) | Settled and open architectural decisions |
| [docs/JOURNAL.md](docs/JOURNAL.md) | Dated log of commands run, failures, fixes, and results |

## References & Upstream Documentation Used

| Reference | Scope in Inator | URL |
|---|---|---|
| Linux From Scratch (`13.1-systemd`) | Cross-toolchain, temporary tools, Chapter 8–9 base OS (`GCC 16.2.0`, `Glibc 2.44`, `Linux 7.1.8`, `systemd 261.2`, `GRUB 2.14`) | https://www.linuxfromscratch.org/lfs/view/13.1-systemd/ |
| Beyond Linux From Scratch (`13.1-systemd`) | Networking/SSH/sudo (`curl`, `openssh`, `sudo`), Mesa/Xorg/Wayland, and everyday desktop & app recipes | https://www.linuxfromscratch.org/blfs/view/13.1-systemd/ |
| KDE Plasma 6, KF6, Qt 6 & SDDM (BLFS) | Default desktop environment (`D-13`: `Qt 6.11.2`, `KF6 6.29.0`, `Plasma 6.7.4`, `SDDM 0.21.0`) | https://www.linuxfromscratch.org/blfs/view/13.1-systemd/kde/kde.html |
| `Nadir-Alishly/kde-plasma-rice` | Custom Plasma style (`ROUNDED-COLOR-OPAQUE-CUSTOM`) & Aurorae decoration (`Sweet-Dark-transparent-Custom`) | https://github.com/Nadir-Alishly/kde-plasma-rice |
| freedesktop.org Desktop & D-Bus Specs | `.desktop` entries, D-Bus notifications, XDG base dirs & MIME associations | https://specifications.freedesktop.org/ |
| TianoCore EDK2 / OVMF & QEMU | Isolated `x86_64` UEFI virtual machine firmware (`OVMF_CODE.4m.fd` / `OVMF_VARS.4m.fd`), `virtio-9p`, `virtio-gpu` | https://www.qemu.org/docs/master/ |

<details>
<summary><strong>Quick Start &amp; Repository Layout (click to expand)</strong></summary>

```text
assets/        Inator brand assets (animated SVG banners, logos, default wallpaper)
config/        pinned versions (*-versions.env), recipes, kernel fragment, KDE themes & defaults
docs/          user guide, troubleshooting, design, decisions, milestones, journal
pkg/           Inventory (inv / lfspkg) Ed25519-signed package manager
installer/     M9 live/recovery installer (lfs-install, lfs-recover)
scripts/       reproducible host, VM, and build scripts (01..23, run-m2..m9)
tests/         automated acceptance (m1..m9) and CI validation suite (tests/ci/)
.github/       GitHub Actions CI + CodeQL security scanning
```

```bash
# Host check & VM setup
./scripts/host/check.sh && ./scripts/vm/create.sh

# Boot Inator in QEMU GUI mode
./scripts/vm/run.sh --disk ~/lfs-work/vm/lfs-disk.qcow2 --ssh-port 2222 --gui
```

</details>
