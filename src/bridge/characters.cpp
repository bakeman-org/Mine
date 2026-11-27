// SPDX-License-Identifier: MIT
#include "../launcher/supervisor.hpp"
#include "locale.hpp"
#include <cctype>
#include <cerrno>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <cwctype>
#include <dlfcn.h>
#include <limits>
#include <mutex>
#include <string_view>
#include <strings.h>
#include <unistd.h>

namespace mine {
extern thread_local int guest_errno;
namespace {
unsigned host_classify(int character, int wide, void *locale) {
    if (character < 0 || (!wide && character > UCHAR_MAX))
        return 0;
    LocaleScope selected(locale);
    if (!selected)
        return 0;
    unsigned mask = 0;
#define CLASSIFY(name, bit)                                                                        \
    if (wide ? ::isw##name(static_cast<wint_t>(character)) : ::is##name(character))                \
    mask |= bit
    CLASSIFY(alpha, 0x100);
    CLASSIFY(cntrl, 0x200);
    CLASSIFY(digit, 0x400);
    CLASSIFY(graph, 0x800);
    CLASSIFY(lower, 0x1000);
    CLASSIFY(punct, 0x2000);
    CLASSIFY(space, 0x4000);
    CLASSIFY(upper, 0x8000);
    CLASSIFY(xdigit, 0x10000);
    CLASSIFY(blank, 0x20000);
    CLASSIFY(print, 0x40000);
#undef CLASSIFY
    return mask;
}
int host_wcwidth(wchar_t c, void *locale) {
    LocaleScope selected(locale);
    return selected ? ::wcwidth(c) : -1;
}
int host_case(int character, int wide, int upper, void *locale) {
    if (character < 0 || (!wide && character > UCHAR_MAX))
        return character;
    LocaleScope selected(locale);
    if (!selected)
        return character;
    if (wide)
        return upper ? ::towupper(character) : ::towlower(character);
    return upper ? ::toupper(character) : ::tolower(character);
}
template <class Function, class... Args>
auto localized(void *locale, Function function, Args... args) -> decltype(function(args...)) {
    LocaleScope selected(locale);
    if (!selected)
        return {};
    int previous_error = errno;
    errno = 0;
    auto result = function(args...);
    int error = errno;
    errno = previous_error;
    if (error)
        guest_errno = darwin_errno(error);
    return result;
}
#define REAL(name, type, text_type)                                                                \
    type host_##name(const text_type *text, text_type **end, void *locale) {                       \
        return localized(locale, ::name, text, end);                                               \
    }
#define INTEGER(name, type, text_type)                                                             \
    type host_##name(const text_type *text, text_type **end, int base, void *locale) {             \
        return localized(locale, ::name, text, end, base);                                         \
    }
REAL(strtof, float, char)
REAL(strtod, double, char)
REAL(strtold, long double, char)
REAL(wcstof, float, wchar_t)
REAL(wcstod, double, wchar_t)
REAL(wcstold, long double, wchar_t)
INTEGER(strtol, long, char)
INTEGER(strtoul, unsigned long, char)
INTEGER(strtoll, long long, char)
INTEGER(strtoull, unsigned long long, char)
INTEGER(wcstol, long, wchar_t)
INTEGER(wcstoul, unsigned long, wchar_t)
INTEGER(wcstoll, long long, wchar_t)
INTEGER(wcstoull, unsigned long long, wchar_t)
#undef REAL
#undef INTEGER
int host_strcoll(const char *a, const char *b, void *locale) {
    return localized(locale, ::strcoll, a, b);
}
int host_strncasecmp(const char *a, const char *b, size_t count, void *locale) {
    return localized(locale, ::strncasecmp, a, b, count);
}
int host_wcscoll(const wchar_t *a, const wchar_t *b, void *locale) {
    return localized(locale, ::wcscoll, a, b);
}
size_t host_strxfrm(char *a, const char *b, size_t count, void *locale) {
    return localized(locale, ::strxfrm, a, b, count);
}
size_t host_wcsxfrm(wchar_t *a, const wchar_t *b, size_t count, void *locale) {
    return localized(locale, ::wcsxfrm, a, b, count);
}

struct LanguageClassifier {
    using Initialize = void *(*)(const char *, const char *);
    using Classify = char *(*)(void *, const char *, size_t);
    void *model = nullptr;
    Classify classify = nullptr;
    std::mutex lock;

    LanguageClassifier() {
        void *library = dlopen("libexttextcat-2.0.so.1", RTLD_NOW | RTLD_LOCAL);
        if (!library) return;
        auto initialize = reinterpret_cast<Initialize>(dlsym(library, "special_textcat_Init"));
        classify = reinterpret_cast<Classify>(dlsym(library, "textcat_Classify"));
        if (initialize && classify) {
            for (const char *directory : {"/usr/share/libexttextcat/", "/usr/local/share/libexttextcat/"}) {
                std::string config = std::string(directory) + "fpdb.conf";
                if (::access(config.c_str(), R_OK) == 0 && (model = initialize(config.c_str(), directory)))
                    return;
            }
        }
        dlclose(library);
    }
};

int host_text_language(const char *text, size_t length, char *tag, size_t capacity) {
    if (!text || !length || !tag || !capacity) return 0;
    static LanguageClassifier classifier;
    if (!classifier.model) return 0;
    if (length > 512) {
        length = 512;
        while ((static_cast<unsigned char>(text[length]) & 0xc0) == 0x80) --length;
    }
    const std::lock_guard guard(classifier.lock);
    const char *classified = classifier.classify(classifier.model, text, length);
    if (!classified || classified[0] != '[') return 0;
    const char *end = std::strchr(classified + 1, ']');
    if (!end || (length < 12 && end[1] == '[')) return 0;
    std::string_view label(classified + 1, static_cast<size_t>(end - classified - 1));
    if (label == "zh-CN-utf8") label = "zh-Hans";
    else if (label == "zh-TW-utf8") label = "zh-Hant";
    else if (auto hyphen = label.find('-'); hyphen != label.npos) label = label.substr(0, hyphen);
    if (label.size() < 2 || label.size() >= capacity) return 0;
    std::memcpy(tag, label.data(), label.size());
    tag[label.size()] = '\0';
    return 1;
}
} // namespace
double guest_strtod_l(const char *text,char **end,void *locale){
    struct Restore {int saved=errno;~Restore(){errno=saved;}} saved;
    return host_strtod(text,end,locale);
}
uintptr_t character_symbol(const std::string &name) {
#define CHARACTER(symbol)                                                                          \
    if (name == "_mine_host_" #symbol)                                                             \
    return reinterpret_cast<uintptr_t>(&host_##symbol)
    CHARACTER(classify);
    CHARACTER(case);
    CHARACTER(wcwidth);
    CHARACTER(strtof);
    CHARACTER(strtod);
    CHARACTER(strtold);
    CHARACTER(strtol);
    CHARACTER(strtoul);
    CHARACTER(strtoll);
    CHARACTER(strtoull);
    CHARACTER(wcstof);
    CHARACTER(wcstod);
    CHARACTER(wcstold);
    CHARACTER(wcstol);
    CHARACTER(wcstoul);
    CHARACTER(wcstoll);
    CHARACTER(wcstoull);
    CHARACTER(strcoll);
    CHARACTER(strncasecmp);
    CHARACTER(strxfrm);
    CHARACTER(wcscoll);
    CHARACTER(wcsxfrm);
    CHARACTER(text_language);
#undef CHARACTER
    return 0;
}
} // namespace mine
