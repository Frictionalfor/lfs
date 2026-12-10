# Decisions

Format: each entry has a status, the decision or question, the reasoning, and the milestone by which
it must be closed. Closed decisions are never deleted; superseded ones are marked and linked to the replacement.

---

## Open

### D-01 — Project name
- **Status:** open
- **Needed by:** before the first public release (M10). Working name is a placeholder.

### D-02 — Package manager design (source-based vs. binary)
- **Status:** open
- **Options:**
  - *Source-based recipes* — closer to LFS/BLFS, teaches the most, slower installs, more to build.
  - *Binary packages* — faster, familiar to users, more infrastructure (signing, repository, builds).
  - *Hybrid* — recipes that produce signed binary packages, built by our own tooling.
- **Needed by:** M3 (the recipe format is used by the base system build).

### D-03 — Init system
- **Status:** open, leaning systemd (as in VISION). Confirm before M3.
- **Options:** systemd (as planned), or a simpler init (for example, one we write later).

### D-04 — Desktop compositor
- **Status:** open, leaning sway (wlroots-based), to be confirmed at M6.

### D-05 — Assistant model: local or remote
- **Status:** open. Needed by A1 (after M5).
- **Trade-offs:** privacy and offline use vs. capability and cost. The policy layer is designed to
  work with either.

### D-06 — Sudo-equivalent policy for the base user
- **Status:** open. Needed by M5.

### D-07 — Physical hardware targets for M9
- **Status:** open. Needed by M9. At least one real machine should be named, with its hardware listed.

---

## Closed

*None yet.*

---

## Superseded

*None yet.*
