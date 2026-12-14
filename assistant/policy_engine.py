"""Policy engine for the Inator AI Assistant."""

from __future__ import annotations

import os
import re
import time
import tomllib
from dataclasses import dataclass
from pathlib import Path
from typing import Any

PKG_NAME_RE = re.compile(r"^[a-z0-9][a-z0-9._+-]{0,63}$")


@dataclass(frozen=True)
class PolicyDecision:
    """Result of evaluating a tool call against policy.toml and privileged.toml."""

    decision: str  # "allow", "confirm", or "deny"
    tier: int
    reason: str
    command_preview: str | None = None


class PolicyEngine:
    """Evaluates typed tool calls against declarative TOML policy."""

    def __init__(
        self,
        policy_path: Path,
        privileged_path: Path,
        *,
        state_dir: Path,
        home_dir: Path | None = None,
        repo_root: Path | None = None,
    ) -> None:
        self.policy = tomllib.loads(policy_path.read_text(encoding="utf-8"))
        self.privileged = tomllib.loads(privileged_path.read_text(encoding="utf-8"))
        self.state_dir = state_dir
        self.state_dir.mkdir(parents=True, exist_ok=True)
        self.home_dir = (home_dir or Path.home()).resolve()
        self.repo_root = (repo_root or Path(__file__).resolve().parents[1]).resolve()
        self._tier2_timestamps: list[float] = []

    @property
    def freeze_path(self) -> Path:
        name = self.policy["kill_switch"]["freeze_file"]
        return self.state_dir / name

    def is_killed(self) -> bool:
        return self.freeze_path.exists()

    def activate_kill_switch(self, reason: str = "manual kill switch") -> None:
        self.freeze_path.write_text(
            f"killed_at={time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())}\nreason={reason}\n",
            encoding="utf-8",
        )

    def clear_kill_switch(self) -> None:
        if self.freeze_path.exists():
            self.freeze_path.unlink()

    def _expand(self, raw: str) -> Path:
        if raw == "~":
            return self.home_dir
        if raw.startswith("~/"):
            return (self.home_dir / raw[2:]).resolve()
        return Path(os.path.realpath(raw))

    @staticmethod
    def _is_within(path: Path, root: Path) -> bool:
        try:
            path.relative_to(root)
            return True
        except ValueError:
            return False

    def _tier_for_tool(self, tool: str) -> int | None:
        tiers = self.policy["tiers"]
        if tool in tiers["tier0_tools"]:
            return 0
        if tool in tiers["tier1_tools"]:
            return 1
        if tool in tiers["tier2_tools"]:
            return 2
        if tool in tiers["tier3_tools"]:
            return 3
        return None

    def _check_denied_path(self, target: Path, *, allow_repo_read: bool = False) -> str | None:
        for raw in self.policy["scopes"]["denied_paths"]:
            denied = self._expand(raw)
            if self._is_within(target, denied):
                return f"path '{target}' is inside denied scope '{denied}'"
        if not allow_repo_read:
            for raw in self.policy["scopes"]["protected_repo_paths"]:
                prot = (self.repo_root / raw).resolve()
                if self._is_within(target, prot):
                    return f"path '{target}' is protected assistant infrastructure"
        if self._is_within(target, self.state_dir.resolve()):
            return f"path '{target}' is inside protected assistant state directory"
        return None

    def _validate_path(self, raw_path: str, *, mode: str) -> tuple[bool, str]:
        if not raw_path or "\x00" in raw_path:
            return False, "invalid empty or NUL path"
        if raw_path.startswith("~/"):
            target = (self.home_dir / raw_path[2:]).resolve()
        elif raw_path == "~":
            target = self.home_dir
        else:
            target = Path(os.path.realpath(raw_path))

        denied_msg = self._check_denied_path(target, allow_repo_read=(mode == "read"))
        if denied_msg:
            return False, denied_msg

        if mode == "read":
            roots = [self._expand(r) for r in self.policy["scopes"]["read_roots"]]
            if any(self._is_within(target, r) for r in roots):
                return True, str(target)
            return False, f"read path '{target}' is outside allowed read_roots"

        if mode == "write":
            roots = [self._expand(r) for r in self.policy["scopes"]["write_roots"]]
            if any(self._is_within(target, r) for r in roots):
                return True, str(target)
            return False, f"write path '{target}' is outside allowed write_roots"

        return False, f"unknown path mode '{mode}'"

    def evaluate(self, tool: str, args: dict[str, Any]) -> PolicyDecision:
        """Evaluate whether a tool call is allowed, requires confirmation, or is denied."""
        if self.is_killed():
            return PolicyDecision("deny", 3, "kill switch is active")

        tier = self._tier_for_tool(tool)
        if tier is None:
            return PolicyDecision("deny", 3, f"unknown tool '{tool}'")

        if tier == 3:
            return PolicyDecision("deny", 3, f"tier-3 tool '{tool}' is denied by policy")

        if tool in ("list_files", "read_file"):
            ok, msg = self._validate_path(str(args.get("path", "")), mode="read")
            if not ok:
                return PolicyDecision("deny", tier, msg)
            return PolicyDecision("allow", 0, "tier-0 read within allowed scope")

        if tier == 0:
            return PolicyDecision("allow", 0, "tier-0 read-only query")

        if tool in ("write_workspace_file", "mkdir_workspace"):
            ok, msg = self._validate_path(str(args.get("path", "")), mode="write")
            if not ok:
                return PolicyDecision("deny", tier, msg)
            return PolicyDecision("allow", 1, "tier-1 reversible change within write_roots")

        if tool == "undo_last_edit":
            return PolicyDecision("allow", 1, "tier-1 undo within write_roots")

        if tool == "desktop_set_wallpaper":
            raw_wp = str(args.get("path", "/usr/share/wallpapers/Inator/contents/images/2720x1530.png"))
            wp_path = self._expand(raw_wp)
            denied_msg = self._check_denied_path(wp_path)
            if denied_msg:
                return PolicyDecision("deny", 1, denied_msg)
            if wp_path.suffix.lower() not in (".png", ".jpg", ".jpeg", ".webp"):
                return PolicyDecision("deny", 1, "wallpaper must be a .png, .jpg, .jpeg, or .webp image")
            allowed_wp_roots = [self.home_dir, Path("/usr/share/wallpapers").resolve()]
            if not any(self._is_within(wp_path, r) for r in allowed_wp_roots):
                return PolicyDecision("deny", 1, f"wallpaper '{wp_path}' outside allowed wallpaper roots")
            return PolicyDecision("allow", 1, "tier-1 desktop wallpaper update")

        if tool in ("desktop_open_app", "desktop_open_url", "desktop_notify"):
            return PolicyDecision("allow", 1, f"tier-1 typed desktop action '{tool}'")

        if tier == 2:
            now = time.monotonic()
            window = float(self.policy["rate_limits"]["tier2_window_seconds"])
            burst_max = int(self.policy["rate_limits"]["tier2_burst_max"])
            self._tier2_timestamps = [t for t in self._tier2_timestamps if now - t <= window]
            if len(self._tier2_timestamps) >= burst_max:
                return PolicyDecision("deny", 2, "tier-2 burst rate limit exceeded")

            ops = self.privileged.get("operations", {})
            if tool == "inv_install":
                pkg = str(args.get("package", ""))
                if not PKG_NAME_RE.match(pkg):
                    return PolicyDecision("deny", 2, f"invalid package name '{pkg}'")
                spec = ops.get("inv_install", {})
                cmd = f"{spec.get('binary', '/usr/bin/inv')} {spec.get('subcommand', 'install')} {pkg}"
                self._tier2_timestamps.append(now)
                return PolicyDecision("confirm", 2, "tier-2 privileged package install", command_preview=cmd)

            if tool == "service_restart":
                unit = str(args.get("unit", ""))
                spec = ops.get("service_restart", {})
                allowed_units = spec.get("allowed_units", [])
                if unit not in allowed_units:
                    return PolicyDecision("deny", 2, f"unit '{unit}' is not in privileged.toml allowed_units")
                cmd = f"{spec.get('binary', '/usr/bin/systemctl')} {spec.get('subcommand', 'restart')} {unit}"
                self._tier2_timestamps.append(now)
                return PolicyDecision("confirm", 2, "tier-2 privileged service restart", command_preview=cmd)

        return PolicyDecision("deny", 3, f"no policy rule matched tool '{tool}'")
