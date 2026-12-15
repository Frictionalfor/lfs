<p align="center">
  <img src="assets/logos/InatorTuxLogo.png" alt="Inator logo" width="200">
</p>

# Inator

[![CI](https://github.com/Frictionalfor/lfs/actions/workflows/ci.yml/badge.svg)](https://github.com/Frictionalfor/lfs/actions/workflows/ci.yml)
[![CodeQL](https://github.com/Frictionalfor/lfs/actions/workflows/codeql.yml/badge.svg)](https://github.com/Frictionalfor/lfs/actions/workflows/codeql.yml)

`x86_64` Linux distribution built from source on [Linux From Scratch 13.1 (systemd)](https://www.linuxfromscratch.org/lfs/view/13.1-systemd/) and [Beyond Linux From Scratch 13.1](https://www.linuxfromscratch.org/blfs/view/13.1-systemd/).

Ships with `Linux 7.1.8`, `systemd 261.2`, `GRUB 2.14`, **KDE Plasma 6 + SDDM** (`D-13`), the **`inv`** Ed25519-signed package manager, and a UEFI live/installer/recovery ISO.

<p align="center">
  <img src="assets/banners/inator-ascii-fall.svg" alt="Inator colorful falling ASCII penguin logo" width="860">
</p>

<p align="center">
  <img src="assets/banners/inator-terminal.svg" alt="Inator split-pane workstation preview" width="860">
</p>

## Architecture

<p align="center">
  <img src="assets/banners/inator-architecture.svg" alt="Inator Boot to Desktop Animated Architecture" width="860">
</p>

## Wallpaper

<p align="center">
  <img src="assets/wallpapers/InatorTuxDesktopWallpaper.png" alt="Inator default desktop wallpaper" width="600">
</p>

Default black desktop wallpaper featuring the Inator penguin mascot centered-left with the `INATOR` wordmark to its right.

## Documentation

| Document | Purpose |
|---|---|
| [docs/USER-GUIDE.md](docs/USER-GUIDE.md) | Booting, KDE Plasma 6 + SDDM, included apps, and `inv` CLI |
| [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) | Common host, VM, build, `inv`, KDE/SDDM, and CI fixes |
| [AGENT.md](AGENT.md) | Repository workflow, attribution, safety, and branch rules |
| [docs/VISION.md](docs/VISION.md) | Project goals and principles |
| [docs/MILESTONES.md](docs/MILESTONES.md) | M0–M10 acceptance criteria |
| [docs/AI-ASSISTANT.md](docs/AI-ASSISTANT.md) | Assistant design and permission model |
| [docs/DEV-ENVIRONMENT.md](docs/DEV-ENVIRONMENT.md) | Host and VM setup (`VM_CPUS`, `~/lfs-work`) |
| [docs/DECISIONS.md](docs/DECISIONS.md) | Architectural decisions (`D-01`–`D-13`) |
| [docs/JOURNAL.md](docs/JOURNAL.md) | Dated build, test, and verification log |
| [docs/AI-ARCHITECTURE.md](docs/AI-ARCHITECTURE.md) | Native C++20 `inator-ai` broker, policy, and Qt 6 GUI design |
| [docs/CLI-REFERENCE.md](docs/CLI-REFERENCE.md) | `inator-ai` and `inv` CLI command reference |
| [docs/SHORTCUTS.md](docs/SHORTCUTS.md) | KDE Plasma 6, `Meta+A` Agentic Mode, and QEMU shortcuts |
| [docs/PRIVACY-AND-SECURITY.md](docs/PRIVACY-AND-SECURITY.md) | Secret isolation (`0600`), `realpath` gates, and Ed25519 trust |
| [docs/ROADMAP.md](docs/ROADMAP.md) | Post-M10 KDE Plasma 6 and Agentic Desktop roadmap |
| [docs/FAQ.md](docs/FAQ.md) | Frequently asked questions |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Branch, PR, commit trailer, and CI workflow |
| [SECURITY.md](SECURITY.md) | Security boundaries and vulnerability reporting |

## References & Upstream Documentation Used

| Reference | Scope in Inator | URL |
|---|---|---|
| Linux From Scratch (`13.1-systemd`) | Cross-toolchain, temporary tools, Chapter 8–9 base OS (`GCC 16.2.0`, `Glibc 2.44`, `Linux 7.1.8`, `systemd 261.2`, `GRUB 2.14`) | https://www.linuxfromscratch.org/lfs/view/13.1-systemd/ |
| Beyond Linux From Scratch (`13.1-systemd`) | Networking/SSH/sudo (`curl`, `openssh`, `sudo`), Mesa/Xorg/Wayland, and desktop/app recipes | https://www.linuxfromscratch.org/blfs/view/13.1-systemd/ |
| KDE Plasma 6, KF6, Qt 6 & SDDM (BLFS) | Default desktop (`D-13`: `Qt 6.11.2`, `KF6 6.29.0`, `Plasma 6.7.4`, `SDDM 0.21.0`) | https://www.linuxfromscratch.org/blfs/view/13.1-systemd/kde/kde.html |
| `Nadir-Alishly/kde-plasma-rice` | Plasma style (`ROUNDED-COLOR-OPAQUE-CUSTOM`) & Aurorae decoration (`Sweet-Dark-transparent-Custom`) | https://github.com/Nadir-Alishly/kde-plasma-rice |
| freedesktop.org Desktop & D-Bus Specs | `.desktop` entries, D-Bus notifications, XDG base dirs & MIME associations | https://specifications.freedesktop.org/ |
| TianoCore EDK2 / OVMF & QEMU | Isolated `x86_64` UEFI VM firmware (`OVMF_CODE.4m.fd` / `OVMF_VARS.4m.fd`), `virtio-9p`, `virtio-gpu` | https://www.qemu.org/docs/master/ |

## Quick Start & Repository Layout

```text
assets/        brand assets (logo, default wallpaper, animated SVG banners)
assistant/     native C++20 Inator AI Assistant (policy engine, SHA-256 audit, Qt 6 GUI, Meta+A)
config/        pinned versions (*-versions.env), recipes, kernel fragment, KDE themes & defaults
docs/          user guide, troubleshooting, design, decisions, milestones, journal
pkg/           inv (lfspkg) Ed25519-signed package manager
installer/     M9 live/recovery installer (lfs-install, lfs-recover)
scripts/       reproducible host, VM, and build scripts (01..24, run-m2..m9)
tests/         automated acceptance (m1..m9) and CI validation suite (tests/ci/)
.github/       GitHub Actions CI and CodeQL workflows
```

```bash
./scripts/host/check.sh && ./scripts/vm/create.sh
./scripts/vm/run.sh --disk ~/lfs-work/vm/lfs-disk.qcow2 --ssh-port 2222 --gui
```
