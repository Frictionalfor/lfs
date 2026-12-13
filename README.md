# LFS Distro (working name)

A Linux distribution built from scratch on top of [Linux From Scratch](https://www.linuxfromscratch.org/)
(LFS) and [Beyond Linux From Scratch](https://www.linuxfromscratch.org/blfs/) (BLFS), with its own
desktop, package management, and a built-in AI assistant with controlled machine access.

**Status:** M9 ISO & installer built and verified in QEMU/OVMF — M1–M8 complete, plus UEFI bootable live/installer/recovery ISO (`~/lfs-work/iso/lfs-distro-m9.iso`), `lfs-install`, and `lfs-recover` verified against a blank 100 GB disk and broken-bootloader recovery under QEMU/OVMF (physical hardware USB boot on `Lenovo 82XQ` pending manual test in `D-07`). Open decisions (`D-01` project name, `D-05` assistant model, `D-07` physical boot verification) remain tracked in [docs/DECISIONS.md](docs/DECISIONS.md).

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
