#ifndef LFS_WL_APP_H
#define LFS_WL_APP_H

#include "theme.h"

#include <cairo/cairo.h>
#include <pango/pangocairo.h>
#include <stdbool.h>
#include <stdint.h>
#include <xkbcommon/xkbcommon.h>

typedef enum {
    WL_APP_XDG = 0,
    WL_APP_LAYER = 1,
} wl_app_mode_t;

typedef struct wl_app wl_app_t;

typedef void (*wl_draw_cb)(wl_app_t *app, cairo_t *cr, int width, int height, void *userdata);
typedef void (*wl_key_cb)(wl_app_t *app, xkb_keysym_t sym, const char *utf8, uint32_t mods, void *userdata);
typedef void (*wl_pointer_cb)(wl_app_t *app, int x, int y, uint32_t button, bool pressed, bool motion, void *userdata);
typedef void (*wl_tick_cb)(wl_app_t *app, void *userdata);
typedef void (*wl_fd_cb)(wl_app_t *app, int fd, void *userdata);

enum {
    LFS_MOD_SHIFT = 1u << 0,
    LFS_MOD_CTRL  = 1u << 1,
    LFS_MOD_ALT   = 1u << 2,
};

typedef struct {
    wl_app_mode_t mode;
    const char *app_id;
    const char *title;
    int width;
    int height;
    uint32_t layer;
    uint32_t anchor;
    int32_t exclusive_zone;
    uint32_t keyboard_interactivity;
    int margin_top;
    int margin_right;
    int margin_bottom;
    int margin_left;
    int tick_ms;
    int watch_fd;
} wl_app_config_t;

struct wl_app {
    struct wl_display *display;
    struct wl_registry *registry;
    struct wl_compositor *compositor;
    struct wl_shm *shm;
    struct wl_seat *seat;
    struct wl_keyboard *keyboard;
    struct wl_pointer *pointer;
    struct xdg_wm_base *xdg_wm_base;
    struct zwlr_layer_shell_v1 *layer_shell;

    struct wl_surface *surface;
    struct xdg_surface *xdg_surface;
    struct xdg_toplevel *xdg_toplevel;
    struct zwlr_layer_surface_v1 *layer_surface;

    struct xkb_context *xkb_ctx;
    struct xkb_keymap *xkb_keymap;
    struct xkb_state *xkb_state;

    wl_app_config_t cfg;
    lfs_theme_t theme;

    int width;
    int height;
    int pointer_x;
    int pointer_y;
    bool configured;
    bool running;
    bool needs_redraw;
    bool hidden;

    wl_draw_cb draw_cb;
    wl_key_cb key_cb;
    wl_pointer_cb pointer_cb;
    wl_tick_cb tick_cb;
    wl_fd_cb fd_cb;
    void *userdata;
};

int wl_app_init(wl_app_t *app, const wl_app_config_t *cfg);
void wl_app_run(wl_app_t *app,
                wl_draw_cb draw_cb,
                wl_key_cb key_cb,
                wl_pointer_cb pointer_cb,
                wl_tick_cb tick_cb,
                wl_fd_cb fd_cb,
                void *userdata);
void wl_app_request_redraw(wl_app_t *app);
void wl_app_set_hidden(wl_app_t *app, bool hidden);
void wl_app_reload_theme(wl_app_t *app);
void wl_app_quit(wl_app_t *app);
void wl_app_destroy(wl_app_t *app);

/* Shared Cairo / Pango drawing helpers */
void wl_set_rgba(cairo_t *cr, lfs_rgba_t c);
void wl_draw_rounded_rect(cairo_t *cr, double x, double y, double w, double h, double r);
void wl_draw_text(cairo_t *cr,
                  const char *font_desc_str,
                  lfs_rgba_t color,
                  double x,
                  double y,
                  double max_w,
                  const char *text,
                  int align_center_v,
                  double height_box);

int lfs_primary_ipv4(char *ifname, size_t ifname_sz, char *addr, size_t addr_sz);

#endif
