// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/passwd_abi.h"
#include "accounts.hpp"
#include "../launcher/supervisor.hpp"
#include <cerrno>
#include <cstddef>
#include <grp.h>
#include <new>
#include <pwd.h>
#include <string>
#include <vector>

namespace mine {
extern thread_local int guest_errno;
namespace {
static_assert(sizeof(mine_passwd) == 72 && offsetof(mine_passwd, directory) == 48);
int lookup(uint32_t uid, const char *name, mine_passwd *out, char *buffer, size_t size,
           int *found) {
    *found = 0;
    if (!out || !buffer)
        return EINVAL;
    if (size < 2)
        return ERANGE;
    // NSS owns no returned storage: every native string is placed in the
    // caller's buffer. Reserve one byte for Darwin's absent login class.
    passwd native{}, *result = nullptr;
    int status = name ? ::getpwnam_r(name, &native, buffer, size - 1, &result)
                      : ::getpwuid_r(uid, &native, buffer, size - 1, &result);
    if (status || !result)
        return status;
    buffer[size - 1] = 0;
    *out = {native.pw_name,    native.pw_passwd, native.pw_uid, native.pw_gid,   0,
            buffer + size - 1, native.pw_gecos,  native.pw_dir, native.pw_shell, 0};
    *found = 1;
    return 0;
}
int host_getpasswd_r(uint32_t uid, const char *name, mine_passwd *out, char *buffer, size_t size,
                     int *found) {
    int error = lookup(uid, name, out, buffer, size, found);
    return error ? darwin_errno(error) : 0;
}
mine_passwd *host_getpasswd(uint32_t uid, const char *name) {
    // Non-reentrant lookup borrows per-thread storage until the next ordinary
    // lookup. Reentrant calls and lookups in other threads cannot overwrite it.
    struct Storage {
        mine_passwd entry{};
        std::vector<char> bytes;
    };
    thread_local Storage storage;
    try {
        if (storage.bytes.empty())
            storage.bytes.resize(1024);
        for (;;) {
            int found = 0;
            int error = lookup(uid, name, &storage.entry, storage.bytes.data(),
                               storage.bytes.size(), &found);
            if (error != ERANGE) {
                if (error)
                    guest_errno = darwin_errno(error);
                return !error && found ? &storage.entry : nullptr;
            }
            if (storage.bytes.size() > storage.bytes.max_size() / 2)
                throw std::bad_alloc();
            storage.bytes.resize(storage.bytes.size() * 2);
        }
    } catch (const std::bad_alloc &) {
        guest_errno = 12;
        return nullptr;
    }
}
// Darwin and the Linux host use the same LP64 group layout. NSS allocates its
// result in the supplied character buffer.
static_assert(sizeof(group) == 32 && offsetof(group, gr_mem) == 24);
int host_getgroup_r(uint32_t gid, const char *name, group *out, char *buffer, size_t size, group **found) {
    if (!found) return darwin_errno(EINVAL);
    *found = nullptr;
    if (!out || !buffer) return darwin_errno(EINVAL);
    int error = name ? getgrnam_r(name, out, buffer, size, found)
                     : getgrgid_r(gid, out, buffer, size, found);
    return error ? darwin_errno(error) : 0;
}
group *host_getgroup(uint32_t gid, const char *name) {
    struct Storage { group entry{}; std::vector<char> bytes; };
    thread_local Storage storage;
    try {
        if (storage.bytes.empty()) storage.bytes.resize(1024);
        for (;;) {
            group *found = nullptr;
            int error = host_getgroup_r(gid, name, &storage.entry, storage.bytes.data(), storage.bytes.size(), &found);
            if (error != darwin_errno(ERANGE)) {
                if (error) guest_errno = error;
                return found;
            }
            if (storage.bytes.size() > storage.bytes.max_size() / 2) throw std::bad_alloc();
            storage.bytes.resize(storage.bytes.size() * 2);
        }
    } catch (const std::bad_alloc &) {
        guest_errno = darwin_errno(ENOMEM);
        return nullptr;
    }
}
} // namespace
int guest_getpasswd_r(uint32_t uid, const char *name, mine_passwd *out, char *buffer, size_t size,
                      int *found) {
    return host_getpasswd_r(uid, name, out, buffer, size, found);
}
int guest_getgroup_r(uint32_t gid, const char *name, group *out, char *buffer, size_t size,
                     group **found) {
    return host_getgroup_r(gid, name, out, buffer, size, found);
}
uintptr_t account_symbol(const std::string &name) {
    if (name == "_mine_host_getpasswd_r")
        return reinterpret_cast<uintptr_t>(&host_getpasswd_r);
    if (name == "_mine_host_getpasswd")
        return reinterpret_cast<uintptr_t>(&host_getpasswd);
    if (name == "_mine_host_getgroup_r")
        return reinterpret_cast<uintptr_t>(&host_getgroup_r);
    if (name == "_mine_host_getgroup")
        return reinterpret_cast<uintptr_t>(&host_getgroup);
    return 0;
}
} // namespace mine
