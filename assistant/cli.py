#!/usr/bin/env python3
"""CLI front-end for the Inator AI Assistant (`inator-ai`)."""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path
from typing import Any

from assistant.audit import AuditLog
from assistant.broker import ToolBroker
from assistant.model import propose_action
from assistant.policy_engine import PolicyEngine
from assistant.tools import ToolExecutor


def default_state_dir() -> Path:
    env = os.environ.get("INATOR_AI_STATE_DIR")
    if env:
        return Path(env).expanduser()
    return Path.home() / ".local" / "state" / "inator-assistant"


def build_broker(*, state_dir: Path, dry_run: bool = False, yes_prompt: bool = True, confirm_fn: Any = None) -> ToolBroker:
    pkg_dir = Path(__file__).resolve().parent
    policy = PolicyEngine(
        pkg_dir / "policy" / "policy.toml",
        pkg_dir / "policy" / "privileged.toml",
        state_dir=state_dir,
    )
    audit = AuditLog(state_dir / "audit.jsonl")
    executor = ToolExecutor(state_dir=state_dir, dry_run=dry_run)

    def confirm_prompt(tool: str, _args: dict[str, Any], command_preview: str) -> bool:
        if not yes_prompt or not sys.stdin.isatty():
            return False
        ans = input(f"[Tier-2 CONFIRM] {tool}: `{command_preview}` — proceed? [y/N]: ").strip().lower()
        return ans in ("y", "yes")

    return ToolBroker(policy=policy, audit=audit, executor=executor, confirm_fn=confirm_fn or confirm_prompt)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="inator-ai", description="Inator policy-gated AI assistant")
    parser.add_argument("--state-dir", type=Path, default=default_state_dir())
    parser.add_argument("--dry-run", action="store_true", help="Dry-run Tier-2 privileged commands")

    sub = parser.add_subparsers(dest="cmd", required=True)

    p_ask = sub.add_parser("ask", help="Send a natural-language request")
    p_ask.add_argument("prompt", nargs="+")

    sub.add_parser("chat", help="Interactive Inator AI Assistant REPL")
    sub.add_parser("gui", help="Launch Veda-style Desktop/Agentic Mode Qt 6 shell")
    p_voice = sub.add_parser("voice", help="Wake-word voice/transcript listener")
    p_voice.add_argument("--wake-word", default="hey inator")
    p_voice.add_argument("--tts", action="store_true")

    p_run = sub.add_parser("run", help="Invoke a typed tool directly")
    p_run.add_argument("tool")
    p_run.add_argument("--args", default="{}", help="JSON object of tool arguments")
    p_run.add_argument("--reason", default="direct CLI invocation")

    sub.add_parser("status", help="Show kill-switch and audit chain status")
    p_kill = sub.add_parser("kill", help="Activate kill switch immediately")
    p_kill.add_argument("--reason", default="operator kill switch")
    sub.add_parser("unkill", help="Clear kill switch")

    p_audit = sub.add_parser("audit", help="Audit log commands")
    p_audit.add_argument("action", choices=["verify", "tail"])
    p_audit.add_argument("-n", type=int, default=10)

    ns = parser.parse_args(argv)
    broker = build_broker(state_dir=ns.state_dir, dry_run=ns.dry_run)

    if ns.cmd == "kill":
        broker.policy.activate_kill_switch(ns.reason)
        print(f"KILL SWITCH ACTIVE: {broker.policy.freeze_path}")
        return 0

    if ns.cmd == "unkill":
        broker.policy.clear_kill_switch()
        print("Kill switch cleared.")
        return 0

    if ns.cmd == "status":
        ok, msg = broker.audit.verify_chain()
        print(json.dumps({"killed": broker.policy.is_killed(), "audit_valid": ok, "audit_info": msg}, indent=2))
        return 0 if ok else 1

    if ns.cmd == "audit":
        if ns.action == "verify":
            ok, msg = broker.audit.verify_chain()
            print(f"{'PASS' if ok else 'FAIL'}: {msg}")
            return 0 if ok else 1
        entries = broker.audit.read_all()[-ns.n :]
        print(json.dumps(entries, indent=2))
        return 0

    if ns.cmd == "run":
        try:
            args = json.loads(ns.args)
        except json.JSONDecodeError as exc:
            print(f"Invalid --args JSON: {exc}", file=sys.stderr)
            return 2
        res = broker.call(request=f"run {ns.tool}", reason=ns.reason, tool=ns.tool, args=args)
        print(json.dumps({"ok": res.ok, "decision": res.decision, "tier": res.tier, "output": res.output}, indent=2))
        return 0 if res.ok else 1

    if ns.cmd == "ask":
        prompt = " ".join(ns.prompt)
        proposed, backend = propose_action(prompt)
        if proposed is None:
            print(f"[{backend}] No matching typed tool for request.", file=sys.stderr)
            return 1
        res = broker.call(request=prompt, reason=proposed.reason, tool=proposed.tool, args=proposed.args)
        print(
            json.dumps(
                {
                    "backend": backend,
                    "tool": proposed.tool,
                    "decision": res.decision,
                    "tier": res.tier,
                    "ok": res.ok,
                    "output": res.output,
                },
                indent=2,
            )
        )
        return 0 if res.ok else 1

    if ns.cmd == "chat":
        print("Inator AI Assistant (type /help, /status, /audit, /kill, or /exit)")
        while True:
            try:
                line = input("inator-ai> ").strip()
            except (EOFError, KeyboardInterrupt):
                print()
                break
            if not line:
                continue
            if line in ("/exit", "/quit", "exit", "quit"):
                break
            if line == "/help":
                print("Commands: /status, /audit, /kill, /unkill, /exit | Or ask in plain English.")
                continue
            if line == "/status":
                ok, msg = broker.audit.verify_chain()
                print(json.dumps({"killed": broker.policy.is_killed(), "audit_valid": ok, "audit_info": msg}))
                continue
            if line == "/audit":
                print(json.dumps(broker.audit.read_all()[-5:], indent=2))
                continue
            if line == "/kill":
                broker.policy.activate_kill_switch("chat /kill")
                print("KILL SWITCH ACTIVE")
                continue
            if line == "/unkill":
                broker.policy.clear_kill_switch()
                print("Kill switch cleared.")
                continue

            proposed, backend = propose_action(line)
            if proposed is None:
                print(f"[{backend}] No matching typed tool. Try: 'system info', 'inv doctor', 'status of sddm'.")
                continue
            res = broker.call(request=line, reason=proposed.reason, tool=proposed.tool, args=proposed.args)
            print(json.dumps({"tool": proposed.tool, "decision": res.decision, "ok": res.ok, "output": res.output}, indent=2))
        return 0

    if ns.cmd == "gui":
        from assistant.gui import launch_gui

        return launch_gui(lambda confirm_fn=None: build_broker(state_dir=ns.state_dir, dry_run=ns.dry_run, confirm_fn=confirm_fn))

    if ns.cmd == "voice":
        from assistant.voice import available_voice_backends, run_voice_loop

        print(json.dumps({"backends": available_voice_backends(), "wake_word": ns.wake_word}))

        def _stdin_source() -> str | None:
            try:
                return input("voice-transcript> ")
            except (EOFError, KeyboardInterrupt):
                return None

        def _on_cmd(cmd: str) -> str:
            proposed, _ = propose_action(cmd)
            if proposed is None:
                msg = "No matching typed tool."
                print(msg)
                return msg
            res = broker.call(request=cmd, reason=proposed.reason, tool=proposed.tool, args=proposed.args)
            print(json.dumps({"tool": proposed.tool, "decision": res.decision, "ok": res.ok, "output": res.output}))
            return f"{proposed.tool} {res.decision}"

        run_voice_loop(_stdin_source, _on_cmd, wake_word=ns.wake_word, tts=ns.tts)
        return 0

    return 2


if __name__ == "__main__":
    raise SystemExit(main())
