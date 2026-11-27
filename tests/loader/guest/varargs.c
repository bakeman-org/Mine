/* SPDX-License-Identifier: MIT */
#include <mine/system.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
_Static_assert(sizeof(FILE) == 152, "Darwin FILE");
_Static_assert(sizeof(va_list) == 24, "Darwin x86_64 varargs");
static int twice(char *first, char *second, const char *format, ...) {
    va_list args, copy;
    va_start(args, format);
    va_copy(copy, args);
    int a = vsnprintf(first, 256, format, args);
    int b = vsnprintf(second, 256, format, copy);
    va_end(copy);
    va_end(args);
    return a == b ? a : -1;
}
int main(void) {
    char first[256], second[256];
    const char *format =
        "%s %d %ld %lld %zu %d %d %d %.1f %.1f %.1f %.1f %.1f %.1f %.1f %.1f %.1f %.2Lf";
    const char *expected = "mix -7 123 -456 89 6 7 8 1.5 2.5 3.5 4.5 5.5 6.5 7.5 8.5 9.5 10.25";
    int count = twice(first, second, format, "mix", -7, 123L, -456LL, (size_t)89, 6, 7, 8, 1.5, 2.5,
                      3.5, 4.5, 5.5, 6.5, 7.5, 8.5, 9.5, 10.25L);
    if (count != (int)strlen(expected) || strcmp(first, expected) || strcmp(second, expected))
        return 130;
    char guard[8] = "zzzzzzz";
    if (snprintf(guard + 1, 4, "abcd%s", "ef") != 6 || strcmp(guard + 1, "abc") ||
        guard[0] != 'z' || guard[5] != 'z' || snprintf(NULL, 0, "%d:%s", 123, "abc") != 7)
        return 131;
    int stored = -1;
    if (snprintf(first, sizeof(first), "%2$d/%1$s", "order", 24) != 8 || strcmp(first, "24/order"))
        return 132;
    // Test %n separately; mixed numbered/unnumbered arguments are unspecified.
    if (snprintf(first, sizeof(first), "abc%n%d", &stored, 17) != 5 || stored != 3 ||
        strcmp(first, "abc17"))
        return 133;
    if (stdout->_file != 1 || stderr->_file != 2 || fputc('x', stdin) != EOF || errno != 9 ||
        !ferror(stdin))
        return 134;
    clearerr(stdin);
    if (ferror(stdin) || fflush(NULL))
        return 135;
    if (fprintf(stderr, "diagnostic:%d\n", 7) != 13 ||
        printf("stdio:%s varargs:%d\n", "darwin", 24) != 24)
        return 136;
    return 0;
}
