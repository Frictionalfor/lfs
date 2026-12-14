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
    env["LFS_WALLPAPERS_DIR"] = os.path.join(tmp, "wallpapers")
    env.pop("WAYLAND_DISPLAY", None)

    subprocess.run(["python3", os.path.join(repo_root, "theme", "make_wallpapers.py"), env["LFS_WALLPAPERS_DIR"]], check=True)
    assert os.path.isfile(os.path.join(env["LFS_WALLPAPERS_DIR"], "midnight.png"))

    out = subprocess.check_output([cli, "list"], env=env, text=True).splitlines()
    expected = {
        "inator-dark", "tokyo-night", "catppuccin", "gruvbox",
        "nord", "rose-pine", "kanagawa", "everforest",
        "midnight", "daylight", "amber",
    }
    assert expected.issubset(set(out)), out

    subprocess.run([cli, "apply", "tokyo-night"], env=env, check=True)
    assert subprocess.check_output([cli, "current"], env=env, text=True).strip() == "tokyo-night"
    foot_txt = open(os.path.join(tmp, "foot", "foot.ini")).read()
    assert "regular0=15161e" in foot_txt and "bright7=c0caf5" in foot_txt
    nvim_lua = open(os.path.join(tmp, "nvim", "lua", "inator_theme.lua")).read()
    assert "tokyo-night" in nvim_lua and "vim.api.nvim_set_hl" in nvim_lua

    subprocess.run([cli, "apply", "daylight"], env=env, check=True)
    cur = subprocess.check_output([cli, "current"], env=env, text=True).strip()
    assert cur == "daylight", cur
    assert "eff1f5" in open(os.path.join(tmp, "labwc", "themerc")).read()
    assert "background=e6e9ef" in open(os.path.join(tmp, "foot", "foot.ini")).read()
    assert open(os.path.join(tmp, "lfs-desktop", "wallpaper")).read().strip().endswith("daylight.png")

    subprocess.run([cli, "wallpaper", "next"], env=env, check=True)
    assert open(os.path.join(tmp, "lfs-desktop", "wallpaper")).read().strip().endswith("midnight.png")

    subprocess.run([cli, "reset"], env=env, check=True)
    assert not os.path.exists(os.path.join(tmp, "lfs-desktop", "theme.conf"))
    assert not os.path.exists(os.path.join(tmp, "labwc", "themerc"))
    assert "background=1e1e2e" in open(os.path.join(tmp, "foot", "foot.ini")).read()

print("test_theme_cli: PASS")
