/* SPDX-License-Identifier: MIT */
#include <ctype.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <strings.h>
#include <time.h>
#include <unistd.h>

int strcasecmp(const char *left, const char *right) {
    for (;;) {
        int a = tolower((unsigned char)*left++), b = tolower((unsigned char)*right++);
        if (a != b || !a)
            return a - b;
    }
}
int getpagesize(void) {
    return (int)sysconf(_SC_PAGESIZE);
}
int getdtablesize(void) {
    return (int)sysconf(_SC_OPEN_MAX);
}
int usleep(unsigned int microseconds) {
    struct timespec requested = {microseconds / 1000000, (microseconds % 1000000) * 1000L};
    return nanosleep(&requested, NULL);
}
unsigned int sleep(unsigned int seconds) {
    struct timespec requested = {seconds, 0}, remaining = {0, 0};
    if (!nanosleep(&requested, &remaining))
        return 0;
    return (unsigned int)remaining.tv_sec + (remaining.tv_nsec != 0);
}
int vdprintf(int fd, const char *format, va_list arguments) {
    char *text;
    int count = vasprintf(&text, format, arguments);
    if (count < 0)
        return -1;
    int offset = 0;
    while (offset < count) {
        ssize_t written = write(fd, text + offset, (size_t)(count - offset));
        if (written < 0 && errno == EINTR)
            continue;
        if (written <= 0) {
            count = -1;
            break;
        }
        offset += (int)written;
    }
    int saved = errno;
    free(text);
    errno = saved;
    return count;
}
int dprintf(int fd, const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    int result = vdprintf(fd, format, arguments);
    va_end(arguments);
    return result;
}
