// SPDX-License-Identifier: MIT
// libmpv client bridge. The macOS client ABI is stable across platforms, so
// Mine forwards the small set of entry points used by media applications to
// the host's libmpv. Guest and host share this address space; handles and
// event structures keep their native layout.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <dlfcn.h>
#include <string>

namespace mine {
namespace {
using create_fn = void *(*)();
using initialize_fn = int (*)(void *);
using set_option_fn = int (*)(void *, const char *, int, void *);
using set_property_fn = int (*)(void *, const char *, int, const void *);
using command_fn = int (*)(void *, const char **);
using observe_property_fn = int (*)(void *, uint64_t, const char *, int);
using request_event_fn = int (*)(void *, int, int);
using wait_event_fn = void *(*)(void *, double);
using destroy_fn = void (*)(void *);
using api_version_fn = unsigned long (*)();

struct Library {
    void *handle = nullptr;
    create_fn create = nullptr;
    initialize_fn initialize = nullptr;
    set_option_fn set_option = nullptr;
    set_property_fn set_property = nullptr;
    command_fn command = nullptr;
    observe_property_fn observe_property = nullptr;
    request_event_fn request_event = nullptr;
    wait_event_fn wait_event = nullptr;
    destroy_fn destroy = nullptr;
    destroy_fn terminate_destroy = nullptr;
    api_version_fn api_version = nullptr;
    bool ready() const {
        return create && initialize && set_option && set_property && command &&
               observe_property && request_event && wait_event && destroy &&
               terminate_destroy && api_version;
    }
};

Library &library() {
    static Library value = [] {
        Library loaded;
        for (const char *name : {"libmpv.so.2", "libmpv.so.1", "libmpv.so"}) {
            loaded.handle = dlopen(name, RTLD_NOW | RTLD_LOCAL);
            if (loaded.handle)
                break;
        }
        if (!loaded.handle) {
            std::fprintf(stderr, "mine: mpv: cannot load host libmpv: %s\n", dlerror());
            return loaded;
        }
        auto fetch = [&](const char *symbol) { return dlsym(loaded.handle, symbol); };
        loaded.create = reinterpret_cast<create_fn>(fetch("mpv_create"));
        loaded.initialize = reinterpret_cast<initialize_fn>(fetch("mpv_initialize"));
        loaded.set_option = reinterpret_cast<set_option_fn>(fetch("mpv_set_option"));
        loaded.set_property = reinterpret_cast<set_property_fn>(fetch("mpv_set_property"));
        loaded.command = reinterpret_cast<command_fn>(fetch("mpv_command"));
        loaded.observe_property =
            reinterpret_cast<observe_property_fn>(fetch("mpv_observe_property"));
        loaded.request_event = reinterpret_cast<request_event_fn>(fetch("mpv_request_event"));
        loaded.wait_event = reinterpret_cast<wait_event_fn>(fetch("mpv_wait_event"));
        loaded.destroy = reinterpret_cast<destroy_fn>(fetch("mpv_destroy"));
        loaded.terminate_destroy =
            reinterpret_cast<destroy_fn>(fetch("mpv_terminate_destroy"));
        loaded.api_version = reinterpret_cast<api_version_fn>(fetch("mpv_client_api_version"));
        if (!loaded.ready()) {
            std::fprintf(stderr, "mine: mpv: host libmpv is incomplete\n");
            loaded.handle = nullptr;
        }
        return loaded;
    }();
    return value;
}

constexpr int unavailable_error = -11; // MPV_ERROR_UNINITIALIZED
bool tracing() {
    return std::getenv("MINE_TRACE_MPV") != nullptr;
}
void trace_command(const char **args) {
    if (!tracing() || !args)
        return;
    std::fprintf(stderr, "mine: mpv_command(");
    for (size_t n = 0; args[n]; ++n)
        std::fprintf(stderr, "%s\"%s\"", n ? ", " : "", args[n]);
    std::fprintf(stderr, ")\n");
}

void *create() { return library().create ? library().create() : nullptr; }
int initialize(void *context) {
    return library().initialize ? library().initialize(context) : unavailable_error;
}
int set_option(void *context, const char *name, int format, void *data) {
    if (tracing())
        std::fprintf(stderr, "mine: mpv_set_option(%s, format=%d)\n", name ? name : "", format);
    return library().set_option ? library().set_option(context, name, format, data)
                                : unavailable_error;
}
int set_property(void *context, const char *name, int format, const void *data) {
    return library().set_property ? library().set_property(context, name, format, data)
                                  : unavailable_error;
}
int command(void *context, const char **args) {
    trace_command(args);
    return library().command ? library().command(context, args) : unavailable_error;
}
int observe_property(void *context, uint64_t reply_userdata, const char *name, int format) {
    return library().observe_property
               ? library().observe_property(context, reply_userdata, name, format)
               : unavailable_error;
}
int request_event(void *context, int event, int enable) {
    return library().request_event ? library().request_event(context, event, enable)
                                   : unavailable_error;
}
void *wait_event(void *context, double timeout) {
    return library().wait_event ? library().wait_event(context, timeout) : nullptr;
}
void destroy(void *context) {
    if (library().destroy)
        library().destroy(context);
}
void terminate_destroy(void *context) {
    if (library().terminate_destroy)
        library().terminate_destroy(context);
}
unsigned long api_version() {
    return library().api_version ? library().api_version() : 0;
}
} // namespace

uintptr_t mpv_symbol(const std::string &name) {
    if (name == "_mine_host_mpv_create")
        return reinterpret_cast<uintptr_t>(&create);
    if (name == "_mine_host_mpv_initialize")
        return reinterpret_cast<uintptr_t>(&initialize);
    if (name == "_mine_host_mpv_set_option")
        return reinterpret_cast<uintptr_t>(&set_option);
    if (name == "_mine_host_mpv_set_property")
        return reinterpret_cast<uintptr_t>(&set_property);
    if (name == "_mine_host_mpv_command")
        return reinterpret_cast<uintptr_t>(&command);
    if (name == "_mine_host_mpv_observe_property")
        return reinterpret_cast<uintptr_t>(&observe_property);
    if (name == "_mine_host_mpv_request_event")
        return reinterpret_cast<uintptr_t>(&request_event);
    if (name == "_mine_host_mpv_wait_event")
        return reinterpret_cast<uintptr_t>(&wait_event);
    if (name == "_mine_host_mpv_destroy")
        return reinterpret_cast<uintptr_t>(&destroy);
    if (name == "_mine_host_mpv_terminate_destroy")
        return reinterpret_cast<uintptr_t>(&terminate_destroy);
    if (name == "_mine_host_mpv_client_api_version")
        return reinterpret_cast<uintptr_t>(&api_version);
    return 0;
}
} // namespace mine
