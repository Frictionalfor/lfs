# Journal

Dated record of what was actually run, what happened, and what changed. Write entries as things happen,
including failures. Commands that were run go in the entry, not only the outcome.

Entry template:

```
## YYYY-MM-DD — Milestone — short title
- Ran: `command`
- Result: what happened
- Decision or change: link to DECISIONS.md entry if any
- Next: what follows
```

---

## 2026-12-10 — M0 — Repository and documentation

- Created repository layout: README, VISION, MILESTONES, AI-ASSISTANT, DEV-ENVIRONMENT, DECISIONS, JOURNAL.
- Recorded open decisions D-01 to D-07 in DECISIONS.md.
- Added the assistant design (A-track) with a permission-tier model. Its design is in AI-ASSISTANT.md.
- Result: documentation complete for M0; M0 acceptance not yet checked off (requires review by a second reader).
- Next: close D-02 (package manager) before M3; start M1 on branch `m1-build-env`.

## 2026-12-10 — M1 — Isolated build environment setup and verification
- Ran: `git init && git add . && git commit -m "M0: repository foundation and documentation" && git checkout -b m1-build-env`
- Result: initialized `main` on top of existing `origin/main` README commit and branched `m1-build-env`.
- Ran: `chmod +x scripts/host/check.sh && ./scripts/host/check.sh`
- Result: exited 0; all 16 packages from `scripts/host/packages.txt` (`qemu-full 11.1.4-1`, `edk2-ovmf 202611-1`, etc.), `qemu-system-x86_64`, `qemu-img`, `/dev/kvm`, and `/usr/share/edk2/x64/OVMF_{CODE,VARS}.4m.fd` verified.
- Ran: `chmod +x scripts/vm/create.sh scripts/vm/run.sh && ./scripts/vm/create.sh` (twice) and `qemu-img info ~/lfs-work/vm/lfs-disk.qcow2`
- Result: exited 0 both times; created `~/lfs-work/{sources,build,vm}`, 100 GiB dynamically allocated `qcow2` (`lfs-disk.qcow2`, 196 KiB on disk), and `OVMF_VARS.4m.fd` (528 KiB), preserving both on the second run.
- Ran: `wget -O ~/lfs-work/sources/alpine-virt-3.25.0-x86_64.iso ... && sha256sum -c -`
- Result: exited 0 (`alpine-virt-3.25.0-x86_64.iso: OK`).
- Ran: `chmod +x tests/acceptance-m1.sh && ./tests/acceptance-m1.sh` (attempt 1)
- Result: failed (exit 1); `udhcpc` reported `Network is down` because `eth0` was `DOWN` before running DHCP. Fixed `tests/acceptance-m1.sh` to run `ip link set eth0 up` first.
- Ran: `./tests/acceptance-m1.sh` (attempt 2)
- Result: exited 0; verified identical `vm.conf`/`qemu-cmdline.txt` hashes across two `create.sh` runs, OVMF UEFI boot (`EFI_OK`), `CPUS=4`, `MEM_KB=6070460`, `DISK_SECTORS=209715200` (100 GiB), `virtio-net` SLIRP DHCP lease (`10.0.2.15`), and `virtio-9p` share `lfs-repo` readable (`SHARE_READ_OK`) with writes rejected (`Read-only file system`).
- Decision or change: closed D-08, D-09, D-10 in [DECISIONS.md](DECISIONS.md#closed); checked off M1 in [MILESTONES.md](MILESTONES.md#m1--isolated-build-environment-x).
- Next: merge `m1-build-env` into `main`, branch `m2-toolchain`, and start M2.

## 2026-12-10 to 2026-12-13 — M2 — Cross-toolchain and temporary tools (LFS 13.1)
- Agent: Foder (`Antigravity`, Gemini 4).
- Ran: `curl -fsSL https://www.linuxfromscratch.org/lfs/downloads/stable-systemd/` and generated `config/versions.env` from LFS 13.1 `wget-list` and `md5sums` (94 entries).
- Result: pinned `LFS_VERSION=13.1` (`systemd`), `GCC=16.2.0`, `BINUTILS=2.47`, `GLIBC=2.44`, `LINUX=7.1.8`, `GRUB=2.14`, `SYSTEMD=261.2`, and all 94 MD5 checksums in `config/versions.env`.
- Ran: `./scripts/vm/setup-builder.sh`
- Result: initial boot failed on Debian 13 `systemd-firstboot` prompt and locked root password (`Password:` failed). Fixed `setup-builder.sh` (`--reset`) to complete firstboot with builder root password `lfsbuild` and updated `exec-builder.sh` to authenticate and handle `-bash-5.2#` / `builder#` prompts; re-run exited 0 (`builder.qcow2` 20 GiB ready).
- Ran: `./scripts/build/01-fetch-sources.sh`
- Result: initial sequential `wget` stalled on `download.savannah.gnu.org` (`0` bytes for `acl-2.4.0.tar.xz`). Updated `01-fetch-sources.sh` to try `https://ftp.osuosl.org/pub/lfs/lfs-packages/13.1/` first with upstream fallback and `FETCH_JOBS=6`; re-run downloaded and MD5-verified all 94 files and built `~/lfs-work/vm/sources.img` (755 MiB, exit 0).
- Ran: `./scripts/vm/exec-builder.sh "bash /mnt/repo/scripts/build/02-prepare-disk.sh"`
- Result: exited 0; installed Debian build prerequisites, passed LFS 13.1 `version-check`, partitioned `/dev/vdb` (`lfs-disk.qcow2` GPT: 512M ESP, 4G swap, ~95.5G ext4), copied & MD5-verified 94 sources, created Ch 4 layout and `lfs` user.
- Ran: `03-cross-toolchain.sh` inside builder VM (Run 1)
- Result: attempt 1 failed immediately in `5.2 Binutils` with `tar: binutils-2.47: Cannot mkdir: Permission denied` because `cp -a /mnt/sources/.` overwrote sticky `1777` on `/mnt/lfs/sources`. Fixed `02-prepare-disk.sh` to apply `chmod a+wt` after `cp -a`. Attempt 2 built `5.2`–`5.5` cleanly and failed at `tee: /dev/stderr: Permission denied` under `su lfs`; fixed `03-cross-toolchain.sh` to use `tee interp.log` and added `FROM_STEP=glibc-check`. Attempt 3 (`FROM_STEP=glibc-check`) passed Ch 5.5 sanity check (`[Requesting program interpreter: /lib64/ld-linux-x86-64.so.2]`) and `5.6 Libstdc++`.
- Ran: `04-temp-tools.sh` + `05-chroot-tools.sh` + `tests/acceptance-m2.sh` (Run 1)
- Result: attempt 1 failed at `6.4 Bash-5.3` install (`bash-5.2.37(1)-release` syntax error) because `BASH_VERSION` was overwritten by exported child `bash`. Renamed `BASH_*` to `GNU_BASH_*` in `config/versions.env`, `04-temp-tools.sh`, and `tests/acceptance-m2.sh`. Attempt 2 exited 0 (44m19s): Chapters 6–7 completed, `/tools` removed, C/C++ test binaries compiled and ran inside isolated chroot (`M2_C_OK glibc=2.44`, `M2_CXX_OK`), and versions matched `config/versions.env` (`gcc 16.2.0`, `ld 2.47`, `glibc 2.44`, `bash 5.3`, `python3 3.14.7`, `bison 3.8.2`, `make 4.4.1`).
- Ran: `./scripts/build/run-m2.sh` (Run 2 from scratch) and resumed `FROM_STEP=gcc2` (`04-temp-tools.sh`, `05-chroot-tools.sh`, `tests/acceptance-m2.sh`)
- Result: `run-m2.sh` rebuilt `02-prepare-disk.sh`, `03-cross-toolchain.sh` (including Ch 5.5 sanity check: `[Requesting program interpreter: /lib64/ld-linux-x86-64.so.2]`), and `04-temp-tools.sh` `6.2`–`6.17` cleanly from scratch before user cancellation during `6.18 GCC Pass 2`. Resuming at `FROM_STEP=gcc2` through `05-chroot-tools.sh` and `tests/acceptance-m2.sh` exited 0 (49m46s) and produced identical versions (`gcc 16.2.0`, `ld 2.47`, `glibc 2.44`, `bash 5.3`, `python3 3.14.7`, `bison 3.8.2`, `make 4.4.1`) and passing `M2_C_OK` / `M2_CXX_OK` checks.
- Ran: `cp ~/lfs-work/vm/lfs-disk.qcow2 ~/lfs-work/vm/lfs-disk-m2.qcow2 && qemu-img info ~/lfs-work/vm/lfs-disk.qcow2`
- Result: exited 0; preserved M2 checkpoint (`corrupt: false`, virtual `100 GiB`, disk `12.4 GiB`).
- Decision or change: added D-11 and D-12 to [DECISIONS.md](DECISIONS.md#open); checked off M2 in [MILESTONES.md](MILESTONES.md#m2--build-the-toolchain-x).
- Next: report M2 completion to owner; obtain owner decisions on D-02 (package recipe format), D-03 (systemd init confirmation), D-11, and D-12, plus approval to merge `m2-toolchain` into `main` and begin M3.
