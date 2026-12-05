// SPDX-License-Identifier: MIT
// Read-only disk-image resolution for the CLI. A .dmg input is attached with
// the same host helpers the guest hdiutil drives (7z for compressed HFS
// partitions, the apfs-fuse reader for APFS) and the first top-level .app
// bundle under a mounted partition is returned. Attach records reuse the
// guest disk-image cache layout, so hdiutil info and detach keep managing
// images attached here.
#pragma once
#include "common.hpp"
#include "verbose.hpp"
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include <algorithm>
#include <cctype>
#include <charconv>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <utility>
#include <vector>

namespace mine {
namespace fs = std::filesystem;

// Run a host helper, capturing standard output into a string or redirecting
// it to a file descriptor. Standard error passes through to the launcher.
inline bool run_helper(const std::string &tool, const std::vector<std::string> &arguments,
                       std::string *output, int output_fd = -1) {
    if (output && output_fd >= 0) return false;
    int fds[2] = {-1, -1};
    if (output && ::pipe(fds)) return false;
    std::vector<char *> argv;
    argv.push_back(const_cast<char *>(tool.c_str()));
    for (const auto &argument : arguments) argv.push_back(const_cast<char *>(argument.c_str()));
    argv.push_back(nullptr);
    pid_t pid = ::fork();
    if (pid < 0) {
        if (fds[0] >= 0) {
            ::close(fds[0]);
            ::close(fds[1]);
        }
        return false;
    }
    if (!pid) {
        if (output) {
            ::close(fds[0]);
            ::dup2(fds[1], 1);
            ::close(fds[1]);
        } else if (output_fd >= 0)
            ::dup2(output_fd, 1);
        int null = ::open("/dev/null", O_WRONLY);
        if (null >= 0) ::dup2(null, 2);
        ::execv(tool.c_str(), argv.data());
        _exit(127);
    }
    if (fds[1] >= 0) ::close(fds[1]);
    if (output) {
        output->clear();
        char buffer[65536];
        ssize_t read_bytes;
        while ((read_bytes = ::read(fds[0], buffer, sizeof(buffer))) > 0)
            output->append(buffer, size_t(read_bytes));
        ::close(fds[0]);
    }
    int status = 0, waited;
    do {
        waited = ::waitpid(pid, &status, 0);
    } while (waited < 0 && errno == EINTR);
    // A process-wide SIGCHLD reaper may have collected the child already.
    if (waited < 0 && errno == ECHILD) return true;
    return WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

inline std::string trim(const std::string &value) {
    auto begin = value.find_first_not_of(" \t\r\n");
    if (begin == value.npos) return {};
    auto end = value.find_last_not_of(" \t\r\n");
    return value.substr(begin, end - begin + 1);
}

inline bool directly_mounted(const fs::path &path) {
    struct stat directory, parent;
    return ::stat(path.c_str(), &directory) == 0 &&
           ::stat(path.parent_path().c_str(), &parent) == 0 && directory.st_dev != parent.st_dev;
}

inline std::string xml_text(const std::string &value) {
    std::string out;
    for (char c : value) {
        if (c == '&') out += "&amp;";
        else if (c == '<') out += "&lt;";
        else if (c == '>') out += "&gt;";
        else out += c;
    }
    return out;
}

inline bool write_plist(const fs::path &file, const std::vector<std::pair<std::string, std::string>> &fields) {
    std::ofstream stream(file, std::ios::binary | std::ios::trunc);
    if (!stream) return false;
    stream << "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
              "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
              "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
              "<plist version=\"1.0\">\n<dict>\n";
    for (const auto &field : fields)
        stream << "\t<key>" << xml_text(field.first) << "</key>\n\t<string>"
               << xml_text(field.second) << "</string>\n";
    stream << "</dict>\n</plist>\n";
    return bool(stream);
}

// The guest NSCachesDirectory maps to $XDG_CACHE_HOME/mine or ~/.cache/mine;
// reuse it so attach records stay visible to the guest hdiutil.
inline fs::path image_cache() {
    const char *base = ::getenv("XDG_CACHE_HOME");
    if (base && *base && base[0] == '/') return fs::path(base) / "mine/disk-images";
    base = ::getenv("HOME");
    if (!base || !*base)
        throw Error("disk_image", "cannot locate a home directory for the disk-image cache", "system");
    return fs::path(base) / ".cache/mine/disk-images";
}

inline fs::path make_mount_folder(const fs::path &cache) {
    const std::string pattern = (cache / "mount.XXXXXX").string();
    std::vector<char> buffer(pattern.begin(), pattern.end());
    buffer.push_back('\0');
    if (!::mkdtemp(buffer.data()))
        throw Error("disk_image", std::string("cannot create mount folder: ") + std::strerror(errno), "system");
    return buffer.data();
}

// Read one string field out of an origin.plist record written here or by the
// guest hdiutil.
inline std::string plist_field(const fs::path &file, const std::string &key) {
    std::ifstream stream(file);
    if (!stream) return {};
    std::string text((std::istreambuf_iterator<char>(stream)), {});
    const std::string tag = "<key>" + xml_text(key) + "</key>";
    auto position = text.find(tag);
    if (position == text.npos) return {};
    position = text.find("<string>", position + tag.size());
    if (position == text.npos) return {};
    auto end = text.find("</string>", position + 8);
    if (end == text.npos) return {};
    std::string value = text.substr(position + 8, end - position - 8);
    size_t out = 0;
    for (size_t in = 0; in < value.size(); ++in) {
        if (value.compare(in, 5, "&amp;") == 0) value[out++] = '&', in += 4;
        else if (value.compare(in, 4, "&lt;") == 0) value[out++] = '<', in += 3;
        else if (value.compare(in, 4, "&gt;") == 0) value[out++] = '>', in += 3;
        else value[out++] = value[in];
    }
    value.resize(out);
    return value;
}

// Loop devices are owned by udisks2; recover the one backed by a record's
// decoded image and the filesystem mount created on it.
struct LoopAttachment {
    std::string device;
    std::string target;
};

inline LoopAttachment find_loop_attachment(const fs::path &backing) {
    LoopAttachment found;
    if (backing.empty()) return found;
    std::error_code iterated;
    for (fs::directory_iterator it("/sys/class/block", iterated), end; !iterated && it != end; it.increment(iterated)) {
        std::ifstream mapping(it->path() / "loop/backing_file");
        if (!mapping) continue;
        std::string recorded;
        std::getline(mapping, recorded);
        if (trim(recorded) != backing) continue;
        found.device = "/dev/" + it->path().filename().string();
        std::string target;
        run_helper("/usr/bin/findmnt", {"-no", "TARGET", "--source", found.device}, &target);
        found.target = trim(target);
        return found;
    }
    return found;
}

struct ImagePartition {
    std::string path;   // 7z entry name, e.g. "4.hfs"
    uint64_t size = 0;  // decoded partition size in bytes
    bool apfs = false;  // Apple_APFS marker appears in the comment, not the path
};

// Partition entries reported by 7z for this image that carry a macOS volume.
// Depending on the 7z version, the Apple_HFS/Apple_APFS marker appears in the
// entry path itself or only in its comment line, so whole blocks are checked.
inline std::vector<ImagePartition> image_partitions(const std::string &image) {
    verbose_event("image", "listing disk image partitions");
    std::string listing;
    if (!run_helper("/usr/bin/7z", {"l", "-ba", "-slt", "-tDMG", "--", image}, &listing))
        throw Error("disk_image", "cannot list disk image partitions", "input");
    std::vector<ImagePartition> partitions;
    std::string path, block;
    uint64_t size = 0;
    auto flush = [&]() {
        if (path.empty()) return;
        const std::string entry = path + '\n' + block;
        if (entry.find("Apple_HFS") != entry.npos || entry.find("Apple_APFS") != entry.npos) {
            const bool apfs = entry.find("Apple_APFS") != entry.npos;
            partitions.push_back({path, size, apfs});
            verbose_event("image", "found " + std::string(apfs ? "Apple_APFS" : "Apple_HFS") +
                            " partition " + path);
        }
        path.clear();
        block.clear();
        size = 0;
    };
    size_t position = 0;
    while (position <= listing.size()) {
        auto end = listing.find('\n', position);
        std::string line = trim(listing.substr(position, end == listing.npos ? std::string::npos : end - position));
        if (line.empty())
            flush();
        else if (line.starts_with("Path = ")) {
            flush();
            path = line.substr(7);
        } else if (line.starts_with("Size = ")) {
            std::from_chars(line.data() + 7, line.data() + line.size(), size);
            block += line + '\n';
        } else
            block += line + '\n';
        if (end == listing.npos) break;
        position = end + 1;
    }
    flush();
    return partitions;
}

struct ImageEntity {
    std::string kind;   // Apple_APFS or Apple_HFS
    std::string image;  // resolved .dmg the volume was attached from
    fs::path folder;    // mount.XXXXXX cache folder owning the attachment
    fs::path mount;     // volume root visible to applications
    std::string device; // loop device for HFS partitions, empty for APFS
    fs::path backing;   // decoded image behind the loop device, empty for APFS
};

// Returns false when something still holds the volume open: the record is then
// left intact so a later launch can reuse it instead of deleting a live mount.
inline bool detach_mounted_entity(const ImageEntity &entity) {
    if (entity.kind == "Apple_APFS") {
        const fs::path volume = entity.folder / "volume";
        if (directly_mounted(volume)) {
            run_helper("/usr/bin/fusermount3", {"-u", "--", volume.string()}, nullptr);
            if (directly_mounted(volume)) {
                verbose_event("image", "volume still busy, keeping " + volume.string());
                return false;
            }
        }
    } else if (!entity.device.empty()) {
        run_helper("/usr/bin/udisksctl", {"unmount", "--no-user-interaction", "-b", entity.device}, nullptr);
        std::string target;
        run_helper("/usr/bin/findmnt", {"-no", "TARGET", "--source", entity.device}, &target);
        if (!trim(target).empty()) {
            verbose_event("image", "device still busy, keeping " + entity.device);
            return false;
        }
        run_helper("/usr/bin/udisksctl", {"loop-delete", "--no-user-interaction", "-b", entity.device}, nullptr);
    }
    std::error_code ignored;
    fs::remove_all(entity.folder, ignored);
    return true;
}

inline pid_t proc_parent(const std::string &stat_line) {
    const auto closing = stat_line.rfind(')');
    if (closing == std::string::npos) return 0;
    const char *position = stat_line.c_str() + closing + 1;
    while (*position == ' ') ++position; // process state
    while (*position && *position != ' ') ++position;
    while (*position == ' ') ++position;
    return pid_t(std::strtol(position, nullptr, 10));
}

// Launchers are invoked with the image path as typed, which need not be the
// absolute one recorded for the attachment, so arguments are compared by name.
inline bool command_names_image(const std::string &command, const std::string &image) {
    const fs::path wanted = fs::path(image).filename();
    size_t start = 0;
    while (start < command.size()) {
        const size_t end = command.find(' ', start);
        const size_t stop = end == std::string::npos ? command.size() : end;
        if (fs::path(command.substr(start, stop - start)).filename() == wanted) return true;
        start = stop + 1;
    }
    return false;
}

// Detaching a volume another launcher is still running from would pull the
// filesystem out from under it, so the last launcher using an image cleans up.
inline bool image_attached_by_other_launcher(const std::string &image) {
    if (image.empty()) return false;
    const pid_t self = ::getpid();
    char self_exe[PATH_MAX];
    const ssize_t self_length = ::readlink("/proc/self/exe", self_exe, sizeof(self_exe) - 1);
    if (self_length <= 0) return false;
    self_exe[self_length] = '\0';
    std::error_code iterated;
    for (fs::directory_iterator it("/proc", iterated), end; !iterated && it != end; it.increment(iterated)) {
        char *end_of_pid = nullptr;
        const std::string name = it->path().filename().string();
        const long pid = std::strtol(name.c_str(), &end_of_pid, 10);
        if (pid <= 0 || !end_of_pid || *end_of_pid || pid_t(pid) == self) continue;
        // Only another copy of this launcher can hold an attachment; shells and
        // editors also mention the image path in their command lines.
        char candidate_exe[PATH_MAX];
        const ssize_t candidate_length = ::readlink((it->path() / "exe").c_str(), candidate_exe,
                                                    sizeof(candidate_exe) - 1);
        if (candidate_length != self_length) continue;
        candidate_exe[candidate_length] = '\0';
        if (std::strcmp(candidate_exe, self_exe) != 0) continue;
        std::ifstream stat(it->path() / "stat");
        std::string line;
        if (!stat || !std::getline(stat, line)) continue;
        // Guests forked by this launcher inherit its command line but not its work.
        if (proc_parent(line) == self) continue;
        std::ifstream cmdline(it->path() / "cmdline", std::ios::binary);
        if (!cmdline) continue;
        std::string command((std::istreambuf_iterator<char>(cmdline)), {});
        for (char &c : command)
            if (!c) c = ' ';
        if (command_names_image(command, image)) return true;
    }
    return false;
}

inline void release_if_unused(const ImageEntity &entity) {
    if (!image_attached_by_other_launcher(entity.image)) detach_mounted_entity(entity);
}

// Releases every attachment left by a launch, on the normal return path and
// while an exception unwinds, so mounts never outlive the process.
struct AttachmentGuard {
    std::vector<ImageEntity> entities;
    AttachmentGuard() = default;
    AttachmentGuard(const AttachmentGuard &) = delete;
    AttachmentGuard &operator=(const AttachmentGuard &) = delete;
    ~AttachmentGuard() {
        for (auto &entity : entities) release_if_unused(entity);
    }
};

// A previously attached image is reused instead of decoded and mounted again,
// so repeated launches of the same .dmg are fast and do not accumulate mounts.
// A record whose mount disappeared is discarded here rather than leaked.
inline bool reuse_existing_attachment(const fs::path &cache, const std::string &image, ImageEntity &entity) {
    std::error_code iterated;
    for (fs::directory_iterator it(cache, iterated), end; !iterated && it != end; it.increment(iterated)) {
        const fs::path folder = it->path();
        std::error_code probe;
        if (!it->is_directory(probe) || plist_field(folder / "origin.plist", "image-path") != image) continue;
        // APFS records mount the FUSE volume in place under the folder.
        const fs::path volume = folder / "volume";
        if (directly_mounted(volume) && fs::is_directory(volume / "root")) {
            entity.kind = "Apple_APFS";
            entity.image = image;
            entity.folder = folder;
            entity.mount = volume / "root";
            verbose_event("image", "reusing attached APFS volume " + entity.mount.string());
            return true;
        }
        // HFS records own a loop device backed by their decoded partition.
        fs::path backing = plist_field(folder / "origin.plist", "backing-path");
        if (backing.empty()) backing = folder / "volume.img";
        const LoopAttachment loop = find_loop_attachment(backing);
        if (!loop.device.empty() && !loop.target.empty()) {
            entity.kind = "Apple_HFS";
            entity.image = image;
            entity.folder = folder;
            entity.device = loop.device;
            entity.backing = backing;
            entity.mount = loop.target;
            verbose_event("image", "reusing mounted loop volume " + loop.target);
            return true;
        }
        if (!loop.device.empty())
            run_helper("/usr/bin/udisksctl", {"loop-delete", "--no-user-interaction", "-b", loop.device}, nullptr);
        std::error_code ignored;
        fs::remove_all(folder, ignored);
    }
    return false;
}

// Compressed UDIF partitions are decoded to a plain read-only image and
// handed to the kernel filesystem driver through udisks2, matching the guest
// hdiutil path. Decoded partitions persist in a content-addressed cache so a
// later launch of the same image skips the multi-second decode.
// Compressed UDIF partitions are decoded to a plain read-only image, sharing
// a content-addressed cache so a later launch of the same image skips the
// multi-second decode.
inline fs::path decode_partition(const std::string &image, const ImagePartition &part, const fs::path &cache) {
    if (!part.size) return {};
    std::string name;
    for (char c : part.path) name += std::isalnum((unsigned char)c) ? c : '_';
    struct stat modified;
    std::string stamp = std::to_string(part.size);
    if (!::stat(image.c_str(), &modified)) stamp += "-" + std::to_string((long long)modified.st_mtime);
    const fs::path decoded = cache / "decoded" / (name + "-" + stamp + ".img");
    std::error_code created;
    fs::create_directories(cache / "decoded", created);
    if (fs::is_regular_file(decoded)) {
        verbose_event("image", "decode cache hit " + decoded.string());
        return decoded;
    }
    std::string pattern = (cache / "decoded/decode.XXXXXX").string();
    std::vector<char> buffer(pattern.begin(), pattern.end());
    buffer.push_back('\0');
    const int temporary = ::mkstemp(buffer.data());
    if (temporary < 0) return {};
    verbose_event("image", "decoding partition " + part.path + " (" + std::to_string(part.size) + " bytes)");
    // Large partitions decode for tens of seconds; keep 7z progress on
    // the launcher's standard error while the stream fills the image.
    const bool ok = run_helper("/usr/bin/7z",
                               {"x", "-so", "-bsp2", "-bso0", "-tDMG", "--", image, part.path},
                               nullptr, temporary);
    ::close(temporary);
    std::error_code renamed;
    if (!ok) {
        fs::remove(buffer.data(), renamed);
        return {};
    }
    fs::rename(buffer.data(), decoded, renamed);
    if (renamed) return {};
    verbose_event("image", "cached decoded partition " + decoded.string());
    return decoded;
}

inline bool mount_hfs_partition(const std::string &image, const ImagePartition &part, ImageEntity &entity,
                                const fs::path &cache) {
    fs::path backing;
    if (part.size) {
        const fs::path decoded = decode_partition(image, part, cache);
        if (decoded.empty())
            return false;
        backing = decoded;
    } else
        backing = entity.folder / "volume.img";
    entity.backing = backing;
    if (!write_plist(entity.folder / "origin.plist",
                     {{"image-path", image}, {"backing-path", backing.string()}}))
        return false;
    std::string description;
    if (!run_helper("/usr/bin/udisksctl",
                    {"loop-setup", "--no-user-interaction", "--read-only", "--file", backing.string()},
                    &description))
        return false;
    auto dev = description.rfind("/dev/loop");
    if (dev == description.npos) return false;
    size_t end = dev + 9;
    while (end < description.size() && description[end] >= '0' && description[end] <= '9') ++end;
    if (end == size_t(dev + 9)) return false;
    entity.device = description.substr(dev, end - dev);
    std::string mounted;
    if (!run_helper("/usr/bin/udisksctl", {"mount", "--no-user-interaction", "-b", entity.device, "-o", "ro"},
                    &mounted))
        return false;
    std::string target;
    run_helper("/usr/bin/findmnt", {"-no", "TARGET", "--source", entity.device}, &target);
    target = trim(target);
    if (target.empty()) return false;
    entity.mount = target;
    return true;
}

// APFS volumes are presented in place by the FUSE reader. Its UDIF decoder
// only covers ADC/zlib/bzip2/LZFSE chunks, so newer images are first decoded
// with 7z (sharing the cache with HFS) and handed over as a raw image.
inline bool mount_apfs_partition(const std::string &image, const ImagePartition &part,
                                 const fs::path &apfs_helper, ImageEntity &entity,
                                 const fs::path &cache) {
    const fs::path volume = entity.folder / "volume";
    if (::mkdir(volume.c_str(), 0700) && errno != EEXIST) return false;
    const fs::path backing = decode_partition(image, part, cache);
    if (backing.empty()) return false;
    entity.backing = backing;
    if (!write_plist(entity.folder / "origin.plist",
                     {{"image-path", image}, {"backing-path", backing.string()}, {"driver", "apfs-fuse"}}))
        return false;
    // The reader selects its UDIF backend by extension, so callers may cache
    // a valid disk image under an arbitrary temporary name.
    if (!run_helper(apfs_helper.string(), {backing.string(), volume.string()}, nullptr)) return false;
    return directly_mounted(volume);
}

// The guest maps /Applications onto a per-user directory when the host has no
// system-wide Applications folder (see bridge/namespace_path.hpp), so
// installing a disk image copies its bundle there exactly like a Finder drag.
inline fs::path applications_directory() {
    struct stat system {};
    if (::lstat("/Applications", &system) == 0) return "/Applications";
    const char *data = ::getenv("XDG_DATA_HOME");
    if (data && data[0] == '/') return fs::path(data) / "mine/Applications";
    const char *home = ::getenv("HOME");
    if (home && home[0] == '/') return fs::path(home) / ".local/share/mine/Applications";
    return {};
}

// Identifies one version of a disk image by path, size and modification time,
// so an installed bundle stays in use until the image itself changes.
inline std::string image_identity(const std::string &image) {
    struct stat info {};
    if (::stat(image.c_str(), &info)) return {};
    return std::to_string((long long)info.st_size) + "-" + std::to_string((long long)info.st_mtime);
}

inline fs::path install_records(const fs::path &applications) {
    return applications / ".mine/installed";
}

// Returns the bundle previously installed from this exact image. Launching it
// needs neither the mounted volume nor the decoded partition, which is what
// makes repeated launches of a .dmg fast.
inline fs::path installed_bundle_for_image(const std::string &image, const fs::path &applications) {
    if (applications.empty()) return {};
    const std::string identity = image_identity(image);
    if (identity.empty()) return {};
    std::error_code iterated;
    for (fs::directory_iterator it(install_records(applications), iterated), end;
         !iterated && it != end; it.increment(iterated)) {
        if (it->path().extension() != ".plist") continue;
        if (plist_field(it->path(), "image-path") != image) continue;
        if (plist_field(it->path(), "image-identity") != identity) continue;
        const fs::path installed = plist_field(it->path(), "installed-path");
        std::error_code probe;
        if (installed.empty() || !fs::is_directory(installed, probe)) continue;
        verbose_event("image", "reusing installed bundle " + installed.string());
        return installed;
    }
    return {};
}

// Copies the distributed bundle into the applications directory and records
// the image it came from. The copy is staged and renamed so a failed install
// never leaves a half-written bundle behind. An empty result means the caller
// should keep running from the mounted volume instead.
inline fs::path install_bundle(const fs::path &bundle, const std::string &image,
                               const fs::path &applications) {
    if (applications.empty() || bundle.empty()) return {};
    const std::string identity = image_identity(image);
    if (identity.empty()) return {};
    std::error_code created;
    fs::create_directories(applications / ".mine", created);
    if (!fs::is_directory(applications / ".mine")) return {};
    const fs::path destination = applications / bundle.filename();
    std::fprintf(stderr, "mine: installing %s ...\n", bundle.filename().string().c_str());
    std::string pattern = (applications / ".mine/install.XXXXXX").string();
    std::vector<char> buffer(pattern.begin(), pattern.end());
    buffer.push_back('\0');
    if (!::mkdtemp(buffer.data())) return {};
    const fs::path staging = buffer.data();
    const fs::path staged = staging / bundle.filename();
    std::error_code probe;
    const bool copied = run_helper("/usr/bin/cp", {"-a", "--", bundle.string(), staging.string()}, nullptr) &&
                        fs::is_directory(staged, probe);
    if (!copied) {
        std::error_code ignored;
        fs::remove_all(staging, ignored);
        verbose_event("image", "cannot copy " + bundle.string() + " into " + applications.string());
        return {};
    }
    std::error_code replaced;
    fs::remove_all(destination, replaced);
    fs::rename(staged, destination, replaced);
    std::error_code ignored;
    fs::remove_all(staging, ignored);
    if (replaced) return {};
    fs::create_directories(install_records(applications), ignored);
    const fs::path record = install_records(applications) / (bundle.filename().string() + ".plist");
    if (!write_plist(record, {{"image-path", image},
                              {"image-identity", identity},
                              {"installed-path", destination.string()}}))
        return {};
    std::fprintf(stderr, "mine: installed %s\n", destination.string().c_str());
    return destination;
}

// The returned path lives inside a mounted volume; every attachment backing it
// is appended to `attached` so the caller can detach them when it exits.
inline fs::path resolve_disk_image(const fs::path &input, const fs::path &apfs_helper,
                                   AttachmentGuard &attached) {
    char *real = ::realpath(input.c_str(), nullptr);
    if (!real)
        throw Error("disk_image", "cannot resolve disk image " + input.string(), "input");
    const std::string image = real;
    ::free(real);
    verbose_event("image", "resolving disk image " + image);
    if (!fs::is_regular_file(apfs_helper))
        throw Error("disk_image", "missing APFS image reader " + apfs_helper.string(), "system");
    const fs::path cache = image_cache();
    std::error_code created;
    fs::create_directories(cache, created);
    if (!fs::is_directory(cache))
        throw Error("disk_image", "cannot create disk-image cache " + cache.string(), "system");
    // A live attachment from an earlier launch of the same image is reused.
    ImageEntity reused;
    if (reuse_existing_attachment(cache, image, reused)) {
        std::vector<fs::path> bundles;
        std::error_code iterated;
        for (fs::directory_iterator it(reused.mount, iterated), end; !iterated && it != end; it.increment(iterated)) {
            std::error_code probe;
            if (it->path().extension() == ".app" && fs::is_directory(it->path(), probe))
                bundles.push_back(it->path());
        }
        if (!iterated && !bundles.empty()) {
            std::sort(bundles.begin(), bundles.end());
            verbose_event("image", "reused attachment provides " + bundles.front().string());
            attached.entities.push_back(std::move(reused));
            return bundles.front();
        }
        verbose_event("image", "existing attachment has no usable .app, attaching again");
        release_if_unused(reused);
    }
    std::vector<ImageEntity> mounted;
    auto fail = [&](const std::string &message) -> fs::path {
        for (auto &entity : mounted) detach_mounted_entity(entity);
        throw Error("disk_image", message, "input");
    };
    for (const auto &part : image_partitions(image)) {
        ImageEntity entity;
        entity.kind = part.apfs ? "Apple_APFS" : "Apple_HFS";
        entity.image = image;
        entity.folder = make_mount_folder(cache);
        bool ok = false;
        if (entity.kind == "Apple_APFS") {
            ok = mount_apfs_partition(image, part, apfs_helper, entity, cache);
            if (ok) entity.mount = entity.folder / "volume/root";
        } else
            ok = mount_hfs_partition(image, part, entity, cache);
        if (!ok || !fs::is_directory(entity.mount)) {
            detach_mounted_entity(entity);
            return fail("unable to mount disk image read-only: " + part.path);
        }
        verbose_event("image", "mounted " + entity.kind + " volume at " + entity.mount.string());
        mounted.push_back(std::move(entity));
    }
    if (mounted.empty()) return fail("disk image contains no macOS volume");
    // The first top-level .app on a mounted volume is the distributed
    // application, mirroring what the Finder presents after a double-click.
    for (const auto &entity : mounted) {
        std::vector<fs::path> bundles;
        std::error_code iterated;
        for (fs::directory_iterator it(entity.mount, iterated), end; !iterated && it != end; it.increment(iterated)) {
            std::error_code probe;
            if (it->path().extension() == ".app" && fs::is_directory(it->path(), probe))
                bundles.push_back(it->path());
        }
        if (iterated) continue;
        if (bundles.empty()) continue;
        std::sort(bundles.begin(), bundles.end());
        verbose_event("image", "selected bundle " + bundles.front().string());
        attached.entities = std::move(mounted);
        return bundles.front();
    }
    return fail("no .app bundle at the root of any mounted image volume");
}
} // namespace mine
