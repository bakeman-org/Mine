/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <limits.h>
#include <locale.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
#include <xlocale.h>
extern __int128 __muloti4(__int128, __int128, int *);
int main(void) {
    errno = 73;
    if (sysconf(_SC_NPROCESSORS_ONLN) < 1 || sysconf(_SC_PAGESIZE) != 4096 || errno != 73 ||
        sysconf(-1) != -1 || errno != EINVAL)
        return 17;
    char buffer[128], small[8] = "zzzzzzz";
    errno = 73;
    if (strerror_r(EAGAIN, buffer, sizeof(buffer)) ||
        strcmp(buffer, "Resource temporarily unavailable") || errno != 73 ||
        strcmp(strerror(EILSEQ), "Illegal byte sequence") ||
        strerror_r(ENOENT, small + 1, 4) != ERANGE || small[0] != 'z' || small[4] ||
        small[5] != 'z' || errno != 73)
        return 1;
    if (strerror_r(INT_MIN, buffer, sizeof(buffer)) != EINVAL ||
        strcmp(buffer, "Unknown error: -2147483648") || errno != 73 ||
        strcmp(strerror(0), "Undefined error: 0"))
        return 2;
    time_t epoch = 0;
    struct tm calendar;
    if (gmtime_r(&epoch, &calendar) != &calendar || calendar.tm_year != 70 || calendar.tm_mon ||
        calendar.tm_mday != 1 || calendar.tm_wday != 4 || calendar.tm_gmtoff || calendar.tm_isdst)
        return 3;
    const char *expected = "Thursday 1970-01-01 00:00:00 +0000";
    if (strftime_l(buffer, sizeof(buffer), "%A %F %T %z", &calendar, LC_C_LOCALE) !=
            strlen(expected) ||
        strcmp(buffer, expected))
        return 4;
    wchar_t wide[128];
    if (wcsftime(wide, 128, L"%Y-%m-%d", &calendar) != 10 || wcscmp(wide, L"1970-01-01"))
        return 5;
    time_t now, value = time(&now);
    struct tm *local = localtime(&now);
    if (now != value || !local || mktime(local) != now || clock() == (clock_t)-1 ||
        difftime(9223372036854775807L, 9223372036854775806L) != 1.0)
        return 6;
    struct {
        struct timeval value;
        unsigned long guard;
    } current = {{0}, 0xabcdef};
    if (gettimeofday(&current.value, NULL) || current.guard != 0xabcdef ||
        current.value.tv_sec < now || current.value.tv_usec < 0 || current.value.tv_usec >= 1000000)
        return 7;
    struct timespec start, end, delay = {0, 1000000};
    if (clock_gettime(CLOCK_MONOTONIC_RAW, &start) || nanosleep(&delay, NULL) ||
        clock_gettime(CLOCK_MONOTONIC_RAW, &end) ||
        (end.tv_sec - start.tv_sec) * 1000000000L + end.tv_nsec - start.tv_nsec < 1000000 ||
        clock_gettime(CLOCK_UPTIME_RAW, &start))
        return 8;
    unsigned char random[34];
    srand(1);
    if (rand() != 16807 || rand() != 282475249 || rand() != 1622650073)
        return 41;
    srand(0);
    if (rand() != (int)((UINT64_C(123459876) * 16807) % RAND_MAX))
        return 42;
    memset(random, 0xa5, sizeof(random));
    arc4random_buf(random + 1, 32);
    if (random[0] != 0xa5 || random[33] != 0xa5 || arc4random_uniform(0) || arc4random_uniform(1))
        return 9;
    int changed = 0;
    for (int i = 1; i <= 32; ++i)
        changed |= random[i] != 0xa5;
    if (!changed)
        return 10;
    for (int i = 0; i < 100; ++i)
        if (arc4random_uniform(3) >= 3 || arc4random_uniform(UINT_MAX) >= UINT_MAX)
            return 11;
    typedef unsigned __int128 u128;
    volatile u128 a = ((u128)1 << 120) + 1234567, b = ((u128)1 << 66) + 97;
    u128 quotient = a / b, remainder = a % b;
    if (quotient != ((((u128)1 << 120) + 1234567) / (((u128)1 << 66) + 97)) ||
        quotient * b + remainder != a || remainder >= b)
        return 12;
    volatile __int128 signed_a = -((__int128)1 << 100) - 123, signed_b = 97;
    __int128 signed_q = signed_a / signed_b, signed_r = signed_a % signed_b;
    if (signed_q != (-((__int128)1 << 100) - 123) / 97 ||
        signed_q * signed_b + signed_r != signed_a || signed_r > 0)
        return 13;
    int overflow = 0;
    if (__muloti4((__int128)1 << 126, 4, &overflow) != 0 || !overflow ||
        __muloti4((__int128)1 << 63, 3, &overflow) != ((__int128)3 << 63) || overflow)
        return 14;
    puts("support:darwin-errors calendar raw-clock secure-random int128");
    return 0;
}
