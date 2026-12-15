# Inator CLI Reference

## `inator-ai` (Policy-Gated AI Assistant)

| Command | Description |
| :--- | :--- |
| `inator-ai ask "<prompt>"` | Route a natural-language request through `ToolBroker` |
| `inator-ai chat` | Interactive REPL (`/status`, `/mode`, `/kill`, `/unkill`, `/exit`) |
| `inator-ai gui` | Launch native Qt 6 `inator-ai-gui` |
| `inator-ai settings --show` | Display active backend, model, endpoint, wake word, masked key |
| `inator-ai settings --set-api-key <key>` | Store API key (`0600`) in `~/.config/inator-assistant/secrets.env` |
| `inator-ai tools` | List all typed tools grouped by Tier 0–3 |
| `inator-ai audit verify` | Verify the OpenSSL SHA-256 hash chain in `audit.jsonl` |
| `inator-ai kill` / `unkill` | Immediately freeze or resume all tool execution |

## `inv` (Inventory Package Manager)

| Command | Description |
| :--- | :--- |
| `inv update` | Fetch and verify Ed25519-signed `repo.json` |
| `inv install <pkg>` | Verify SHA-256 & Ed25519 signature and install package |
| `inv remove <pkg>` | Remove installed package cleanly |
| `inv list` / `inv search <q>` | List installed or search available packages |
| `inv check` | Verify installed file SHA-256 manifests |
