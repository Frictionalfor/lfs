#define _POSIX_C_SOURCE 200809L
#include "../common/wl_app.h"
#include "wlr-layer-shell-unstable-v1-client-protocol.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

typedef struct {
    char clock_buf[32];
    char host_buf[64];
    char ip_buf[96];
    int btn_apps_x1, btn_apps_x2;
    int btn_files_x1, btn_files_x2;
    int btn_settings_x1, btn_settings_x2;
    int btn_editor_x1, btn_editor_x2;
    int btn_browser_x1, btn_browser_x2;
    int btn_term_x1, btn_term_x2;
} panel_state_t;

static void update_status(panel_state_t *st) {
    time_t now = time(NULL);
    struct tm tm_now;
    localtime_r(&now, &tm_now);
    strftime(st->clock_buf, sizeof(st->clock_buf), "%Y-%m-%d %H:%M:%S", &tm_now);

    if (gethostname(st->host_buf, sizeof(st->host_buf)) != 0) {
        snprintf(st->host_buf, sizeof(st->host_buf), "inator");
    }

    char ifname[32], addr[48];
    if (lfs_primary_ipv4(ifname, sizeof(ifname), addr, sizeof(addr)) == 0) {
        snprintf(st->ip_buf, sizeof(st->ip_buf), "%s: %s", ifname, addr);
    } else {
        snprintf(st->ip_buf, sizeof(st->ip_buf), "offline");
    }
}

static void spawn_cmd(const char *cmd) {
    pid_t pid = fork();
    if (pid == 0) {
        setsid();
        execl("/bin/sh", "sh", "-c", cmd, (char *)NULL);
        _exit(127);
    }
}

static void draw_button(cairo_t *cr, wl_app_t *app, int x, int w, int h,
                        const char *label, bool primary) {
    lfs_rgba_t fill = primary ? app->theme.accent : app->theme.surface_alt;
    lfs_rgba_t fg = primary ? app->theme.accent_fg : app->theme.fg;
    wl_set_rgba(cr, fill);
    wl_draw_rounded_rect(cr, x, 5, w, h - 10, 5.0);
    cairo_fill(cr);
    wl_draw_text(cr, app->theme.font_ui, fg, x + 10, 0, w - 20, label, 1, h);
}

static void on_draw(wl_app_t *app, cairo_t *cr, int width, int height, void *userdata) {
    panel_state_t *st = userdata;

    /* Bar background + bottom hairline border */
    wl_set_rgba(cr, app->theme.bg);
    cairo_rectangle(cr, 0, 0, width, height);
    cairo_fill(cr);

    wl_set_rgba(cr, app->theme.border);
    cairo_rectangle(cr, 0, height - 1, width, 1);
    cairo_fill(cr);

    /* Left clickable launcher/app buttons */
    st->btn_apps_x1 = 8;
    st->btn_apps_x2 = 88;
    draw_button(cr, app, st->btn_apps_x1, st->btn_apps_x2 - st->btn_apps_x1, height, "Apps", true);

    st->btn_files_x1 = 96;
    st->btn_files_x2 = 166;
    draw_button(cr, app, st->btn_files_x1, st->btn_files_x2 - st->btn_files_x1, height, "Files", false);

    st->btn_settings_x1 = 174;
    st->btn_settings_x2 = 264;
    draw_button(cr, app, st->btn_settings_x1, st->btn_settings_x2 - st->btn_settings_x1, height, "Settings", false);

    st->btn_editor_x1 = 272;
    st->btn_editor_x2 = 342;
    draw_button(cr, app, st->btn_editor_x1, st->btn_editor_x2 - st->btn_editor_x1, height, "Editor", false);

    st->btn_browser_x1 = 350;
    st->btn_browser_x2 = 430;
    draw_button(cr, app, st->btn_browser_x1, st->btn_browser_x2 - st->btn_browser_x1, height, "Browser", false);

    st->btn_term_x1 = 438;
    st->btn_term_x2 = 502;
    draw_button(cr, app, st->btn_term_x1, st->btn_term_x2 - st->btn_term_x1, height, "Term", false);

    /* Center title */
    char center[160];
    snprintf(center, sizeof(center), "Inator  |  %.48s  (%.48s)", st->host_buf, app->theme.name);
    wl_draw_text(cr, app->theme.font_ui, app->theme.fg_muted,
                 520, 0, width - 890, center, 1, height);

    /* Right status pills: network + clock */
    char right[160];
    snprintf(right, sizeof(right), "%s   |   %s", st->ip_buf, st->clock_buf);
    wl_draw_text(cr, app->theme.font_mono, app->theme.fg,
                 width - 360, 0, 348, right, 1, height);
}

static void on_pointer(wl_app_t *app, int x, int y, uint32_t button, bool pressed, bool motion, void *userdata) {
    (void)app;
    if (motion || !pressed || button != 0x110 /* BTN_LEFT */) return;
    panel_state_t *st = userdata;
    if (y < 0 || y > 40) return;
    if (x >= st->btn_apps_x1 && x <= st->btn_apps_x2) {
        spawn_cmd("lfs-open-launcher");
    } else if (x >= st->btn_files_x1 && x <= st->btn_files_x2) {
        spawn_cmd("lfs-files");
    } else if (x >= st->btn_settings_x1 && x <= st->btn_settings_x2) {
        spawn_cmd("lfs-settings");
    } else if (x >= st->btn_editor_x1 && x <= st->btn_editor_x2) {
        spawn_cmd("lfs-open-app editor");
    } else if (x >= st->btn_browser_x1 && x <= st->btn_browser_x2) {
        spawn_cmd("lfs-open-app browser");
    } else if (x >= st->btn_term_x1 && x <= st->btn_term_x2) {
        spawn_cmd("foot");
    }
}

static void on_tick(wl_app_t *app, void *userdata) {
    panel_state_t *st = userdata;
    update_status(st);
    wl_app_request_redraw(app);
}

int main(void) {
    panel_state_t st;
    memset(&st, 0, sizeof(st));
    update_status(&st);

    wl_app_config_t cfg = {
        .mode = WL_APP_LAYER,
        .app_id = "lfs-panel",
        .title = "LFS Panel",
        .width = 0,
        .height = 34,
        .layer = ZWLR_LAYER_SHELL_V1_LAYER_TOP,
        .anchor = ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP |
                  ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT |
                  ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT,
        .exclusive_zone = 34,
        .keyboard_interactivity = ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_NONE,
        .tick_ms = 1000,
        .watch_fd = -1,
    };

    wl_app_t app;
    if (wl_app_init(&app, &cfg) != 0) return 1;
    wl_app_run(&app, on_draw, NULL, on_pointer, on_tick, NULL, &st);
    wl_app_destroy(&app);
    return 0;
}
