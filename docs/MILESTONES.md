# Milestones

Each milestone has an objective, deliverables, and acceptance criteria. A milestone is done only
when every acceptance criterion passes and the result is recorded in `JOURNAL.md`.

Status key: `[ ]` not started, `[~]` in progress, `[x]` done.

---

## M0 — Project foundation `[~]`

**Objective:** Repository, documentation, and decisions needed before any build work.

**Deliverables**
- Repository with README, VISION, MILESTONES, AI-ASSISTANT, DEV-ENVIRONMENT, DECISIONS, JOURNAL.
- Open decisions listed in `DECISIONS.md` with a target milestone for each.

**Acceptance**
- [ ] A new contributor can read `README.md` and know what the project is, what is decided, and what is not.
- [ ] Every open decision has an owner and the milestone by which it must be closed.
- [ ] `DECISIONS.md` contains the package-manager decision (required before M3).

---

## M1 — Isolated build environment `[x]`

**Objective:** A reproducible VM in which all build work happens.

**Deliverables**
- `scripts/vm/create.sh` — creates the VM disk, UEFI firmware vars, and QEMU command line.
- `scripts/vm/run.sh` — launches the VM.
- A host-side build directory layout, with sources cached outside the repo.
- Host tools installed per `DEV-ENVIRONMENT.md`.

**Acceptance**
- [x] `create.sh` run twice on a clean host produces equivalent VMs; no manual steps.
- [x] The VM boots from a live ISO (any minimal Linux image) under OVMF (UEFI).
- [x] The VM has 4 vCPUs, 6 GB RAM, and a dynamically allocated 100 GB disk (or values recorded in `DECISIONS.md` if changed).
- [x] Host filesystem is not writable from the VM except through one documented shared folder.

---

## M2 — Build the toolchain `[x]`

**Objective:** Cross-toolchain and temporary tools, following the LFS chapter structure.

**Deliverables**
- One script per LFS build stage in `scripts/build/`.
- Source tarballs verified against the checksums in the LFS book for the chosen version.
- Pinned versions recorded in `config/versions.env`.

**Acceptance**
- [x] Every package in the toolchain stage builds with its LFS test suite run where the book requires it.
- [x] A compiled test program links and runs using only the new toolchain.
- [x] Rerunning the stage from scratch produces the same toolchain versions.

---

## M3 — Base operating system `[x]`

**Objective:** Build the full LFS base system inside the chroot.

**Deliverables**
- Scripts for every base-system package.
- `config/` for system files: fstab, network, locale, timezone, users, init configuration.
- Package recipe format (decided in `DECISIONS.md`, required before this milestone starts).

**Acceptance**
- [x] The base system completes without manual intervention from a clean run of the scripts.
- [x] Every package records its version and checksum in `config/versions.env`.
- [x] A chroot shell opens, runs `ls`, `gcc --version`, and `ldd /bin/ls` successfully.

---

## M4 — Kernel and first boot `[x]`

**Objective:** Build the kernel, install GRUB, and boot our system from its own disk.

**Deliverables**
- `config/kernel/` — kernel config with the options we need, checked into the repo.
- `scripts/build/kernel.sh` and `scripts/build/bootloader.sh`.
- A disk image produced by script.

**Acceptance (concrete test, automated where possible)**
- [x] `scripts/vm/run.sh --disk <image>` boots under OVMF through GRUB into our kernel.
- [x] Our init reaches a login prompt on the serial console.
- [x] Kernel version, init version, and GRUB version printed at boot match `config/versions.env`.
- [x] The whole image is reproducible: rebuilding from scripts yields the same package set and config.

---

## M5 — Fully functional system `[x]`

**Objective:** Networking, services, and users work. The system is usable from the console.

**Deliverables**
- Networking configured and persistent across boots.
- Services started and supervised by the init system.
- Non-root user with sudo-equivalent policy decided in `DECISIONS.md`.
- BLFS packages needed for daily console use (ssh server, package tools, editor, etc.).

**Acceptance**
- [x] VM gets an address via DHCP on boot and reaches the internet.
- [x] SSH from the host into the VM works with key authentication.
- [x] Services listed in `config/services.md` start on boot and survive a restart.
- [x] A test script exercises every item in `tests/acceptance-m5.sh` and passes.

---

## M6 — Graphical environment `[x]`

**Objective:** A Wayland session on an existing compositor, started at login.

**Deliverables**
- Graphics stack from BLFS (Mesa, libinput, seatd or equivalent, fonts).
- An existing Wayland compositor (sway or another wlroots-based one) configured to start on login.
- Launcher and terminal that come from existing packages.

**Acceptance**
- [x] VM boots to a graphical session with a terminal window.
- [x] Keyboard and mouse input work inside the session.
- [x] Application launch and window switching work.

---

## M7 — Our own desktop components `[x]`

**Objective:** Replace existing desktop components with our own, one at a time.

**Deliverables** (each is a separate sub-milestone, scoped when reached)
- M7.1 Panel
- M7.2 Launcher
- M7.3 Settings application
- M7.4 Notifications
- M7.5 File manager
- M7.6 Theme system

**Acceptance (per sub-milestone)**
- [x] The component replaces the upstream one by configuration, not by patching the compositor.
- [x] The component has its own tests.
- [x] Removing it returns the system to the upstream component without breakage.

*Note:* Writing a compositor is explicitly out of scope unless a later decision in `DECISIONS.md` brings it in.

---

## M8 — Package management ecosystem `[x]`

**Objective:** Install, remove, upgrade, and roll back packages on the running system.

**Deliverables**
- Package manager (design chosen in `DECISIONS.md`).
- Package repository hosting signed packages.
- Update mechanism and rollback.

**Acceptance**
- [x] Install, remove, and upgrade work for at least 20 packages on a running system.
- [x] Every package is signed; unsigned packages are rejected.
- [x] A failed upgrade rolls back to the previous state.

---

## M9 — Installer and bootable ISO `[~]`

**Objective:** Install the system onto a disk from ISO.

**Deliverables**
- Bootable ISO built by script.
- Installer: partitioning, filesystem creation, base install, bootloader, user creation.
- Recovery tools on the ISO.

**Acceptance**
- [ ] ISO boots in QEMU/OVMF and in one physical machine recorded in `DECISIONS.md`. *(QEMU/OVMF UEFI boot verified; physical USB boot on `Lenovo 82XQ` recorded in `D-07` is not verified from automated VM tests and awaits owner hardware test.)*
- [x] Installing to a blank 100 GB disk completes and the installed system boots.
- [x] Recovery mode boots and can repair a deliberately broken bootloader.

---

## M10 — First release `[ ]`

**Objective:** A versioned, documented release others can install.

**Deliverables**
- Release notes, install guide, known-issues list.
- Versioned ISO, repository snapshot, and checksums.

**Acceptance**
- [ ] Release ISO passes all acceptance tests from M1–M9.
- [ ] Install guide has been followed end to end by someone other than its author.

---

## Assistant track (A) — runs alongside M7–M9

See [AI-ASSISTANT.md](AI-ASSISTANT.md) for design and phases. Summary:

- A1 — Read-only tools, audit log, kill switch. Starts after M5.
- A2 — Reversible changes with confirmation prompts. Starts after M8's package manager exists.
- A3 — Privileged actions with per-action approval. Starts after M9 installs a stable base.
