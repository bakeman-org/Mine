/* SPDX-License-Identifier: MIT */
#include <CrashReporterClient.h>
#include <_simple.h>
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <mach-o/getsect.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/reason.h>
#include <unistd.h>
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "diagnostics:%d\n", __LINE__);                                         \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
extern void diagnostics_fixture_set(const char *);
extern const char *diagnostics_fixture_get(void);
extern void *diagnostics_fixture_table(void);
static void unexpected(void) {
    write(1, "unexpected-finalizer\n", 21);
}
static unsigned fd_count(void) {
    DIR *directory = opendir("/proc/self/fd");
    REQUIRE(directory);
    unsigned count = 0;
    while (readdir(directory))
        ++count;
    REQUIRE(!closedir(directory));
    return count;
}
static void *reason_worker(void *unused) {
    (void)unused;
    abort_with_reason(OS_REASON_OBJC, UINT64_C(0x123456789abcdef0),
                      "reason:\"quoted\"\nsecond line", OS_REASON_FLAG_ONE_TIME_FAILURE);
}
int main(int argc, char **argv) {
    REQUIRE(argc == 2 && sizeof(gCRAnnotations) == 64 && gCRAnnotations.version == 5);
    REQUIRE(!CRGetCrashLogMessage() && !diagnostics_fixture_get());
    char message[] = "main:message";
    CRSetCrashLogMessage(message);
    diagnostics_fixture_set("fixture:message");
    REQUIRE(CRGetCrashLogMessage() == message &&
            !strcmp(diagnostics_fixture_get(), "fixture:message"));
    REQUIRE(diagnostics_fixture_table() != &gCRAnnotations);
    Dl_info owner;
    REQUIRE(dladdr(&gCRAnnotations, &owner));
    unsigned long size;
    const unsigned char *section = getsectiondata(owner.dli_fbase, "__DATA", "__crash_info", &size);
    REQUIRE(section == (const void *)&gCRAnnotations && size == 64);
    REQUIRE(!dlsym(RTLD_DEFAULT, "gCRAnnotations") && dlerror());
    CRSetCrashLogMessage(NULL);
    REQUIRE(!CRGetCrashLogMessage() && diagnostics_fixture_get());
    if (!strcmp(argv[1], "basic")) {
        puts("diagnostics:image-local annotations pointer-lifetime hidden-archive");
        return 0;
    }
    if (!strcmp(argv[1], "log")) {
        unsigned before = fd_count();
        errno = 73;
        _simple_asl_log(ASL_LEVEL_ERR, "Mine.probe", "literal %n message");
        REQUIRE(errno == 73 && fd_count() == before);
        puts("diagnostics:log-call errno descriptors");
        return 0;
    }
    REQUIRE(!atexit(unexpected));
    CRSetCrashLogMessage("main:crash");
    CRSetCrashLogMessage2("auxiliary message");
    diagnostics_fixture_set("fixture:crash");
    gCRAnnotations.abort_cause = UINT64_C(0x100000004);
    if (!strcmp(argv[1], "reason")) {
        /* Resolve the join bridge before a concurrent worker aborts. Fatal
         * diagnostics deliberately never wait for another loader callback. */
        REQUIRE(pthread_join(pthread_self(), NULL) == EDEADLK);
        pthread_t thread;
        REQUIRE(!pthread_create(&thread, NULL, reason_worker, NULL));
        pthread_join(thread, NULL);
        REQUIRE(0);
    }
    if (!strcmp(argv[1], "no-report"))
        abort_with_reason(OS_REASON_TEST, 7, "no report", OS_REASON_FLAG_NO_CRASH_REPORT);
    if (!strcmp(argv[1], "bad-message"))
        CRSetCrashLogMessage((const char *)1);
    if (!strcmp(argv[1], "long-message")) {
        static char long_message[5001];
        memset(long_message, 'x', sizeof(long_message) - 1);
        CRSetCrashLogMessage(long_message);
    }
    abort();
}
