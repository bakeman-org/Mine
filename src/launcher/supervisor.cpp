// SPDX-License-Identifier: MIT
#include "supervisor.hpp"
#include "supervised_identity.hpp"
#include "syscall_dispatch.hpp"
#include "native_arena.h"
#include <linux/futex.h>
#include "../bridge/signals.hpp"
#include "common.hpp"
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <iostream>
#include <memory>
#include <mutex>
#include <sys/mman.h>
#include <sys/ptrace.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <unistd.h>
#include <unordered_map>
#include <unordered_set>
#include <type_traits>

namespace mine {
static_assert(std::atomic<unsigned>::is_always_lock_free);
struct GuestRanges {
    SudMetrics metrics;
    std::atomic<unsigned> identity_ready{0};
    std::atomic<unsigned> active{0}, reader{3};
    std::atomic<unsigned> pins[3]{}, epoch{0}, waiting{0};
    // Monotonic snapshot generation: 0 = never published, otherwise the count
    // of completed publishes. Reusing a 3-slot index cannot alias it.
    std::atomic<uint64_t> generation{0};
    struct Snapshot {
        uint32_t count = 0;
        GuestRange ranges[guest_range_capacity]{};
    } snapshots[3];
};
static GuestRanges *shared = nullptr;
static bool is_guest(uint64_t pc);
// Exclusive SUD never attaches. Read guest memory without PTRACE_PEEKDATA.
static bool read_remote(pid_t tid, uint64_t address, void *buffer, size_t bytes) {
    iovec local{buffer, bytes}, remote{reinterpret_cast<void *>(address), bytes};
    return ::process_vm_readv(tid, &local, 1, &remote, 1, 0) == ssize_t(bytes);
}
// /proc/<tid>/syscall publishes IP/SP without a tracer. Inclusive SUD stays off.
static bool proc_fault_regs(pid_t tid, uint64_t *rip, uint64_t *rsp) {
    char path[64];
    std::snprintf(path, sizeof path, "/proc/%d/syscall", int(tid));
    int fd = ::open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return false;
    char line[256];
    ssize_t n;
    do {
        n = ::read(fd, line, sizeof line - 1);
    } while (n < 0 && errno == EINTR);
    ::close(fd);
    if (n <= 0)
        return false;
    line[n] = 0;
    char *cursor = line;
    unsigned long long values[9];
    unsigned count = 0;
    while (count < 9) {
        while (*cursor == ' ' || *cursor == '\t')
            ++cursor;
        if (!*cursor || *cursor == '\n')
            break;
        char *end = cursor;
        values[count] = std::strtoull(cursor, &end, 0);
        if (end == cursor)
            break;
        cursor = end;
        ++count;
    }
    if (count < 9)
        return false;
    *rsp = values[7];
    *rip = values[8];
    return true;
}
static void trace_mapping(pid_t tid, uint64_t address) {
    char path[64], line[1024];
    std::snprintf(path, sizeof(path), "/proc/%d/maps", tid);
    std::FILE *maps = std::fopen(path, "r");
    if (!maps) return;
    while (std::fgets(line, sizeof(line), maps)) {
        uint64_t start = 0, end = 0;
        if (std::sscanf(line, "%llx-%llx", (unsigned long long *)&start,
                        (unsigned long long *)&end) == 2 && address >= start && address < end) {
            std::fprintf(stderr, "mine: fault address 0x%llx mapping %s",
                         (unsigned long long)address, line);
            break;
        }
    }
    std::fclose(maps);
}
static void trace_fault(pid_t tid, int signal) {
    if (!std::getenv("MINE_TRACE_FAULTS"))
        return;
    uint64_t rip = 0, rsp = 0, rbp = 0, rax = 0;
    bool have_regs = proc_fault_regs(tid, &rip, &rsp);
    // Frame pointer exists only on the ptrace fallback. Exclusive SUD is TracerPid=0.
    if (!sud_enabled()) {
        user_regs_struct registers{};
        if (ptrace(PTRACE_GETREGS, tid, nullptr, &registers) == 0) {
            rip = registers.rip;
            rsp = registers.rsp;
            rbp = registers.rbp;
            rax = registers.rax;
            have_regs = true;
        }
    }
    if (!have_regs)
        return;
    trace_mapping(tid, rip);
    std::cerr << "{\"event\":\"guest_fault\",\"signal\":" << signal << ",\"rip\":\"0x" << std::hex
              << rip << "\",\"rsp\":\"0x" << rsp << "\",\"rbp\":\"0x" << rbp << "\",\"rax\":\"0x"
              << rax << "\",\"frames\":[";
    uint64_t frame = rbp;
    for (unsigned i = 0; i < 32 && frame >= rsp && frame - rsp < 16 * 1024 * 1024; ++i) {
        uint64_t next = 0, address = 0;
        if (!read_remote(tid, frame, &next, 8) || !read_remote(tid, frame + 8, &address, 8))
            break;
        if (i)
            std::cerr << ',';
        std::cerr << "\"0x" << address << "\"";
        if (next <= frame)
            break;
        frame = next;
    }
    std::cerr << "],\"stack_code_candidates\":[";
    unsigned count = 0;
    uint64_t stack[1024]{};
    size_t words = 0;
    if (read_remote(tid, rsp, stack, sizeof stack))
        words = 1024;
    else
        while (words < 1024 && read_remote(tid, rsp + words * 8, stack + words, 8))
            ++words;
    for (size_t i = 0; i < words && count < 64; ++i) {
        if (is_guest(stack[i])) {
            if (count++)
                std::cerr << ',';
            std::cerr << "\"0x" << stack[i] << "\"";
        }
    }
    std::cerr << "]}" << std::dec << '\n';
}

static std::mutex range_writer;
// There is one reader, the supervising parent, and serialized child writers.
// A third buffer is always available without waiting for the reader. In
// particular, the parent must never spin on a lock held by a stopped tracee.
static unsigned next_snapshot() {
    auto active = shared->active.load(std::memory_order_seq_cst);
    if (sud_enabled()) {
        for (;;) {
            unsigned epoch = shared->epoch.load(std::memory_order_seq_cst);
            active = shared->active.load(std::memory_order_seq_cst);
            for(unsigned i=0;i<3;++i)
                if(i!=active && !shared->pins[i].load(std::memory_order_seq_cst))return i;
            // No stopped ptrace reader exists in SUD mode. A released bounded
            // signal-reader pin wakes the publisher without periodic polling.
            shared->waiting.store(1,std::memory_order_seq_cst);
            ::syscall(SYS_futex,&shared->epoch,FUTEX_WAIT_PRIVATE,epoch,nullptr,nullptr,0);
            shared->waiting.store(0,std::memory_order_seq_cst);
        }
    }
    // The ptrace parent has one reader slot. Guest cancellation signals can
    // also pin a snapshot in the child, using the same lock-free signal reader
    // as SUD. The parent never waits for a possibly stopped child to release it.
    for (;;) {
        auto reader = shared->reader.load(std::memory_order_seq_cst);
        for (unsigned i = 0; i < 3; ++i)
            if (i != active && i != reader && !shared->pins[i].load(std::memory_order_seq_cst))
                return i;
        sched_yield();
    }
}
bool guest_ranges_available() {
    return shared != nullptr;
}
bool replace_guest_ranges(std::span<const GuestRange> ranges) {
    if (!shared || ranges.size() > guest_range_capacity)
        return false;
    std::lock_guard lock(range_writer);
    unsigned next = next_snapshot();
    auto &output = shared->snapshots[next];
    std::copy(ranges.begin(), ranges.end(), output.ranges);
    std::sort(output.ranges, output.ranges + ranges.size(), [](auto a, auto b) {
        return a.start < b.start || (a.start == b.start && a.end < b.end);
    });
    // Empty/reversed ranges contain no addresses. Merge overlap and adjacency
    // without changing the union or doing arithmetic past UINT64_MAX.
    uint32_t count = 0;
    for (size_t i = 0; i < ranges.size(); ++i) {
        auto range = output.ranges[i];
        if (range.start >= range.end)
            continue;
        if (count && range.start <= output.ranges[count - 1].end)
            output.ranges[count - 1].end = std::max(output.ranges[count - 1].end, range.end);
        else
            output.ranges[count++] = range;
    }
    output.count = count;
    shared->active.store(next, std::memory_order_seq_cst);
    shared->generation.fetch_add(1, std::memory_order_release);
    return true;
}
void *guest_ranges_for_fork() {
    // Called while guest VM changes are locked. The parent can resume changing
    // its ranges immediately after fork, including before the child is run.
    auto *memory = mmap(nullptr, sizeof(GuestRanges), PROT_READ | PROT_WRITE,
                        MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (memory == MAP_FAILED)
        return nullptr;
    auto *local = new (memory) GuestRanges{};
    local->snapshots[0] = shared->snapshots[shared->active.load(std::memory_order_relaxed)];
    return local;
}
void guest_ranges_fork_done(void *snapshot, bool child) {
    if (child) {
        shared = static_cast<GuestRanges *>(snapshot);
        new (&range_writer) std::mutex;
    } else
        munmap(snapshot, sizeof(GuestRanges));
}
static bool is_guest(uint64_t pc) {
    unsigned index;
    do {
        index = shared->active.load(std::memory_order_seq_cst);
        shared->reader.store(index, std::memory_order_seq_cst);
    } while (shared->active.load(std::memory_order_seq_cst) != index);
    const auto &snapshot = shared->snapshots[index];
    bool result = false;
    uint32_t low = 0, high = snapshot.count;
    while (low < high) {
        uint32_t middle = low + (high - low) / 2;
        auto range = snapshot.ranges[middle];
        if (pc < range.start)
            high = middle;
        else if (pc >= range.end)
            low = middle + 1;
        else {
            result = true;
            break;
        }
    }
    shared->reader.store(3, std::memory_order_seq_cst);
    return result;
}
// True when a signal-delivery path must classify this PC. The exclusive-SUD
// dispatcher itself is the only writer of guest mappings in that mode, so the
// publisher cannot replace a snapshot while guest threads keep running: the
// supervisor has already waited for the process to exit. A per-thread cache of
// the last classified range still validates against the published generation,
// so a mapping change invalidates it without an extra atomic in the common
// case. This removes two seq_cst RMW pairs and an epoch wake check per syscall.
// Deliberately trivial: the first classification may happen in a SIGSYS
// handler, and a guarded thread_local initializer there would be unsafe. A
// zero-initialised cache never matches because version 0 never equals a
// published generation.
struct GuestPcCache {
    uint64_t version, low, high;
    unsigned hit;
};
static_assert(std::is_trivially_default_constructible_v<GuestPcCache>);
static_assert(std::is_trivially_destructible_v<GuestPcCache>);
static thread_local GuestPcCache guest_pc_cache;
// Diagnostic A/B switch: MINE_GUEST_PC_CACHE=0 reproduces the pre-cache cost so
// the same build can measure both paths.
static int guest_pc_cache_mode() {
    static const int mode = [] {
        const char *value = std::getenv("MINE_GUEST_PC_CACHE");
        if (!value)
            return 1; // cache on
        if (!std::strcmp(value, "0"))
            return 0; // historical uncached classification
        if (!std::strcmp(value, "2"))
            return 2; // measurement only: classify every PC as guest
        return 1;
    }();
    return mode;
}

bool sud_guest_pc(uint64_t pc) {
    if (!shared)
        return false;
    // One acquire load of the monotonic generation: unchanged means the range
    // set this thread classified against is still the published one.
    // Mode 2 exists only to bound the cost of classification itself; it never
    // runs in production and is not a supported setting.
    if (guest_pc_cache_mode() == 2)
        return true;
    const uint64_t published =
        guest_pc_cache_mode() == 1 ? shared->generation.load(std::memory_order_acquire) : 0;
    if (published && guest_pc_cache.version == published &&
        pc >= guest_pc_cache.low && pc < guest_pc_cache.high)
        return guest_pc_cache.hit != 0;
    unsigned index;
    for(;;) {
        index=shared->active.load(std::memory_order_acquire);
        shared->pins[index].fetch_add(1,std::memory_order_acq_rel);
        if(shared->active.load(std::memory_order_acquire)==index)break;
        shared->pins[index].fetch_sub(1,std::memory_order_acq_rel);
        shared->epoch.fetch_add(1,std::memory_order_acq_rel);
        if(shared->waiting.load(std::memory_order_acquire))
            mine_arena_syscall(SYS_futex,(long)&shared->epoch,FUTEX_WAKE_PRIVATE,1,0,0,0);
    }
    const auto &snapshot=shared->snapshots[index];
    uint32_t low=0,high=snapshot.count;bool result=false;
    uint64_t coverLow=0,coverHigh=0;
    while(low<high) {
        uint32_t middle=low+(high-low)/2;auto range=snapshot.ranges[middle];
        if(pc<range.start)high=middle;
        else if(pc>=range.end)low=middle+1;
        else {result=true;coverLow=range.start;coverHigh=range.end;break;}
    }
    if (!result) {
        // `low` is the insertion point. The PC is outside every range for the
        // whole gap between the predecessor's end and the successor's start.
        const uint64_t before = low ? snapshot.ranges[low-1].end : 0;
        const uint64_t after = low < snapshot.count ? snapshot.ranges[low].start : UINT64_MAX;
        if (after > before) { coverLow = before; coverHigh = after; }
    }
    shared->pins[index].fetch_sub(1,std::memory_order_acq_rel);
    shared->epoch.fetch_add(1,std::memory_order_acq_rel);
    if(shared->waiting.load(std::memory_order_acquire))
            mine_arena_syscall(SYS_futex,(long)&shared->epoch,FUTEX_WAKE_PRIVATE,1,0,0,0);
    if (guest_pc_cache_mode() == 1) {
        guest_pc_cache.version = shared->generation.load(std::memory_order_acquire);
        guest_pc_cache.hit = result ? 1u : 0u;
        guest_pc_cache.low = coverLow;
        guest_pc_cache.high = coverHigh;
    }
    return result;
}
// Layout of Linux PTRACE_GET_SYSCALL_INFO, independent of libc header version.
struct SyscallInfo {
    uint8_t op;
    uint8_t pad[3];
    uint32_t arch;
    uint64_t ip, sp;
    union {
        struct {
            uint64_t number, args[6];
        } entry;
        struct {
            int64_t result;
            uint8_t error;
        } exit;
    } data;
};
static void reportTask(int fd, int value) {
    if (fd < 0)
        return;
    while (send(fd, &value, sizeof(value), MSG_NOSIGNAL) < 0 && errno == EINTR) {
    }
}
// PR_SET_SYSCALL_USER_DISPATCH is per-thread. Probing it on this thread is
// exactly what the child will do later, needs no fork/wait pair, and is
// reversible in two syscalls: with a selector byte of 0 (ALLOW) it cannot trap
// this thread's own syscalls, so a signal arriving mid-probe still executes
// normally. The historical fork probe remains selectable for A/B measurement.
static bool sud_probe_fork(void) {
    pid_t probe = ::fork();
    if (probe < 0)
        return false;
    if (probe == 0) {
        unsigned char allow = 0; // SYSCALL_DISPATCH_FILTER_ALLOW
        int enabled = ::prctl(59, 1UL, 0UL, 0UL, &allow);
        int disabled = enabled == 0 ? ::prctl(59, 0UL, 0UL, 0UL, 0UL) : -1;
        ::_exit(enabled == 0 && disabled == 0 ? 0 : 1);
    }
    int status = 0;
    pid_t result;
    do { result = ::waitpid(probe, &status, 0); } while (result < 0 && errno == EINTR);
    return result == probe && WIFEXITED(status) && WEXITSTATUS(status) == 0;
}
static bool sud_probe_inline(void) {
    unsigned char allow = 0; // SYSCALL_DISPATCH_FILTER_ALLOW
    int saved = errno;
    int enabled = ::prctl(59, 1UL, 0UL, 0UL, &allow);
    int disabled = enabled == 0 ? ::prctl(59, 0UL, 0UL, 0UL, 0UL) : -1;
    errno = saved;
    return enabled == 0 && disabled == 0;
}
static bool default_sud_available() {
    struct sigaction action{};
    if (::sigaction(SIGSTKFLT, nullptr, &action) || action.sa_handler != SIG_DFL)
        return false;
    if (::sigaction(SIGSYS, nullptr, &action) ||
        (action.sa_handler != SIG_DFL && action.sa_handler != SIG_IGN))
        return false;
    const char *probe = std::getenv("MINE_SUD_PROBE");
    if (probe && !std::strcmp(probe, "fork"))
        return sud_probe_fork();
    return sud_probe_inline();
}
[[noreturn]] void run_replaced_guest(const std::function<int()> &entry, Execution execution) {
    // The kernel already performed exec, including its signal, descriptor,
    // address-space and thread transitions. Keep this PID for getpid/waitpid
    // and signal status; a translated child needs no SUD or external tracer.
    const bool native = execution == Execution::Native;
    sud_select(native);
    auto memory = mmap(nullptr, sizeof(GuestRanges), PROT_READ | PROT_WRITE,
                       MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (memory == MAP_FAILED)
        throw Error("supervisor_memory", std::strerror(errno), "host");
    shared = new (memory) GuestRanges{};
    if (native) {
        sud_set_metrics(&shared->metrics, sizeof(GuestRanges));
        sud_process_begin();
    }
    const int status = entry();
    if (native) sud_thread_leave();
    std::cout.flush();
    std::cerr.flush();
    ::fflush(nullptr);
    ::_exit(status);
}
int supervise(const std::function<int()> &child, int task_report_fd, Execution execution) {
    const bool native = execution == Execution::Native;
    const char *backend=std::getenv("MINE_SYSCALL_BACKEND");
    if(native && backend && std::strcmp(backend,"ptrace") && std::strcmp(backend,"sud"))
        throw Error("syscall_backend","expected ptrace or sud","input");
    sud_select(native && (backend ? !std::strcmp(backend,"sud") : default_sud_available()));
    const bool untraced = !native || sud_enabled();
    auto memory = mmap(nullptr, sizeof(GuestRanges), PROT_READ | PROT_WRITE,
                       MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    if (memory == MAP_FAILED)
        throw Error("supervisor_memory", std::strerror(errno), "host");
    shared = new (memory) GuestRanges{};
    if (native)
        sud_set_metrics(&shared->metrics,sizeof(GuestRanges));
    pid_t parent=::getpid();
    // Read the parent birth tick once; the identity record needs it and it is
    // otherwise re-read from /proc after fork. 0 means unknown, which the
    // identity builder already refuses rather than inventing a value.
    uint64_t parent_start = untraced ? supervised_start_ticks(parent) : 0;
    pid_t pid = fork();
    if (pid < 0) {
        munmap(memory, sizeof(GuestRanges));
        throw Error("fork", std::strerror(errno), "host");
    }
    if (pid == 0) {
        // PR_SET_PTRACER is not inherited across fork. Keep the existing
        // explicit diagnostic opt-in effective for the executing guest too.
        if (std::getenv("MINE_ALLOW_PTRACE"))
            ::prctl(PR_SET_PTRACER, PR_SET_PTRACER_ANY, 0, 0, 0);
        if(untraced && (::prctl(PR_SET_PDEATHSIG,SIGKILL) || ::getppid()!=parent))::_exit(125);
        if (task_report_fd >= 0)
            close(task_report_fd);
        if (native && !sud_enabled() && ptrace(PTRACE_TRACEME, 0, nullptr, nullptr) < 0) {
            std::cerr << "{\"error\":\"ptrace_unavailable\",\"category\":\"host\",\"message\":"
                         "\"cannot supervise direct Darwin syscalls\"}\n";
            ::_exit(125);
        }
        if(native && !sud_enabled())raise(SIGSTOP);
        if(untraced)while(!shared->identity_ready.load(std::memory_order_acquire))
            ::syscall(SYS_futex,&shared->identity_ready,FUTEX_WAIT,0,nullptr,nullptr,0);
        int status = 125;
        try {
            if(sud_enabled())sud_process_begin();
            status = child();
        } catch (const Error &e) {
            std::cerr << "{\"error\":" << json(e.code) << ",\"category\":" << json(e.category)
                      << ",\"message\":" << json(e.what()) << "}\n";
        } catch (const std::exception &e) {
            std::cerr << "{\"error\":\"runtime_error\",\"category\":\"implementation\",\"message\":"
                      << json(e.what()) << "}\n";
        }
        if(sud_enabled())sud_thread_leave();
        std::cout.flush();
        std::cerr.flush();
        ::fflush(nullptr);
        ::_exit(status);
    }
    int status = 0;
    if(untraced) {
        // Publish the process identity for Workspace on both untraced backends.
        int identity_fd = -1;
        try {
            identity_fd = sud_supervisor_identity(pid, parent_start);
        } catch (...) {
            if (native) {
                ::kill(pid,SIGKILL);while(::waitpid(pid,&status,0)<0 && errno==EINTR){}
                ::munmap(memory,sizeof(GuestRanges));shared=nullptr;throw;
            }
        }
        shared->identity_ready.store(1,std::memory_order_release);
        ::syscall(SYS_futex,&shared->identity_ready,FUTEX_WAKE,1,nullptr,nullptr,0);
        reportTask(task_report_fd,pid);
        pid_t waited;
        do {waited=waitpid(pid,&status,0);}while(waited<0 && errno==EINTR);
        int result=125;
        if(waited==pid) {
            if(WIFEXITED(status))result=WEXITSTATUS(status);
            else if(WIFSIGNALED(status)) {
                result=128+guest_signal_number(WTERMSIG(status));
                std::cerr<<"{\"error\":\"guest_signal\",\"category\":\"program\",\"signal\":"<<guest_signal_number(WTERMSIG(status))<<"}\n";
            }
            int visible_status=status;
            if(WIFSIGNALED(status) && WTERMSIG(status)==SIGSTKFLT)
                visible_status=(status & ~0x7f)|SIGSYS;
            reportTask(task_report_fd,visible_status);
        }
        if (native) sud_report();
        if (identity_fd >= 0) ::close(identity_fd);
        munmap(memory,sizeof(GuestRanges));shared=nullptr;return result;
    }
    if (waitpid(pid, &status, 0) < 0 || !WIFSTOPPED(status)) {
        munmap(memory, sizeof(GuestRanges));
        shared = nullptr;
        return WIFEXITED(status) ? WEXITSTATUS(status) : 125;
    }
    long options = PTRACE_O_TRACESYSGOOD | PTRACE_O_TRACECLONE | PTRACE_O_EXITKILL;
    auto checked = [&](enum __ptrace_request request, pid_t tid, void *address, void *data) {
        if (ptrace(request, tid, address, data) < 0)
            throw Error(errno == ESRCH ? "tracee_exited" : "ptrace", std::strerror(errno), "host");
    };
    std::unordered_set<pid_t> alive{pid};
    std::unordered_map<pid_t, bool> intercepted;
    // Only a positively identified native entry can omit the following exit
    // query. Guest exits must still translate errno and the carry flag.
    std::unordered_map<pid_t, bool> native_exits;
    int result = 125;
    int root_status = 125 << 8;
    try {
        checked(PTRACE_SETOPTIONS, pid, nullptr, reinterpret_cast<void *>(options));
        reportTask(task_report_fd, pid);
        checked(PTRACE_SYSCALL, pid, nullptr, nullptr);
        while (!alive.empty()) {
            pid_t tid = waitpid(-1, &status, __WALL);
            if (tid < 0) {
                if (errno == EINTR)
                    continue;
                throw Error("waitpid", std::strerror(errno), "host");
            }
            if (WIFEXITED(status) || WIFSIGNALED(status)) {
                alive.erase(tid);
                intercepted.erase(tid);
                native_exits.erase(tid);
                if (tid == pid) {
                    root_status = status;
                    result = WIFEXITED(status) ? WEXITSTATUS(status)
                                               : 128 + guest_signal_number(WTERMSIG(status));
                    if (WIFSIGNALED(status))
                        std::cerr
                            << "{\"error\":\"guest_signal\",\"category\":\"program\",\"signal\":"
                            << guest_signal_number(WTERMSIG(status)) << "}\n";
                }
                continue;
            }
            if (!WIFSTOPPED(status))
                continue;
            try {
                int signal = WSTOPSIG(status), deliver = 0;
                if(signal==SIGSEGV || signal==SIGBUS || signal==SIGILL || signal==SIGABRT ||
                   signal==SIGTRAP)trace_fault(tid,signal);
                unsigned event = unsigned(status) >> 16;
                // Signals and ptrace events can alter syscall restart/phase.
                // Re-query after any such stop rather than inferring parity.
                if (event || signal != (SIGTRAP | 0x80)) {
                    auto phase = native_exits.find(tid);
                    if (phase != native_exits.end())
                        phase->second = false;
                }
                if (event == PTRACE_EVENT_CLONE) {
                    unsigned long clone = 0;
                    checked(PTRACE_GETEVENTMSG, tid, nullptr, &clone);
                    alive.insert(pid_t(clone));
                } else if (signal == (SIGTRAP | 0x80)) {
                    auto native = native_exits.find(tid);
                    if (native != native_exits.end() && native->second) {
                        native->second = false;
                        checked(PTRACE_SYSCALL, tid, nullptr, nullptr);
                        continue;
                    }
                    SyscallInfo info{};
                    checked(PTRACE_GET_SYSCALL_INFO, tid, reinterpret_cast<void *>(sizeof(info)),
                            &info);
                    if (info.op == 1 && is_guest(info.ip - 2)) {
                        user_regs_struct regs{};
                        checked(PTRACE_GETREGS, tid, nullptr, &regs);
                        long call = -1;
                        switch (regs.orig_rax) {
                        case 0x2000001:
                            call = SYS_exit_group;
                            break;
                        case 0x2000003:
                            call = SYS_read;
                            break;
                        case 0x2000004:
                            call = SYS_write;
                            break;
                        case 0x2000006:
                            call = SYS_close;
                            break;
                        case 0x2000014:
                            call = SYS_getpid;
                            break;
                        default:
                            std::cerr << "{\"event\":\"unsupported_syscall\",\"category\":"
                                         "\"unsupported\",\"darwin_number\":"
                                      << regs.orig_rax << ",\"result\":\"ENOSYS\"}\n";
                        }
                        // -1 is always suppressed by Linux. Unknown Darwin calls never
                        // reach Linux's same-number syscall; guest receives errno + CF.
                        regs.orig_rax = static_cast<unsigned long long>(call);
                        checked(PTRACE_SETREGS, tid, nullptr, &regs);
                        intercepted[tid] = true;
                    } else if (info.op == 2 && intercepted.erase(tid)) {
                        user_regs_struct regs{};
                        checked(PTRACE_GETREGS, tid, nullptr, &regs);
                        long value = static_cast<long>(regs.rax);
                        if (value < 0 && value >= -4095) {
                            regs.rax = darwin_errno(int(-value));
                            regs.eflags |= 1;
                        } else
                            regs.eflags &= ~1ull;
                        checked(PTRACE_SETREGS, tid, nullptr, &regs);
                    } else if (info.op == 1)
                        native_exits[tid] = true;
                } else if (signal == SIGSTOP) {
                    alive.insert(tid);
                } else
                    deliver = signal;
                checked(PTRACE_SYSCALL, tid, nullptr, reinterpret_cast<void *>(intptr_t(deliver)));
            } catch (const Error &error) {
                // exit_group in one thread can invalidate another thread's
                // pending ptrace stop. Keep it in `alive` and collect its real
                // waitpid exit event; ESRCH is not an invented successful exit.
                if (error.code != "tracee_exited")
                    throw;
            }
        }
    } catch (...) {
        kill(pid, SIGKILL);
        for (auto tid : alive) {
            ptrace(PTRACE_CONT, tid, nullptr, reinterpret_cast<void *>(intptr_t(SIGKILL)));
        }
        while (waitpid(-1, &status, __WALL) > 0) {
        }
        munmap(memory, sizeof(GuestRanges));
        shared = nullptr;
        throw;
    }
    munmap(memory, sizeof(GuestRanges));
    shared = nullptr;
    reportTask(task_report_fd, root_status);
    return result;
}
} // namespace mine
