/* SPDX-License-Identifier: MIT */
#include <crt_externs.h>
#include <locale.h>
#include <mach-o/getsect.h>
#include <mach/kern_return.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <xlocale.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "cf-system:%d: %s\n", __LINE__, #x);                                   \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)

static int compare(const void *key, const void *element) {
    int a = *(const int *)key, b = *(const int *)element;
    return (a > b) - (a < b);
}
static int print(FILE *stream, locale_t locale, const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    int result = vfprintf_l(stream, locale, format, arguments);
    va_end(arguments);
    return result;
}
static void strings_and_format(void) {
    char text[12] = "abc";
    CHECK(strlcat(text, "defghi", 7) == 9 && !strcmp(text, "abcdef"));
    CHECK(strlcat(text, "x", 3) == 4 && !strcmp(text, "abcdef"));
    CHECK(strlcat(NULL, "length", 0) == 6);
    char unterminated[4] = {'a', 'b', 'c', '!'};
    CHECK(strlcat(unterminated, "z", 3) == 4 && !memcmp(unterminated, "abc!", 4));
    CHECK(flsl(0) == 0 && flsl(-1) == 64);
    for (unsigned bit = 0; bit < 64; ++bit)
        CHECK(flsl((long)(1UL << bit)) == (int)bit + 1);
    const int values[] = {-91, -3, 0, 8, 37, 101};
    for (int i = 0; i < 6; ++i)
        CHECK(bsearch(values + i, values, 6, sizeof(int), compare) == values + i);
    int missing = 7;
    CHECK(!bsearch(&missing, values, 6, sizeof(int), compare));
    CHECK(!bsearch(&missing, NULL, 0, sizeof(int), compare));
    CHECK(strncasecmp("AbCZ", "aBCA", 3) == 0 && strncasecmp("a", "B", 1) < 0);
    CHECK(strncasecmp("same", "other", 0) == 0 && strncasecmp("A", "aX", 2) < 0);
    locale_t utf8 = newlocale(LC_ALL_MASK, "C.UTF-8", NULL);
    CHECK(utf8 && MB_CUR_MAX == 1);
    CHECK(strncasecmp_l("ABCx", "abcY", 3, utf8) == 0);
    FILE *stream = tmpfile();
    CHECK(stream);
    CHECK(fprintf_l(stream, utf8, "%ls %.2f", L"\u4e2d", 1.5) == 8);
    CHECK(print(stream, LC_C_LOCALE, "/%ld", -42L) == 4 && MB_CUR_MAX == 1);
    rewind(stream);
    CHECK(fread(text, 1, sizeof(text), stream) == 12);
    CHECK(!memcmp(text, "\xe4\xb8\xad 1.50/-42", 12));
    CHECK(!fclose(stream) && !freelocale(utf8));
}
static void section_records(void) {
    const struct mach_header_64 *header = (const void *)_NSGetMachExecuteHeader();
    const struct section_64 *section = getsectbynamefromheader_64(header, "__TEXT", "__text");
    CHECK(section && !strcmp(section->sectname, "__text"));
    unsigned long size = 0;
    uint8_t *data = getsectiondata(header, "__TEXT", "__text", &size);
    CHECK(size == section->size && (uintptr_t)&section_records >= (uintptr_t)data &&
          (uintptr_t)&section_records < (uintptr_t)data + size);
    CHECK((const uint8_t *)section >= (const uint8_t *)(header + 1) &&
          (const uint8_t *)(section + 1) <= (const uint8_t *)(header + 1) + header->sizeofcmds);
    CHECK(!getsectbynamefromheader_64(header, "__TEXT", "__absent"));
    struct {
        struct mach_header_64 header;
        struct segment_command_64 segment;
    } malformed = {0};
    malformed.header.magic = MH_MAGIC_64;
    malformed.header.ncmds = 1;
    malformed.header.sizeofcmds = sizeof(malformed.segment);
    malformed.segment.cmd = LC_SEGMENT_64;
    malformed.segment.cmdsize = sizeof(malformed.segment);
    malformed.segment.nsects = 1; /* Advertised section lies outside sizeofcmds. */
    CHECK(!getsectbynamefromheader_64(&malformed.header, "__TEXT", "__text"));
    malformed.segment.nsects = 0;
    malformed.segment.cmdsize = 0;
    CHECK(!getsectbynamefromheader_64(&malformed.header, "__TEXT", "__text"));
}
static volatile sig_atomic_t interrupted;
static int waiting, finished;
static pthread_t sleeper;
static void signal_handler(int number) {
    interrupted = number == SIGUSR1;
}
static void *interrupt_sleep(void *unused) {
    (void)unused;
    while (!__atomic_load_n(&waiting, __ATOMIC_ACQUIRE)) {
    }
    const struct timespec pause = {0, 2000000};
    while (!__atomic_load_n(&finished, __ATOMIC_ACQUIRE)) {
        nanosleep(&pause, NULL);
        CHECK(!pthread_kill(sleeper, SIGUSR1));
    }
    return NULL;
}
static void clocks(void) {
    mach_timebase_info_data_t scale;
    CHECK(mach_timebase_info(NULL) == KERN_INVALID_ARGUMENT);
    CHECK(mach_timebase_info(&scale) == KERN_SUCCESS && scale.numer && scale.denom);
    uint64_t before = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), ticks = mach_absolute_time();
    uint64_t after = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    uint64_t ns = ticks * scale.numer / scale.denom;
    CHECK(before <= ns && ns <= after);
    before = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    ticks = mach_continuous_time();
    after = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    ns = ticks * scale.numer / scale.denom;
    CHECK(before <= ns && ns <= after);
    CHECK(mach_wait_until(0) == KERN_SUCCESS);
    uint64_t deadline = mach_absolute_time() + 3000000ULL * scale.denom / scale.numer;
    CHECK(mach_wait_until(deadline) == KERN_SUCCESS && mach_absolute_time() >= deadline);
    struct sigaction action = {0}, previous;
    action.sa_handler = signal_handler;
    CHECK(!sigemptyset(&action.sa_mask) && !sigaction(SIGUSR1, &action, &previous));
    sleeper = pthread_self();
    pthread_t worker;
    CHECK(!pthread_create(&worker, NULL, interrupt_sleep, NULL));
    __atomic_store_n(&waiting, 1, __ATOMIC_RELEASE);
    int result = mach_wait_until(mach_absolute_time() + 1000000000ULL * scale.denom / scale.numer);
    __atomic_store_n(&finished, 1, __ATOMIC_RELEASE);
    CHECK(!pthread_join(worker, NULL));
    CHECK(result == KERN_ABORTED && interrupted && !sigaction(SIGUSR1, &previous, NULL));
}
int main(void) {
    strings_and_format();
    section_records();
    clocks();
    puts("cf-system:bounded-strings search locale-stream section-records raw-clocks "
         "interrupted-wait");
    return 0;
}
