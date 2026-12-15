# Inator AI Assistant (`inator-ai`)

Native **C++20** policy-gated, SHA-256 hash-audited machine assistant for **Inator**, inspired by [Veda](https://github.com/vahmoh/Veda)'s two-mode (`Desktop Mode` / `Agentic Mode`) model.

## Architecture

Every natural-language or CLI request passes through a single broker (`ToolBroker`):

1. **Kill Switch (`kill.freeze`)** — immediately blocks all tool execution.
2. **Policy Engine (`policy/policy.toml`, `policy/privileged.toml`)** — validates paths via `realpath()`, enforces Tier 0–3 gates, blocks secret stores (`.ssh`, `.gnupg`, `.aws`, `secrets.env`), and rate-limits Tier-2 bursts.
3. **Consent Gate** — Tier-2 privileged commands (`inv_install`, `service_restart`) always require fresh user confirmation showing the exact command preview.
4. **Tool Executor** — runs typed actions via `fork`/`execvp` (never `shell=True`) with pre-write `.bak` snapshots for Tier-1 workspace edits.
5. **Hash-Chained Audit Log (`audit.jsonl`)** — append-only JSONL chained with OpenSSL `EVP_sha256()`.

## Commands

```bash
inator-ai ask "what is the kernel version"
inator-ai chat
inator-ai gui
inator-ai settings --show
inator-ai settings --set-backend openai --set-model gpt-4o-mini --set-api-key sk-...
inator-ai audit verify
inator-ai kill && inator-ai unkill
```

## Build & Test

```bash
make -C assistant test
```
