<p align="center">
  <img src="assets/logos/InatorTuxLogo.png" alt="Inator logo" width="200">
</p>

# Inator

**Inator** is a Linux distribution built from scratch on top of [Linux From Scratch](https://www.linuxfromscratch.org/)
(LFS) and [Beyond Linux From Scratch](https://www.linuxfromscratch.org/blfs/) (BLFS), with its own
Wayland desktop components, signed package manager, UEFI live installer/recovery system, and planned AI assistant
with controlled machine access.

**Status:** M9 ISO & installer built and verified in QEMU/OVMF — M1–M8 complete, plus UEFI bootable live/installer/recovery ISO (`~/lfs-work/iso/lfs-distro-m9.iso`), `lfs-install`, and `lfs-recover` verified against a blank 100 GB disk and broken-bootloader recovery under QEMU/OVMF (physical hardware USB boot on `Lenovo 82XQ` pending manual test in `D-07`). Decision `D-01` is now closed as **Inator**; remaining open decisions (`D-05` assistant model, `D-07` physical boot verification) are tracked in [docs/DECISIONS.md](docs/DECISIONS.md).

## Wallpaper

<p align="center">
  <img src="assets/wallpapers/InatorTuxDesktopWallpaper.png" alt="Inator default desktop wallpaper" width="600">
</p>

Default black desktop wallpaper featuring the Inator penguin mascot centered-left with the `INATOR` wordmark to its right.

## Goals

1. Build a Linux system from source and boot it under QEMU/OVMF UEFI.
2. Replace upstream components with our own implementations one layer at a time as we understand them.
3. Ship Inator's own Wayland desktop shell components, signed binary package manager, and live/recovery installer.
4. Provide an assistant that can operate the machine on the user's behalf under an explicit,
   auditable permission model (see [docs/AI-ASSISTANT.md](docs/AI-ASSISTANT.md)).

Non-goals for now: other architectures beyond `x86_64`, non-systemd init systems, or competing with general mainstream distributions.

## Documentation

| Document | Purpose |
|---|---|
| [docs/USER-GUIDE.md](docs/USER-GUIDE.md) | Complete Inator user guide: booting, desktop shortcuts, themes, widgets, apps, and `inv` package manager |
| [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) | What can fail (host, VM, build recipes, `inv`, Wayland desktop, CI) and how to fix it |
| [AGENT.md](AGENT.md) | Repository workflow, attribution, safety, and branch rules for AI agents |
| [docs/VISION.md](docs/VISION.md) | What Inator is building and why |
| [docs/MILESTONES.md](docs/MILESTONES.md) | M0–M10 acceptance criteria |
| [docs/AI-ASSISTANT.md](docs/AI-ASSISTANT.md) | Design of the assistant and its permission model |
| [docs/DEV-ENVIRONMENT.md](docs/DEV-ENVIRONMENT.md) | Host and VM setup |
| [docs/DECISIONS.md](docs/DECISIONS.md) | Settled and open architectural decisions |
| [docs/JOURNAL.md](docs/JOURNAL.md) | Dated log of commands run, failures, fixes, and results |

## References & Upstream Documentation Used

Inator builds directly on the following upstream books, specifications, and references:

| Reference | Scope in Inator | URL |
|---|---|---|
| Linux From Scratch (`13.1-systemd`) | Cross-toolchain, temporary tools, Chapter 8–9 base OS (`GCC 16.2.0`, `Glibc 2.44`, `Linux 7.1.8`, `systemd 261.2`, `GRUB 2.14`) | https://www.linuxfromscratch.org/lfs/view/13.1-systemd/ |
| Beyond Linux From Scratch (`13.1-systemd`) | Networking/SSH/sudo (`curl`, `openssh`, `sudo`), Wayland/Mesa stack, desktop & application recipes | https://www.linuxfromscratch.org/blfs/view/13.1-systemd/ |
| Wayland & `wlr-layer-shell` protocols | M6/M7 Wayland components and protocols | https://wayland.freedesktop.org/docs/html/ |
| KDE Plasma 6, KF6, Qt 6 & SDDM (BLFS) | Default desktop environment (`D-13`: `Qt 6.11.2`, `KF6 6.29.0`, `Plasma 6.7.4`, `SDDM 0.21.0`) | https://www.linuxfromscratch.org/blfs/view/13.1-systemd/kde/kde.html |
| `Nadir-Alishly/kde-plasma-rice` | Custom Plasma style (`ROUNDED-COLOR-OPAQUE-CUSTOM`) & Aurorae decoration (`Sweet-Dark-transparent-Custom`) | https://github.com/Nadir-Alishly/kde-plasma-rice |
| freedesktop.org Desktop & D-Bus Specs | `.desktop` entry parsing, `org.freedesktop.Notifications` D-Bus protocol, XDG base dirs & MIME associations | https://specifications.freedesktop.org/ |
| TianoCore EDK2 / OVMF & QEMU | Isolated `x86_64` UEFI virtual machine firmware (`OVMF_CODE.4m.fd` / `OVMF_VARS.4m.fd`), `virtio-9p`, `virtio-gpu` | https://www.qemu.org/docs/master/ |

## Repository layout

```
assets/        Inator brand assets (logos and default desktop wallpaper)
docs/          design, decisions, milestones, and dated journal
scripts/       reproducible host, VM, and build scripts
  host/        host package list (packages.txt) and check script (check.sh)
  vm/          QEMU/OVMF VM creation, launch, and builder automation
  build/       LFS/BLFS stage scripts (01..15, kernel, bootloader, run-m2..m9)
config/        versions.env, blfs-versions.env, m6/m9 versions, services.md, kernel/, system/, desktop/, recipes/
desktop/       custom M7 Wayland components (panel, launcher, settings, notifyd, files, theme) + tests
pkg/           M8 signed binary package manager (lfspkg), repo tooling, and unit tests
installer/     M9 live ISO installer (lfs-install), recovery tools (lfs-recover), and unit tests
.github/       GitHub Actions CI workflow (syntax/manifests checks + component builds/unit tests)
tests/         automated acceptance scripts (acceptance-m1.sh .. acceptance-m9.sh)
assistant/     assistant daemon, tool broker, policy (planned from A1 onward)
```

## Build & Verify (M1–M9)

- Host check & VM setup: `./scripts/host/check.sh && ./scripts/vm/create.sh`
- Isolated builder VM: `./scripts/vm/setup-builder.sh`
- Stage entrypoints: `./scripts/build/run-m2.sh` .. `./scripts/build/run-m9.sh`
- Standalone VM boot & GUI/SSH: `./scripts/vm/run.sh --disk ~/lfs-work/vm/lfs-disk.qcow2 --ssh-port 2222 --gui`
- Live ISO boot: `./scripts/vm/run.sh --disk <target.qcow2> --iso ~/lfs-work/iso/lfs-distro-m9.iso`

## Working rules

- Every build step lives in a script under version control. Nothing is done only by hand.
- Each milestone ends with its acceptance criteria checked, recorded in `docs/JOURNAL.md`.
- AI-generated commands are read before they run. Anything that ran is logged in the journal.
- Work happens in the VM. The host is not modified beyond the tools listed in
  `docs/DEV-ENVIRONMENT.md`.
