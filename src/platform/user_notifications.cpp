// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/notification_abi.h"
#include "../bridge/namespace_path.hpp"
#include <gio/gio.h>
#include <sys/eventfd.h>
#include <unistd.h>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <string>

namespace mine {
namespace {
constexpr char service[] = "org.freedesktop.Notifications";
constexpr char path[] = "/org/freedesktop/Notifications";
constexpr char busService[] = "org.freedesktop.DBus";
constexpr char busPath[] = "/org/freedesktop/DBus";

// Native startup policy. Guest setenv must not turn a user's denied preference into consent.
const bool notificationsAllowed = [] {
    const char *value = std::getenv("MINE_USER_NOTIFICATIONS");
    return value && std::strcmp(value, "1") == 0;
}();

struct Events {
    int fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
    std::string owner;
    std::mutex mutex;
    std::deque<mine_notification_event> queue;

    ~Events() { if (fd >= 0) close(fd); }
};

struct Transport {
    GDBusConnection *bus = nullptr;
    std::shared_ptr<Events> events;
    std::string match;
    guint filter = 0;
    uint32_t capabilities = 0;
    bool subscribed = false;

    ~Transport() {
        if (!bus) return;
        if (filter) g_dbus_connection_remove_filter(bus, filter);
        if (subscribed)
            g_dbus_connection_call(bus, busService, busPath, busService, "RemoveMatch",
                g_variant_new("(s)", match.c_str()), nullptr, G_DBUS_CALL_FLAGS_NO_AUTO_START,
                1000, nullptr, nullptr, nullptr);
        g_object_unref(bus);
    }
};

int errorStatus(GError *error) {
    if (g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_ACCESS_DENIED) ||
        g_error_matches(error, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED))
        return MINE_NOTIFY_DENIED;
    if (g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_SERVICE_UNKNOWN) ||
        g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_NAME_HAS_NO_OWNER) ||
        g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_NO_REPLY) ||
        g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CLOSED) ||
        g_error_matches(error, G_IO_ERROR, G_IO_ERROR_TIMED_OUT))
        return MINE_NOTIFY_UNAVAILABLE;
    return MINE_NOTIFY_FAILED;
}

GDBusMessage *filter(GDBusConnection *, GDBusMessage *message, gboolean incoming, gpointer data) {
    auto &events = **static_cast<std::shared_ptr<Events> *>(data);
    if (!incoming || g_dbus_message_get_message_type(message) != G_DBUS_MESSAGE_TYPE_SIGNAL ||
        g_strcmp0(g_dbus_message_get_sender(message), events.owner.c_str()) ||
        g_strcmp0(g_dbus_message_get_path(message), path) ||
        g_strcmp0(g_dbus_message_get_interface(message), service))
        return message;

    auto *body = g_dbus_message_get_body(message);
    if (!body) return message;
    const char *member = g_dbus_message_get_member(message);
    mine_notification_event event{};
    if (g_strcmp0(member, "NotificationClosed") == 0 &&
        g_variant_is_of_type(body, G_VARIANT_TYPE("(uu)"))) {
        event.kind = MINE_NOTIFY_CLOSED;
        g_variant_get(body, "(uu)", &event.identifier, &event.reason);
    } else if (g_variant_is_of_type(body, G_VARIANT_TYPE("(us)"))) {
        if (g_strcmp0(member, "ActionInvoked") == 0) event.kind = MINE_NOTIFY_ACTION;
        else if (g_strcmp0(member, "ActivationToken") == 0) event.kind = MINE_NOTIFY_ACTIVATION;
        else if (g_strcmp0(member, "NotificationReplied") == 0) event.kind = MINE_NOTIFY_REPLY;
        if (!event.kind) return message;
        const char *text;
        g_variant_get(body, "(u&s)", &event.identifier, &text);
        const size_t length = std::strlen(text);
        if (length >= sizeof(event.text)) return message;
        std::memcpy(event.text, text, length);
    } else {
        return message;
    }
    {
        std::lock_guard lock(events.mutex);
        if (events.queue.size() >= 256) events.queue.pop_front();
        events.queue.push_back(event);
    }
    // GIO's connection worker only queues events. Guest dispatch owns callbacks.
    const uint64_t one = 1;
    while (write(events.fd, &one, sizeof(one)) < 0 && errno == EINTR) {}
    return message;
}

int32_t open(void **output, uint32_t *caps, int32_t *fd) {
    *output = nullptr;
    *caps = 0;
    *fd = -1;
    if (!notificationsAllowed) return MINE_NOTIFY_DENIED;

    auto transport = std::make_unique<Transport>();
    transport->bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
    if (!transport->bus) return MINE_NOTIFY_UNAVAILABLE;
    GError *error = nullptr;
    auto *reply = g_dbus_connection_call_sync(transport->bus, service, path, service,
        "GetCapabilities", nullptr, G_VARIANT_TYPE("(as)"), G_DBUS_CALL_FLAGS_NONE, 1500, nullptr, &error);
    if (!reply) {
        int status = errorStatus(error);
        g_clear_error(&error);
        return status;
    }
    auto *list = g_variant_get_child_value(reply, 0);
    GVariantIter iterator;
    g_variant_iter_init(&iterator, list);
    const char *name;
    uint32_t capabilities = 0;
    while (g_variant_iter_next(&iterator, "&s", &name)) {
        if (!std::strcmp(name, "actions")) capabilities |= MINE_NOTIFY_ACTIONS;
        if (!std::strcmp(name, "sound")) capabilities |= MINE_NOTIFY_SOUND;
        if (!std::strcmp(name, "body-markup")) capabilities |= MINE_NOTIFY_BODY_MARKUP;
        if (!std::strcmp(name, "inline-reply")) capabilities |= MINE_NOTIFY_INLINE_REPLY;
    }
    g_variant_unref(list);
    g_variant_unref(reply);
    reply = g_dbus_connection_call_sync(transport->bus, busService, busPath, busService, "GetNameOwner",
        g_variant_new("(s)", service), G_VARIANT_TYPE("(s)"), G_DBUS_CALL_FLAGS_NO_AUTO_START,
        1000, nullptr, nullptr);
    if (!reply) return MINE_NOTIFY_UNAVAILABLE;
    transport->events = std::make_shared<Events>();
    auto &events = *transport->events;
    g_variant_get(reply, "(&s)", &name);
    if (g_dbus_is_unique_name(name)) events.owner = name;
    g_variant_unref(reply);
    if (events.owner.empty() || events.fd < 0) return MINE_NOTIFY_FAILED;

    transport->match = "type='signal',sender='" + events.owner + "',path='" + path +
        "',interface='" + service + "'";
    auto *retained = new std::shared_ptr<Events>(transport->events);
    transport->filter = g_dbus_connection_add_filter(transport->bus, filter, retained,
        [](gpointer p) { delete static_cast<std::shared_ptr<Events> *>(p); });
    reply = g_dbus_connection_call_sync(transport->bus, busService, busPath, busService, "AddMatch",
        g_variant_new("(s)", transport->match.c_str()), G_VARIANT_TYPE_UNIT,
        G_DBUS_CALL_FLAGS_NO_AUTO_START, 1000, nullptr, nullptr);
    if (!reply) return MINE_NOTIFY_FAILED;
    g_variant_unref(reply);
    transport->subscribed = true;
    transport->capabilities = capabilities;
    *caps = capabilities;
    *fd = events.fd;
    *output = transport.release();
    return MINE_NOTIFY_OK;
}

void closeTransport(void *pointer) { delete static_cast<Transport *>(pointer); }

int32_t sendDelivery(void *pointer, const char *app, uint32_t replace, const char *title, const char *body,
                     const char *const *actions, size_t actionCount, int32_t silent, uint32_t *identifier,
                     const mine_notification_delivery *delivery) {
    *identifier = 0;
    auto &transport = *static_cast<Transport *>(pointer);
    if (!app || !title || !body || !g_utf8_validate(app, -1, nullptr) || !g_utf8_validate(title, -1, nullptr) ||
        !g_utf8_validate(body, -1, nullptr) || actionCount % 2 != 0)
        return MINE_NOTIFY_INVALID;
    for (size_t i = 0; i < actionCount; ++i) {
        if (!actions[i] || !g_utf8_validate(actions[i], -1, nullptr) ||
            (i % 2 == 0 && std::strlen(actions[i]) >= MINE_NOTIFY_EVENT_TEXT_CAPACITY))
            return MINE_NOTIFY_INVALID;
    }
    GVariantBuilder hints;
    g_variant_builder_init(&hints, G_VARIANT_TYPE_VARDICT);
    if (silent) g_variant_builder_add(&hints, "{sv}", "suppress-sound", g_variant_new_boolean(TRUE));
    if (delivery) {
        const auto &media = delivery->media;
        for (auto [key, path] : {std::pair{"image-path",media.image_path}, std::pair{"sound-file",silent?nullptr:media.sound_file}}) {
            if (!path || path[0]!='/') continue;
            mine::NamespacePath mapped(path);
            if (!mapped.error() && g_file_test(mapped.get(),G_FILE_TEST_IS_REGULAR))
                g_variant_builder_add(&hints,"{sv}",key,g_variant_new_string(mapped.get()));
        }
        if (transport.capabilities & MINE_NOTIFY_INLINE_REPLY) {
            for (auto [key, text] : {std::pair{"x-kde-reply-submit-button-text", delivery->reply_button_title},
                                    std::pair{"x-kde-reply-placeholder-text", delivery->reply_placeholder}}) {
                if (text && g_utf8_validate(text, -1, nullptr))
                    g_variant_builder_add(&hints, "{sv}", key, g_variant_new_string(text));
            }
        }
    }
    std::unique_ptr<gchar, decltype(&g_free)> escaped(nullptr, &g_free);
    if (transport.capabilities & MINE_NOTIFY_BODY_MARKUP) escaped.reset(g_markup_escape_text(body, -1));
    GError *error = nullptr;
    GVariant *reply = g_dbus_connection_call_sync(transport.bus, transport.events->owner.c_str(), path,
        service, "Notify", g_variant_new("(susss@as@a{sv}i)", app, replace, "", title, escaped ? escaped.get() : body,
            g_variant_new_strv(actions, actionCount), g_variant_builder_end(&hints), -1),
        G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NO_AUTO_START, 1500, nullptr, &error);
    if (!reply) {
        int status = errorStatus(error);
        g_clear_error(&error);
        return status;
    }
    g_variant_get(reply, "(u)", identifier);
    g_variant_unref(reply);
    return *identifier ? MINE_NOTIFY_OK : MINE_NOTIFY_FAILED;
}

int32_t sendMedia(void *pointer, const char *app, uint32_t replace, const char *title, const char *body,
                  const char *const *actions, size_t actionCount, int32_t silent, uint32_t *identifier,
                  const mine_notification_media *media) {
    mine_notification_delivery delivery{};
    if (media) delivery.media = *media;
    return sendDelivery(pointer, app, replace, title, body, actions, actionCount, silent, identifier,
                        media ? &delivery : nullptr);
}

int32_t send(void *pointer, const char *app, uint32_t replace, const char *title, const char *body,
             const char *const *actions, size_t actionCount, int32_t silent, uint32_t *identifier) {
    return sendMedia(pointer,app,replace,title,body,actions,actionCount,silent,identifier,nullptr);
}

int32_t remove(void *pointer, uint32_t identifier) {
    auto &transport = *static_cast<Transport *>(pointer);
    GError *error = nullptr;
    auto *reply = g_dbus_connection_call_sync(transport.bus, transport.events->owner.c_str(), path,
        service, "CloseNotification", g_variant_new("(u)", identifier), G_VARIANT_TYPE_UNIT,
        G_DBUS_CALL_FLAGS_NO_AUTO_START, 1500, nullptr, &error);
    if (!reply) {
        int status = errorStatus(error);
        g_clear_error(&error);
        return status;
    }
    g_variant_unref(reply);
    return MINE_NOTIFY_OK;
}

int32_t next(void *pointer, mine_notification_event *event) {
    auto &events = *static_cast<Transport *>(pointer)->events;
    uint64_t pending;
    while (read(events.fd, &pending, sizeof(pending)) < 0 && errno == EINTR) {}
    std::lock_guard lock(events.mutex);
    if (events.queue.empty()) return 0;
    *event = events.queue.front();
    events.queue.pop_front();
    return 1;
}
} // namespace

uintptr_t user_notification_symbol(const std::string &name) {
    if (name == "_mine_host_notification_open") return reinterpret_cast<uintptr_t>(&open);
    if (name == "_mine_host_notification_close") return reinterpret_cast<uintptr_t>(&closeTransport);
    if (name == "_mine_host_notification_send_media") return reinterpret_cast<uintptr_t>(&sendMedia);
    if (name == "_mine_host_notification_send_delivery") return reinterpret_cast<uintptr_t>(&sendDelivery);
    if (name == "_mine_host_notification_send") return reinterpret_cast<uintptr_t>(&send);
    if (name == "_mine_host_notification_remove") return reinterpret_cast<uintptr_t>(&remove);
    if (name == "_mine_host_notification_next") return reinterpret_cast<uintptr_t>(&next);
    return 0;
}
} // namespace mine
