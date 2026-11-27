// SPDX-License-Identifier: MIT
// Darwin exposes a 128-byte mbstate_t. Never pass that object to the host libc.
// C uses byte identity; UTF-8 accepts Unicode scalar values and at most 4 bytes.
#include "../../sdk/include/mine/locale_abi.h"
#include "../launcher/supervisor.hpp"
#include "locale.hpp"
#include <cerrno>
#include <climits>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <cwchar>

namespace mine {
extern thread_local int guest_errno;
namespace {
struct alignas(8) DarwinState {
    unsigned char bytes[128];
};
struct Conversion {
    uint32_t kind = 0, value = 0, remaining = 0, lower = 0x80, upper = 0xbf;
    mbstate_t native{};
};
static_assert(sizeof(Conversion) <= sizeof(DarwinState));
static_assert(sizeof(wchar_t) == 4 && sizeof(wint_t) == 4);
constexpr size_t invalid = static_cast<size_t>(-1), incomplete = static_cast<size_t>(-2);
Conversion load(const DarwinState *state) {
    Conversion value;
    std::memcpy(static_cast<void *>(&value), state, sizeof(value));
    return value;
}
void save(DarwinState *state, const Conversion &value) {
    std::memset(state, 0, sizeof(*state));
    if (value.kind)
        std::memcpy(state, &value, sizeof(value));
}
size_t fail(int error = 92) {
    guest_errno = error;
    return invalid;
}
DarwinState *select_state(void *state, const LocaleScope &locale, unsigned slot) {
    return static_cast<DarwinState *>(state ? state : locale.conversion_state(slot));
}
size_t decode(wchar_t *out, const char *text, size_t count, DarwinState *state,
              LocaleEncoding encoding) {
    if (!text) {
        text = "";
        count = 1;
        out = nullptr;
    }
    if (!count)
        return incomplete;
    if (encoding == LocaleEncoding::bytes) {
        auto value = static_cast<unsigned char>(*text);
        if (out)
            *out = value;
        return value ? 1 : 0;
    }
    auto value = load(state);
    if (encoding == LocaleEncoding::native) {
        if (value.kind && value.kind != 2)
            return fail(22);
        int saved_error = errno;
        auto result = ::mbrtowc(out, text, count, &value.native);
        int error = errno;
        errno = saved_error;
        value.kind = ::mbsinit(&value.native) ? 0 : 2;
        save(state, value);
        return result == invalid ? fail(darwin_errno(error)) : result;
    }
    if (value.kind > 1 || value.remaining > 3)
        return fail(22);
    size_t consumed = 0;
    if (!value.kind) {
        unsigned byte = static_cast<unsigned char>(text[consumed++]);
        if (byte < 0x80) {
            if (out)
                *out = byte;
            return byte ? 1 : 0;
        }
        value.kind = 1;
        value.lower = 0x80;
        value.upper = 0xbf;
        if (byte >= 0xc2 && byte <= 0xdf) {
            value.value = byte & 0x1f;
            value.remaining = 1;
        } else if (byte >= 0xe0 && byte <= 0xef) {
            value.value = byte & 0x0f;
            value.remaining = 2;
            if (byte == 0xe0)
                value.lower = 0xa0;
            if (byte == 0xed)
                value.upper = 0x9f;
        } else if (byte >= 0xf0 && byte <= 0xf4) {
            value.value = byte & 0x07;
            value.remaining = 3;
            if (byte == 0xf0)
                value.lower = 0x90;
            if (byte == 0xf4)
                value.upper = 0x8f;
        } else {
            return fail();
        }
    }
    while (value.remaining && consumed < count) {
        unsigned byte = static_cast<unsigned char>(text[consumed++]);
        if (byte < value.lower || byte > value.upper)
            return fail();
        value.value = (value.value << 6) | (byte & 0x3f);
        --value.remaining;
        value.lower = 0x80;
        value.upper = 0xbf;
    }
    if (value.remaining) {
        save(state, value);
        return incomplete;
    }
    if (out)
        *out = static_cast<wchar_t>(value.value);
    save(state, Conversion{});
    return consumed;
}
size_t encode(char *out, wchar_t character, DarwinState *state, LocaleEncoding encoding) {
    char temporary[MB_LEN_MAX];
    if (!out) {
        out = temporary;
        character = 0;
    }
    if (encoding == LocaleEncoding::bytes) {
        if (static_cast<uint32_t>(character) > UCHAR_MAX)
            return fail();
        *out = static_cast<char>(character);
        return 1;
    }
    auto state_value = load(state);
    if (encoding == LocaleEncoding::native) {
        if (state_value.kind && state_value.kind != 2)
            return fail(22);
        int saved_error = errno;
        auto result = ::wcrtomb(out, character, &state_value.native);
        int error = errno;
        errno = saved_error;
        state_value.kind = ::mbsinit(&state_value.native) ? 0 : 2;
        save(state, state_value);
        return result == invalid ? fail(darwin_errno(error)) : result;
    }
    if (state_value.kind)
        return fail(22);
    auto value = static_cast<uint32_t>(character);
    if (value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff))
        return fail();
    unsigned size = value < 0x80 ? 1 : value < 0x800 ? 2 : value < 0x10000 ? 3 : 4;
    for (unsigned i = size - 1; i; --i) {
        out[i] = static_cast<char>(0x80 | (value & 0x3f));
        value >>= 6;
    }
    constexpr unsigned prefix[] = {0, 0, 0xc0, 0xe0, 0xf0};
    out[0] = static_cast<char>(prefix[size] | value);
    return size;
}
size_t host_mbrtowc(wchar_t *out, const char *text, size_t count, void *state, void *token,
                    unsigned slot) {
    LocaleScope locale(token);
    if (!locale)
        return invalid;
    return decode(out, text, count, select_state(state, locale, slot), locale.encoding());
}
size_t host_wcrtomb(char *out, wchar_t character, void *state, void *token, unsigned slot) {
    LocaleScope locale(token);
    if (!locale)
        return invalid;
    return encode(out, character, select_state(state, locale, slot), locale.encoding());
}
int host_mbsinit(const void *state, void *token) {
    if (!state)
        return 1;
    LocaleScope locale(token);
    if (!locale)
        return 0;
    if (locale.encoding() == LocaleEncoding::bytes)
        return 1;
    auto value = load(static_cast<const DarwinState *>(state));
    return !value.kind || (value.kind == 2 && ::mbsinit(&value.native));
}
size_t host_mbsnrtowcs(wchar_t *out, const char **source, size_t bytes, size_t count, void *state,
                       void *token, unsigned slot) {
    LocaleScope locale(token);
    if (!locale)
        return invalid;
    auto *selected = select_state(state, locale, slot);
    auto encoding = locale.encoding();
    const char *position = *source;
    size_t converted = 0;
    while (bytes && (!out || converted < count)) {
        wchar_t value;
        size_t used = decode(&value, position, bytes, selected, encoding);
        if (used == invalid) {
            if (out)
                *source = position;
            return invalid;
        }
        if (used == incomplete) {
            position += bytes;
            break;
        }
        if (out)
            out[converted] = value;
        if (!used) {
            if (out)
                *source = nullptr;
            return converted;
        }
        ++converted;
        position += used;
        bytes -= used;
    }
    if (out)
        *source = position;
    return converted;
}
size_t host_wcsnrtombs(char *out, const wchar_t **source, size_t characters, size_t count,
                       void *state, void *token, unsigned slot) {
    LocaleScope locale(token);
    if (!locale)
        return invalid;
    auto *selected = select_state(state, locale, slot);
    auto encoding = locale.encoding();
    const wchar_t *position = *source;
    size_t converted = 0;
    while (characters && (!out || converted < count)) {
        DarwinState before = *selected;
        char buffer[MB_LEN_MAX];
        size_t bytes = encode(buffer, *position, selected, encoding);
        if (bytes == invalid) {
            if (out)
                *source = position;
            return invalid;
        }
        if (out && bytes > count - converted) {
            *selected = before;
            break;
        }
        if (out)
            std::memcpy(out + converted, buffer, bytes);
        converted += bytes;
        if (!*position) {
            if (out)
                *source = nullptr;
            return converted - 1;
        }
        ++position;
        --characters;
    }
    if (out)
        *source = position;
    return converted;
}
int host_mbreset(void *token, unsigned slot) {
    LocaleScope locale(token);
    if (!locale)
        return -1;
    std::memset(locale.conversion_state(slot), 0, sizeof(DarwinState));
    return locale.encoding() == LocaleEncoding::native ? ::mblen(nullptr, 0) : 0;
}
} // namespace
uintptr_t multibyte_symbol(const std::string &name) {
#define CONVERSION(symbol)                                                                         \
    if (name == "_mine_host_" #symbol)                                                             \
    return reinterpret_cast<uintptr_t>(&host_##symbol)
    CONVERSION(mbrtowc);
    CONVERSION(wcrtomb);
    CONVERSION(mbsinit);
    CONVERSION(mbsnrtowcs);
    CONVERSION(wcsnrtombs);
    CONVERSION(mbreset);
#undef CONVERSION
    return 0;
}
} // namespace mine
