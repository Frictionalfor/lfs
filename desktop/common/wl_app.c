#define _GNU_SOURCE
#include "wl_app.h"
#include "wlr-layer-shell-unstable-v1-client-protocol.h"
#include "xdg-shell-client-protocol.h"

#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <wayland-client.h>

static volatile sig_atomic_t g_sigusr1 = 0;

static void on_sigusr1(int sig) {
    (void)sig;
    g_sigusr1 = 1;
}

static int create_shm_file(size_t size) {
    int fd = memfd_create("lfs-wl-shm", MFD_CLOEXEC);
    if (fd < 0) return -1;
    if (ftruncate(fd, (off_t)size) < 0) {
        close(fd);
        return -1;
    }
    return fd;
}

static void shm_buffer_release(void *data, struct wl_buffer *buffer) {
    (void)data;
    wl_buffer_destroy(buffer);
}

static const struct wl_buffer_listener buffer_listener = {
    .release = shm_buffer_release,
};

static void render_frame(wl_app_t *app) {
    if (!app->configured || !app->shm) return;
    if (app->hidden) {
        wl_surface_attach(app->surface, NULL, 0, 0);
        wl_surface_commit(app->surface);
        wl_display_flush(app->display);
        app->needs_redraw = false;
        return;
    }
    if (app->width <= 0 || app->height <= 0) return;

    int stride = app->width * 4;
    size_t size = (size_t)stride * (size_t)app->height;
    int fd = create_shm_file(size);
    if (fd < 0) return;

    void *data = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (data == MAP_FAILED) {
        close(fd);
        return;
    }

    struct wl_shm_pool *pool = wl_shm_create_pool(app->shm, fd, (int32_t)size);
    struct wl_buffer *buffer = wl_shm_pool_create_buffer(
        pool, 0, app->width, app->height, stride, WL_SHM_FORMAT_ARGB8888);
    wl_shm_pool_destroy(pool);
    close(fd);

    cairo_surface_t *cs = cairo_image_surface_create_for_data(
        (unsigned char *)data, CAIRO_FORMAT_ARGB32, app->width, app->height, stride);
    cairo_t *cr = cairo_create(cs);

    if (app->draw_cb) {
        app->draw_cb(app, cr, app->width, app->height, app->userdata);
    }

    cairo_destroy(cr);
    cairo_surface_flush(cs);
    cairo_surface_destroy(cs);
    munmap(data, size);

    wl_buffer_add_listener(buffer, &buffer_listener, NULL);
    wl_surface_attach(app->surface, buffer, 0, 0);
    wl_surface_damage_buffer(app->surface, 0, 0, app->width, app->height);
    wl_surface_commit(app->surface);
    wl_display_flush(app->display);
    app->needs_redraw = false;
}

/* Keyboard callbacks */
static void kbd_keymap(void *data, struct wl_keyboard *kbd, uint32_t format, int fd, uint32_t size) {
    (void)kbd;
    wl_app_t *app = data;
    if (format != WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1) {
        close(fd);
        return;
    }
    char *map_shm = mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map_shm == MAP_FAILED) return;

    struct xkb_keymap *keymap = xkb_keymap_new_from_string(
        app->xkb_ctx, map_shm, XKB_KEYMAP_FORMAT_TEXT_V1, XKB_KEYMAP_COMPILE_NO_FLAGS);
    munmap(map_shm, size);
    if (!keymap) return;

    struct xkb_state *state = xkb_state_new(keymap);
    if (!state) {
        xkb_keymap_unref(keymap);
        return;
    }
    xkb_keymap_unref(app->xkb_keymap);
    xkb_state_unref(app->xkb_state);
    app->xkb_keymap = keymap;
    app->xkb_state = state;
}

static void kbd_enter(void *data, struct wl_keyboard *kbd, uint32_t serial, struct wl_surface *surface, struct wl_array *keys) {
    (void)data; (void)kbd; (void)serial; (void)surface; (void)keys;
}

static void kbd_leave(void *data, struct wl_keyboard *kbd, uint32_t serial, struct wl_surface *surface) {
    (void)data; (void)kbd; (void)serial; (void)surface;
}

static void kbd_key(void *data, struct wl_keyboard *kbd, uint32_t serial, uint32_t time_ms, uint32_t key, uint32_t state) {
    (void)kbd; (void)serial; (void)time_ms;
    wl_app_t *app = data;
    if (!app->xkb_state || state != WL_KEYBOARD_KEY_STATE_PRESSED) return;

    uint32_t keycode = key + 8;
    xkb_keysym_t sym = xkb_state_key_get_one_sym(app->xkb_state, keycode);
    char utf8[64];
    int len = xkb_state_key_get_utf8(app->xkb_state, keycode, utf8, sizeof(utf8));
    if (len < 0) utf8[0] = '\0';

    uint32_t mods = 0;
    if (xkb_state_mod_name_is_active(app->xkb_state, XKB_MOD_NAME_SHIFT, XKB_STATE_MODS_EFFECTIVE) > 0) mods |= LFS_MOD_SHIFT;
    if (xkb_state_mod_name_is_active(app->xkb_state, XKB_MOD_NAME_CTRL, XKB_STATE_MODS_EFFECTIVE) > 0) mods |= LFS_MOD_CTRL;
    if (xkb_state_mod_name_is_active(app->xkb_state, XKB_MOD_NAME_ALT, XKB_STATE_MODS_EFFECTIVE) > 0) mods |= LFS_MOD_ALT;

    if (app->key_cb) {
        app->key_cb(app, sym, utf8, mods, app->userdata);
    }
}

static void kbd_modifiers(void *data, struct wl_keyboard *kbd, uint32_t serial,
                          uint32_t depressed, uint32_t latched, uint32_t locked, uint32_t group) {
    (void)kbd; (void)serial;
    wl_app_t *app = data;
    if (app->xkb_state) {
        xkb_state_update_mask(app->xkb_state, depressed, latched, locked, 0, 0, group);
    }
}

static void kbd_repeat_info(void *data, struct wl_keyboard *kbd, int32_t rate, int32_t delay) {
    (void)data; (void)kbd; (void)rate; (void)delay;
}

static const struct wl_keyboard_listener kbd_listener = {
    .keymap = kbd_keymap,
    .enter = kbd_enter,
    .leave = kbd_leave,
    .key = kbd_key,
    .modifiers = kbd_modifiers,
    .repeat_info = kbd_repeat_info,
};

/* Pointer callbacks */
static void ptr_enter(void *data, struct wl_pointer *ptr, uint32_t serial, struct wl_surface *surface, wl_fixed_t sx, wl_fixed_t sy) {
    (void)ptr; (void)serial; (void)surface;
    wl_app_t *app = data;
    app->pointer_x = wl_fixed_to_int(sx);
    app->pointer_y = wl_fixed_to_int(sy);
}

static void ptr_leave(void *data, struct wl_pointer *ptr, uint32_t serial, struct wl_surface *surface) {
    (void)data; (void)ptr; (void)serial; (void)surface;
}

static void ptr_motion(void *data, struct wl_pointer *ptr, uint32_t time_ms, wl_fixed_t sx, wl_fixed_t sy) {
    (void)ptr; (void)time_ms;
    wl_app_t *app = data;
    app->pointer_x = wl_fixed_to_int(sx);
    app->pointer_y = wl_fixed_to_int(sy);
    if (app->pointer_cb) {
        app->pointer_cb(app, app->pointer_x, app->pointer_y, 0, false, true, app->userdata);
    }
}

static void ptr_button(void *data, struct wl_pointer *ptr, uint32_t serial, uint32_t time_ms, uint32_t button, uint32_t state) {
    (void)ptr; (void)serial; (void)time_ms;
    wl_app_t *app = data;
    bool pressed = (state == WL_POINTER_BUTTON_STATE_PRESSED);
    if (app->pointer_cb) {
        app->pointer_cb(app, app->pointer_x, app->pointer_y, button, pressed, false, app->userdata);
    }
}

static void ptr_axis(void *data, struct wl_pointer *ptr, uint32_t time_ms, uint32_t axis, wl_fixed_t value) {
    (void)data; (void)ptr; (void)time_ms; (void)axis; (void)value;
}

static void ptr_frame(void *data, struct wl_pointer *ptr) {
    (void)data; (void)ptr;
}

static const struct wl_pointer_listener ptr_listener = {
    .enter = ptr_enter,
    .leave = ptr_leave,
    .motion = ptr_motion,
    .button = ptr_button,
    .axis = ptr_axis,
    .frame = ptr_frame,
};

static void seat_capabilities(void *data, struct wl_seat *seat, uint32_t caps) {
    wl_app_t *app = data;
    if ((caps & WL_SEAT_CAPABILITY_KEYBOARD) && !app->keyboard) {
        app->keyboard = wl_seat_get_keyboard(seat);
        wl_keyboard_add_listener(app->keyboard, &kbd_listener, app);
    } else if (!(caps & WL_SEAT_CAPABILITY_KEYBOARD) && app->keyboard) {
        wl_keyboard_destroy(app->keyboard);
        app->keyboard = NULL;
    }

    if ((caps & WL_SEAT_CAPABILITY_POINTER) && !app->pointer) {
        app->pointer = wl_seat_get_pointer(seat);
        wl_pointer_add_listener(app->pointer, &ptr_listener, app);
    } else if (!(caps & WL_SEAT_CAPABILITY_POINTER) && app->pointer) {
        wl_pointer_destroy(app->pointer);
        app->pointer = NULL;
    }
}

static void seat_name(void *data, struct wl_seat *seat, const char *name) {
    (void)data; (void)seat; (void)name;
}

static const struct wl_seat_listener seat_listener = {
    .capabilities = seat_capabilities,
    .name = seat_name,
};

static void xdg_wm_base_ping(void *data, struct xdg_wm_base *base, uint32_t serial) {
    (void)data;
    xdg_wm_base_pong(base, serial);
}

static const struct xdg_wm_base_listener xdg_wm_base_listener = {
    .ping = xdg_wm_base_ping,
};

static void xdg_surface_configure(void *data, struct xdg_surface *surface, uint32_t serial) {
    wl_app_t *app = data;
    xdg_surface_ack_configure(surface, serial);
    app->configured = true;
    app->needs_redraw = true;
}

static const struct xdg_surface_listener xdg_surface_listener = {
    .configure = xdg_surface_configure,
};

static void xdg_toplevel_configure(void *data, struct xdg_toplevel *toplevel,
                                   int32_t width, int32_t height, struct wl_array *states) {
    (void)toplevel; (void)states;
    wl_app_t *app = data;
    if (width > 0 && height > 0) {
        app->width = width;
        app->height = height;
    }
}

static void xdg_toplevel_close(void *data, struct xdg_toplevel *toplevel) {
    (void)toplevel;
    wl_app_t *app = data;
    app->running = false;
}

static const struct xdg_toplevel_listener xdg_toplevel_listener = {
    .configure = xdg_toplevel_configure,
    .close = xdg_toplevel_close,
};

static void layer_surface_configure(void *data, struct zwlr_layer_surface_v1 *ls,
                                    uint32_t serial, uint32_t width, uint32_t height) {
    wl_app_t *app = data;
    zwlr_layer_surface_v1_ack_configure(ls, serial);
    if (width > 0) app->width = (int)width;
    if (height > 0) app->height = (int)height;
    app->configured = true;
    app->needs_redraw = true;
}

static void layer_surface_closed(void *data, struct zwlr_layer_surface_v1 *ls) {
    (void)ls;
    wl_app_t *app = data;
    app->running = false;
}

static const struct zwlr_layer_surface_v1_listener layer_surface_listener = {
    .configure = layer_surface_configure,
    .closed = layer_surface_closed,
};

static void registry_global(void *data, struct wl_registry *reg, uint32_t id,
                            const char *iface, uint32_t version) {
    wl_app_t *app = data;
    if (strcmp(iface, wl_compositor_interface.name) == 0) {
        uint32_t v = version < 4 ? version : 4;
        app->compositor = wl_registry_bind(reg, id, &wl_compositor_interface, v);
    } else if (strcmp(iface, wl_shm_interface.name) == 0) {
        app->shm = wl_registry_bind(reg, id, &wl_shm_interface, 1);
    } else if (strcmp(iface, wl_seat_interface.name) == 0) {
        uint32_t v = version < 5 ? version : 5;
        app->seat = wl_registry_bind(reg, id, &wl_seat_interface, v);
        wl_seat_add_listener(app->seat, &seat_listener, app);
    } else if (strcmp(iface, xdg_wm_base_interface.name) == 0) {
        app->xdg_wm_base = wl_registry_bind(reg, id, &xdg_wm_base_interface, 1);
        xdg_wm_base_add_listener(app->xdg_wm_base, &xdg_wm_base_listener, app);
    } else if (strcmp(iface, zwlr_layer_shell_v1_interface.name) == 0) {
        uint32_t v = version < 4 ? version : 4;
        app->layer_shell = wl_registry_bind(reg, id, &zwlr_layer_shell_v1_interface, v);
    }
}

static void registry_remove(void *data, struct wl_registry *reg, uint32_t id) {
    (void)data; (void)reg; (void)id;
}

static const struct wl_registry_listener registry_listener = {
    .global = registry_global,
    .global_remove = registry_remove,
};

int wl_app_init(wl_app_t *app, const wl_app_config_t *cfg) {
    memset(app, 0, sizeof(*app));
    app->cfg = *cfg;
    app->width = cfg->width;
    app->height = cfg->height;
    app->running = true;

    lfs_theme_load_active(&app->theme);
    app->xkb_ctx = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
    if (!app->xkb_ctx) return -1;

    app->display = wl_display_connect(NULL);
    if (!app->display) {
        fprintf(stderr, "Failed to connect to Wayland display\n");
        return -1;
    }

    app->registry = wl_display_get_registry(app->display);
    wl_registry_add_listener(app->registry, &registry_listener, app);
    wl_display_roundtrip(app->display);
    wl_display_roundtrip(app->display);

    if (!app->compositor || !app->shm) {
        fprintf(stderr, "Missing wl_compositor or wl_shm\n");
        return -1;
    }

    app->surface = wl_compositor_create_surface(app->compositor);
    if (cfg->mode == WL_APP_LAYER) {
        if (!app->layer_shell) {
            fprintf(stderr, "Compositor does not support zwlr_layer_shell_v1\n");
            return -1;
        }
        app->layer_surface = zwlr_layer_shell_v1_get_layer_surface(
            app->layer_shell, app->surface, NULL, cfg->layer,
            cfg->app_id ? cfg->app_id : "lfs-desktop");
        zwlr_layer_surface_v1_add_listener(app->layer_surface, &layer_surface_listener, app);
        zwlr_layer_surface_v1_set_size(app->layer_surface, (uint32_t)cfg->width, (uint32_t)cfg->height);
        zwlr_layer_surface_v1_set_anchor(app->layer_surface, cfg->anchor);
        zwlr_layer_surface_v1_set_exclusive_zone(app->layer_surface, cfg->exclusive_zone);
        zwlr_layer_surface_v1_set_keyboard_interactivity(app->layer_surface, cfg->keyboard_interactivity);
        zwlr_layer_surface_v1_set_margin(app->layer_surface, cfg->margin_top, cfg->margin_right,
                                         cfg->margin_bottom, cfg->margin_left);
    } else {
        if (!app->xdg_wm_base) {
            fprintf(stderr, "Compositor does not support xdg_wm_base\n");
            return -1;
        }
        app->xdg_surface = xdg_wm_base_get_xdg_surface(app->xdg_wm_base, app->surface);
        xdg_surface_add_listener(app->xdg_surface, &xdg_surface_listener, app);
        app->xdg_toplevel = xdg_surface_get_toplevel(app->xdg_surface);
        xdg_toplevel_add_listener(app->xdg_toplevel, &xdg_toplevel_listener, app);
        if (cfg->title) xdg_toplevel_set_title(app->xdg_toplevel, cfg->title);
        if (cfg->app_id) xdg_toplevel_set_app_id(app->xdg_toplevel, cfg->app_id);
    }

    wl_surface_commit(app->surface);
    wl_display_roundtrip(app->display);

    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_sigusr1;
    sigaction(SIGUSR1, &sa, NULL);
    return 0;
}

static uint64_t monotonic_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u;
}

void wl_app_run(wl_app_t *app,
                wl_draw_cb draw_cb,
                wl_key_cb key_cb,
                wl_pointer_cb pointer_cb,
                wl_tick_cb tick_cb,
                wl_fd_cb fd_cb,
                void *userdata) {
    app->draw_cb = draw_cb;
    app->key_cb = key_cb;
    app->pointer_cb = pointer_cb;
    app->tick_cb = tick_cb;
    app->fd_cb = fd_cb;
    app->userdata = userdata;

    int wl_fd = wl_display_get_fd(app->display);
    uint64_t next_tick = monotonic_ms() + (uint64_t)(app->cfg.tick_ms > 0 ? app->cfg.tick_ms : 1000);

    while (app->running) {
        if (g_sigusr1) {
            g_sigusr1 = 0;
            wl_app_reload_theme(app);
        }

        if (app->needs_redraw && app->configured) {
            render_frame(app);
        }

        while (wl_display_prepare_read(app->display) != 0) {
            wl_display_dispatch_pending(app->display);
        }
        wl_display_flush(app->display);

        struct pollfd fds[2];
        nfds_t nfds = 1;
        fds[0].fd = wl_fd;
        fds[0].events = POLLIN;
        fds[0].revents = 0;
        if (app->cfg.watch_fd >= 0 && app->cfg.watch_fd != 0) {
            fds[1].fd = app->cfg.watch_fd;
            fds[1].events = POLLIN;
            fds[1].revents = 0;
            nfds = 2;
        }

        int timeout = -1;
        if (app->cfg.tick_ms > 0) {
            uint64_t now = monotonic_ms();
            timeout = now >= next_tick ? 0 : (int)(next_tick - now);
        }

        int ret = poll(fds, nfds, timeout);
        if (ret < 0 && errno == EINTR) {
            wl_display_cancel_read(app->display);
            continue;
        }

        if (ret > 0 && (fds[0].revents & POLLIN)) {
            if (wl_display_read_events(app->display) < 0) break;
            if (wl_display_dispatch_pending(app->display) < 0) break;
        } else {
            wl_display_cancel_read(app->display);
            wl_display_dispatch_pending(app->display);
        }

        if (nfds == 2 && (fds[1].revents & POLLIN) && app->fd_cb) {
            app->fd_cb(app, fds[1].fd, app->userdata);
        }

        if (app->cfg.tick_ms > 0) {
            uint64_t now = monotonic_ms();
            if (now >= next_tick) {
                if (app->tick_cb) app->tick_cb(app, app->userdata);
                next_tick = now + (uint64_t)app->cfg.tick_ms;
            }
        }
    }
}

void wl_app_request_redraw(wl_app_t *app) {
    app->needs_redraw = true;
}

void wl_app_set_hidden(wl_app_t *app, bool hidden) {
    if (app->hidden != hidden) {
        app->hidden = hidden;
        app->needs_redraw = true;
    }
}

void wl_app_reload_theme(wl_app_t *app) {
    lfs_theme_load_active(&app->theme);
    app->needs_redraw = true;
}

void wl_app_quit(wl_app_t *app) {
    app->running = false;
}

void wl_app_destroy(wl_app_t *app) {
    if (app->keyboard) wl_keyboard_destroy(app->keyboard);
    if (app->pointer) wl_pointer_destroy(app->pointer);
    if (app->layer_surface) zwlr_layer_surface_v1_destroy(app->layer_surface);
    if (app->xdg_toplevel) xdg_toplevel_destroy(app->xdg_toplevel);
    if (app->xdg_surface) xdg_surface_destroy(app->xdg_surface);
    if (app->surface) wl_surface_destroy(app->surface);
    if (app->layer_shell) zwlr_layer_shell_v1_destroy(app->layer_shell);
    if (app->xdg_wm_base) xdg_wm_base_destroy(app->xdg_wm_base);
    if (app->seat) wl_seat_destroy(app->seat);
    if (app->shm) wl_shm_destroy(app->shm);
    if (app->compositor) wl_compositor_destroy(app->compositor);
    if (app->registry) wl_registry_destroy(app->registry);
    if (app->display) wl_display_disconnect(app->display);
    if (app->xkb_state) xkb_state_unref(app->xkb_state);
    if (app->xkb_keymap) xkb_keymap_unref(app->xkb_keymap);
    if (app->xkb_ctx) xkb_context_unref(app->xkb_ctx);
}

void wl_set_rgba(cairo_t *cr, lfs_rgba_t c) {
    cairo_set_source_rgba(cr, c.r, c.g, c.b, c.a);
}

void wl_draw_rounded_rect(cairo_t *cr, double x, double y, double w, double h, double r) {
    const double pi = 3.14159265358979323846;
    if (r <= 0.0) {
        cairo_rectangle(cr, x, y, w, h);
        return;
    }
    if (r > w / 2.0) r = w / 2.0;
    if (r > h / 2.0) r = h / 2.0;
    cairo_new_sub_path(cr);
    cairo_arc(cr, x + w - r, y + r, r, -pi / 2.0, 0);
    cairo_arc(cr, x + w - r, y + h - r, r, 0, pi / 2.0);
    cairo_arc(cr, x + r, y + h - r, r, pi / 2.0, pi);
    cairo_arc(cr, x + r, y + r, r, pi, 3.0 * pi / 2.0);
    cairo_close_path(cr);
}

void wl_draw_text(cairo_t *cr,
                  const char *font_desc_str,
                  lfs_rgba_t color,
                  double x,
                  double y,
                  double max_w,
                  const char *text,
                  int align_center_v,
                  double height_box) {
    if (!text) return;
    PangoLayout *layout = pango_cairo_create_layout(cr);
    PangoFontDescription *desc = pango_font_description_from_string(
        font_desc_str && *font_desc_str ? font_desc_str : "DejaVu Sans 10");
    pango_layout_set_font_description(layout, desc);
    pango_layout_set_text(layout, text, -1);
    if (max_w > 0) {
        pango_layout_set_width(layout, (int)(max_w * PANGO_SCALE));
        pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END);
    }

    int tw = 0, th = 0;
    pango_layout_get_pixel_size(layout, &tw, &th);
    double draw_y = align_center_v ? y + (height_box - th) / 2.0 : y;

    wl_set_rgba(cr, color);
    cairo_move_to(cr, x, draw_y);
    pango_cairo_show_layout(cr, layout);

    pango_font_description_free(desc);
    g_object_unref(layout);
}

int lfs_primary_ipv4(char *ifname, size_t ifname_sz, char *addr, size_t addr_sz) {
    struct ifaddrs *ifap = NULL;
    int found = -1;
    if (getifaddrs(&ifap) != 0) return -1;
    for (struct ifaddrs *ifa = ifap; ifa; ifa = ifa->ifa_next) {
        if (!ifa->ifa_addr || ifa->ifa_addr->sa_family != AF_INET) continue;
        if (ifa->ifa_flags & IFF_LOOPBACK) continue;
        struct sockaddr_in *sin = (struct sockaddr_in *)ifa->ifa_addr;
        if (inet_ntop(AF_INET, &sin->sin_addr, addr, (socklen_t)addr_sz)) {
            if (ifname && ifname_sz > 0) snprintf(ifname, ifname_sz, "%s", ifa->ifa_name);
            found = 0;
            break;
        }
    }
    freeifaddrs(ifap);
    return found;
}
