// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/file_abi.h"
#include "../../sdk/include/mine/file_security.h"
#include "../../sdk/include/copyfile.h"
#include "../../sdk/include/sys/clonefile.h"
#include "../../sdk/include/sys/attr.h"
#include "../launcher/supervisor.hpp"
#include "../launcher/native_arena.h"
#include "allocation.hpp"
#include "filesystem.hpp"
#include "file_reference.hpp"
#include "sockets.hpp"
#include "namespace_path.hpp"
#include "../system/threads.hpp"
#include "../platform/font_resources.hpp"
#include <algorithm>
#include <archive.h>
#include <archive_entry.h>
#include <array>
#include <atomic>
#include <cerrno>
#include <climits>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <linux/fs.h>
#include <linux/magic.h>
#include <linux/sched.h>
#include <locale.h>
#include <memory>
#include <mutex>
#include <string>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/acl.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/xattr.h>
#include <sys/statvfs.h>
#include <sys/uio.h>
#include <sys/vfs.h>
#include <string_view>
#include <fstream>
#include <sstream>
#include <poll.h>
#include <sys/resource.h>
#include <vector>
#include <unistd.h>
#include <unordered_map>

struct _copyfile_state {
    int source_fd = -2, destination_fd = -2;
    std::string source_name, destination_name;
    copyfile_callback_t callback = nullptr;
    void *context = nullptr;
    int64_t copied = 0;
    const char *xattr = nullptr;
};

namespace mine {
extern thread_local int guest_errno;
namespace {
static_assert(sizeof(mine_stat64) == 144 && offsetof(mine_stat64, size) == 96);
static_assert(sizeof(mine_statvfs) == 64 && sizeof(mine_dirent64) == 1048);
int fail(int native_error = errno) {
    guest_errno = darwin_errno(native_error);
    return -1;
}
template <class T> T checked(T result) {
    if (result == static_cast<T>(-1))
        fail();
    return result;
}
int directory_fd(int fd) {
    return fd == -2 ? AT_FDCWD : fd;
}
// Linux cannot change statx's kernel birth time. Keep Mine's explicitly set
// Darwin creation time on the inode, shared by every stat/attribute reader and
// by metadata copying. This private record never appears in Darwin xattrs.
constexpr char birth_attribute[] = "user.org.mine.birth-time.v1";
constexpr char birth_logical_attribute[] = "org.mine.birth-time.v1";
constexpr std::array<char,8> birth_magic{'M','I','N','E','B','T','0','1'};
struct StoredBirth { std::array<char,8> magic; mine_file_time value; uint64_t reserved; };
static_assert(sizeof(StoredBirth) == 32);
std::atomic<uint64_t> birth_generation{1};
struct BirthKey {
    uint64_t inode, generation;
    int64_t change_seconds, kernel_birth_seconds;
    uint32_t major, minor, change_nanoseconds, kernel_birth_nanoseconds;
    bool kernel_birth;
    bool operator==(const BirthKey &) const = default;
};
struct BirthCache { BirthKey key{}; mine_file_time value{}; bool valid=false, present=false; };
thread_local std::array<BirthCache,64> birth_cache;
bool valid_birth(const StoredBirth &record) {
    return record.magic == birth_magic && !record.reserved &&
           record.value.nanoseconds >= 0 && record.value.nanoseconds < 1000000000;
}
ssize_t birth_query(int fd,const char *path,bool nofollow,StoredBirth &record) {
    if(mine_native_bridge_fast_enabled()) {
        const long number=fd>=0?SYS_fgetxattr:nofollow?SYS_lgetxattr:SYS_getxattr;
        return mine_native_bridge_syscall(number,fd>=0?long(fd):reinterpret_cast<long>(path),
            reinterpret_cast<long>(birth_attribute),reinterpret_cast<long>(&record),sizeof(record),0,0);
    }
    if(fd>=0)return ::fgetxattr(fd,birth_attribute,&record,sizeof(record));
    return nofollow?::lgetxattr(path,birth_attribute,&record,sizeof(record))
                   : ::getxattr(path,birth_attribute,&record,sizeof(record));
}
ssize_t read_birth(int fd, const char *path, int flags, StoredBirth &record) {
    if (flags & AT_EMPTY_PATH && !*path) {
        // O_PATH fds cannot be passed to fgetxattr. Procfs addresses either
        // kind of open inode with one xattr query, including an unlinked file.
        char descriptor[64];
        std::snprintf(descriptor,sizeof(descriptor),"/proc/self/fd/%d",fd);
        const auto n=birth_query(-1,descriptor,false,record);
        if(n<0 && (errno==ENOENT || errno==ENOTDIR || errno==EACCES))
            return birth_query(fd,nullptr,false,record);
        return n;
    }
    char relative[PATH_MAX+64];
    if (*path != '/' && fd != AT_FDCWD) {
        int count=std::snprintf(relative,sizeof(relative),"/proc/self/fd/%d/%s",fd,path);
        if(count<0 || size_t(count)>=sizeof(relative)) { errno=ENAMETOOLONG;return -1; }
        path=relative;
    }
    return birth_query(-1,path,flags & AT_SYMLINK_NOFOLLOW,record);
}
void apply_birth(int fd,const char *path,int flags,struct statx &status) {
    if (!S_ISREG(status.stx_mode) && !S_ISDIR(status.stx_mode)) return;
    const BirthKey key{status.stx_ino,birth_generation.load(std::memory_order_relaxed),
        status.stx_ctime.tv_sec,status.stx_btime.tv_sec,status.stx_dev_major,status.stx_dev_minor,
        status.stx_ctime.tv_nsec,status.stx_btime.tv_nsec,bool(status.stx_mask & STATX_BTIME)};
    auto &entry=birth_cache[(key.inode ^ (uint64_t(key.major)<<32) ^ key.minor) & (birth_cache.size()-1)];
    const bool cacheable=(status.stx_mask & (STATX_INO|STATX_CTIME)) == (STATX_INO|STATX_CTIME);
    auto put=[&](const mine_file_time &value) {
        status.stx_btime.tv_sec=value.seconds;status.stx_btime.tv_nsec=uint32_t(value.nanoseconds);
        status.stx_mask |= STATX_BTIME;
    };
    if(cacheable && entry.valid && entry.key==key) { if(entry.present)put(entry.value);return; }
    const int saved=errno;
    StoredBirth record{};const auto count=read_birth(fd,path,flags,record);const int error=errno;
    const bool present=count==sizeof(record) && valid_birth(record);
    if(present)put(record.value);
    // Permission/I/O errors are not cached. They leave the real kernel btime
    // available, rather than making an otherwise valid stat fail.
    if(cacheable && (count>=0 || error==ENODATA || error==ENOTSUP || error==ERANGE))
        entry={key,record.value,true,present};
    errno=saved;
}
int write_birth_fd(int fd,const mine_file_time &value) {
    const StoredBirth record{birth_magic,value,0};
    if(::fsetxattr(fd,birth_attribute,&record,sizeof(record),0))return -1;
    birth_generation.fetch_add(1,std::memory_order_relaxed);
    return 0;
}
int filesystem_statx(int fd, const char *path, int flags, unsigned mask, struct statx *out) {
    int result;
    if (!mine_native_bridge_fast_enabled()) result=::statx(fd,path,flags,mask,out);
    else {
        result=int(mine_native_bridge_syscall(SYS_statx,fd,reinterpret_cast<long>(path),
            flags,mask,reinterpret_cast<long>(out),0));
        // Preserve libc's compatibility path if the host denies this syscall.
        if(result<0 && errno==ENOSYS)result=::statx(fd,path,flags,mask,out);
    }
    if(!result && mask & STATX_BTIME)apply_birth(fd,path,flags,*out);
    return result;
}
ssize_t filesystem_readlink(const char *path, char *buffer, size_t size) {
    if (!mine_native_bridge_fast_enabled()) return ::readlink(path, buffer, size);
    return mine_native_bridge_syscall(SYS_readlink, reinterpret_cast<long>(path),
        reinterpret_cast<long>(buffer), size, 0, 0, 0);
}
long filesystem_syscall(long n, long a, long b, long c, long d, long e, long f) {
    if (!mine_native_bridge_fast_enabled()) return ::syscall(n, a, b, c, d, e, f);
    return mine_native_bridge_syscall(n, a, b, c, d, e, f);
}
int host_chown(const char *path, uint32_t uid, uint32_t gid) {
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    return checked(::chown(name.get(), uid, gid));
}
int host_fchown(int fd,uint32_t uid,uint32_t gid){return checked(::fchown(fd,uid,gid));}
int host_lchown(const char *path, uint32_t uid, uint32_t gid) {
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    return checked(::lchown(name.get(), uid, gid));
}
bool device_name(uint32_t major, uint32_t minor, int32_t &name) {
    // Linux NVMe commonly uses major 259; Darwin has only eight major bits.
    // Device identities are Mine-owned names, stable and unique in this process.
    if (!major && !minor) {
        name = 0;
        return true;
    }
    static std::mutex mutex;
    static std::unordered_map<uint64_t, int32_t> names;
    try {
        std::lock_guard lock(mutex);
        uint64_t key = (uint64_t(major) << 32) | minor;
        auto found = names.find(key);
        if (found != names.end()) {
            name = found->second;
            return true;
        }
        if (names.size() >= INT32_MAX) {
            fail(EOVERFLOW);
            return false;
        }
        name = static_cast<int32_t>(names.size() + 1);
        names.emplace(key, name);
        return true;
    } catch (const std::bad_alloc &) {
        fail(ENOMEM);
        return false;
    }
}
constexpr int guest_bits[] = {4,     8,     0x40,    0x80,     0x100,    0x200,
                              0x400, 0x800, 0x20000, 0x100000, 0x400000, 0x1000000};
constexpr int native_bits[] = {O_NONBLOCK, O_APPEND, O_ASYNC,  O_SYNC,      O_NOFOLLOW, O_CREAT,
                               O_TRUNC,    O_EXCL,   O_NOCTTY, O_DIRECTORY, O_DSYNC,    O_CLOEXEC};
}
int native_open_flags(int flags) {
    // Event-only descriptors carry file identity and metadata, not data I/O.
    if(flags & 0x8000) {
        constexpr int allowed=0x8000|0x1000000|0x100000;
        if(flags & ~allowed)return -1;
        return O_PATH|((flags & 0x1000000)?O_CLOEXEC:0)|((flags & 0x100000)?O_DIRECTORY:0);
    }
    int allowed = 3 | 0x10 | 0x20, native = flags & 3;
    for (size_t i = 0; i < sizeof(guest_bits) / sizeof(*guest_bits); ++i) {
        allowed |= guest_bits[i];
        if (flags & guest_bits[i])
            native |= native_bits[i];
    }
    if ((flags & ~allowed) || (flags & 3) == 3 || (flags & 0x30) == 0x30)
        return -1;
    return native;
}
namespace {
int open_flags(int flags) {
    int native = native_open_flags(flags);
    return native < 0 ? fail(EINVAL) : native;
}
int host_openat(int fd, const char *path, int flags, unsigned mode) {
    int native = open_flags(flags);
    if (native == -1)
        return -1;
    NamespacePath name(path, directory_fd(fd), !(native & O_NOFOLLOW) && !((native & O_CREAT) && (native & O_EXCL)));
    if (name.error()) {
        if (std::getenv("MINE_TRACE_OPEN"))
            std::fprintf(stderr, "mine: open(%s, %#x) namespace error %d\n", path ? path : "(null)",
                         flags, name.error());
        return fail(name.error());
    }
    int result = int(filesystem_syscall(SYS_openat, directory_fd(fd), reinterpret_cast<long>(name.get()),
        native, mode, 0, 0));
    if (result == -1 && errno == ENOENT && (native & O_ACCMODE) == O_RDONLY &&
        !(native & (O_CREAT | O_TRUNC | O_APPEND))) {
        auto resource = readonly_font_resource(path);
        if (!resource.empty())
            result = int(filesystem_syscall(SYS_openat, directory_fd(fd),
                reinterpret_cast<long>(resource.c_str()), native, mode, 0, 0));
    }
    if (result == -1) {
        if (std::getenv("MINE_TRACE_OPEN"))
            std::fprintf(stderr, "mine: open(%s, %#x native %#x) error %d (%s)\n",
                         path ? path : "(null)", flags, native, errno, std::strerror(errno));
        return fail();
    }
    if (flags & 0x30) {
        int lock = (flags & 0x20) ? LOCK_EX : LOCK_SH;
        if (flags & 4)
            lock |= LOCK_NB;
        if (::flock(result, lock)) {
            int error = errno;
            ::close(result);
            return fail(error);
        }
    }
    return result;
}
int host_file_flock(int fd,int operation) {
    if(operation & ~(LOCK_SH|LOCK_EX|LOCK_NB|LOCK_UN))return fail(EINVAL);
    return checked(int(filesystem_syscall(SYS_flock, fd, operation, 0, 0, 0, 0)));
}
int host_fcntl(int fd, int command, uintptr_t argument) {
    switch (command) {
    case 0:
        return checked(socket_aware_fcntl_dup(fd, F_DUPFD, static_cast<int>(argument)));
    case 1:
        return checked(int(filesystem_syscall(SYS_fcntl, fd, F_GETFD, 0, 0, 0, 0)));
    case 2: {
        int result = int(filesystem_syscall(SYS_fcntl, fd, F_SETFD, static_cast<int>(argument), 0, 0, 0));
        if (std::getenv("MINE_TRACE_FD"))
            std::fprintf(stderr, "mine: fcntl(%d, F_SETFD, %llu) result %d errno %d (%s)\n", fd,
                         static_cast<unsigned long long>(argument), result, errno, std::strerror(errno));
        return checked(result);
    }
    case 3: {
        int flags = int(filesystem_syscall(SYS_fcntl, fd, F_GETFL, 0, 0, 0, 0));
        if (flags == -1)
            return fail();
        int guest = flags & O_ACCMODE;
        if(flags & O_PATH)guest|=0x8000;
        for (size_t i = 0; i < sizeof(guest_bits) / sizeof(*guest_bits); ++i)
            if ((flags & native_bits[i]) == native_bits[i])
                guest |= guest_bits[i];
        return guest;
    }
    case 4: {
        int flags = open_flags(static_cast<int>(argument));
        return flags == -1 ? -1 : checked(int(filesystem_syscall(SYS_fcntl, fd, F_SETFL, flags, 0, 0, 0)));
    }
    case 7:
    case 8:
    case 9: {
        if(!argument)return fail(EFAULT);
        static_assert(sizeof(mine_flock64)==24 && offsetof(mine_flock64,type)==20);
        auto *guest=reinterpret_cast<mine_flock64 *>(argument);
        struct flock lock{};
        if(guest->type==1)lock.l_type=F_RDLCK;
        else if(guest->type==2)lock.l_type=F_UNLCK;
        else if(guest->type==3)lock.l_type=F_WRLCK;
        else return fail(EINVAL);
        lock.l_whence=guest->whence;lock.l_start=guest->start;
        lock.l_len=guest->length;lock.l_pid=guest->pid;
        int result=int(filesystem_syscall(SYS_fcntl,fd,command==7?F_GETLK:command==8?F_SETLK:F_SETLKW,
            reinterpret_cast<long>(&lock),0,0,0));
        if(result<0)return fail();
        if(command==7){
            mine_flock64 value{lock.l_start,lock.l_len,lock.l_pid,
                static_cast<int16_t>(lock.l_type==F_RDLCK?1:lock.l_type==F_UNLCK?2:3),lock.l_whence};
            *guest=value;
        }
        return result;
    }
    case 67:
        return checked(socket_aware_fcntl_dup(fd, F_DUPFD_CLOEXEC, static_cast<int>(argument)));
    case 48:
        // F_NOCACHE (macOS): bypass the buffer cache for this descriptor.
        // Linux has no exact equivalent; a no-op keeps callers working.
        return 0;
    case 51:
        // F_FULLFSYNC (macOS): flush data to physical media. Rust's
        // File::sync_all() and atomic-write helpers issue this on Darwin.
        // Linux fsync is the closest durable flush available.
        return checked(::fsync(fd));
    case 50: {
        if (!argument)return fail(EFAULT);
        if (filesystem_syscall(SYS_fcntl,fd,F_GETFD,0,0,0,0)<0)return fail();
        char link[64],native[PATH_MAX+1];
        std::snprintf(link,sizeof(link),"/proc/self/fd/%d",fd);
        ssize_t length=filesystem_readlink(link,native,PATH_MAX);
        if (length<0)return fail();
        if (length==PATH_MAX)return fail(ENAMETOOLONG);
        native[length]=0;
        if (native[0]!='/')return fail(EBADF);
        struct statx descriptor{},named{};
        if (filesystem_statx(fd,"",AT_EMPTY_PATH,STATX_INO|STATX_NLINK,&descriptor)<0)return fail();
        if (!descriptor.stx_nlink || filesystem_statx(AT_FDCWD,native,AT_SYMLINK_NOFOLLOW,STATX_INO,&named)<0 ||
            descriptor.stx_ino!=named.stx_ino || descriptor.stx_dev_major!=named.stx_dev_major ||
            descriptor.stx_dev_minor!=named.stx_dev_minor)return fail(ENOENT);
        auto path=namespace_paths::root().logical(native);
        constexpr size_t guestPathMax=1024;
        if (path.size()>=guestPathMax)return fail(ENAMETOOLONG);
        const size_t bytes=path.size()+1;
        iovec local{path.data(),bytes},remote{reinterpret_cast<void *>(argument),bytes};
        long pid=filesystem_syscall(SYS_getpid,0,0,0,0,0,0);
        return filesystem_syscall(SYS_process_vm_writev,pid,reinterpret_cast<long>(&local),1,
            reinterpret_cast<long>(&remote),1,0)==static_cast<long>(bytes) ? 0 : fail(EFAULT);
    }
    default:
        if (std::getenv("MINE_TRACE_FD"))
            std::fprintf(stderr, "mine: fcntl(%d, cmd=%d, arg=%llu) -> EINVAL (unhandled)\n",
                         fd, command, static_cast<unsigned long long>(argument));
        return fail(EINVAL);
    }
}
int host_statat(int fd, const char *path, mine_stat64 *out, int flags) {
    if (flags & ~0x20)
        return fail(EINVAL);
    if (!out)
        return fail(EFAULT);
    struct statx value{};
    int native_flags = flags & 0x20 ? AT_SYMLINK_NOFOLLOW : 0;
    NamespacePath name(path, directory_fd(fd), !(flags & 0x20));
    if (name.error()) return fail(name.error());
    // NULL path denotes fstat, which acts on the descriptor even if it was unlinked.
    const char *native_path = name.get();
    if (!path) {
        native_path = "";
        native_flags |= AT_EMPTY_PATH;
    }
    int result = filesystem_statx(directory_fd(fd), native_path, native_flags, STATX_BASIC_STATS | STATX_BTIME, &value);
    if (result && errno == ENOENT) {
        auto resource = readonly_font_resource(path);
        if (!resource.empty()) result = filesystem_statx(directory_fd(fd), resource.c_str(), native_flags, STATX_BASIC_STATS | STATX_BTIME, &value);
    }
    if (result) return fail();
    if (value.stx_nlink > UINT16_MAX || value.stx_size > INT64_MAX ||
        value.stx_blocks > INT64_MAX || value.stx_blksize > INT32_MAX)
        return fail(EOVERFLOW);
    mine_stat64 converted{};
    if (!device_name(value.stx_dev_major, value.stx_dev_minor, converted.device) ||
        !device_name(value.stx_rdev_major, value.stx_rdev_minor, converted.rdevice))
        return -1;
    converted.inode = value.stx_ino;
    converted.mode = value.stx_mode;
    converted.links = value.stx_nlink;
    converted.uid = value.stx_uid;
    converted.gid = value.stx_gid;
    converted.access = {value.stx_atime.tv_sec, value.stx_atime.tv_nsec};
    converted.modification = {value.stx_mtime.tv_sec, value.stx_mtime.tv_nsec};
    converted.change = {value.stx_ctime.tv_sec, value.stx_ctime.tv_nsec};
    if (value.stx_mask & STATX_BTIME)
        converted.birth = {value.stx_btime.tv_sec, value.stx_btime.tv_nsec};
    converted.size = value.stx_size;
    converted.blocks = value.stx_blocks;
    converted.block_size = value.stx_blksize;
    if (value.stx_attributes & STATX_ATTR_NODUMP)
        converted.flags |= 1;
    if (value.stx_attributes & STATX_ATTR_IMMUTABLE)
        converted.flags |= 2;
    if (value.stx_attributes & STATX_ATTR_APPEND)
        converted.flags |= 4;
    *out = converted;
    return 0;
}
// Linux mountinfo octal-escapes spaces, tabs, newlines and backslashes.
std::string mount_field(const std::string &encoded) {
    std::string result;
    for (size_t i = 0; i < encoded.size(); ++i) {
        if (encoded[i] == '\\' && i + 3 < encoded.size() &&
            encoded.find_first_not_of("01234567", i+1) >= i+4) {
            result.push_back(char((encoded[i+1]-'0')*64 + (encoded[i+2]-'0')*8 + encoded[i+3]-'0'));
            i += 3;
        } else result.push_back(encoded[i]);
    }
    return result;
}
int host_fstatfs(int fd, mine_statfs *out) {
    static_assert(sizeof(mine_statfs) == 2168 && offsetof(mine_statfs, f_flags) == 64);
    if (!out) return fail(EFAULT);
    struct statfs native{};
    if (::fstatfs(fd, &native)) return fail();
    mine_statfs result{};
    result.f_bsize = native.f_frsize ? native.f_frsize : native.f_bsize;
    result.f_iosize = native.f_bsize;
    result.f_blocks = native.f_blocks;
    result.f_bfree = native.f_bfree;
    result.f_bavail = native.f_bavail;
    result.f_files = native.f_files;
    result.f_ffree = native.f_ffree;
    std::memcpy(&result.f_fsid, &native.f_fsid, sizeof(result.f_fsid));
    result.f_type = uint32_t(native.f_type);
    auto flags = native.f_flags;
    result.f_flags = ((flags & ST_RDONLY) ? 1 : 0) | ((flags & ST_SYNCHRONOUS) ? 2 : 0) |
                     ((flags & ST_NOEXEC) ? 4 : 0) | ((flags & ST_NOSUID) ? 8 : 0) |
                     ((flags & ST_NODEV) ? 16 : 0) | ((flags & ST_NOATIME) ? 0x10000000 : 0);
    struct statx st{};
    if (filesystem_statx(fd, "", AT_EMPTY_PATH, STATX_MNT_ID, &st) == 0 && (st.stx_mask & STATX_MNT_ID)) {
        std::ifstream mounts("/proc/self/mountinfo");
        std::string line;
        while (std::getline(mounts, line)) {
            std::istringstream fields(line);
            uint64_t id;
            if (!(fields >> id) || id != st.stx_mnt_id) continue;
            std::string parent, dev, root, mount, options, type, source;
            fields >> parent >> dev >> root >> mount;
            while (fields >> options && options != "-") {}
            if (!(fields >> type >> source)) break;
            std::snprintf(result.f_fstypename, sizeof(result.f_fstypename), "%s", type.c_str());
            std::snprintf(result.f_mntonname, sizeof(result.f_mntonname), "%s", mount_field(mount).c_str());
            std::snprintf(result.f_mntfromname, sizeof(result.f_mntfromname), "%s", mount_field(source).c_str());
            if (source.starts_with("/dev/") || type == "tmpfs" || type == "overlay" || type == "ramfs")
                result.f_flags |= 0x1000;
            break;
        }
    }
    *out = result;
    return 0;
}
int host_statfs(const char *path, mine_statfs *out) {
    if (!path || !out)
        return fail(EFAULT);
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    int fd = ::open(name.get(), O_PATH | O_CLOEXEC);
    if (fd < 0)
        return fail();
    int result = host_fstatfs(fd, out);
    ::close(fd);
    return result;
}
int host_unmount(const char *dir, int flags) {
    if (!dir) return fail(EFAULT);
    NamespacePath name(dir);
    if (name.error()) return fail(name.error());
    // Darwin only defines MNT_FORCE for unmount; no other flag has a Linux
    // equivalent, so drop them rather than failing the call.
    const int native = (flags & 0x00080000) ? ::MNT_FORCE : 0;
    return checked(::umount2(name.get(), native));
}
int host_getmntinfo(mine_statfs *out, int capacity) {
    std::vector<std::string> mounts;
    std::ifstream input("/proc/self/mountinfo");
    if (!input)
        return fail();
    std::string line;
    while (std::getline(input, line)) {
        std::istringstream fields(line);
        uint64_t id;
        std::string parent, dev, root, mount, options;
        if (!(fields >> id >> parent >> dev >> root >> mount))
            continue;
        while (fields >> options && options != "-") {
        }
        mounts.push_back(mount_field(mount));
    }
    if (!out)
        return static_cast<int>(mounts.size());
    int written = 0;
    for (const auto &mount : mounts) {
        if (written == capacity)
            break;
        if (!host_statfs(mount.c_str(), out + written))
            ++written;
    }
    return written;
}
int host_poll(pollfd *guest, unsigned count, int timeout) {
    static_assert(sizeof(pollfd) == 8 && POLLRDNORM == 0x40 && POLLRDBAND == 0x80);
    if (count && !guest) return fail(EFAULT);
    rlimit limit;
    if (!getrlimit(RLIMIT_NOFILE, &limit) && count > limit.rlim_cur) return fail(EINVAL);
    try {
        if(thread_cancel_pending())return fail(EINTR);
        std::vector<pollfd> native(count);
        for (unsigned i = 0; i < count; ++i) {
            short events = guest[i].events;
            if (guest[i].fd >= 0 && (events & ~0x1ff)) return fail(ENOTSUP);
            native[i] = {guest[i].fd, short((events & 0xff) | ((events & 0x100) ? POLLWRBAND : 0)), 0};
        }
        sigset_t saved{}, wait{};
        int guarded = timeout == 0 ? 0 : thread_poll_wait_begin(&saved, &wait);
        if(guarded < 0)return fail(-guarded);
        struct WaitScope {
            int active;
            const sigset_t *saved;
            ~WaitScope() {if(active)thread_poll_wait_end(saved);}
        } scope{guarded, &saved};
        if(thread_cancel_pending())return fail(EINTR);
        timespec duration{timeout > 0 ? timeout / 1000 : 0,
                          timeout > 0 ? (timeout % 1000) * 1000000L : 0};
        int ready = timeout == 0 ? ::poll(native.data(), native.size(), 0)
                                : ::ppoll(native.data(), native.size(), timeout < 0 ? nullptr : &duration,
                                          guarded ? &wait : nullptr);
        if(thread_cancel_pending())return fail(EINTR);
        if (ready < 0) return fail();
        for (unsigned i = 0; i < count; ++i) {
            short events = native[i].revents;
            guest[i].revents = (events & 0xff) | ((events & POLLWRBAND) ? 0x100 : 0);
        }
        return ready;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
int host_statvfs(const char *path, int fd, mine_statvfs *out) {
    if (!out)
        return fail(EFAULT);
    struct statvfs value{};
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    if (path ? ::statvfs(name.get(), &value) : ::fstatvfs(fd, &value))
        return fail();
    for (auto count : {value.f_blocks, value.f_bfree, value.f_bavail, value.f_files, value.f_ffree,
                       value.f_favail})
        if (count > UINT32_MAX)
            return fail(EOVERFLOW);
    *out = {value.f_bsize,
            value.f_frsize,
            static_cast<uint32_t>(value.f_blocks),
            static_cast<uint32_t>(value.f_bfree),
            static_cast<uint32_t>(value.f_bavail),
            static_cast<uint32_t>(value.f_files),
            static_cast<uint32_t>(value.f_ffree),
            static_cast<uint32_t>(value.f_favail),
            value.f_fsid,
            value.f_flag & (ST_RDONLY | ST_NOSUID),
            value.f_namemax};
    return 0;
}
struct DirectoryPrefix {
    int fd;
    size_t position, size;
    char *buffer;
    int length;
    long seek, padding;
    int flags;
    long mutex_signature;
    char mutex_opaque[56];
    void *positions;
};
static_assert(sizeof(DirectoryPrefix) == MINE_DIRECTORY_PREFIX_SIZE);
struct Directory {
    DirectoryPrefix guest;
    DIR *native;
    mine_dirent64 entry;
};
Directory *host_opendir(const char *path, int fd) {
    auto *result = static_cast<Directory *>(std::calloc(1, sizeof(Directory)));
    if (!result) {
        fail(ENOMEM);
        return nullptr;
    }
    NamespacePath name(path);
    if (name.error()) { std::free(result); fail(name.error()); return nullptr; }
    result->native = path ? ::opendir(name.get()) : ::fdopendir(fd);
    if (!result->native) {
        int error = errno;
        std::free(result);
        fail(error);
        return nullptr;
    }
    result->guest.fd = ::dirfd(result->native);
    result->guest.mutex_signature = 0x32aaaba7;
    return result;
}
mine_dirent64 *host_readdir(Directory *directory) {
    errno = 0;
    auto *entry = ::readdir(directory->native);
    if (!entry) {
        if (errno)
            fail();
        return nullptr;
    }
    auto &converted = directory->entry;
    converted = {};
    converted.inode = entry->d_ino;
    converted.offset = entry->d_off;
    converted.type = entry->d_type;
    converted.name_length = std::strlen(entry->d_name);
    converted.record_length = (offsetof(mine_dirent64, name) + converted.name_length + 1 + 3) & ~3;
    std::memcpy(converted.name, entry->d_name, converted.name_length + 1);
    return &converted;
}
int host_closedir(Directory *directory) {
    int result = checked(::closedir(directory->native));
    std::free(directory);
    return result;
}
long host_directory_position(Directory *directory, int operation, long offset) {
    if (operation == 0)
        return checked(::telldir(directory->native));
    if (operation == 1)
        ::seekdir(directory->native, offset);
    else
        ::rewinddir(directory->native);
    return 0;
}
int host_isatty(int fd) {
    int value = ::isatty(fd);
    if (!value)
        fail();
    return value;
}
int host_ttyname_r(int fd, char *buffer, size_t size) {
    char *name = ::ttyname(fd);
    if (!name) return fail(errno);
    if (strlen(name) + 1 > size) return fail(ERANGE);
    memcpy(buffer, name, strlen(name) + 1);
    return 0;
}
// Linux devpts already exposes an unlocked slave for a fresh /dev/ptmx, so the
// Darwin grantpt/unlockpt pair has no work left; only the name lookup and the
// controlling-terminal attach need host support.
constexpr unsigned long linux_tiocgptn = 0x80045430UL;
constexpr unsigned long linux_tiocsptlck = 0x40045431UL;
constexpr unsigned long linux_tiocsctty = 0x540EUL;
constexpr unsigned long linux_tiocswinsz = 0x5414UL;
int host_pty_open(int flags) {
    int native = native_open_flags(flags);
    if (native < 0) return fail(EINVAL);
    int fd = ::open("/dev/ptmx", native | O_NOCTTY);
    if (fd < 0) return fail();
    // A legacy /dev/ptmx allocates the slave in the locked state; opening it
    // before this clear returns EIO.
    int unlocked = 0;
    if (::ioctl(fd, linux_tiocsptlck, &unlocked) < 0) {
        int error = errno;
        ::close(fd);
        return fail(error);
    }
    return fd;
}
int host_pty_name(int fd, char *buffer, size_t size) {
    unsigned number = 0;
    if (!buffer || !size) return fail(EINVAL);
    if (::ioctl(fd, linux_tiocgptn, &number) < 0) return fail();
    char name[64];
    int length = std::snprintf(name, sizeof(name), "/dev/pts/%u", number);
    if (length < 0 || size_t(length) + 1 > size) return fail(ERANGE);
    std::memcpy(buffer, name, size_t(length) + 1);
    return 0;
}
int host_pty_control(int fd) {
    if (::ioctl(fd, linux_tiocsctty, 0) < 0) return fail();
    return 0;
}
int host_winsize_set(int fd, const void *value) {
    if (!value) return fail(EFAULT);
    if (::ioctl(fd, linux_tiocswinsz, value) < 0) return fail();
    return 0;
}
long long host_lseek(int fd, long long offset, int origin) {
    if (origin == 3) origin = SEEK_HOLE;
    else if (origin == 4) origin = SEEK_DATA;
    return checked(::lseek(fd, offset, origin));
}
long host_pread(int fd, void *buffer, size_t count, long long offset) {
    return checked(::pread(fd, buffer, count, offset));
}
long host_pwrite(int fd, const void *buffer, size_t count, long long offset) {
    return checked(::pwrite(fd, buffer, count, offset));
}
int host_pipe(int *descriptors) {
    int result = ::pipe(descriptors);
    if (std::getenv("MINE_TRACE_FD"))
        std::fprintf(stderr, "mine: pipe result %d fds %d,%d errno %d (%s)\n", result,
                     result ? -1 : descriptors[0], result ? -1 : descriptors[1], errno, std::strerror(errno));
    return checked(result);
}
int host_access(const char *path, int mode) {
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    int result=::access(name.get(),mode);
    if(result && errno==ENOENT && !(mode & ~R_OK)) {
        auto resource=readonly_font_resource(path);
        if(!resource.empty())result=::access(resource.c_str(),mode);
    }
    return checked(result);
}
int host_unlinkat(int fd, const char *path, int flags) {
    if (flags & ~0x80)
        return fail(EINVAL);
    NamespacePath name(path, directory_fd(fd), false);
    if (name.error()) return fail(name.error());
    return checked(::unlinkat(directory_fd(fd), name.get(), flags ? AT_REMOVEDIR : 0));
}
int host_chdir(const char *path) {
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    return checked(::chdir(name.get()));
}
int host_fchdir(int fd) {
    return checked(::fchdir(fd));
}
thread_local bool private_filesystem;
int detach_thread_filesystem() {
    // Darwin changes only the calling thread's cwd. Linux provides the same
    // isolation by detaching this native thread's filesystem attributes.
    if (!private_filesystem) {
        if (filesystem_syscall(SYS_unshare, CLONE_FS, 0, 0, 0, 0, 0)) return fail();
        private_filesystem = true;
    }
    return 0;
}
int host_pthread_chdir_np(const char *path) {
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    if (detach_thread_filesystem()) return -1;
    return checked(static_cast<int>(filesystem_syscall(SYS_chdir, reinterpret_cast<long>(name.get()), 0, 0, 0, 0, 0)));
}
int host_pthread_fchdir_np(int fd) {
    if (detach_thread_filesystem()) return -1;
    return checked(static_cast<int>(filesystem_syscall(SYS_fchdir, fd, 0, 0, 0, 0, 0)));
}
// POSIX shared-memory objects. Linux keeps them as flat names under /dev/shm;
// guest objects get a fixed prefix so they never collide with host users.
bool shm_flat_name(const char *name, std::string &flat) {
    if (!name || name[0] != '/' || strchr(name + 1, '/')) return false;
    flat = "/mine-";
    for (const char *c = name + 1; *c; ++c)
        flat += std::isalnum((unsigned char)*c) || *c == '-' || *c == '_' || *c == '.' ? *c : '_';
    return true;
}
int host_shm_open(const char *name, int flags, unsigned mode) {
    std::string flat;
    if (!shm_flat_name(name, flat)) return fail(EINVAL);
    int native = open_flags(flags);
    if (native == -1) return -1;
    int fd = ::shm_open(flat.c_str(), native, mode_t(mode));
    if (fd < 0) return fail();
    return fd;
}
int host_shm_unlink(const char *name) {
    std::string flat;
    if (!shm_flat_name(name, flat)) return fail(EINVAL);
    return checked(::shm_unlink(flat.c_str()));
}
char *host_getcwd(char *buffer, size_t size) {
    char *physical = ::getcwd(nullptr, 0);
    if (!physical) { fail(); return nullptr; }
    auto logical = active_loader ? namespace_paths::root().logical(physical) : std::string(physical);
    std::free(physical);
    if (size && logical.size() + 1 > size) { fail(ERANGE); return nullptr; }
    if (buffer) {
        if (!size) { fail(EINVAL); return nullptr; }
        std::memcpy(buffer, logical.c_str(), logical.size() + 1); return buffer;
    }
    auto *value = ::strdup(logical.c_str());
    if (!value) { fail(ENOMEM); return nullptr; }
    return static_cast<char *>(adopt_guest_allocation(value));
}
char *host_realpath(const char *path, char *buffer) {
    NamespacePath name(path);
    if (name.error()) { fail(name.error()); return nullptr; }
    auto *value = ::realpath(name.get(), nullptr);
    if (!value) {
        fail();
        return nullptr;
    }
    if (name.mapped()) {
        auto logical = namespace_paths::root().logical(value);
        if (logical != value) {
            std::free(value); value = ::strdup(logical.c_str());
            if (!value) { fail(ENOMEM); return nullptr; }
        }
    }
    if (!buffer)
        return static_cast<char *>(adopt_guest_allocation(value));
    size_t size = std::strlen(value) + 1;
    if (size > 1024) {
        std::free(value);
        fail(ENAMETOOLONG);
        return nullptr;
    }
    std::memcpy(buffer, value, size);
    std::free(value);
    return buffer;
}
long host_readlink(const char *path, char *buffer, size_t size) {
    NamespacePath name(path, AT_FDCWD, false);
    if (name.error()) return fail(name.error());
    return checked(filesystem_readlink(name.get(), buffer, size));
}
int host_symlink(const char *target, const char *path) {
    NamespacePath name(path, AT_FDCWD, false);
    if (name.error()) return fail(name.error());
    return checked(::symlink(target, name.get()));
}
int host_link(const char *target, const char *path) {
    NamespacePath source(target, AT_FDCWD, false), destination(path, AT_FDCWD, false);
    if (source.error() || destination.error()) return fail(source.error() ? source.error() : destination.error());
    return checked(::link(source.get(), destination.get()));
}
int host_renameatx(int fromfd, const char *from, int tofd, const char *to, unsigned flags) {
    unsigned native = 0;
    if (flags == 4)
        native = RENAME_NOREPLACE;
    else if (flags == 2)
        native = RENAME_EXCHANGE;
    else if (flags)
        return fail(ENOTSUP);
    fromfd = directory_fd(fromfd);
    tofd = directory_fd(tofd);
    NamespacePath source(from, fromfd, false), destination(to, tofd, false);
    if (source.error() || destination.error()) return fail(source.error() ? source.error() : destination.error());
    return checked(native ? ::renameat2(fromfd, source.get(), tofd, destination.get(), native)
                          : ::renameat(fromfd, source.get(), tofd, destination.get()));
}
int host_rename(const char *from, const char *to) { return host_renameatx(-2, from, -2, to, 0); }
int host_renamex(const char *from, const char *to, unsigned flags) { return host_renameatx(-2, from, -2, to, flags); }
int host_truncate(const char *path, int fd, long long size) {
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    return checked(path ? ::truncate(name.get(), size) : ::ftruncate(fd, size));
}
int host_mkdirat(int fd, const char *path, unsigned mode) {
    NamespacePath name(path, directory_fd(fd), false);
    if (name.error()) return fail(name.error());
    return checked(::mkdirat(directory_fd(fd), name.get(), mode));
}
int host_fchmodat(int fd, const char *path, unsigned mode, int flags) {
    if (flags & ~0x20)
        return fail(EINVAL);
    NamespacePath name(path, directory_fd(fd), !(flags & 0x20));
    if (name.error()) return fail(name.error());
    return checked(path ? ::fchmodat(directory_fd(fd), name.get(), mode, flags ? AT_SYMLINK_NOFOLLOW : 0)
                        : ::fchmod(fd, mode));
}
int host_fchownat(int fd, const char *path, unsigned uid, unsigned gid, int flags) {
    if (flags & ~0x20)
        return fail(EINVAL);
    NamespacePath name(path, directory_fd(fd), !(flags & 0x20));
    if (name.error()) return fail(name.error());
    int follow = flags ? AT_SYMLINK_NOFOLLOW : 0;
    return checked(path ? ::fchownat(directory_fd(fd), name.get(), uid, gid, follow)
                        : ::fchown(fd, uid, gid));
}
struct FileReferenceDescriptor {
    int value=-1;
    ~FileReferenceDescriptor() { if (value>=0) ::close(value); }
};
static_assert(sizeof(mine_file_reference)==32 && offsetof(mine_file_reference,volume)==8);
bool validFileReference(const mine_file_reference *reference) {
    return reference && reference->size==sizeof(*reference) &&
        reference->version==MINE_FILE_REFERENCE_VERSION && !reference->reserved &&
        !(reference->flags & ~MINE_FILE_REFERENCE_DIRECTORY);
}
int host_file_reference_create(const char *path,mine_file_reference *out) {
    if (!path || !out) return fail(EFAULT);
    if (!validFileReference(out)) return fail(EINVAL);
    try {
        NamespacePath mapped(path,AT_FDCWD,false);
        if (mapped.error()) return fail(mapped.error());
        std::string named=mapped.get();
        if (named.empty()) return fail(ENOENT);
        while (named.size()>1 && named.back()=='/') named.pop_back();
        const auto slash=named.rfind('/');
        std::string parent=slash==std::string::npos ? "." : slash ? named.substr(0,slash) : "/";
        std::string leaf=slash==std::string::npos ? named : named.substr(slash+1);
        std::unique_ptr<char,decltype(&::free)> canonical(::realpath(
            leaf=="." || leaf==".." ? named.c_str() : parent.c_str(),nullptr),&::free);
        if (!canonical) return fail();
        // Resolve the parent, preserving the leaf itself, including symlinks
        // and literal names ending in " (deleted)". A concurrent move may
        // fail registration, but must never identify a different hard link.
        std::string known=canonical.get();
        if (!leaf.empty() && leaf!="." && leaf!="..") {
            if (known.back()!='/') known+='/';
            known+=leaf;
        }
        FileReferenceToken token{};
        FileReferenceType type=FileReferenceType::Other;
        if (int error=create_file_reference(known,&token,&type)) return fail(error);
        *out={sizeof(*out),MINE_FILE_REFERENCE_VERSION,token.volume,token.link,
            type==FileReferenceType::Directory?unsigned(MINE_FILE_REFERENCE_DIRECTORY):0u,0};
        return 0;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
long host_file_reference_path(const mine_file_reference *reference,char *out,uint64_t capacity) {
    if (!reference || (!out && capacity)) return fail(EFAULT);
    if (!validFileReference(reference) || !reference->link) return fail(EINVAL);
    try {
        std::string physical;
        if (int error=resolve_file_reference({reference->volume,reference->link},physical)) return fail(error);
        const auto path=namespace_paths::root().logical(physical);
        if (path.size()>=MINE_FILE_REFERENCE_PATH_CAPACITY) return fail(ENAMETOOLONG);
        // A reference can arrive from a process using a different runtime.
        // Its current logical path must still address the retained entry;
        // /usr/bin overlays must not redirect it to another runtime's tool.
        NamespacePath visible(path.c_str(),AT_FDCWD,false);
        if (visible.error()) return fail(visible.error());
        if (physical!=visible.get()) {
            FileReferenceDescriptor descriptor{::open(visible.get(),O_PATH|O_NOFOLLOW|O_CLOEXEC)};
            if (descriptor.value<0) return fail();
            char actual[MINE_FILE_REFERENCE_PATH_CAPACITY];
            const auto link="/proc/self/fd/"+std::to_string(descriptor.value);
            const auto length=filesystem_readlink(link.c_str(),actual,sizeof(actual));
            if (length<0) return fail();
            if (length==sizeof(actual)) return fail(ENAMETOOLONG);
            if (std::string_view(actual,length)!=physical) return fail(ENOENT);
        }
        const auto required=path.size()+1;
        if (!capacity) return required;
        if (capacity<required) return fail(ERANGE);
        std::memcpy(out,path.c_str(),required);
        return required;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
int host_file_is_alias(const char *path) {
    unsigned char info[32];
    NamespacePath name(path, AT_FDCWD, false);
    if (name.error()) return fail(name.error());
    ssize_t n=::lgetxattr(name.get(),"user.com.apple.FinderInfo",info,sizeof(info));
    if(n<0){if(errno==ENODATA || errno==ENOTSUP)return 0;return fail();}
    return n==32 && (info[8]&0x80) ? 1 : 0;
}
int host_file_set_birth_time(const char *path,const mine_file_time *value,unsigned nofollow) {
    if(!value || !path)return fail(EFAULT);
    if(nofollow>1 || value->nanoseconds<0 || value->nanoseconds>=1000000000)return fail(EINVAL);
    NamespacePath name(path,AT_FDCWD,!nofollow);
    if(name.error())return fail(name.error());
    // A write-only inode may accept a user xattr while none of our stat
    // readers can retrieve it. Do not report an unobservable creation time.
    StoredBirth previous{};
    if(birth_query(-1,name.get(),nofollow,previous)<0 && errno!=ENODATA && errno!=ERANGE)
        return fail();
    const StoredBirth record{birth_magic,*value,0};
    int result=nofollow ? ::lsetxattr(name.get(),birth_attribute,&record,sizeof(record),0)
                        : ::setxattr(name.get(),birth_attribute,&record,sizeof(record),0);
    if(result)return fail();
    birth_generation.fetch_add(1,std::memory_order_relaxed);
    return 0;
}
int host_file_set_immutable(const char *path,unsigned enabled,unsigned nofollow) {
    if(!path)return fail(EFAULT);
    if(enabled>1 || nofollow>1)return fail(EINVAL);
    NamespacePath name(path,AT_FDCWD,!nofollow);
    if(name.error())return fail(name.error());
    struct statx status{};
    if(filesystem_statx(AT_FDCWD,name.get(),nofollow?AT_SYMLINK_NOFOLLOW:0,STATX_BASIC_STATS,&status))return fail();
    if(status.stx_attributes_mask & STATX_ATTR_IMMUTABLE &&
       bool(status.stx_attributes & STATX_ATTR_IMMUTABLE)==bool(enabled))return 0;
    int fd=::open(name.get(),O_RDONLY|O_NONBLOCK|O_CLOEXEC|(nofollow?O_NOFOLLOW:0));
    if(fd<0)return fail();
    unsigned long flags=0;
    int result=::ioctl(fd,FS_IOC_GETFLAGS,&flags),error=errno;
    if(!result && bool(flags & FS_IMMUTABLE_FL)!=bool(enabled)) {
        flags=enabled ? flags|FS_IMMUTABLE_FL : flags&~FS_IMMUTABLE_FL;
        result=::ioctl(fd,FS_IOC_SETFLAGS,&flags);error=errno;
    }
    ::close(fd);
    return result ? fail(error) : 0;
}
bool attribute_name(const char *name,std::string &native) {
    if(!name||!*name){fail(EINVAL);return false;}
    if(!std::strcmp(name,birth_logical_attribute)){guest_errno=93;return false;}
    native="user.";native+=name;
    return true;
}
constexpr int xattr_nofollow = 0x01, xattr_create = 0x02, xattr_replace = 0x04;
constexpr int xattr_nodefault = 0x10, xattr_showcompression = 0x20;
constexpr std::string_view resource_fork = "com.apple.ResourceFork";

#include "file_attributes.inc"

int xattr_error(int error) {
    if (error != ENODATA) return fail(error);
    guest_errno = 93; // Darwin ENOATTR.
    return -1;
}

struct XattrTarget {
    int fd;
    bool nofollow;
    NamespacePath path;

    XattrTarget(const char *value, int descriptor, int options)
        : fd(descriptor), nofollow(options & xattr_nofollow), path(value, AT_FDCWD, !nofollow) {}

    ssize_t get(const char *name, void *data, size_t size) const {
        if (fd != -1) return ::fgetxattr(fd, name, data, size);
        return nofollow ? ::lgetxattr(path.get(), name, data, size) : ::getxattr(path.get(), name, data, size);
    }
    int set(const char *name, const void *data, size_t size, int flags) const {
        if (fd != -1) return ::fsetxattr(fd, name, data, size, flags);
        return nofollow ? ::lsetxattr(path.get(), name, data, size, flags) : ::setxattr(path.get(), name, data, size, flags);
    }
    int remove(const char *name) const {
        if (fd != -1) return ::fremovexattr(fd, name);
        return nofollow ? ::lremovexattr(path.get(), name) : ::removexattr(path.get(), name);
    }
    ssize_t list(char *data, size_t size) const {
        if (fd != -1) return ::flistxattr(fd, data, size);
        return nofollow ? ::llistxattr(path.get(), data, size) : ::listxattr(path.get(), data, size);
    }
};

enum class XattrOp : int { Get, Set, Remove, List };
long host_xattr(int operation, const char *path, int fd, const char *key, void *data, size_t size,
                uint32_t position, int options) {
    const auto op = static_cast<XattrOp>(operation);
    const int allowed = xattr_nodefault | (fd == -1 ? xattr_nofollow : 0) |
                        (op == XattrOp::Set ? xattr_create | xattr_replace : 0) |
                        (op == XattrOp::Get || op == XattrOp::List ? xattr_showcompression : 0);
    if (options & ~allowed || (options & (xattr_create | xattr_replace)) == (xattr_create | xattr_replace))
        return fail(EINVAL);
    if (!path && fd < 0) return fail(fd == -1 ? EFAULT : EBADF);
    if (size > SSIZE_MAX || (op == XattrOp::Set && !data && size)) return fail(EINVAL);
    try {
        XattrTarget target(path, fd, options);
        if (target.path.error()) return fail(target.path.error());
        if (op == XattrOp::List) {
            // Linux also exposes security/system/trusted attributes. Guest
            // metadata shares the same user. namespace as Foundation.
            std::vector<char> names(65536);
            const ssize_t count = target.list(names.data(), names.size());
            if (count < 0) return fail();
            constexpr std::string_view prefix = "user.";
            size_t written = 0;
            for (const char *entry = names.data(), *end = entry + count; entry < end;) {
                std::string_view name(entry);
                entry += name.size() + 1;
                if (!name.starts_with(prefix) || name==birth_attribute) continue;
                name.remove_prefix(prefix.size());
                if (name.empty() || name.size() > 127) continue;
                std::memmove(names.data() + written, name.data(), name.size() + 1);
                written += name.size() + 1;
            }
            if (data && size) {
                if (written > size) return fail(ERANGE);
                std::memcpy(data, names.data(), written);
            }
            return written;
        }

        if (!key) return fail(EFAULT);
        if (std::strlen(key) > 127) return fail(ENAMETOOLONG);
        std::string name;
        if (!attribute_name(key, name)) return -1;
        const bool resource = key == resource_fork;
        if (position && !resource) return fail(EINVAL);
        // Serialize updates to the fork value, including whole-value writes
        // and removal, with positioned read/modify/write operations.
        static std::mutex resource_fork_lock;
        std::unique_lock resource_guard(resource_fork_lock, std::defer_lock);
        if (resource && op != XattrOp::Get) resource_guard.lock();
        if (op == XattrOp::Remove) {
            int status = target.remove(name.c_str());
            return status < 0 ? xattr_error(errno) : status;
        }
        if (op == XattrOp::Get && (!resource || (!position && !data))) {
            auto count = target.get(name.c_str(), data, data ? size : 0);
            return count < 0 ? xattr_error(errno) : count;
        }
        int native = options & xattr_create ? XATTR_CREATE : options & xattr_replace ? XATTR_REPLACE : 0;
        if (op == XattrOp::Set && !position) {
            int status = target.set(name.c_str(), data, size, native);
            return status < 0 ? xattr_error(errno) : status;
        }

        // A nonzero resource-fork position addresses a byte range within the
        // value. A kernel xattr replacement remains atomic for other readers.
        std::vector<char> bytes(65536);
        ssize_t count = target.get(name.c_str(), bytes.data(), bytes.size());
        if (count < 0) {
            if (op != XattrOp::Set || errno != ENODATA || native == XATTR_REPLACE)
                return xattr_error(errno);
            count = 0;
        }
        if (op == XattrOp::Get) {
            size_t available = position < count ? size_t(count) - position : 0;
            if (!data) return available;
            available = std::min(available, size);
            if (available) std::memcpy(data, bytes.data() + position, available);
            return available;
        }
        if (position > bytes.size() || size > bytes.size() - position) return fail(E2BIG);
        if (size) std::memcpy(bytes.data() + position, data, size);
        const int status = target.set(name.c_str(), bytes.data(), std::max<size_t>(count, position + size), native);
        return status < 0 ? xattr_error(errno) : status;
    } catch (const std::bad_alloc &) {
        return fail(ENOMEM);
    }
}
long host_file_read_attribute(const char *path,const char *attribute,void *bytes,uint64_t capacity,unsigned nofollow) {
    if(nofollow>1||capacity>SSIZE_MAX||(!bytes&&capacity))return fail(EINVAL);
    std::string native;
    if(!attribute_name(attribute,native))return -1;
    NamespacePath name(path,AT_FDCWD,!nofollow);
    if(name.error())return fail(name.error());
    auto result=nofollow?::lgetxattr(name.get(),native.c_str(),bytes,capacity)
                        : ::getxattr(name.get(),native.c_str(),bytes,capacity);
    // Darwin distinguishes a missing attribute from a stream with no data.
    if(result<0&&errno==ENODATA){guest_errno=93;return -1;}
    return checked(result);
}
int host_file_write_attribute(const char *path,const char *attribute,const void *bytes,uint64_t size,unsigned nofollow) {
    if(nofollow>1||size>SSIZE_MAX||(!bytes&&size))return fail(EINVAL);
    std::string native;
    if(!attribute_name(attribute,native))return -1;
    NamespacePath name(path,AT_FDCWD,!nofollow);
    if(name.error())return fail(name.error());
    return checked(nofollow?::lsetxattr(name.get(),native.c_str(),bytes,size,0)
                            : ::setxattr(name.get(),native.c_str(),bytes,size,0));
}
int host_file_remove_attribute(const char *path,const char *attribute,unsigned nofollow) {
    if(nofollow>1)return fail(EINVAL);
    std::string native;
    if(!attribute_name(attribute,native))return -1;
    NamespacePath name(path,AT_FDCWD,!nofollow);
    if(name.error())return fail(name.error());
    int result=nofollow?::lremovexattr(name.get(),native.c_str())
                       : ::removexattr(name.get(),native.c_str());
    if(result<0&&errno==ENODATA){guest_errno=93;return -1;}
    return checked(result);
}
#include "file_security.inc"
unsigned host_umask(unsigned mask) {
    return ::umask(mask);
}
int host_utimensat(int fd, const char *path, const mine_file_time *times, int flags) {
    if (flags & ~0x20)
        return fail(EINVAL);
    timespec native[2];
    if (times)
        for (int i = 0; i < 2; ++i) {
            if (times[i].nanoseconds < -2 || times[i].nanoseconds >= 1000000000)
                return fail(EINVAL);
            native[i] = {times[i].seconds, times[i].nanoseconds == -1   ? UTIME_NOW
                                           : times[i].nanoseconds == -2 ? UTIME_OMIT
                                                                        : times[i].nanoseconds};
        }
    NamespacePath name(path, directory_fd(fd), !(flags & 0x20));
    if (name.error()) return fail(name.error());
    return checked(path ? ::utimensat(directory_fd(fd), name.get(), times ? native : nullptr,
                                      flags ? AT_SYMLINK_NOFOLLOW : 0)
                        : ::futimens(fd, times ? native : nullptr));
}
int native_pathconf_name(int name) {
    switch (name) {
    case 1: return _PC_LINK_MAX;
    case 2: return _PC_MAX_CANON;
    case 3: return _PC_MAX_INPUT;
    case 4: return _PC_NAME_MAX;
    case 5: return _PC_PATH_MAX;
    case 6: return _PC_PIPE_BUF;
    case 7: return _PC_CHOWN_RESTRICTED;
    case 8: return _PC_NO_TRUNC;
    case 9: return _PC_VDISABLE;
    case 15: return _PC_2_SYMLINKS;
    case 16: return _PC_ALLOC_SIZE_MIN;
    case 17: return _PC_ASYNC_IO;
    case 18: return _PC_FILESIZEBITS;
    case 19: return _PC_PRIO_IO;
    case 20: return _PC_REC_INCR_XFER_SIZE;
    case 21: return _PC_REC_MAX_XFER_SIZE;
    case 22: return _PC_REC_MIN_XFER_SIZE;
    case 23: return _PC_REC_XFER_ALIGN;
    case 24: return _PC_SYMLINK_MAX;
    case 25: return _PC_SYNC_IO;
    default: return -1;
    }
}
long host_fpathconf(int fd, int name) {
    if (int native = native_pathconf_name(name); native >= 0) {
        errno = 0;
        long value = ::fpathconf(fd, native);
        return value == -1 && errno ? fail() : value;
    }
    if (name != 11 && name != 12) return fail(EINVAL);
    struct statfs fs{};
    if (::fstatfs(fd, &fs)) return fail();
    if (name == 12) return 1;
    if (fs.f_type == MSDOS_SUPER_MAGIC || fs.f_type == EXFAT_SUPER_MAGIC) return 0;
    int flags = 0;
    if (!::ioctl(fd, FS_IOC_GETFLAGS, &flags) && (flags & FS_CASEFOLD_FL)) return 0;
    return 1;
}
long host_pathconf(const char *path, int name) {
    errno = 0;
    NamespacePath mapped(path);
    if (mapped.error()) return fail(mapped.error());
    int native = native_pathconf_name(name);
    if (native < 0) {
        if (name != 11 && name != 12) return fail(EINVAL);
        int fd = ::open(mapped.get(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) return fail();
        long value = host_fpathconf(fd, name);
        ::close(fd);
        return value;
    }
    long value = ::pathconf(mapped.get(), native);
    if (value == -1 && errno)
        fail();
    return value;
}
long host_sysconf(int name) {
    int native;
    switch (name) {
    case 3:
        native = _SC_CLK_TCK;
        break;
    case 5:
        native = _SC_OPEN_MAX;
        break;
    case 29:
        native = _SC_PAGESIZE;
        break;
    case 57:
        native = _SC_NPROCESSORS_CONF;
        break;
    case 58:
        native = _SC_NPROCESSORS_ONLN;
        break;
    default:
        return fail(EINVAL);
    }
    errno = 0;
    long value = ::sysconf(native);
    if (value == -1 && errno)
        fail();
    return value;
}
char *host_mkdtemp(char *path) {
    NamespacePath name(path, AT_FDCWD, false);
    if (name.error()) { fail(name.error()); return nullptr; }
    auto *result = ::mkdtemp(name.mapped() ? name.storage().data() : path);
    if (!result) fail();
    else if (name.mapped()) std::memcpy(path + std::strlen(path) - 6, result + std::strlen(result) - 6, 6);
    return result ? path : nullptr;
}
int host_mkstemp(char *path) {
    NamespacePath name(path, AT_FDCWD, false);
    if (name.error()) return fail(name.error());
    int result = ::mkstemp(name.mapped() ? name.storage().data() : path);
    if (result >= 0 && name.mapped()) std::memcpy(path + std::strlen(path) - 6, name.storage().data() + name.storage().size() - 6, 6);
    return checked(result);
}
int host_dup(int fd, int target) {
    return checked(socket_aware_dup(fd, target));
}
int host_fsync(int fd) {
    return checked(::fsync(fd));
}
_copyfile_state *host_copyfile_state_alloc() {
    auto *state = new (std::nothrow) _copyfile_state;
    if (!state) fail(ENOMEM);
    return state;
}
int host_copyfile_state_free(_copyfile_state *state) {
    delete state;
    return 0;
}
int host_copyfile_state_get(_copyfile_state *state, unsigned flag, void *out) {
    if (!state || !out) return fail(EINVAL);
    switch (flag) {
    case COPYFILE_STATE_SRC_FD: *static_cast<int *>(out) = state->source_fd; break;
    case COPYFILE_STATE_DST_FD: *static_cast<int *>(out) = state->destination_fd; break;
    case COPYFILE_STATE_SRC_FILENAME:
        *static_cast<const char **>(out) = state->source_name.empty() ? nullptr : state->source_name.c_str();
        break;
    case COPYFILE_STATE_DST_FILENAME:
        *static_cast<const char **>(out) = state->destination_name.empty() ? nullptr : state->destination_name.c_str();
        break;
    case COPYFILE_STATE_STATUS_CB: *static_cast<copyfile_callback_t *>(out) = state->callback; break;
    case COPYFILE_STATE_STATUS_CTX: *static_cast<void **>(out) = state->context; break;
    case COPYFILE_STATE_COPIED: *static_cast<int64_t *>(out) = state->copied; break;
    case COPYFILE_STATE_XATTRNAME: *static_cast<const char **>(out) = state->xattr; break;
    default: return fail(EINVAL);
    }
    return 0;
}
int host_copyfile_state_set(_copyfile_state *state, unsigned flag, const void *value) {
    if (!state) return fail(EINVAL);
    try {
        switch (flag) {
        case COPYFILE_STATE_SRC_FD:
        case COPYFILE_STATE_DST_FD:
            if (!value) return fail(EINVAL);
            (flag == COPYFILE_STATE_SRC_FD ? state->source_fd : state->destination_fd) =
                *static_cast<const int *>(value);
            break;
        case COPYFILE_STATE_SRC_FILENAME:
        case COPYFILE_STATE_DST_FILENAME:
            (flag == COPYFILE_STATE_SRC_FILENAME ? state->source_name : state->destination_name) =
                value ? static_cast<const char *>(value) : "";
            break;
        case COPYFILE_STATE_STATUS_CB: state->callback = reinterpret_cast<copyfile_callback_t>(value); break;
        case COPYFILE_STATE_STATUS_CTX: state->context = const_cast<void *>(value); break;
        default: return fail(EINVAL);
        }
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
    return 0;
}
int copy_progress(_copyfile_state &state, int kind, int error = 0) {
    if (!state.callback) return error;
    if (error) guest_errno = darwin_errno(error);
    int action = state.callback(kind, error ? COPYFILE_ERR : COPYFILE_PROGRESS, &state,
        state.source_name.empty() ? nullptr : state.source_name.c_str(),
        state.destination_name.empty() ? nullptr : state.destination_name.c_str(), state.context);
    if (action == COPYFILE_QUIT) return ECANCELED;
    return error && action != COPYFILE_SKIP ? error : 0;
}
struct FileCopyCancellation {
    const uint64_t *generation;
    uint64_t expected;
    bool cancelled() const { return __atomic_load_n(generation, __ATOMIC_RELAXED) != expected; }
};
int copy_data(int from, int to, _copyfile_state &state, const FileCopyCancellation *cancel = nullptr) {
    bool use_buffer = state.callback != nullptr;
    if (!use_buffer) {
        for (;;) {
            if (cancel && cancel->cancelled()) return ECANCELED;
            ssize_t count = ::copy_file_range(from, nullptr, to, nullptr, 1u << 20, 0);
            if (count > 0) { state.copied += count; continue; }
            if (count == 0) break;
            if (errno == EINTR) continue;
            if (errno == ENOSYS || errno == EXDEV || errno == EINVAL || errno == EOPNOTSUPP) {
                use_buffer = true;
                break;
            }
            return errno;
        }
    }
    if (use_buffer) {
        char buffer[65536];
        for (;;) {
            if (cancel && cancel->cancelled()) return ECANCELED;
            ssize_t count = ::read(from, buffer, sizeof(buffer));
            if (count < 0) {
                if (errno == EINTR) continue;
                return copy_progress(state, COPYFILE_COPY_DATA, errno);
            }
            if (!count) break;
            for (ssize_t offset = 0; offset < count;) {
                ssize_t written = ::write(to, buffer + offset, count - offset);
                if (written < 0) {
                    if (errno == EINTR) continue;
                    return copy_progress(state, COPYFILE_COPY_DATA, errno);
                }
                if (!written) return copy_progress(state, COPYFILE_COPY_DATA, EIO);
                offset += written;
                state.copied += written;
                if (int error = copy_progress(state, COPYFILE_COPY_DATA)) return error;
            }
        }
    }
    auto end = ::lseek(to, 0, SEEK_CUR);
    return end < 0 || ::ftruncate(to, end) ? errno : 0;
}
int copy_xattrs(int from, int to, _copyfile_state &state) {
    ssize_t size = ::flistxattr(from, nullptr, 0);
    if (size <= 0) return size < 0 && errno != ENOTSUP ? errno : 0;
    std::vector<char> names(size);
    size = ::flistxattr(from, names.data(), names.size());
    if (size < 0) return errno;
    std::vector<char> data;
    for (const char *key = names.data(); key < names.data() + size; key += std::strlen(key) + 1) {
        if (std::strncmp(key, "user.", 5) || !std::strcmp(key,birth_attribute)) continue;
        ssize_t bytes = ::fgetxattr(from, key, nullptr, 0);
        if (bytes < 0 && errno == ENODATA) continue;
        int error = bytes < 0 ? errno : 0;
        if (!error) {
            data.resize(std::max<ssize_t>(bytes, 1));
            bytes = ::fgetxattr(from, key, data.data(), data.size());
            if (bytes < 0 || ::fsetxattr(to, key, data.data(), bytes, 0)) error = errno;
        }
        state.xattr = key + 5;
        error = copy_progress(state, COPYFILE_COPY_XATTR, error);
        state.xattr = nullptr;
        if (error) return error;
    }
    return 0;
}
int copy_metadata(int from, int to, const struct stat &source, _copyfile_state &state, unsigned flags) {
    if (flags & COPYFILE_XATTR) {
        if (int error = copy_xattrs(from, to, state)) return error;
    }
    if (flags & COPYFILE_STAT) {
        if (::fchown(to, source.st_uid, source.st_gid) && errno != EPERM) return errno;
        struct statx birthStatus{};
        if(filesystem_statx(from,"",AT_EMPTY_PATH,STATX_BASIC_STATS|STATX_BTIME,&birthStatus))return errno;
        if(birthStatus.stx_mask & STATX_BTIME) {
            mine_file_time birth{birthStatus.stx_btime.tv_sec,birthStatus.stx_btime.tv_nsec};
            if(write_birth_fd(to,birth))return errno;
        }
        if (::fchmod(to, source.st_mode & 01777)) return errno;
        timespec dates[] = {source.st_atim, source.st_mtim};
        if (::futimens(to, dates)) return errno;
    }
    if (flags & COPYFILE_ACL) {
        auto acl = ::acl_get_fd(from);
        if (!acl) return errno == ENOTSUP ? 0 : errno;
        int error = ::acl_set_fd(to, acl) ? errno : 0;
        ::acl_free(acl);
        return error;
    }
    return 0;
}
int copy_regular(int from, int to, _copyfile_state &state, unsigned flags) {
    struct stat source{}, target{};
    if (::fstat(from, &source) || ::fstat(to, &target)) return errno;
    if (!S_ISREG(source.st_mode) || !S_ISREG(target.st_mode)) return ENOTSUP;
    if (source.st_ino == target.st_ino && source.st_dev == target.st_dev) return EINVAL;
    state.copied = 0;
    if (flags & COPYFILE_DATA) {
        if (int error = copy_data(from, to, state)) return error;
    }
    return copy_metadata(from, to, source, state, flags);
}
int host_fcopyfile(int from, int to, _copyfile_state *state, unsigned flags) {
    if (flags & ~COPYFILE_ALL) return fail(ENOTSUP);
    try {
        _copyfile_state local;
        auto &job = state ? *state : local;
        if (from == -2) from = job.source_fd;
        if (to == -2) to = job.destination_fd;
        if (from < 0 || to < 0) return fail(EBADF);
        job.source_fd = from;
        job.destination_fd = to;
        if (int error = copy_regular(from, to, job, flags)) return fail(error);
        return 0;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
struct CopyFileFD {
    int value;
    ~CopyFileFD() { if (value >= 0) ::close(value); }
};

int archive_error(archive *writer) {
    int error = archive_errno(writer);
    return error > 0 ? error : EIO;
}
bool same_inode(const struct stat &a, const struct stat &b) {
    return a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}
struct UploadArchive {
    archive *writer;
    const FileCopyCancellation &cancel;
    const struct stat &staging;
    std::array<char, 65536> buffer;

    int directory(int fd, const std::string &prefix) {
        CopyFileFD scan{::openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)};
        if (scan.value < 0) return errno;
        auto *stream = ::fdopendir(scan.value);
        if (!stream) return errno;
        scan.value = -1;
        auto close_directory = [](DIR *directory) { ::closedir(directory); };
        std::unique_ptr<DIR, decltype(close_directory)> entries(stream, close_directory);
        for (;;) {
            if (cancel.cancelled()) return ECANCELED;
            errno = 0;
            const auto *item = ::readdir(entries.get());
            if (!item) return errno;
            auto name = item->d_name;
            if (!std::strcmp(name, ".") || !std::strcmp(name, "..")) continue;
            if (int error = add(fd, name, prefix + name)) return error;
        }
    }

    int add(int parent, const char *name, const std::string &path) {
        struct stat status{};
        if (::fstatat(parent, name, &status, AT_SYMLINK_NOFOLLOW)) return errno;
        if (same_inode(status, staging)) return 0;
        const bool is_directory = S_ISDIR(status.st_mode);
        const bool is_link = S_ISLNK(status.st_mode);
        if (!is_directory && !is_link && !S_ISREG(status.st_mode)) return ENOTSUP;
        CopyFileFD input{-1};
        std::unique_ptr<archive_entry, decltype(&archive_entry_free)> entry(archive_entry_new(), archive_entry_free);
        if (!entry) return ENOMEM;
        archive_entry_set_pathname_utf8(entry.get(), path.c_str());
        if (is_link) {
            std::array<char, PATH_MAX + 1> link{};
            ssize_t length = ::readlinkat(parent, name, link.data(), PATH_MAX);
            if (length < 0) return errno;
            if (length == PATH_MAX) return ENAMETOOLONG;
            archive_entry_set_symlink_utf8(entry.get(), link.data());
        } else {
            input.value = ::openat(parent, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC |
                                                O_NONBLOCK | (is_directory ? O_DIRECTORY : 0));
            if (input.value < 0) return errno;
            struct stat opened{};
            if (::fstat(input.value, &opened)) return errno;
            if (!same_inode(status, opened)) return ESTALE;
            status = opened;
        }
        archive_entry_copy_stat(entry.get(), &status);
        if (is_directory || is_link) archive_entry_set_size(entry.get(), 0);
        if (archive_write_header(writer, entry.get()) != ARCHIVE_OK) return archive_error(writer);
        if (!is_directory && !is_link) {
            for (off_t remaining = status.st_size; remaining > 0;) {
                if (cancel.cancelled()) return ECANCELED;
                auto count = ::read(input.value, buffer.data(), std::min<off_t>(remaining, buffer.size()));
                if (count < 0 && errno == EINTR) continue;
                if (count <= 0) return count < 0 ? errno : EIO;
                auto written = archive_write_data(writer, buffer.data(), count);
                if (written != count) return written < 0 ? archive_error(writer) : EIO;
                remaining -= count;
            }
        }
        if (archive_write_finish_entry(writer) != ARCHIVE_OK) return archive_error(writer);
        return is_directory ? directory(input.value, path + '/') : 0;
    }
};
int write_upload_zip(int source, int destination, const struct stat &staging, const FileCopyCancellation &cancel) {
    // Give libarchive a UTF-8 codeset even in a guest launched with LC_ALL=C.
    // The locale change is confined to this host thread.
    struct ZipLocale {
        locale_t utf8 = ::newlocale(LC_CTYPE_MASK, "C.UTF-8", nullptr);
        locale_t previous = utf8 ? ::uselocale(utf8) : nullptr;
        ~ZipLocale() {
            if (previous) ::uselocale(previous);
            if (utf8) ::freelocale(utf8);
        }
    } locale;
    if (!locale.previous) return errno;
    std::unique_ptr<archive, decltype(&archive_write_free)> writer(archive_write_new(), archive_write_free);
    if (!writer) return ENOMEM;
    auto *zip = writer.get();
    if (archive_write_set_format_zip(zip) != ARCHIVE_OK ||
        archive_write_set_format_option(zip, "zip", "hdrcharset", "UTF-8") != ARCHIVE_OK ||
        archive_write_set_format_option(zip, "zip", "compression-level", "1") != ARCHIVE_OK ||
        archive_write_open_fd(zip, destination) != ARCHIVE_OK)
        return archive_error(zip);
    UploadArchive upload{zip, cancel, staging, {}};
    if (int error = upload.directory(source, "")) {
        archive_write_fail(zip);
        return error;
    }
    return archive_write_close(zip) == ARCHIVE_OK ? 0 : archive_error(zip);
}
// Cross-volume upload snapshots can use the copier even when the volumes
// cannot share extents. Copy only data extents so holes do not consume space.
int copy_upload_file(int source, int destination, off_t size, const FileCopyCancellation &cancel) {
    bool kernel_copy = true;
    std::array<char, 65536> buffer;
    for (off_t next = 0; next < size;) {
        if (cancel.cancelled()) return ECANCELED;
        off_t offset = ::lseek(source, next, SEEK_DATA);
        if (offset < 0) {
            if (errno == ENXIO) break;
            if (next == 0 && (errno == EINVAL || errno == EOPNOTSUPP)) {
                _copyfile_state state;
                return copy_data(source, destination, state, &cancel);
            }
            return errno;
        }
        off_t hole = ::lseek(source, offset, SEEK_HOLE);
        if (hole < 0) return errno;
        if (hole <= offset) return EIO;
        const off_t end = std::min(hole, size);
        while (offset < end) {
            if (cancel.cancelled()) return ECANCELED;
            if (kernel_copy) {
                off_t target = offset;
                ssize_t count = ::copy_file_range(source, &offset, destination, &target,
                                                   std::min<off_t>(end - offset, 1u << 20), 0);
                if (count > 0 || (count < 0 && errno == EINTR)) continue;
                if (!count) return EIO;
                if (errno != EXDEV && errno != EINVAL && errno != EOPNOTSUPP && errno != ENOSYS) return errno;
                kernel_copy = false;
            }
            ssize_t count = ::pread(source, buffer.data(), std::min<off_t>(end - offset, buffer.size()), offset);
            if (count < 0 && errno == EINTR) continue;
            if (count <= 0) return count < 0 ? errno : EIO;
            for (ssize_t done = 0; done < count;) {
                ssize_t written = ::pwrite(destination, buffer.data() + done, count - done, offset + done);
                if (written < 0 && errno == EINTR) continue;
                if (written <= 0) return written < 0 ? errno : EIO;
                done += written;
            }
            offset += count;
        }
        next = hole;
    }
    return ::ftruncate(destination, size) ? errno : 0;
}
int host_file_upload_snapshot(int source, int destination, int stage, const uint64_t *generation, uint64_t expected) {
    if (!generation || uintptr_t(generation) % alignof(uint64_t)) return fail(EINVAL);
    FileCopyCancellation cancel{generation, expected};
    if (cancel.cancelled()) return fail(ECANCELED);
    struct stat input{}, output{}, staging{};
    if (::fstat(source, &input) || ::fstat(destination, &output) || ::fstat(stage, &staging)) return fail();
    if (!S_ISREG(output.st_mode) || !S_ISDIR(staging.st_mode) || same_inode(input, output) ||
        same_inode(input, staging)) return fail(EINVAL);
    try {
        if (S_ISDIR(input.st_mode)) {
            int error = write_upload_zip(source, destination, staging, cancel);
            if (error) return fail(error);
        } else if (S_ISREG(input.st_mode)) {
            if (::ioctl(destination, FICLONE, source)) {
                int error = errno;
                if (error != EOPNOTSUPP && error != ENOTTY && error != EXDEV && error != EINVAL && error != ENOSYS)
                    return fail(error);
                if (int error = copy_upload_file(source, destination, input.st_size, cancel)) return fail(error);
            }
            // Keep the staging file private even if the original is shared.
            timespec dates[] = {input.st_atim, input.st_mtim};
            if (::futimens(destination, dates)) return fail();
        } else return fail(ENOTSUP);
        return cancel.cancelled() ? fail(ECANCELED) : 0;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
int host_copyfile(const char *from, const char *to, _copyfile_state *state, unsigned flags) {
    if (!from || !to) return fail(EINVAL);
    if (flags & ~(COPYFILE_ALL | COPYFILE_EXCL | COPYFILE_NOFOLLOW)) return fail(ENOTSUP);
    try {
        _copyfile_state local;
        auto &job = state ? *state : local;
        job.source_name = from;
        job.destination_name = to;
        NamespacePath source(from, AT_FDCWD, !(flags & COPYFILE_NOFOLLOW_SRC));
        NamespacePath target(to, AT_FDCWD, !(flags & COPYFILE_NOFOLLOW_DST));
        if (source.error() || target.error()) return fail(source.error() ? source.error() : target.error());
        int source_flags = O_RDONLY | O_CLOEXEC | O_NONBLOCK;
        int target_flags = O_WRONLY | O_CLOEXEC | O_NONBLOCK;
        if (flags & COPYFILE_NOFOLLOW_SRC) source_flags |= O_NOFOLLOW;
        if (flags & COPYFILE_NOFOLLOW_DST) target_flags |= O_NOFOLLOW;
        CopyFileFD input{::open(source.get(), source_flags)};
        if (input.value < 0) return fail();
        struct stat source_status{};
        if (::fstat(input.value, &source_status)) return fail();
        if (!S_ISREG(source_status.st_mode)) return fail(ENOTSUP);
        const mode_t mode = source_status.st_mode & 0777;
        bool exclusive = (flags & COPYFILE_EXCL) != 0;
        CopyFileFD output{::open(target.get(), target_flags | O_CREAT | O_EXCL, mode)};
        bool created = output.value >= 0;
        if (!created && errno == EEXIST && !exclusive)
            output.value = ::open(target.get(), target_flags | O_CREAT, mode);
        if (output.value < 0) return fail();
        int previous_from = job.source_fd, previous_to = job.destination_fd;
        job.source_fd = input.value;
        job.destination_fd = output.value;
        int error;
        try { error = copy_regular(input.value, output.value, job, flags); }
        catch (const std::bad_alloc &) { error = ENOMEM; }
        job.source_fd = previous_from;
        job.destination_fd = previous_to;
        if (error && created) {
            struct stat file{}, current{};
            if (!::fstat(output.value, &file) && !::lstat(target.get(), &current) &&
                file.st_dev == current.st_dev && file.st_ino == current.st_ino)
                ::unlink(target.get());
        }
        return error ? fail(error) : 0;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
int host_clonefile(int from_fd, const char *from, int to_fd, const char *to, unsigned flags) {
    if (!to || (flags & ~(CLONE_NOFOLLOW | CLONE_NOOWNERCOPY | CLONE_ACL))) return fail(EINVAL);
    try {
        from_fd = directory_fd(from_fd);
        to_fd = directory_fd(to_fd);
        NamespacePath source(from, from_fd, !(flags & CLONE_NOFOLLOW));
        NamespacePath target(to, to_fd, false);
        if (source.error() || target.error()) return fail(source.error() ? source.error() : target.error());
        CopyFileFD input{from ? ::openat(from_fd, source.get(), O_RDONLY | O_CLOEXEC | O_NONBLOCK |
                          (flags & CLONE_NOFOLLOW ? O_NOFOLLOW : 0)) : -1};
        int fd = from ? input.value : from_fd;
        if (fd < 0) return from ? fail() : fail(EBADF);
        struct stat status{};
        if (::fstat(fd, &status)) return fail();
        if (!S_ISREG(status.st_mode)) return fail(ENOTSUP);
        std::string path(target.get());
        auto slash = path.rfind('/');
        std::string parent = slash == path.npos ? "." : slash ? path.substr(0, slash) : "/";
        const char *leaf = path.c_str() + (slash == path.npos ? 0 : slash + 1);
        if (!*leaf) return fail(ENOENT);
        CopyFileFD directory{::openat(to_fd, parent.c_str(), O_DIRECTORY | O_PATH | O_CLOEXEC)};
        if (directory.value < 0) return fail();
        struct stat existing{};
        if (::fstatat(directory.value, leaf, &existing, AT_SYMLINK_NOFOLLOW) == 0) return fail(EEXIST);
        if (errno != ENOENT) return fail();
        CopyFileFD output{::openat(directory.value, ".", O_TMPFILE | O_WRONLY | O_CLOEXEC, 0600)};
        if (output.value < 0) return fail(errno == EISDIR ? ENOTSUP : errno);
        int error = ::ioctl(output.value, FICLONE, fd) ? errno : 0;
        if (!error) {
            _copyfile_state state;
            if (flags & CLONE_NOOWNERCOPY) {
                struct stat owner{};
                if (::fstat(output.value, &owner)) error = errno;
                else { status.st_uid = owner.st_uid; status.st_gid = owner.st_gid; }
            }
            if (!error) {
                try { error = copy_metadata(fd, output.value, status, state, COPYFILE_STAT | COPYFILE_XATTR |
                                            (flags & CLONE_ACL ? COPYFILE_ACL : 0)); }
                catch (const std::bad_alloc &) { error = ENOMEM; }
            }
        }
        if (!error && ::linkat(output.value, "", directory.value, leaf, AT_EMPTY_PATH)) {
            // A normal process can publish its own unnamed file via procfs
            // without the capability required by some AT_EMPTY_PATH kernels.
            if (errno != ENOENT && errno != EPERM) error = errno;
            else {
                char source_path[64];
                std::snprintf(source_path, sizeof(source_path), "/proc/self/fd/%d", output.value);
                if (::linkat(AT_FDCWD, source_path, directory.value, leaf, AT_SYMLINK_FOLLOW)) error = errno;
            }
        }
        return error ? fail(error == ENOTTY ? ENOTSUP : error) : 0;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
} // namespace
long guest_sysconf(int name) { return host_sysconf(name); }
int guest_stat_at(int fd, const char *path, mine_stat64 *output, int flags) {
    return host_statat(fd, path, output, flags);
}
int guest_fcntl(int fd, int command, uintptr_t argument) {
    return host_fcntl(fd, command, argument);
}
int guest_getattrlist(int fd, const char *path, const attrlist *attrs, void *out, size_t size, uint64_t options) {
    return host_getattrlist(fd, path, attrs, out, size, options);
}
int guest_getattrlistbulk(int fd, const attrlist *attrs, void *out, size_t size, uint64_t options) {
    return host_getattrlistbulk(fd, attrs, out, size, options);
}
ssize_t guest_fsgetpath(char *out, size_t size, const void *id, uint64_t inode) {
    return host_fsgetpath(out, size, id, inode);
}
long guest_fpathconf(int fd, int name) { return host_fpathconf(fd, name); }
void *guest_open_directory(const char *path, int fd, int &descriptor) {
    auto *directory = host_opendir(path, fd);
    if (directory) descriptor = directory->guest.fd;
    return directory;
}
const mine_dirent64 *guest_read_directory(void *handle) {
    return host_readdir(static_cast<Directory *>(handle));
}
int guest_close_directory(void *handle) {
    return host_closedir(static_cast<Directory *>(handle));
}
long guest_directory_position(void *handle, int operation, long offset) {
    return host_directory_position(static_cast<Directory *>(handle), operation, offset);
}
ssize_t guest_readlink(const char *path, char *out, size_t capacity) {
    return host_readlink(path, out, capacity);
}
int guest_access(const char *path, int mode) { return host_access(path, mode); }
int guest_unlinkat(int fd, const char *path, int flags) { return host_unlinkat(fd, path, flags); }
int guest_chdir(const char *path) { return host_chdir(path); }
int guest_pthread_chdir_np(const char *path) { return host_pthread_chdir_np(path); }
int guest_pthread_fchdir_np(int fd) { return host_pthread_fchdir_np(fd); }
int guest_chown(const char *path, uint32_t uid, uint32_t gid) { return host_chown(path, uid, gid); }
int guest_mkdirat(int fd, const char *path, unsigned mode) { return host_mkdirat(fd, path, mode); }
int guest_renameatx(int fromFd, const char *from, int toFd, const char *to, unsigned flags) {
    return host_renameatx(fromFd, from, toFd, to, flags);
}
int guest_chmodat(int fd, const char *path, unsigned mode, int flags) {
    return host_fchmodat(fd, path, mode, flags);
}
int guest_link(const char *target, const char *path) { return host_link(target, path); }
int guest_symlink(const char *target, const char *path) { return host_symlink(target, path); }
int guest_statvfs(const char *path, int fd, mine_statvfs *out) { return host_statvfs(path, fd, out); }
int guest_statfs(const char *path, mine_statfs *out) { return host_statfs(path, out); }
int guest_fstatfs(int fd, mine_statfs *out) { return host_fstatfs(fd, out); }
int guest_flock(int fd, int operation) { return host_file_flock(fd, operation); }
int guest_utimensat(int fd, const char *path, const mine_file_time *times, int flags) {
    return host_utimensat(fd, path, times, flags);
}
char *guest_getcwd(char *out, size_t capacity) { return host_getcwd(out, capacity); }
char *guest_realpath(const char *path, char *out) { return host_realpath(path, out); }
char *guest_mkdtemp(char *path) { return host_mkdtemp(path); }
int guest_mkstemp(char *path) { return host_mkstemp(path); }
int guest_fcopyfile(int from, int to, unsigned flags) { return host_fcopyfile(from, to, nullptr, flags); }
int guest_file_upload_snapshot(int source, int destination, int staging, const uint64_t *cancel, uint64_t generation) {
    return host_file_upload_snapshot(source, destination, staging, cancel, generation);
}
int guest_clonefile(int fromfd, const char *from, int tofd, const char *to, unsigned flags) {
    return host_clonefile(fromfd, from, tofd, to, flags);
}
long guest_xattr(int operation, const char *path, int fd, const char *name, void *data,
                 size_t length, uint32_t position, int options) {
    return host_xattr(operation, path, fd, name, data, length, position, options);
}
int guest_file_is_alias(const char *path) { return host_file_is_alias(path); }
int guest_file_set_birth_time(const char *path,const mine_file_time *value,unsigned nofollow) {
    return host_file_set_birth_time(path,value,nofollow);
}
int guest_file_set_immutable(const char *path,unsigned enabled,unsigned nofollow) {
    return host_file_set_immutable(path,enabled,nofollow);
}
int guest_file_reference_create(const char *path,mine_file_reference *out) {
    return host_file_reference_create(path,out);
}
long guest_file_reference_path(const mine_file_reference *reference,char *out,uint64_t capacity) {
    return host_file_reference_path(reference,out,capacity);
}
long guest_read_attribute(const char *path, const char *name, void *out, size_t length, unsigned nofollow) {
    return host_file_read_attribute(path, name, out, length, nofollow);
}
int guest_write_attribute(const char *path, const char *name, const void *data, size_t length, unsigned nofollow) {
    return host_file_write_attribute(path, name, data, length, nofollow);
}
int guest_remove_attribute(const char *path, const char *name, unsigned nofollow) {
    return host_file_remove_attribute(path, name, nofollow);
}
uintptr_t filesystem_symbol(const std::string &name) {
#define FILESYSTEM(symbol)                                                                         \
    if (name == "_mine_host_" #symbol)                                                             \
    return reinterpret_cast<uintptr_t>(&host_##symbol)
    FILESYSTEM(openat);
    FILESYSTEM(fcntl);
    FILESYSTEM(getattrlist);
    FILESYSTEM(getattrlistbulk);
    FILESYSTEM(fsgetpath);
    FILESYSTEM(fpathconf);
    FILESYSTEM(file_flock);
    FILESYSTEM(statat);
    FILESYSTEM(poll);
    FILESYSTEM(fstatfs);
    FILESYSTEM(statvfs);
    FILESYSTEM(opendir);
    FILESYSTEM(readdir);
    FILESYSTEM(closedir);
    FILESYSTEM(directory_position);
    FILESYSTEM(isatty);
    FILESYSTEM(ttyname_r);
    FILESYSTEM(pty_open);
    FILESYSTEM(pty_name);
    FILESYSTEM(pty_control);
    FILESYSTEM(winsize_set);
    FILESYSTEM(lseek);
    FILESYSTEM(pread);
    FILESYSTEM(pwrite);
    FILESYSTEM(pipe);
    FILESYSTEM(access);
    FILESYSTEM(unlinkat);
    FILESYSTEM(chdir);
    FILESYSTEM(fchdir);
    FILESYSTEM(pthread_chdir_np);
    FILESYSTEM(pthread_fchdir_np);
    FILESYSTEM(shm_open);
    FILESYSTEM(shm_unlink);
    FILESYSTEM(chown);
    FILESYSTEM(fchown);
    FILESYSTEM(lchown);
    FILESYSTEM(getcwd);
    FILESYSTEM(realpath);
    FILESYSTEM(readlink);
    FILESYSTEM(symlink);
    FILESYSTEM(link);
    FILESYSTEM(rename);
    FILESYSTEM(renamex);
    FILESYSTEM(renameatx);
    FILESYSTEM(truncate);
    FILESYSTEM(mkdirat);
    FILESYSTEM(fchmodat);
    FILESYSTEM(fchownat);
    FILESYSTEM(file_is_alias);
    FILESYSTEM(file_set_birth_time);
    FILESYSTEM(file_set_immutable);
    FILESYSTEM(file_reference_create);
    FILESYSTEM(file_reference_path);
    FILESYSTEM(file_security_read);
    FILESYSTEM(file_security_write);
    FILESYSTEM(file_read_attribute);
    FILESYSTEM(file_write_attribute);
    FILESYSTEM(file_remove_attribute);
    FILESYSTEM(xattr);
    FILESYSTEM(umask);
    FILESYSTEM(utimensat);
    FILESYSTEM(pathconf);
    FILESYSTEM(mkdtemp);
    FILESYSTEM(mkstemp);
    FILESYSTEM(dup);
    FILESYSTEM(fsync);
    FILESYSTEM(copyfile_state_alloc);
    FILESYSTEM(copyfile_state_free);
    FILESYSTEM(copyfile_state_get);
    FILESYSTEM(copyfile_state_set);
    FILESYSTEM(fcopyfile);
    FILESYSTEM(copyfile);
    FILESYSTEM(clonefile);
    FILESYSTEM(file_upload_snapshot);
    FILESYSTEM(sysconf);
    FILESYSTEM(statfs);
    FILESYSTEM(unmount);
    FILESYSTEM(setattrlist);
    FILESYSTEM(getmntinfo);
#undef FILESYSTEM
    return 0;
}
} // namespace mine
