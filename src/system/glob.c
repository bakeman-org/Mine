/* SPDX-License-Identifier: MIT */
#include <glob.h>
extern int mine_host_glob(const char *, int, int (*)(const char *, int), glob_t *);
extern void mine_host_globfree(glob_t *);
int glob(const char *pattern, int flags, int (*onError)(const char *, int), glob_t *out) {
    return mine_host_glob(pattern, flags, onError, out);
}
void globfree(glob_t *value) {
    mine_host_globfree(value);
}
