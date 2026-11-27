/* SPDX-License-Identifier: MIT */
#ifndef MINE_NL_TYPES_H
#define MINE_NL_TYPES_H
typedef struct __nl_cat_d *nl_catd;
typedef int nl_item;
#define NL_SETD 1
#define NL_CAT_LOCALE 1
#ifdef __cplusplus
extern "C" {
#endif
nl_catd catopen(const char *, int);
char *catgets(nl_catd, int, int, const char *);
int catclose(nl_catd);
#ifdef __cplusplus
}
#endif
#endif
