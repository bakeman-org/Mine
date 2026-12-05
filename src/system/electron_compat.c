/* SPDX-License-Identifier: MIT
 *
 * Compatibility shims for libSystem ABI symbols that Chromium/Electron (and
 * similar modern macOS binaries) import but that Mine's source-built runtime
 * does not yet define. Real implementations are provided where a host/guest
 * primitive already exists; the rest are safe stubs so binding succeeds and
 * the guest can run. Behaviour is refined iteratively as runtime failures
 * identify which stubs are exercised on the launch path.
 */
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/uio.h>
#include <sched.h>
#include <stdio.h>

/* --- helpers already exported elsewhere in libSystem --- */
extern void arc4random_buf(void *, size_t);
extern char *mach_error_string(int);
extern const void *dyld_image_header_containing_address(const void *);
extern int kill(int, int);
extern pid_t getpid(void);
extern ssize_t pread(int, void *, size_t, off_t);
extern ssize_t pwrite(int, const void *, size_t, off_t);
extern int access(const char *, int);
extern int link(const char *, const char *);
extern ssize_t readlink(const char *, char *, size_t);
extern void abort(void);

/* ---- CommonCrypto ---- */
int CCRandomGenerateBytes(void *bytes, size_t length) {
    arc4random_buf(bytes, length);
    return 0; /* kCCSuccess */
}

/* ---- OS spin/lock helpers ---- */
/* __ulock_wait/__ulock_wake back the low-level unfair-lock ABI. Without a
 * shared futex primitive we busy-wait politely; holders release promptly so
 * this converges in practice. */
int __ulock_wait(uint32_t op, void *addr, uint64_t value, uint32_t flags) {
    (void)op; (void)flags;
    volatile uint32_t *p = (volatile uint32_t *)addr;
    for (long spins = 0; *p == (uint32_t)value; ++spins) {
        if (spins == 1000) { sched_yield(); spins = 0; }
    }
    return 0;
}
int __ulock_wake(uint32_t op, void *addr, uint32_t wake_count) {
    (void)op; (void)addr; (void)wake_count;
    return 0;
}

/* ---- dyld private API ---- */
const void *_dyld_get_image_header_containing_address(const void *address) {
    return dyld_image_header_containing_address(address);
}

/* ---- mach_error ---- */
const char *mach_error(int code) {
    return mach_error_string(code);
}

/* ---- sandbox ---- */
int SANDBOX_CHECK_NO_REPORT(void) { return 1; }
int sandbox_check_by_audit_token(const void *token, const char *operation,
                                 uint64_t filter, ...) {
    (void)token; (void)operation; (void)filter;
    return 1; /* permitted: guests run without a seatbelt */
}
int sandbox_init_with_parameters(const char *profile, uint64_t flags,
                                 const char *const parameters[], int *errorcode) {
    (void)profile; (void)flags; (void)parameters;
    if (errorcode) *errorcode = 0;
    return 0; /* pretend sandboxing initialized successfully */
}

/* ---- pthread np ---- */
int pthread_jit_write_protect_np(int enabled) {
    (void)enabled;
    return 0; /* W^X JIT protection is a no-op; success keeps V8 JIT alive */
}
int pthread_mutexattr_setpolicy_np(void *attr, int policy) {
    (void)attr; (void)policy;
    return 0;
}
int pthread_stack_frame_decode_np(uint64_t pc, void *frame_info, void *image_offset,
                                  void *image_info) {
    (void)pc; (void)frame_info; (void)image_offset; (void)image_info;
    return -1;
}

/* ---- pthread + process identification approximations ---- */
pid_t getpgrp(void) { return getpid(); }
pid_t getsid(pid_t pid) { (void)pid; return getpid(); }
int killpg(int pgrp, int sig) { return kill(-pgrp, sig); }
void sync(void) { /* no-op */ }

/* ---- password database iteration ---- */
void setpwent(void) {}
void endpwent(void) {}
void *getpwent(void) { return NULL; }

/* ---- 48-bit random ---- */
static unsigned short mine_rand48_state[3] = {0, 0, 0};
static unsigned short mine_rand48_mult[3] = {0xe66d, 0xdeec, 0x0005};
static unsigned short mine_rand48_add = 0x000b;
static void mine_rand48_step(unsigned short x[3]) {
    uint64_t acc = (uint64_t)x[0] | ((uint64_t)x[1] << 16) | ((uint64_t)x[2] << 32);
    uint64_t mult = (uint64_t)mine_rand48_mult[0] |
                    ((uint64_t)mine_rand48_mult[1] << 16) |
                    ((uint64_t)mine_rand48_mult[2] << 32);
    acc = acc * mult + mine_rand48_add;
    acc &= 0xFFFFFFFFFFFFull;
    x[0] = (unsigned short)acc;
    x[1] = (unsigned short)(acc >> 16);
    x[2] = (unsigned short)(acc >> 32);
}
void srand48(long seed) {
    unsigned short s[3] = {(unsigned short)seed, (unsigned short)(seed >> 16),
                          (unsigned short)((uint64_t)seed >> 32)};
    mine_rand48_state[0] = s[0];
    mine_rand48_state[1] = s[1];
    mine_rand48_state[2] = s[2] & 0x33ff;
}
long mrand48(void) {
    mine_rand48_step(mine_rand48_state);
    return (long)(((uint32_t)mine_rand48_state[2] << 16) |
                  (uint32_t)mine_rand48_state[1]) << 16 >> 16;
}

/* ---- rand_r ---- */
int rand_r(unsigned int *seed) {
    unsigned int s = *seed;
    s = s * 1103515245u + 12345u;
    *seed = s;
    return (int)((s >> 16) & 0x7fff);
}

/* ---- string/signal helpers ---- */
char *strsignal(int sig) {
    static char buf[32];
    const char *base = "Signal";
    (void)sig;
    /* Minimal: do not pull in the full strerror table. */
    snprintf(buf, sizeof(buf), "%s %d", base, sig);
    return buf;
}

/* ---- C11 memset_s ---- */
int memset_s(void *s, size_t smax, int c, size_t n) {
    if (!s) { errno = EINVAL; return -1; }
    if (n > smax) {
        volatile unsigned char *p = (volatile unsigned char *)s;
        for (size_t i = 0; i < smax; ++i) p[i] = (unsigned char)c;
        errno = EINVAL;
        return -1;
    }
    volatile unsigned char *p = (volatile unsigned char *)s;
    for (size_t i = 0; i < n; ++i) p[i] = (unsigned char)c;
    return 0;
}

/* ---- scattered IO ---- */
ssize_t preadv(int fd, const struct iovec *iov, int iovcnt, off_t offset) {
    ssize_t total = 0;
    for (int i = 0; i < iovcnt; ++i) {
        ssize_t n = pread(fd, iov[i].iov_base, iov[i].iov_len, offset + total);
        if (n < 0) return total ? total : n;
        total += n;
        if ((size_t)n < iov[i].iov_len) break;
    }
    return total;
}
ssize_t pwritev(int fd, const struct iovec *iov, int iovcnt, off_t offset) {
    ssize_t total = 0;
    for (int i = 0; i < iovcnt; ++i) {
        ssize_t n = pwrite(fd, iov[i].iov_base, iov[i].iov_len, offset + total);
        if (n < 0) return total ? total : n;
        total += n;
        if ((size_t)n < iov[i].iov_len) break;
    }
    return total;
}

/* ---- *at variants: handle the common AT_FDCWD case ---- */
int faccessat(int dirfd, const char *path, int mode, int flags) {
    (void)dirfd; (void)flags;
    return access(path, mode);
}
int linkat(int olddirfd, const char *oldpath, int newdirfd, const char *newpath, int flags) {
    (void)olddirfd; (void)newdirfd; (void)flags;
    return link(oldpath, newpath);
}
ssize_t readlinkat(int dirfd, const char *path, char *buf, size_t bufsiz) {
    (void)dirfd;
    return readlink(path, buf, bufsiz);
}

/* ---- syscall / csr / codesign / chflags / acl / proc / task: stubs ---- */
int __mac_syscall(int call, int argc, ...) {
    (void)call; (void)argc;
    errno = ENOSYS;
    return -1;
}
int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize) {
    (void)pid; (void)ops; (void)useraddr; (void)usersize;
    errno = ENOTSUP;
    return -1;
}
int csr_get_active_config(void) { return 0; }
int chflags(const char *path, unsigned int flags) {
    (void)path; (void)flags; errno = ENOTSUP; return -1;
}
int fchflags(int fd, unsigned int flags) {
    (void)fd; (void)flags; errno = ENOTSUP; return -1;
}
int lchflags(const char *path, unsigned int flags) {
    (void)path; (void)flags; errno = ENOTSUP; return -1;
}
int chroot(const char *path) { (void)path; errno = ENOSYS; return -1; }
int mincore(void *addr, size_t length, unsigned char *vec) {
    (void)addr; (void)length; (void)vec; errno = ENOSYS; return -1;
}
int mknod(const char *path, mode_t mode, dev_t dev) {
    (void)path; (void)mode; (void)dev; errno = ENOSYS; return -1;
}
int mkfifo(const char *path, mode_t mode) {
    (void)path; (void)mode; errno = ENOSYS; return -1;
}
char *ttyname(int fildes);
extern int mine_host_pty_name(int, char *, size_t);
extern int mine_host_ttyname_r(int, char *, size_t);
char *ptsname_r(int fd, char *buffer, size_t length) {
    if (!buffer || !length) { errno = EINVAL; return NULL; }
    return mine_host_pty_name(fd, buffer, length) ? NULL : buffer;
}
int mknodat(int fd, const char *path, mode_t mode, dev_t dev) {
    (void)fd; (void)path; (void)mode; (void)dev; errno = ENOSYS; return -1;
}
int mkfifoat(int fd, const char *path, mode_t mode) {
    (void)fd; (void)path; (void)mode; errno = ENOSYS; return -1;
}
int lutimes(const char *path, const void *times) {
    (void)path; (void)times; errno = ENOSYS; return -1;
}
extern int mine_host_setattrlist(const char *, int, const void *, const void *, size_t, unsigned int);
int setattrlist(const char *path, const void *attrList, void *attrBuf,
                size_t attrBufSize, unsigned long options) {
    return mine_host_setattrlist(path, -1, attrList, attrBuf, attrBufSize,
                                 (unsigned int)options);
}
int fsetattrlist(int fd, const void *attrList, void *attrBuf,
                 size_t attrBufSize, unsigned int options) {
    return mine_host_setattrlist(NULL, fd, attrList, attrBuf, attrBufSize, options);
}
void change_fdguard_np(int fd, const void *fdguard, void *oldfdguard, uint32_t flags) {
    (void)fd; (void)fdguard; (void)oldfdguard; (void)flags;
}
int guarded_close_np(int fd, const void *guard) { (void)fd; (void)guard; return close(fd); }

/* acl_* : treat as unavailable */
void *acl_copy_ext(void *acl, size_t *size, int mode) {
    (void)acl; (void)size; (void)mode; errno = ENOTSUP; return NULL;
}
int acl_get_entry(void *acl, int entry_id, void *entry_p) {
    (void)acl; (void)entry_id; (void)entry_p; errno = EINVAL; return -1;
}
void *acl_get_fd(int fd) { (void)fd; errno = ENOTSUP; return NULL; }
void *acl_get_fd_np(int fd, int type) { (void)fd; (void)type; errno = ENOTSUP; return NULL; }
ssize_t acl_size(void *acl) { (void)acl; errno = EINVAL; return -1; }
int acl_valid(void *acl) { (void)acl; errno = EINVAL; return -1; }

/* terminal */
int tcflush(int fd, int queue_selector) { (void)fd; (void)queue_selector; return 0; }
int tcdrain(int fd) { (void)fd; return 0; }
int tcgetpgrp(int fd) { (void)fd; return (int)getpid(); }

/* pty */
extern int mine_host_pty_open(int);
extern int mine_host_pty_name(int, char *, size_t);
int posix_openpt(int flags) { return mine_host_pty_open(flags); }
/* Linux devpts hands out an already-unlocked slave, so both are no-ops. */
int grantpt(int fildes) { (void)fildes; return 0; }
int unlockpt(int fildes) { (void)fildes; return 0; }
char *ptsname(int fildes) {
    static char buffer[64];
    return mine_host_pty_name(fildes, buffer, sizeof(buffer)) ? NULL : buffer;
}
char *ttyname(int fildes) {
    static char buffer[4096];
    if (mine_host_ttyname_r(fildes, buffer, sizeof(buffer))) return NULL;
    return buffer;
}
int openpty(int *amaster, int *aslave, char *name, const void *termp, const void *winp) {
    (void)amaster; (void)aslave; (void)name; (void)termp; (void)winp;
    errno = ENOSYS; return -1;
}
pid_t login_tty(int fd) { (void)fd; errno = ENOSYS; return -1; }
pid_t forkpty(int *amaster, char *name, const void *termp, const void *winp) {
    (void)amaster; (void)name; (void)termp; (void)winp;
    errno = ENOSYS; return -1;
}

/* network extensions */
int connectx(int sd, const void *endpoints, size_t nendpoints, const void *ifscope,
             uint32_t flags, const void *ssrc, const void *pdst, void *connid, void *unused) {
    (void)sd; (void)endpoints; (void)nendpoints; (void)ifscope; (void)flags;
    (void)ssrc; (void)pdst; (void)connid; (void)unused;
    errno = ENOTSUP; return -1;
}
int disconnectx(int fd, uint32_t flags) { (void)fd; (void)flags; return 0; }
int getdomainname(char *name, int namelen) {
    if (name && namelen > 0) name[0] = '\0';
    return 0;
}
int getpeereid(int s, uid_t *euid, gid_t *egid) {
    (void)s; (void)euid; (void)egid; errno = ENOTSUP; return -1;
}
int getgrouplist(const char *name, gid_t basegid, gid_t *groups, int *ngroups) {
    (void)name; (void)basegid; (void)groups;
    if (ngroups) *ngroups = 0;
    return -1;
}

void mstats(void) {}

/* spawn */
int posix_spawn_file_actions_addchdir_np(void *file_actions, const char *path) {
    (void)file_actions; (void)path;
    return 0; /* no-op: accept the request */
}
int responsibility_spawnattrs_setdisclaim(void *attrp, int disclaim) {
    (void)attrp; (void)disclaim; return 0;
}
int responsibility_get_pid_responsible_for_pid(pid_t pid) { (void)pid; return -1; }

/* proc_info stubs */
int proc_get_wakemon_params(pid_t pid, int *flags, int *usecs) {
    (void)pid; (void)flags; (void)usecs; return -1;
}
int proc_listpgrppids(pid_t pgrp, void *buffer, int buffersize) {
    (void)pgrp; (void)buffer; (void)buffersize; errno = ENOTSUP; return -1;
}
int proc_pid_rusage(pid_t pid, int flavor, void *buffer) {
    (void)pid; (void)flavor; (void)buffer; errno = ENOTSUP; return -1;
}
int proc_pidfdinfo(pid_t pid, int fd, int flavor, void *buffer, int buffersize) {
    (void)pid; (void)fd; (void)flavor; (void)buffer; (void)buffersize;
    errno = ENOTSUP; return -1;
}
int proc_signal_with_audittoken(pid_t pid, int sig, const void *audit_token) {
    (void)audit_token;
    return kill(pid, sig);
}

/* ---- mach host / task / thread / vm: KERN_FAILURE unless trivial ---- */
#define MINE_KERN_SUCCESS 0
#define MINE_KERN_FAILURE 5
typedef uint32_t mach_port_t;

mach_port_t host_get_clock_service(mach_port_t host, int clock_id, mach_port_t *clock) {
    (void)host; (void)clock_id; (void)clock;
    return MINE_KERN_FAILURE;
}
int clock_get_time(mach_port_t clock, void *cur_time) {
    (void)clock; (void)cur_time;
    return MINE_KERN_FAILURE;
}
int mach_port_set_attributes(mach_port_t task, mach_port_t name, int flavor,
                             const void *attributes, unsigned int count) {
    (void)task; (void)name; (void)flavor; (void)attributes; (void)count;
    return MINE_KERN_FAILURE;
}
int task_for_pid(mach_port_t parent, pid_t pid, mach_port_t *task) {
    (void)parent; (void)pid; (void)task;
    return MINE_KERN_FAILURE;
}
int task_identity_token_get_task_port(mach_port_t task, const void *token, mach_port_t *result) {
    (void)task; (void)token; (void)result;
    return MINE_KERN_FAILURE;
}
int task_policy_set(mach_port_t task, int policy, void *policy_info, int count) {
    (void)task; (void)policy; (void)policy_info; (void)count;
    return MINE_KERN_FAILURE;
}
int task_policy_get(mach_port_t task, int policy, void *policy_info, int *count, int *get_default) {
    (void)task; (void)policy; (void)policy_info; (void)count; (void)get_default;
    return MINE_KERN_FAILURE;
}
int thread_set_state(mach_port_t thread, int flavor, void *new_state, unsigned int count) {
    (void)thread; (void)flavor; (void)new_state; (void)count;
    return MINE_KERN_FAILURE;
}
int thread_abort_safely(mach_port_t thread) { (void)thread; return MINE_KERN_FAILURE; }
int thread_get_register_pointer_values(mach_port_t thread, const unsigned int *flavors,
                                       unsigned int count, void *values) {
    (void)thread; (void)flavors; (void)count; (void)values;
    return MINE_KERN_FAILURE;
}
int vm_read_overwrite(mach_port_t vm_task, uint64_t address, size_t size,
                      void *data, size_t *data_size) {
    (void)vm_task; (void)address; (void)size; (void)data; (void)data_size;
    return MINE_KERN_FAILURE;
}
int fileport_makeport(int fd, mach_port_t *port) {
    (void)fd; (void)port; return MINE_KERN_FAILURE;
}
int fileport_makefd(mach_port_t port) { (void)port; errno = ENOTSUP; return -1; }

/* ---- instruction cache (x86 is coherent) ---- */
void sys_icache_invalidate(void *start, size_t len) {
    (void)start; (void)len;
}

/* ---- fts (64-bit inode ABI): minimal no-op stubs ---- */
void *mine_fts_open_inode64(char * const *path_argv, int options,
                            int (*compar)(void)) __asm("_fts_open$INODE64");
void *mine_fts_open_inode64(char * const *path_argv, int options,
                            int (*compar)(void)) {
    (void)path_argv; (void)options; (void)compar;
    errno = ENOTSUP;
    return NULL;
}
void *mine_fts_read_inode64(void *ftsp) __asm("_fts_read$INODE64");
void *mine_fts_read_inode64(void *ftsp) { (void)ftsp; return NULL; }
int mine_fts_set_inode64(void *ftsp, void *f, int options) __asm("_fts_set$INODE64");
int mine_fts_set_inode64(void *ftsp, void *f, int options) {
    (void)ftsp; (void)f; (void)options; return 0;
}
void mine_fts_close_inode64(void *ftsp) __asm("_fts_close$INODE64");
void mine_fts_close_inode64(void *ftsp) { (void)ftsp; }
