/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xlocale.h>
static int boundaries(locale_t locale) {
    const wchar_t values[] = {0,      1,      0x7f,   0x80,    0x7ff,   0x800,
                              0xd7ff, 0xe000, 0xffff, 0x10000, 0x1f600, 0x10ffff};
    for (size_t i = 0; i < sizeof(values) / sizeof(*values); ++i) {
        char bytes[8] = {0};
        mbstate_t encoding = {0};
        size_t size = wcrtomb_l(bytes, values[i], &encoding, locale);
        if (size < 1 || size > 4 || !mbsinit_l(&encoding, locale))
            return 1;
        for (size_t split = 0; split < size; ++split) {
            mbstate_t state = {0};
            wchar_t result = -1;
            if (mbrtowc_l(&result, bytes, split, &state, locale) != (size_t)-2 || result != -1)
                return 2;
            if (!!mbsinit_l(&state, locale) != (split == 0))
                return 3;
            mbstate_t saved = state;
            size_t consumed = mbrtowc_l(&result, bytes + split, size - split, &state, locale);
            if (consumed != (values[i] ? size - split : 0) || result != values[i] ||
                !mbsinit_l(&state, locale))
                return 4;
            result = -1;
            if (mbrtowc_l(&result, bytes + split, size - split, &saved, locale) != consumed ||
                result != values[i])
                return 5;
        }
    }
    return 0;
}
int main(void) {
    locale_t utf8 = newlocale(LC_ALL_MASK, "C.UTF-8", NULL);
    if (!utf8 || uselocale(utf8) != LC_GLOBAL_LOCALE || boundaries(utf8))
        return 1;
    const char *invalid[] = {"\x80",
                             "\xc0\x80",
                             "\xc1\xbf",
                             "\xe0\x80\x80",
                             "\xed\xa0\x80",
                             "\xf0\x80\x80\x80",
                             "\xf4\x90\x80\x80",
                             "\xf5\x80\x80\x80",
                             "\xff",
                             "\xe2x"};
    for (size_t i = 0; i < sizeof(invalid) / sizeof(*invalid); ++i) {
        mbstate_t state = {0};
        wchar_t out = 123;
        errno = 0;
        if (mbrtowc(&out, invalid[i], strlen(invalid[i]), &state) != (size_t)-1 ||
            errno != EILSEQ || out != 123)
            return 2;
    }
    mbstate_t state = {0};
    wchar_t out;
    char encoded[32];
    if (wcrtomb(encoded, 0xd800, &state) != (size_t)-1 || errno != EILSEQ ||
        wcrtomb(encoded, 0x110000, &state) != (size_t)-1 || errno != EILSEQ ||
        wcrtomb(encoded, -1, &state) != (size_t)-1 || errno != EILSEQ)
        return 3;
    if (mbrtowc(&out, "\xe2", 1, &state) != (size_t)-2 || mbsinit(&state) ||
        wcrtomb(NULL, 0, &state) != (size_t)-1 || errno != EINVAL ||
        mbrtowc(&out, "\x82\xac", 2, &state) != 2 || out != 0x20ac || !mbsinit(&state))
        return 4;
    const char input[] = "A\xe4\xb8\xad\xf0\x9f\x98\x80";
    const wchar_t expected[] = {L'A', 0x4e2d, 0x1f600, 0};
    const char *cursor = input;
    wchar_t wide[8] = {-1, -1, -1, -1};
    if (mbsnrtowcs(wide, &cursor, 2, 8, &state) != 1 || cursor != input + 2 || wide[0] != L'A' ||
        wide[1] != -1 || mbsinit(&state))
        return 5;
    if (mbsrtowcs(wide + 1, &cursor, 7, &state) != 2 || cursor || wcscmp(wide, expected) ||
        !mbsinit(&state))
        return 6;
    cursor = input;
    if (mbsrtowcs(NULL, &cursor, 0, &state) != 3 || cursor != input || !mbsinit(&state))
        return 7;
    if (mbsnrtowcs(NULL, &cursor, 2, 0, &state) != 1 || cursor != input || mbsinit(&state))
        return 8;
    // Count-only conversion leaves the source pointer untouched but advances state.
    if (mbrtowc(&out, input + 2, 2, &state) != 2 || out != 0x4e2d)
        return 9;
    const wchar_t *wcursor = expected;
    memset(encoded, 0x55, sizeof(encoded));
    if (wcsrtombs(encoded, &wcursor, 3, &state) != 1 || wcursor != expected + 1 ||
        encoded[0] != 'A' || encoded[1] != 0x55 || !mbsinit(&state))
        return 10;
    if (wcsrtombs(encoded + 1, &wcursor, sizeof(encoded) - 1, &state) != 7 || wcursor ||
        strcmp(encoded, input))
        return 11;
    wcursor = expected;
    if (wcsrtombs(NULL, &wcursor, 0, &state) != 8 || wcursor != expected)
        return 12;
    const char bad[] = "A\xff";
    cursor = bad;
    if (mbsrtowcs(wide, &cursor, 8, &state) != (size_t)-1 || cursor != bad + 1 || errno != EILSEQ)
        return 13;
    if (mbstowcs(wide, input, 8) != 3 || wcscmp(wide, expected) ||
        wcstombs(encoded, expected, 32) != 8 || strcmp(encoded, input) || btowc('A') != L'A' ||
        btowc(0xff) != WEOF || wctob(0xe9) != EOF)
        return 14;
    // NULL state belongs to the selected locale; switching handles keeps streams apart.
    locale_t second = duplocale(utf8);
    if (!second || mbrtowc_l(&out, "\xe2", 1, NULL, utf8) != (size_t)-2 ||
        mbrtowc_l(&out, "A", 1, NULL, second) != 1 || out != 'A' ||
        mbrtowc_l(&out, "\x82\xac", 2, NULL, utf8) != 2 || out != 0x20ac)
        return 15;
    if (mblen(NULL, 0) || mblen(input + 1, 3) != 3 || mbtowc(&out, input + 1, 3) != 3 ||
        out != 0x4e2d || wctomb(encoded, out) != 3 || wctomb(NULL, 0))
        return 16;
    if (uselocale(LC_GLOBAL_LOCALE) != utf8 || MB_CUR_MAX != 1 ||
        mbrtowc(&out, "\xff", 1, &state) != 1 || out != 0xff ||
        wcrtomb(encoded, 0xff, &state) != 1 || (unsigned char)encoded[0] != 0xff ||
        btowc(0xff) != 0xff || wctob(0xff) != 0xff || wcrtomb(encoded, 0x100, &state) != (size_t)-1)
        return 17;
    cursor = input + 1;
    if (mbsnrtowcs_l(wide, &cursor, 1, 8, NULL, utf8) != 0)
        return 18;
    const char *separate = "A";
    if (mbsrtowcs_l(wide, &separate, 8, NULL, utf8) != 1 || wide[0] != 'A' || separate ||
        mbsnrtowcs_l(wide, &cursor, 2, 8, NULL, utf8) != 1 || wide[0] != 0x4e2d)
        return 19;
    if (freelocale(second) || freelocale(utf8))
        return 20;
    puts("multibyte:utf8-boundaries split-state invalid-sequences byte-locale buffer-limits");
    return 0;
}
