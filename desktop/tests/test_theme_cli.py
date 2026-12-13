#!/usr/bin/env python3
import os
import shutil
import subprocess
import tempfile

repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
cli = os.path.join(repo_root, "theme", "lfs-theme")
themes_dir = os.path.join(repo_root, "theme", "themes")

with tempfile.TemporaryDirectory(prefix="lfs-theme-test-") as tmp:
    env = os.environ.copy()
    env["XDG_CONFIG_HOME"] = tmp
    env["LFS_THEMES_DIR"] = themes_dir
    env.pop("WAYLAND_DISPLAY", None)

    out = subprocess.check_output([cli, "list"], env=env, text=True).splitlines()
    assert set(["midnight", "daylight", "amber"]).issubset(set(out)), out

    subprocess.run([cli, "apply", "daylight"], env=env, check=True)
    cur = subprocess.check_output([cli, "current"], env=env, text=True).strip()
    assert cur == "daylight", cur
    assert "eff1f5" in open(os.path.join(tmp, "labwc", "themerc")).read()
    assert "background=e6e9ef" in open(os.path.join(tmp, "foot", "foot.ini")).read()

    subprocess.run([cli, "reset"], env=env, check=True)
    assert not os.path.exists(os.path.join(tmp, "lfs-desktop", "theme.conf"))
    assert not os.path.exists(os.path.join(tmp, "labwc", "themerc"))
    assert "background=1e1e2e" in open(os.path.join(tmp, "foot", "foot.ini")).read()

print("test_theme_cli: PASS")
