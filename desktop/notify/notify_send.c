#include <dbus/dbus.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "Usage: %s <summary> [body] [app_name] [timeout_ms]\n", argv[0]);
        return 1;
    }
    const char *summary = argv[1];
    const char *body = argc >= 3 ? argv[2] : "";
    const char *app_name = argc >= 4 ? argv[3] : "lfs-notify-send";
    dbus_int32_t timeout = argc >= 5 ? (dbus_int32_t)atoi(argv[4]) : 4000;

    DBusError err;
    dbus_error_init(&err);
    DBusConnection *conn = dbus_bus_get(DBUS_BUS_SESSION, &err);
    if (!conn || dbus_error_is_set(&err)) {
        fprintf(stderr, "D-Bus error: %s\n", err.message ? err.message : "connect failed");
        dbus_error_free(&err);
        return 1;
    }

    DBusMessage *msg = dbus_message_new_method_call(
        "org.freedesktop.Notifications",
        "/org/freedesktop/Notifications",
        "org.freedesktop.Notifications",
        "Notify"
    );

    DBusMessageIter iter, arr, dict;
    dbus_uint32_t replaces_id = 0;
    const char *icon = "";
    dbus_message_iter_init_append(msg, &iter);
    dbus_message_iter_append_basic(&iter, DBUS_TYPE_STRING, &app_name);
    dbus_message_iter_append_basic(&iter, DBUS_TYPE_UINT32, &replaces_id);
    dbus_message_iter_append_basic(&iter, DBUS_TYPE_STRING, &icon);
    dbus_message_iter_append_basic(&iter, DBUS_TYPE_STRING, &summary);
    dbus_message_iter_append_basic(&iter, DBUS_TYPE_STRING, &body);
    dbus_message_iter_open_container(&iter, DBUS_TYPE_ARRAY, "s", &arr);
    dbus_message_iter_close_container(&iter, &arr);
    dbus_message_iter_open_container(&iter, DBUS_TYPE_ARRAY, "{sv}", &dict);
    dbus_message_iter_close_container(&iter, &dict);
    dbus_message_iter_append_basic(&iter, DBUS_TYPE_INT32, &timeout);

    DBusMessage *reply = dbus_connection_send_with_reply_and_block(conn, msg, 3000, &err);
    dbus_message_unref(msg);
    if (!reply || dbus_error_is_set(&err)) {
        fprintf(stderr, "Notify failed: %s\n", err.message ? err.message : "no reply");
        dbus_error_free(&err);
        return 1;
    }

    dbus_uint32_t id = 0;
    if (dbus_message_get_args(reply, &err, DBUS_TYPE_UINT32, &id, DBUS_TYPE_INVALID)) {
        printf("id=%u\n", id);
    }
    dbus_message_unref(reply);
    return 0;
}
