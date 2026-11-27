/* SPDX-License-Identifier: MIT -- real process-limit enforcement, isolated by launcher. */
#include <sys/resource.h>
#include <sys/syscall.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr,"resource-limits:%d errno=%d\n",__LINE__,errno); return 1; } ++checks; } while (0)
int main(int argc, char **argv) {
    int checks = 0;
    _Static_assert(sizeof(struct rlimit) == 16 && sizeof(rlim_t) == 8, "Darwin rlimit ABI");
    CHECK(argc == 3);
    struct rlimit original, value;
    errno = 123;
    CHECK(getrlimit(RLIMIT_NOFILE, &original) == 0 && errno == 123);
    CHECK(original.rlim_cur == strtoull(argv[1], NULL, 10));
    CHECK(original.rlim_max == strtoull(argv[2], NULL, 10));
    for (int resource = 0; resource < RLIM_NLIMITS; ++resource) {
        CHECK(getrlimit(resource, &value) == 0);
        CHECK(value.rlim_cur <= value.rlim_max && value.rlim_max <= RLIM_INFINITY);
    }
    CHECK(getrlimit(RLIMIT_NOFILE | _RLIMIT_POSIX_FLAG, &value) == 0);
    CHECK(value.rlim_cur == original.rlim_cur && value.rlim_max == original.rlim_max);
    CHECK(syscall(SYS_getrlimit, RLIMIT_NOFILE, &value) == 0);
    CHECK(value.rlim_cur == original.rlim_cur && value.rlim_max == original.rlim_max);
    CHECK(getrlimit(-1, &value) == -1 && errno == EINVAL);
    CHECK(getrlimit(RLIM_NLIMITS, &value) == -1 && errno == EINVAL);
    CHECK(getrlimit(RLIMIT_NOFILE, NULL) == -1 && errno == EFAULT);
    CHECK(getrlimit(RLIMIT_NOFILE, (struct rlimit *)1) == -1 && errno == EFAULT);
    CHECK(setrlimit(RLIMIT_NOFILE, NULL) == -1 && errno == EFAULT);
    CHECK(setrlimit(RLIMIT_NOFILE, (const struct rlimit *)1) == -1 && errno == EFAULT);
    value = (struct rlimit){1, 0};
    CHECK(setrlimit(RLIMIT_NOFILE, &value) == -1 && errno == EINVAL);
    CHECK(original.rlim_cur >= 32);
    value = original;
    value.rlim_cur = 32;
    CHECK(setrlimit(RLIMIT_NOFILE, &value) == 0);
    CHECK(getrlimit(RLIMIT_NOFILE, &value) == 0 && value.rlim_cur == 32);
    // A table-only implementation would let all 64 real opens succeed.
    int descriptors[64], count = 0;
    while (count < 64) {
        int fd = open("/dev/null", O_RDONLY);
        if (fd < 0) break;
        descriptors[count++] = fd;
    }
    int open_error = errno;
    while (count) close(descriptors[--count]);
    CHECK(open_error == EMFILE);
    CHECK(syscall(SYS_setrlimit, RLIMIT_NOFILE, &original) == 0);
    CHECK(getrlimit(RLIMIT_NOFILE, &value) == 0 && value.rlim_cur == original.rlim_cur);
    CHECK(getrlimit(RLIMIT_CPU, &value) == 0);
    CHECK(setrlimit(RLIMIT_CPU, &value) == 0); // Includes Linux/Darwin infinity conversion.
    printf("resource-limits:%d checks; real NOFILE enforcement and restore\n", checks);
    return 0;
}
