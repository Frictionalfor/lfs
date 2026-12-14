#define _POSIX_C_SOURCE 200809L
#include "../common/wl_app.h"
#include "files_model.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <xkbcommon/xkbcommon-keysyms.h>

#define MAX_ROWS 13
#define ROW_H 32
#define LIST_Y0 88

typedef enum {
    PROMPT_NONE = 0,
    PROMPT_MKDIR,
    PROMPT_TOUCH,
    PROMPT_RENAME,
    PROMPT_DELETE
} prompt_mode_t;

typedef struct {
    lfs_files_model_t model;
    prompt_mode_t prompt;
    char input_buf[256];
    char status_msg[160];
} files_state_t;

static void spawn_in_dir(const char *dir, const char *cmd) {
    pid_t pid = fork();
    if (pid == 0) {
        setsid();
        if (dir && *dir && chdir(dir) != 0) {
            /* best effort */
        }
        execl("/bin/sh", "sh", "-c", cmd, (char *)NULL);
        _exit(127);
    }
}

static void open_file_default(const char *dir, const char *path) {
    pid_t pid = fork();
    if (pid == 0) {
        setsid();
        if (dir && *dir && chdir(dir) != 0) {
            /* best effort */
        }
        execl("/bin/sh", "sh", "-c",
              "if command -v xdg-open >/dev/null 2>&1; then "
              "  exec xdg-open \"$1\"; "
              "elif command -v nvim >/dev/null 2>&1; then "
              "  exec foot -e nvim \"$1\"; "
              "else "
              "  exec foot -e less \"$1\"; "
              "fi",
              "sh", path, (char *)NULL);
        _exit(127);
    }
}

static void edit_file_in_editor(const char *dir, const char *path) {
    pid_t pid = fork();
    if (pid == 0) {
        setsid();
        if (dir && *dir && chdir(dir) != 0) {
            /* best effort */
        }
        execlp("lfs-open-app", "lfs-open-app", "editor", path, (char *)NULL);
        _exit(127);
    }
}

static void draw_btn(cairo_t *cr, wl_app_t *app, int x, int y, int w, int h,
                     const char *label, bool accent) {
    wl_set_rgba(cr, accent ? app->theme.accent : app->theme.surface_alt);
    wl_draw_rounded_rect(cr, x, y, w, h, 5.0);
    cairo_fill(cr);
    wl_draw_text(cr, app->theme.font_ui, accent ? app->theme.accent_fg : app->theme.fg,
                 x + 8, y, w - 16, label, 1, h);
}

static void on_draw(wl_app_t *app, cairo_t *cr, int width, int height, void *userdata) {
    files_state_t *st = userdata;
    lfs_files_model_ensure_visible(&st->model, MAX_ROWS);

    wl_set_rgba(cr, app->theme.surface);
    cairo_rectangle(cr, 0, 0, width, height);
    cairo_fill(cr);

    /* Dual toolbar background */
    wl_set_rgba(cr, app->theme.bg);
    cairo_rectangle(cr, 0, 0, width, 80);
    cairo_fill(cr);

    /* Row 1: navigation + path */
    draw_btn(cr, app, 12, 8, 52, 28, "Up", false);
    draw_btn(cr, app, 72, 8, 68, 28, "Home", false);
    draw_btn(cr, app, 148, 8, 108, 28, st->model.show_hidden ? "Hidden: On" : "Hidden: Off", false);
    wl_draw_text(cr, app->theme.font_mono, app->theme.accent,
                 272, 8, width - 286, st->model.cwd, 1, 28);

    /* Row 2: file actions */
    draw_btn(cr, app, 12, 44, 90, 28, "+ Folder", true);
    draw_btn(cr, app, 110, 44, 76, 28, "+ File", false);
    draw_btn(cr, app, 194, 44, 82, 28, "Rename", false);
    draw_btn(cr, app, 284, 44, 76, 28, "Delete", false);
    draw_btn(cr, app, 368, 44, 68, 28, "Edit", false);
    draw_btn(cr, app, 444, 44, 96, 28, "Terminal", false);

    /* File list */
    for (size_t i = 0; i < MAX_ROWS && (st->model.scroll_offset + i) < st->model.count; i++) {
        size_t idx = st->model.scroll_offset + i;
        const lfs_file_item_t *it = &st->model.items[idx];
        int y = LIST_Y0 + (int)i * ROW_H;
        bool sel = (idx == st->model.selected);
        if (sel) {
            wl_set_rgba(cr, app->theme.accent);
            wl_draw_rounded_rect(cr, 12, y, width - 24, ROW_H - 3, 4.0);
            cairo_fill(cr);
        }
        char row[320];
        if (it->is_dir) {
            snprintf(row, sizeof(row), "[DIR]   %.235s/", it->name);
        } else if (it->size >= 1024 * 1024) {
            snprintf(row, sizeof(row), "[FILE]  %-38.38s  %.1f MiB", it->name, (double)it->size / (1024.0 * 1024.0));
        } else if (it->size >= 1024) {
            snprintf(row, sizeof(row), "[FILE]  %-38.38s  %.1f KiB", it->name, (double)it->size / 1024.0);
        } else {
            snprintf(row, sizeof(row), "[FILE]  %-38.38s  %llu B", it->name, (unsigned long long)it->size);
        }
        wl_draw_text(cr, app->theme.font_mono, sel ? app->theme.accent_fg : app->theme.fg,
                     22, y, width - 44, row, 1, ROW_H - 3);
    }

    if (st->model.count == 0) {
        wl_draw_text(cr, app->theme.font_ui, app->theme.fg_muted,
                     24, LIST_Y0 + 16, width - 48, "(empty directory)", 0, 24);
    }

    /* Footer / Modal Prompt */
    wl_set_rgba(cr, app->theme.bg);
    cairo_rectangle(cr, 0, height - 38, width, 38);
    cairo_fill(cr);

    if (st->prompt != PROMPT_NONE) {
        char bar[340];
        if (st->prompt == PROMPT_MKDIR) {
            snprintf(bar, sizeof(bar), "New folder name: %s_", st->input_buf);
        } else if (st->prompt == PROMPT_TOUCH) {
            snprintf(bar, sizeof(bar), "New file name: %s_", st->input_buf);
        } else if (st->prompt == PROMPT_RENAME) {
            snprintf(bar, sizeof(bar), "Rename to: %s_", st->input_buf);
        } else {
            const char *name = st->model.count ? st->model.items[st->model.selected].name : "";
            snprintf(bar, sizeof(bar), "Delete '%.120s'? Press y to confirm, Esc/n to cancel", name);
        }
        wl_draw_text(cr, app->theme.font_mono, app->theme.accent, 14, height - 34, width - 28, bar, 1, 30);
    } else {
        char info[220];
        if (st->status_msg[0]) {
            snprintf(info, sizeof(info), "%s", st->status_msg);
        } else {
            snprintf(info, sizeof(info),
                     "%zu items | n: folder | f: file | r: rename | Del: delete | e: edit | t: term",
                     st->model.count);
        }
        wl_draw_text(cr, app->theme.font_ui, app->theme.fg_muted, 14, height - 34, width - 28, info, 1, 30);
    }
}

static void activate_current(wl_app_t *app, files_state_t *st) {
    char opened[768];
    int rc = lfs_files_model_activate(&st->model, opened, sizeof(opened));
    if (rc == 1 && opened[0]) {
        snprintf(st->status_msg, sizeof(st->status_msg), "Opened: %.120s", opened);
        open_file_default(st->model.cwd, opened);
    } else if (rc == 0) {
        snprintf(st->status_msg, sizeof(st->status_msg), "%zu items", st->model.count);
    } else {
        snprintf(st->status_msg, sizeof(st->status_msg), "Cannot open entry");
    }
    wl_app_request_redraw(app);
}

static void begin_prompt(files_state_t *st, prompt_mode_t mode) {
    st->prompt = mode;
    st->input_buf[0] = '\0';
    if (mode == PROMPT_RENAME && st->model.count > 0 && st->model.selected < st->model.count) {
        snprintf(st->input_buf, sizeof(st->input_buf), "%s", st->model.items[st->model.selected].name);
    }
}

static void handle_prompt_key(wl_app_t *app, files_state_t *st, xkb_keysym_t sym, const char *utf8) {
    if (sym == XKB_KEY_Escape) {
        st->prompt = PROMPT_NONE;
        snprintf(st->status_msg, sizeof(st->status_msg), "Cancelled");
        wl_app_request_redraw(app);
        return;
    }
    if (st->prompt == PROMPT_DELETE) {
        if (sym == XKB_KEY_y || sym == XKB_KEY_Y) {
            if (lfs_files_model_delete(&st->model) == 0) {
                snprintf(st->status_msg, sizeof(st->status_msg), "Deleted");
            } else {
                snprintf(st->status_msg, sizeof(st->status_msg), "Delete failed");
            }
            st->prompt = PROMPT_NONE;
        } else if (sym == XKB_KEY_n || sym == XKB_KEY_N) {
            st->prompt = PROMPT_NONE;
            snprintf(st->status_msg, sizeof(st->status_msg), "Cancelled");
        }
        wl_app_request_redraw(app);
        return;
    }

    if (sym == XKB_KEY_Return || sym == XKB_KEY_KP_Enter) {
        int rc = -1;
        if (st->prompt == PROMPT_MKDIR) rc = lfs_files_model_mkdir(&st->model, st->input_buf);
        else if (st->prompt == PROMPT_TOUCH) rc = lfs_files_model_touch(&st->model, st->input_buf);
        else if (st->prompt == PROMPT_RENAME) rc = lfs_files_model_rename(&st->model, st->input_buf);
        snprintf(st->status_msg, sizeof(st->status_msg), rc == 0 ? "Done" : "Operation failed");
        st->prompt = PROMPT_NONE;
        wl_app_request_redraw(app);
        return;
    }

    if (sym == XKB_KEY_BackSpace) {
        size_t len = strlen(st->input_buf);
        if (len > 0) st->input_buf[len - 1] = '\0';
        wl_app_request_redraw(app);
        return;
    }

    if (utf8 && (unsigned char)utf8[0] >= 0x20 && utf8[0] != '/') {
        size_t cur = strlen(st->input_buf);
        size_t add = strlen(utf8);
        if (cur + add < sizeof(st->input_buf)) {
            memcpy(st->input_buf + cur, utf8, add + 1);
            wl_app_request_redraw(app);
        }
    }
}

static void on_key(wl_app_t *app, xkb_keysym_t sym, const char *utf8, uint32_t mods, void *userdata) {
    (void)mods;
    files_state_t *st = userdata;
    if (st->prompt != PROMPT_NONE) {
        handle_prompt_key(app, st, sym, utf8);
        return;
    }
    if (sym == XKB_KEY_Escape || sym == XKB_KEY_q) {
        wl_app_quit(app);
    } else if (sym == XKB_KEY_Up) {
        if (st->model.selected > 0) st->model.selected--;
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_Down) {
        if (st->model.selected + 1 < st->model.count) st->model.selected++;
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_Page_Down) {
        if (st->model.count > 0) {
            size_t next = st->model.selected + MAX_ROWS;
            st->model.selected = next < st->model.count ? next : st->model.count - 1;
        }
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_Page_Up) {
        st->model.selected = st->model.selected > MAX_ROWS ? st->model.selected - MAX_ROWS : 0;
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
    } else if (sym == XKB_KEY_n) {
        begin_prompt(st, PROMPT_MKDIR);
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_f) {
        begin_prompt(st, PROMPT_TOUCH);
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_r && st->model.count > 0) {
        begin_prompt(st, PROMPT_RENAME);
        wl_app_request_redraw(app);
    } else if ((sym == XKB_KEY_Delete || sym == XKB_KEY_d) && st->model.count > 0) {
        begin_prompt(st, PROMPT_DELETE);
        wl_app_request_redraw(app);
    } else if (sym == XKB_KEY_e && st->model.count > 0 && !st->model.items[st->model.selected].is_dir) {
        char path[768];
        if (lfs_files_model_selected_path(&st->model, path, sizeof(path)) == 0) {
            edit_file_in_editor(st->model.cwd, path);
        }
    } else if (sym == XKB_KEY_t) {
        spawn_in_dir(st->model.cwd, "foot");
    }
}

static void on_pointer(wl_app_t *app, int x, int y, uint32_t button, bool pressed, bool motion, void *userdata) {
    if (motion || !pressed || button != 0x110) return;
    files_state_t *st = userdata;

    /* Row 1 toolbar */
    if (y >= 8 && y <= 36) {
        if (x >= 12 && x <= 64) {
            lfs_files_model_up(&st->model);
        } else if (x >= 72 && x <= 140) {
            const char *home = getenv("HOME");
            snprintf(st->model.cwd, sizeof(st->model.cwd), "%s", home && *home ? home : "/");
            st->model.selected = 0;
            st->model.scroll_offset = 0;
            lfs_files_model_refresh(&st->model);
        } else if (x >= 148 && x <= 256) {
            st->model.show_hidden = !st->model.show_hidden;
            lfs_files_model_refresh(&st->model);
        }
        wl_app_request_redraw(app);
        return;
    }

    /* Row 2 actions */
    if (y >= 44 && y <= 72) {
        if (x >= 12 && x <= 102) {
            begin_prompt(st, PROMPT_MKDIR);
        } else if (x >= 110 && x <= 186) {
            begin_prompt(st, PROMPT_TOUCH);
        } else if (x >= 194 && x <= 276 && st->model.count > 0) {
            begin_prompt(st, PROMPT_RENAME);
        } else if (x >= 284 && x <= 360 && st->model.count > 0) {
            begin_prompt(st, PROMPT_DELETE);
        } else if (x >= 368 && x <= 436 && st->model.count > 0 && !st->model.items[st->model.selected].is_dir) {
            char path[768];
            if (lfs_files_model_selected_path(&st->model, path, sizeof(path)) == 0) {
                edit_file_in_editor(st->model.cwd, path);
            }
        } else if (x >= 444 && x <= 540) {
            spawn_in_dir(st->model.cwd, "foot");
        }
        wl_app_request_redraw(app);
        return;
    }

    if (y >= LIST_Y0 && y < LIST_Y0 + MAX_ROWS * ROW_H) {
        size_t row = (size_t)((y - LIST_Y0) / ROW_H);
        size_t idx = st->model.scroll_offset + row;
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
        .width = 840,
        .height = 560,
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
