/* SPDX-License-Identifier: MIT */
#include <nl_types.h>
extern nl_catd mine_host_catopen(const char *, int);
extern char *mine_host_catgets(nl_catd, int, int, const char *);
extern int mine_host_catclose(nl_catd);
nl_catd catopen(const char *name, int mode) {
    return mine_host_catopen(name, mode);
}
char *catgets(nl_catd catalog, int set, int message, const char *fallback) {
    return mine_host_catgets(catalog, set, message, fallback);
}
int catclose(nl_catd catalog) {
    return mine_host_catclose(catalog);
}
