# `pkg/` — Inventory (`inv` / `lfspkg`) Package Manager

Ed25519-signed, SHA-256-verified package manager for Inator.

- `inv update` — fetch and verify `repo.json`
- `inv install <pkg>` — verify signature/digest and install `.lfspkg`
- `inv remove <pkg>` / `inv list` / `inv search <q>` / `inv check`

Run tests: `make -C pkg test`
