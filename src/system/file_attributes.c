/* SPDX-License-Identifier: MIT */
#include <fcntl.h>
#include <sys/attr.h>
#include <sys/fsgetpath.h>
#include <unistd.h>

#if defined(__arm64__)
#define mine_host_getattrlist mine_host_arm64_getattrlist
#define mine_host_getattrlistbulk mine_host_arm64_getattrlistbulk
#define mine_host_fsgetpath mine_host_arm64_fsgetpath
#define mine_host_fpathconf mine_host_arm64_fpathconf
#endif
extern int mine_host_getattrlist(int, const char *, const struct attrlist *, void *, size_t, uint64_t);
extern int mine_host_getattrlistbulk(int, const struct attrlist *, void *, size_t, uint64_t);
extern ssize_t mine_host_fsgetpath(char *, size_t, const void *, uint64_t);
extern long mine_host_fpathconf(int, int);

int getattrlist(const char *path, void *attrs, void *buffer, size_t size, unsigned long options) {
    return mine_host_getattrlist(AT_FDCWD, path, attrs, buffer, size, options);
}
int getattrlistat(int directory, const char *path, void *attrs, void *buffer, size_t size,
                  unsigned long options) {
    return mine_host_getattrlist(directory, path, attrs, buffer, size, options);
}
int fgetattrlist(int fd, void *attrs, void *buffer, size_t size, unsigned long options) {
    return mine_host_getattrlist(fd, NULL, attrs, buffer, size, options);
}
int getattrlistbulk(int fd, void *attrs, void *buffer, size_t size, uint64_t options) {
    return mine_host_getattrlistbulk(fd, attrs, buffer, size, options);
}
ssize_t fsgetpath(char *buffer, size_t size, fsid_t *fs, uint64_t inode) {
    return mine_host_fsgetpath(buffer, size, fs, inode);
}
long fpathconf(int fd, int name) { return mine_host_fpathconf(fd, name); }
