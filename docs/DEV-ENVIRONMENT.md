# Development Environment

## Host

- Arch Linux (current machine).
- Packages: `qemu-full`, `edk2-ovmf`, `libvirt` (optional), `git`, `wget`, `rsync`, `bison`, `gawk`,
  `texinfo`, `m4`, `make`, `python`, `parted`, `xorriso`, `dosfstools`, `e2fsprogs`.
- The exact list is kept in `scripts/host/packages.txt` and checked by `scripts/host/check.sh`
  (added in M1).

## Virtual machine

| Setting | Value | Notes |
|---|---|---|
| CPU | 4 vCPUs | Adjust in `scripts/vm/create.sh` if the host has fewer cores |
| RAM | 6 GB | |
| Disk | 100 GB, dynamically allocated (qcow2) | |
| Firmware | UEFI, OVMF | Required for the GRUB and boot path we target |
| Architecture | x86_64 | |
| Acceleration | KVM | |
| Display | virtio-gpu, serial console for scripted tests | |

The VM is the only place build artifacts are installed. The host stays clean.

## Layout

```
~/lfs-work/                 outside the repo, large and disposable
  sources/                  downloaded tarballs, checked against checksums
  build/                    build trees
  vm/                       disk images and OVMF vars
```

The repo holds scripts and config only. Nothing large is committed.

## Access

- Host to VM: SSH on a forwarded port (set up in M5; before that, the serial console).
- Shared folder: one, read-only from the VM, for passing scripts in. Writes back go through
  explicit copy steps recorded in the journal.

## Git

- Default branch: `main`.
- One branch per milestone (`m1-build-env`, `m2-toolchain`, ...). Merge when acceptance passes.
- Commit messages name the milestone and the acceptance item they address.
