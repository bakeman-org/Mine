/* SPDX-License-Identifier: MIT */
#include <langinfo.h>
#include <locale.h>
#include <xlocale.h>
extern const char *mine_host_querylocale(int, locale_t);
extern int mine_host_mb_cur_max(locale_t);
extern char *mine_host_langinfo(nl_item, locale_t);
extern locale_t mine_host_current_locale(void);
extern int mine_host_strcoll(const char *, const char *, locale_t);

int strcoll_l(const char *a, const char *b, locale_t locale) {
    return mine_host_strcoll(a, b, locale);
}
int strcoll(const char *a, const char *b) {
    return strcoll_l(a, b, mine_host_current_locale());
}

const char *querylocale(int mask, locale_t locale) {
    return mine_host_querylocale(mask, locale);
}
char *nl_langinfo_l(nl_item item, locale_t locale) {
    return mine_host_langinfo(item, locale);
}
char *nl_langinfo(nl_item item) {
    return nl_langinfo_l(item, mine_host_current_locale());
}
int ___mb_cur_max_l(locale_t locale) {
    return mine_host_mb_cur_max(locale);
}
int ___mb_cur_max(void) {
    return ___mb_cur_max_l(mine_host_current_locale());
}
