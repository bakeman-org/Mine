/* SPDX-License-Identifier: MIT */
#include <ctype.h>
#include <locale.h>
#include <string.h>
#include <wctype.h>
#include <xlocale.h>

extern locale_t mine_host_current_locale(void);
extern unsigned mine_host_classify(int, int, locale_t);
extern int mine_host_case(int, int, int, locale_t);

#define WIDE_CLASSIFY(name, mask)                                             \
    int isw##name##_l(wint_t c, locale_t locale) {                            \
        return mine_host_classify(c, 1, locale) & (mask);                     \
    }                                                                        \
    int isw##name(wint_t c) {                                                 \
        return isw##name##_l(c, mine_host_current_locale());                   \
    }
WIDE_CLASSIFY(alnum, _CTYPE_A | _CTYPE_D)
WIDE_CLASSIFY(alpha, _CTYPE_A)
WIDE_CLASSIFY(blank, _CTYPE_B)
WIDE_CLASSIFY(cntrl, _CTYPE_C)
WIDE_CLASSIFY(digit, _CTYPE_D)
WIDE_CLASSIFY(graph, _CTYPE_G)
WIDE_CLASSIFY(lower, _CTYPE_L)
WIDE_CLASSIFY(print, _CTYPE_R)
WIDE_CLASSIFY(punct, _CTYPE_P)
WIDE_CLASSIFY(space, _CTYPE_S)
WIDE_CLASSIFY(upper, _CTYPE_U)
WIDE_CLASSIFY(xdigit, _CTYPE_X)
#undef WIDE_CLASSIFY

wint_t towlower_l(wint_t c, locale_t locale) { return mine_host_case(c, 1, 0, locale); }
wint_t towupper_l(wint_t c, locale_t locale) { return mine_host_case(c, 1, 1, locale); }
wint_t towlower(wint_t c) { return towlower_l(c, mine_host_current_locale()); }
wint_t towupper(wint_t c) { return towupper_l(c, mine_host_current_locale()); }

int iswctype_l(wint_t c, wctype_t mask, locale_t locale) {
    return mine_host_classify(c, 1, locale) & mask;
}
int iswctype(wint_t c, wctype_t mask) {
    return iswctype_l(c, mask, mine_host_current_locale());
}
wctype_t wctype_l(const char *name, locale_t locale) {
    (void)locale;
    static const struct {
        const char *name;
        wctype_t mask;
    } classes[] = {{"alnum", _CTYPE_A | _CTYPE_D},
                   {"alpha", _CTYPE_A},
                   {"blank", _CTYPE_B},
                   {"cntrl", _CTYPE_C},
                   {"digit", _CTYPE_D},
                   {"graph", _CTYPE_G},
                   {"lower", _CTYPE_L},
                   {"print", _CTYPE_R},
                   {"punct", _CTYPE_P},
                   {"space", _CTYPE_S},
                   {"upper", _CTYPE_U},
                   {"xdigit", _CTYPE_X}};
    for (unsigned i = 0; i < sizeof(classes) / sizeof(classes[0]); ++i)
        if (!strcmp(classes[i].name, name))
            return classes[i].mask;
    return 0;
}
wctype_t wctype(const char *name) { return wctype_l(name, mine_host_current_locale()); }
wctrans_t wctrans_l(const char *name, locale_t locale) {
    (void)locale;
    return !strcmp(name, "tolower") ? 1 : !strcmp(name, "toupper") ? 2 : 0;
}
wctrans_t wctrans(const char *name) { return wctrans_l(name, mine_host_current_locale()); }
wint_t towctrans_l(wint_t c, wctrans_t transform, locale_t locale) {
    return transform == 1 ? towlower_l(c, locale) : transform == 2 ? towupper_l(c, locale) : c;
}
wint_t towctrans(wint_t c, wctrans_t transform) {
    return towctrans_l(c, transform, mine_host_current_locale());
}
