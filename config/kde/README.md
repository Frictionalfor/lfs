# Inator KDE Plasma 6 Configuration (`D-13`)

This directory holds Inator's default **KDE Plasma 6** themes and session configs, installed by `scripts/build/23-build-kde.sh` into `/usr/share/plasma/desktoptheme/`, `/usr/share/aurorae/themes/`, `/etc/xdg/`, and `/home/lfsuser/.config/`.

## Contents
- `themes/ROUNDED-COLOR-OPAQUE-CUSTOM/` — Plasma desktop style (from `Nadir-Alishly/kde-plasma-rice`, wallpapers excluded).
- `themes/Sweet-Dark-transparent-Custom/` — Aurorae window decoration theme (from `Nadir-Alishly/kde-plasma-rice`).
- `defaults/kdeglobals` — `BreezeDark` global scheme & `Breeze` widget style.
- `defaults/plasmarc` — selects `ROUNDED-COLOR-OPAQUE-CUSTOM`.
- `defaults/kwinrc` — enables blur, 4 virtual desktops, and `__aurorae__svg__Sweet-Dark-transparent-Custom`.
- `defaults/kscreenlockerrc` — lock screen wallpaper set to `/usr/share/wallpapers/Inator/contents/images/2720x1530.png`.
- `defaults/plasma-org.kde.plasma.desktop-appletsrc` — top floating panel (`30px`, Kickoff with `inator-logo.png`, Global Menu, Digital Clock, Pager, System Tray) and bottom auto-hide floating dock (`60px`, pinned Firefox, Dolphin, Konsole, System Settings, Evince, Gnumeric), using Inator's default wallpaper (`assets/wallpapers/InatorTuxDesktopWallpaper.png`).
