/* SPDX-License-Identifier: MIT */
#include <sys/mount.h>
#include <sys/clonefile.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/time.h>
#include <sys/xattr.h>
#include <copyfile.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>

extern long mine_host_arm64_pathconf(const char *, int);
long pathconf(const char *path, int name) { return mine_host_arm64_pathconf(path, name); }

extern int mine_host_arm64_terminal_size(int, struct winsize *);
int ioctl(int fd, unsigned long request, ...) {
    if (getenv("MINE_TRACE_FD"))
        fprintf(stderr, "mine: arm64 ioctl(%d, 0x%lx)\n", fd, request);
    va_list args;
    va_start(args, request);
    if (request == FIOCLEX || request == FIONCLEX) {
        int flags = fcntl(fd, F_GETFD);
        if (flags < 0) { va_end(args); return -1; }
        if (request == FIOCLEX) flags |= FD_CLOEXEC;
        else flags &= ~FD_CLOEXEC;
        int result = fcntl(fd, F_SETFD, flags);
        va_end(args);
        return result;
    }
    if (request == FIONBIO) {
        int *value = va_arg(args, int *);
        va_end(args);
        if (!value) { errno = EFAULT; return -1; }
        int flags = fcntl(fd, F_GETFL);
        if (flags < 0) return -1;
        if (*value) flags |= O_NONBLOCK;
        else flags &= ~O_NONBLOCK;
        return fcntl(fd, F_SETFL, flags);
    }
    if (request == TIOCGETA) {
        struct termios *tty = va_arg(args, struct termios *);
        va_end(args);
        return tcgetattr(fd, tty);
    }
    if (request == TIOCSETA || request == TIOCSETAW || request == TIOCSETAF) {
        const struct termios *tty = va_arg(args, const struct termios *);
        va_end(args);
        const int action = request == TIOCSETA ? TCSANOW
                         : request == TIOCSETAW ? TCSADRAIN : TCSAFLUSH;
        return tcsetattr(fd, action, tty);
    }
    if (request != TIOCGWINSZ) { va_end(args); errno = ENOTTY; return -1; }
    struct winsize *size = va_arg(args, struct winsize *);
    va_end(args);
    return mine_host_arm64_terminal_size(fd, size);
}
#include <mine/file_abi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern int mine_host_arm64_access(const char *, int);
extern int mine_host_arm64_unlinkat(int, const char *, int);
extern int mine_host_arm64_chdir(const char *);
extern int mine_host_arm64_chown(const char *, uid_t, gid_t);
extern int mine_host_arm64_mkdirat(int, const char *, unsigned);
extern int mine_host_arm64_renameatx(int, const char *, int, const char *, unsigned);
extern int mine_host_arm64_chmodat(int, const char *, unsigned, int);
extern int mine_host_arm64_fchown(int, uid_t, gid_t);
extern int mine_host_arm64_link(const char *, const char *);
extern int mine_host_arm64_symlink(const char *, const char *);
extern int mine_host_arm64_statvfs(const char *, int, struct statvfs *);
extern int mine_host_arm64_statfs(const char *, struct statfs *);
extern int mine_host_arm64_fstatfs(int, struct statfs *);
extern int mine_host_arm64_flock(int, int);
extern int mine_host_arm64_utimensat(int, const char *, const struct timespec *, int);
extern char *mine_host_arm64_getcwd(char *, size_t);
extern char *mine_host_arm64_realpath(const char *, char *);
extern int mine_host_arm64_temporary(char *, int);
extern int mine_host_arm64_fcopyfile(int, int, copyfile_flags_t);
extern int mine_host_arm64_clonefile(int, const char *, int, const char *, uint32_t);
extern int mine_host_arm64_file_upload_snapshot(int, int, int, const uint64_t *, uint64_t);
extern ssize_t mine_host_arm64_getxattr(const char *, const char *, void *, size_t, uint32_t, int);
extern ssize_t mine_host_arm64_fgetxattr(int, const char *, void *, size_t, uint32_t, int);
extern ssize_t mine_host_arm64_listxattr(const char *, char *, size_t, int);
extern ssize_t mine_host_arm64_flistxattr(int, char *, size_t);
extern int mine_host_arm64_fremovexattr(int, const char *, int);
extern int mine_host_arm64_removexattr(const char *, const char *, int);
extern int mine_host_arm64_fsetxattr(int, const char *, const void *, size_t, uint32_t, int);
extern int mine_host_arm64_file_is_alias(const char *);
extern int mine_host_arm64_file_set_birth_time(const char *,const struct mine_file_time *,unsigned);
extern int mine_host_arm64_file_set_immutable(const char *,unsigned,unsigned);
extern int mine_host_arm64_file_reference_create(const char *,struct mine_file_reference *);
extern long mine_host_arm64_file_reference_path(const struct mine_file_reference *,char *,uint64_t);
extern long mine_host_arm64_read_attribute(const char *, const char *, void *, size_t, unsigned);
extern int mine_host_arm64_write_attribute(const char *, const char *, const void *, size_t, unsigned);
extern int mine_host_arm64_remove_attribute(const char *, const char *, unsigned);

_Static_assert(sizeof(struct statfs) == sizeof(struct mine_statfs), "Darwin statfs");
_Static_assert(sizeof(struct statvfs) == sizeof(struct mine_statvfs), "Darwin statvfs");

int access(const char *path, int how) { return mine_host_arm64_access(path, how); }
extern int mine_host_arm64_shm_open(const char *, int, unsigned);
extern int mine_host_arm64_shm_unlink(const char *);
int shm_open(const char *name, int flags, mode_t mode) { return mine_host_arm64_shm_open(name, flags, (unsigned)mode); }
int shm_unlink(const char *name) { return mine_host_arm64_shm_unlink(name); }
int unlinkat(int fd, const char *path, int flags) { return mine_host_arm64_unlinkat(fd, path, flags); }
int unlink(const char *path) { return unlinkat(AT_FDCWD, path, 0); }
int rmdir(const char *path) { return unlinkat(AT_FDCWD, path, AT_REMOVEDIR); }
// POSIX remove() unlinks a file, or a directory when the path is one. Try the
// file case first so the errno a caller sees describes the attempted operation.
int remove(const char *path) {
    if (!path) { errno = EFAULT; return -1; }
    if (!unlinkat(AT_FDCWD, path, 0)) return 0;
    if (errno != EPERM && errno != EISDIR) return -1;
    return unlinkat(AT_FDCWD, path, AT_REMOVEDIR);
}
int chdir(const char *path) { return mine_host_arm64_chdir(path); }
extern int mine_host_arm64_fchdir(int fd);
int fchdir(int fd) { return mine_host_arm64_fchdir(fd); }
extern int mine_host_arm64_pthread_chdir_np(const char *path);
int pthread_chdir_np(const char *path) { return mine_host_arm64_pthread_chdir_np(path); }
extern int mine_host_arm64_pthread_fchdir_np(int fd);
int pthread_fchdir_np(int fd) { return mine_host_arm64_pthread_fchdir_np(fd); }
int chown(const char *path, uid_t uid, gid_t gid) { return mine_host_arm64_chown(path, uid, gid); }
int mkdirat(int fd, const char *path, mode_t mode) { return mine_host_arm64_mkdirat(fd, path, mode); }
int mkdir(const char *path, mode_t mode) { return mkdirat(AT_FDCWD, path, mode); }
int renameatx_np(int from, const char *path, int to, const char *newPath, unsigned flags) {
    return mine_host_arm64_renameatx(from, path, to, newPath, flags);
}
int renameat(int from, const char *path, int to, const char *newPath) {
    return renameatx_np(from, path, to, newPath, 0);
}
int renamex_np(const char *from, const char *to, unsigned flags) {
    return renameatx_np(AT_FDCWD, from, AT_FDCWD, to, flags);
}
int rename(const char *from, const char *to) { return renamex_np(from, to, 0); }
int fchmodat(int fd, const char *path, mode_t mode, int flags) {
    return mine_host_arm64_chmodat(fd, path, mode, flags);
}
int chmod(const char *path, mode_t mode) { return fchmodat(AT_FDCWD, path, mode, 0); }
int lchmod(const char *path, mode_t mode) { return fchmodat(AT_FDCWD, path, mode, AT_SYMLINK_NOFOLLOW); }
int fchmod(int fd, mode_t mode) { return fchmodat(fd, NULL, mode, 0); }
int fchown(int fd, uid_t uid, gid_t gid) { return mine_host_arm64_fchown(fd, uid, gid); }
int link(const char *from, const char *to) { return mine_host_arm64_link(from, to); }
int symlink(const char *target, const char *path) { return mine_host_arm64_symlink(target, path); }
int statvfs(const char *path, struct statvfs *out) { return mine_host_arm64_statvfs(path, -1, out); }
int fstatvfs(int fd, struct statvfs *out) { return mine_host_arm64_statvfs(NULL, fd, out); }
int statfs(const char *path, struct statfs *out) { return mine_host_arm64_statfs(path, out); }
int fstatfs(int fd, struct statfs *out) { return mine_host_arm64_fstatfs(fd, out); }
int flock(int fd, int operation) { return mine_host_arm64_flock(fd, operation); }
int utimensat(int fd, const char *path, const struct timespec times[2], int flags) {
    return mine_host_arm64_utimensat(fd, path, times, flags);
}
int futimens(int fd, const struct timespec times[2]) { return utimensat(fd, NULL, times, 0); }
// Darwin's utimes uses the same setattr path with microsecond precision.
int utimes(const char *path, const struct timeval times[2]) {
    if (!times) return utimensat(AT_FDCWD, path, NULL, 0);
    struct timespec values[2] = {{times[0].tv_sec, times[0].tv_usec * 1000},
                                 {times[1].tv_sec, times[1].tv_usec * 1000}};
    if (values[0].tv_nsec < 0 || values[1].tv_nsec < 0) {
        errno = EINVAL;
        return -1;
    }
    return utimensat(AT_FDCWD, path, values, 0);
}
int futimes(int fd, const struct timeval times[2]) {
    if (!times) return utimensat(fd, NULL, NULL, 0);
    struct timespec values[2] = {{times[0].tv_sec, times[0].tv_usec * 1000},
                                 {times[1].tv_sec, times[1].tv_usec * 1000}};
    if (values[0].tv_nsec < 0 || values[1].tv_nsec < 0) {
        errno = EINVAL;
        return -1;
    }
    return utimensat(fd, NULL, values, 0);
}

char *getcwd(char *out, size_t capacity) {
    if (out) return mine_host_arm64_getcwd(out, capacity);
    // Allocate the result in the translated address space.
    size_t bytes = capacity ? capacity : PATH_MAX;
    char *buffer = malloc(bytes);
    if (!buffer) return NULL;
    if (mine_host_arm64_getcwd(buffer, bytes)) return buffer;
    int error = errno;
    free(buffer);
    errno = error;
    return NULL;
}
char *realpath(const char *path, char *out) {
    if (out) return mine_host_arm64_realpath(path, out);
    char buffer[PATH_MAX];
    return mine_host_arm64_realpath(path, buffer) ? strdup(buffer) : NULL;
}
char *mkdtemp(char *path) { return mine_host_arm64_temporary(path, 1) == 0 ? path : NULL; }
int mkstemp(char *path) { return mine_host_arm64_temporary(path, 0); }
int fcopyfile(int from, int to, copyfile_state_t state, copyfile_flags_t flags) {
    if (!state) return mine_host_arm64_fcopyfile(from, to, flags);
    errno = ENOTSUP;
    return -1;
}
int clonefile(const char *from, const char *to, uint32_t flags) {
    return clonefileat(AT_FDCWD, from, AT_FDCWD, to, flags);
}
int clonefileat(int fromfd, const char *from, int tofd, const char *to, uint32_t flags) {
    if (!from) { errno = EINVAL; return -1; }
    return mine_host_arm64_clonefile(fromfd, from, tofd, to, flags);
}
int fclonefileat(int source, int tofd, const char *to, uint32_t flags) {
    return mine_host_arm64_clonefile(source, NULL, tofd, to, flags);
}
int mine_file_upload_snapshot(int source, int destination, int staging, const uint64_t *cancel, uint64_t generation) {
    return mine_host_arm64_file_upload_snapshot(source, destination, staging, cancel, generation);
}
ssize_t getxattr(const char *path, const char *name, void *data, size_t bytes,
                 uint32_t position, int options) {
    return mine_host_arm64_getxattr(path, name, data, bytes, position, options);
}
ssize_t fgetxattr(int fd, const char *name, void *data, size_t bytes,
                  uint32_t position, int options) {
    return mine_host_arm64_fgetxattr(fd, name, data, bytes, position, options);
}
ssize_t listxattr(const char *path, char *data, size_t bytes, int options) {
    return mine_host_arm64_listxattr(path, data, bytes, options);
}
ssize_t flistxattr(int fd, char *data, size_t bytes, int options) {
    (void)options;
    return mine_host_arm64_flistxattr(fd, data, bytes);
}
int fremovexattr(int fd, const char *name, int options) {
    return mine_host_arm64_fremovexattr(fd, name, options);
}
int removexattr(const char *path, const char *name, int options) {
    return mine_host_arm64_removexattr(path, name, options);
}
int fsetxattr(int fd, const char *name, const void *data, size_t bytes, uint32_t position, int options) {
    if (fd < 0) { errno = EBADF; return -1; }
    return mine_host_arm64_fsetxattr(fd, name, data, bytes, position, options);
}
int mine_file_is_alias(const char *path) { return mine_host_arm64_file_is_alias(path); }
int mine_file_set_birth_time(const char *path,const struct mine_file_time *time,unsigned nofollow) {
    return mine_host_arm64_file_set_birth_time(path,time,nofollow);
}
int mine_file_set_immutable(const char *path,unsigned enabled,unsigned nofollow) {
    return mine_host_arm64_file_set_immutable(path,enabled,nofollow);
}
_Static_assert(sizeof(struct mine_file_reference)==32 && offsetof(struct mine_file_reference,volume)==8,
               "File reference boundary ABI");
int mine_file_reference_create(const char *path,struct mine_file_reference *out) {
    return mine_host_arm64_file_reference_create(path,out);
}
long mine_file_reference_path(const struct mine_file_reference *reference,char *out,uint64_t capacity) {
    return mine_host_arm64_file_reference_path(reference,out,capacity);
}
long mine_file_read_attribute(const char *path, const char *name, void *out, uint64_t length, unsigned nofollow) {
    return mine_host_arm64_read_attribute(path, name, out, length, nofollow);
}
int mine_file_write_attribute(const char *path, const char *name, const void *data, uint64_t length,
                              unsigned nofollow) {
    return mine_host_arm64_write_attribute(path, name, data, length, nofollow);
}
int mine_file_remove_attribute(const char *path, const char *name, unsigned nofollow) {
    return mine_host_arm64_remove_attribute(path, name, nofollow);
}
