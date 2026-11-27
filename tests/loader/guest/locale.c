/* SPDX-License-Identifier: MIT */
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <locale.h>
#include <math.h>
#include <pthread.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xlocale.h>
_Static_assert(sizeof(struct lconv) == 96, "Darwin lconv");
_Static_assert(offsetof(struct lconv, int_n_cs_precedes) == 89, "Darwin monetary field order");
_Static_assert(offsetof(struct lconv, int_p_sep_by_space) == 90, "Darwin monetary field order");
_Static_assert(sizeof(_RuneLocale) == 3208 && sizeof(wctype_t) == 4, "Darwin rune ABI");
_Static_assert(LC_MESSAGES_MASK == 4 && LC_NUMERIC_MASK == 16 && LC_ALL_MASK == 63,
               "Darwin category masks");
static void *worker(void *argument) {
    locale_t locale = argument;
    if (uselocale(NULL) != LC_GLOBAL_LOCALE || uselocale(locale) != LC_GLOBAL_LOCALE)
        return (void *)1;
    locale_t duplicate = duplocale(NULL);
    locale_t modified = newlocale(LC_NUMERIC_MASK, NULL, NULL);
    if (!duplicate || !modified || MB_CUR_MAX_L(duplicate) != 4 || MB_CUR_MAX_L(modified) != 4 ||
        strcmp(querylocale(LC_CTYPE_MASK, NULL), "C.UTF-8") ||
        strcmp(querylocale(LC_NUMERIC_MASK, modified), "C") || freelocale(duplicate) ||
        freelocale(modified))
        return (void *)4;
    for (int i = 0; i < 100; ++i)
        if (MB_CUR_MAX != 4 || towupper(0xe9) != 0xc9 || !iswalpha(0x4e2d) ||
            !iswctype(0xe9, wctype("alpha")) || towctrans(0xc9, wctrans("tolower")) != 0xe9)
            return (void *)2;
    if (uselocale(LC_GLOBAL_LOCALE) != locale || MB_CUR_MAX != 1)
        return (void *)3;
    return NULL;
}
int main(void) {
    if (strcmp(setlocale(LC_ALL, NULL), "C") || MB_CUR_MAX != 1 ||
        uselocale(NULL) != LC_GLOBAL_LOCALE || _c_locale == LC_GLOBAL_LOCALE)
        return 1;
    locale_t utf8 = newlocale(LC_ALL_MASK, "C.UTF-8", NULL);
    if (!utf8 || MB_CUR_MAX_L(utf8) != 4 || MB_CUR_MAX_L(LC_C_LOCALE) != 1 ||
        MB_CUR_MAX_L(_c_locale) != 1)
        return 2;
    locale_t copy = duplocale(utf8);
    if (!copy || copy == utf8 || strcmp(querylocale(LC_CTYPE_MASK, copy), "C.UTF-8"))
        return 3;
    if (!setlocale(LC_NUMERIC, "C.UTF-8") || strcmp(setlocale(LC_ALL, NULL), "C/C/C/C.UTF-8/C/C"))
        return 4;
    char composite[128];
    strcpy(composite, setlocale(LC_ALL, NULL));
    if (setlocale(LC_ALL, "mine-locale-does-not-exist") ||
        strcmp(setlocale(LC_ALL, NULL), composite) || !setlocale(LC_ALL, composite) ||
        !setlocale(LC_ALL, "C"))
        return 5;
    locale_t numeric = newlocale(LC_NUMERIC_MASK, "C.UTF-8", NULL);
    if (!numeric || strcmp(querylocale(LC_NUMERIC_MASK, numeric), "C.UTF-8") ||
        strcmp(querylocale(LC_CTYPE_MASK, numeric), "C") || MB_CUR_MAX_L(numeric) != 1)
        return 6;
    if (newlocale(LC_CTYPE_MASK, "mine-locale-does-not-exist", numeric) ||
        strcmp(querylocale(LC_NUMERIC_MASK, numeric), "C.UTF-8"))
        return 7;
    locale_t combined = newlocale(LC_CTYPE_MASK, "C.UTF-8", numeric);
    if (!combined || MB_CUR_MAX_L(combined) != 4 || MB_CUR_MAX_L(numeric) != 1 ||
        freelocale(numeric) ||
        strcmp(querylocale(LC_MESSAGES_MASK | LC_NUMERIC_MASK, combined), "C"))
        return 8;
    errno = 0;
    if (querylocale(0, combined) || errno != EINVAL || freelocale(LC_C_LOCALE) != -1 ||
        errno != EINVAL || freelocale(_c_locale) != -1 || errno != EINVAL)
        return 9;
    struct lconv *conventions = localeconv_l(LC_C_LOCALE);
    if (!conventions || strcmp(conventions->decimal_point, ".") || *conventions->currency_symbol ||
        conventions->int_n_cs_precedes != CHAR_MAX || conventions->int_p_sep_by_space != CHAR_MAX)
        return 10;
    if (!isalpha('a') || isalpha(-1) || !isspace('\n') || !isblank('\t') || isblank('\n') ||
        tolower('Q') != 'q' || toupper(-1) != -1 || !isxdigit('F') || isxdigit('g') ||
        !(_DefaultRuneLocale.__runetype['a'] & _CTYPE_A) ||
        _DefaultRuneLocale.__mapupper['a'] != 'A' || iswalpha_l(0xe9, LC_C_LOCALE) ||
        !iswalpha_l(0xe9, utf8) || wctype("unknown") || wctrans("unknown"))
        return 11;
    pthread_t threads[4];
    for (int i = 0; i < 4; ++i)
        if (pthread_create(&threads[i], NULL, worker, utf8))
            return 12;
    for (int i = 0; i < 4; ++i) {
        void *result;
        if (pthread_join(threads[i], &result) || result)
            return 13;
    }
    if (MB_CUR_MAX != 1 || iswalpha(0xe9))
        return 14;
    char *end;
    wchar_t *wend;
    errno = 73;
    if (strtol(" -0x2az", &end, 0) != -42 || *end != 'z' || errno != 73 ||
        strtoull("18446744073709551615!", &end, 10) != ULLONG_MAX || *end != '!')
        return 15;
    errno = 0;
    if (strtoll("9223372036854775808", &end, 10) != LLONG_MAX || errno != ERANGE || *end)
        return 16;
    errno = 73;
    if (strtod_l("0x1.8p+2!", &end, LC_C_LOCALE) != 6.0 || *end != '!' || errno != 73 ||
        wcstod_l(L"-1.25x", &wend, utf8) != -1.25 || *wend != L'x' ||
        wcstol(L"077!", &wend, 0) != 63 || *wend != L'!' ||
        strtold("1.0000000000000000001", &end) <= 1.0L || !isnan(strtod("NaN", &end)))
        return 17;
    char text[32];
    wchar_t wide[32];
    if (strcoll_l("a", "b", LC_C_LOCALE) >= 0 ||
        strxfrm_l(text, "abcd", sizeof(text), LC_C_LOCALE) != 4 || strcmp(text, "abcd") ||
        wcscoll_l(L"b", L"a", LC_C_LOCALE) <= 0 || wcsxfrm_l(wide, L"abc", 32, LC_C_LOCALE) != 3 ||
        wcscmp(wide, L"abc"))
        return 18;
    if (freelocale(copy) || MB_CUR_MAX_L(utf8) != 4 || freelocale(combined) || freelocale(utf8))
        return 19;
    puts("locale:darwin-layout categories rollback numeric unicode thread-isolation");
    return 0;
}
