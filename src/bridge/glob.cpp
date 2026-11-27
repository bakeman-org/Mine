// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/glob_abi.h"
#include "../launcher/supervisor.hpp"
#include "allocation.hpp"
#include <cstring>
#include <glob.h>
#include <unistd.h>

namespace mine {
namespace {
using ErrorCallback = int (*)(const char *, int);
thread_local ErrorCallback currentCallback = nullptr;
int globError(const char *path, int error) {
    return currentCallback(path, darwin_errno(error));
}
void releasePaths(mine_glob *paths) {
    if (!paths || !paths->gl_pathv)
        return;
    for (size_t i = 0; i < paths->gl_pathc; ++i)
        guest_free(paths->gl_pathv[paths->gl_offs + i]);
    guest_free(paths->gl_pathv);
    paths->gl_pathv = nullptr;
    paths->gl_pathc = 0;
}
int expand(const char *pattern, int flags, ErrorCallback callback, mine_glob *paths) {
    if (!paths || !pattern)
        return -2;
    if (!(flags & 1)) {
        paths->gl_pathv = nullptr;
        paths->gl_pathc = 0;
        if (!(flags & 2))
            paths->gl_offs = 0;
    }
    paths->gl_flags = flags;
    paths->gl_errfunc = callback;
    paths->gl_matchc = 0;
    if (flags & ~(1 | 2 | 4 | 8 | 0x10 | 0x20 | 0x80 | 0x200 | 0x400 | 0x800 | 0x2000))
        return -4;
    int options = (flags & 4 ? GLOB_ERR : 0) | (flags & 8 ? GLOB_MARK : 0) |
                  (flags & 0x10 ? GLOB_NOCHECK : 0) | (flags & 0x20 ? GLOB_NOSORT : 0) |
                  (flags & 0x80 ? GLOB_BRACE : 0) | (flags & 0x200 ? GLOB_NOMAGIC : 0) |
                  (flags & 0x800 ? GLOB_TILDE : 0) | (flags & 0x2000 ? GLOB_NOESCAPE : 0);
    glob_t native{};
    auto previous = currentCallback;
    currentCallback = callback;
    int rc = ::glob(pattern, options, callback ? globError : nullptr, &native);
    currentCallback = previous;
    if (rc) {
        ::globfree(&native);
        return rc == GLOB_NOSPACE ? -1 : rc == GLOB_NOMATCH ? -3 : -2;
    }
    size_t slots = 0;
    if (__builtin_add_overflow(paths->gl_offs, paths->gl_pathc, &slots) ||
        __builtin_add_overflow(slots, native.gl_pathc, &slots) ||
        slots >= SIZE_MAX / sizeof(char *)) {
        ::globfree(&native);
        return -1;
    }
    auto result = static_cast<char **>(guest_calloc(slots + 1, sizeof(char *)));
    if (!result) {
        ::globfree(&native);
        return -1;
    }
    size_t saved = paths->gl_offs + paths->gl_pathc;
    if (paths->gl_pathv)
        std::memcpy(result, paths->gl_pathv, saved * sizeof(char *));
    for (size_t i = 0; i < native.gl_pathc; ++i) {
        size_t n = std::strlen(native.gl_pathv[i]) + 1;
        result[saved + i] = static_cast<char *>(guest_malloc(n));
        if (!result[saved + i]) {
            for (size_t j = 0; j < i; ++j)
                guest_free(result[saved + j]);
            guest_free(result);
            ::globfree(&native);
            return -1;
        }
        std::memcpy(result[saved + i], native.gl_pathv[i], n);
        if (::access(native.gl_pathv[i], F_OK) == 0)
            ++paths->gl_matchc;
    }
    guest_free(paths->gl_pathv);
    paths->gl_pathv = result;
    paths->gl_pathc += native.gl_pathc;
    if (native.gl_flags & GLOB_MAGCHAR)
        paths->gl_flags |= 0x100;
    ::globfree(&native);
    return 0;
}
} // namespace
uintptr_t glob_symbol(const std::string &name) {
    if (name == "_mine_host_glob")
        return reinterpret_cast<uintptr_t>(&expand);
    if (name == "_mine_host_globfree")
        return reinterpret_cast<uintptr_t>(&releasePaths);
    return 0;
}
} // namespace mine
