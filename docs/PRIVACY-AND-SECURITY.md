# Privacy & Security Model

## `inator-ai` Guardrails
- **Secret Isolation:** API keys are written with `0600` permissions to `~/.config/inator-assistant/secrets.env` and explicitly listed in `denied_paths` in `assistant/policy/policy.toml` so `read_file` and `desktop_set_wallpaper` can never read them.
- **Path Canonicalization:** Every file path is resolved via `realpath()` before checking `read_roots`, `write_roots`, `denied_paths` (`.ssh`, `.gnupg`, `.aws`, `/root`, `/etc/shadow`), and `protected_repo_paths`.
- **No Shell Execution:** Tools spawn binaries directly via `fork` + `execvp` (never `sh -c` or `system()`).
- **Tamper-Evident Audit Log:** Every allowed, confirmed, and denied action is appended with `O_APPEND` + `fsync` and chained via OpenSSL `EVP_sha256()`. Run `inator-ai audit verify` to verify integrity.
- **Tier-2 Consent & Rate Limit:** Privileged tools (`inv_install`, `service_restart`) require a fresh per-action confirmation showing the exact command and are capped by `tier2_burst_max` in `policy.toml`.

## `inv` Package Trust
- Every repository index (`repo.json`) and `.lfspkg` archive is verified against Ed25519 signatures and SHA-256 digests before extraction.
