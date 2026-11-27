/* SPDX-License-Identifier: MIT */
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <mine/file_abi.h>
#include <string.h>
#include <unistd.h>

extern DIR *mine_host_arm64_open_directory(const char *, int);
extern struct dirent *mine_host_arm64_read_directory(DIR *);
extern int mine_host_arm64_close_directory(DIR *);
extern long mine_host_arm64_directory_position(DIR *, int, long);
extern ssize_t mine_host_arm64_readlink(const char *, char *, size_t);
_Static_assert(sizeof(DIR) == MINE_DIRECTORY_PREFIX_SIZE &&
               sizeof(struct dirent) == sizeof(struct mine_dirent64), "Darwin directory layout");

DIR *__opendir2(const char *path, int flags) {
    if (!path || (flags & ~(DTF_HIDEW | DTF_NODUP | DTF_REWIND))) {
        errno = EINVAL;
        return NULL;
    }
    return mine_host_arm64_open_directory(path, -1);
}
DIR *opendir(const char *path) { return __opendir2(path, DTF_HIDEW | DTF_NODUP); }
DIR *fdopendir(int fd) {
    if (fd < 0) {
        errno = EBADF;
        return NULL;
    }
    return mine_host_arm64_open_directory(NULL, fd);
}
struct dirent *readdir(DIR *directory) { return mine_host_arm64_read_directory(directory); }
int readdir_r(DIR *directory, struct dirent *entry, struct dirent **result) {
    if (!entry || !result) return EINVAL;
    int previous = errno;
    errno = 0;
    struct dirent *value = readdir(directory);
    int error = errno;
    errno = previous;
    if (value) memcpy(entry, value, sizeof(*entry));
    *result = value ? entry : NULL;
    return error;
}
int closedir(DIR *directory) { return mine_host_arm64_close_directory(directory); }
void rewinddir(DIR *directory) { mine_host_arm64_directory_position(directory, 2, 0); }
long telldir(DIR *directory) { return mine_host_arm64_directory_position(directory, 0, 0); }
void seekdir(DIR *directory, long offset) { mine_host_arm64_directory_position(directory, 1, offset); }
int dirfd(DIR *directory) {
    if (directory) return directory->__dd_fd;
    errno = EBADF;
    return -1;
}
ssize_t readlink(const char *path, char *out, size_t capacity) {
    return mine_host_arm64_readlink(path, out, capacity);
}
