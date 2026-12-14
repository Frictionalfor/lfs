# Supervised System Services (M5)

Every systemd unit in the **Required Services** list below must start automatically on boot (`is-enabled`), be active (`is-active`), and survive both service restart (`systemctl restart`) and full VM reboot.

## Required Services

| Unit | Role | Config / Source |
|---|---|---|
| `systemd-journald.service` | System logging | Built-in systemd |
| `dbus.service` | D-Bus system message bus | LFS 13.1 Ch 8 (`dbus`) |
| `systemd-networkd.service` | Persistent IPv4 DHCP networking | `/etc/systemd/network/10-eth-dhcp.network` |
| `systemd-resolved.service` | DNS stub resolver | `/etc/resolv.conf` -> `/run/systemd/resolve/stub-resolv.conf` |
| `sshd.service` | OpenSSH server (key authentication only) | `/etc/ssh/sshd_config`, `blfs-systemd-units` |
| `seatd.service` | Seat management daemon (`-g seat`) for DRM/input access | `/usr/lib/systemd/system/seatd.service` |
| `polkit.service` | PolicyKit authorization daemon for KDE/SDDM | `polkit-127` |
| `sddm.service` | KDE Plasma 6 display manager (`D-13`, Qt 6) | `/etc/sddm.conf.d/inator.conf` |
| `lfspkg-repo.service` | Local signed package repository HTTP server (`127.0.0.1:8088`) | `/usr/lib/systemd/system/lfspkg-repo.service` |
| `serial-getty@ttyS0.service` | Serial console login prompt | `/etc/systemd/system/serial-getty@ttyS0.service.d/noclear.conf` |

## Required Timers

| Unit | Role | Config / Source |
|---|---|---|
| `update-pki.timer` | Weekly Mozilla CA store update (`make-ca`) | `make-ca` (`systemd` unit) |
