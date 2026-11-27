/* SPDX-License-Identifier: MIT
 * Freestanding x86_64 Linux exec bootstrap. No libc, interpreter, allocator,
 * constructors or imported translator. Also serves as the native PATH entry
 * for installed guest utilities invoked by a host shell.
 */
#include "../../sdk/include/mine/spawn_abi.h"
#include <asm/unistd.h>
#include <errno.h>
#include <fcntl.h>

typedef unsigned long long u64;
typedef unsigned int u32;
typedef long s64;
struct reply {
    u32 magic, kind;
    int error, pid;
};
struct kernel_action {
    u64 handler, flags, restorer, mask;
};
_Static_assert(sizeof(struct reply) == 16, "native bootstrap reply");
_Static_assert(sizeof(struct kernel_action) == 32, "Linux x86_64 rt_sigaction ABI");
static long call6(long n, long a, long b, long c, long d, long e, long f) {
    register long r10 __asm__("r10") = d, r8 __asm__("r8") = e, r9 __asm__("r9") = f;
    long result;
    __asm__ volatile("syscall"
                     : "=a"(result)
                     : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10), "r"(r8), "r"(r9)
                     : "rcx", "r11", "cc", "memory");
    return result;
}
static int same(const char *a, const char *b) {
    while (*a && *a == *b) {
        ++a;
        ++b;
    }
    return *a == *b;
}
static const char *environment(char **env, const char *name) {
    for (; env && *env; ++env) {
        const char *a = *env, *b = name;
        while (*b && *a == *b) { ++a; ++b; }
        if (!*b && *a == '=') return a + 1;
    }
    return 0;
}
static const char *basename(const char *path) {
    const char *leaf = path;
    for (; *path; ++path) if (*path == '/') leaf = path + 1;
    return leaf;
}
static const char *after_prefix(const char *text,const char *prefix) {
    while(*prefix && *text==*prefix){++text;++prefix;}
    return *prefix?0:text;
}
static const char *selected_tool(char **env) {
    const char *directory=environment(env,"MINE_SHELL_TOOL_DIRECTORY");
    if(!directory || !*directory || !env)return 0;
    /* AT_EXECFN is the filename actually passed to Linux execve, independent
     * of a shell's argv[0] or exec -a. Only our owned PATH wrappers qualify. */
    char **end=env;while(*end)++end;
    const u64 *aux=(const u64 *)(end+1);
    const char *invoked=0;
    for(;aux[0];aux+=2)if(aux[0]==31){invoked=(const char *)aux[1];break;}
    if(!invoked)return 0;
    const char *relative=after_prefix(invoked,directory);
    if(!relative)return 0;
    const char *leaf=after_prefix(relative,"/usr/bin/");
    if(!leaf)leaf=after_prefix(relative,"/usr/sbin/");
    if(!leaf || !*leaf || same(leaf,".") || same(leaf,".."))return 0;
    for(const char *p=leaf;*p;++p)if(*p=='/')return 0;
    return relative;
}
static int same_component(const char *text,u64 size,const char *value) {
    while(size && *value){if(*text++!=*value++)return 0;--size;}
    return !size && !*value;
}
static int wrapper_component(const char *begin,const char *end,const char *directory) {
    if(!directory || !*directory)return 0;
    while(*directory && begin!=end && *begin==*directory){++begin;++directory;}
    if(*directory)return 0;
    return same_component(begin,(u64)(end-begin),"/usr/bin") ||
           same_component(begin,(u64)(end-begin),"/usr/sbin");
}
static int run_tool(long argc, char **argv, char **env) {
    const char *loader = environment(env, "MINE_SHELL_TOOL_LOADER");
    const char *runtime = environment(env, "MINE_SHELL_TOOL_RUNTIME");
    const char *target = environment(env, "MINE_SHELL_TOOL_TARGET");
    const char *entry = environment(env, "MINE_SHELL_TOOL_ENTRY");
    if (!loader || !runtime || !target || !entry || !argc ||
        ( !same(entry, "__exec") && !same(entry, "__exec_arm64"))) return 125;
    const char *leaf = basename(argv[0]);
    const char *relative=selected_tool(env);
    if(environment(env,"MINE_SHELL_TOOL_DIRECTORY") && !relative)return 125;
    if(!relative && (!*leaf || same(leaf,".") || same(leaf,"..")))return 125;
    char path[4096];
    unsigned n = 0;
    /* The fallback preserves compatibility with an older usr/bin-only loader. */
    const char *parts[] = {runtime, relative?relative:"/usr/bin/", relative?"":leaf};
    for (unsigned i = 0; i < 3; ++i)
        for (const char *p = parts[i]; *p; ++p) {
            if (n + 1 >= sizeof path) return 126;
            path[n++] = *p;
        }
    path[n] = 0;
    // Keep this freestanding loop from becoming a libc memcpy call.
    char *volatile arguments[argc + 6];
    arguments[0] = (char *)loader;
    arguments[1] = (char *)entry;
    arguments[2] = (char *)runtime;
    arguments[3] = (char *)target;
    arguments[4] = path;
    for (long i = 0; i < argc; ++i) arguments[i + 5] = argv[i];
    arguments[argc + 5] = 0;
    /* Host-shell PATH wrappers are an implementation detail of this hop.
     * Restore the guest search path before reentry, so a helper's next popen
     * cannot select this process's old wrapper with a different owned root. */
    const char *source_path=environment(env,"PATH");
    const char *directory=environment(env,"MINE_SHELL_TOOL_DIRECTORY");
    u64 path_size=0,environment_size=0;
    const volatile char *path_bytes=source_path;
    if(path_bytes)while(path_bytes[path_size])++path_size;
    while(env[environment_size])++environment_size;
    char guest_path[path_size+6];
    guest_path[0]='P';guest_path[1]='A';guest_path[2]='T';guest_path[3]='H';guest_path[4]='=';
    u64 used=5;int component_written=0;
    for(const char *begin=source_path;begin;) {
        const char *end=begin;while(*end && *end!=':')++end;
        if(!wrapper_component(begin,end,directory)) {
            if(component_written)guest_path[used++]=':';
            for(const char *p=begin;p!=end;++p)guest_path[used++]=*p;
            component_written=1;
        }
        if(!*end)break;
        begin=end+1;
    }
    guest_path[used]=0;
    char *volatile guest_environment[environment_size+1];
    u64 count=0;
    for(char **item=env;*item;++item) {
        if(after_prefix(*item,"MINE_SHELL_TOOL_"))continue;
        guest_environment[count++]=after_prefix(*item,"PATH=")?guest_path:*item;
    }
    guest_environment[count]=0;
    long result = call6(59, (long)loader, (long)arguments, (long)guest_environment, 0, 0, 0);
    return result == -2 ? 127 : 126;
}
static int number(const char *s, unsigned base, u64 *out) {
    u64 value = 0;
    if (!s || !*s)
        return 0;
    for (; *s; ++s) {
        unsigned d = *s >= '0' && *s <= '9'   ? (unsigned)(*s - '0')
                     : *s >= 'a' && *s <= 'f' ? (unsigned)(*s - 'a' + 10)
                     : *s >= 'A' && *s <= 'F' ? (unsigned)(*s - 'A' + 10)
                                              : 99;
        if (d >= base || value > (~0ULL - d) / base)
            return 0;
        value = value * base + d;
    }
    *out = value;
    return 1;
}

static int read_attribute(int directory, const char *name, char *text, size_t capacity) {
    long fd = call6(__NR_openat, directory, (long)name, O_RDONLY | O_CLOEXEC, 0, 0, 0);
    if (fd < 0)
        return (int)-fd;
    long bytes;
    do {
        bytes = call6(__NR_read, fd, (long)text, capacity - 1, 0, 0, 0);
    } while (bytes == -EINTR);
    call6(__NR_close, fd, 0, 0, 0, 0, 0);
    if (bytes < 0)
        return (int)-bytes;
    if (!bytes || (size_t)bytes == capacity - 1)
        return ENOTSUP;
    if (text[bytes - 1] == '\n')
        --bytes;
    text[bytes] = '\0';
    return 0;
}

static int single_thread_core(int directory, unsigned cpu) {
    char path[64], reversed[16], siblings[32];
    char *out = path;
    for (const char *prefix = "cpu"; *prefix;)
        *out++ = *prefix++;
    unsigned value = cpu, digits = 0;
    do {
        reversed[digits++] = (char)('0' + value % 10);
        value /= 10;
    } while (value);
    while (digits)
        *out++ = reversed[--digits];
    for (const char *suffix = "/topology/thread_siblings_list"; (*out++ = *suffix++);)
        ;
    u64 sibling;
    return !read_attribute(directory, path, siblings, sizeof(siblings)) &&
           number(siblings, 10, &sibling) && sibling == cpu;
}

static int restrict_to_single_thread_cores(int directory) {
    char present[4096], online[4096], control[32];
    if (!read_attribute(directory, "smt/control", control, sizeof(control)) &&
        (same(control, "forceoff") || same(control, "notsupported")))
        return 0;
    // A sibling currently offline would be absent from thread_siblings_list.
    if (read_attribute(directory, "present", present, sizeof(present)) ||
        read_attribute(directory, "online", online, sizeof(online)) || !same(present, online))
        return ENOTSUP;

    enum { bits_per_word = sizeof(unsigned long) * 8, mask_words = 1024 / bits_per_word };
    unsigned long inherited[mask_words], chosen[mask_words];
    long bytes = call6(__NR_sched_getaffinity, 0, sizeof(inherited), (long)inherited, 0, 0, 0);
    if (bytes < 0)
        return bytes == -EINVAL ? ENOTSUP : (int)-bytes;
    if (!bytes || (size_t)bytes > sizeof(inherited) || bytes % sizeof(*inherited))
        return ENOTSUP;
    unsigned words = (unsigned)bytes / sizeof(*inherited);
    unsigned long available = 0;
    for (unsigned word = 0; word < words; ++word) {
        chosen[word] = 0;
        for (unsigned long pending = inherited[word]; pending; pending &= pending - 1) {
            unsigned bit = (unsigned)__builtin_ctzl(pending);
            if (single_thread_core(directory, word * bits_per_word + bit))
                chosen[word] |= 1UL << bit;
        }
        available |= chosen[word];
    }
    if (!available)
        return ENOTSUP;
    long error = call6(__NR_sched_setaffinity, 0, bytes, (long)chosen, 0, 0, 0);
    if (error < 0)
        return error == -EINVAL ? ENOTSUP : (int)-error;
    long verified = call6(__NR_sched_getaffinity, 0, sizeof(inherited), (long)inherited, 0, 0, 0);
    if (verified != bytes)
        return verified < 0 ? (int)-verified : ENOTSUP;
    available = 0;
    for (unsigned word = 0; word < words; ++word) {
        if (inherited[word] & ~chosen[word])
            return ENOTSUP;
        available |= inherited[word];
    }
    return available ? 0 : ENOTSUP;
}

static int no_smt(void) {
    long directory = call6(__NR_openat, AT_FDCWD, (long)"/sys/devices/system/cpu",
                           O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0, 0, 0);
    if (directory < 0)
        return directory == -ENOENT ? ENOTSUP : (int)-directory;
    int error = restrict_to_single_thread_cores((int)directory);
    call6(__NR_close, directory, 0, 0, 0, 0, 0);
    return error;
}

static int reported_status(const char *text, const char *state) {
    const char *suffix = after_prefix(text, state);
    return suffix && (!*suffix || *suffix == ';');
}

static int require_cpu_buffer_protection(void) {
    long directory = call6(__NR_openat, AT_FDCWD, (long)"/sys/devices/system/cpu/vulnerabilities",
                           O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0, 0, 0);
    if (directory < 0)
        return directory == -ENOENT ? ENOTSUP : (int)-directory;
    char mds[160], taa[160], mmio[160];
    int unknown = read_attribute((int)directory, "mds", mds, sizeof(mds)) ||
                  read_attribute((int)directory, "tsx_async_abort", taa, sizeof(taa)) ||
                  read_attribute((int)directory, "mmio_stale_data", mmio, sizeof(mmio));
    call6(__NR_close, directory, 0, 0, 0, 0, 0);
    if (unknown)
        return ENOTSUP;

    const char *clear = "Mitigation: Clear CPU buffers";
    int clears_mds = reported_status(mds, clear);
    int clears_taa = reported_status(taa, clear);
    if ((!same(mds, "Not affected") && !clears_mds) ||
        (!same(taa, "Not affected") && !clears_taa && !reported_status(taa, "Mitigation: TSX disabled")))
        return ENOTSUP;
    // MMIO-only mitigation can clear buffers on VM entry rather than user
    // return. Require a documented user-return path when MMIO is affected.
    if (!same(mmio, "Not affected") && ((!clears_mds && !clears_taa) || !reported_status(mmio, clear)))
        return ENOTSUP;
    return 0;
}

static int apply_mitigations(u32 flags) {
    if (flags & MINE_SPAWN_CSM_NOSMT) {
        int error = no_smt();
        if (error)
            return error;
    }
    return (flags & MINE_SPAWN_CSM_TECS) ? require_cpu_buffer_protection() : 0;
}

static int send_reply(int fd, unsigned kind, int error) {
    struct reply r;
    r.magic = 0x4358454d;
    r.kind = kind;
    r.error = error;
    r.pid = (int)call6(39, 0, 0, 0, 0, 0, 0);
    unsigned done = 0;
    while (done < sizeof r) {
        long n = call6(1, fd, (long)((char *)&r + done), sizeof r - done, 0, 0, 0);
        if (n == -4)
            continue;
        if (n <= 0)
            return 0;
        done += (unsigned)n;
    }
    return 1;
}
__attribute__((noreturn)) static void finish(int code) {
    call6(231, code, 0, 0, 0, 0, 0);
    for (;;)
        __asm__ volatile("ud2");
}
__attribute__((noreturn)) static void failure(int fd, long error) {
    send_reply(fd, 2, error > 0 ? (int)error : 5);
    finish(127);
}
int exec_normalize_start(long argc, char **argv, char **env) {
    const int normalizer = argc && same(basename(argv[0]), "mine-exec-normalize");
    const int extended = normalizer && argc > 1 && same(argv[1], "v2");
    // A versioned mitigation request must finish in the bootstrap before
    // any environment-selected tool routing can run.
    if (argc && !extended && (selected_tool(env) || !normalizer))
        return run_tool(argc, argv, env);
    u64 mask, ignored, fdvalue, mitigations = 0;
    if (argc < 8 + extended || (!extended && !same(argv[1], "v1")) ||
        !same(argv[5 + extended], "--") || !number(argv[2], 16, &mask) ||
        !number(argv[3], 16, &ignored) || !number(argv[4], 10, &fdvalue) || fdvalue < 3 ||
        fdvalue > 0x7fffffff ||
        (extended && (!number(argv[5], 16, &mitigations) ||
                      !mitigations || (mitigations & ~(u64)MINE_SPAWN_CSM_MASK))))
        return 125;
    int fd = (int)fdvalue;
    long r = call6(72, fd, 2, 1, 0, 0, 0);
    if (r < 0)
        failure(fd, -r);
    if (mitigations) {
        int error = apply_mitigations((u32)mitigations);
        if (error)
            failure(fd, error);
    }
    if (!send_reply(fd, 1, 0))
        finish(127);
    for (unsigned n = 1; n <= 64; ++n) {
        if (n == 9 || n == 19 || n == 32 || n == 33)
            continue;
        struct kernel_action action;
        action.handler = (ignored & (1ULL << (n - 1))) ? 1 : 0;
        action.flags = 0;
        action.restorer = 0;
        action.mask = 0;
        r = call6(13, n, (long)&action, 0, 8, 0, 0);
        if (r < 0)
            failure(fd, -r);
    }
    r = call6(14, 2, (long)&mask, 0, 8, 0, 0);
    if (r < 0)
        failure(fd, -r);
    r = call6(59, (long)argv[6 + extended], (long)(argv + 7 + extended), (long)env, 0, 0, 0);
    failure(fd, -r);
}
