CC ?= cc
CFLAGS ?= -O2 -Wall -Wextra -Werror -Icommon -Ibuild
PREFIX ?= /usr
BINDIR ?= $(PREFIX)/bin
DATADIR ?= $(PREFIX)/share
WAYLAND_PROTOCOLS_DIR := $(shell pkg-config --variable=pkgdatadir wayland-protocols 2>/dev/null || echo /usr/share/wayland-protocols)

WL_CFLAGS := $(shell pkg-config --cflags wayland-client cairo pangocairo xkbcommon 2>/dev/null)
WL_LIBS   := $(shell pkg-config --libs wayland-client cairo pangocairo xkbcommon 2>/dev/null) -lm
DBUS_CFLAGS := $(shell pkg-config --cflags dbus-1 2>/dev/null)
DBUS_LIBS   := $(shell pkg-config --libs dbus-1 2>/dev/null)
HAVE_DOCVIEW := $(shell pkg-config --exists gtk+-3.0 libarchive 2>/dev/null && echo 1 || echo 0)
ifeq ($(HAVE_DOCVIEW),1)
GTK_CFLAGS := $(shell pkg-config --cflags gtk+-3.0 libarchive 2>/dev/null)
GTK_LIBS   := $(shell pkg-config --libs gtk+-3.0 libarchive 2>/dev/null)
endif

PROTO_DIR := build
COMMON_SRCS := common/theme.c common/wl_app.c common/desktop_entry.c \
               $(PROTO_DIR)/xdg-shell-client-protocol.c \
               $(PROTO_DIR)/wlr-layer-shell-unstable-v1-client-protocol.c

BINS := $(PROTO_DIR)/lfs-panel \
        $(PROTO_DIR)/lfs-launcher \
        $(PROTO_DIR)/lfs-settings \
        $(PROTO_DIR)/lfs-notifyd \
        $(PROTO_DIR)/lfs-notify-send \
        $(PROTO_DIR)/lfs-files \
        $(PROTO_DIR)/lfs-widgets
ifeq ($(HAVE_DOCVIEW),1)
BINS += $(PROTO_DIR)/lfs-docview
endif

.PHONY: all clean test install uninstall \
        install-theme uninstall-theme \
        install-panel uninstall-panel \
        install-launcher uninstall-launcher \
        install-settings uninstall-settings \
        install-notify uninstall-notify \
        install-files uninstall-files \
        install-widgets uninstall-widgets \
        install-docview uninstall-docview

all: $(BINS)

$(PROTO_DIR):
	mkdir -p $(PROTO_DIR)

$(PROTO_DIR)/xdg-shell-client-protocol.h: $(WAYLAND_PROTOCOLS_DIR)/stable/xdg-shell/xdg-shell.xml | $(PROTO_DIR)
	wayland-scanner client-header $< $@

$(PROTO_DIR)/xdg-shell-client-protocol.c: $(WAYLAND_PROTOCOLS_DIR)/stable/xdg-shell/xdg-shell.xml | $(PROTO_DIR)
	wayland-scanner private-code $< $@

$(PROTO_DIR)/wlr-layer-shell-unstable-v1-client-protocol.h: protocols/wlr-layer-shell-unstable-v1.xml | $(PROTO_DIR)
	wayland-scanner client-header $< $@

$(PROTO_DIR)/wlr-layer-shell-unstable-v1-client-protocol.c: protocols/wlr-layer-shell-unstable-v1.xml | $(PROTO_DIR)
	wayland-scanner private-code $< $@

PROTO_HDRS := $(PROTO_DIR)/xdg-shell-client-protocol.h $(PROTO_DIR)/wlr-layer-shell-unstable-v1-client-protocol.h

$(PROTO_DIR)/lfs-panel: panel/main.c $(COMMON_SRCS) $(PROTO_HDRS) | $(PROTO_DIR)
	$(CC) $(CFLAGS) $(WL_CFLAGS) -o $@ panel/main.c $(COMMON_SRCS) $(WL_LIBS)

$(PROTO_DIR)/lfs-launcher: launcher/main.c $(COMMON_SRCS) $(PROTO_HDRS) | $(PROTO_DIR)
	$(CC) $(CFLAGS) $(WL_CFLAGS) -o $@ launcher/main.c $(COMMON_SRCS) $(WL_LIBS)

$(PROTO_DIR)/lfs-settings: settings/main.c $(COMMON_SRCS) $(PROTO_HDRS) | $(PROTO_DIR)
	$(CC) $(CFLAGS) $(WL_CFLAGS) -o $@ settings/main.c $(COMMON_SRCS) $(WL_LIBS)

$(PROTO_DIR)/lfs-notifyd: notify/main.c notify/notify_queue.c $(COMMON_SRCS) $(PROTO_HDRS) | $(PROTO_DIR)
	$(CC) $(CFLAGS) $(WL_CFLAGS) $(DBUS_CFLAGS) -o $@ notify/main.c notify/notify_queue.c $(COMMON_SRCS) $(WL_LIBS) $(DBUS_LIBS)

$(PROTO_DIR)/lfs-notify-send: notify/notify_send.c | $(PROTO_DIR)
	$(CC) $(CFLAGS) $(DBUS_CFLAGS) -o $@ notify/notify_send.c $(DBUS_LIBS)

$(PROTO_DIR)/lfs-files: files/main.c files/files_model.c $(COMMON_SRCS) $(PROTO_HDRS) | $(PROTO_DIR)
	$(CC) $(CFLAGS) $(WL_CFLAGS) -o $@ files/main.c files/files_model.c $(COMMON_SRCS) $(WL_LIBS)

$(PROTO_DIR)/lfs-docview: docview/main.c docview/doc_parser.c | $(PROTO_DIR)
	$(CC) $(CFLAGS) $(GTK_CFLAGS) -Idocview -o $@ docview/main.c docview/doc_parser.c $(GTK_LIBS)

$(PROTO_DIR)/lfs-widgets: widgets/main.c widgets/widgets_data.c $(COMMON_SRCS) $(PROTO_HDRS) | $(PROTO_DIR)
	$(CC) $(CFLAGS) $(WL_CFLAGS) -Iwidgets -o $@ widgets/main.c widgets/widgets_data.c $(COMMON_SRCS) $(WL_LIBS)

test: | $(PROTO_DIR)
	$(CC) -O2 -Wall -Wextra -Werror -Icommon -o $(PROTO_DIR)/test_theme tests/test_theme.c common/theme.c
	$(CC) -O2 -Wall -Wextra -Werror -Icommon -o $(PROTO_DIR)/test_desktop_entry tests/test_desktop_entry.c common/desktop_entry.c
	$(CC) -O2 -Wall -Wextra -Werror -Inotify -o $(PROTO_DIR)/test_notify_queue tests/test_notify_queue.c notify/notify_queue.c
	$(CC) -O2 -Wall -Wextra -Werror -Ifiles -o $(PROTO_DIR)/test_files_model tests/test_files_model.c files/files_model.c
	$(CC) -O2 -Wall -Wextra -Werror -Idocview -o $(PROTO_DIR)/test_doc_parser tests/test_doc_parser.c docview/doc_parser.c
	$(CC) -O2 -Wall -Wextra -Werror -Iwidgets -o $(PROTO_DIR)/test_widgets_data tests/test_widgets_data.c widgets/widgets_data.c -lm
	$(PROTO_DIR)/test_theme
	$(PROTO_DIR)/test_desktop_entry
	$(PROTO_DIR)/test_notify_queue
	$(PROTO_DIR)/test_files_model
	$(PROTO_DIR)/test_doc_parser
	$(PROTO_DIR)/test_widgets_data
	python3 tests/test_theme_cli.py

install-theme:
	install -Dm755 theme/lfs-theme $(DESTDIR)$(BINDIR)/lfs-theme
	install -d $(DESTDIR)$(DATADIR)/lfs-desktop/themes $(DESTDIR)$(DATADIR)/lfs-desktop/wallpapers $(DESTDIR)$(DATADIR)/pixmaps
	install -m644 theme/themes/*.conf $(DESTDIR)$(DATADIR)/lfs-desktop/themes/
	python3 theme/make_wallpapers.py $(DESTDIR)$(DATADIR)/lfs-desktop/wallpapers
	if [ -f ../assets/wallpapers/InatorTuxDesktopWallpaper.png ]; then \
		install -Dm644 ../assets/wallpapers/InatorTuxDesktopWallpaper.png $(DESTDIR)$(DATADIR)/lfs-desktop/wallpapers/inator-default.png; \
	fi
	if [ -f ../assets/logos/InatorTuxLogo.png ]; then \
		install -Dm644 ../assets/logos/InatorTuxLogo.png $(DESTDIR)$(DATADIR)/lfs-desktop/inator-logo.png; \
		install -Dm644 ../assets/logos/InatorTuxLogo.png $(DESTDIR)$(DATADIR)/pixmaps/inator-logo.png; \
	fi

uninstall-theme:
	rm -f $(DESTDIR)$(BINDIR)/lfs-theme $(DESTDIR)$(DATADIR)/lfs-desktop/inator-logo.png $(DESTDIR)$(DATADIR)/pixmaps/inator-logo.png
	rm -rf $(DESTDIR)$(DATADIR)/lfs-desktop/themes $(DESTDIR)$(DATADIR)/lfs-desktop/wallpapers

install-panel: $(PROTO_DIR)/lfs-panel
	install -Dm755 $(PROTO_DIR)/lfs-panel $(DESTDIR)$(BINDIR)/lfs-panel
	install -Dm644 data/lfs-terminal.desktop $(DESTDIR)$(DATADIR)/applications/lfs-terminal.desktop
	install -Dm644 data/lfs-editor.desktop $(DESTDIR)$(DATADIR)/applications/lfs-editor.desktop

uninstall-panel:
	rm -f $(DESTDIR)$(BINDIR)/lfs-panel $(DESTDIR)$(DATADIR)/applications/lfs-terminal.desktop $(DESTDIR)$(DATADIR)/applications/lfs-editor.desktop

install-launcher: $(PROTO_DIR)/lfs-launcher
	install -Dm755 $(PROTO_DIR)/lfs-launcher $(DESTDIR)$(BINDIR)/lfs-launcher
	install -Dm755 launcher/lfs-open-launcher $(DESTDIR)$(BINDIR)/lfs-open-launcher
	install -Dm755 launcher/lfs-open-app $(DESTDIR)$(BINDIR)/lfs-open-app

uninstall-launcher:
	rm -f $(DESTDIR)$(BINDIR)/lfs-launcher $(DESTDIR)$(BINDIR)/lfs-open-app

install-settings: $(PROTO_DIR)/lfs-settings
	install -Dm755 $(PROTO_DIR)/lfs-settings $(DESTDIR)$(BINDIR)/lfs-settings
	install -Dm644 data/lfs-settings.desktop $(DESTDIR)$(DATADIR)/applications/lfs-settings.desktop

uninstall-settings:
	rm -f $(DESTDIR)$(BINDIR)/lfs-settings $(DESTDIR)$(DATADIR)/applications/lfs-settings.desktop

install-notify: $(PROTO_DIR)/lfs-notifyd $(PROTO_DIR)/lfs-notify-send
	install -Dm755 $(PROTO_DIR)/lfs-notifyd $(DESTDIR)$(BINDIR)/lfs-notifyd
	install -Dm755 $(PROTO_DIR)/lfs-notify-send $(DESTDIR)$(BINDIR)/lfs-notify-send

uninstall-notify:
	rm -f $(DESTDIR)$(BINDIR)/lfs-notifyd $(DESTDIR)$(BINDIR)/lfs-notify-send

install-files: $(PROTO_DIR)/lfs-files
	install -Dm755 $(PROTO_DIR)/lfs-files $(DESTDIR)$(BINDIR)/lfs-files
	install -Dm644 data/lfs-files.desktop $(DESTDIR)$(DATADIR)/applications/lfs-files.desktop

uninstall-files:
	rm -f $(DESTDIR)$(BINDIR)/lfs-files $(DESTDIR)$(DATADIR)/applications/lfs-files.desktop

install-docview:
ifeq ($(HAVE_DOCVIEW),1)
	$(MAKE) $(PROTO_DIR)/lfs-docview
	install -Dm755 $(PROTO_DIR)/lfs-docview $(DESTDIR)$(BINDIR)/lfs-docview
	install -Dm644 data/lfs-docview.desktop $(DESTDIR)$(DATADIR)/applications/lfs-docview.desktop
endif

uninstall-docview:
	rm -f $(DESTDIR)$(BINDIR)/lfs-docview $(DESTDIR)$(DATADIR)/applications/lfs-docview.desktop

install-widgets: $(PROTO_DIR)/lfs-widgets
	install -Dm755 $(PROTO_DIR)/lfs-widgets $(DESTDIR)$(BINDIR)/lfs-widgets
	install -Dm755 widgets/lfs-toggle-widgets $(DESTDIR)$(BINDIR)/lfs-toggle-widgets

uninstall-widgets:
	rm -f $(DESTDIR)$(BINDIR)/lfs-widgets $(DESTDIR)$(BINDIR)/lfs-toggle-widgets

install: install-theme install-panel install-launcher install-settings install-notify install-files install-widgets install-docview

uninstall: uninstall-theme uninstall-panel uninstall-launcher uninstall-settings uninstall-notify uninstall-files uninstall-widgets uninstall-docview

clean:
	rm -rf $(PROTO_DIR)
