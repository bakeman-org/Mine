/* SPDX-License-Identifier: MIT -- POSIX basename: trailing slashes are
 * ignored and the returned pointer aliases the caller's buffer. */
#include <string.h>
#include <libgen.h>
char *basename(char *path) {
    if (!path || !*path) return (char *)".";
    size_t end = strlen(path);
    while (end && path[end - 1] == '/') --end;
    if (!end) return (char *)"/";
    size_t start = end;
    while (start && path[start - 1] != '/') --start;
    char *result = path + start;
    path[end] = 0;
    return result;
}
