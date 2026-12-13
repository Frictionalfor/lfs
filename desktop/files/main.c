#define _POSIX_C_SOURCE 200809L
#include "../common/wl_app.h"
#include "files_model.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <xkbcommon/xkbcommon-keysyms.h>

#define MAX_ROWS 11

typedef struct {
    lfs_files_model_t model;
    char status_msg[128];
} files_state_t;

static void open_in_terminal(const char *path) {
    pid_t pid = fork();
    if (pid == 0) {
        setsid();
        execlp("foot", "foot", "-e", "less", path, (char *)NULL);
        _exit(127);
    }
}

static void on_draw(wl_app_t *app, cairo_t *cr, int width, int height, void *userdata) {
    files_state_t *st = userdata;

    wl_set_rgba(cr, app->theme.surface);
    cairo_rectangle(cr, 0, 0, width, height);
    cairo_fill(cr);

    /* Toolbar */
    wl_set_rgba(cr, app->theme.bg);
    cairo_rectangle(cr, 0, 0, width, 48);
    cairo_fill(cr);

    const char *btns[3] = {"Up", "Home", st->model.show_hidden ? "Hidden: On" : "Hidden: Off"};
    int bx[3] = {12, 72, 150};
    int bw[3] = {52, 70, 108};
    for (int i = 0; i < 3; i++) {
        wl_set_rgba(cr, app->theme.surface_alt);
        wl_draw_rounded_rect(cr, bx[i], 8, bw[i], 32, 5.0);
        cairo_fill(cr);
        wl_draw_text(cr, app->theme.font_ui, app->theme.fg, bx[i] + 8, 8, bw[i] - 16, btns[i], 1, 32);
    }

    wl_draw_text(cr, app->theme.font_mono, app->theme.accent,
                 274, 8, width - 290, st->model.cwd, 1, 32);

    /* File rows */
    int y0 = 60;
    int row_h = 32;
    size_t start = st->model.selected >= MAX_ROWS ? st->model.selected - MAX_ROWS + 1 : 0;
    for (size_t i = 0; i < MAX_ROWS && (start + i) < st->model.count; i++) {
        size_t idx = start + i;
        const lfs_file_item_t *it = &st->model.items[idx];
        int y = y0 + (int)i * row_h;
        bool sel = (idx == st->model.selected);
        if (sel) {
            wl_set_rgba(cr, app->theme.accent);
            wl_draw_rounded_rect(cr, 12, y, width - 24, row_h - 3, 4.0);
            cairo_fill(cr);
        }
        char row[320];
        if (it->is_dir) {
            snprintf(row, sizeof(row), "[DIR]  %.240s/", it->name);
        } else {
            snprintf(row, sizeof(row), "[FILE] %-34.34s  %llu B", it->name, (unsigned long long)it->size);
        }
        wl_draw_text(cr, app->theme.font_mono, sel ? app->theme.accent_fg : app->theme.fg,
                     22, y, width - 44, row, 1, row_h - 3);
    }

    /* Footer */
    wl_draw_text(cr, app->theme.font_ui, app->theme.fg_muted,
                 16, height - 30, width - 32,
                 st->status_msg[0] ? st->status_msg : "Up/Down: select | Enter: open | Backspace: up | h: hidden | q: quit",
                 1, 24);
}

static void activate_current(wl_app_t *app, files_state_t *st) {
    char opened[768];
    int rc = lfs_files_model_activate(&st->model, opened, sizeof(opened));
    if (rc == 1 && opened[0]) {
        snprintf(st->status_msg, sizeof(st->status_msg), "Opened: %.110s", opened);
        open_in_terminal(opened);
    } else if (rc == 0) {
        snprintf(st->status_msg, sizeof(st->status_msg), "%zu items", st->model.count);
    } else {
        snprintf(st->status_msg, sizeof(st->status_msg), "Cannot open entry");
    }
    wl_app_request_redraw(app);
}

static void on_key(wl_app_t *app, xkb_keysym_t sym, const char *utf8, uint32_t mods, void *userdata) {
    (void)utf8; (void)mods;
    files_state_t *st = userdata;
    if (sym == XKB_KEY_Escape || sym == XKB_KEY_q) {
        wl_app_quit(app);
    } else if (sym == XKB_KEY_Up) {
        if (st->model.selected > 0) st->model.selected--;
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_Down) {
        if (st->model.selected + 1 < st->model.count) st->model.selected++;
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_Return || sym == XKB_KEY_KP_Enter) {
        activate_current(app, st);
    } else if (sym == XKB_KEY_BackSpace) {
        lfs_files_model_up(&st->model);
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_h) {
        st->model.show_hidden = !st->model.show_hidden;
        lfs_files_model_refresh(&st->model);
        wl_app_request_redraw(app);
    }
}

static void on_pointer(wl_app_t *app, int x, int y, uint32_t button, bool pressed, bool motion, void *userdata) {
    if (motion || !pressed || button != 0x110) return;
    files_state_t *st = userdata;
    if (y >= 8 && y <= 40) {
        if (x >= 12 && x <= 64) {
            lfs_files_model_up(&st->model);
            wl_app_request_redraw(app);
        } else if (x >= 72 && x <= 142) {
            const char *home = getenv("HOME");
            snprintf(st->model.cwd, sizeof(st->model.cwd), "%s", home && *home ? home : "/");
            st->model.selected = 0;
            lfs_files_model_refresh(&st->model);
            wl_app_request_redraw(app);
        } else if (x >= 150 && x <= 258) {
            st->model.show_hidden = !st->model.show_hidden;
            lfs_files_model_refresh(&st->model);
            wl_app_request_redraw(app);
        }
        return;
    }
    if (y >= 60 && y < 60 + MAX_ROWS * 32) {
        size_t row = (size_t)((y - 60) / 32);
        size_t start = st->model.selected >= MAX_ROWS ? st->model.selected - MAX_ROWS + 1 : 0;
        size_t idx = start + row;
        if (idx < st->model.count) {
            if (st->model.selected == idx) {
                activate_current(app, st);
            } else {
                st->model.selected = idx;
                wl_app_request_redraw(app);
            }
        }
    }
}

int main(int argc, char **argv) {
    files_state_t st;
    memset(&st, 0, sizeof(st));
    const char *start = argc >= 2 ? argv[1] : getenv("HOME");
    lfs_files_model_init(&st.model, start);
    lfs_files_model_refresh(&st.model);

    wl_app_config_t cfg = {
        .mode = WL_APP_XDG,
        .app_id = "lfs-files",
        .title = "LFS File Manager",
        .width = 680,
        .height = 460,
        .tick_ms = 0,
        .watch_fd = -1,
    };

    wl_app_t app;
    if (wl_app_init(&app, &cfg) != 0) {
        lfs_files_model_free(&st.model);
        return 1;
    }
    wl_app_run(&app, on_draw, on_key, on_pointer, NULL, NULL, &st);
    wl_app_destroy(&app);
    lfs_files_model_free(&st.model);
    return 0;
}
