/* SPDX-License-Identifier: MIT */
#include <crt_externs.h>
#include <mach/mach.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "timezone:%d: %s\n", __LINE__, #x);                                    \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
int main(void) {
    REQUIRE(tzname[0] && tzname[1]);
    REQUIRE(!setenv("TZ", "UTC0", 1));
    tzset();
    REQUIRE(timezone == 0 && daylight == 0 && !strcmp(tzname[0], "UTC"));
    time_t epoch = 0, summer = 1404172800; /* 2014-07-01 00:00 UTC */
    struct tm value;
    REQUIRE(localtime_r(&epoch, &value) == &value && value.tm_hour == 0 && !value.tm_gmtoff);
    REQUIRE(!setenv("TZ", "EST5EDT,M3.2.0/2,M11.1.0/2", 1));
    tzset();
    REQUIRE(timezone == 18000 && daylight && !strcmp(tzname[0], "EST") &&
            !strcmp(tzname[1], "EDT"));
    REQUIRE(localtime_r(&epoch, &value) == &value && value.tm_hour == 19 && value.tm_mday == 31);
    REQUIRE(value.tm_gmtoff == -18000 && value.tm_isdst == 0 && mktime(&value) == epoch);
    REQUIRE(localtime_r(&summer, &value) == &value && value.tm_hour == 20 && value.tm_mday == 30);
    REQUIRE(value.tm_gmtoff == -14400 && value.tm_isdst == 1 && mktime(&value) == summer);
    char text[64];
    REQUIRE(strftime(text, sizeof(text), "%Y-%m-%d %H:%M %Z %z", &value));
    REQUIRE(!strcmp(text, "2014-06-30 20:00 EDT -0400"));
    char **saved = *_NSGetEnviron();
    static char *foreign[] = {"TZ=JST-9", NULL};
    *_NSGetEnviron() = foreign;
    REQUIRE(localtime_r(&epoch, &value) == &value && value.tm_hour == 9 &&
            value.tm_gmtoff == 32400);
    REQUIRE(timezone == -32400 && !strcmp(tzname[0], "JST") && mktime(&value) == epoch);
    *_NSGetEnviron() = saved;
    REQUIRE(!setenv("TZ", "UTC0", 1));
    tzset();
    vm_address_t address = 0;
    REQUIRE(vm_allocate(mach_task_self(), &address, 2 * vm_page_size, VM_FLAGS_ANYWHERE) ==
            KERN_SUCCESS);
    char *end = (char *)(address + vm_page_size - 4);
    memcpy(end, "ABCD", 4);
    REQUIRE(vm_protect(mach_task_self(), address + vm_page_size, vm_page_size, 0, VM_PROT_NONE) ==
            KERN_SUCCESS);
    REQUIRE(strnlen(end, 4) == 4 && strnlen((const char *)1, 0) == 0);
    end[2] = 0;
    REQUIRE(strnlen(end, 4) == 2 && strnlen(end, 1) == 1);
    REQUIRE(vm_deallocate(mach_task_self(), address, 2 * vm_page_size) == KERN_SUCCESS);
    puts("timezone:globals utc posix-dst local-roundtrip crt-environment bounded-strings");
    return 0;
}
