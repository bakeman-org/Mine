// SPDX-License-Identifier: MIT
// Implementation of the host crash reporter declared in crash_report.hpp.
//
// Design notes:
//  * The handlers only use async-signal-safe primitives (write, open, fork,
//    execve, waitpid, raise) and never allocate, because a host fault can
//    interrupt malloc or the guest heap lock.
//  * Symbolization is delegated to a short-lived addr2line child that reads the
//    frame addresses from a pipe. This keeps DWARF parsing out of the handler
//    and gives exact "file:line" output for every frame of the crashing thread.
//  * The module snapshot (from /proc/self/maps, with ELF e_type probing for the
//    PIE load bias) is taken at install time so the handler can convert a
//    runtime PC into the link-time address addr2line expects.
#include "crash_report.hpp"

#include "verbose.hpp"

#include <cerrno>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <ucontext.h>
#include <unistd.h>
#include <unwind.h>

namespace mine {
namespace {
constexpr unsigned max_frames = 64;
constexpr unsigned max_modules = 128;
constexpr unsigned path_capacity = 512;

struct module_range {
    uintptr_t start = 0;
    uintptr_t end = 0;
    uintptr_t bias = 0;
    char path[path_capacity] = "";
};

module_range module_ranges[max_modules];
unsigned module_range_count = 0;

uintptr_t unwind_frames[max_frames];
unsigned unwind_frame_count = 0;

int log_fd = -1;
char log_template[path_capacity] = "";   // either an exact path or "<dir>/mine-crash-%d.log"
bool log_file_enabled = true;
char addr2line_tool[path_capacity] = "";
char exe_path[path_capacity] = "";
bool installed = false;
volatile sig_atomic_t report_in_progress = 0;

alignas(16) char alternate_stack[64 * 1024];

// ---------------------------------------------------------------------------
// Output helpers. Everything goes to stderr (so the terminal shows the report
// immediately) and to the crash log when file logging is available.
// ---------------------------------------------------------------------------
void emit(const char *data, std::size_t length) {
    if (!data || length == 0) return;
    ssize_t ignored = ::write(STDERR_FILENO, data, length);
    (void)ignored;
    if (log_fd >= 0 && log_fd != STDERR_FILENO) {
        ignored = ::write(log_fd, data, length);
        (void)ignored;
    }
}

void emit_text(const char *text) {
    if (text) emit(text, std::strlen(text));
}

void emit_hex(uintptr_t value) {
    char buffer[32];
    const int length = std::snprintf(buffer, sizeof buffer, "0x%llx",
                                     static_cast<unsigned long long>(value));
    if (length > 0) emit(buffer, static_cast<std::size_t>(length));
}

// ---------------------------------------------------------------------------
// Module snapshot and PC -> link-time address conversion.
// ---------------------------------------------------------------------------
uintptr_t elf_load_bias(const char *path, uintptr_t segment_start, uintptr_t file_offset) {
    const int fd = ::open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return segment_start - file_offset;
    unsigned char header[20] = {};
    const ssize_t got = ::read(fd, header, sizeof header);
    ::close(fd);
    if (got >= 18 && header[0] == 0x7f && header[1] == 'E' && header[2] == 'L' && header[3] == 'F') {
        const unsigned type = static_cast<unsigned>(header[16]) | (static_cast<unsigned>(header[17]) << 8);
        // ET_EXEC binaries are mapped at their link-time addresses, ET_DYN
        // (PIE and shared objects) need the load bias removed.
        return type == 2 ? 0 : segment_start - file_offset;
    }
    return segment_start - file_offset;
}

void snapshot_modules() {
    std::FILE *maps = std::fopen("/proc/self/maps", "r");
    if (!maps) return;
    char line[1024];
    while (std::fgets(line, sizeof line, maps)) {
        unsigned long start = 0;
        unsigned long end = 0;
        unsigned long offset = 0;
        char perms[8] = {};
        int consumed = 0;
        if (std::sscanf(line, "%lx-%lx %7s %lx %*s %*s%n", &start, &end, perms, &offset, &consumed) < 4)
            continue;
        if (consumed <= 0 || perms[2] != 'x') continue;
        const char *path = line + consumed;
        while (*path == ' ') ++path;
        std::size_t length = std::strlen(path);
        while (length > 0 && (path[length - 1] == '\n' || path[length - 1] == ' ')) --length;
        if (length == 0 || path[0] != '/') continue;
        if (module_range_count >= max_modules) break;
        module_range &range = module_ranges[module_range_count++];
        range.start = static_cast<uintptr_t>(start);
        range.end = static_cast<uintptr_t>(end);
        if (length >= sizeof range.path) length = sizeof range.path - 1;
        std::memcpy(range.path, path, length);
        range.path[length] = '\0';
        range.bias = elf_load_bias(range.path, range.start, static_cast<uintptr_t>(offset));
    }
    std::fclose(maps);
}

const module_range *find_module(uintptr_t pc) {
    for (unsigned i = 0; i < module_range_count; ++i) {
        const module_range &range = module_ranges[i];
        if (pc >= range.start && pc < range.end) return &range;
    }
    return nullptr;
}

// ---------------------------------------------------------------------------
// Stack unwinding.
// ---------------------------------------------------------------------------
struct unwind_state {
    uintptr_t *frames;
    unsigned count;
    unsigned capacity;
};

_Unwind_Reason_Code unwind_callback(_Unwind_Context *context, void *argument) {
    auto *state = static_cast<unwind_state *>(argument);
    const uintptr_t pc = static_cast<uintptr_t>(_Unwind_GetIP(context));
    if (pc == 0) return _URC_NO_REASON;
    if (state->count == 0 || state->frames[state->count - 1] != pc) {
        if (state->count < state->capacity) state->frames[state->count++] = pc;
    }
    return state->count < state->capacity ? _URC_NO_REASON : _URC_END_OF_STACK;
}

void collect_frames(ucontext_t *context) {
    unwind_frame_count = 0;
#if defined(__x86_64__)
    if (context) {
        const uintptr_t rip = static_cast<uintptr_t>(context->uc_mcontext.gregs[REG_RIP]);
        if (rip) unwind_frames[unwind_frame_count++] = rip;
    }
#elif defined(__aarch64__)
    if (context) unwind_frames[unwind_frame_count++] =
        static_cast<uintptr_t>(context->uc_mcontext.pc);
#endif
    unwind_state state{unwind_frames, unwind_frame_count, max_frames};
    _Unwind_Backtrace(unwind_callback, &state);
    unwind_frame_count = state.count;
    // The first _Unwind frame is the handler itself; drop it.
    if (unwind_frame_count > 1 && unwind_frames[0] == unwind_frames[1]) {
        std::memmove(unwind_frames, unwind_frames + 1, sizeof(uintptr_t) * (unwind_frame_count - 1));
        --unwind_frame_count;
    }
}

// Feeds a run of frames belonging to one module to addr2line and appends its
// output ("address", "function", "file:line") to the crash log.
void symbolize_range(const module_range *range, const uintptr_t *frames, unsigned count) {
    int pipe_fds[2] = {-1, -1};
    if (::pipe(pipe_fds) != 0) return;
    const pid_t child = ::fork();
    if (child == 0) {
        ::close(pipe_fds[1]);
        if (::dup2(pipe_fds[0], STDIN_FILENO) < 0) _exit(127);
        if (log_fd >= 0) {
            ::dup2(log_fd, STDOUT_FILENO);
            ::dup2(log_fd, STDERR_FILENO);
        } else {
            ::dup2(STDERR_FILENO, STDOUT_FILENO);
        }
        ::close(pipe_fds[0]);
        const char *tool = addr2line_tool[0] ? addr2line_tool : "/usr/bin/addr2line";
        ::execl(tool, "addr2line", "-f", "-C", "-a", "-e", range->path, static_cast<char *>(nullptr));
        _exit(127);
    }
    ::close(pipe_fds[0]);
    if (child < 0) {
        ::close(pipe_fds[1]);
        return;
    }
    char buffer[64];
    for (unsigned i = 0; i < count; ++i) {
        const uintptr_t address = frames[i] - range->bias;
        const int length = std::snprintf(buffer, sizeof buffer, "0x%llx\n",
                                         static_cast<unsigned long long>(address));
        if (length > 0 && ::write(pipe_fds[1], buffer, static_cast<std::size_t>(length)) < 0) break;
    }
    ::close(pipe_fds[1]);
    int status = 0;
    while (::waitpid(child, &status, 0) < 0 && errno == EINTR) {
    }
}

void symbolize_frames() {
    unsigned index = 0;
    while (index < unwind_frame_count) {
        const module_range *range = find_module(unwind_frames[index]);
        if (!range) {
            ++index;
            continue;
        }
        unsigned end = index + 1;
        while (end < unwind_frame_count && find_module(unwind_frames[end]) == range) ++end;
        symbolize_range(range, unwind_frames + index, end - index);
        index = end;
    }
}

// ---------------------------------------------------------------------------
// Report body.
// ---------------------------------------------------------------------------
const char *signal_name(int signal) {
    switch (signal) {
    case SIGSEGV: return "SIGSEGV";
    case SIGBUS: return "SIGBUS";
    case SIGILL: return "SIGILL";
    case SIGFPE: return "SIGFPE";
    case SIGABRT: return "SIGABRT";
    default: return "unknown";
    }
}

void dump_verbose_ring() {
    emit_text("--- recent launch events (oldest first) ---\n");
    const unsigned start =
        verbose_ring_cursor.load(std::memory_order_relaxed) % verbose_ring_capacity;
    for (unsigned step = 0; step < verbose_ring_capacity; ++step) {
        const VerboseRingEntry &entry = verbose_ring[(start + step) % verbose_ring_capacity];
        const unsigned sequence = entry.sequence.load(std::memory_order_acquire);
        if (sequence == 0 || (sequence & 1u)) continue;
        emit(entry.text, std::strlen(entry.text));
        emit_text("\n");
    }
}

void dump_registers(ucontext_t *context) {
    emit_text("--- registers ---\n");
#if defined(__x86_64__)
    if (!context) return;
    const greg_t *registers = context->uc_mcontext.gregs;
    static const char *names[] = {"RIP", "RSP", "RBP", "RAX", "RBX", "RCX", "RDX",
                                  "RSI", "RDI", "R08", "R09", "R10", "R11", "R12",
                                  "R13", "R14", "R15"};
    static const int indices[] = {REG_RIP, REG_RSP, REG_RBP, REG_RAX, REG_RBX, REG_RCX,
                                  REG_RDX, REG_RSI, REG_RDI, REG_R8,  REG_R9,  REG_R10,
                                  REG_R11, REG_R12, REG_R13, REG_R14, REG_R15};
    for (unsigned i = 0; i < sizeof indices / sizeof indices[0]; ++i) {
        emit_text(names[i]);
        emit_text("=");
        emit_hex(static_cast<uintptr_t>(registers[indices[i]]));
        emit_text(i + 1 == sizeof indices / sizeof indices[0] ? "\n" : " ");
    }
#else
    (void)context;
#endif
}

int guest_mem_fd = -1;
bool safe_read(uintptr_t address, void *buffer, std::size_t length) {
    if (guest_mem_fd < 0) guest_mem_fd = ::open("/proc/self/mem", O_RDONLY | O_CLOEXEC);
    if (guest_mem_fd < 0) return false;
    const ssize_t got = ::pread(guest_mem_fd, buffer, length, static_cast<off_t>(address));
    return got == static_cast<ssize_t>(length);
}

void dump_memory(uintptr_t address, std::size_t length) {
    emit_text("--- memory @");
    emit_hex(address);
    emit_text(" (");
    char size_text[24];
    const int size_length = std::snprintf(size_text, sizeof size_text, "%zu", length);
    if (size_length > 0) emit(size_text, static_cast<std::size_t>(size_length));
    emit_text(" bytes) ---\n");
    unsigned char buffer[16];
    for (std::size_t offset = 0; offset < length; offset += 16) {
        std::size_t chunk = length - offset;
        if (chunk > sizeof buffer) chunk = sizeof buffer;
        emit_hex(address + offset);
        emit_text(":");
        if (!safe_read(address + offset, buffer, chunk)) {
            emit_text(" <unreadable>\n");
            break;
        }
        for (std::size_t i = 0; i < chunk; ++i) {
            char hex[4];
            const int length_written = std::snprintf(hex, sizeof hex, " %02x", buffer[i]);
            if (length_written > 0) emit(hex, static_cast<std::size_t>(length_written));
        }
        emit_text("\n");
    }
}

void dump_chain(ucontext_t *context) {
#if defined(__x86_64__)
    const uintptr_t global = static_cast<uintptr_t>(context->uc_mcontext.gregs[REG_R13]);
    emit_text("--- guest chain ---\n");
    emit_text("global(R13)=");
    emit_hex(global);
    emit_text("\n");
    uintptr_t object = 0;
    if (!safe_read(global, &object, sizeof object) || object == 0) {
        emit_text("object unreadable/null\n");
        return;
    }
    emit_text("object=");
    emit_hex(object);
    emit_text("\n");
    dump_memory(object, 96);
    uintptr_t member = 0;
    if (!safe_read(object + 0x10, &member, sizeof member) || member == 0) {
        emit_text("member(+0x10) unreadable/null\n");
        return;
    }
    emit_text("member(+0x10)=");
    emit_hex(member);
    emit_text("\n");
    dump_memory(member, 96);
#else
    (void)context;
#endif
}

int open_crash_log() {
    if (!log_file_enabled) return -1;
    char path[path_capacity + 32];
    if (std::strstr(log_template, "%d"))
        std::snprintf(path, sizeof path, log_template, static_cast<int>(::getpid()));
    else
        std::snprintf(path, sizeof path, "%s", log_template);
    return ::open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
}

void crash_handler(int signal, siginfo_t *info, void *context_pointer) {
    if (report_in_progress) {
        ::signal(signal, SIG_DFL);
        ::raise(signal);
        return;
    }
    report_in_progress = 1;
    // Restore the default disposition: a second fault while reporting must
    // terminate the process instead of looping in this handler.
    struct sigaction fallback = {};
    fallback.sa_handler = SIG_DFL;
    sigemptyset(&fallback.sa_mask);
    ::sigaction(signal, &fallback, nullptr);

    log_fd = open_crash_log();

    auto *context = static_cast<ucontext_t *>(context_pointer);
    char header[512];
    const int header_length = std::snprintf(
        header, sizeof header,
        "\n==== mine host crash pid=%ld tid=%ld signal=%d (%s) code=%d fault=%p ====\n"
        "time=%lld exe=%s\n",
        static_cast<long>(::getpid()), static_cast<long>(::syscall(SYS_gettid)), signal,
        signal_name(signal), info ? info->si_code : 0,
        info ? static_cast<void *>(info->si_addr) : nullptr,
        static_cast<long long>(std::time(nullptr)), exe_path);
    if (header_length > 0)
        emit(header, static_cast<std::size_t>(header_length) < sizeof header
                         ? static_cast<std::size_t>(header_length)
                         : sizeof header - 1);

    dump_verbose_ring();
    if (std::getenv("MINE_CRASH_REGISTERS"))
        dump_registers(context);
    if (std::getenv("MINE_CRASH_STACK_DUMP")) {
        auto *ctx = static_cast<ucontext_t *>(context);
        const uintptr_t sp = static_cast<uintptr_t>(ctx->uc_mcontext.gregs[REG_RSP]);
        emit_text("--- stack words ---\n");
        const uintptr_t *words = reinterpret_cast<const uintptr_t *>(sp);
        for (unsigned i = 0; i < 256; ++i) {
            emit_hex(words[i]);
            emit_text(i % 4 == 3 ? "\n" : " ");
        }
        emit_text("\n--- end stack words ---\n");
    }
    if (std::getenv("MINE_CRASH_CHAIN"))
        dump_chain(static_cast<ucontext_t *>(context));

    collect_frames(context);
    emit_text("--- host backtrace ---\n");
    for (unsigned i = 0; i < unwind_frame_count; ++i) {
        const uintptr_t pc = unwind_frames[i];
        const module_range *range = find_module(pc);
        char line[160];
        const int length = std::snprintf(
            line, sizeof line, "#%02u ", i);
        if (length > 0) emit(line, static_cast<std::size_t>(length));
        emit_hex(pc);
        if (range) {
            emit_text(" ");
            emit_text(range->path);
            emit_text("+");
            emit_hex(pc - range->start);
        }
        emit_text("\n");
    }

    emit_text("--- source locations (addr2line) ---\n");
    symbolize_frames();
    emit_text("--- end of crash report ---\n");

    if (log_fd >= 0) {
        ::close(log_fd);
        log_fd = -1;
    }
    ::signal(signal, SIG_DFL);
    ::raise(signal);
    _exit(128 + signal);
}

void install_handler(int signal) {
    struct sigaction action = {};
    action.sa_sigaction = crash_handler;
    action.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigfillset(&action.sa_mask);
    if (::sigaction(signal, &action, nullptr) != 0) return;
}

bool make_directories(const char *path) {
    char buffer[path_capacity];
    std::snprintf(buffer, sizeof buffer, "%s", path);
    for (char *cursor = buffer + 1; *cursor; ++cursor) {
        if (*cursor != '/') continue;
        *cursor = '\0';
        if (::mkdir(buffer, 0755) != 0 && errno != EEXIST) {
            *cursor = '/';
            return false;
        }
        *cursor = '/';
    }
    return ::mkdir(buffer, 0755) == 0 || errno == EEXIST;
}

void resolve_log_destination() {
    const char *requested = std::getenv("MINE_CRASH_LOG");
    if (requested && (std::strcmp(requested, "0") == 0 || std::strcmp(requested, "none") == 0)) {
        log_file_enabled = false;
        log_template[0] = '\0';
        return;
    }
    if (requested && *requested) {
        std::snprintf(log_template, sizeof log_template, "%s", requested);
        return;
    }
    const char *state = std::getenv("XDG_STATE_HOME");
    if (state && *state) {
        std::snprintf(log_template, sizeof log_template, "%s/mine", state);
    } else {
        const char *home = std::getenv("HOME");
        if (home && *home)
            std::snprintf(log_template, sizeof log_template, "%s/.local/state/mine", home);
        else
            std::snprintf(log_template, sizeof log_template, "/tmp");
    }
    make_directories(log_template);
    const std::size_t used = std::strlen(log_template);
    std::snprintf(log_template + used, sizeof log_template - used, "/mine-crash-%%d.log");
}

void resolve_tools() {
    const char *candidates[] = {"/usr/bin/addr2line", "/bin/addr2line", "/usr/local/bin/addr2line"};
    for (const char *candidate : candidates) {
        if (::access(candidate, X_OK) == 0) {
            std::snprintf(addr2line_tool, sizeof addr2line_tool, "%s", candidate);
            return;
        }
    }
    const ssize_t length = ::readlink("/proc/self/exe", exe_path, sizeof exe_path - 1);
    if (length > 0) exe_path[length] = '\0';
}
} // namespace

void install_crash_reporter() {
    if (installed) return;
    installed = true;

    const ssize_t length = ::readlink("/proc/self/exe", exe_path, sizeof exe_path - 1);
    if (length > 0) exe_path[length] = '\0';
    resolve_tools();
    resolve_log_destination();
    snapshot_modules();

    stack_t stack = {};
    stack.ss_sp = alternate_stack;
    stack.ss_size = sizeof alternate_stack;
    stack.ss_flags = 0;
    ::sigaltstack(&stack, nullptr);

    for (int signal : {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT}) install_handler(signal);

    if (verbose_enabled()) {
        verbose_event("crash", std::string("crash reporter installed, log=") +
                                    (log_file_enabled ? log_template : std::string("disabled")));
    }
}

const char *crash_log_path() { return log_template; }

void crash_reporter_note(const char *what, unsigned long long value) {
    if (log_fd < 0) return;
    char line[256];
    const int length = std::snprintf(line, sizeof line, "note: %s=0x%llx\n", what ? what : "?",
                                     value);
    if (length > 0) emit(line, static_cast<std::size_t>(length));
}
} // namespace mine
