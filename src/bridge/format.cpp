// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/varargs_abi.h"
#include "../launcher/supervisor.hpp"
#include "allocation.hpp"
#include "locale.hpp"
#include <cerrno>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <string>

namespace mine {
extern thread_local int guest_errno;
namespace {
static_assert(sizeof(va_list) == 24 && sizeof(mine_va_list) == 24);
static_assert(offsetof(mine_va_list, overflow_arg_area) == 8);
static_assert(offsetof(mine_va_list, reg_save_area) == 16);
int host_vsnprintf(char *out, size_t size, const char *format, unsigned gp, unsigned fp,
                   void *overflow, void *registers, void *token) {
    LocaleScope locale(token);
    if (!locale)
        return -guest_errno;
    mine_va_list fields{gp, fp, overflow, registers};
    va_list native;
    std::memcpy(native, &fields, sizeof(native));
    int result = std::vsnprintf(out, size, format, native);
    va_end(native);
    return result < 0 ? -darwin_errno(errno) : result;
}
int host_vsprintf(char *out, const char *format, unsigned gp, unsigned fp, void *overflow,
                  void *registers, void *token) {
    LocaleScope locale(token);
    if (!locale)
        return -guest_errno;
    mine_va_list fields{gp, fp, overflow, registers};
    va_list native;
    std::memcpy(native, &fields, sizeof(native));
    int result = ::vsprintf(out, format, native);
    va_end(native);
    return result < 0 ? -darwin_errno(errno) : result;
}
int host_vformat(char **out, const char *format, unsigned gp, unsigned fp, void *overflow,
                 void *registers, void *token) {
    LocaleScope locale(token);
    if (!locale)
        return -guest_errno;
    mine_va_list fields{gp, fp, overflow, registers};
    va_list native;
    std::memcpy(native, &fields, sizeof(native));
    int result = ::vasprintf(out, format, native);
    va_end(native);
    if (result >= 0) {
        *out = static_cast<char *>(adopt_guest_allocation(*out));
        if (!*out)
            return -12;
    }
    return result < 0 ? -darwin_errno(errno) : result;
}
int host_vsscanf(const char *text, const char *format, unsigned gp, unsigned fp, void *overflow,
                 void *registers, void *token) {
    LocaleScope locale(token);
    if (!locale)
        return -1;
    mine_va_list fields{gp, fp, overflow, registers};
    va_list native;
    std::memcpy(native, &fields, sizeof(native));
    int previous = errno;
    errno = 0;
    int result = ::vsscanf(text, format, native);
    if (errno)
        guest_errno = darwin_errno(errno);
    errno = previous;
    va_end(native);
    return result;
}
int host_vswprintf(wchar_t *out, size_t size, const wchar_t *format, unsigned gp, unsigned fp,
                   void *overflow, void *registers, void *token) {
    LocaleScope locale(token);
    if (!locale)
        return -1;
    mine_va_list fields{gp, fp, overflow, registers};
    va_list native;
    std::memcpy(native, &fields, sizeof(native));
    int previous = errno;
    errno = 0;
    int result = ::vswprintf(out, size, format, native);
    if (errno)
        guest_errno = darwin_errno(errno);
    errno = previous;
    va_end(native);
    return result;
}
} // namespace
uintptr_t format_symbol(const std::string &name) {
    if (name == "_mine_host_vsnprintf")
        return reinterpret_cast<uintptr_t>(&host_vsnprintf);
    if (name == "_mine_host_vformat")
        return reinterpret_cast<uintptr_t>(&host_vformat);
    if (name == "_mine_host_vsprintf")
        return reinterpret_cast<uintptr_t>(&host_vsprintf);
    if (name == "_mine_host_vsscanf")
        return reinterpret_cast<uintptr_t>(&host_vsscanf);
    if (name == "_mine_host_vswprintf")
        return reinterpret_cast<uintptr_t>(&host_vswprintf);
    return 0;
}
} // namespace mine
