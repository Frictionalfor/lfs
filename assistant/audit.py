"""Append-only, SHA-256 hash-chained audit log for the Inator AI Assistant."""

from __future__ import annotations

import hashlib
import json
import os
import time
from pathlib import Path
from typing import Any

GENESIS_HASH = "0" * 64


class AuditLog:
    """Append-only hash-chained JSONL audit log."""

    def __init__(self, log_path: Path) -> None:
        self.log_path = log_path
        self.log_path.parent.mkdir(parents=True, exist_ok=True)

    def _last_hash(self) -> str:
        if not self.log_path.exists() or self.log_path.stat().st_size == 0:
            return GENESIS_HASH
        last_line = ""
        with self.log_path.open("r", encoding="utf-8") as fh:
            for line in fh:
                if line.strip():
                    last_line = line
        if not last_line:
            return GENESIS_HASH
        record = json.loads(last_line)
        return str(record["entry_hash"])

    @staticmethod
    def _compute_hash(payload: dict[str, Any]) -> str:
        canonical = json.dumps(payload, sort_keys=True, separators=(",", ":"))
        return hashlib.sha256(canonical.encode("utf-8")).hexdigest()

    def append(
        self,
        *,
        request: str,
        reason: str,
        tool: str,
        tier: int,
        args: dict[str, Any],
        decision: str,
        status: str,
        result_summary: str,
    ) -> dict[str, Any]:
        """Append a single hash-chained audit record and return it."""
        prev_hash = self._last_hash()
        payload = {
            "ts": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "request": request,
            "reason": reason,
            "tool": tool,
            "tier": tier,
            "args": args,
            "decision": decision,
            "status": status,
            "result_summary": result_summary,
            "prev_hash": prev_hash,
        }
        entry = dict(payload)
        entry["entry_hash"] = self._compute_hash(payload)

        line = json.dumps(entry, sort_keys=True) + "\n"
        fd = os.open(self.log_path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o640)
        try:
            os.write(fd, line.encode("utf-8"))
            os.fsync(fd)
        finally:
            os.close(fd)
        return entry

    def read_all(self) -> list[dict[str, Any]]:
        """Read all audit entries in order."""
        if not self.log_path.exists():
            return []
        entries: list[dict[str, Any]] = []
        with self.log_path.open("r", encoding="utf-8") as fh:
            for line in fh:
                if line.strip():
                    entries.append(json.loads(line))
        return entries

    def verify_chain(self) -> tuple[bool, str]:
        """Verify that every entry's prev_hash and entry_hash form an intact chain."""
        if not self.log_path.exists():
            return True, "empty audit log"

        expected_prev = GENESIS_HASH
        count = 0
        with self.log_path.open("r", encoding="utf-8") as fh:
            for idx, raw in enumerate(fh, start=1):
                if not raw.strip():
                    continue
                try:
                    record = json.loads(raw)
                except json.JSONDecodeError as exc:
                    return False, f"line {idx}: invalid JSON ({exc})"

                if record.get("prev_hash") != expected_prev:
                    return False, f"line {idx}: prev_hash mismatch"

                entry_hash = record.get("entry_hash")
                payload = {k: v for k, v in record.items() if k != "entry_hash"}
                if self._compute_hash(payload) != entry_hash:
                    return False, f"line {idx}: entry_hash tampered"

                expected_prev = str(entry_hash)
                count += 1

        return True, f"verified {count} entries"
