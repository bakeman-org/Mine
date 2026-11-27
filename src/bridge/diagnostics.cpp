// SPDX-License-Identifier: MIT
#include "diagnostics.hpp"
#include "loader.hpp"
#include "process.hpp"
#include <algorithm>
#include <array>
#include <cerrno>
#include <execinfo.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <mutex>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <unistd.h>
#include <vector>

namespace mine {
namespace {
void output(const std::string &message) {
    size_t done = 0;
    while (done < message.size()) {
        auto count = ::write(2, message.data() + done, message.size() - done);
        if (count < 0 && errno == EINTR)
            continue;
        if (count <= 0)
            return;
        done += size_t(count);
    }
}
bool copy_memory(uintptr_t address, void *buffer, size_t size) {
    iovec local{buffer, size}, remote{reinterpret_cast<void *>(address), size};
    return ::process_vm_readv(getpid(), &local, 1, &remote, 1, 0) == ssize_t(size);
}
struct Message {
    std::string text;
    bool unreadable = false, truncated = false;
};
Message read_message(uintptr_t address) {
    Message result;
    if (!address)
        return result;
    while (result.text.size() < 4096) {
        char bytes[256];
        size_t count =
            std::min({sizeof(bytes), size_t(4096 - (address & 4095)), 4096 - result.text.size()});
        if (!copy_memory(address, bytes, count)) {
            result.unreadable = true;
            return result;
        }
        auto end = static_cast<const char *>(std::memchr(bytes, 0, count));
        result.text.append(bytes, end ? size_t(end - bytes) : count);
        if (end)
            return result;
        address += count;
    }
    result.truncated = true;
    return result;
}
std::string fields(const char *name, const Message &message) {
    return ",\"" + std::string(name) + "\":" + json(message.text) + ",\"" + name +
           "_unreadable\":" + (message.unreadable ? "true" : "false") + ",\"" + name +
           "_truncated\":" + (message.truncated ? "true" : "false");
}
void annotations() {
    if (!active_loader)
        return;
    // Fatal diagnostics must not wait for another thread's loader callback.
    std::unique_lock lock(active_loader->mutex, std::try_to_lock);
    if (!lock.owns_lock()) {
        output("{\"event\":\"crash_annotations_unavailable\",\"reason\":\"loader_busy\"}\n");
        return;
    }
    for (const auto &image : active_loader->images)
        for (const auto &segment : image->file.segments)
            for (const auto &section : segment.sections) {
                if (section.name != "__crash_info" || section.size < 56 ||
                    (section.segment != "__DATA" && section.segment != "__DATA_CONST"))
                    continue;
                std::array<uint64_t, 8> words{};
                auto address = image->slide + section.address;
                if (!copy_memory(address, words.data(), 56) || (words[0] != 4 && words[0] != 5))
                    continue;
                if (words[0] == 5 && (section.size < 64 || !copy_memory(address, words.data(), 64)))
                    continue;
                if (!words[1] && !words[4] && !words[7])
                    continue;
                output(
                    "{\"event\":\"crash_annotation\",\"image\":" + json(image->file.path.string()) +
                    ",\"version\":" + std::to_string(words[0]) +
                    fields("message", read_message(words[1])) +
                    fields("message2", read_message(words[4])) +
                    ",\"abort_cause\":" + std::to_string(words[7]) + "}\n");
            }
}
[[noreturn]] void host_abort() {
    try {
        output("{\"event\":\"guest_abort\"}\n");
        if (std::getenv("MINE_TRACE_FAULTS")) {
            /* The guest executes in-process, so host frames include guest image
               addresses. Raw addresses let the caller map frames to slides. */
            void *frames[64];
            int count = ::backtrace(frames, 64);
            std::string line = "{\"event\":\"guest_abort_backtrace\",\"frames\":[";
            char item[48];
            for (int i = 0; i < count; ++i) {
                if (i) line += ',';
                std::snprintf(item, sizeof(item), "\"0x%llx\"",
                              static_cast<unsigned long long>(
                                  reinterpret_cast<uintptr_t>(frames[i])));
                line += item;
            }
            /* The host unwinder cannot follow Apple compact-unwind frames, so
               also scan the live stack for candidate guest return addresses.
               Only mapped executable file ranges are reported, in stack order. */
            struct Mapping {
                uintptr_t start, end;
                bool executable;
                char path[512];
            };
            std::vector<Mapping> maps;
            if (std::FILE *f = std::fopen("/proc/self/maps", "r")) {
                char text[1024];
                while (std::fgets(text, sizeof(text), f)) {
                    Mapping m{};
                    char permissions[8] = {0};
                    int consumed = 0;
                    if (std::sscanf(text, "%llx-%llx %7s %*s %*s %*s%n",
                                    (unsigned long long *)&m.start,
                                    (unsigned long long *)&m.end, permissions,
                                    &consumed) >= 3) {
                        m.executable = std::strchr(permissions, 'x') != nullptr;
                        while (text[consumed] == ' ') ++consumed;
                        std::snprintf(m.path, sizeof(m.path), "%s", text + consumed);
                        size_t length = std::strlen(m.path);
                        while (length && (m.path[length - 1] == '\n')) m.path[--length] = 0;
                        maps.push_back(m);
                    }
                }
                std::fclose(f);
            }
            uintptr_t stack_top = 0;
            for (const auto &m : maps) {
                if (std::strcmp(m.path, "[stack]") == 0)
                    stack_top = m.end;
            }
            if (stack_top) {
                uintptr_t base = reinterpret_cast<uintptr_t>(&maps);
                uintptr_t scanned_bytes = 0;
                bool first = count <= 0;
                while (base + scanned_bytes + sizeof(uintptr_t) <= stack_top &&
                       scanned_bytes < (1ull << 20)) {
                    uintptr_t value = 0;
                    iovec local{&value, sizeof(value)},
                        remote{reinterpret_cast<void *>(base + scanned_bytes), sizeof(value)};
                    if (::process_vm_readv(getpid(), &local, 1, &remote, 1, 0) != ssize_t(sizeof(value)))
                        break;
                    scanned_bytes += sizeof(uintptr_t);
                    bool in_image = false;
                    for (const auto &m : maps) {
                        if (value >= m.start && value < m.end && m.executable) {
                            in_image = true;
                            break;
                        }
                    }
                    if (!in_image) continue;
                    std::snprintf(item, sizeof(item), "%s\"0x%llx\"", first ? "" : ",",
                                  static_cast<unsigned long long>(value));
                    line += item;
                    first = false;
                }
            }
            line += "]}\n";
            output(line);
        }
        annotations();
    } catch (...) { /* Termination must survive diagnostic allocation failure. */
    }
    std::abort();
}
[[noreturn]] void host_abort_reason(uint32_t space, uint64_t code, const char *message,
                                    uint64_t flags) {
    try {
        output("{\"event\":\"abort_reason\",\"namespace\":" + std::to_string(space) +
               ",\"code\":" + std::to_string(code) + ",\"flags\":" + std::to_string(flags) +
               fields("message", read_message(reinterpret_cast<uintptr_t>(message))) + "}\n");
        if (!(flags & 1))
            annotations();
    } catch (...) {
        static constexpr char fallback[] =
            "{\"event\":\"abort_reason\",\"diagnostics_unavailable\":true}\n";
        (void)::write(2, fallback, sizeof(fallback) - 1);
    }
    if (flags & 1) {
        rlimit limit{};
        if (!getrlimit(RLIMIT_CORE, &limit)) {
            limit.rlim_cur = 0;
            (void)setrlimit(RLIMIT_CORE, &limit);
        }
    }
    std::abort();
}
void host_simple_log(int level, const char *facility, const char *message, const char *program) {
    if (!message)
        return;
    int saved = errno;
    if (auto disabled = process_getenv("ASL_DISABLE"); disabled && !std::strcmp(disabled, "1"))
        return;
    const char *path = process_getenv("MINE_SYSLOG_SOCKET");
    if (!path)
        path = "/dev/log";
    sockaddr_un address{};
    address.sun_family = AF_UNIX;
    if (std::strlen(path) >= sizeof(address.sun_path))
        return;
    std::strcpy(address.sun_path, path);
    char timestamp[32] = "-", packet[4096];
    time_t now = ::time(nullptr);
    tm local{};
    if (::localtime_r(&now, &local))
        std::strftime(timestamp, sizeof(timestamp), "%b %e %H:%M:%S", &local);
    int priority = 8 + (level >= 0 && level <= 7 ? level : 7); // Linux LOG_USER + ASL severity.
    int count =
        std::snprintf(packet, sizeof(packet), "<%d>%s %.128s[%ld]: %s%.128s%s%s", priority,
                      timestamp, program ? program : "unknown", long(getpid()), facility ? "[" : "",
                      facility ? facility : "", facility ? "] " : "", message);
    if (count > 0) {
        int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
        if (fd >= 0) {
            (void)sendto(fd, packet, std::min(size_t(count), sizeof(packet) - 1), MSG_NOSIGNAL,
                         reinterpret_cast<const sockaddr *>(&address), sizeof(address));
            (void)close(fd);
        }
    }
    errno = saved;
}
} // namespace
void log_guest_message(int level, const char *facility, const char *message, const char *program) {
    host_simple_log(level, facility, message, program);
}
[[noreturn]] void abort_guest_with_reason(uint32_t space, uint64_t code, const char *message, uint64_t flags) {
    host_abort_reason(space, code, message, flags);
}
uintptr_t diagnostics_symbol(const std::string &name) {
    if (name == "_mine_host_abort")
        return reinterpret_cast<uintptr_t>(&host_abort);
    if (name == "_mine_host_abort_reason")
        return reinterpret_cast<uintptr_t>(&host_abort_reason);
    if (name == "_mine_host_simple_log")
        return reinterpret_cast<uintptr_t>(&host_simple_log);
    return 0;
}
} // namespace mine
