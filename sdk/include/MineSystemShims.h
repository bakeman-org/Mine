/* SPDX-License-Identifier: MIT -- actual nonvariadic C bridge for Swift. */
#pragma once
#include <fcntl.h>
static inline int mine_system_open(const char *path, int flags, mode_t mode) {
    return open(path, flags, mode);
}
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
static inline int mine_archive_fd_supported(int fd) {
    struct stat s;
    if (fstat(fd, &s))
        return 0;
    if (!S_ISREG(s.st_mode)) {
        errno = ENOTSUP;
        return 0;
    }
    return 1;
}
static inline int mine_archive_temporary_fd(void) {
    const char *root = getenv("TMPDIR");
    if (!root || !*root)
        root = "/tmp";
    char path[PATH_MAX];
    int n = snprintf(path, sizeof(path), "%s/mine-archive-XXXXXX", root);
    if (n < 0 || n >= (int)sizeof(path)) {
        errno = ENAMETOOLONG;
        return -1;
    }
    int fd = mkstemp(path);
    if (fd < 0)
        return -1;
    if (unlink(path)) {
        int error = errno;
        close(fd);
        errno = error;
        return -1;
    }
    return fd;
}
