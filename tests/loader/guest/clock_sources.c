/* SPDX-License-Identifier: MIT -- prints every clock source for scale audit. */
#include <mach/mach_time.h>
#include <stdio.h>
#include <sys/time.h>
#include <time.h>

int main(void) {
    struct timeval wall;
    struct timespec mono, raw, up;
    mach_timebase_info_data_t tb;
    gettimeofday(&wall, NULL);
    clock_gettime(CLOCK_MONOTONIC, &mono);
    clock_gettime(CLOCK_MONOTONIC_RAW, &raw);
    clock_gettime(CLOCK_UPTIME_RAW, &up);
    tb.numer = tb.denom = 0;
    mach_timebase_info(&tb);
    printf("wall            %lld.%06d\n", (long long)wall.tv_sec, (int)wall.tv_usec);
    printf("mach_absolute   %llu\n", (unsigned long long)mach_absolute_time());
    printf("timebase        %u/%u\n", tb.numer, tb.denom);
    printf("mono            %lld.%09d\n", (long long)mono.tv_sec, (int)mono.tv_nsec);
    printf("mono_raw        %lld.%09d\n", (long long)raw.tv_sec, (int)raw.tv_nsec);
    printf("uptime_raw      %lld.%09d\n", (long long)up.tv_sec, (int)up.tv_nsec);
    printf("nsec_mono_raw   %llu\n", (unsigned long long)clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW));
    printf("nsec_uptime_raw %llu\n", (unsigned long long)clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
    printf("nsec_mono       %llu\n", (unsigned long long)clock_gettime_nsec_np(CLOCK_MONOTONIC));
    fflush(stdout);
    return 0;
}
