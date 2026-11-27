/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <stdio.h>
#include <time.h>

static char *format_asctime(const struct tm *value, char *out) {
    static const char days[] = "SunMonTueWedThuFriSat";
    static const char months[] = "JanFebMarAprMayJunJulAugSepOctNovDec";
    if (!value || !out) return NULL;
    const int wday = value->tm_wday, month = value->tm_mon;
    if (wday < 0 || wday > 6 || month < 0 || month > 11) {
        errno = EINVAL;
        return NULL;
    }
    /* Darwin asctime strings take 26 bytes, including the terminator. */
    const int n = snprintf(out, 26, "%.3s %.3s%3d %.2d:%.2d:%.2d %ld\n", days + wday * 3,
                           months + month * 3, value->tm_mday, value->tm_hour, value->tm_min,
                           value->tm_sec, (long)value->tm_year + 1900);
    return n == 25 ? out : NULL;
}

char *asctime(const struct tm *value) {
    static char storage[26];
    return format_asctime(value, storage);
}
char *asctime_r(const struct tm *value, char *out) {
    if (!out) {
        errno = EINVAL;
        return NULL;
    }
    return format_asctime(value, out);
}
char *ctime(const time_t *value) {
    struct tm local;
    return value && localtime_r(value, &local) ? asctime(&local) : NULL;
}
char *ctime_r(const time_t *value, char *out) {
    if (!value || !out) {
        errno = EINVAL;
        return NULL;
    }
    struct tm local;
    return localtime_r(value, &local) ? asctime_r(&local, out) : NULL;
}
