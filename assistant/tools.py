"""Typed tool implementations for the Inator AI Assistant."""

from __future__ import annotations

import json
import os
import platform
import shutil
import subprocess
import time
from pathlib import Path
from typing import Any


class ToolExecutor:
    """Executes policy-approved typed tools with snapshotting for Tier-1 writes."""

    def __init__(self, *, state_dir: Path, home_dir: Path | None = None, dry_run: bool = False) -> None:
        self.state_dir = state_dir
        self.snapshots_dir = state_dir / "snapshots"
        self.snapshots_dir.mkdir(parents=True, exist_ok=True)
        self.home_dir = (home_dir or Path.home()).resolve()
        self.dry_run = dry_run

    def _resolve_user_path(self, raw_path: str) -> Path:
        if raw_path == "~":
            return self.home_dir
        if raw_path.startswith("~/"):
            return (self.home_dir / raw_path[2:]).resolve()
        return Path(os.path.realpath(raw_path))

    @staticmethod
    def _run_cmd(argv: list[str], timeout: int = 10) -> dict[str, Any]:
        try:
            proc = subprocess.run(
                argv,
                capture_output=True,
                text=True,
                timeout=timeout,
                check=False,
            )
            return {
                "ok": proc.returncode == 0,
                "returncode": proc.returncode,
                "stdout": proc.stdout.strip(),
                "stderr": proc.stderr.strip(),
            }
        except FileNotFoundError:
            return {"ok": False, "returncode": 127, "stdout": "", "stderr": f"binary not found: {argv[0]}"}
        except subprocess.TimeoutExpired:
            return {"ok": False, "returncode": 124, "stdout": "", "stderr": f"timeout after {timeout}s"}

    def execute(self, tool: str, args: dict[str, Any]) -> dict[str, Any]:
        """Dispatch an already policy-approved tool call."""
        handler = getattr(self, f"_tool_{tool}", None)
        if handler is None:
            return {"ok": False, "error": f"unimplemented tool '{tool}'"}
        return handler(args)

    # --- Tier 0: Read-only ---

    def _tool_list_files(self, args: dict[str, Any]) -> dict[str, Any]:
        target = self._resolve_user_path(str(args.get("path", "~")))
        if not target.exists():
            return {"ok": False, "error": f"path does not exist: {target}"}
        if not target.is_dir():
            return {"ok": False, "error": f"not a directory: {target}"}
        entries = sorted(p.name + ("/" if p.is_dir() else "") for p in target.iterdir())
        return {"ok": True, "path": str(target), "entries": entries[:200]}

    def _tool_read_file(self, args: dict[str, Any]) -> dict[str, Any]:
        target = self._resolve_user_path(str(args.get("path", "")))
        if not target.is_file():
            return {"ok": False, "error": f"not a regular file: {target}"}
        max_bytes = min(int(args.get("max_bytes", 16384)), 65536)
        raw = target.read_bytes()[:max_bytes]
        text = raw.decode("utf-8", errors="replace")
        # Explicitly mark file content as untrusted data (prompt-injection boundary)
        return {
            "ok": True,
            "path": str(target),
            "untrusted_data": True,
            "content": text,
        }

    def _tool_system_info(self, _args: dict[str, Any]) -> dict[str, Any]:
        os_release = Path("/etc/os-release")
        distro = os_release.read_text(encoding="utf-8", errors="replace").strip() if os_release.exists() else ""
        return {
            "ok": True,
            "hostname": platform.node(),
            "kernel": platform.release(),
            "arch": platform.machine(),
            "os_release": distro,
        }

    def _tool_service_status(self, args: dict[str, Any]) -> dict[str, Any]:
        unit = str(args.get("unit", "sddm.service"))
        return self._run_cmd(["systemctl", "status", "--no-pager", "--lines=15", unit])

    def _tool_journal_tail(self, args: dict[str, Any]) -> dict[str, Any]:
        lines = str(min(max(int(args.get("lines", 30)), 1), 200))
        return self._run_cmd(["journalctl", "-n", lines, "--no-pager"])

    def _tool_inv_list(self, _args: dict[str, Any]) -> dict[str, Any]:
        return self._run_cmd(["inv", "list"])

    def _tool_inv_search(self, args: dict[str, Any]) -> dict[str, Any]:
        query = str(args.get("query", "")).strip()
        if not query:
            return {"ok": False, "error": "empty query"}
        return self._run_cmd(["inv", "search", query])

    def _tool_inv_doctor(self, _args: dict[str, Any]) -> dict[str, Any]:
        failed = self._run_cmd(["systemctl", "--failed", "--no-pager"])
        inv_chk = self._run_cmd(["inv", "check"])
        return {
            "ok": True,
            "systemd_failed": failed,
            "inv_check": inv_chk,
        }

    def _tool_desktop_window_list(self, _args: dict[str, Any]) -> dict[str, Any]:
        if self.dry_run:
            return {"ok": True, "dry_run": True, "windows": ["konsole", "dolphin"]}
        return self._run_cmd(["qdbus6", "org.kde.KWin", "/WindowsRunner", "org.kde.krunner1.Match", ""])

    # --- Tier 1: Reversible writes & typed desktop actions ---

    ALLOWED_APPS = {
        "dolphin": ["dolphin"],
        "konsole": ["konsole"],
        "firefox": ["firefox"],
        "kate": ["kate"],
        "okular": ["okular"],
        "systemsettings": ["systemsettings"],
    }

    def _tool_desktop_open_app(self, args: dict[str, Any]) -> dict[str, Any]:
        app = str(args.get("app", "")).strip().lower()
        argv = self.ALLOWED_APPS.get(app)
        if not argv:
            return {"ok": False, "error": f"app '{app}' not in allowlist: {sorted(self.ALLOWED_APPS)}"}
        if self.dry_run:
            return {"ok": True, "dry_run": True, "launched": argv}
        subprocess.Popen(argv, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        return {"ok": True, "launched": app}

    def _tool_desktop_open_url(self, args: dict[str, Any]) -> dict[str, Any]:
        url = str(args.get("url", "")).strip()
        if not (url.startswith("https://") or url.startswith("http://")):
            return {"ok": False, "error": "only http:// and https:// URLs are allowed"}
        if self.dry_run:
            return {"ok": True, "dry_run": True, "url": url}
        subprocess.Popen(["xdg-open", url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        return {"ok": True, "url": url}

    def _tool_desktop_set_wallpaper(self, args: dict[str, Any]) -> dict[str, Any]:
        path = str(args.get("path", "/usr/share/wallpapers/Inator/contents/images/2720x1530.png")).strip()
        if self.dry_run:
            return {"ok": True, "dry_run": True, "wallpaper": path}
        return self._run_cmd(["plasma-apply-wallpaperimage", path])

    def _tool_desktop_notify(self, args: dict[str, Any]) -> dict[str, Any]:
        title = str(args.get("title", "Inator Assistant"))[:80]
        body = str(args.get("body", ""))[:240]
        if self.dry_run:
            return {"ok": True, "dry_run": True, "title": title, "body": body}
        return self._run_cmd(["notify-send", title, body])

    def _tool_mkdir_workspace(self, args: dict[str, Any]) -> dict[str, Any]:
        target = self._resolve_user_path(str(args.get("path", "")))
        existed = target.exists()
        target.mkdir(parents=True, exist_ok=True)
        return {"ok": True, "path": str(target), "created": not existed}

    def _tool_write_workspace_file(self, args: dict[str, Any]) -> dict[str, Any]:
        target = self._resolve_user_path(str(args.get("path", "")))
        content = str(args.get("content", ""))
        target.parent.mkdir(parents=True, exist_ok=True)

        snap_id = f"{int(time.time() * 1000)}"
        snap_meta = self.snapshots_dir / f"{snap_id}.json"
        snap_blob = self.snapshots_dir / f"{snap_id}.bak"
        existed = target.exists()
        if existed:
            shutil.copy2(target, snap_blob)
        snap_meta.write_text(
            json.dumps({"target": str(target), "existed": existed, "blob": str(snap_blob) if existed else None}),
            encoding="utf-8",
        )

        target.write_text(content, encoding="utf-8")
        return {"ok": True, "path": str(target), "bytes": len(content.encode("utf-8")), "snapshot": snap_id}

    def _tool_undo_last_edit(self, _args: dict[str, Any]) -> dict[str, Any]:
        metas = sorted(self.snapshots_dir.glob("*.json"))
        if not metas:
            return {"ok": False, "error": "no snapshots available to undo"}
        latest = metas[-1]
        meta = json.loads(latest.read_text(encoding="utf-8"))
        target = Path(meta["target"])
        if meta["existed"] and meta["blob"]:
            shutil.copy2(meta["blob"], target)
            Path(meta["blob"]).unlink(missing_ok=True)
        else:
            target.unlink(missing_ok=True)
        latest.unlink(missing_ok=True)
        return {"ok": True, "restored": str(target), "existed_before": meta["existed"]}

    # --- Tier 2: Privileged (called only after per-action user confirmation) ---

    def _tool_inv_install(self, args: dict[str, Any]) -> dict[str, Any]:
        pkg = str(args["package"])
        if self.dry_run:
            return {"ok": True, "dry_run": True, "command": ["inv", "install", pkg]}
        return self._run_cmd(["inv", "install", pkg], timeout=120)

    def _tool_service_restart(self, args: dict[str, Any]) -> dict[str, Any]:
        unit = str(args["unit"])
        if self.dry_run:
            return {"ok": True, "dry_run": True, "command": ["systemctl", "restart", unit]}
        return self._run_cmd(["systemctl", "restart", unit], timeout=30)
