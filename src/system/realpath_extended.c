/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

char *mine_realpath_extended(const char *,char *) __asm("_realpath$DARWIN_EXTSN");
char *mine_realpath_extended(const char *path,char *buffer) {
    if (!path) {
        errno=EINVAL;
        return NULL;
    }
    if (strnlen(path,PATH_MAX)==PATH_MAX) {
        errno=ENAMETOOLONG;
        return NULL;
    }
    char *resolved=realpath(path,buffer);
    if (resolved&&!buffer&&strnlen(resolved,PATH_MAX)==PATH_MAX) {
        free(resolved);
        errno=ENAMETOOLONG;
        return NULL;
    }
    return resolved;
}
