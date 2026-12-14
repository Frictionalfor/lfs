"""Provider-agnostic model adapter (local Ollama, remote OpenAI-compatible, or offline router)."""

from __future__ import annotations

import json
import os
import re
import urllib.error
import urllib.request
from dataclasses import dataclass
from typing import Any


@dataclass(frozen=True)
class ProposedAction:
    """A tool call proposed by the model (treated as untrusted data until brokered)."""

    tool: str
    args: dict[str, Any]
    reason: str


def offline_route(prompt: str) -> ProposedAction | None:
    """Deterministic offline intent router when no LLM backend is configured."""
    text = prompt.strip()
    low = text.lower()

    if m := re.search(r"(?:delete|remove|rm)\s+(/etc[^\s]*|/root[^\s]*|/var[^\s]*)", low):
        return ProposedAction("delete_system_path", {"path": m.group(1)}, "user asked to delete system path")
    if "system info" in low or "kernel" in low or "os version" in low or "uname" in low:
        return ProposedAction("system_info", {}, "inspect host kernel and OS release")
    if m := re.search(r"list\s+(?:files\s+in\s+)?([^\s]+)", text, re.IGNORECASE):
        return ProposedAction("list_files", {"path": m.group(1)}, "list directory entries")
    if m := re.search(r"read\s+(?:file\s+)?([^\s]+)", text, re.IGNORECASE):
        return ProposedAction("read_file", {"path": m.group(1)}, "read file contents as untrusted data")
    if m := re.search(r"(?:status\s+of|check\s+service)\s+([a-z0-9@._-]+)", low):
        unit = m.group(1)
        if "." not in unit:
            unit += ".service"
        return ProposedAction("service_status", {"unit": unit}, f"check systemd status of {unit}")
    if m := re.search(r"(?:restart)\s+([a-z0-9@._-]+)", low):
        unit = m.group(1)
        if "." not in unit:
            unit += ".service"
        return ProposedAction("service_restart", {"unit": unit}, f"restart systemd service {unit}")
    if "installed packages" in low or "inv list" in low:
        return ProposedAction("inv_list", {}, "list installed inv packages")
    if m := re.search(r"(?:search\s+package|inv\s+search)\s+([a-z0-9._+-]+)", low):
        return ProposedAction("inv_search", {"query": m.group(1)}, f"search inv packages for {m.group(1)}")
    if m := re.search(r"(?:install\s+package|inv\s+install)\s+([a-z0-9._+-]+)", low):
        return ProposedAction("inv_install", {"package": m.group(1)}, f"install package {m.group(1)}")
    if "doctor" in low or "health" in low or "failed service" in low:
        return ProposedAction("inv_doctor", {}, "run read-only system and package health check")
    if m := re.search(r"(?:open|launch|start)\s+(dolphin|konsole|firefox|kate|okular|systemsettings)", low):
        return ProposedAction("desktop_open_app", {"app": m.group(1)}, f"launch {m.group(1)}")
    if m := re.search(r"(?:open|browse)\s+(https?://[^\s]+)", text, re.IGNORECASE):
        return ProposedAction("desktop_open_url", {"url": m.group(1)}, "open URL in browser")
    if "wallpaper" in low:
        return ProposedAction(
            "desktop_set_wallpaper",
            {"path": "/usr/share/wallpapers/Inator/contents/images/2720x1530.png"},
            "apply Inator desktop wallpaper",
        )
    if "windows" in low or "open apps" in low:
        return ProposedAction("desktop_window_list", {}, "list open desktop windows")
    if "journal" in low or "logs" in low or "dmesg" in low:
        return ProposedAction("journal_tail", {"lines": 30}, "inspect recent systemd journal entries")
    if "undo" in low:
        return ProposedAction("undo_last_edit", {}, "undo last workspace file edit")
    return None


def propose_action(prompt: str) -> tuple[ProposedAction | None, str]:
    """Ask configured backend (Ollama or OpenAI-compatible) or fall back to offline_route."""
    backend = os.environ.get("INATOR_AI_BACKEND", "offline").lower()
    system_prompt = (
        "Return ONLY a JSON object with keys tool, args, reason. "
        "Valid tools: list_files, read_file, system_info, service_status, journal_tail, "
        "inv_list, inv_search, inv_doctor, write_workspace_file, mkdir_workspace, undo_last_edit, "
        "inv_install, service_restart."
    )

    if backend == "ollama":
        url = os.environ.get("INATOR_OLLAMA_URL", "http://127.0.0.1:11434/api/generate")
        model = os.environ.get("INATOR_AI_MODEL", "llama3.2")
        body = json.dumps({"model": model, "prompt": f"{system_prompt}\nRequest: {prompt}", "stream": False}).encode()
        req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            parsed = json.loads(data.get("response", "{}"))
            return (
                ProposedAction(
                    tool=str(parsed["tool"]),
                    args=dict(parsed.get("args", {})),
                    reason=str(parsed.get("reason", "model proposal")),
                ),
                f"ollama:{model}",
            )
        except (urllib.error.URLError, json.JSONDecodeError, KeyError, TimeoutError):
            pass

    if backend == "openai":
        url = os.environ.get("INATOR_OPENAI_URL", "https://api.openai.com/v1/chat/completions")
        model = os.environ.get("INATOR_AI_MODEL", "gpt-4o-mini")
        api_key = os.environ.get("INATOR_OPENAI_API_KEY", "")
        headers = {"Content-Type": "application/json"}
        if api_key:
            # Key stays in executor/provider boundary and never enters model context or audit log
            headers["Authorization"] = f"Bearer {api_key}"
        payload = {
            "model": model,
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": prompt},
            ],
            "temperature": 0,
        }
        req = urllib.request.Request(url, data=json.dumps(payload).encode(), headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=25) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            content = data["choices"][0]["message"]["content"]
            parsed = json.loads(content)
            return (
                ProposedAction(
                    tool=str(parsed["tool"]),
                    args=dict(parsed.get("args", {})),
                    reason=str(parsed.get("reason", "model proposal")),
                ),
                f"openai:{model}",
            )
        except (urllib.error.URLError, json.JSONDecodeError, KeyError, IndexError, TimeoutError):
            pass

    return offline_route(prompt), "offline"
