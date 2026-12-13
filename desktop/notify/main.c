#define _POSIX_C_SOURCE 200809L
#include "../common/wl_app.h"
#include "notify_queue.h"
#include "wlr-layer-shell-unstable-v1-client-protocol.h"

#include <dbus/dbus.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef struct {
    DBusConnection *conn;
    lfs_notify_queue_t queue;
    wl_app_t *app;
} notifyd_state_t;

static uint64_t now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u;
}

static void sync_visibility(notifyd_state_t *st) {
    bool empty = (lfs_notify_queue_head(&st->queue) == NULL);
    wl_app_set_hidden(st->app, empty);
    if (!empty) {
        wl_app_request_redraw(st->app);
    }
}

static DBusHandlerResult on_dbus_message(DBusConnection *conn, DBusMessage *msg, void *userdata) {
    notifyd_state_t *st = userdata;

    if (dbus_message_is_method_call(msg, "org.freedesktop.Notifications", "GetServerInformation")) {
        DBusMessage *reply = dbus_message_new_method_return(msg);
        const char *name = "lfs-notifyd";
        const char *vendor = "LFS Distro";
        const char *ver = "0.1";
        const char *spec = "1.2";
        dbus_message_append_args(reply,
                                 DBUS_TYPE_STRING, &name,
                                 DBUS_TYPE_STRING, &vendor,
                                 DBUS_TYPE_STRING, &ver,
                                 DBUS_TYPE_STRING, &spec,
                                 DBUS_TYPE_INVALID);
        dbus_connection_send(conn, reply, NULL);
        dbus_message_unref(reply);
        return DBUS_HANDLER_RESULT_HANDLED;
    }

    if (dbus_message_is_method_call(msg, "org.freedesktop.Notifications", "GetCapabilities")) {
        DBusMessage *reply = dbus_message_new_method_return(msg);
        DBusMessageIter iter, arr;
        const char *cap = "body";
        dbus_message_iter_init_append(reply, &iter);
        dbus_message_iter_open_container(&iter, DBUS_TYPE_ARRAY, "s", &arr);
        dbus_message_iter_append_basic(&arr, DBUS_TYPE_STRING, &cap);
        dbus_message_iter_close_container(&iter, &arr);
        dbus_connection_send(conn, reply, NULL);
        dbus_message_unref(reply);
        return DBUS_HANDLER_RESULT_HANDLED;
    }

    if (dbus_message_is_method_call(msg, "org.freedesktop.Notifications", "Notify")) {
        DBusMessageIter iter;
        const char *app_name = "", *icon = "", *summary = "", *body = "";
        dbus_uint32_t replaces_id = 0;
        dbus_int32_t timeout = -1;

        if (dbus_message_iter_init(msg, &iter)) {
            if (dbus_message_iter_get_arg_type(&iter) == DBUS_TYPE_STRING) dbus_message_iter_get_basic(&iter, &app_name);
            dbus_message_iter_next(&iter);
            if (dbus_message_iter_get_arg_type(&iter) == DBUS_TYPE_UINT32) dbus_message_iter_get_basic(&iter, &replaces_id);
            dbus_message_iter_next(&iter);
            if (dbus_message_iter_get_arg_type(&iter) == DBUS_TYPE_STRING) dbus_message_iter_get_basic(&iter, &icon);
            (void)icon;
            dbus_message_iter_next(&iter);
            if (dbus_message_iter_get_arg_type(&iter) == DBUS_TYPE_STRING) dbus_message_iter_get_basic(&iter, &summary);
            dbus_message_iter_next(&iter);
            if (dbus_message_iter_get_arg_type(&iter) == DBUS_TYPE_STRING) dbus_message_iter_get_basic(&iter, &body);
            dbus_message_iter_next(&iter);
            dbus_message_iter_next(&iter); /* actions */
            dbus_message_iter_next(&iter); /* hints */
            if (dbus_message_iter_get_arg_type(&iter) == DBUS_TYPE_INT32) dbus_message_iter_get_basic(&iter, &timeout);
        }

        dbus_uint32_t id = lfs_notify_queue_push(&st->queue, replaces_id, app_name, summary, body, timeout, now_ms());
        sync_visibility(st);

        DBusMessage *reply = dbus_message_new_method_return(msg);
        dbus_message_append_args(reply, DBUS_TYPE_UINT32, &id, DBUS_TYPE_INVALID);
        dbus_connection_send(conn, reply, NULL);
        dbus_message_unref(reply);
        return DBUS_HANDLER_RESULT_HANDLED;
    }

    if (dbus_message_is_method_call(msg, "org.freedesktop.Notifications", "CloseNotification")) {
        dbus_uint32_t id = 0;
        DBusError err;
        dbus_error_init(&err);
        if (dbus_message_get_args(msg, &err, DBUS_TYPE_UINT32, &id, DBUS_TYPE_INVALID)) {
            lfs_notify_queue_close(&st->queue, id);
            sync_visibility(st);
        }
        dbus_error_free(&err);
        DBusMessage *reply = dbus_message_new_method_return(msg);
        dbus_connection_send(conn, reply, NULL);
        dbus_message_unref(reply);
        return DBUS_HANDLER_RESULT_HANDLED;
    }

    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
}

static void on_draw(wl_app_t *app, cairo_t *cr, int width, int height, void *userdata) {
    notifyd_state_t *st = userdata;
    const lfs_notification_t *n = lfs_notify_queue_head(&st->queue);
    if (!n) return;

    wl_set_rgba(cr, app->theme.surface);
    wl_draw_rounded_rect(cr, 0, 0, width, height, app->theme.radius);
    cairo_fill(cr);

    wl_set_rgba(cr, app->theme.accent);
    cairo_set_line_width(cr, 2.0);
    wl_draw_rounded_rect(cr, 1, 1, width - 2, height - 2, app->theme.radius);
    cairo_stroke(cr);

    wl_draw_text(cr, app->theme.font_ui, app->theme.accent, 14, 10, width - 28, n->app_name, 0, 18);
    wl_draw_text(cr, app->theme.font_ui, app->theme.fg, 14, 30, width - 28, n->summary, 0, 22);
    wl_draw_text(cr, app->theme.font_ui, app->theme.fg_muted, 14, 54, width - 28, n->body, 0, 28);
}

static void on_pointer(wl_app_t *app, int x, int y, uint32_t button, bool pressed, bool motion, void *userdata) {
    (void)app; (void)x; (void)y;
    if (motion || !pressed || button != 0x110) return;
    notifyd_state_t *st = userdata;
    const lfs_notification_t *n = lfs_notify_queue_head(&st->queue);
    if (n) {
        lfs_notify_queue_close(&st->queue, n->id);
        sync_visibility(st);
    }
}

static void pump_dbus(notifyd_state_t *st) {
    dbus_connection_read_write(st->conn, 0);
    while (dbus_connection_dispatch(st->conn) == DBUS_DISPATCH_DATA_REMAINS) {}
}

static void on_tick(wl_app_t *app, void *userdata) {
    (void)app;
    notifyd_state_t *st = userdata;
    pump_dbus(st);
    if (lfs_notify_queue_expire(&st->queue, now_ms()) > 0) {
        sync_visibility(st);
    }
}

static void on_fd(wl_app_t *app, int fd, void *userdata) {
    (void)app; (void)fd;
    notifyd_state_t *st = userdata;
    pump_dbus(st);
}

int main(void) {
    DBusError err;
    dbus_error_init(&err);

    DBusConnection *conn = dbus_bus_get(DBUS_BUS_SESSION, &err);
    if (dbus_error_is_set(&err) || !conn) {
        fprintf(stderr, "lfs-notifyd: D-Bus session error: %s\n", err.message ? err.message : "unknown");
        dbus_error_free(&err);
        return 1;
    }

    int ret = dbus_bus_request_name(conn, "org.freedesktop.Notifications",
                                    DBUS_NAME_FLAG_REPLACE_EXISTING, &err);
    if (dbus_error_is_set(&err) || ret != DBUS_REQUEST_NAME_REPLY_PRIMARY_OWNER) {
        fprintf(stderr, "lfs-notifyd: failed to claim org.freedesktop.Notifications: %s\n",
                err.message ? err.message : "already owned");
        dbus_error_free(&err);
        return 1;
    }

    notifyd_state_t st;
    memset(&st, 0, sizeof(st));
    st.conn = conn;
    lfs_notify_queue_init(&st.queue);

    static const DBusObjectPathVTable vtable = {
        .message_function = on_dbus_message,
    };
    dbus_connection_register_object_path(conn, "/org/freedesktop/Notifications", &vtable, &st);

    int dbus_fd = -1;
    dbus_connection_get_unix_fd(conn, &dbus_fd);

    wl_app_config_t cfg = {
        .mode = WL_APP_LAYER,
        .app_id = "lfs-notifyd",
        .title = "LFS Notifications",
        .width = 360,
        .height = 92,
        .layer = ZWLR_LAYER_SHELL_V1_LAYER_OVERLAY,
        .anchor = ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP | ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT,
        .exclusive_zone = 0,
        .keyboard_interactivity = ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_NONE,
        .margin_top = 44,
        .margin_right = 14,
        .tick_ms = 150,
        .watch_fd = dbus_fd,
    };

    wl_app_t app;
    if (wl_app_init(&app, &cfg) != 0) return 1;
    st.app = &app;
    wl_app_set_hidden(&app, true);
    wl_app_run(&app, on_draw, NULL, on_pointer, on_tick, on_fd, &st);
    wl_app_destroy(&app);
    return 0;
}
