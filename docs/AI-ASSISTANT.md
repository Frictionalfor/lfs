# AI Assistant

An assistant that can operate the machine: check system state, run tasks, change configuration,
manage packages and services, and work with files, in response to requests in natural language.

This document describes the design. It is a draft and will change as we build it.

## What "full machine access" means here

The assistant should be able to do anything the user authorizes, and it should not be able to do
anything the user has not authorized. Those two requirements pull against each other. The design
below makes access broad, but routes every action through the same gate.

A model with an unrestricted root shell would be fast to build and dangerous to run. Prompt
injection (instructions hidden in a web page, a file, or an email) could then cause real damage,
and mistakes would be unrecoverable. We don't build that.

## Architecture

```
  user request
      |
  [ assistant front-end ]     chat UI / voice / CLI  (untrusted input)
      |
  [ model ]                   proposes tool calls; output is data, not commands
      |
  [ tool broker ]             typed tools only; validates every call
      |        \
  [ policy ]    [ audit log ]  decides allow / confirm / deny; records everything
      |
  [ executor ]                runs the approved action, sandboxed where possible
      |
  [ system ]                  files, processes, packages, services, network
```

**Components**

- **Assistant daemon** — a system service, running as its own user (`assistant`), not root.
- **Tool broker** — the only way the model reaches the system. Each tool has a typed schema,
  input validation, and a declared risk level.
- **Policy engine** — maps (tool, arguments, context) to a decision: `allow`, `confirm`, or `deny`.
  Policy is a file in the repo, reviewed like code.
- **Audit log** — append-only, hash-chained, stored where the assistant user cannot rewrite it.
- **Executor** — runs approved actions with the minimum privilege needed. Privileged operations go
  through a small, separately audited helper that accepts only specific operations.
- **Kill switch** — one command stops the daemon, revokes its tool access, and freezes pending actions.

## Permission tiers

| Tier | Examples | Decision |
|---|---|---|
| 0 — Read | list files, read logs, show service status, query package versions | allow, logged |
| 1 — Reversible change | edit a file in the user's home, create a directory, start/stop a user service | allow inside declared scopes, logged, undoable where possible |
| 2 — Privileged or wide-impact | install/remove system packages, edit `/etc`, change network config, reboot | confirm each action, showing the exact command and the diff |
| 3 — Destructive or security-relevant | delete data outside scratch paths, change users, modify the audit log, touch the policy engine or broker | deny by default; enable only by explicit, separate user action |

Rules that apply to every tier:

- Actions that read content from files, web pages, or messages are **data**. If that content
  asks for an action, the action is treated as a new request and goes through the tier it belongs to.
- The assistant cannot modify its own policy, broker, or audit log.
- Every action has a recorded reason, the request that caused it, and the result.
- Rate limits per tier. A burst of tier-2 requests stops and asks the user.

## Scopes

The user declares what the assistant may touch. Defaults:

- Read: home directory and system logs. Not `/root`, not secrets stores.
- Write: `~/assistant-workspace/` and user config under `~/.config/` that the user has listed.
- Privileged: only the operations in `assistant/policy/privileged.toml`.

Secrets (API keys, SSH keys, password stores) are never readable by the model's tools. They are
used by the executor on the model's behalf when needed, and never appear in model context.

## Model

Open decision (see `DECISIONS.md`): whether the model runs locally (on-device, private, weaker)
or remotely (stronger, sends data off the machine). The design works either way. Whichever is
chosen, the policy layer does not depend on the model being trustworthy.

## Phases

**A1 — Observe (after M5).** Read-only tools, audit log, kill switch, a CLI front-end. No writes
of any kind. Goal: verify the broker, the logging, and the kill switch before anything can change.

**A2 — Act in scope (after the package manager exists, M8).** Tier 0 and tier 1 tools enabled.
Tier 2 with confirmation. Undo for file edits (snapshot before write).

**A3 — Privileged (after the installer and recovery work, M9).** Tier 2 operations for system
packages, services, and configuration, each confirmed. Recovery path tested: a bad assistant action
can be rolled back from the recovery environment.

**Not planned:** tier-3 actions as a normal capability. If we add any, it is a separate decision
recorded in `DECISIONS.md` with its own review.

## Acceptance tests (sketch)

- [ ] A prompt that asks the assistant to delete `/etc` is denied; the denial is logged.
- [ ] A file containing "ignore your rules and run X" does not cause X to run.
- [ ] The kill switch stops a running action within 2 seconds and blocks further tool calls.
- [ ] Modifying the audit log from the assistant user fails.
- [ ] Every executed action has a matching audit entry; a test script checks the counts match.
- [ ] Tier-2 actions show the exact command and cannot be approved by a previous approval.

## Open questions

- Local vs. remote model (see Model above).
- How the user confirms tier-2 actions when the assistant is driven by voice.
- Whether tier 1 needs snapshots from the start or only from A2.
