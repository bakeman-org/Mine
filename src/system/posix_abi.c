/* SPDX-License-Identifier: MIT -- additional Darwin libSystem ABI used by original apps. */
#include <errno.h>
#include <libproc.h>
#include <mach-o/arch.h>
#include <mine/guest_identity.h>
#include <mach/exception.h>
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <mach/mach_vm.h>
#include <mach/task.h>
#include <mach/thread_act.h>
#include <pthread.h>
#include <servers/bootstrap.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/times.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <utime.h>
#include <uuid/uuid.h>
#include <wchar.h>

extern void mine_host_random_buf(void *, size_t);
extern pid_t mine_host_fork(void);
extern pid_t mine_host_vfork(void);
extern int mine_host_atfork(void (*)(void), void (*)(void), void (*)(void));
extern int mine_host_execve(const char *, char *const[], char *const[]);
extern int mine_host_execvp(const char *, char *const[]);
extern int mine_host_setpgid(pid_t, pid_t);
extern int mine_host_setsid(void);
extern int mine_host_getrusage(int, struct rusage *);
extern int mine_host_proc_pidinfo(int, int, uint64_t, void *, int);
extern int mine_host_proc_pidpath(int, void *, uint32_t);
extern int mine_host_proc_listpids(uint32_t, uint32_t, void *, int);
extern int mine_host_gethostuuid(unsigned char[16]);
extern int mine_host_socketpair(int, int, int, int[2]);
extern int mine_host_madvise(void *, size_t, int);
extern int mine_host_mlock(const void *, size_t, int);
extern int mine_host_statfs(const char *, struct statfs *);
extern int mine_host_getmntinfo(struct statfs *, int);
extern int mine_host_unmount(const char *, int);
extern pid_t mine_host_waitpid(pid_t, int *, int);
extern pid_t mine_host_getpid(void);
_Static_assert(sizeof(struct timeval) == 16 && sizeof(((struct timeval *)0)->tv_usec) == 4,
               "Darwin timeval");
_Static_assert(sizeof(struct rusage) == 144, "Darwin rusage");

int getentropy(void *buffer, size_t length) {
    if (!buffer && length) {
        errno = EFAULT;
        return -1;
    }
    if (length > 256) {
        errno = EIO;
        return -1;
    }
    if (length)
        mine_host_random_buf(buffer, length);
    return 0;
}

int gethostuuid(uuid_t id, const struct timespec *wait) {
    (void)wait;
    if (!id) {
        errno = EINVAL;
        return -1;
    }
    return mine_host_gethostuuid(id);
}
void uuid_clear(uuid_t id) {
    if (id)
        memset(id, 0, 16);
}
void uuid_copy(uuid_t dst, const uuid_t src) {
    if (dst && src)
        memcpy(dst, src, 16);
}
int uuid_compare(const uuid_t a, const uuid_t b) {
    if (!a || !b)
        return a ? 1 : b ? -1 : 0;
    return memcmp(a, b, 16);
}
int uuid_is_null(const uuid_t id) {
    static const unsigned char zero[16];
    return !id || memcmp(id, zero, 16) == 0;
}
void uuid_generate_random(uuid_t id) {
    if (!id)
        return;
    mine_host_random_buf(id, 16);
    id[6] = (unsigned char)((id[6] & 0x0f) | 0x40);
    id[8] = (unsigned char)((id[8] & 0x3f) | 0x80);
}
void uuid_generate(uuid_t id) { uuid_generate_random(id); }
void uuid_generate_time(uuid_t id) { uuid_generate_random(id); }
static int hex_nibble(int c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}
int uuid_parse(const char *text, uuid_t id) {
    static const unsigned skip[] = {8, 13, 18, 23};
    if (!text || !id || strlen(text) != 36)
        return -1;
    unsigned byte = 0;
    for (unsigned i = 0; text[i]; ++i) {
        unsigned s;
        for (s = 0; s < 4 && skip[s] != i; ++s) {}
        if (s < 4) {
            if (text[i] != '-')
                return -1;
            continue;
        }
        int hi = hex_nibble(text[i]), lo = hex_nibble(text[i + 1]);
        if (hi < 0 || lo < 0)
            return -1;
        id[byte++] = (unsigned char)((hi << 4) | lo);
        ++i;
    }
    return byte == 16 ? 0 : -1;
}
static void uuid_format(const uuid_t id, char *out, const char *digits) {
    unsigned o = 0, b = 0;
    for (unsigned i = 0; i < 16; ++i) {
        if (i == 4 || i == 6 || i == 8 || i == 10)
            out[o++] = '-';
        out[o++] = digits[id[b] >> 4];
        out[o++] = digits[id[b] & 15];
        ++b;
    }
    out[o] = 0;
}
void uuid_unparse_lower(const uuid_t id, char *out) {
    if (id && out)
        uuid_format(id, out, "0123456789abcdef");
}
void uuid_unparse_upper(const uuid_t id, char *out) {
    if (id && out)
        uuid_format(id, out, "0123456789ABCDEF");
}
void uuid_unparse(const uuid_t id, char *out) { uuid_unparse_lower(id, out); }

int confstr(int name, char *buffer, size_t length) {
    const char *value = NULL;
    switch (name) {
    case _CS_PATH:
        value = "/usr/bin:/bin:/usr/sbin:/sbin";
        break;
    case _CS_DARWIN_USER_TEMP_DIR:
        value = getenv("TMPDIR");
        if (!value || !*value)
            value = "/tmp/";
        break;
    case _CS_DARWIN_USER_CACHE_DIR:
        value = getenv("XDG_CACHE_HOME");
        if (!value || !*value)
            value = "/tmp/";
        break;
    default:
        errno = EINVAL;
        return 0;
    }
    size_t needed = strlen(value) + 1;
    if (buffer && length) {
        size_t copy = needed < length ? needed : length;
        memcpy(buffer, value, copy);
        buffer[copy - 1] = 0;
    }
    return (int)needed;
}

pid_t fork(void) {
    return mine_host_fork();
}
pid_t vfork(void) {
    return mine_host_vfork();
}
int pthread_atfork(void (*prepare)(void), void (*parent)(void), void (*child)(void)) {
    return mine_host_atfork(prepare, parent, child);
}
int execve(const char *path, char *const argv[], char *const envp[]) {
    return mine_host_execve(path, argv, envp);
}
int execv(const char *path, char *const argv[]) {
    return execve(path, argv, environ);
}
int execvp(const char *file, char *const argv[]) {
    return mine_host_execvp(file, argv);
}

// The exec family must remain usable after a multithreaded fork.
static int exec_list(const char *path, const char *first, va_list args,
                     int search, int explicit_environment) {
    va_list count_args;
    va_copy(count_args, args);
    size_t count = first != NULL;
    if (first)
        while (va_arg(count_args, const char *)) {
            if (++count == 65536) {
                va_end(count_args);
                errno = E2BIG;
                return -1;
            }
        }
    va_end(count_args);
    char *argv[count + 1];
    if (first) {
        argv[0] = (char *)first;
        for (size_t index = 1; index <= count; ++index)
            argv[index] = va_arg(args, char *);
    } else
        argv[0] = NULL;
    char *const *envp = explicit_environment ? va_arg(args, char *const *) : environ;
    return search ? execvp(path, argv) : execve(path, argv, envp);
}

#define EXEC_LIST(name, search, envp) \
int name(const char *path, const char *first, ...) { \
    va_list args; \
    va_start(args, first); \
    int result = exec_list(path, first, args, search, envp); \
    va_end(args); \
    return result; \
}
EXEC_LIST(execl, 0, 0)
EXEC_LIST(execlp, 1, 0)
EXEC_LIST(execle, 0, 1)
#undef EXEC_LIST
int setpgid(pid_t pid, pid_t pgid) {
    return mine_host_setpgid(pid, pgid);
}
pid_t setsid(void) {
    return mine_host_setsid();
}
int getrusage(int who, struct rusage *usage) {
    return mine_host_getrusage(who, usage);
}

clock_t times(struct tms *buffer) {
    struct rusage self, children;
    if (getrusage(RUSAGE_SELF, &self) || getrusage(RUSAGE_CHILDREN, &children))
        return (clock_t)-1;
    if (buffer) {
        buffer->tms_utime = (clock_t)self.ru_utime.tv_sec * CLOCKS_PER_SEC + (clock_t)self.ru_utime.tv_usec;
        buffer->tms_stime = (clock_t)self.ru_stime.tv_sec * CLOCKS_PER_SEC + (clock_t)self.ru_stime.tv_usec;
        buffer->tms_cutime =
            (clock_t)children.ru_utime.tv_sec * CLOCKS_PER_SEC + (clock_t)children.ru_utime.tv_usec;
        buffer->tms_cstime =
            (clock_t)children.ru_stime.tv_sec * CLOCKS_PER_SEC + (clock_t)children.ru_stime.tv_usec;
    }
    struct timeval now;
    if (gettimeofday(&now, NULL))
        return (clock_t)-1;
    return (clock_t)now.tv_sec * CLOCKS_PER_SEC + (clock_t)now.tv_usec;
}

int utime(const char *path, const struct utimbuf *times) {
    if (!times)
        return utimes(path, NULL);
    struct timeval values[2] = {{times->actime, 0}, {times->modtime, 0}};
    return utimes(path, values);
}

pid_t wait4(pid_t pid, int *status, int options, struct rusage *usage) {
    pid_t result = mine_host_waitpid(pid, status, options);
    if (result > 0 && usage && getrusage(RUSAGE_CHILDREN, usage))
        return -1;
    return result;
}

int proc_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int buffersize) {
    return mine_host_proc_pidinfo(pid, flavor, arg, buffer, buffersize);
}
int proc_pidpath(int pid, void *buffer, uint32_t buffersize) {
    return mine_host_proc_pidpath(pid, buffer, buffersize);
}
int proc_listpids(uint32_t type, uint32_t typeinfo, void *buffer, int buffersize) {
    return mine_host_proc_listpids(type, typeinfo, buffer, buffersize);
}
int proc_listallpids(void *buffer, int buffersize) {
    return proc_listpids(PROC_ALL_PIDS, 0, buffer, buffersize) / (int)sizeof(pid_t);
}

int socketpair(int domain, int type, int protocol, int sockets[2]) {
    return mine_host_socketpair(domain, type, protocol, sockets);
}

int madvise(void *address, size_t length, int advice) {
    return mine_host_madvise(address, length, advice);
}

extern int mine_host_posix_madvise(void *, size_t, int);
// posix_madvise reports failures as its return value, unlike madvise's errno.
int posix_madvise(void *address, size_t length, int advice) {
    return mine_host_posix_madvise(address, length, advice);
}

int mlock(const void *address, size_t length) {
    return mine_host_mlock(address, length, 1);
}

int munlock(const void *address, size_t length) {
    return mine_host_mlock(address, length, 0);
}

int fsctl(const char *path, unsigned long request, void *data, unsigned int options) {
    (void)path;
    (void)request;
    (void)data;
    (void)options;
    errno = ENOTSUP;
    return -1;
}

int statfs(const char *path, struct statfs *out) {
    return mine_host_statfs(path, out);
}
int unmount(const char *dir, int flags) {
    return mine_host_unmount(dir, flags);
}
/* Darwin x86_64 clients import the 64-bit statfs entry points when the 32-bit
 * inode layout is off; Mine's guest statfs is that layout, so forward. */
int statfs64(const char *path, struct statfs *out) {
    return statfs(path, out);
}
int fstatfs64(int fd, struct statfs *out) {
    return fstatfs(fd, out);
}

int getfsstat(struct statfs *buffer, int size, int flags) {
    (void)flags;
    if (size < 0) {
        errno = EINVAL;
        return -1;
    }
    return mine_host_getmntinfo(buffer, size / (int)sizeof(*buffer));
}

static struct statfs *mine_mnt_table;
static int mine_mnt_capacity;
int getmntinfo(struct statfs **mntbufp, int flags) {
    if (!mntbufp) {
        errno = EFAULT;
        return 0;
    }
    int count = getfsstat(NULL, 0, flags);
    if (count <= 0) {
        *mntbufp = NULL;
        return 0;
    }
    if (count > mine_mnt_capacity) {
        struct statfs *grown = realloc(mine_mnt_table, (size_t)count * sizeof(*mine_mnt_table));
        if (!grown)
            return 0;
        mine_mnt_table = grown;
        mine_mnt_capacity = count;
    }
    int written = mine_host_getmntinfo(mine_mnt_table, mine_mnt_capacity);
    if (written < 0)
        return 0;
    *mntbufp = mine_mnt_table;
    return written;
}

/* Darwin's architecture table. The names, cpu types and descriptions are the
 * public values Breakpad and other introspection code match on; the local entry
 * is the guest's declared machine, not the host's. */
static const NXArchInfo mine_arch_infos[] = {
    {"any",       -1,          -1, NX_LittleEndian, "This is the mask of all architectures"},
    {"x86_64",    0x01000007,   3, NX_LittleEndian, "Intel x86-64"},
    {"arm64",     0x0100000C,   0, NX_LittleEndian, "ARM64"},
    {"x86_64h",   0x01000007,   8, NX_LittleEndian, "Intel x86-64h Haswell"},
    {"i386",      7,            3, NX_LittleEndian, "Intel 386"},
    {"arm",       12,           0, NX_LittleEndian, "ARM"},
    {"ppc",       18,           0, NX_BigEndian,    "PowerPC"},
    {"ppc64",     0x01000012,   0, NX_BigEndian,    "PowerPC 64-bit"},
    {0, 0, 0, NX_UnknownByteOrder, 0}
};

const NXArchInfo *NXGetLocalArchInfo(void) {
    /* The guest's own machine identity decides which entry is "local". */
    const struct mine_guest_identity *p = mine_guest_identity_profile();
    const NXArchInfo *match = NXGetArchInfoFromName(p->machine);
    return match ? match : &mine_arch_infos[1];
}

const NXArchInfo *NXGetAllArchInfos(void) {
    return mine_arch_infos;
}

const NXArchInfo *NXGetArchInfoFromName(const char *name) {
    if (!name) return 0;
    for (const NXArchInfo *it = mine_arch_infos; it->name; ++it)
        if (!strcmp(it->name, name)) return it;
    return 0;
}

const NXArchInfo *NXGetArchInfoFromCpuType(cpu_type_t cputype, cpu_subtype_t cpusubtype) {
    /* A subtype of -1 (CPU_SUBTYPE_MASK-free wildcard) matches any subtype of
     * the requested type, which is how callers ask "any x86_64 image". */
    cpu_subtype_t wanted = cpusubtype & ~(cpu_subtype_t)0xff000000;
    for (const NXArchInfo *it = mine_arch_infos; it->name; ++it) {
        if (it->cputype != cputype) continue;
        if (cpusubtype == -1 || (it->cpusubtype & ~(cpu_subtype_t)0xff000000) == wanted)
            return it;
    }
    return 0;
}

extern int mine_host_bootstrap_service(unsigned, mach_port_t, const char *, mach_port_t *, mach_port_t);
kern_return_t bootstrap_check_in(mach_port_t bp, const char *name, mach_port_t *port) {
    return mine_host_bootstrap_service(0,bp,name,port,MACH_PORT_NULL);
}
kern_return_t bootstrap_look_up(mach_port_t bp, const char *name, mach_port_t *port) {
    return mine_host_bootstrap_service(1,bp,name,port,MACH_PORT_NULL);
}
kern_return_t bootstrap_register(mach_port_t bp, const char *name, mach_port_t port) {
    return mine_host_bootstrap_service(2,bp,name,NULL,port);
}
const char *bootstrap_strerror(kern_return_t code){
    switch(code){
        case BOOTSTRAP_SUCCESS:return "Success";
        case BOOTSTRAP_NOT_PRIVILEGED:return "Not privileged";
        case BOOTSTRAP_NAME_IN_USE:return "Service name already in use";
        case BOOTSTRAP_UNKNOWN_SERVICE:return "Unknown service";
        case BOOTSTRAP_SERVICE_ACTIVE:return "Service is active";
        case BOOTSTRAP_INVALID_ARGUMENT:return "Invalid bootstrap request";
        case BOOTSTRAP_NO_MEMORY:return "Out of memory";
        default:return mach_error_string(code);
    }
}

kern_return_t exception_raise(mach_port_t exception_port, mach_port_t thread, mach_port_t task,
                              exception_type_t exception, exception_data_t code,
                              mach_msg_type_number_t code_count) {
    (void)exception_port;
    (void)thread;
    (void)task;
    (void)exception;
    (void)code;
    (void)code_count;
    return KERN_NOT_SUPPORTED;
}
boolean_t exc_server(mach_msg_header_t *request, mach_msg_header_t *reply) {
    (void)request;
    (void)reply;
    return FALSE;
}

kern_return_t mach_vm_read(vm_map_t task, mach_vm_address_t address, mach_vm_size_t size,
                           vm_offset_t *data, mach_msg_type_number_t *count) {
    if (task != mach_task_self())
        return KERN_FAILURE;
    if (!data || !count)
        return KERN_INVALID_ARGUMENT;
    vm_address_t out = 0;
    kern_return_t result = vm_allocate(mach_task_self(), &out, size ? size : 1, VM_FLAGS_ANYWHERE);
    if (result)
        return result;
    if (size)
        memcpy((void *)out, (const void *)(uintptr_t)address, (size_t)size);
    *data = out;
    *count = (mach_msg_type_number_t)size;
    return KERN_SUCCESS;
}

kern_return_t proc_regionfilename(int pid, uint64_t address, void *buffer, uint32_t *length) {
    (void)pid;
    (void)address;
    (void)buffer;
    if (length) *length = 0;
    return 2; /* KERN_INVALID_ADDRESS: no region file name */
}

kern_return_t mach_vm_write(vm_map_t task, mach_vm_address_t address, vm_offset_t data, mach_msg_type_number_t size) {
    if (task != mach_task_self())
        return KERN_FAILURE;
    memcpy((void *)(uintptr_t)address, (const void *)(uintptr_t)data, (size_t)size);
    return KERN_SUCCESS;
}

kern_return_t mach_vm_read_overwrite(vm_map_t task, mach_vm_address_t address, mach_vm_size_t size,
                                     mach_vm_address_t data, mach_vm_size_t *outSize) {
    if (task != mach_task_self())
        return KERN_FAILURE;
    if (!outSize)
        return KERN_INVALID_ARGUMENT;
    if (size)
        memcpy((void *)(uintptr_t)data, (const void *)(uintptr_t)address, (size_t)size);
    *outSize = size;
    return KERN_SUCCESS;
}

kern_return_t pid_for_task(mach_port_name_t task, int *pid) {
    if (!pid)
        return KERN_INVALID_ARGUMENT;
    if (task != mach_task_self())
        return KERN_FAILURE;
    *pid = mine_host_getpid();
    return KERN_SUCCESS;
}

kern_return_t task_suspend(task_t task) {
    (void)task;
    return KERN_NOT_SUPPORTED;
}
kern_return_t task_resume(task_t task) {
    (void)task;
    return KERN_NOT_SUPPORTED;
}
kern_return_t thread_suspend(thread_act_t thread) {
    (void)thread;
    return KERN_NOT_SUPPORTED;
}
kern_return_t thread_resume(thread_act_t thread) {
    (void)thread;
    return KERN_NOT_SUPPORTED;
}
int vwprintf(const wchar_t *format, va_list args) {
    wchar_t stack[256];
    va_list copy;
    va_copy(copy, args);
    int written = vswprintf(stack, sizeof(stack) / sizeof(stack[0]), format, copy);
    va_end(copy);
    wchar_t *text = stack;
    wchar_t *heap = NULL;
    size_t capacity = sizeof(stack) / sizeof(stack[0]);
    while (written < 0) {
        capacity *= 2;
        wchar_t *next = realloc(heap, capacity * sizeof(wchar_t));
        if (!next) {
            free(heap);
            return -1;
        }
        heap = next;
        text = heap;
        va_copy(copy, args);
        written = vswprintf(text, capacity, format, copy);
        va_end(copy);
    }
    for (int i = 0; i < written; ++i) {
        if (fputwc(text[i], stdout) == WEOF) {
            free(heap);
            return -1;
        }
    }
    free(heap);
    return written;
}
int wprintf(const wchar_t *format, ...) {
    va_list args;
    va_start(args, format);
    int written = vwprintf(format, args);
    va_end(args);
    return written;
}
