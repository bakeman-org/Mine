// SPDX-License-Identifier: MIT
// Independently implemented from the public searchfs ABI and its documented
// predicates, not from an application's import or filename list.
#include "catalog_search.hpp"
#include "../../sdk/include/sys/attr.h"
#include "../../sdk/include/mine/file_abi.h"
#include "../launcher/supervisor.hpp"
#include "../launcher/native_arena.h"
#include "filesystem.hpp"
#include "namespace_path.hpp"
#include <glib.h>
#include <algorithm>
#include <array>
#include <cerrno>
#include <chrono>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <memory>
#include <mutex>
#include <sstream>
#include <string_view>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/vfs.h>
#include <sys/xattr.h>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace mine {
extern thread_local int guest_errno;
namespace {
using Clock = std::chrono::steady_clock;
constexpr uint64_t start = 1, partialNames = 2, matchDirs = 4, matchFiles = 8,
    skipLinks = 16, skipInvisible = 32, skipPackages = 64, skipInappropriate = 128,
    negate = 0x80000000u, validOptions = 0x800000ffu;
constexpr uint32_t searchCommon = ATTR_CMN_NAME | ATTR_CMN_OBJID | ATTR_CMN_PAROBJID |
    ATTR_CMN_CRTIME | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME | ATTR_CMN_ACCTIME |
    ATTR_CMN_FNDRINFO | ATTR_CMN_OWNERID | ATTR_CMN_GRPID | ATTR_CMN_ACCESSMASK |
    ATTR_CMN_FILEID | ATTR_CMN_PARENTID;
constexpr uint32_t searchFiles = ATTR_FILE_DATALENGTH | ATTR_FILE_DATAALLOCSIZE |
    ATTR_FILE_RSRCLENGTH | ATTR_FILE_RSRCALLOCSIZE;
constexpr uint32_t returnCommon = ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_FSID |
    ATTR_CMN_OBJTYPE | ATTR_CMN_OBJTAG | ATTR_CMN_OBJID | ATTR_CMN_OBJPERMANENTID |
    ATTR_CMN_PAROBJID | ATTR_CMN_CRTIME | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME |
    ATTR_CMN_ACCTIME | ATTR_CMN_FNDRINFO | ATTR_CMN_OWNERID | ATTR_CMN_GRPID |
    ATTR_CMN_ACCESSMASK | ATTR_CMN_FLAGS | ATTR_CMN_USERACCESS | ATTR_CMN_FILEID |
    ATTR_CMN_PARENTID | ATTR_CMN_FULLPATH | ATTR_CMN_RETURNED_ATTRS;
constexpr uint32_t returnDirs = ATTR_DIR_LINKCOUNT | ATTR_DIR_ALLOCSIZE |
    ATTR_DIR_IOBLOCKSIZE | ATTR_DIR_DATALENGTH;
constexpr uint32_t returnFiles = ATTR_FILE_LINKCOUNT | ATTR_FILE_TOTALSIZE |
    ATTR_FILE_ALLOCSIZE | ATTR_FILE_IOBLOCKSIZE | ATTR_FILE_DEVTYPE | ATTR_FILE_FORKCOUNT |
    ATTR_FILE_DATALENGTH | ATTR_FILE_DATAALLOCSIZE | ATTR_FILE_RSRCLENGTH | ATTR_FILE_RSRCALLOCSIZE;

int failure(int error) { guest_errno = darwin_errno(error); return -1; }
long nativeSyscall(long n, long a = 0, long b = 0, long c = 0, long d = 0, long e = 0) {
    if (mine_native_bridge_fast_enabled()) return mine_native_bridge_syscall(n, a, b, c, d, e, 0);
    return ::syscall(n, a, b, c, d, e, 0);
}
int statusAt(int fd, const char *path, int flags, struct statx &status) {
    constexpr unsigned wanted = STATX_BASIC_STATS | STATX_BTIME | STATX_MNT_ID;
    const int result = int(nativeSyscall(SYS_statx, fd, reinterpret_cast<long>(path), flags,
                                        wanted, reinterpret_cast<long>(&status)));
    if (!result && !(status.stx_mask & STATX_MNT_ID)) { errno = ENOTSUP; return -1; }
    return result;
}
struct Descriptor {
    int fd;
    explicit Descriptor(int value) : fd(value) {}
    ~Descriptor() { if (fd >= 0) ::close(fd); }
    Descriptor(const Descriptor &) = delete;
    Descriptor &operator=(const Descriptor &) = delete;
};
bool identity(const struct statx &a, const struct statx &b) {
    return a.stx_ino == b.stx_ino && a.stx_dev_major == b.stx_dev_major &&
           a.stx_dev_minor == b.stx_dev_minor && a.stx_mnt_id == b.stx_mnt_id;
}
bool sameTime(const statx_timestamp &a, const statx_timestamp &b) {
    return a.tv_sec == b.tv_sec && a.tv_nsec == b.tv_nsec;
}
bool sameListing(const struct statx &a, const struct statx &b) {
    return identity(a, b) && sameTime(a.stx_mtime, b.stx_mtime) && sameTime(a.stx_ctime, b.stx_ctime);
}
bool sameVolume(const struct statx &a, const struct statx &b) {
    return a.stx_mnt_id == b.stx_mnt_id && a.stx_dev_major == b.stx_dev_major &&
           a.stx_dev_minor == b.stx_dev_minor;
}
std::string descriptorPath(int fd) {
    char proc[64], path[PATH_MAX + 1];
    std::snprintf(proc, sizeof(proc), "/proc/self/fd/%d", fd);
    const auto count = ::readlink(proc, path, PATH_MAX);
    if (count <= 0 || count == PATH_MAX || path[0] != '/') return {};
    std::string result(path, size_t(count));
    return result.ends_with(" (deleted)") ? std::string{} : result;
}
std::string descriptorChild(int fd, const char *name) {
    return "/proc/self/fd/" + std::to_string(fd) + "/" + name;
}
std::string basename(const std::string &path) {
    return path == "/" ? path : path.substr(path.rfind('/') + 1);
}
std::string unescapeMount(const std::string &text) {
    std::string result;
    for (size_t i = 0; i < text.size(); ++i) {
        if (text[i] == '\\' && i + 3 < text.size() &&
            text[i + 1] >= '0' && text[i + 1] <= '7' &&
            text[i + 2] >= '0' && text[i + 2] <= '7' &&
            text[i + 3] >= '0' && text[i + 3] <= '7') {
            result += char(((text[i + 1] - '0') << 6) | ((text[i + 2] - '0') << 3) |
                           (text[i + 3] - '0'));
            i += 3;
        } else result += text[i];
    }
    return result;
}
bool foldName(std::string_view input, std::string &output) {
    if (input.empty()) { output.clear(); return true; }
    if (!g_utf8_validate(input.data(), input.size(), nullptr)) return false;
    const auto release = [](gchar *p) { g_free(p); };
    std::unique_ptr<gchar, decltype(release)> normalized(
        g_utf8_normalize(input.data(), input.size(), G_NORMALIZE_NFD), release);
    std::unique_ptr<gchar, decltype(release)> folded(g_utf8_casefold(normalized.get(), -1), release);
    std::unique_ptr<gchar, decltype(release)> complete(
        g_utf8_normalize(folded.get(), -1, G_NORMALIZE_NFD), release);
    output = complete.get();
    return true;
}

using Extensions = std::unordered_set<std::string>;
std::mutex packageMutex;
std::shared_ptr<const Extensions> packageTable;
uint64_t packageGeneration = 0;
bool packageName(std::string_view name, const Extensions &extensions) {
    for (auto dot = name.find('.', 1); dot != name.npos; dot = name.find('.', dot + 1)) {
        std::string extension;
        if (foldName(name.substr(dot + 1), extension) && extensions.contains(extension)) return true;
    }
    return false;
}
int finderInfo(const std::string &path, std::array<unsigned char, 32> &info) {
    info.fill(0);
    const auto count = ::lgetxattr(path.c_str(), "user.com.apple.FinderInfo", info.data(), info.size());
    if (count == ssize_t(info.size())) return 0;
    // The absence of Finder metadata represents Darwin's default zero value.
    // A malformed, inaccessible, or overlong value is not silently discarded.
    if (count < 0 && (errno == ENODATA || errno == ENOTSUP || errno == EOPNOTSUPP)) return 0;
    return count < 0 ? errno : EIO;
}
int resourceLength(const std::string &path, uint64_t &length) {
    const auto count = ::lgetxattr(path.c_str(), "user.com.apple.ResourceFork", nullptr, 0);
    if (count >= 0) { length = uint64_t(count); return 0; }
    if (errno == ENODATA || errno == ENOTSUP || errno == EOPNOTSUPP) { length = 0; return 0; }
    return errno;
}

struct Bound {
    std::string name;
    uint64_t object = 0, parent = 0;
    mine_file_time birth{}, modification{}, change{}, access{};
    std::array<unsigned char, 32> finder{};
    uint32_t owner = 0, group = 0, mode = 0;
    uint64_t dataLength = 0, dataAllocated = 0, resourceLength = 0, resourceAllocated = 0;
};
class BoundReader {
    const unsigned char *bytes_;
    size_t length_, offset_ = sizeof(uint32_t);
public:
    bool valid = true;
    BoundReader(const std::vector<unsigned char> &bytes) : bytes_(bytes.data()), length_(bytes.size()) {
        uint32_t declared = 0;
        if (length_ < sizeof(declared)) { valid = false; return; }
        std::memcpy(&declared, bytes_, sizeof(declared));
        valid = declared >= sizeof(declared) && declared <= length_;
        length_ = declared;
    }
    template<class T> T value() {
        T result{};
        if (!valid || offset_ > length_ || sizeof(result) > length_ - offset_) valid = false;
        else { std::memcpy(&result, bytes_ + offset_, sizeof(result)); offset_ += sizeof(result); }
        return result;
    }
    bool read(const attrlist &attrs, Bound &bound, bool first) {
        const auto common = attrs.commonattr;
        size_t nameTarget = SIZE_MAX;
        if (common & ATTR_CMN_NAME) {
            const size_t referenceOffset = offset_;
            const auto reference = value<attrreference_t>();
            if (first && valid) {
                if (reference.attr_dataoffset < 0 || reference.attr_length > 1024 ||
                    size_t(reference.attr_dataoffset) > length_ - referenceOffset) return false;
                const size_t target = referenceOffset + reference.attr_dataoffset;
                if (reference.attr_length > length_ - target) return false;
                if (reference.attr_length) {
                    if (target < offset_) return false;
                    nameTarget = target;
                    const char *text = reinterpret_cast<const char *>(bytes_ + target);
                    if (text[reference.attr_length - 1] ||
                        std::memchr(text, 0, reference.attr_length - 1)) return false;
                    if (!foldName({text, reference.attr_length - 1}, bound.name)) return false;
                }
            }
        }
        if (common & ATTR_CMN_OBJID) bound.object = value<std::array<uint32_t, 2>>()[0];
        if (common & ATTR_CMN_PAROBJID) bound.parent = value<std::array<uint32_t, 2>>()[0];
        if (common & ATTR_CMN_CRTIME) bound.birth = value<mine_file_time>();
        if (common & ATTR_CMN_MODTIME) bound.modification = value<mine_file_time>();
        if (common & ATTR_CMN_CHGTIME) bound.change = value<mine_file_time>();
        if (common & ATTR_CMN_ACCTIME) bound.access = value<mine_file_time>();
        if (common & ATTR_CMN_FNDRINFO) bound.finder = value<std::array<unsigned char, 32>>();
        if (common & ATTR_CMN_OWNERID) bound.owner = value<uint32_t>();
        if (common & ATTR_CMN_GRPID) bound.group = value<uint32_t>();
        if (common & ATTR_CMN_ACCESSMASK) bound.mode = value<uint32_t>();
        if (common & ATTR_CMN_FILEID) bound.object = value<uint64_t>();
        if (common & ATTR_CMN_PARENTID) bound.parent = value<uint64_t>();
        if (attrs.fileattr & ATTR_FILE_DATALENGTH) bound.dataLength = value<uint64_t>();
        if (attrs.fileattr & ATTR_FILE_DATAALLOCSIZE) bound.dataAllocated = value<uint64_t>();
        if (attrs.fileattr & ATTR_FILE_RSRCLENGTH) bound.resourceLength = value<uint64_t>();
        if (attrs.fileattr & ATTR_FILE_RSRCALLOCSIZE) bound.resourceAllocated = value<uint64_t>();
        if (nameTarget != SIZE_MAX && nameTarget < offset_) return false;
        for (const auto &time : {bound.birth, bound.modification, bound.change, bound.access})
            if (time.nanoseconds < 0 || time.nanoseconds >= 1000000000) return false;
        return valid;
    }
};

int validAttributes(const attrlist &attrs, bool searching) {
    if (attrs.bitmapcount != ATTR_BIT_MAP_COUNT || attrs.reserved || attrs.volattr || attrs.forkattr ||
        (attrs.dirattr & ~0x3fu) || (attrs.fileattr & ~0x37ffu)) return EINVAL;
    if (searching && ((attrs.commonattr & ATTR_CMN_OBJID && attrs.commonattr & ATTR_CMN_FILEID) ||
                     (attrs.commonattr & ATTR_CMN_PAROBJID && attrs.commonattr & ATTR_CMN_PARENTID) ||
                     (attrs.commonattr & ATTR_CMN_RETURNED_ATTRS))) return EINVAL;
    if ((attrs.commonattr & ~(searching ? searchCommon : returnCommon)) ||
        (attrs.dirattr & ~(searching ? 0u : returnDirs)) ||
        (attrs.fileattr & ~(searching ? searchFiles : returnFiles))) return ENOTSUP;
    return 0;
}
template<class A, class B, class C> bool range(A value, B lower, C upper) { return value >= lower && value <= upper; }
bool timeRange(const statx_timestamp &value, const mine_file_time &lower, const mine_file_time &upper) {
    const auto a = std::pair{value.tv_sec, int64_t(value.tv_nsec)};
    return a >= std::pair{lower.seconds, lower.nanoseconds} &&
           a <= std::pair{upper.seconds, upper.nanoseconds};
}
struct Candidate {
    struct statx status{};
    uint64_t parent = 0;
    std::string name, native, access;
    std::array<unsigned char, 32> finder{};
    bool hasFinder = false;
};
struct Frame { std::string path; struct statx status{}; int64_t cookie = 0; };
struct Search {
    std::mutex mutex;
    uint64_t id = 0, revision = 0, packagesVersion = 0;
    std::string volume, query;
    struct statx volumeStatus{};
    attrlist attributes{};
    Bound lower, upper;
    uint64_t options = 0;
    std::vector<Frame> stack;
    std::shared_ptr<const Extensions> packages;
    std::unordered_set<uint64_t> hardlinks;
    Clock::time_point used;
    bool rootPending = true, directChildren = false, pruneRoot = false, suppressRoot = false;
};
struct Cookie {
    uint64_t magic = 0x4d494e4553524348ull, version = 1, id = 0, revision = 0, digest = 0, done = 0;
};
static_assert(sizeof(Cookie) <= sizeof(CatalogSearchState::fsstate));
std::mutex searchesMutex;
std::unordered_map<uint64_t, std::shared_ptr<Search>> searches;
uint64_t nextSearchId = 1;
uint64_t digest(std::string_view bytes) {
    uint64_t result = 1469598103934665603ull;
    for (unsigned char byte : bytes) { result ^= byte; result *= 1099511628211ull; }
    return result;
}
void saveState(CatalogSearchState *out, const Search &search, bool done) {
    CatalogSearchState state{};
    const Cookie cookie{0x4d494e4553524348ull, 1, search.id, search.revision, digest(search.query), done};
    std::memcpy(state.fsstate, &cookie, sizeof(cookie));
    std::memcpy(out, &state, sizeof(state));
}
void eraseSearch(uint64_t id) { std::lock_guard lock(searchesMutex); searches.erase(id); }
int insertSearch(const std::shared_ptr<Search> &search) {
    std::lock_guard lock(searchesMutex);
    const auto now = Clock::now();
    for (auto it = searches.begin(); it != searches.end();) {
        if (it->second.use_count() == 1 && now - it->second->used > std::chrono::minutes(10))
            it = searches.erase(it);
        else ++it;
    }
    // Abandoned opaque states have no close operation. Keep no live fds in a
    // cursor, and bound retained path/cookie state. Evicted states require START.
    if (searches.size() >= 256) {
        auto oldest = searches.end();
        for (auto it = searches.begin(); it != searches.end(); ++it)
            if (it->second.use_count() == 1 &&
                (oldest == searches.end() || it->second->used < oldest->second->used)) oldest = it;
        if (oldest == searches.end()) return ENOMEM;
        searches.erase(oldest);
    }
    search->id = nextSearchId++;
    search->used = now;
    searches.emplace(search->id, search);
    return 0;
}

int volumeFor(const std::string &input, const struct statx &status, std::string &volume) {
    const auto &root = namespace_paths::root();
    // Mine's two Darwin system mounts are bounded namespace mounts even when
    // their backing directories reside on the same native Linux mount.
    if (!root.physical.empty()) for (std::string_view mount : {"/System", "/usr/lib"}) {
        auto physical = root.physical + std::string(mount);
        if (namespace_paths::prefix(input, physical)) { volume = std::move(physical); return 0; }
    }
    std::ifstream mounts("/proc/self/mountinfo");
    if (!mounts) return errno ? errno : EIO;
    std::string line;
    while (std::getline(mounts, line)) {
        std::istringstream fields(line);
        uint64_t id = 0;
        std::string parent, device, mountRoot, mountPoint;
        if (!(fields >> id >> parent >> device >> mountRoot >> mountPoint)) continue;
        if (id == status.stx_mnt_id) { volume = unescapeMount(mountPoint); return 0; }
    }
    return mounts.bad() ? EIO : ENOTSUP;
}
int matching(Search &search, Candidate &candidate, bool &matched, bool &prune) {
    const auto &status = candidate.status;
    const bool directory = S_ISDIR(status.stx_mode);
    const bool selected = directory ? (search.options & matchDirs) : (search.options & matchFiles);
    const auto common = search.attributes.commonattr;
    prune = false;
    if ((selected && common & ATTR_CMN_FNDRINFO) || search.options & skipInvisible) {
        const int error = finderInfo(candidate.access, candidate.finder);
        if (error) return error;
        candidate.hasFinder = true;
    }
    if (search.options & skipInvisible && candidate.finder[8] & 0x40) {
        matched = false; prune = directory; return 0;
    }
    if (directory) {
        if (search.options & skipPackages && packageName(candidate.name, *search.packages)) prune = true;
        if (search.options & skipInappropriate &&
            namespace_paths::root().logical(candidate.native) == "/System") prune = true;
    }
    if (!selected) {
        matched = search.options & negate;
        if (matched && search.options & skipLinks && !directory && status.stx_nlink > 1 &&
            search.hardlinks.contains(status.stx_ino)) matched = false;
        return 0;
    }
    matched = true;
    bool predicate = true;
    if (common & ATTR_CMN_NAME) {
        std::string folded;
        if (!foldName(candidate.name, folded)) return EILSEQ;
        predicate = search.options & partialNames ? folded.find(search.lower.name) != folded.npos
                                                  : folded == search.lower.name;
    }
    if (common & (ATTR_CMN_OBJID | ATTR_CMN_FILEID))
        predicate &= range(status.stx_ino, search.lower.object, search.upper.object);
    if (common & (ATTR_CMN_PAROBJID | ATTR_CMN_PARENTID))
        predicate &= range(candidate.parent, search.lower.parent, search.upper.parent);
    if (common & ATTR_CMN_CRTIME) {
        if (!(status.stx_mask & STATX_BTIME)) return ENOTSUP;
        predicate &= timeRange(status.stx_btime, search.lower.birth, search.upper.birth);
    }
    if (common & ATTR_CMN_MODTIME) predicate &= timeRange(status.stx_mtime, search.lower.modification, search.upper.modification);
    if (common & ATTR_CMN_CHGTIME) predicate &= timeRange(status.stx_ctime, search.lower.change, search.upper.change);
    if (common & ATTR_CMN_ACCTIME) predicate &= timeRange(status.stx_atime, search.lower.access, search.upper.access);
    if (common & ATTR_CMN_FNDRINFO) for (size_t i = 0; i < candidate.finder.size(); ++i)
        predicate &= (candidate.finder[i] & search.upper.finder[i]) == search.lower.finder[i];
    if (common & ATTR_CMN_OWNERID) predicate &= range(status.stx_uid, search.lower.owner, search.upper.owner);
    if (common & ATTR_CMN_GRPID) predicate &= range(status.stx_gid, search.lower.group, search.upper.group);
    if (common & ATTR_CMN_ACCESSMASK) predicate &= range(uint32_t(status.stx_mode), search.lower.mode, search.upper.mode);
    if (!directory) {
        const auto files = search.attributes.fileattr;
        if (files & ATTR_FILE_DATALENGTH) predicate &= range(status.stx_size, search.lower.dataLength, search.upper.dataLength);
        if (files & ATTR_FILE_DATAALLOCSIZE)
            predicate &= range(uint64_t(status.stx_blocks) * 512, search.lower.dataAllocated, search.upper.dataAllocated);
        if (files & (ATTR_FILE_RSRCLENGTH | ATTR_FILE_RSRCALLOCSIZE)) {
            uint64_t length = 0;
            const int error = resourceLength(candidate.access, length);
            if (error) return error;
            if (files & ATTR_FILE_RSRCLENGTH) predicate &= range(length, search.lower.resourceLength, search.upper.resourceLength);
            // Linux reports a logical xattr length, not its allocated blocks.
            if (files & ATTR_FILE_RSRCALLOCSIZE) {
                if (length) return ENOTSUP;
                predicate &= range(uint64_t{0}, search.lower.resourceAllocated, search.upper.resourceAllocated);
            }
        }
    }
    matched = matched && predicate;
    // This follows the public HFS search implementation: NEGATEPARAMS negates
    // the complete type/predicate result; access and skip policies still apply.
    if (search.options & negate) matched = !matched;
    if (matched && search.options & skipLinks && !directory && status.stx_nlink > 1 &&
        search.hardlinks.contains(status.stx_ino)) matched = false;
    return 0;
}

int packRecord(const attrlist &requested, Candidate &candidate, int fd,
               std::array<unsigned char, 8192> &bytes, uint32_t &size) {
    attrlist attrs = requested;
    attrs.commonattr |= ATTR_CMN_RETURNED_ATTRS;
    if (guest_getattrlist(fd, nullptr, &attrs, bytes.data(), bytes.size(),
                         FSOPT_NOFOLLOW | FSOPT_PACK_INVAL_ATTRS | FSOPT_REPORT_FULLSIZE)) return -1;
    std::memcpy(&size, bytes.data(), sizeof(size));
    if (size < 24 || size > bytes.size()) return failure(EOVERFLOW);
    attribute_set_t returned{};
    std::memcpy(&returned, bytes.data() + 4, sizeof(returned));
    if (requested.commonattr & ATTR_CMN_FNDRINFO) {
        if (!candidate.hasFinder) {
            const int error = finderInfo(candidate.access, candidate.finder);
            if (error) return failure(error);
        }
        // Reuse the common record encoder, supplying the real default value
        // for an absent FinderInfo xattr. All preceding fields are 4-aligned.
        size_t offset = 24;
        constexpr unsigned sizes[] = {8, 4, 8, 4, 4, 8, 8, 8, 4, 16, 16, 16, 16, 16};
        for (unsigned bit = 0; bit < 14; ++bit) if (attrs.commonattr & (1u << bit)) offset += sizes[bit];
        if (offset + candidate.finder.size() > size) return failure(EIO);
        std::memcpy(bytes.data() + offset, candidate.finder.data(), candidate.finder.size());
        returned.commonattr |= ATTR_CMN_FNDRINFO;
    }
    if (!(requested.commonattr & ATTR_CMN_RETURNED_ATTRS)) {
        const auto missing = requested.commonattr & ~returned.commonattr;
        if (missing & (ATTR_CMN_OBJID | ATTR_CMN_OBJPERMANENTID | ATTR_CMN_PAROBJID)) return failure(EOVERFLOW);
        if (missing || (S_ISDIR(candidate.status.stx_mode) ? requested.dirattr & ~returned.dirattr
                                                        : requested.fileattr & ~returned.fileattr))
            return failure(ENOTSUP);
        size -= sizeof(attribute_set_t);
        // All references and their strings move together, preserving their
        // relative offsets. Searchfs records use 4-byte, not bulk 8-byte, padding.
        std::memmove(bytes.data() + 4, bytes.data() + 24, size - 4);
        std::memcpy(bytes.data(), &size, sizeof(size));
    } else std::memcpy(bytes.data() + 4, &returned, sizeof(returned));
    return 0;
}

int ancestorPolicies(Search &search) {
    auto path = search.stack.front().path;
    bool base = true;
    for (;;) {
        const bool package = search.options & skipPackages && packageName(basename(path), *search.packages);
        const bool inappropriate = search.options & skipInappropriate &&
            namespace_paths::root().logical(path) == "/System";
        bool invisible = false;
        if (search.options & skipInvisible) {
            std::array<unsigned char, 32> info{};
            const int error = finderInfo(path, info);
            if (error) return error;
            invisible = info[8] & 0x40;
        }
        if (package || inappropriate || invisible) {
            search.pruneRoot = true;
            if (!base || invisible) search.suppressRoot = true;
        }
        if (path == search.volume) break;
        namespace_paths::parent(path);
        base = false;
    }
    return 0;
}

int initializeSearch(Search &search, const std::string &input, const struct statx &inputStatus) {
    std::string scope = search.volume;
    const auto common = search.attributes.commonattr;
    // An exact parent predicate can be evaluated in that one directory. This
    // is an equivalent query optimization, not a reinterpretation of path as
    // a subtree restriction (Darwin always searches the path's whole volume).
    if (!(search.options & negate) && common & (ATTR_CMN_PAROBJID | ATTR_CMN_PARENTID) &&
        search.lower.parent == search.upper.parent) {
        std::string candidate = input;
        if (!S_ISDIR(inputStatus.stx_mode)) namespace_paths::parent(candidate);
        struct statx status{};
        bool found = !statusAt(AT_FDCWD, candidate.c_str(), AT_SYMLINK_NOFOLLOW, status) &&
            S_ISDIR(status.stx_mode) && status.stx_ino == search.lower.parent &&
            sameVolume(status, search.volumeStatus);
        if (!found) {
            Descriptor volume(::open(search.volume.c_str(), O_PATH | O_DIRECTORY | O_CLOEXEC));
            struct statfs fs{};
            char path[PATH_MAX + 1];
            const int saved = guest_errno;
            if (volume.fd >= 0 && !::fstatfs(volume.fd, &fs) &&
                guest_fsgetpath(path, sizeof(path), &fs.f_fsid, search.lower.parent) > 0) {
                NamespacePath mapped(path);
                if (!mapped.error()) {
                    candidate = mapped.get();
                    found = (search.volume == "/" || namespace_paths::prefix(candidate, search.volume)) &&
                        !statusAt(AT_FDCWD, candidate.c_str(), AT_SYMLINK_NOFOLLOW, status) &&
                        S_ISDIR(status.stx_mode) && status.stx_ino == search.lower.parent &&
                        sameVolume(status, search.volumeStatus);
                }
            }
            guest_errno = saved;
        }
        if (found) { scope = std::move(candidate); search.directChildren = true; }
    }
    struct statx status{};
    if (statusAt(AT_FDCWD, scope.c_str(), AT_SYMLINK_NOFOLLOW, status)) return errno;
    if (!S_ISDIR(status.stx_mode) || !sameVolume(status, search.volumeStatus)) return EBUSY;
    search.stack.push_back({std::move(scope), status, 0});
    return ancestorPolicies(search);
}

// Return a native errno, with -1 reserved for an error already translated by
// the shared attribute encoder. A frame cookie advances only after consumption.
int runSearch(Search &search, const attrlist &returned, const CatalogSearchBlock &block,
              uint64_t &matches, Clock::time_point deadline) {
    auto *output = static_cast<unsigned char *>(block.returnbuffer);
    size_t available = block.returnbuffersize;
    const uint64_t maximum = std::min(block.maxmatches, uint64_t{UINT32_MAX});
    if (!maximum) return EAGAIN;
    std::array<unsigned char, 32768> entries;
    std::array<unsigned char, 8192> record;
    bool progressed = false;
    auto consume = [&](Candidate &candidate, int parentFd, const char *name, bool &prune) -> int {
        bool matched = false;
        int error = matching(search, candidate, matched, prune);
        if (error || !matched) return error;
        Descriptor object(::openat(parentFd, name, O_PATH | O_NOFOLLOW | O_CLOEXEC));
        if (object.fd < 0) return errno == ENOENT ? EBUSY : errno;
        struct statx opened{};
        if (statusAt(object.fd, "", AT_EMPTY_PATH, opened)) return errno;
        if (!sameListing(opened, candidate.status)) return EBUSY;
        uint32_t size = 0;
        if (packRecord(returned, candidate, object.fd, record, size)) return -1;
        if (size > available) return matches ? EAGAIN : ENOBUFS;
        std::memcpy(output, record.data(), size);
        output += size;
        available -= size;
        ++matches;
        if (search.options & skipLinks && !S_ISDIR(opened.stx_mode) && opened.stx_nlink > 1)
            search.hardlinks.insert(opened.stx_ino);
        return 0;
    };
    while (!search.stack.empty()) {
        Frame &frame = search.stack.back();
        Descriptor directory(::open(frame.path.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
        if (directory.fd < 0) {
            if ((errno == EACCES || errno == EPERM) && search.stack.size() > 1) {
                search.stack.pop_back(); progressed = true; continue;
            }
            return errno == ENOENT || errno == ENOTDIR || errno == ELOOP ? EBUSY : errno;
        }
        if (::faccessat(directory.fd, ".", X_OK, AT_EACCESS)) {
            if ((errno == EACCES || errno == EPERM) && search.stack.size() > 1) {
                search.stack.pop_back(); progressed = true; continue;
            }
            return errno;
        }
        struct statx status{};
        if (statusAt(directory.fd, "", AT_EMPTY_PATH, status)) return errno;
        if (!sameListing(frame.status, status)) return EBUSY;
        if (search.rootPending) {
            if (!search.suppressRoot) {
                auto parent = frame.path;
                namespace_paths::parent(parent);
                struct statx parentStatus{};
                if (statusAt(AT_FDCWD, parent.c_str(), 0, parentStatus)) return errno;
                Candidate candidate{status, parentStatus.stx_ino, basename(frame.path), frame.path,
                                    descriptorChild(directory.fd, ".")};
                bool prune = false;
                const int error = consume(candidate, directory.fd, ".", prune);
                if (error) return error;
                search.pruneRoot |= prune;
            }
            search.rootPending = false;
            progressed = true;
            if (search.pruneRoot) { search.stack.clear(); return 0; }
            if (matches == maximum || Clock::now() >= deadline) return EAGAIN;
        }
        if (::lseek(directory.fd, frame.cookie, SEEK_SET) < 0) return errno;
        bool descended = false, finished = false;
        while (!descended && !finished) {
            if (progressed && Clock::now() >= deadline) return EAGAIN;
            const auto count = nativeSyscall(SYS_getdents64, directory.fd,
                                             reinterpret_cast<long>(entries.data()), entries.size());
            if (count < 0) return errno;
            if (!count) { finished = true; break; }
            for (size_t offset = 0; offset < size_t(count);) {
                constexpr size_t nameOffset = 19;
                if (size_t(count) - offset < nameOffset + 1) return EIO;
                const auto *entry = entries.data() + offset;
                int64_t next = 0;
                uint16_t length = 0;
                std::memcpy(&next, entry + 8, sizeof(next));
                std::memcpy(&length, entry + 16, sizeof(length));
                if (length < nameOffset + 1 || length > size_t(count) - offset) return EIO;
                const char *name = reinterpret_cast<const char *>(entry + nameOffset);
                if (!std::memchr(name, 0, length - nameOffset)) return EIO;
                offset += length;
                if (!std::strcmp(name, ".") || !std::strcmp(name, "..")) { frame.cookie = next; continue; }
                struct statx child{};
                if (statusAt(directory.fd, name, AT_SYMLINK_NOFOLLOW, child))
                    return errno == ENOENT ? EBUSY : errno;
                // Mount IDs, not just st_dev, exclude nested bind mounts too.
                if (!sameVolume(child, search.volumeStatus)) { frame.cookie = next; continue; }
                const auto native = namespace_paths::append(frame.path, name);
                if (native.size() >= PATH_MAX) return ENAMETOOLONG;
                Candidate candidate{child, status.stx_ino, name, native, descriptorChild(directory.fd, name)};
                bool prune = false;
                const int error = consume(candidate, directory.fd, name, prune);
                if (error) return error;
                frame.cookie = next;
                progressed = true;
                if (S_ISDIR(child.stx_mode) && !prune && !search.directChildren) {
                    if (search.stack.size() >= 1024) return ELOOP;
                    search.stack.push_back({native, child, 0});
                    descended = true;
                }
                if (matches == maximum || Clock::now() >= deadline) return EAGAIN;
                if (descended) break;
            }
        }
        struct statx after{};
        if (statusAt(directory.fd, "", AT_EMPTY_PATH, after)) return errno;
        if (!sameListing(status, after)) return EBUSY;
        if (finished) search.stack.pop_back();
    }
    return 0;
}
} // namespace

int guest_searchfs_set_packages(const char *bytes, size_t size) {
    if (!bytes && size) return failure(EFAULT);
    if (size > 1024 * 1024) return failure(EINVAL);
    try {
        auto table = std::make_shared<Extensions>();
        for (size_t offset = 0; offset < size;) {
            const auto *end = static_cast<const char *>(std::memchr(bytes + offset, 0, size - offset));
            if (!end) return failure(EINVAL);
            std::string_view extension(bytes + offset, end - bytes - offset);
            if (extension.empty() || extension.size() > 255 || extension.front() == '.' ||
                extension.find('/') != extension.npos) return failure(EINVAL);
            std::string folded;
            if (!foldName(extension, folded)) return failure(EINVAL);
            table->insert(std::move(folded));
            offset = size_t(end - bytes) + 1;
        }
        std::lock_guard lock(packageMutex);
        if (!packageTable || *packageTable != *table) {
            packageTable = std::move(table);
            ++packageGeneration;
        }
        return 0;
    } catch (const std::bad_alloc &) { return failure(ENOMEM); }
}

int guest_searchfs(const char *path, const CatalogSearchBlock *blockPointer, uint64_t *matches,
                   uint64_t script, uint64_t options, CatalogSearchState *state) {
    if (!path || !blockPointer || !matches || !state) return failure(EFAULT);
    *matches = 0;
    const CatalogSearchBlock block = *blockPointer;
    if (!block.returnattrs || (!block.returnbuffer && block.returnbuffersize) ||
        (!block.searchparams1 && block.sizeofsearchparams1) ||
        (!block.searchparams2 && block.sizeofsearchparams2)) return failure(EFAULT);
    if (options & ~validOptions || block.timelimit.seconds < 0 || block.timelimit.microseconds < 0 ||
        block.timelimit.microseconds >= 1000000 || !block.returnbuffersize ||
        block.sizeofsearchparams1 > 4096 || block.sizeofsearchparams2 > 4096 ||
        block.sizeofsearchparams1 < 4 || block.sizeofsearchparams2 < 4) return failure(EINVAL);
    // The public script parameter is ignored by Darwin; names are UTF-8.
    (void)script;
    const attrlist attrs{block.bitmapcount, block.reserved, block.commonattr, block.volattr,
                         block.dirattr, block.fileattr, block.forkattr};
    const attrlist returned = *block.returnattrs;
    if (const int error = validAttributes(attrs, true)) return failure(error);
    if (const int error = validAttributes(returned, false)) return failure(error);
    if (options & skipLinks) {
        if ((attrs.commonattr | returned.commonattr) & (ATTR_CMN_NAME | ATTR_CMN_PAROBJID | ATTR_CMN_PARENTID))
            return failure(EINVAL);
        if (::geteuid()) return failure(EPERM);
    }
    std::shared_ptr<Search> search;
    try {
        std::vector<unsigned char> lower(block.sizeofsearchparams1), upper(block.sizeofsearchparams2);
        std::memcpy(lower.data(), block.searchparams1, lower.size());
        std::memcpy(upper.data(), block.searchparams2, upper.size());
        Bound first, last;
        if (!BoundReader(lower).read(attrs, first, true) || !BoundReader(upper).read(attrs, last, false))
            return failure(EINVAL);
        NamespacePath mapped(path);
        if (mapped.error()) return failure(mapped.error());
        Descriptor input(::open(mapped.get(), O_PATH | O_CLOEXEC));
        if (input.fd < 0) return failure(errno);
        struct statx inputStatus{};
        if (statusAt(input.fd, "", AT_EMPTY_PATH, inputStatus)) return failure(errno);
        const auto inputPath = descriptorPath(input.fd);
        if (inputPath.empty()) return failure(ENOENT);
        std::string volume;
        if (const int error = volumeFor(inputPath, inputStatus, volume)) return failure(error);
        struct statx volumeStatus{};
        if (statusAt(AT_FDCWD, volume.c_str(), AT_SYMLINK_NOFOLLOW, volumeStatus)) return failure(errno);
        if (!sameVolume(inputStatus, volumeStatus)) return failure(EBUSY);
        std::string query = volume;
        query += '\0';
        const uint64_t flags = options & ~start;
        auto key = [&](const void *p, size_t n) { query.append(static_cast<const char *>(p), n); };
        key(&flags, sizeof(flags)); key(&attrs, sizeof(attrs));
        key(&volumeStatus.stx_mnt_id, sizeof(volumeStatus.stx_mnt_id));
        key(&volumeStatus.stx_ino, sizeof(volumeStatus.stx_ino));
        key(&volumeStatus.stx_dev_major, sizeof(volumeStatus.stx_dev_major));
        key(&volumeStatus.stx_dev_minor, sizeof(volumeStatus.stx_dev_minor));
        key(&block.sizeofsearchparams1, sizeof(block.sizeofsearchparams1));
        key(&block.sizeofsearchparams2, sizeof(block.sizeofsearchparams2));
        key(lower.data(), lower.size()); key(upper.data(), upper.size());
        Cookie cookie;
        std::memcpy(&cookie, state->fsstate, sizeof(cookie));
        if (options & start) {
            if (cookie.magic == Cookie{}.magic && cookie.version == 1) eraseSearch(cookie.id);
            search = std::make_shared<Search>();
            search->query = std::move(query); search->volume = std::move(volume);
            search->volumeStatus = volumeStatus; search->attributes = attrs;
            search->lower = std::move(first); search->upper = std::move(last); search->options = flags;
            if (options & skipPackages) {
                std::lock_guard lock(packageMutex);
                if (!packageTable) return failure(ENOTSUP);
                search->packages = packageTable; search->packagesVersion = packageGeneration;
            }
            if (const int error = initializeSearch(*search, inputPath, inputStatus)) return failure(error);
            if (const int error = insertSearch(search)) return failure(error);
        } else {
            if (cookie.magic != Cookie{}.magic || cookie.version != 1 || cookie.digest != digest(query))
                return failure(EINVAL);
            if (cookie.done) return 0;
            std::lock_guard lock(searchesMutex);
            const auto found = searches.find(cookie.id);
            if (found == searches.end()) return failure(EBUSY);
            search = found->second;
            if (search->query != query) return failure(EINVAL);
            search->used = Clock::now();
        }
        std::lock_guard lock(search->mutex);
        if (!(options & start) && cookie.revision != search->revision) return failure(EBUSY);
        if (options & skipPackages) {
            std::lock_guard packagesLock(packageMutex);
            if (search->packagesVersion != packageGeneration) {
                eraseSearch(search->id); std::memset(state, 0, sizeof(*state)); return failure(EBUSY);
            }
        }
        // Bound every call even if the caller requests minutes of kernel time.
        int64_t micros = 100000;
        if (!block.timelimit.seconds && block.timelimit.microseconds > 0)
            micros = std::min<int64_t>(micros, block.timelimit.microseconds);
        const int error = runSearch(*search, returned, block, *matches,
                                    Clock::now() + std::chrono::microseconds(micros));
        ++search->revision;
        if (!error || error == EAGAIN || error == ENOBUFS) {
            saveState(state, *search, !error);
            if (!error) eraseSearch(search->id);
        } else {
            eraseSearch(search->id); std::memset(state, 0, sizeof(*state));
        }
        return error == -1 ? -1 : error ? failure(error) : 0;
    } catch (const std::bad_alloc &) {
        if (search) { eraseSearch(search->id); std::memset(state, 0, sizeof(*state)); }
        return failure(ENOMEM);
    }
}

uintptr_t catalog_search_symbol(const std::string &name) {
    if (name == "_mine_host_searchfs") return reinterpret_cast<uintptr_t>(&guest_searchfs);
    if (name == "_mine_host_searchfs_set_packages") return reinterpret_cast<uintptr_t>(&guest_searchfs_set_packages);
    return 0;
}
} // namespace mine
