#include "../common/desktop_entry.h"
#include "../common/wl_app.h"
#include "wlr-layer-shell-unstable-v1-client-protocol.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xkbcommon/xkbcommon-keysyms.h>

#define MAX_VISIBLE 8

static void add_omarchy_actions(lfs_desktop_list_t *list) {
    static const struct {
        const char *name;
        const char *cmd;
    } actions[] = {
        {"Theme: Inator Dark", "lfs-theme apply inator-dark"},
        {"Theme: Tokyo Night", "lfs-theme apply tokyo-night"},
        {"Theme: Catppuccin", "lfs-theme apply catppuccin"},
        {"Theme: Gruvbox", "lfs-theme apply gruvbox"},
        {"Theme: Nord", "lfs-theme apply nord"},
        {"Theme: Rose Pine", "lfs-theme apply rose-pine"},
        {"Theme: Kanagawa", "lfs-theme apply kanagawa"},
        {"Theme: Everforest", "lfs-theme apply everforest"},
        {"Widgets: Toggle Dashboard", "lfs-toggle-widgets"},
        {"Wallpaper: Next", "lfs-theme wallpaper next"},
        {"Power: Reboot", "systemctl reboot"},
        {"Power: Shutdown", "systemctl poweroff"},
    };
    size_t n_act = sizeof(actions) / sizeof(actions[0]);
    if (list->count + n_act > list->capacity) {
        size_t new_cap = list->capacity ? list->capacity : 16;
        while (new_cap < list->count + n_act) new_cap *= 2;
        lfs_desktop_entry_t *tmp = realloc(list->items, new_cap * sizeof(*tmp));
        if (!tmp) return;
        list->items = tmp;
        list->capacity = new_cap;
    }
    for (size_t i = 0; i < n_act; i++) {
        lfs_desktop_entry_t *e = &list->items[list->count++];
        memset(e, 0, sizeof(*e));
        snprintf(e->name, sizeof(e->name), "%s", actions[i].name);
        snprintf(e->exec_cmd, sizeof(e->exec_cmd), "%s", actions[i].cmd);
        snprintf(e->comment, sizeof(e->comment), "Inator Omarchy Action");
    }
}

typedef struct {
    lfs_desktop_list_t all;
    const lfs_desktop_entry_t *filtered[128];
    size_t filtered_count;
    size_t selected;
    char query[128];
    size_t query_len;
} launcher_state_t;

static void refilter(launcher_state_t *st) {
    st->filtered_count = lfs_desktop_filter(&st->all, st->query, st->filtered, 128);
    if (st->selected >= st->filtered_count) {
        st->selected = st->filtered_count ? st->filtered_count - 1 : 0;
    }
}

static void on_draw(wl_app_t *app, cairo_t *cr, int width, int height, void *userdata) {
    launcher_state_t *st = userdata;

    wl_set_rgba(cr, app->theme.surface);
    wl_draw_rounded_rect(cr, 0, 0, width, height, app->theme.radius);
    cairo_fill(cr);

    wl_set_rgba(cr, app->theme.accent);
    cairo_set_line_width(cr, 2.0);
    wl_draw_rounded_rect(cr, 1, 1, width - 2, height - 2, app->theme.radius);
    cairo_stroke(cr);

    /* Search input box */
    wl_set_rgba(cr, app->theme.bg);
    wl_draw_rounded_rect(cr, 14, 14, width - 28, 38, 6.0);
    cairo_fill(cr);
    wl_set_rgba(cr, app->theme.border);
    cairo_set_line_width(cr, 1.0);
    wl_draw_rounded_rect(cr, 14.5, 14.5, width - 29, 37, 6.0);
    cairo_stroke(cr);

    char prompt[160];
    snprintf(prompt, sizeof(prompt), "Inator > %.116s_", st->query);
    wl_draw_text(cr, app->theme.font_mono, app->theme.fg,
                 24, 14, width - 48, prompt, 1, 38);

    /* Filtered items list */
    int list_y = 64;
    int row_h = 34;
    size_t start = st->selected >= MAX_VISIBLE ? st->selected - MAX_VISIBLE + 1 : 0;
    for (size_t i = 0; i < MAX_VISIBLE && (start + i) < st->filtered_count; i++) {
        size_t idx = start + i;
        const lfs_desktop_entry_t *e = st->filtered[idx];
        int y = list_y + (int)i * row_h;
        bool is_sel = (idx == st->selected);

        if (is_sel) {
            wl_set_rgba(cr, app->theme.accent);
            wl_draw_rounded_rect(cr, 14, y, width - 28, row_h - 4, 6.0);
            cairo_fill(cr);
        }
        wl_draw_text(cr, app->theme.font_ui,
                     is_sel ? app->theme.accent_fg : app->theme.fg,
                     24, y, width - 210, e->name, 1, row_h - 4);
        wl_draw_text(cr, app->theme.font_mono,
                     is_sel ? app->theme.accent_fg : app->theme.fg_muted,
                     width - 180, y, 156, e->exec_cmd, 1, row_h - 4);
    }

    if (st->filtered_count == 0) {
        wl_draw_text(cr, app->theme.font_ui, app->theme.fg_muted,
                     24, list_y, width - 48, "No matching applications", 1, 34);
    }
}

static void on_key(wl_app_t *app, xkb_keysym_t sym, const char *utf8, uint32_t mods, void *userdata) {
    (void)mods;
    launcher_state_t *st = userdata;

    if (sym == XKB_KEY_Escape) {
        wl_app_quit(app);
        return;
    }
    if (sym == XKB_KEY_Return || sym == XKB_KEY_KP_Enter) {
        if (st->filtered_count > 0) {
            lfs_desktop_launch(st->filtered[st->selected]);
        }
        wl_app_quit(app);
        return;
    }
    if (sym == XKB_KEY_Up) {
        if (st->selected > 0) st->selected--;
        wl_app_request_redraw(app);
        return;
    }
    if (sym == XKB_KEY_Down) {
        if (st->selected + 1 < st->filtered_count) st->selected++;
        wl_app_request_redraw(app);
        return;
    }
    if (sym == XKB_KEY_BackSpace) {
        if (st->query_len > 0) {
            st->query[--st->query_len] = '\0';
            refilter(st);
            wl_app_request_redraw(app);
        }
        return;
    }
    if (utf8 && (unsigned char)utf8[0] >= 0x20 && utf8[0] != 0x7f) {
        size_t add = strlen(utf8);
        if (st->query_len + add < sizeof(st->query)) {
            memcpy(st->query + st->query_len, utf8, add + 1);
            st->query_len += add;
            refilter(st);
            wl_app_request_redraw(app);
        }
    }
}

static void on_pointer(wl_app_t *app, int x, int y, uint32_t button, bool pressed, bool motion, void *userdata) {
    (void)x;
    if (motion || !pressed || button != 0x110) return;
    launcher_state_t *st = userdata;
    if (y >= 64) {
        size_t row = (size_t)((y - 64) / 34);
        size_t start = st->selected >= MAX_VISIBLE ? st->selected - MAX_VISIBLE + 1 : 0;
        size_t idx = start + row;
        if (idx < st->filtered_count) {
            lfs_desktop_launch(st->filtered[idx]);
            wl_app_quit(app);
        }
    }
}

int main(void) {
    launcher_state_t st;
    memset(&st, 0, sizeof(st));
    lfs_desktop_list_init(&st.all);
    lfs_desktop_scan_default(&st.all);
    add_omarchy_actions(&st.all);
    refilter(&st);

    wl_app_config_t cfg = {
        .mode = WL_APP_LAYER,
        .app_id = "lfs-launcher",
        .title = "LFS Launcher",
        .width = 520,
        .height = 352,
        .layer = ZWLR_LAYER_SHELL_V1_LAYER_OVERLAY,
        .anchor = 0,
        .exclusive_zone = -1,
        .keyboard_interactivity = ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_EXCLUSIVE,
        .tick_ms = 0,
        .watch_fd = -1,
    };

    wl_app_t app;
    if (wl_app_init(&app, &cfg) != 0) {
        lfs_desktop_list_free(&st.all);
        return 1;
    }
    wl_app_run(&app, on_draw, on_key, on_pointer, NULL, NULL, &st);
    wl_app_destroy(&app);
    lfs_desktop_list_free(&st.all);
    return 0;
}
