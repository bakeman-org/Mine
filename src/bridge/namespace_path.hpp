// SPDX-License-Identifier: MIT
#pragma once
#include "loader.hpp"
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fcntl.h>
#include <limits.h>
#include <string>
#include <string_view>
#include <sys/stat.h>
#include <unistd.h>

namespace mine {
namespace namespace_paths {
inline bool prefix(std::string_view text, std::string_view base) {
    return text == base || (text.size() > base.size() && text.starts_with(base) &&
                            text[base.size()] == '/');
}
struct Root {
    const Loader *loader = nullptr;
    static constexpr std::string_view font_mount = "/System/Library/Fonts";
    std::string configured, physical, applications, fonts;
    std::string native(const std::string &logical) const {
        if (!applications.empty() && prefix(logical,"/Applications"))
            return applications+logical.substr(sizeof("/Applications")-1);
        if (!fonts.empty() && prefix(logical, font_mount))
            return fonts + logical.substr(font_mount.size());
        if (prefix(logical, "/System") || prefix(logical, "/usr/lib"))
            return physical + logical;
        // /usr/bin is shared with Linux. A tool supplied by the selected
        // runtime must have the same identity for stat/access/open and exec.
        if (logical.starts_with("/usr/bin/") && logical.find('/', 9) == std::string::npos) {
            std::string bundled=physical+logical;
            struct stat info{};
            if (!::lstat(bundled.c_str(),&info)) return bundled;
        }
        return logical;
    }
    std::string logical(const std::string &path) const {
        if (!applications.empty() && prefix(path,applications)) return "/Applications"+path.substr(applications.size());
        if (!fonts.empty() && prefix(path, fonts))
            return std::string(font_mount) + path.substr(fonts.size());
        for (std::string_view mount : {"/System", "/usr/lib", "/usr/bin"}) {
            std::string mapped = physical + std::string(mount);
            if (prefix(path, mapped)) return std::string(mount) + path.substr(mapped.size());
        }
        return path;
    }
};
inline const Root &root() {
    static thread_local Root cached;
    if (!active_loader) return cached;
    const auto &configured = active_loader->runtime.native();
    if (cached.loader != active_loader || cached.configured != configured) {
        cached.loader = active_loader;
        cached.configured = configured;
        std::error_code error;
        auto value = fs::weakly_canonical(active_loader->runtime, error);
        cached.physical = (error ? active_loader->runtime : value).native();
        // Font URLs returned by CoreText must resolve through all filesystem APIs.
        // ARM installations can share the font data with their sibling runtime.
        cached.fonts.clear();
        if (active_loader->cpu == cpu_arm64) {
            auto fonts = fs::canonical(active_loader->font_directory(), error);
            if (!error) cached.fonts = fonts.native();
        }
        // A Linux machine without a system-wide Applications directory uses
        // the per-user Mine data directory for normal Darwin app installs.
        cached.applications.clear();
        struct stat systemApps{};
        if (::lstat("/Applications",&systemApps)<0 && errno==ENOENT) {
            const char *data=std::getenv("XDG_DATA_HOME"), *home=std::getenv("HOME");
            fs::path base;
            if (data && *data=='/') base=data;
            else if (home && *home=='/') base=fs::path(home)/".local/share";
            if (!base.empty()) cached.applications=(base/"mine/Applications").lexically_normal().native();
        }
        while (cached.physical.size() > 1 && cached.physical.back() == '/')
            cached.physical.pop_back();
    }
    return cached;
}
inline std::string descriptor_directory(int fd) {
    char link[64], path[PATH_MAX + 1];
    if (fd == AT_FDCWD) std::snprintf(link, sizeof(link), "/proc/self/cwd");
    else std::snprintf(link, sizeof(link), "/proc/self/fd/%d", fd);
    auto length = ::readlink(link, path, PATH_MAX);
    if (length < 0 || length == PATH_MAX) return {};
    path[length] = 0;
    std::string value(path);
    // A deleted directory descriptor remains useful to *at syscalls. Do not
    // replace it with a pathname which can no longer name that directory.
    if (value.ends_with(" (deleted)")) return {};
    struct stat type{};
    if (fd != AT_FDCWD && (::fstat(fd, &type) || !S_ISDIR(type.st_mode))) return {};
    return value;
}
inline void prepend(std::deque<std::string> &pending, std::string_view path) {
    std::deque<std::string> parts;
    for (size_t start = 0; start < path.size();) {
        while (start < path.size() && path[start] == '/') ++start;
        auto end = path.find('/', start);
        if (end == path.npos) end = path.size();
        if (end > start) parts.emplace_back(path.substr(start, end - start));
        start = end;
    }
    while (!parts.empty()) {
        pending.push_front(std::move(parts.back()));
        parts.pop_back();
    }
}
inline void parent(std::string &path) {
    auto slash = path.rfind('/');
    path.resize(slash == 0 || slash == path.npos ? 1 : slash);
}
inline std::string append(const std::string &base, const std::string &part) {
    return base == "/" ? base + part : base + "/" + part;
}
inline bool starts_system_namespace(const char *path) {
    // This is only an eligibility check. Actual resolution below still checks
    // every preceding component before processing '..'. An unrelated Linux
    // pathname containing a directory called System or lib is not a mount.
    if (!std::strstr(path, "System") && !std::strstr(path, "lib") && !std::strstr(path, "bin") && !std::strstr(path, "Applications")) return false;
    std::deque<std::string> parts;
    prepend(parts, path);
    std::string current = "/";
    while (!parts.empty()) {
        auto part = std::move(parts.front()); parts.pop_front();
        if (part == ".") continue;
        if (part == "..") parent(current);
        else current = append(current, part);
        if (current == "/System" || current == "/usr/lib" || current == "/usr/bin" || current == "/Applications") return true;
    }
    return false;
}
} // namespace namespace_paths

// Resolve the Darwin system mounts and installed guest tools. Other absolute
// paths stay untouched. Walk components before collapsing '..': a preceding
// symlink can change its meaning, and an absolute symlink target can reenter a
// Darwin mount. Relative *at paths retain their real descriptor outside a mount.
class NamespacePath {
    const char *original_;
    std::string native_;
    bool mapped_ = false;
    int error_ = 0;
  public:
    explicit NamespacePath(const char *path, int fd = AT_FDCWD, bool follow_last = true)
        : original_(path) {
        if (!path || !*path || !active_loader) return;
        if (*path == '/' && !namespace_paths::starts_system_namespace(path)) return;
        const auto &root = namespace_paths::root();
        if (root.physical.empty()) return;
        std::string current;
        bool entered = false;
        if (*path == '/') {
            current = "/";
        } else {
            auto directory = namespace_paths::descriptor_directory(fd);
            if (directory.empty()) return;
            current = root.logical(directory);
            entered = current != directory;
            if (!entered && current != "/usr/bin" && current != "/usr" && current != "/") return;
        }
        std::deque<std::string> pending;
        namespace_paths::prepend(pending, path);
        unsigned links = 0;
        bool trailing = path[std::strlen(path) - 1] == '/';
        while (!pending.empty()) {
            std::string part = std::move(pending.front());
            pending.pop_front();
            if (part == ".") continue;
            if (part == "..") { namespace_paths::parent(current); continue; }
            auto candidate = namespace_paths::append(current, part);
            auto physical = root.native(candidate);
            struct stat type{};
            int found = ::lstat(physical.c_str(), &type);
            if (found && errno == ENOENT && candidate == "/Applications" && !root.applications.empty()) {
                std::error_code createError;
                fs::create_directories(root.applications,createError);
                if (createError) { error_=createError.value(); return; }
                found = ::lstat(physical.c_str(), &type);
            }
            entered |= physical != candidate;
            if (found) {
                // Let the real operation produce its normal ENOENT, ENOTDIR,
                // permissions, or creation result. Preserve unvisited '..'.
                while (!pending.empty()) {
                    candidate += "/" + pending.front(); pending.pop_front();
                }
                if (entered) {
                    native_ = root.native(candidate);
                    if (trailing) native_ += '/';
                    mapped_ = true;
                }
                return;
            }
            if (S_ISLNK(type.st_mode) && (!pending.empty() || follow_last || trailing)) {
                if (++links > 40) { error_ = ELOOP; return; }
                char target[PATH_MAX + 1];
                auto n = ::readlink(physical.c_str(), target, PATH_MAX);
                if (n < 0 || n == PATH_MAX) { error_ = n < 0 ? errno : ENAMETOOLONG; return; }
                target[n] = 0;
                std::string value(target);
                if (pending.empty() && value.ends_with('/')) trailing = true;
                if (!value.empty() && value[0] == '/') {
                    value = root.logical(value);
                    current = "/";
                }
                namespace_paths::prepend(pending, value);
            } else {
                if ((!pending.empty() || trailing) && !S_ISDIR(type.st_mode)) {
                    while (!pending.empty()) {
                        candidate += "/" + pending.front(); pending.pop_front();
                    }
                    if (entered) {
                        native_ = root.native(candidate);
                        if (trailing) native_ += '/';
                        mapped_ = true;
                    }
                    return;
                }
                current = std::move(candidate);
            }
        }
        if (entered) {
            native_ = root.native(current);
            if (trailing && native_.back() != '/') native_ += '/';
            mapped_ = true;
        }
    }
    const char *get() const { return mapped_ ? native_.c_str() : original_; }
    bool mapped() const { return mapped_; }
    int error() const { return error_; }
    std::string &storage() { return native_; }
};
} // namespace mine
