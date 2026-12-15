# Assistant Policy Files

Every tool call in `inator-ai` is evaluated against these declarative TOML files:

- **`policy.toml`** — defines `read_roots`, `write_roots`, `denied_paths`, `protected_repo_paths`, `tier0_tools`..`tier3_tools`, kill-switch freeze filename, and Tier-2 burst rate limits.
- **`privileged.toml`** — allowlists exact binaries, subcommands, and systemd units permitted for Tier-2 confirmation (`inv_install`, `service_restart`).

The assistant cannot modify files inside `assistant/policy/` or `~/.config/inator-assistant/secrets.env`.
