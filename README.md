# LFS Distro (working name)

A Linux distribution built from scratch on top of [Linux From Scratch](https://www.linuxfromscratch.org/)
(LFS) and [Beyond Linux From Scratch](https://www.linuxfromscratch.org/blfs/) (BLFS), with its own
desktop, package management, and a built-in AI assistant with controlled machine access.

**Status:** M7 complete — M1–M7 built and verified under QEMU/OVMF (LFS 13.1 `systemd`, Linux `7.1.8`, GRUB `2.14` UEFI, networking/SSH/`sudo`, `Labwc` + `Mesa` + `seatd` Wayland session, plus our own `desktop/` suite: `lfs-panel`, `lfs-launcher`, `lfs-settings`, `lfs-notifyd`, `lfs-files`, `lfs-theme`). The final project name (`D-01`) is still open.

## Goals

1. Build a Linux system ourselves and boot it under QEMU/OVMF.
2. Replace the parts we don't understand yet, one component at a time.
3. Ship our own desktop, package manager, and installer.
4. Provide an assistant that can operate the machine on the user's behalf, under an explicit,
   auditable permission model (see [docs/AI-ASSISTANT.md](docs/AI-ASSISTANT.md)).

Non-goals for now: other architectures, other init systems, or competing with mainstream distros.

## Documentation

| Document | Purpose |
|---|---|
| [docs/VISION.md](docs/VISION.md) | What we are building and why |
| [docs/MILESTONES.md](docs/MILESTONES.md) | M0–M10 with acceptance criteria |
| [docs/AI-ASSISTANT.md](docs/AI-ASSISTANT.md) | Design of the assistant and its permission model |
| [docs/DEV-ENVIRONMENT.md](docs/DEV-ENVIRONMENT.md) | Host and VM setup |
| [docs/DECISIONS.md](docs/DECISIONS.md) | Decision log, including open questions |
| [docs/JOURNAL.md](docs/JOURNAL.md) | Dated log of what was actually run and what happened |

## Repository layout

```
docs/          design, decisions, milestones, and dated journal
scripts/       reproducible host, VM, and build scripts
  host/        host package list (packages.txt) and check script (check.sh)
  vm/          QEMU/OVMF VM creation, launch, and builder automation
  build/       LFS/BLFS stage scripts (01..09, kernel, bootloader, run-m2..m5)
config/        versions.env, blfs-versions.env, m6-versions.env, services.md, kernel/, system/, desktop/, recipes/
desktop/       custom M7 Wayland components (panel, launcher, settings, notifyd, files, theme) + tests
tests/         automated acceptance scripts (acceptance-m1.sh .. acceptance-m7.sh)
assistant/     assistant daemon, tool broker, policy (planned from A1 onward)
```

## Build & Verify (M1–M7)

- Host check & VM setup: `./scripts/host/check.sh && ./scripts/vm/create.sh`
- Isolated builder VM: `./scripts/vm/setup-builder.sh`
- Stage entrypoints: `./scripts/build/run-m2.sh`, `./scripts/build/run-m3.sh`, `./scripts/build/run-m4.sh`, `./scripts/build/run-m5.sh`, `./scripts/build/run-m6.sh`, `./scripts/build/run-m7.sh`
- Standalone VM boot & GUI/SSH: `./scripts/vm/run.sh --disk ~/lfs-work/vm/lfs-disk.qcow2 --ssh-port 2222 --gui`

## Working rules

- Every build step lives in a script under version control. Nothing is done only by hand.
- Each milestone ends with its acceptance criteria checked, recorded in `docs/JOURNAL.md`.
- AI-generated commands are read before they run. Anything that ran is logged in the journal.
- Work happens in the VM. The host is not modified beyond the tools listed in
  `docs/DEV-ENVIRONMENT.md`.
