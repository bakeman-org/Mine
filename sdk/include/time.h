/* SPDX-License-Identifier: MIT */
#ifndef MINE_TIME_H
#define MINE_TIME_H
#include <mine/system.h>
#include <stdint.h>
typedef long time_t;
typedef unsigned long clock_t;
typedef int clockid_t;
struct tm {
    int tm_sec, tm_min, tm_hour, tm_mday, tm_mon, tm_year, tm_wday, tm_yday, tm_isdst;
    long tm_gmtoff;
    char *tm_zone;
};
#define CLOCKS_PER_SEC 1000000
#define TIME_UTC 1
#define CLOCK_MONOTONIC_RAW 4
#define CLOCK_UPTIME_RAW 8
#define CLOCK_PROCESS_CPUTIME_ID 12
#define CLOCK_THREAD_CPUTIME_ID 16
#ifdef __cplusplus
extern "C" {
#endif
int nanosleep(const struct timespec *, struct timespec *);
int clock_getres(clockid_t, struct timespec *);
uint64_t clock_gettime_nsec_np(clockid_t);
time_t time(time_t *);
clock_t clock(void);
double difftime(time_t, time_t);
time_t mktime(struct tm *);
time_t timegm(struct tm *);
struct tm *localtime(const time_t *);
struct tm *gmtime(const time_t *);
struct tm *localtime_r(const time_t *, struct tm *);
struct tm *gmtime_r(const time_t *, struct tm *);
char *asctime(const struct tm *);
char *asctime_r(const struct tm *, char *);
char *ctime(const time_t *);
char *ctime_r(const time_t *, char *);
char *strptime(const char *, const char *, struct tm *);
void tzset(void);
extern char *tzname[2];
extern long timezone;
extern int daylight;
size_t strftime(char *, size_t, const char *, const struct tm *);
#ifdef __cplusplus
}
#endif
#endif
