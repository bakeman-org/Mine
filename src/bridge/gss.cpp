// SPDX-License-Identifier: MIT -- Darwin packed POD to real Linux MIT GSS API.
#include "../../sdk/include/mine/gss_abi.h"
#include "allocation.hpp"
#include <cerrno>
#include <cstring>
#include <gssapi/gssapi.h>
#include <map>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <vector>

namespace mine {
namespace {
static_assert(sizeof(mine_gss_oid) == 12 && offsetof(mine_gss_oid, elements) == 4);
static_assert(sizeof(mine_gss_buffer) == 16 && offsetof(mine_gss_buffer, value) == 8);
static_assert(sizeof(mine_gss_oid_set) == 16 && offsetof(mine_gss_oid_set, elements) == 8);
static_assert(sizeof(mine_gss_bindings) == 56 && offsetof(mine_gss_bindings, initiator_address) == 4 &&
              offsetof(mine_gss_bindings, acceptor_address) == 24 &&
              offsetof(mine_gss_bindings, application_data) == 40);
static_assert(sizeof(gss_OID_desc) == 16 && offsetof(gss_OID_desc, elements) == 8);
static_assert(sizeof(struct gss_channel_bindings_struct) == 64);

template <typename T> T load(const void *p) {
    T value{};
    if (p)
        std::memcpy(&value, p, sizeof(value));
    return value;
}
template <typename T> void store(void *p, const T &value) {
    if (p)
        std::memcpy(p, &value, sizeof(value));
}
uint32_t localError(uint32_t *minor, uint32_t major, int detail) {
    if (!minor)
        return GSS_S_CALL_INACCESSIBLE_WRITE;
    store(minor, static_cast<uint32_t>(detail));
    return major;
}
template <typename Function> uint32_t guarded(uint32_t *minor, Function function) {
    if (!minor)
        return GSS_S_CALL_INACCESSIBLE_WRITE;
    try {
        return function();
    } catch (const std::bad_alloc &) {
        return localError(minor, GSS_S_FAILURE, ENOMEM);
    }
}
struct Oid {
    gss_OID_desc value{};
    bool present = false;
    explicit Oid(const void *input) {
        if (input) {
            auto p = load<mine_gss_oid>(input);
            value.length = p.length;
            value.elements = p.elements;
            present = true;
        }
    }
    gss_OID pointer() { return present ? &value : GSS_C_NO_OID; }
};
struct Oids {
    gss_OID_set_desc value{};
    std::vector<gss_OID_desc> entries;
    bool present = false;
    explicit Oids(const void *input) {
        if (!input)
            return;
        auto p = load<mine_gss_oid_set>(input);
        present = true;
        entries.reserve(p.count);
        for (size_t i = 0; i < p.count; ++i) {
            Oid oid(static_cast<const unsigned char *>(static_cast<const void *>(p.elements)) +
                    i * sizeof(mine_gss_oid));
            entries.push_back(oid.value);
        }
        value.count = entries.size();
        value.elements = entries.data();
    }
    gss_OID_set pointer() { return present ? &value : GSS_C_NO_OID_SET; }
};
struct InputBuffer {
    gss_buffer_desc value{};
    bool present = false;
    explicit InputBuffer(const void *input) {
        if (input) {
            auto p = load<mine_gss_buffer>(input);
            value.length = p.length;
            value.value = p.value;
            present = true;
        }
    }
    gss_buffer_t pointer() { return present ? &value : GSS_C_NO_BUFFER; }
};
struct Bindings {
    struct gss_channel_bindings_struct value{};
    bool present = false;
    explicit Bindings(const void *input) {
        if (!input)
            return;
        auto p = load<mine_gss_bindings>(input);
        present = true;
        value.initiator_addrtype = p.initiator_addrtype;
        value.initiator_address.length = p.initiator_address.length;
        value.initiator_address.value = p.initiator_address.value;
        value.acceptor_addrtype = p.acceptor_addrtype;
        value.acceptor_address.length = p.acceptor_address.length;
        value.acceptor_address.value = p.acceptor_address.value;
        value.application_data.length = p.application_data.length;
        value.application_data.value = p.application_data.value;
    }
    gss_channel_bindings_t pointer() { return present ? &value : GSS_C_NO_CHANNEL_BINDINGS; }
};
struct OutputBuffer {
    gss_buffer_desc value{};
    ~OutputBuffer() {
        OM_uint32 ignored = 0;
        if (value.value)
            ::gss_release_buffer(&ignored, &value);
    }
    bool copy(void *output) {
        if (!output)
            return true;
        mine_gss_buffer result{};
        if (value.value) {
            if (value.length == SIZE_MAX)
                return false;
            result.value = guest_malloc(value.length + 1);
            if (!result.value)
                return false;
            std::memcpy(result.value, value.value, value.length);
            static_cast<char *>(result.value)[value.length] = 0;
            result.length = value.length;
        }
        store(output, result);
        return true;
    }
};
// Actual-mechanism OIDs have static, non-owned GSS lifetime. Copy them into
// our own stable cache; no Linux structure or Linux OID storage is exposed.
struct Mechanism {
    std::string bytes;
    mine_gss_oid descriptor{};
};
std::mutex mechanismMutex;
std::map<std::string, std::unique_ptr<Mechanism>> mechanisms;
void *mechanism(gss_OID oid) {
    if (!oid)
        return nullptr;
    std::string key(static_cast<const char *>(oid->elements), oid->length);
    std::lock_guard lock(mechanismMutex);
    auto found = mechanisms.find(key);
    if (found != mechanisms.end())
        return &found->second->descriptor;
    auto value = std::make_unique<Mechanism>();
    value->bytes = key;
    value->descriptor.length = oid->length;
    value->descriptor.elements = value->bytes.data();
    void *result = &value->descriptor;
    mechanisms.emplace(std::move(key), std::move(value));
    return result;
}
uint32_t import_name(uint32_t *minor, const void *input, const void *type, void *output) {
    return guarded(minor, [&]() -> uint32_t {
        if (!input || !output)
            return localError(minor, !output ? GSS_S_CALL_INACCESSIBLE_WRITE : GSS_S_CALL_INACCESSIBLE_READ,
                              EINVAL);
        InputBuffer buffer(input);
        Oid oid(type);
        gss_name_t name = GSS_C_NO_NAME;
        OM_uint32 detail = 0;
        auto major = ::gss_import_name(&detail, buffer.pointer(), oid.pointer(), &name);
        store(minor, detail);
        store(output, reinterpret_cast<void *>(name));
        return major;
    });
}
uint32_t release_name(uint32_t *minor, void *name) {
    return guarded(minor, [&]() -> uint32_t {
        if (!name)
            return localError(minor, GSS_S_CALL_INACCESSIBLE_WRITE, EINVAL);
        auto value = reinterpret_cast<gss_name_t>(load<void *>(name));
        OM_uint32 detail = 0;
        auto major = ::gss_release_name(&detail, &value);
        store(minor, detail);
        store(name, reinterpret_cast<void *>(value));
        return major;
    });
}
uint32_t acquire_cred(uint32_t *minor, void *name, uint32_t requested, const void *mechs, int usage,
                      void *output, void *actual, uint32_t *lifetime) {
    return guarded(minor, [&]() -> uint32_t {
        if (!output)
            return localError(minor, GSS_S_CALL_INACCESSIBLE_WRITE, EINVAL);
        store(output, static_cast<void *>(nullptr));
        if (lifetime)
            store(lifetime, uint32_t{0});
        // No actual caller requests the owned OID-set output. It requires the
        // unimplemented release_oid_set API, so reject rather than leak or lie.
        if (actual) {
            store(actual, static_cast<void *>(nullptr));
            return localError(minor, GSS_S_UNAVAILABLE, ENOTSUP);
        }
        Oids selected(mechs);
        gss_cred_id_t credential = GSS_C_NO_CREDENTIAL;
        OM_uint32 detail = 0, remaining = 0;
        auto major = ::gss_acquire_cred(&detail, reinterpret_cast<gss_name_t>(name), requested,
                                        selected.pointer(), usage, &credential, nullptr, &remaining);
        store(minor, detail);
        store(output, reinterpret_cast<void *>(credential));
        store(lifetime, remaining);
        return major;
    });
}
uint32_t release_cred(uint32_t *minor, void *credential) {
    return guarded(minor, [&]() -> uint32_t {
        if (!credential)
            return localError(minor, GSS_S_CALL_INACCESSIBLE_WRITE, EINVAL);
        auto value = reinterpret_cast<gss_cred_id_t>(load<void *>(credential));
        OM_uint32 detail = 0;
        auto major = ::gss_release_cred(&detail, &value);
        store(minor, detail);
        store(credential, reinterpret_cast<void *>(value));
        return major;
    });
}
uint32_t init_sec_context(uint32_t *minor, void *credential, void *context, void *target, const void *type,
                          uint32_t flags, uint32_t requested, const void *bindings, const void *input,
                          void *actual, void *output, uint32_t *returned, uint32_t *lifetime) {
    return guarded(minor, [&]() -> uint32_t {
        if (!context || !output)
            return localError(minor, GSS_S_CALL_INACCESSIBLE_WRITE, EINVAL);
        store(output, mine_gss_buffer{});
        auto value = reinterpret_cast<gss_ctx_id_t>(load<void *>(context));
        Oid oid(type);
        Bindings binding(bindings);
        InputBuffer token(input);
        OutputBuffer out;
        gss_OID mechanismType = GSS_C_NO_OID;
        OM_uint32 detail = 0, resultFlags = 0, remaining = 0;
        auto major = ::gss_init_sec_context(&detail, reinterpret_cast<gss_cred_id_t>(credential), &value,
                                            reinterpret_cast<gss_name_t>(target), oid.pointer(), flags,
                                            requested, binding.pointer(), token.pointer(), &mechanismType,
                                            &out.value, &resultFlags, &remaining);
        store(context, reinterpret_cast<void *>(value));
        store(minor, detail);
        store(returned, resultFlags);
        store(lifetime, remaining);
        if (actual)
            store(actual, mechanism(mechanismType));
        if (!out.copy(output))
            return localError(minor, GSS_S_FAILURE, ENOMEM);
        return major;
    });
}
uint32_t delete_sec_context(uint32_t *minor, void *context, void *output) {
    return guarded(minor, [&]() -> uint32_t {
        if (!context)
            return localError(minor, GSS_S_CALL_INACCESSIBLE_WRITE, EINVAL);
        if (output)
            store(output, mine_gss_buffer{});
        auto value = reinterpret_cast<gss_ctx_id_t>(load<void *>(context));
        OM_uint32 detail = 0;
        OutputBuffer out;
        auto major = ::gss_delete_sec_context(&detail, &value, &out.value);
        store(minor, detail);
        store(context, reinterpret_cast<void *>(value));
        if (!out.copy(output))
            return localError(minor, GSS_S_FAILURE, ENOMEM);
        return major;
    });
}
uint32_t display_status(uint32_t *minor, uint32_t status, int kind, const void *type, uint32_t *iteration,
                        void *output) {
    return guarded(minor, [&]() -> uint32_t {
        if (!iteration || !output)
            return localError(minor, GSS_S_CALL_INACCESSIBLE_WRITE, EINVAL);
        store(output, mine_gss_buffer{});
        Oid oid(type);
        OM_uint32 detail = 0, step = load<uint32_t>(iteration);
        OutputBuffer out;
        auto major = ::gss_display_status(&detail, status, kind, oid.pointer(), &step, &out.value);
        store(minor, detail);
        store(iteration, step);
        if (!out.copy(output))
            return localError(minor, GSS_S_FAILURE, ENOMEM);
        return major;
    });
}
uint32_t release_buffer(uint32_t *minor, void *buffer) {
    return guarded(minor, [&]() -> uint32_t {
        if (!buffer)
            return localError(minor, GSS_S_CALL_INACCESSIBLE_WRITE, EINVAL);
        auto value = load<mine_gss_buffer>(buffer);
        guest_free(value.value);
        store(buffer, mine_gss_buffer{});
        store(minor, uint32_t{0});
        return GSS_S_COMPLETE;
    });
}
} // namespace
uintptr_t gss_symbol(const std::string &name) {
#define MINE_GSS_EXPORT(function)                                                                            \
    if (name == "_mine_host_gss_" #function)                                                                 \
        return reinterpret_cast<uintptr_t>(&function);
#include "../../sdk/include/mine/gss_exports.inc"
#undef MINE_GSS_EXPORT
    return 0;
}
} // namespace mine
