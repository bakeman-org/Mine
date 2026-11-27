// SPDX-License-Identifier: MIT
// A DRM timeline can hold sync_file fences submitted by different Vulkan devices.
namespace shared_event {
constexpr auto syncFile = VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_SYNC_FD_BIT;

int syncIoctl(int fd, unsigned long request, void *data) {
    int status;
    do { status = ioctl(fd, request, data); } while (status < 0 && errno == EINTR);
    return status;
}

void destroySyncobj(int fd, uint32_t handle) {
    drm_syncobj_destroy args{handle, 0};
    syncIoctl(fd, DRM_IOCTL_SYNCOBJ_DESTROY, &args);
}

uint32_t createSyncobj(int fd) {
    drm_syncobj_create args{};
    requireSystem(!syncIoctl(fd, DRM_IOCTL_SYNCOBJ_CREATE, &args) && args.handle,
                  "create shared Metal event DRM sync object");
    return args.handle;
}

std::shared_ptr<Fd> timelineDevice(uint32_t renderMajor, uint32_t renderMinor) {
    static std::mutex mutex;
    static std::map<std::pair<uint32_t, uint32_t>, std::weak_ptr<Fd>> files;
    std::lock_guard lock(mutex);
    auto &slot = files[{renderMajor, renderMinor}];
    if (auto open = slot.lock()) return open;
    const auto path = "/dev/dri/renderD" + std::to_string(renderMinor);
    Fd fd(open(path.c_str(), O_RDWR | O_CLOEXEC | O_NOFOLLOW));
    if (fd.value < 0) return {};
    struct stat info{};
    drm_get_cap caps{DRM_CAP_SYNCOBJ_TIMELINE, 0};
    if (fstat(fd.value, &info) || !S_ISCHR(info.st_mode) ||
        major(info.st_rdev) != renderMajor || minor(info.st_rdev) != renderMinor ||
        syncIoctl(fd.value, DRM_IOCTL_GET_CAP, &caps) || !caps.value) return {};
    auto opened = std::make_shared<Fd>(std::move(fd));
    slot = opened;
    return opened;
}

void createDrmTimeline(Payload &payload, std::shared_ptr<Fd> device) {
    payload.drmFile = std::move(device);
    payload.timeline = createSyncobj(payload.drmFile->value);
    drm_syncobj_handle args{};
    args.handle = payload.timeline;
    args.fd = -1;
    requireSystem(!syncIoctl(payload.drmFile->value, DRM_IOCTL_SYNCOBJ_HANDLE_TO_FD, &args) && args.fd >= 0,
                  "export shared Metal DRM timeline descriptor");
    payload.syncFd.value = args.fd;
}

void attachDrmTimeline(Payload &payload) {
    auto &record = payload.drmRecord();
    payload.drmFile = timelineDevice(record.renderMajor, record.renderMinor);
    requireSystem(bool(payload.drmFile), "shared Metal event DRM timeline device unavailable");
    drm_syncobj_handle args{};
    args.fd = payload.syncFd.value;
    requireSystem(!syncIoctl(payload.drmFile->value, DRM_IOCTL_SYNCOBJ_FD_TO_HANDLE, &args) && args.handle,
                  "import shared Metal DRM timeline descriptor");
    payload.timeline = args.handle;
}

void checkTimeline(const Payload &payload) {
    requireSystem(!std::atomic_ref(payload.drmRecord().failed).load(std::memory_order_acquire),
                  "shared Metal event failed to publish a GPU signal");
}

uint64_t queryTimeline(Payload &payload) {
    checkTimeline(payload);
    uint64_t value = 0;
    drm_syncobj_timeline_array args{};
    args.handles = reinterpret_cast<uintptr_t>(&payload.timeline);
    args.points = reinterpret_cast<uintptr_t>(&value);
    args.count_handles = 1;
    requireSystem(!syncIoctl(payload.drmFile->value, DRM_IOCTL_SYNCOBJ_QUERY, &args),
                  "query shared Metal DRM timeline");
    return value;
}

VkResult waitTimeline(Payload &payload, uint64_t point, uint64_t timeout) {
    checkTimeline(payload);
    auto deadline = Clock::now() + std::chrono::nanoseconds(timeout);
    drm_syncobj_timeline_wait args{};
    args.handles = reinterpret_cast<uintptr_t>(&payload.timeline);
    args.points = reinterpret_cast<uintptr_t>(&point);
    args.count_handles = 1;
    args.flags = DRM_SYNCOBJ_WAIT_FLAGS_WAIT_FOR_SUBMIT;
    args.timeout_nsec = std::chrono::duration_cast<std::chrono::nanoseconds>(
        deadline.time_since_epoch()).count();
    if (!syncIoctl(payload.drmFile->value, DRM_IOCTL_SYNCOBJ_TIMELINE_WAIT, &args)) return VK_SUCCESS;
    if (errno == ETIME || errno == ETIMEDOUT) return VK_TIMEOUT;
    throw Error(MINE_GFX_FAILED, "wait on shared Metal DRM timeline");
}

void signalTimeline(Payload &payload, uint64_t point) {
    drm_syncobj_timeline_array args{};
    args.handles = reinterpret_cast<uintptr_t>(&payload.timeline);
    args.points = reinterpret_cast<uintptr_t>(&point);
    args.count_handles = 1;
    requireSystem(!syncIoctl(payload.drmFile->value, DRM_IOCTL_SYNCOBJ_TIMELINE_SIGNAL, &args),
                  "signal shared Metal DRM timeline from host");
}

uint32_t temporarySyncobj(Payload &payload) {
    if (!payload.temporarySyncobj) payload.temporarySyncobj = createSyncobj(payload.drmFile->value);
    return payload.temporarySyncobj;
}

void transferPoint(Payload &payload, uint32_t source, uint64_t from,
                   uint32_t destination, uint64_t to) {
    drm_syncobj_transfer args{};
    args.src_handle = source;
    args.dst_handle = destination;
    args.src_point = from;
    args.dst_point = to;
    requireSystem(!syncIoctl(payload.drmFile->value, DRM_IOCTL_SYNCOBJ_TRANSFER, &args),
                  "transfer shared Metal DRM timeline point");
}

// Call under the shared record lock. Kernels with direct timeline IO need one
// ioctl each; older kernels use a retained binary syncobj as a staging slot.
void publishFence(Payload &payload, uint64_t point, int fd) {
    if (fd < 0) {
        signalTimeline(payload, point);
        return;
    }
    drm_syncobj_handle args{};
    args.fd = fd;
#ifdef DRM_SYNCOBJ_FD_TO_HANDLE_FLAGS_TIMELINE
    if (!payload.temporarySyncobj) {
        args.handle = payload.timeline;
        args.flags = DRM_SYNCOBJ_FD_TO_HANDLE_FLAGS_IMPORT_SYNC_FILE | DRM_SYNCOBJ_FD_TO_HANDLE_FLAGS_TIMELINE;
        args.point = point;
        if (!syncIoctl(payload.drmFile->value, DRM_IOCTL_SYNCOBJ_FD_TO_HANDLE, &args)) return;
        requireSystem(errno == EINVAL || errno == EOPNOTSUPP, "publish shared Metal GPU fence");
        args.point = 0;
    }
#endif
    args.handle = temporarySyncobj(payload);
    args.flags = DRM_SYNCOBJ_FD_TO_HANDLE_FLAGS_IMPORT_SYNC_FILE;
    requireSystem(!syncIoctl(payload.drmFile->value, DRM_IOCTL_SYNCOBJ_FD_TO_HANDLE, &args),
                  "import shared Metal GPU fence");
    transferPoint(payload, args.handle, 0, payload.timeline, point);
}

Fd exportFence(Payload &payload, uint64_t point) {
    drm_syncobj_handle args{};
    args.fd = -1;
#ifdef DRM_SYNCOBJ_HANDLE_TO_FD_FLAGS_TIMELINE
    if (!payload.temporarySyncobj) {
        args.handle = payload.timeline;
        args.flags = DRM_SYNCOBJ_HANDLE_TO_FD_FLAGS_EXPORT_SYNC_FILE | DRM_SYNCOBJ_HANDLE_TO_FD_FLAGS_TIMELINE;
        args.point = point;
        if (!syncIoctl(payload.drmFile->value, DRM_IOCTL_SYNCOBJ_HANDLE_TO_FD, &args)) return Fd(args.fd);
        requireSystem(errno == EINVAL || errno == EOPNOTSUPP, "export shared Metal GPU fence");
        args.point = 0;
    }
#endif
    args.handle = temporarySyncobj(payload);
    transferPoint(payload, payload.timeline, point, args.handle, 0);
    args.flags = DRM_SYNCOBJ_HANDLE_TO_FD_FLAGS_EXPORT_SYNC_FILE;
    requireSystem(!syncIoctl(payload.drmFile->value, DRM_IOCTL_SYNCOBJ_HANDLE_TO_FD, &args),
                  "export shared Metal GPU fence");
    return Fd(args.fd);
}
} // namespace shared_event
