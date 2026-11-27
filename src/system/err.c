/* SPDX-License-Identifier: MIT */
#include <err.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void report(const char *format, va_list args, const char *detail) {
    int saved = errno;
    const char *program = getprogname();
    flockfile(stderr);
    if (program && *program) fprintf(stderr, "%s: ", program);
    if (format) vfprintf(stderr, format, args);
    if (detail) {
        if (format) fputs(": ", stderr);
        fputs(detail, stderr);
    }
    fputc('\n', stderr);
    funlockfile(stderr);
    errno = saved;
}

void vwarn(const char *format, va_list args) {
    int saved = errno;
    char detail[256];
    if (strerror_r(saved, detail, sizeof(detail)))
        snprintf(detail, sizeof(detail), "Unknown error: %d", saved);
    errno = saved;
    report(format, args, detail);
}

void vwarnx(const char *format, va_list args) { report(format, args, NULL); }

void warn(const char *format, ...) {
    va_list args;
    va_start(args, format);
    vwarn(format, args);
    va_end(args);
}

void warnx(const char *format, ...) {
    va_list args;
    va_start(args, format);
    vwarnx(format, args);
    va_end(args);
}

void verr(int status, const char *format, va_list args) {
    vwarn(format, args);
    exit(status);
}

void verrx(int status, const char *format, va_list args) {
    vwarnx(format, args);
    exit(status);
}

void err(int status, const char *format, ...) {
    va_list args;
    va_start(args, format);
    vwarn(format, args);
    va_end(args);
    exit(status);
}

void errx(int status, const char *format, ...) {
    va_list args;
    va_start(args, format);
    vwarnx(format, args);
    va_end(args);
    exit(status);
}
