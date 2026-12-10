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
