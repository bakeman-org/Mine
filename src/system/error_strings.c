/* SPDX-License-Identifier: MIT -- Message data comes from pinned Apple Libc. */
#include <errno.h>
#include <stdio.h>
#include <string.h>
extern const char *const sys_errlist[];
extern const int sys_nerr;
static void unknown_error(char *buffer, int error) {
    const char prefix[] = "Unknown error: ";
    memcpy(buffer, prefix, sizeof(prefix) - 1);
    buffer += sizeof(prefix) - 1;
    unsigned value = error < 0 ? 0U - (unsigned)error : (unsigned)error;
    if (error < 0)
        *buffer++ = '-';
    char digits[10];
    unsigned count = 0;
    do {
        digits[count++] = '0' + value % 10;
        value /= 10;
    } while (value);
    while (count)
        *buffer++ = digits[--count];
    *buffer = 0;
}
int strerror_r(int error, char *out, size_t size) {
    char unknown[64];
    int valid = error >= 0 && error < sys_nerr;
    if (!valid)
        unknown_error(unknown, error);
    const char *message = valid ? sys_errlist[error] : unknown;
    size_t length = strlen(message);
    if (size) {
        size_t count = length < size - 1 ? length : size - 1;
        memcpy(out, message, count);
        out[count] = 0;
    }
    return !valid ? EINVAL : length >= size ? ERANGE : 0;
}
char *strerror(int error) {
    if (error >= 0 && error < sys_nerr)
        return (char *)sys_errlist[error];
    static __thread char unknown[64];
    unknown_error(unknown, error);
    errno = EINVAL;
    return unknown;
}
void perror(const char *prefix) {
    int error = errno;
    char message[256];
    strerror_r(error, message, sizeof(message));
    if (prefix && *prefix)
        fprintf(stderr, "%s: %s\n", prefix, message);
    else
        fprintf(stderr, "%s\n", message);
    errno = error;
}
