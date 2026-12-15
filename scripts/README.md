# `scripts/` — Reproducible Host, VM, and Build Pipeline

- `scripts/host/` — host prerequisite checks (`check.sh`, `packages.txt`)
- `scripts/vm/` — QEMU + OVMF disk creation (`create.sh`), boot (`run.sh`), and non-interactive builder (`exec-builder.sh`)
- `scripts/build/` — milestone and desktop build scripts (`run-m2.sh`..`run-m9.sh`, `16`–`21` Apps, `22`–`23` KDE Plasma 6, `24-install-assistant.sh`)
