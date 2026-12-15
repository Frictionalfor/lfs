# Inator Development Environment

## Host

- Arch Linux (current machine).
- Packages: `qemu-full`, `edk2-ovmf`, `libvirt` (optional), `git`, `wget`, `rsync`, `bison`, `gawk`,
  `texinfo`, `m4`, `make`, `python`, `parted`, `xorriso`, `dosfstools`, `e2fsprogs`.
- For building and testing the native C++20 `inator-ai` assistant (`assistant/`): `g++` (C++20),
  `openssl` (`libcrypto` dev headers), and `Qt6Widgets` + `cmake` (for `inator-ai-gui`).
- The exact list is kept in `scripts/host/packages.txt` and checked by `scripts/host/check.sh`
  (added in M1).

## Virtual machine

| Setting | Value | Notes |
|---|---|---|
| CPU | 4 vCPUs | Default; override with `VM_CPUS=6` on 8-thread hosts for heavy builds (`nodejs`, `qt6`, `kde`) |
| RAM | 6 GB | |
| Disk | 100 GB, dynamically allocated (qcow2) | |
| Firmware | UEFI, OVMF | Required for the GRUB and boot path we target |
| Architecture | x86_64 | |
| Acceleration | KVM | |
| Display | virtio-gpu, serial console for scripted tests | |

The VM is the only place Inator build artifacts are installed. The host stays clean.

## Layout

```
~/lfs-work/                 outside the repo, large and disposable
  sources/                  verified LFS and BLFS tarballs + live ISO cache
  host-tools/               optional unprivileged host test clients (e.g. OpenSSH client when host ssh is absent)
  build/                    host-side staging trees (if any)
  iso/                      M9 bootable live/installer/recovery ISO and SHA-256 checksum
  vm/                       target/builder qcow2 disks, OVMF vars, and sources.img
```

The repo holds scripts and config only. Nothing large is committed.

## Access

- Host to VM: key-authenticated SSH on a forwarded port via `scripts/vm/run.sh --ssh-port <port>` (configured in M5 for `lfsuser` with `sudo`; serial console on `ttyS0` remains available).
- Shared folder: one (`virtio-9p`, `readonly=on`), for passing repo scripts/configs into the VM. Writes back go through explicit copy steps recorded in the journal.

## Git

- Default branch: `main`.
- One branch per milestone (`m1-build-env`, `m2-toolchain`, ...). Open a GitHub Pull Request and merge to `main` when acceptance passes.
- Commit messages name the milestone and the acceptance item they address.
