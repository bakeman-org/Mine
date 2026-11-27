/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <locale.h>
#include <nl_types.h>
#include <stdio.h>
#include <string.h>
int main(int argc, char **argv) {
    if (argc != 2 && argc != 3)
        return 1;
    nl_catd catalog = catopen(argv[1], NL_CAT_LOCALE);
    if (argc == 3) {
        if (catalog != (nl_catd)-1 || errno != EFTYPE)
            return 2;
        puts("catalog:rejected");
        return 0;
    }
    if (catalog == (nl_catd)-1 || strcmp(catgets(catalog, 1, 1, "fallback"), "hello") ||
        strcmp(catgets(catalog, 1, 7, "fallback"), "\xe4\xb8\xad\xe6\x96\x87") ||
        strcmp(catgets(catalog, 3, 2, "fallback"), "other"))
        return 3;
    errno = 73;
    const char *fallback = "missing";
    if (catgets(catalog, 1, 3, fallback) != fallback ||
        catgets(catalog, 0, 1, fallback) != fallback ||
        catgets((nl_catd)-1, 1, 1, fallback) != fallback || errno != 73 || catclose(catalog))
        return 4;
    locale_t utf8 = newlocale(LC_ALL_MASK, "C.UTF-8", NULL);
    if (!utf8 || uselocale(utf8) != LC_GLOBAL_LOCALE)
        return 5;
    catalog = catopen("sample", NL_CAT_LOCALE);
    if (catalog == (nl_catd)-1 || strcmp(catgets(catalog, 3, 2, "fallback"), "other") ||
        catclose(catalog) || uselocale(LC_GLOBAL_LOCALE) != utf8 || freelocale(utf8))
        return 6;
    if (catclose((nl_catd)-1) != -1 || errno != EBADF)
        return 7;
    puts("catalog:darwin-format search unicode fallback");
    return 0;
}
