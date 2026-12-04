// SPDX-License-Identifier: MIT
// Included by filesystem.cpp to share its Darwin device IDs and path mapping.

constexpr unsigned bulkRequired = ATTR_CMN_NAME | ATTR_CMN_RETURNED_ATTRS;
constexpr uint64_t attributeOptions = FSOPT_NOFOLLOW | FSOPT_NOINMEMUPDATE | FSOPT_REPORT_FULLSIZE |
    FSOPT_PACK_INVAL_ATTRS | FSOPT_ATTR_CMN_EXTENDED | FSOPT_RETURN_REALDEV;
constexpr unsigned dirMask = 0x3f, fileMask = 0x37ff, extMask = 0x1ffc;
constexpr unsigned supportedVolume = ATTR_VOL_FSTYPE | ATTR_VOL_SIZE | ATTR_VOL_SPACEFREE |
    ATTR_VOL_SPACEAVAIL | ATTR_VOL_MINALLOCATION | ATTR_VOL_IOBLOCKSIZE | ATTR_VOL_OBJCOUNT |
    ATTR_VOL_MOUNTPOINT | ATTR_VOL_MOUNTFLAGS | ATTR_VOL_MOUNTEDDEVICE | ATTR_VOL_CAPABILITIES |
    ATTR_VOL_FSTYPENAME | ATTR_VOL_FSSUBTYPE | ATTR_VOL_OWNER | ATTR_VOL_SPACEUSED | ATTR_VOL_INFO;

bool validAttributes(const attrlist &attrs, uint64_t options, bool bulk) {
    return attrs.bitmapcount == ATTR_BIT_MAP_COUNT && !(options & ~attributeOptions) &&
        !(attrs.dirattr & ~dirMask) && !(attrs.fileattr & ~fileMask) &&
        !(attrs.volattr & ~supportedVolume) &&
        (!attrs.volattr || ((attrs.volattr & ATTR_VOL_INFO) &&
                            !attrs.dirattr && !attrs.fileattr && !attrs.forkattr)) &&
        !(attrs.forkattr & ~(options & FSOPT_ATTR_CMN_EXTENDED ? extMask : 3u)) &&
        (!(options & FSOPT_PACK_INVAL_ATTRS) || (attrs.commonattr & ATTR_CMN_RETURNED_ATTRS)) &&
        (!bulk || (!attrs.volattr && (attrs.commonattr & bulkRequired) == bulkRequired));
}

struct AttributeDescriptor {
    int fd;
    ~AttributeDescriptor() { if (fd >= 0) ::close(fd); }
};

struct AttributeTarget {
    const struct statx &status;
    int fd;
    const std::string &path;
    std::string_view name;
    uint64_t parent = 0;
    int error = 0;
    const mine_fsid *fsid = nullptr;
    const char *accessName = nullptr;
};

// Each field begins on a 32-bit boundary. String offsets are relative to
// their own fixed-field location, followed by the padded variable data.
class AttributeRecord {
    std::array<unsigned char, 8192> bytes_;
    struct Reference { std::string_view value; size_t offset; };
    std::array<Reference, 5> strings_{};
    size_t size_ = sizeof(uint32_t), references_ = 0;
    bool packInvalid_;

public:
    attribute_set_t returned{};

    explicit AttributeRecord(bool packInvalid) : packInvalid_(packInvalid) {}
    template<typename T> void value(T item) {
        std::memcpy(bytes_.data() + size_, &item, sizeof(item));
        size_ += sizeof(item);
        pad(4);
    }
    void string(std::string_view item) {
        if (!item.empty()) strings_[references_++] = {item, size_};
        value(attrreference_t{});
    }
    template<typename T> void attribute(attrgroup_t requested, attrgroup_t bit, attrgroup_t &group,
                                        bool valid, const T &item) {
        if (!(requested & bit)) return;
        if (valid) group |= bit;
        if (valid || packInvalid_) value(valid ? item : T{});
    }
    void text(attrgroup_t requested, attrgroup_t bit, attrgroup_t &group, std::string_view item) {
        if (!(requested & bit)) return;
        if (!item.empty()) group |= bit;
        if (!item.empty() || packInvalid_) string(item);
    }
    size_t complete(bool bitmap, bool bulk) {
        if (bitmap) {
            returned.commonattr |= ATTR_CMN_RETURNED_ATTRS;
            std::memcpy(bytes_.data() + sizeof(uint32_t), &returned, sizeof(returned));
        }
        for (size_t i = 0; i < references_; ++i) {
            const auto [value, offset] = strings_[i];
            if (value.size() >= bytes_.size() - size_) return 0;
            const attrreference_t ref{int32_t(size_ - offset), uint32_t(value.size() + 1)};
            std::memcpy(bytes_.data() + offset, &ref, sizeof(ref));
            std::memcpy(bytes_.data() + size_, value.data(), value.size());
            size_ += value.size();
            bytes_[size_++] = 0;
            pad(4);
        }
        if (bulk) pad(8);
        return size_;
    }
    void copy(void *destination, size_t count, uint32_t reported) {
        std::memcpy(bytes_.data(), &reported, sizeof(reported));
        std::memcpy(destination, bytes_.data(), count);
    }

private:
    void pad(size_t alignment) {
        const auto n = -size_ & (alignment - 1);
        std::memset(bytes_.data() + size_, 0, n);
        size_ += n;
    }
};

uint32_t attributeNodeType(uint16_t mode) {
    switch (mode & S_IFMT) {
    case S_IFREG: return 1;
    case S_IFDIR: return 2;
    case S_IFBLK: return 3;
    case S_IFCHR: return 4;
    case S_IFLNK: return 5;
    case S_IFSOCK: return 6;
    case S_IFIFO: return 7;
    default: return 0;
    }
}

void packObjectAttributes(AttributeRecord &record, const attrlist &request, const AttributeTarget &target,
                          std::string_view logical, uint64_t options, bool bulk) {
    const auto &status = target.status;
    const bool found = !target.error;
    const bool directory = found && S_ISDIR(status.stx_mode);
    const bool file = found && !directory;
    const auto common = request.commonattr;
    auto cmn = [&](unsigned bit, bool valid, auto item) {
        record.attribute(common, bit, record.returned.commonattr, valid, item);
    };
    auto dir = [&](unsigned bit, bool valid, auto item) {
        record.attribute(request.dirattr, bit, record.returned.dirattr, valid, item);
    };
    auto data = [&](unsigned bit, bool valid, auto item) {
        record.attribute(request.fileattr, bit, record.returned.fileattr, valid, item);
    };
    auto fork = [&](unsigned bit, bool valid, auto item) {
        record.attribute(request.forkattr, bit, record.returned.forkattr, valid, item);
    };
    auto time = [](const statx_timestamp &value) { return mine_file_time{value.tv_sec, value.tv_nsec}; };
    if (common & ATTR_CMN_RETURNED_ATTRS) record.value(attribute_set_t{});
    if (bulk && target.error) cmn(ATTR_CMN_ERROR, true, darwin_errno(target.error));
    else cmn(ATTR_CMN_ERROR, !(common & ATTR_CMN_RETURNED_ATTRS), uint32_t{0});
    record.text(common, ATTR_CMN_NAME, record.returned.commonattr, target.name);

    const auto fsid = target.fsid ? *target.fsid : mine_fsid{};
    const bool hasFsid = found && target.fsid;
    int32_t device = 0;
    const bool hasDevice = found && ((common & ATTR_CMN_DEVID) ||
        (options & FSOPT_ATTR_CMN_EXTENDED && (request.forkattr & ATTR_CMNEXT_REALDEVID))) &&
        device_name(status.stx_dev_major, status.stx_dev_minor, device);
    cmn(ATTR_CMN_DEVID, hasDevice, device);
    cmn(ATTR_CMN_FSID, hasFsid, fsid);
    cmn(ATTR_CMN_OBJTYPE, found, attributeNodeType(status.stx_mode));
    cmn(ATTR_CMN_OBJTAG, found, uint32_t{0}); // VT_NON for a non-Darwin filesystem tag.
    const auto oldId = [](uint64_t value) { return std::array<uint32_t, 2>{uint32_t(value), 0}; };
    cmn(ATTR_CMN_OBJID, found && status.stx_ino <= UINT32_MAX, oldId(status.stx_ino));
    cmn(ATTR_CMN_OBJPERMANENTID, found && status.stx_ino <= UINT32_MAX, oldId(status.stx_ino));
    cmn(ATTR_CMN_PAROBJID, target.parent && target.parent <= UINT32_MAX, oldId(target.parent));
    cmn(ATTR_CMN_SCRIPT, false, uint32_t{0});
    cmn(ATTR_CMN_CRTIME, found && (status.stx_mask & STATX_BTIME), time(status.stx_btime));
    cmn(ATTR_CMN_MODTIME, found, time(status.stx_mtime));
    cmn(ATTR_CMN_CHGTIME, found, time(status.stx_ctime));
    cmn(ATTR_CMN_ACCTIME, found, time(status.stx_atime));
    cmn(ATTR_CMN_BKUPTIME, false, mine_file_time{});
    std::array<unsigned char, 32> finder{};
    const bool hasFinder = found && (common & ATTR_CMN_FNDRINFO) && !target.path.empty() &&
        ::lgetxattr(target.path.c_str(), "user.com.apple.FinderInfo", finder.data(), finder.size()) == ssize_t(finder.size());
    cmn(ATTR_CMN_FNDRINFO, hasFinder, finder);
    cmn(ATTR_CMN_OWNERID, found, status.stx_uid);
    cmn(ATTR_CMN_GRPID, found, status.stx_gid);
    cmn(ATTR_CMN_ACCESSMASK, found, uint32_t(status.stx_mode));
    uint32_t flags = (status.stx_attributes & STATX_ATTR_NODUMP ? 1u : 0) |
                     (status.stx_attributes & STATX_ATTR_IMMUTABLE ? 2u : 0) |
                     (status.stx_attributes & STATX_ATTR_APPEND ? 4u : 0);
    cmn(ATTR_CMN_FLAGS, found, flags);
    cmn(ATTR_CMN_GEN_COUNT, false, uint32_t{0});
    cmn(ATTR_CMN_DOCUMENT_ID, false, uint32_t{0});
    uint32_t permissions = 0;
    if (found && (common & ATTR_CMN_USERACCESS)) {
        const int accessFlags = AT_EACCESS | (target.accessName ? AT_SYMLINK_NOFOLLOW : AT_EMPTY_PATH);
        for (int bit : {R_OK, W_OK, X_OK})
            if (!::syscall(SYS_faccessat2, target.fd, target.accessName ? target.accessName : "", bit, accessFlags))
                permissions |= bit;
    }
    cmn(ATTR_CMN_USERACCESS, found, permissions);
    if (common & ATTR_CMN_EXTENDED_SECURITY && options & FSOPT_PACK_INVAL_ATTRS) record.string({});
    cmn(ATTR_CMN_UUID, false, std::array<uint8_t, 16>{});
    cmn(ATTR_CMN_GRPUUID, false, std::array<uint8_t, 16>{});
    cmn(ATTR_CMN_FILEID, found, status.stx_ino);
    cmn(ATTR_CMN_PARENTID, target.parent != 0, target.parent);
    record.text(common, ATTR_CMN_FULLPATH, record.returned.commonattr, logical);
    cmn(ATTR_CMN_ADDEDTIME, false, mine_file_time{});
    cmn(ATTR_CMN_DATA_PROTECT_FLAGS, false, uint32_t{0});

    dir(ATTR_DIR_LINKCOUNT, directory, status.stx_nlink);
    dir(ATTR_DIR_ENTRYCOUNT, false, uint32_t{0});
    dir(ATTR_DIR_MOUNTSTATUS, false, uint32_t{0});
    dir(ATTR_DIR_ALLOCSIZE, directory, status.stx_blocks * uint64_t{512});
    dir(ATTR_DIR_IOBLOCKSIZE, directory, status.stx_blksize);
    dir(ATTR_DIR_DATALENGTH, directory, status.stx_size);

    int64_t rsrc = 0;
    if (file && (request.fileattr & (ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE | ATTR_FILE_FORKCOUNT |
                                   ATTR_FILE_RSRCLENGTH | ATTR_FILE_RSRCALLOCSIZE)) && !target.path.empty()) {
        auto bytes = ::lgetxattr(target.path.c_str(), "user.com.apple.ResourceFork", nullptr, 0);
        if (bytes > 0) rsrc = bytes;
    }
    const uint64_t allocated = status.stx_blocks * uint64_t{512};
    const bool totals = file && !rsrc;
    uint32_t rdevice = 0;
    if (file && (request.fileattr & ATTR_FILE_DEVTYPE)) {
        int32_t native = 0;
        if (device_name(status.stx_rdev_major, status.stx_rdev_minor, native)) rdevice = uint32_t(native);
    }
    data(ATTR_FILE_LINKCOUNT, file, status.stx_nlink);
    data(ATTR_FILE_TOTALSIZE, file, status.stx_size + rsrc);
    data(ATTR_FILE_ALLOCSIZE, totals, allocated);
    data(ATTR_FILE_IOBLOCKSIZE, file, status.stx_blksize);
    data(0x10, false, uint32_t{0});
    data(ATTR_FILE_DEVTYPE, file, rdevice);
    data(0x40, file, uint32_t{0});
    data(ATTR_FILE_FORKCOUNT, file, uint32_t(rsrc ? 2 : 1));
    if (request.fileattr & ATTR_FILE_FORKLIST && options & FSOPT_PACK_INVAL_ATTRS) record.string({});
    data(ATTR_FILE_DATALENGTH, file, status.stx_size);
    data(ATTR_FILE_DATAALLOCSIZE, file, allocated);
    data(ATTR_FILE_RSRCLENGTH, file, rsrc);
    data(ATTR_FILE_RSRCALLOCSIZE, totals, uint64_t{0});
    if (!(options & FSOPT_ATTR_CMN_EXTENDED)) {
        fork(ATTR_FORK_TOTALSIZE, file, status.stx_size);
        fork(ATTR_FORK_ALLOCSIZE, file, allocated);
        return;
    }
    if (request.forkattr & ATTR_CMNEXT_RELPATH && options & FSOPT_PACK_INVAL_ATTRS) record.string({});
    fork(ATTR_CMNEXT_PRIVATESIZE, false, uint64_t{0});
    fork(ATTR_CMNEXT_LINKID, false, uint64_t{0});
    record.text(request.forkattr, ATTR_CMNEXT_NOFIRMLINKPATH, record.returned.forkattr, logical);
    fork(ATTR_CMNEXT_REALDEVID, hasDevice, device);
    fork(ATTR_CMNEXT_REALFSID, hasFsid, fsid);
    fork(ATTR_CMNEXT_CLONEID, false, uint64_t{0});
    fork(ATTR_CMNEXT_EXT_FLAGS, false, uint64_t{0});
    fork(ATTR_CMNEXT_RECURSIVE_GENCOUNT, false, uint64_t{0});
    fork(ATTR_CMNEXT_ATTRIBUTION_TAG, false, uint64_t{0});
    fork(ATTR_CMNEXT_CLONE_REFCNT, false, uint32_t{0});
}

void packVolumeAttributes(AttributeRecord &record, const attrlist &request, const mine_statfs &volume) {
    const auto requested = request.volattr;
    auto field = [&](unsigned bit, bool valid, auto data) {
        record.attribute(requested, bit, record.returned.volattr, valid, data);
    };
    auto text = [&](unsigned bit, std::string_view name) {
        record.text(requested, bit, record.returned.volattr, name);
    };
    const uint64_t block = volume.f_bsize;
    field(ATTR_VOL_FSTYPE, true, volume.f_type);
    field(ATTR_VOL_SIZE, true, block * volume.f_blocks);
    field(ATTR_VOL_SPACEFREE, true, block * volume.f_bfree);
    field(ATTR_VOL_SPACEAVAIL, true, block * volume.f_bavail);
    field(ATTR_VOL_SPACEUSED, true, block * (volume.f_blocks - std::min(volume.f_blocks, volume.f_bfree)));
    field(ATTR_VOL_MINALLOCATION, true, block);
    field(ATTR_VOL_IOBLOCKSIZE, true, volume.f_iosize);
    const auto usedObjects = volume.f_files - std::min(volume.f_files, volume.f_ffree);
    field(ATTR_VOL_OBJCOUNT, true, uint32_t(std::min(usedObjects, uint64_t{UINT32_MAX})));
    const auto mountpoint = namespace_paths::root().logical(volume.f_mntonname);
    text(ATTR_VOL_MOUNTPOINT, mountpoint);
    field(ATTR_VOL_MOUNTFLAGS, true, volume.f_flags);
    text(ATTR_VOL_MOUNTEDDEVICE, volume.f_mntfromname);
    // Linux supplies filesystem-specific capabilities through other APIs.
    // Unknown bits stay invalid instead of promising paths for unseen inodes.
    struct VolumeCapabilities { uint32_t capabilities[4], valid[4]; };
    field(ATTR_VOL_CAPABILITIES, true, VolumeCapabilities{});
    text(ATTR_VOL_FSTYPENAME, volume.f_fstypename);
    field(ATTR_VOL_FSSUBTYPE, true, volume.f_fssubtype);
    field(ATTR_VOL_OWNER, true, volume.f_owner);
    record.returned.volattr |= requested & ATTR_VOL_INFO;
}

std::string attributePath(int fd, const struct statx &identity) {
    char name[64], path[PATH_MAX + 1];
    std::snprintf(name, sizeof(name), "/proc/self/fd/%d", fd);
    const auto size = filesystem_readlink(name, path, PATH_MAX);
    if (size <= 0 || size == PATH_MAX || path[0] != '/') return {};
    path[size] = 0;
    struct statx named{};
    if (filesystem_statx(AT_FDCWD, path, AT_SYMLINK_NOFOLLOW, STATX_INO, &named) ||
        named.stx_ino != identity.stx_ino || named.stx_dev_major != identity.stx_dev_major ||
        named.stx_dev_minor != identity.stx_dev_minor) return {};
    return {path, size_t(size)};
}

std::string_view attributeName(const std::string &path) {
    if (path.empty() || path == "/") return path;
    return std::string_view(path).substr(path.rfind('/') + 1);
}

bool attributeNeedsPath(const attrlist &attrs, uint64_t options) {
    constexpr unsigned common = ATTR_CMN_FULLPATH | ATTR_CMN_FNDRINFO | ATTR_CMN_FSID | ATTR_CMN_FILEID;
    constexpr unsigned files = ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE | ATTR_FILE_FORKCOUNT |
        ATTR_FILE_RSRCLENGTH | ATTR_FILE_RSRCALLOCSIZE;
    return (attrs.commonattr & common) || (attrs.fileattr & files) ||
        ((options & FSOPT_ATTR_CMN_EXTENDED) && (attrs.forkattr & ATTR_CMNEXT_NOFIRMLINKPATH));
}

struct AttributeFileId {
    uint64_t fs, inode;
    bool operator==(const AttributeFileId &) const = default;
};
struct AttributeFileIdHash {
    size_t operator()(const AttributeFileId &key) const { return key.fs ^ (key.inode * 0x9e3779b97f4a7c15ull); }
};
std::mutex attributePathsMutex;
std::unordered_map<AttributeFileId, std::string, AttributeFileIdHash> attributePaths;

uint64_t attributeFsKey(const void *fsid) {
    uint64_t key;
    std::memcpy(&key, fsid, sizeof(key));
    return key;
}
bool attributeFsid(int fd, mine_fsid &id) {
    struct statfs info{};
    static_assert(sizeof(id) == sizeof(info.f_fsid));
    if (::fstatfs(fd, &info)) return false;
    std::memcpy(&id, &info.f_fsid, sizeof(id));
    return true;
}
bool needsAttributeFsid(const attrlist &attrs, uint64_t options) {
    return (attrs.commonattr & (ATTR_CMN_FSID | ATTR_CMN_FILEID)) ||
        ((options & FSOPT_ATTR_CMN_EXTENDED) && (attrs.forkattr & ATTR_CMNEXT_REALFSID));
}
void rememberAttributePath(const mine_fsid *fsid, uint64_t inode, const std::string &path) {
    if (!fsid || path.empty()) return;
    try {
        std::lock_guard lock(attributePathsMutex);
        const AttributeFileId key{attributeFsKey(fsid), inode};
        if (attributePaths.size() >= 8192 && !attributePaths.contains(key))
            attributePaths.erase(attributePaths.begin());
        attributePaths.insert_or_assign(key, path);
    } catch (const std::bad_alloc &) {
        // Caching a path is independent of returning its attributes.
    }
}

int host_getattrlist(int dir, const char *path, const attrlist *attrs, void *out, size_t size, uint64_t options) {
    if (!attrs || (!out && size) || (!path && dir < 0)) return fail(!attrs || (!out && size) ? EFAULT : EBADF);
    const attrlist request = *attrs;
    if (!validAttributes(request, options, false)) return fail(EINVAL);
    try {
        const bool follow = !(options & FSOPT_NOFOLLOW);
        NamespacePath mapped(path, directory_fd(dir), follow);
        if (mapped.error()) return fail(mapped.error());
        AttributeDescriptor descriptor{path ? ::openat(directory_fd(dir), mapped.get(),
            O_PATH | O_CLOEXEC | (follow ? 0 : O_NOFOLLOW)) : -1};
        const int fd = path ? descriptor.fd : dir;
        if (fd < 0) return fail();
        struct statx status{};
        const unsigned statMask=STATX_BASIC_STATS | ((request.commonattr & ATTR_CMN_CRTIME)?STATX_BTIME:0u);
        if (filesystem_statx(fd, "", AT_EMPTY_PATH, statMask, &status)) return fail();
        const auto native = attributePath(fd, status);
        uint64_t parent = 0;
        if (!native.empty() && request.commonattr & (ATTR_CMN_PAROBJID | ATTR_CMN_PARENTID)) {
            struct statx value{};
            auto parentPath = native.substr(0, native.rfind('/') + 1);
            if (!filesystem_statx(AT_FDCWD, parentPath.c_str(), 0, STATX_INO, &value)) parent = value.stx_ino;
        }
        AttributeRecord record(options & FSOPT_PACK_INVAL_ATTRS);
        const auto logical = native.empty() ? std::string{} : namespace_paths::root().logical(native);
        mine_fsid id{};
        const auto *fsid = needsAttributeFsid(request, options) && attributeFsid(fd, id) ? &id : nullptr;
        packObjectAttributes(record, request, {status, fd, native, attributeName(native), parent, 0, fsid},
                             logical, options, false);
        if (request.volattr) {
            mine_statfs volume{};
            if (host_fstatfs(fd, &volume)) return -1;
            packVolumeAttributes(record, request, volume);
        }
        const bool bitmap = request.commonattr & ATTR_CMN_RETURNED_ATTRS;
        const auto count = record.complete(bitmap, false);
        if (!count) return fail(EOVERFLOW);
        if (!bitmap && (request.commonattr != record.returned.commonattr || request.volattr != record.returned.volattr ||
                       request.dirattr != record.returned.dirattr ||
                       request.fileattr != record.returned.fileattr || request.forkattr != record.returned.forkattr))
            return fail(ENOTSUP);
        if (request.commonattr & (ATTR_CMN_FSID | ATTR_CMN_FILEID)) rememberAttributePath(fsid, status.stx_ino, native);
        const size_t copied = std::min(size, count);
        if (copied) record.copy(out, copied, options & FSOPT_REPORT_FULLSIZE ? count : copied);
        return 0;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}

int host_getattrlistbulk(int fd, const attrlist *attrs, void *out, size_t size, uint64_t options) {
    if (!attrs || (!out && size)) return fail(EFAULT);
    const attrlist request = *attrs;
    if (!validAttributes(request, options, true)) return fail(EINVAL);
    struct statx directory{};
    if (filesystem_statx(fd, "", AT_EMPTY_PATH, STATX_BASIC_STATS | STATX_MNT_ID, &directory)) return fail();
    if (!S_ISDIR(directory.stx_mode)) return fail(ENOTDIR);
    int count = 0;
    off_t cursor = -1;
    // Duplicated fds share the host directory cursor. Serialize the batches
    // while a read may need to seek back to an unconsumed entry.
    static std::array<std::mutex, 32> bulkLocks;
    std::lock_guard lock(bulkLocks[(directory.stx_ino ^ directory.stx_dev_minor) % bulkLocks.size()]);
    try {
        constexpr size_t nameOffset = 19;
        std::array<unsigned char, 32768> entries;
        auto *output = static_cast<unsigned char *>(out);
        const auto directoryPath = attributeNeedsPath(request, options) ? attributePath(fd, directory) : std::string{};
        const bool wantsFsid = needsAttributeFsid(request, options);
        mine_fsid parentFsid{};
        const bool parentHasFsid = wantsFsid && attributeFsid(fd, parentFsid);
        // getdents64 advances the fd for the whole batch. Linux cookies let
        // the next caller retry at the first entry that did not fit.
        for (;;) {
            cursor = ::lseek(fd, 0, SEEK_CUR);
            if (cursor < 0) return count ? count : fail();
            const long bytes = filesystem_syscall(SYS_getdents64, fd, reinterpret_cast<long>(entries.data()), entries.size(), 0, 0, 0);
            if (bytes <= 0) return bytes < 0 && !count ? fail() : count;
            for (size_t offset = 0; offset < size_t(bytes);) {
                const auto *entry = entries.data() + offset;
                int64_t next;
                uint16_t length;
                std::memcpy(&next, entry + 8, sizeof(next));
                std::memcpy(&length, entry + 16, sizeof(length));
                const auto *name = reinterpret_cast<const char *>(entry + nameOffset);
                offset += length;
                if (!std::strcmp(name, ".") || !std::strcmp(name, "..")) { cursor = next; continue; }
                struct statx status{};
                const int error = filesystem_statx(fd, name, AT_SYMLINK_NOFOLLOW,
                    STATX_BASIC_STATS | STATX_MNT_ID |
                    ((request.commonattr & ATTR_CMN_CRTIME)?STATX_BTIME:0u), &status) ? errno : 0;
                const auto native = !error && !directoryPath.empty()
                    ? namespace_paths::append(directoryPath, name) : std::string{};
                mine_fsid childFsid{};
                const mine_fsid *fsid = nullptr;
                if (!error && wantsFsid) {
                    if (parentHasFsid && status.stx_dev_major == directory.stx_dev_major &&
                        status.stx_dev_minor == directory.stx_dev_minor && status.stx_mnt_id == directory.stx_mnt_id) {
                        fsid = &parentFsid;
                    } else {
                        AttributeDescriptor child{::openat(fd, name, O_PATH | O_NOFOLLOW | O_CLOEXEC)};
                        struct statx opened{};
                        if (child.fd >= 0 && !filesystem_statx(child.fd, "", AT_EMPTY_PATH, STATX_INO, &opened) &&
                            opened.stx_ino == status.stx_ino && opened.stx_dev_major == status.stx_dev_major &&
                            opened.stx_dev_minor == status.stx_dev_minor && attributeFsid(child.fd, childFsid))
                            fsid = &childFsid;
                    }
                }
                const auto logical = request.commonattr & ATTR_CMN_FULLPATH ||
                    (options & FSOPT_ATTR_CMN_EXTENDED && (request.forkattr & ATTR_CMNEXT_NOFIRMLINKPATH))
                    ? namespace_paths::root().logical(native) : std::string{};
                AttributeRecord record(options & FSOPT_PACK_INVAL_ATTRS);
                packObjectAttributes(record, request, {status, fd, native, name, directory.stx_ino, error, fsid, name},
                                     logical, options, true);
                const auto used = record.complete(true, true);
                if (!used || used > size) {
                    if (::lseek(fd, cursor, SEEK_SET) < 0 && !count) return fail();
                    return count ? count : fail(ERANGE);
                }
                if (!error && request.commonattr & (ATTR_CMN_FSID | ATTR_CMN_FILEID))
                    rememberAttributePath(fsid, status.stx_ino, native);
                record.copy(output, used, used);
                output += used;
                size -= used;
                cursor = next;
                if (++count == INT_MAX) {
                    ::lseek(fd, cursor, SEEK_SET);
                    return count;
                }
            }
        }
    } catch (const std::bad_alloc &) {
        if (cursor >= 0) ::lseek(fd, cursor, SEEK_SET);
        return count ? count : fail(ENOMEM);
    }
}

int commonAttributeSize(unsigned bit) {
    switch (bit) {
    case 0: return 8;   // ATTR_CMN_NAME: attrreference
    case 1: return 4;   // ATTR_CMN_DEVID
    case 2: return 8;   // ATTR_CMN_FSID
    case 3: return 4;   // ATTR_CMN_OBJTYPE
    case 4: return 4;   // ATTR_CMN_OBJTAG
    case 5: case 6: case 7: return 8; // OBJID, OBJPERMANENTID, PAROBJID
    case 8: return 4;   // ATTR_CMN_SCRIPT
    case 9: case 10: case 11: case 12: case 13: return 16; // timespec fields
    case 14: return 32; // ATTR_CMN_FNDRINFO
    case 15: case 16: case 17: case 18: return 4; // OWNERID, GRPID, ACCESSMASK, FLAGS
    case 19: case 20: case 21: return 4; // GEN_COUNT, DOCUMENT_ID, USERACCESS
    case 22: return 8;  // ATTR_CMN_EXTENDED_SECURITY
    case 23: case 24: return 16; // UUID, GRPUUID
    case 25: case 26: return 8; // FILEID, PARENTID
    case 27: return 8;  // ATTR_CMN_FULLPATH
    case 28: return 16; // ATTR_CMN_ADDEDTIME
    case 29: case 30: return 4; // ERROR, DATA_PROTECT_FLAGS
    case 31: return 20; // ATTR_CMN_RETURNED_ATTRS
    default: return -1;
    }
}

// setattrlist packs common attributes in bit order, each field starting on a
// 4-byte boundary; ATTR_CMN_NAME string data follows the fixed fields and its
// reference is relative to the field itself. Apply the fields with a Linux
// equivalent and reject (rather than silently drop) the rest.
int host_setattrlist(const char *path, int fd, const attrlist *attrs, const void *buffer,
                     size_t size, unsigned options) {
    if (!attrs || (!buffer && size) || (fd < 0 && (!path || !*path))) return fail(EFAULT);
    if (attrs->bitmapcount != ATTR_BIT_MAP_COUNT || attrs->volattr || attrs->dirattr ||
        attrs->fileattr || attrs->forkattr)
        return fail(ENOTSUP);
    constexpr unsigned applicable = ATTR_CMN_NAME | ATTR_CMN_CRTIME | ATTR_CMN_MODTIME |
        ATTR_CMN_ACCTIME | ATTR_CMN_BKUPTIME | ATTR_CMN_FNDRINFO | ATTR_CMN_OWNERID |
        ATTR_CMN_GRPID | ATTR_CMN_ACCESSMASK | ATTR_CMN_FLAGS;
    constexpr unsigned ignored = ATTR_CMN_CHGTIME | ATTR_CMN_GEN_COUNT | ATTR_CMN_DOCUMENT_ID |
        ATTR_CMN_ADDEDTIME | ATTR_CMN_DATA_PROTECT_FLAGS;
    if (attrs->commonattr & ~(applicable | ignored)) return fail(ENOTSUP);

    struct Field { size_t offset; size_t length; };
    std::array<Field, 32> fields{};
    size_t cursor = 0;
    for (unsigned bit = 0; bit < 32; ++bit) {
        if (!(attrs->commonattr & (1u << bit))) continue;
        const int length = commonAttributeSize(bit);
        if (length < 0) return fail(ENOTSUP);
        cursor = (cursor + 3) & ~size_t{3};
        if (cursor + size_t(length) > size) return fail(EINVAL);
        fields[bit] = {cursor, size_t(length)};
        cursor += size_t(length);
    }

    NamespacePath mapped(path, AT_FDCWD, !(options & FSOPT_NOFOLLOW));
    if (path && mapped.error()) return fail(mapped.error());
    const char *name = path ? mapped.get() : nullptr;
    char descriptor[64];
    if (!name) {
        std::snprintf(descriptor, sizeof(descriptor), "/proc/self/fd/%d", fd);
        name = descriptor;
    }
    auto bytes = static_cast<const unsigned char *>(buffer);
    const bool nofollow = options & FSOPT_NOFOLLOW;
    std::string renamed;
    if (attrs->commonattr & ATTR_CMN_NAME) {
        if (fd >= 0) return fail(ENOTSUP);
        attrreference_t reference{};
        std::memcpy(&reference, bytes + fields[0].offset, sizeof(reference));
        const auto begin = int64_t(fields[0].offset) + reference.attr_dataoffset;
        if (begin < 0 || uint64_t(begin) + reference.attr_length > size) return fail(EINVAL);
        std::string_view newName(reinterpret_cast<const char *>(bytes + begin),
                                 reference.attr_length);
        if (newName.ends_with('\0')) newName.remove_suffix(1);
        if (newName.empty() || newName.find('/') != newName.npos ||
            newName.find('\0') != newName.npos)
            return fail(EINVAL);
        renamed.assign(name);
        const auto slash = renamed.rfind('/');
        if (slash == renamed.npos) return fail(EINVAL);
        renamed.resize(slash + 1);
        renamed.append(newName);
        if (::rename(name, renamed.c_str())) return fail();
        name = renamed.c_str();
    }
    if (attrs->commonattr & (ATTR_CMN_OWNERID | ATTR_CMN_GRPID)) {
        uint32_t owner = uint32_t(-1), group = uint32_t(-1);
        if (attrs->commonattr & ATTR_CMN_OWNERID)
            std::memcpy(&owner, bytes + fields[15].offset, 4);
        if (attrs->commonattr & ATTR_CMN_GRPID)
            std::memcpy(&group, bytes + fields[16].offset, 4);
        if (fd >= 0 ? ::fchown(fd, owner, group) : ::chown(name, owner, group)) return fail();
    }
    if (attrs->commonattr & ATTR_CMN_ACCESSMASK) {
        uint32_t mode;
        std::memcpy(&mode, bytes + fields[17].offset, 4);
        mode &= 07777;
        if (fd >= 0 ? ::fchmod(fd, mode) : ::chmod(name, mode)) return fail();
    }
    if (attrs->commonattr & (ATTR_CMN_MODTIME | ATTR_CMN_ACCTIME)) {
        timespec times[2] = {{0, UTIME_OMIT}, {0, UTIME_OMIT}};
        if (attrs->commonattr & ATTR_CMN_ACCTIME)
            std::memcpy(&times[0], bytes + fields[12].offset, sizeof(times[0]));
        if (attrs->commonattr & ATTR_CMN_MODTIME)
            std::memcpy(&times[1], bytes + fields[10].offset, sizeof(times[1]));
        if (fd >= 0 ? ::futimens(fd, times)
                    : ::utimensat(AT_FDCWD, name, times, nofollow ? AT_SYMLINK_NOFOLLOW : 0))
            return fail();
    }
    if (attrs->commonattr & ATTR_CMN_CRTIME) {
        mine_file_time birth{};
        std::memcpy(&birth, bytes + fields[9].offset, sizeof(birth));
        if (fd >= 0 ? write_birth_fd(fd, birth)
                    : host_file_set_birth_time(name, &birth, nofollow))
            return fail();
    }
    if (attrs->commonattr & ATTR_CMN_FLAGS) {
        uint32_t flags;
        std::memcpy(&flags, bytes + fields[18].offset, 4);
        AttributeDescriptor opened{fd >= 0 ? -1 : ::open(name, O_RDONLY | O_NONBLOCK |
            O_CLOEXEC | (nofollow ? O_NOFOLLOW : 0))};
        const int target = fd >= 0 ? fd : opened.fd;
        if (target < 0) return fail();
        unsigned long nativeFlags = 0;
        if (::ioctl(target, FS_IOC_GETFLAGS, &nativeFlags)) return fail();
        auto assign = [&](unsigned darwin, unsigned long linuxFlag) {
            nativeFlags = (flags & darwin) ? nativeFlags | linuxFlag : nativeFlags & ~linuxFlag;
        };
        assign(0x00000001, FS_NODUMP_FL);
        assign(0x00000002, FS_IMMUTABLE_FL);
        assign(0x00000004, FS_APPEND_FL);
        if (::ioctl(target, FS_IOC_SETFLAGS, &nativeFlags)) return fail();
    }
    if (attrs->commonattr & ATTR_CMN_FNDRINFO) {
        const void *info = bytes + fields[14].offset;
        if (fd >= 0 ? ::fsetxattr(fd, "user.com.apple.FinderInfo", info, 32, 0)
                    : ::lsetxattr(name, "user.com.apple.FinderInfo", info, 32, 0))
            return fail();
    }
    return 0;
}

ssize_t host_fsgetpath(char *out, size_t size, const void *fsid, uint64_t inode) {
    if ((!out && size) || !fsid) return fail(EFAULT);
    if (size > 8192 || !inode) return fail(EINVAL);
    try {
        const AttributeFileId key{attributeFsKey(fsid), inode};
        std::string path;
        {
            std::lock_guard lock(attributePathsMutex);
            auto found = attributePaths.find(key);
            if (found == attributePaths.end()) return fail(ENOTSUP);
            path = found->second;
        }
        AttributeDescriptor descriptor{::open(path.c_str(), O_PATH | O_NOFOLLOW | O_CLOEXEC)};
        struct statfs fs{};
        struct statx status{};
        if (descriptor.fd < 0 || ::fstatfs(descriptor.fd, &fs) ||
            filesystem_statx(descriptor.fd, "", AT_EMPTY_PATH, STATX_INO, &status)) return fail();
        if (attributeFsKey(&fs.f_fsid) != key.fs || status.stx_ino != key.inode) return fail(ENOENT);
        auto logical = namespace_paths::root().logical(path);
        if (logical.size() >= size) return fail(ENOSPC);
        std::memcpy(out, logical.c_str(), logical.size() + 1);
        return logical.size() + 1;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
