/* SPDX-License-Identifier: MIT */
#include <locale.h>
#include <langinfo.h>
#include <fnmatch.h>
#include <stdlib.h>
#include <xlocale.h>
extern locale_t mine_host_newlocale(int, const char *, locale_t);
extern locale_t mine_host_duplocale(locale_t);
extern int mine_host_freelocale(locale_t);
extern locale_t mine_host_uselocale(locale_t);
extern char *mine_host_setlocale(int, const char *);
extern const char *mine_host_querylocale(int, locale_t);
extern struct lconv *mine_host_localeconv(locale_t);
extern int mine_host_mb_cur_max(locale_t);
extern locale_t mine_host_current_locale(void);
extern char *mine_host_langinfo(nl_item, locale_t);
extern int mine_host_fnmatch(const char *, const char *, int);
const locale_t _c_locale = (locale_t)1;
// Legacy non-extended MB_CUR_MAX is a process-global int data symbol. The
// extended ___mb_cur_max() API below continues to use the caller's thread locale.
int __mb_cur_max = 1;
locale_t newlocale(int mask, const char *name, locale_t base) {
    return mine_host_newlocale(mask, name, base);
}
locale_t duplocale(locale_t locale) {
    return mine_host_duplocale(locale);
}
int freelocale(locale_t locale) {
    return mine_host_freelocale(locale);
}
locale_t uselocale(locale_t locale) {
    return mine_host_uselocale(locale);
}
char *setlocale(int category, const char *name) {
    char *result=mine_host_setlocale(category,name);
    if(result && name && (category==LC_ALL || category==LC_CTYPE))
        __mb_cur_max=mine_host_mb_cur_max(LC_GLOBAL_LOCALE);
    return result;
}
struct lconv *localeconv_l(locale_t locale) {
    return mine_host_localeconv(locale);
}
struct lconv *localeconv(void) {
    return localeconv_l(mine_host_current_locale());
}
int fnmatch(const char *pattern, const char *string, int flags) {
    return mine_host_fnmatch(pattern, string, flags);
}
