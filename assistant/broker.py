"""Tool broker: single policy + confirmation + audit gate for every tool call."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Callable

from assistant.audit import AuditLog
from assistant.policy_engine import PolicyEngine
from assistant.tools import ToolExecutor

ConfirmCallback = Callable[[str, dict[str, Any], str], bool]


@dataclass(frozen=True)
class BrokerResult:
    """Structured result returned by ToolBroker.call()."""

    ok: bool
    decision: str
    tier: int
    reason: str
    output: dict[str, Any]
    audit_hash: str


def _default_deny_confirm(_tool: str, _args: dict[str, Any], _command_preview: str) -> bool:
    return False


class ToolBroker:
    """Routes every model or CLI tool request through policy, confirmation, and audit."""

    def __init__(
        self,
        *,
        policy: PolicyEngine,
        audit: AuditLog,
        executor: ToolExecutor,
        confirm_fn: ConfirmCallback | None = None,
    ) -> None:
        self.policy = policy
        self.audit = audit
        self.executor = executor
        self.confirm_fn = confirm_fn or _default_deny_confirm

    def call(
        self,
        *,
        request: str,
        reason: str,
        tool: str,
        args: dict[str, Any] | None = None,
    ) -> BrokerResult:
        """Evaluate, optionally confirm (Tier 2), execute, and hash-audit a tool call."""
        clean_args = dict(args or {})
        decision = self.policy.evaluate(tool, clean_args)

        if decision.decision == "deny":
            entry = self.audit.append(
                request=request,
                reason=reason,
                tool=tool,
                tier=decision.tier,
                args=clean_args,
                decision="deny",
                status="blocked",
                result_summary=decision.reason,
            )
            return BrokerResult(
                ok=False,
                decision="deny",
                tier=decision.tier,
                reason=decision.reason,
                output={"ok": False, "error": decision.reason},
                audit_hash=str(entry["entry_hash"]),
            )

        if decision.decision == "confirm":
            preview = decision.command_preview or f"{tool} {clean_args}"
            # Tier-2 actions always require a fresh confirmation showing the exact command
            approved = bool(self.confirm_fn(tool, clean_args, preview))
            if not approved:
                entry = self.audit.append(
                    request=request,
                    reason=reason,
                    tool=tool,
                    tier=decision.tier,
                    args=clean_args,
                    decision="confirm_denied",
                    status="cancelled",
                    result_summary=f"user declined: {preview}",
                )
                return BrokerResult(
                    ok=False,
                    decision="confirm_denied",
                    tier=decision.tier,
                    reason=f"confirmation declined for: {preview}",
                    output={"ok": False, "error": "user declined tier-2 action", "command": preview},
                    audit_hash=str(entry["entry_hash"]),
                )

        output = self.executor.execute(tool, clean_args)
        ok = bool(output.get("ok", False))
        summary = "ok" if ok else str(output.get("error") or output.get("stderr") or "failed")
        entry = self.audit.append(
            request=request,
            reason=reason,
            tool=tool,
            tier=decision.tier,
            args=clean_args,
            decision=decision.decision,
            status="executed" if ok else "error",
            result_summary=summary[:240],
        )
        return BrokerResult(
            ok=ok,
            decision=decision.decision,
            tier=decision.tier,
            reason=decision.reason,
            output=output,
            audit_hash=str(entry["entry_hash"]),
        )
