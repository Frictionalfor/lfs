# Decisions

Format: each entry has a status, the decision or question, the reasoning, and the milestone by which
it must be closed. Closed decisions are never deleted; superseded ones are marked and linked to the replacement.

---

## Open

### D-01 — Project name
- **Status:** open
- **Needed by:** before the first public release (M10). Working name is a placeholder.

### D-02 — Package manager design (source-based vs. binary)
- **Status:** open
- **Options:**
  - *Source-based recipes* — closer to LFS/BLFS, teaches the most, slower installs, more to build.
  - *Binary packages* — faster, familiar to users, more infrastructure (signing, repository, builds).
  - *Hybrid* — recipes that produce signed binary packages, built by our own tooling.
- **Needed by:** M3 (the recipe format is used by the base system build).

### D-03 — Init system
- **Status:** open, leaning systemd (as in VISION). Confirm before M3.
- **Options:** systemd (as planned), or a simpler init (for example, one we write later).

### D-04 — Desktop compositor
- **Status:** open, leaning sway (wlroots-based), to be confirmed at M6.

### D-05 — Assistant model: local or remote
- **Status:** open. Needed by A1 (after M5).
- **Trade-offs:** privacy and offline use vs. capability and cost. The policy layer is designed to
  work with either.

### D-06 — Sudo-equivalent policy for the base user
- **Status:** open. Needed by M5.

### D-07 — Physical hardware targets for M9
- **Status:** open. Needed by M9. At least one real machine should be named, with its hardware listed.

### D-11 — LFS book version and isolated VM build-host strategy
- **Status:** open (awaiting owner sign-off; implemented in M2 commits `fc61fce`, `e95c373`, `39d03fb`).
- **Context:** Building LFS Chapters 5–7 requires a GNU/glibc host (`gcc`, `binutils`, `gawk`, `bison`, `coreutils`, `bash`, `texinfo`), which `alpine-virt` (musl/BusyBox) does not satisfy cleanly. To keep the target `lfs-disk.qcow2` purely LFS and avoid modifying the Arch host, M2 pinned `LFS 13.1` (`stable-systemd`) in `config/versions.env`, uses a separate Debian 13 (`debian-13-nocloud-amd64.qcow2`, SHA-512 verified) builder disk (`~/lfs-work/vm/builder.qcow2`), and passes verified host-cached tarballs into the VM via a read-only ext4 image (`~/lfs-work/vm/sources.img`).
- **Options:**
  - *Keep Debian 13 `builder.qcow2` + `sources.img` + LFS 13.1 systemd* (recommended; already built and verified in M2).
  - *Alternative:* use an Arch Linux cloud/ISO build host or a different LFS version.

### D-12 — Target disk GPT partition layout
- **Status:** open (awaiting owner sign-off; implemented in M2 commit `39d03fb`).
- **Context:** `scripts/build/02-prepare-disk.sh` partitions `lfs-disk.qcow2` (`/dev/vdb`) as GPT with: `p1` 512 MiB FAT32 ESP (`LFS-EFI`, `/boot/efi`), `p2` 4 GiB Linux swap (`LFS-SWAP`), and `p3` remaining ~95.5 GiB ext4 (`LFS-ROOT`, `/`).
- **Options:**
  - *Keep 512 MiB ESP + 4 GiB swap + ~95.5 GiB ext4 root* (matches 6 GB VM RAM and UEFI/GRUB requirements for M4).
  - *Alternative:* adjust partition sizes or omit swap.

---

## Closed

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

---

## Superseded

*None yet.*
