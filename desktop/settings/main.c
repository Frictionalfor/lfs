#define _POSIX_C_SOURCE 200809L
#include "../common/wl_app.h"

#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/utsname.h>
#include <unistd.h>
#include <xkbcommon/xkbcommon-keysyms.h>

typedef struct {
    int active_tab; /* 0 = Appearance, 1 = System & Net, 2 = Services */
    char hostname[64];
    char kernel[64];
    char ip_addr[64];
    char svc_status[5][48];
} settings_state_t;

static const char *THEMES[] = {"midnight", "daylight", "amber"};
static const char *SVCS[] = {
    "seatd.service",
    "sshd.service",
    "systemd-networkd.service",
    "systemd-resolved.service",
    "dbus.service",
};

static void query_system(settings_state_t *st) {
    if (gethostname(st->hostname, sizeof(st->hostname)) != 0) {
        snprintf(st->hostname, sizeof(st->hostname), "lfs-distro");
    }
    struct utsname uts;
    if (uname(&uts) == 0) {
        snprintf(st->kernel, sizeof(st->kernel), "%s %s", uts.sysname, uts.release);
    } else {
        snprintf(st->kernel, sizeof(st->kernel), "Linux");
    }

    snprintf(st->ip_addr, sizeof(st->ip_addr), "offline");
    struct ifaddrs *ifap = NULL;
    if (getifaddrs(&ifap) == 0) {
        for (struct ifaddrs *ifa = ifap; ifa; ifa = ifa->ifa_next) {
            if (!ifa->ifa_addr || ifa->ifa_addr->sa_family != AF_INET) continue;
            if (ifa->ifa_flags & IFF_LOOPBACK) continue;
            char addr[INET_ADDRSTRLEN];
            struct sockaddr_in *sin = (struct sockaddr_in *)ifa->ifa_addr;
            if (inet_ntop(AF_INET, &sin->sin_addr, addr, sizeof(addr))) {
                snprintf(st->ip_addr, sizeof(st->ip_addr), "%s (%s)", addr, ifa->ifa_name);
                break;
            }
        }
        freeifaddrs(ifap);
    }

    for (size_t i = 0; i < 5; i++) {
        char cmd[128];
        snprintf(cmd, sizeof(cmd), "systemctl is-active %s 2>/dev/null || echo inactive", SVCS[i]);
        FILE *fp = popen(cmd, "r");
        char out[32] = "unknown";
        if (fp) {
            if (fgets(out, sizeof(out), fp)) {
                out[strcspn(out, "\r\n")] = '\0';
            }
            pclose(fp);
        }
        snprintf(st->svc_status[i], sizeof(st->svc_status[i]), "%s", out);
    }
}

static void apply_theme(wl_app_t *app, const char *name) {
    char cmd[128];
    snprintf(cmd, sizeof(cmd), "lfs-theme apply %s >/dev/null 2>&1", name);
    int rc = system(cmd);
    (void)rc;
    wl_app_reload_theme(app);
}

static void on_draw(wl_app_t *app, cairo_t *cr, int width, int height, void *userdata) {
    settings_state_t *st = userdata;

    wl_set_rgba(cr, app->theme.surface);
    cairo_rectangle(cr, 0, 0, width, height);
    cairo_fill(cr);

    /* Header bar */
    wl_set_rgba(cr, app->theme.bg);
    cairo_rectangle(cr, 0, 0, width, 54);
    cairo_fill(cr);
    wl_draw_text(cr, app->theme.font_ui, app->theme.fg, 18, 0, 260, "LFS Distro Settings", 1, 54);

    /* Tab buttons */
    const char *tabs[3] = {"1. Appearance", "2. System & Net", "3. Services"};
    for (int i = 0; i < 3; i++) {
        int bx = 220 + i * 136;
        bool active = (st->active_tab == i);
        wl_set_rgba(cr, active ? app->theme.accent : app->theme.surface_alt);
        wl_draw_rounded_rect(cr, bx, 10, 128, 34, 6.0);
        cairo_fill(cr);
        wl_draw_text(cr, app->theme.font_ui, active ? app->theme.accent_fg : app->theme.fg,
                     bx + 10, 10, 108, tabs[i], 1, 34);
    }

    int body_y = 74;
    if (st->active_tab == 0) {
        char hdr[96];
        snprintf(hdr, sizeof(hdr), "Active Theme: %s  (click a theme or press m / d / a)", app->theme.name);
        wl_draw_text(cr, app->theme.font_ui, app->theme.fg, 22, body_y, width - 44, hdr, 0, 24);

        for (int i = 0; i < 3; i++) {
            int y = body_y + 42 + i * 64;
            bool cur = (strcmp(app->theme.name, THEMES[i]) == 0);
            wl_set_rgba(cr, cur ? app->theme.accent : app->theme.surface_alt);
            wl_draw_rounded_rect(cr, 22, y, width - 44, 52, 6.0);
            cairo_fill(cr);

            char label[96];
            snprintf(label, sizeof(label), "%s%s", THEMES[i], cur ? "   [active]" : "");
            wl_draw_text(cr, app->theme.font_ui, cur ? app->theme.accent_fg : app->theme.fg,
                         38, y, width - 76, label, 1, 52);
        }
    } else if (st->active_tab == 1) {
        char lines[4][128];
        snprintf(lines[0], sizeof(lines[0]), "Hostname:    %s", st->hostname);
        snprintf(lines[1], sizeof(lines[1]), "Kernel:      %s", st->kernel);
        snprintf(lines[2], sizeof(lines[2]), "Network IP:  %s", st->ip_addr);
        snprintf(lines[3], sizeof(lines[3]), "Compositor:  Labwc (wlroots Wayland)");
        for (int i = 0; i < 4; i++) {
            int y = body_y + i * 48;
            wl_set_rgba(cr, app->theme.bg);
            wl_draw_rounded_rect(cr, 22, y, width - 44, 38, 6.0);
            cairo_fill(cr);
            wl_draw_text(cr, app->theme.font_mono, app->theme.fg, 34, y, width - 68, lines[i], 1, 38);
        }
    } else {
        for (int i = 0; i < 5; i++) {
            int y = body_y + i * 48;
            bool ok = (strcmp(st->svc_status[i], "active") == 0);
            wl_set_rgba(cr, app->theme.bg);
            wl_draw_rounded_rect(cr, 22, y, width - 44, 38, 6.0);
            cairo_fill(cr);
            char row[128];
            snprintf(row, sizeof(row), "%-28s  %s", SVCS[i], st->svc_status[i]);
            wl_draw_text(cr, app->theme.font_mono, ok ? app->theme.accent : app->theme.urgent,
                         34, y, width - 68, row, 1, 38);
        }
    }
}

static void on_key(wl_app_t *app, xkb_keysym_t sym, const char *utf8, uint32_t mods, void *userdata) {
    (void)utf8; (void)mods;
    settings_state_t *st = userdata;
    if (sym == XKB_KEY_Escape || sym == XKB_KEY_q) {
        wl_app_quit(app);
    } else if (sym == XKB_KEY_1) {
        st->active_tab = 0;
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_2) {
        query_system(st);
        st->active_tab = 1;
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_3) {
        query_system(st);
        st->active_tab = 2;
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_m) {
        apply_theme(app, "midnight");
    } else if (sym == XKB_KEY_d) {
        apply_theme(app, "daylight");
    } else if (sym == XKB_KEY_a) {
        apply_theme(app, "amber");
    }
}

static void on_pointer(wl_app_t *app, int x, int y, uint32_t button, bool pressed, bool motion, void *userdata) {
    if (motion || !pressed || button != 0x110) return;
    settings_state_t *st = userdata;
    if (y >= 10 && y <= 44) {
        for (int i = 0; i < 3; i++) {
            int bx = 220 + i * 136;
            if (x >= bx && x <= bx + 128) {
                query_system(st);
                st->active_tab = i;
                wl_app_request_redraw(app);
                return;
            }
        }
    }
    if (st->active_tab == 0 && x >= 22 && x <= app->width - 22) {
        for (int i = 0; i < 3; i++) {
            int ty = 116 + i * 64;
            if (y >= ty && y <= ty + 52) {
                apply_theme(app, THEMES[i]);
                return;
            }
        }
    }
}

int main(void) {
    settings_state_t st;
    memset(&st, 0, sizeof(st));
    query_system(&st);

    wl_app_config_t cfg = {
        .mode = WL_APP_XDG,
        .app_id = "lfs-settings",
        .title = "LFS Distro Settings",
        .width = 640,
        .height = 420,
        .tick_ms = 0,
        .watch_fd = -1,
    };

    wl_app_t app;
    if (wl_app_init(&app, &cfg) != 0) return 1;
    wl_app_run(&app, on_draw, on_key, on_pointer, NULL, NULL, &st);
    wl_app_destroy(&app);
    return 0;
}
