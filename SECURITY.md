# Security Policy

## Scope & Guardrails
- **`inator-ai` (`assistant/`):** Every action routes through `ToolBroker` -> `PolicyEngine` -> `AuditLog` (`EVP_sha256` hash chain). Secrets (`~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.config/inator-assistant/secrets.env`) are blocked by policy, and Tier-2 privileged commands require fresh per-action confirmation.
- **`inv` (`pkg/`):** Package indices and archives are verified with Ed25519 signatures and SHA-256 digests.
- **No Secrets in Git:** Never commit API keys, tokens, or private keys. `tests/ci/test_recipes_and_manifests.py` scans recipes and manifests on every PR.

## Reporting a Vulnerability
Open a GitHub Security Advisory or private issue on `Frictionalfor/lfs` with reproduction steps and affected file paths.
