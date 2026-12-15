# Inator FAQ

**Q: What is Inator based on?**  
A: Linux From Scratch 13.1 (systemd) and Beyond Linux From Scratch 13.1 (`Linux 7.1.8`, `systemd 261.2`, `GRUB 2.14`).

**Q: What desktop environment and package manager does Inator use?**  
A: KDE Plasma 6.7.4 + SDDM (`D-13`) with `Nadir-Alishly/kde-plasma-rice` styling and Inator branding, and `inv` (`lfspkg`), an Ed25519-signed package manager.

**Q: How does `inator-ai` keep my API key and system safe?**  
A: API keys are saved with `0600` permissions in `~/.config/inator-assistant/secrets.env`, which is explicitly blocked in `assistant/policy/policy.toml`. Every tool call is checked by `PolicyEngine` and logged to an OpenSSL SHA-256 hash-chained `audit.jsonl`.

**Q: How do I toggle Agentic Mode?**  
A: Press `Meta+A` on KDE Plasma 6 to open `inator-ai-gui`, and `Ctrl+Shift+A` inside the window to switch between Desktop Mode and full-screen Agentic Mode.
