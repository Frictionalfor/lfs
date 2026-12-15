# Inator — Vision

## What we are building

**Inator** is a Linux distribution that we understand end to end. We start from LFS so every component is
compiled and configured by us. We then replace parts of it with our own code where that teaches
us something or where we need a different design.

Three layers:

1. **Core system** — LFS base: toolchain, glibc, core utilities, kernel, init, bootloader, networking.
2. **Desktop** — M6–M7 validated a custom `wlroots`/`Labwc` Wayland shell; per Decision `D-13`, the default distribution desktop is **KDE Plasma 6 + SDDM** styled with `ROUNDED-COLOR-OPAQUE-CUSTOM` and `Sweet-Dark-transparent-Custom` alongside Inator branding.
3. **Ecosystem** — `inv` (`lfspkg`) signed binary package manager, repository, update mechanism, installer, bootable ISO, recovery tools.

## Cross-cutting feature: the assistant

The system includes an AI assistant that can operate the machine: inspect state, run tasks, change
configuration, manage packages and services, and act on files, in response to natural-language requests.

The assistant is designed as an operating-system component, not as a chat window with a root shell.
Its access is broad, but every action goes through a typed tool interface, is checked against a
permission policy, is logged, and can be stopped. Details are in [AI-ASSISTANT.md](AI-ASSISTANT.md)
and the native C++20 implementation in [AI-ARCHITECTURE.md](AI-ARCHITECTURE.md).

It is built after the base system works (after M5), because it depends on services, IPC, and a
stable system to operate on.

## Principles

- **Understand before replacing.** A component is replaced by ours only after we have built and
  broken the upstream version.
- **Reproducible.** Any build can be rerun from scripts and produce the same result.
- **Verifiable.** Each milestone has acceptance tests that can fail.
- **Safe by default.** The host is untouched; the assistant does nothing destructive without
  explicit consent.
- **Documented as we go.** The journal records what was run, what broke, and how it was fixed.

## Non-goals (for now)

- Architectures other than x86_64.
- Non-systemd init, unless we choose to replace systemd deliberately (decision log).
- Full hardware support. We target QEMU/KVM first, then a small set of known machines.
- Matching the feature set of mainstream distributions.
