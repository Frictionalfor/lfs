# Inator AI Assistant Architecture (C++20)

`inator-ai` routes every user, voice, or GUI request through a single deterministic security pipeline:

```text
  [ CLI / Voice / Qt6 GUI ]  (untrusted natural-language input)
             |
      [ ModelRouter ]         offline_route() / Ollama / OpenAI-compatible
             |
       [ ToolBroker ]         single typed gate
         /        \
  [ PolicyEngine ] [ AuditLog ]  TOML policy + OpenSSL EVP_sha256 chain
         |
   [ ToolExecutor ]           fork/execvp (no shell), snapshots, 0600 secrets
```

- **Two-Mode Qt 6 UI (`inator-ai-gui`):** Compact **Desktop Mode** expands via `Ctrl+Shift+A` (`Meta+A` global shortcut) into full-screen **Agentic Mode** with the animated `InatorRingWidget`, ticked step timeline, live Stage + App Shelf, and Settings tab.
- **Zero-Python Core:** Compiled with `g++ -std=c++20 -Wall -Wextra -Werror -lcrypto`.
