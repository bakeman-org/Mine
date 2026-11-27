// SPDX-License-Identifier: MIT
#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <gio/gio.h>

namespace mine {
namespace {
constexpr char portal[] = "org.freedesktop.portal.Desktop";
constexpr char portalPath[] = "/org/freedesktop/portal/desktop";

struct ColorRequest {
    GMainLoop *loop;
    const char *path = nullptr;
    std::array<double, 3> rgb{};
    bool selected = false;

    void finish() const { g_main_loop_quit(loop); }
};

void response(GDBusConnection *, const gchar *, const gchar *path, const gchar *, const gchar *,
              GVariant *parameters, gpointer data) {
    auto &request = *static_cast<ColorRequest *>(data);
    if (g_strcmp0(path, request.path) || !g_variant_is_of_type(parameters, G_VARIANT_TYPE("(ua{sv})")))
        return;
    guint32 status;
    GVariant *results;
    g_variant_get(parameters, "(u@a{sv})", &status, &results);
    auto &rgb = request.rgb;
    request.selected = status == 0 && g_variant_lookup(results, "color", "(ddd)", &rgb[0], &rgb[1], &rgb[2]) &&
        std::all_of(rgb.begin(), rgb.end(), [](double n) { return std::isfinite(n) && n >= 0 && n <= 1; });
    g_variant_unref(results);
    request.finish();
}

void ownerChanged(GDBusConnection *, const gchar *, const gchar *, const gchar *, const gchar *,
                  GVariant *parameters, gpointer data) {
    const gchar *name, *oldOwner, *newOwner;
    g_variant_get(parameters, "(&s&s&s)", &name, &oldOwner, &newOwner);
    if (*oldOwner && std::strcmp(oldOwner, newOwner)) static_cast<ColorRequest *>(data)->finish();
}

void closed(GDBusConnection *, gboolean, GError *, gpointer data) {
    static_cast<ColorRequest *>(data)->finish();
}

int pick(GDBusConnection *bus, GMainContext *context, double rgb[3]) {
    ColorRequest request{g_main_loop_new(context, FALSE)};
    // Subscribe before PickColor so even a synchronous portal response is queued.
    const guint responseID = g_dbus_connection_signal_subscribe(bus, portal,
        "org.freedesktop.portal.Request", "Response", nullptr, nullptr,
        G_DBUS_SIGNAL_FLAGS_NONE, response, &request, nullptr);
    const guint ownerID = g_dbus_connection_signal_subscribe(bus, "org.freedesktop.DBus",
        "org.freedesktop.DBus", "NameOwnerChanged", "/org/freedesktop/DBus", portal,
        G_DBUS_SIGNAL_FLAGS_NONE, ownerChanged, &request, nullptr);
    const gulong closedID = g_signal_connect(bus, "closed", G_CALLBACK(closed), &request);

    gchar *token = g_uuid_string_random();
    for (gchar *p = token; *p; ++p) if (*p == '-') *p = '_';
    GVariantBuilder options;
    g_variant_builder_init(&options, G_VARIANT_TYPE_VARDICT);
    g_variant_builder_add(&options, "{sv}", "handle_token", g_variant_new_string(token));
    g_free(token);
    GVariant *handle = g_dbus_connection_call_sync(bus, portal, portalPath, "org.freedesktop.portal.Screenshot",
        "PickColor", g_variant_new("(s@a{sv})", "", g_variant_builder_end(&options)), G_VARIANT_TYPE("(o)"),
        G_DBUS_CALL_FLAGS_NONE, -1, nullptr, nullptr);
    if (handle) {
        g_variant_get(handle, "(&o)", &request.path);
        if (!g_dbus_connection_is_closed(bus)) g_main_loop_run(request.loop);
        if (request.selected) std::copy(request.rgb.begin(), request.rgb.end(), rgb);
        g_variant_unref(handle);
    }
    g_signal_handler_disconnect(bus, closedID);
    g_dbus_connection_signal_unsubscribe(bus, ownerID);
    g_dbus_connection_signal_unsubscribe(bus, responseID);
    g_main_loop_unref(request.loop);
    return request.selected ? 0 : -1;
}
} // namespace

int pick_screen_color(double rgb[3]) {
    if (!rgb) return -1;
    gchar *address = g_dbus_address_get_for_bus_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
    if (!address) return -1;
    GMainContext *context = g_main_context_new();
    g_main_context_push_thread_default(context);
    auto flags = GDBusConnectionFlags(G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT |
                                     G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION);
    GDBusConnection *bus = g_dbus_connection_new_for_address_sync(address, flags, nullptr, nullptr, nullptr);
    g_free(address);
    const int result = bus ? pick(bus, context, rgb) : -1;
    if (bus) g_object_unref(bus);
    g_main_context_pop_thread_default(context);
    g_main_context_unref(context);
    return result;
}
} // namespace mine
