/* SPDX-License-Identifier: MIT */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>

__attribute__((constructor)) static void occupy_commpage(void) {
    const char *trace = getenv("MINE_TEST_COMMPAGE_TRACE");
    if (!trace) return;
    int fd = open(trace, O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC, 0600);
    if (fd < 0) _exit(121);
    off_t previous = lseek(fd, 0, SEEK_END);
    if (previous < 0) _exit(121);
    int occupy = previous == 0 || getenv("MINE_TEST_COMMPAGE_PERSISTENT") != NULL;
    if (occupy) {
        void *address = (void *)UINT64_C(0x00007fffffe00000);
        void *mapping = mmap(address, 4096, PROT_READ, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED_NOREPLACE, -1, 0);
        if (mapping != address && (mapping != MAP_FAILED || errno != EEXIST)) _exit(121);
    }
    if (dprintf(fd, "%ld %d\n", (long)getpid(), occupy) < 0) _exit(121);
    close(fd);
}
