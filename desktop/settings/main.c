#define _POSIX_C_SOURCE 200809L
#include "../common/wl_app.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/utsname.h>
#include <unistd.h>
#include <xkbcommon/xkbcommon-keysyms.h>

typedef struct {
    int active_tab; /* 0 = Appearance, 1 = System & Net, 2 = Services */
    char hostname[64];
    char kernel[96];
    char ip_addr[96];
    char svc_status[5][48];
    cairo_surface_t *logo_surf;
    int logo_loaded;
} settings_state_t;

static const char *THEMES[] = {
    "inator-dark", "tokyo-night", "catppuccin",
    "gruvbox", "nord", "rose-pine",
    "kanagawa", "everforest", "midnight",
    "daylight", "amber",
};
#define NUM_THEMES ((int)(sizeof(THEMES) / sizeof(THEMES[0])))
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
        snprintf(st->kernel, sizeof(st->kernel), "%.40s %.48s", uts.sysname, uts.release);
    } else {
        snprintf(st->kernel, sizeof(st->kernel), "Linux");
    }

    char ifname[32], addr[48];
    if (lfs_primary_ipv4(ifname, sizeof(ifname), addr, sizeof(addr)) == 0) {
        snprintf(st->ip_addr, sizeof(st->ip_addr), "%s (%s)", addr, ifname);
    } else {
        snprintf(st->ip_addr, sizeof(st->ip_addr), "offline");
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

static void cycle_wallpaper(wl_app_t *app) {
    int rc = system("lfs-theme wallpaper next >/dev/null 2>&1");
    (void)rc;
    wl_app_request_redraw(app);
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
    wl_draw_text(cr, app->theme.font_ui, app->theme.fg, 18, 0, 200, "Inator Settings", 1, 54);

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
        char hdr[160];
        snprintf(hdr, sizeof(hdr), "Active Theme: %s  (click any preset or press w / g)", app->theme.name);
        wl_draw_text(cr, app->theme.font_ui, app->theme.fg, 22, body_y, width - 44, hdr, 0, 24);

        for (int i = 0; i < NUM_THEMES; i++) {
            int col = i % 3;
            int row = i / 3;
            int bx = 22 + col * 202;
            int by = body_y + 34 + row * 50;
            bool cur = (strcmp(app->theme.name, THEMES[i]) == 0);
            wl_set_rgba(cr, cur ? app->theme.accent : app->theme.surface_alt);
            wl_draw_rounded_rect(cr, bx, by, 192, 42, 8.0);
            cairo_fill(cr);

            char label[96];
            snprintf(label, sizeof(label), "%s%s", THEMES[i], cur ? " *" : "");
            wl_draw_text(cr, app->theme.font_ui, cur ? app->theme.accent_fg : app->theme.fg,
                         bx + 14, by, 164, label, 1, 42);
        }

        int act_y = body_y + 244;
        wl_set_rgba(cr, app->theme.bg);
        wl_draw_rounded_rect(cr, 22, act_y, 290, 42, 8.0);
        cairo_fill(cr);
        wl_draw_text(cr, app->theme.font_ui, app->theme.accent,
                     36, act_y, 262, "Cycle Wallpaper (w)", 1, 42);

        wl_set_rgba(cr, app->theme.bg);
        wl_draw_rounded_rect(cr, 326, act_y, 292, 42, 8.0);
        cairo_fill(cr);
        wl_draw_text(cr, app->theme.font_ui, app->theme.accent,
                     340, act_y, 264, "Toggle Widgets (g / Super+W)", 1, 42);
    } else if (st->active_tab == 1) {
        if (!st->logo_loaded) {
            st->logo_loaded = 1;
            cairo_surface_t *s = cairo_image_surface_create_from_png("/usr/share/lfs-desktop/inator-logo.png");
            if (s && cairo_surface_status(s) == CAIRO_STATUS_SUCCESS) {
                st->logo_surf = s;
            } else if (s) {
                cairo_surface_destroy(s);
            }
        }
        char lines[5][160];
        snprintf(lines[0], sizeof(lines[0]), "OS:          Inator 13.1 (systemd x86_64)");
        snprintf(lines[1], sizeof(lines[1]), "Hostname:    %s", st->hostname);
        snprintf(lines[2], sizeof(lines[2]), "Kernel:      %s", st->kernel);
        snprintf(lines[3], sizeof(lines[3]), "Network IP:  %s", st->ip_addr);
        snprintf(lines[4], sizeof(lines[4]), "Compositor:  Labwc (wlroots Wayland)");
        int text_w = st->logo_surf ? width - 160 : width - 44;
        for (int i = 0; i < 5; i++) {
            int y = body_y + i * 44;
            wl_set_rgba(cr, app->theme.bg);
            wl_draw_rounded_rect(cr, 22, y, text_w, 36, 6.0);
            cairo_fill(cr);
            wl_draw_text(cr, app->theme.font_mono, app->theme.fg, 34, y, text_w - 24, lines[i], 1, 36);
        }
        if (st->logo_surf) {
            double lw = cairo_image_surface_get_width(st->logo_surf);
            double lh = cairo_image_surface_get_height(st->logo_surf);
            if (lw > 0 && lh > 0) {
                double target = 96.0;
                double scale = target / (lw > lh ? lw : lh);
                cairo_save(cr);
                cairo_translate(cr, width - 122.0, body_y + 20.0);
                cairo_scale(cr, scale, scale);
                cairo_set_source_surface(cr, st->logo_surf, 0, 0);
                cairo_paint(cr);
                cairo_restore(cr);
            }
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
    } else if (sym == XKB_KEY_i) {
        apply_theme(app, "inator-dark");
    } else if (sym == XKB_KEY_t) {
        apply_theme(app, "tokyo-night");
    } else if (sym == XKB_KEY_w) {
        cycle_wallpaper(app);
    } else if (sym == XKB_KEY_g) {
        int rc = system("lfs-toggle-widgets >/dev/null 2>&1");
        (void)rc;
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
    if (st->active_tab == 0) {
        for (int i = 0; i < NUM_THEMES; i++) {
            int col = i % 3;
            int row = i / 3;
            int bx = 22 + col * 202;
            int by = 108 + row * 50;
            if (x >= bx && x <= bx + 192 && y >= by && y <= by + 42) {
                apply_theme(app, THEMES[i]);
                return;
            }
        }
        if (y >= 318 && y <= 360) {
            if (x >= 22 && x <= 312) {
                cycle_wallpaper(app);
                return;
            }
            if (x >= 326 && x <= 618) {
                int rc = system("lfs-toggle-widgets >/dev/null 2>&1");
                (void)rc;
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
        .title = "Inator Settings",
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
