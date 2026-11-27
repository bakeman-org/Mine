/* SPDX-License-Identifier: MIT */
#include <dlfcn.h>
#include <errno.h>
#include <execinfo.h>
#include <malloc/malloc.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "backtrace:%d\n", __LINE__);                                           \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
extern int backtrace_fixture(int (*)(void));
static __thread int worker_stack;
static __attribute__((noinline)) int trace_leaf(void) {
#ifdef MINE_FORCE_DWARF
    __asm__ volatile(".cfi_escape 0x2e, 0" : : : "memory");
#endif
    void *addresses[32];
    REQUIRE(!backtrace(NULL, 0) && !backtrace(NULL, -1));
    addresses[1] = (void *)0x1234;
    REQUIRE(backtrace(addresses, 1) == 1 && addresses[1] == (void *)0x1234);
    Dl_info leaf;
    REQUIRE(dladdr(addresses[0], &leaf) && leaf.dli_saddr == (void *)trace_leaf &&
            !strcmp(leaf.dli_sname, "trace_leaf"));
    int count = backtrace(addresses, 32);
    REQUIRE(count >= 4 && count < 32);
    char **symbols = backtrace_symbols(addresses, count);
    REQUIRE(symbols);
    unsigned seen = 0;
    for (int i = 0; i < count; ++i) {
        Dl_info info;
        REQUIRE(dladdr(addresses[i], &info));
        REQUIRE((char *)symbols[i] >= (char *)(symbols + count) &&
                symbols[i] + strlen(symbols[i]) < (char *)symbols + malloc_size(symbols));
        if (!strcmp(info.dli_sname, "trace_leaf"))
            seen |= 1;
        if (!strcmp(info.dli_sname, "backtrace_fixture"))
            seen |= 2;
        if (!strcmp(info.dli_sname, "trace_middle"))
            seen |= 4;
        if (!strcmp(info.dli_sname, worker_stack ? "worker" : "main"))
            seen |= 8;
        REQUIRE(strstr(symbols[i], info.dli_sname));
    }
    REQUIRE(seen == 15 && strstr(symbols[0], "trace_leaf"));
    char path[] = "/tmp/mine-backtrace-XXXXXX";
    int fd = mkstemp(path);
    REQUIRE(fd >= 0 && !unlink(path));
    backtrace_symbols_fd(addresses, count, fd);
    char text[16384];
    ssize_t bytes = pread(fd, text, sizeof(text) - 1, 0);
    REQUIRE(bytes > 0 && !close(fd));
    text[bytes] = 0;
    char *line = text;
    for (int i = 0; i < count; ++i) {
        size_t length = strlen(symbols[i]);
        REQUIRE(!strncmp(line, symbols[i], length) && line[length] == '\n');
        line += length + 1;
    }
    REQUIRE(!*line);
    free(symbols);
    backtrace_symbols_fd(addresses, 1, -1);
    REQUIRE(errno == EBADF);
    void *unknown = (void *)1;
    symbols = backtrace_symbols(&unknown, 1);
    REQUIRE(symbols && strstr(symbols[0], "???") && strstr(symbols[0], "0x0000000000000001"));
    free(symbols);
    symbols = backtrace_symbols(NULL, 0);
    REQUIRE(symbols);
    free(symbols);
    REQUIRE(!backtrace_symbols(NULL, -1) && errno == EINVAL);
    return 0;
}
static __attribute__((noinline)) int trace_middle(void) {
    int result = backtrace_fixture(trace_leaf);
    __asm__ volatile("" : "+r"(result));
    return result;
}
static void *worker(void *unused) {
    (void)unused;
    worker_stack = 1;
    return (void *)(long)trace_middle();
}
int main(void) {
    REQUIRE(!trace_middle());
    pthread_t workers[2];
    for (int i = 0; i < 2; ++i)
        REQUIRE(!pthread_create(workers + i, NULL, worker, NULL));
    for (int i = 0; i < 2; ++i)
        REQUIRE(!pthread_join(workers[i], NULL));
#ifdef MINE_FORCE_DWARF
    puts("backtrace:dwarf private-symbols cross-dylib threads bounded-output");
#else
    puts("backtrace:compact private-symbols cross-dylib threads bounded-output");
#endif
    return 0;
}
