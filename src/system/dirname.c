/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <string.h>
#include <libgen.h>
#include <limits.h>
char *dirname(char *path) {
    static _Thread_local char result[PATH_MAX];
    size_t end = path ? strlen(path) : 0;
    while (end && path[end - 1] == '/') --end;
    if (!end) {
        strcpy(result, path && *path ? "/" : ".");
        return result;
    }
    while (end && path[end - 1] != '/') --end;
    if (!end) {
        strcpy(result, ".");
        return result;
    }
    while (end > 1 && path[end - 1] == '/') --end;
    if (end >= sizeof(result)) { errno = ENAMETOOLONG; return NULL; }
    memmove(result, path, end);
    result[end] = 0;
    return result;
}
