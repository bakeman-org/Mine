/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>

/* The zlib public ABI uses unsigned long for both buffer-length arguments. */
extern int uncompress2(unsigned char *, unsigned long *, const unsigned char *, unsigned long *);
static inline int mine_archive_zlib_decode(uint8_t *output, size_t output_size,
                                          const uint8_t *input, size_t input_size) {
    unsigned long produced = output_size, consumed = input_size;
    return uncompress2(output, &produced, input, &consumed) == 0 &&
           produced == output_size && consumed == input_size;
}

static inline int mine_archive_open_root(const char *path) {
    return open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
}

static inline int mine_archive_open_entry(int root, const char *path, int directory) {
    if (!path || path[0] == '/' || !path[0]) {
        errno = EINVAL;
        return -1;
    }
    char *copy = strdup(path);
    if (!copy)
        return -1;
    int current = dup(root);
    char *component = copy;
    while (current >= 0 && component) {
        char *next = strchr(component, '/');
        if (next)
            *next++ = 0;
        if (!strcmp(component, "..")) {
            errno = EINVAL;
            break;
        }
        if (component[0] && strcmp(component, ".")) {
            int child;
            if (next || directory == 1) {
                if (mkdirat(current, component, 0700) && errno != EEXIST)
                    break;
                child = openat(current, component, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
            } else {
                int flags = directory == 2 ? O_RDONLY : O_WRONLY | O_CREAT | O_TRUNC;
                child = openat(current, component, flags | O_CLOEXEC | O_NOFOLLOW, 0600);
            }
            int error = errno;
            close(current);
            current = child;
            errno = error;
            if (current < 0)
                break;
        }
        component = next;
    }
    int error = errno;
    if (component && current >= 0) {
        close(current);
        current = -1;
    }
    free(copy);
    errno = error;
    return current;
}

static inline int mine_archive_set_attributes(int fd, uint16_t mode, int64_t uid, int64_t gid,
                                              int64_t seconds, int64_t nanos, int have_time,
                                              int ignore_permission) {
    if ((uid >= 0 || gid >= 0) && fchown(fd, (uid_t)uid, (gid_t)gid) &&
        !(ignore_permission && errno == EPERM))
        return -1;
    if (fchmod(fd, mode & 07777) && !(ignore_permission && errno == EPERM))
        return -1;
    if (have_time) {
        struct stat previous;
        if (fstat(fd, &previous))
            return -1;
        struct timespec times[2] = {previous.st_atimespec, {seconds, nanos}};
        if (futimens(fd, times) && !(ignore_permission && errno == EPERM))
            return -1;
    }
    return 0;
}
