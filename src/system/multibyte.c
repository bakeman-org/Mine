/* SPDX-License-Identifier: MIT */
#include <limits.h>
#include <mine/locale_abi.h>
#include <stdlib.h>
#include <xlocale.h>
extern locale_t mine_host_current_locale(void);
extern size_t mine_host_mbrtowc(wchar_t *, const char *, size_t, mbstate_t *, locale_t, unsigned);
extern size_t mine_host_wcrtomb(char *, wchar_t, mbstate_t *, locale_t, unsigned);
extern int mine_host_mbsinit(const mbstate_t *, locale_t);
extern size_t mine_host_mbsnrtowcs(wchar_t *, const char **, size_t, size_t, mbstate_t *, locale_t,
                                   unsigned);
extern size_t mine_host_wcsnrtombs(char *, const wchar_t **, size_t, size_t, mbstate_t *, locale_t,
                                   unsigned);
extern int mine_host_mbreset(locale_t, unsigned);
size_t mbrtowc_l(wchar_t *out, const char *text, size_t count, mbstate_t *state, locale_t locale) {
    return mine_host_mbrtowc(out, text, count, state, locale, MINE_MBRTOWC);
}
size_t mbrtowc(wchar_t *out, const char *text, size_t count, mbstate_t *state) {
    return mbrtowc_l(out, text, count, state, mine_host_current_locale());
}
size_t mbrlen_l(const char *text, size_t count, mbstate_t *state, locale_t locale) {
    return mine_host_mbrtowc(NULL, text, count, state, locale, MINE_MBRLEN);
}
size_t mbrlen(const char *text, size_t count, mbstate_t *state) {
    return mbrlen_l(text, count, state, mine_host_current_locale());
}
size_t wcrtomb_l(char *out, wchar_t character, mbstate_t *state, locale_t locale) {
    return mine_host_wcrtomb(out, character, state, locale, MINE_WCRTOMB);
}
size_t wcrtomb(char *out, wchar_t character, mbstate_t *state) {
    return wcrtomb_l(out, character, state, mine_host_current_locale());
}
int mbsinit_l(const mbstate_t *state, locale_t locale) {
    return mine_host_mbsinit(state, locale);
}
int mbsinit(const mbstate_t *state) {
    return mbsinit_l(state, mine_host_current_locale());
}
size_t mbsnrtowcs_l(wchar_t *out, const char **text, size_t bytes, size_t count, mbstate_t *state,
                    locale_t locale) {
    return mine_host_mbsnrtowcs(out, text, bytes, count, state, locale, MINE_MBSNRTOWCS);
}
size_t mbsnrtowcs(wchar_t *out, const char **text, size_t bytes, size_t count, mbstate_t *state) {
    return mbsnrtowcs_l(out, text, bytes, count, state, mine_host_current_locale());
}
size_t mbsrtowcs_l(wchar_t *out, const char **text, size_t count, mbstate_t *state,
                   locale_t locale) {
    return mine_host_mbsnrtowcs(out, text, (size_t)-1, count, state, locale, MINE_MBSRTOWCS);
}
size_t mbsrtowcs(wchar_t *out, const char **text, size_t count, mbstate_t *state) {
    return mbsrtowcs_l(out, text, count, state, mine_host_current_locale());
}
size_t wcsnrtombs_l(char *out, const wchar_t **text, size_t characters, size_t count,
                    mbstate_t *state, locale_t locale) {
    return mine_host_wcsnrtombs(out, text, characters, count, state, locale, MINE_WCSNRTOMBS);
}
size_t wcsnrtombs(char *out, const wchar_t **text, size_t characters, size_t count,
                  mbstate_t *state) {
    return wcsnrtombs_l(out, text, characters, count, state, mine_host_current_locale());
}
size_t wcsrtombs_l(char *out, const wchar_t **text, size_t count, mbstate_t *state,
                   locale_t locale) {
    return mine_host_wcsnrtombs(out, text, (size_t)-1, count, state, locale, MINE_WCSRTOMBS);
}
size_t wcsrtombs(char *out, const wchar_t **text, size_t count, mbstate_t *state) {
    return wcsrtombs_l(out, text, count, state, mine_host_current_locale());
}
wint_t btowc_l(int byte, locale_t locale) {
    if (byte == EOF || byte < 0 || byte > UCHAR_MAX)
        return WEOF;
    char text = (char)byte;
    wchar_t character;
    mbstate_t state = {0};
    return mbrtowc_l(&character, &text, 1, &state, locale) <= 1 ? (wint_t)character : WEOF;
}
wint_t btowc(int byte) {
    return btowc_l(byte, mine_host_current_locale());
}
int wctob_l(wint_t character, locale_t locale) {
    char bytes[MB_LEN_MAX];
    mbstate_t state = {0};
    return wcrtomb_l(bytes, (wchar_t)character, &state, locale) == 1 ? (unsigned char)bytes[0]
                                                                     : EOF;
}
int wctob(wint_t character) {
    return wctob_l(character, mine_host_current_locale());
}
int mbtowc_l(wchar_t *out, const char *text, size_t count, locale_t locale) {
    if (!text)
        return mine_host_mbreset(locale, MINE_MBTOWC);
    size_t result = mine_host_mbrtowc(out, text, count, NULL, locale, MINE_MBTOWC);
    return result > (size_t)-3 ? -1 : (int)result;
}
int mbtowc(wchar_t *out, const char *text, size_t count) {
    return mbtowc_l(out, text, count, mine_host_current_locale());
}
int mblen_l(const char *text, size_t count, locale_t locale) {
    if (!text)
        return mine_host_mbreset(locale, MINE_MBLEN);
    size_t result = mine_host_mbrtowc(NULL, text, count, NULL, locale, MINE_MBLEN);
    return result > (size_t)-3 ? -1 : (int)result;
}
int mblen(const char *text, size_t count) {
    return mblen_l(text, count, mine_host_current_locale());
}
int wctomb_l(char *out, wchar_t character, locale_t locale) {
    if (!out)
        return mine_host_mbreset(locale, MINE_WCTOMB);
    return (int)mine_host_wcrtomb(out, character, NULL, locale, MINE_WCTOMB);
}
int wctomb(char *out, wchar_t character) {
    return wctomb_l(out, character, mine_host_current_locale());
}
size_t mbstowcs_l(wchar_t *out, const char *text, size_t count, locale_t locale) {
    mbstate_t state = {0};
    return mbsrtowcs_l(out, &text, count, &state, locale);
}
size_t mbstowcs(wchar_t *out, const char *text, size_t count) {
    return mbstowcs_l(out, text, count, mine_host_current_locale());
}
size_t wcstombs_l(char *out, const wchar_t *text, size_t count, locale_t locale) {
    mbstate_t state = {0};
    return wcsrtombs_l(out, &text, count, &state, locale);
}
size_t wcstombs(char *out, const wchar_t *text, size_t count) {
    return wcstombs_l(out, text, count, mine_host_current_locale());
}
