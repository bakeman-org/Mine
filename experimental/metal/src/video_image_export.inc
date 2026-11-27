// SPDX-License-Identifier: MIT -- publish the decode image itself; never a pixel copy.
static void exportClear(mine_gfx_video_image_export *out) {
    if (!out) return;
    std::memset(out, 0, sizeof(*out));
    out->fd = out->acquire_sync_fd = -1;
    out->modifier = DRM_FORMAT_MOD_INVALID;
}
struct ExportFds {
    int memory = -1, fence = -1;
    bool released = false;
    ~ExportFds() {
        if (released) return;
        if (memory >= 0) close(memory);
        if (fence >= 0) close(fence);
    }
};
static int exportMemoryFd(Device &d, VkDeviceMemory memory, VkExternalMemoryHandleTypeFlagBits type,
                          VkExternalMemoryHandleTypeFlags allowed) {
    if (!d.getMemoryFd || !memory || !(allowed & type)) return -1;
    VkMemoryGetFdInfoKHR info{VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR};
    info.memory = memory;
    info.handleType = type;
    int fd = -1;
    if (d.getMemoryFd(d.device, &info, &fd) != VK_SUCCESS || fd < 0) return -1;
    return fd;
}
/* Forward the decoder timeline to a sync_file. No command touches pixels and
 * the caller does not wait. The temporary semaphore stays with the reaper
 * until the queue has signaled it; the fd is an independent copy. */
static int forwardProducerFence(Device &d, const mine_gfx_video_frame &frame) {
    if (!d.getSemaphoreFd || !frame.lock || !frame.unlock)
        throw Error(MINE_GFX_UNSUPPORTED, "decode image has no exportable producer fence");
    auto retire = std::make_shared<Command>();
    retire->owner = d.shared_from_this();
    void *retained = frame.retain(frame.opaque);
    if (!retained) throw Error(MINE_GFX_FAILED, "cannot retain decode export producer");
    retire->producerFrame = std::shared_ptr<void>(retained, frame.release);
    VkImageLayout layout = VK_IMAGE_LAYOUT_UNDEFINED;
    VkSemaphore timeline = VK_NULL_HANDLE;
    uint64_t value = 0;
    frame.lock(frame.opaque, &layout, &timeline, &value);
    struct Unlock {
        const mine_gfx_video_frame *frame;
        uint64_t value;
        bool armed = true;
        ~Unlock() { if (armed) frame->unlock(frame->opaque, value); }
    } unlock{&frame, value};
    if ((layout != VK_IMAGE_LAYOUT_VIDEO_DECODE_DPB_KHR && layout != VK_IMAGE_LAYOUT_VIDEO_DECODE_DST_KHR) ||
        !timeline || value == UINT64_MAX)
        throw Error(MINE_GFX_UNSUPPORTED, "decode image has no completed producer timeline");
    VkExportSemaphoreCreateInfo external{VK_STRUCTURE_TYPE_EXPORT_SEMAPHORE_CREATE_INFO};
    external.handleTypes = VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_SYNC_FD_BIT;
    VkSemaphoreCreateInfo create{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
    create.pNext = &external;
    vkcheck(vkCreateSemaphore(d.device, &create, nullptr, &retire->producerSemaphore), "producer sync_file semaphore");
    VkFenceCreateInfo fenceInfo{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
    vkcheck(vkCreateFence(d.device, &fenceInfo, nullptr, &retire->fence), "producer sync_file fence");
    VkSemaphoreSubmitInfo wait{VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO};
    wait.semaphore = timeline;
    wait.value = value;
    wait.stageMask = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;
    VkSemaphoreSubmitInfo signal{VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO};
    signal.semaphore = retire->producerSemaphore;
    signal.stageMask = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;
    // A semaphore dependency needs no empty command buffer or command pool.
    // Reserve retirement storage before submitting so a host allocation
    // failure cannot destroy synchronization objects still used by the GPU.
    d.reservePending(1);
    VkSubmitInfo2 submit{VK_STRUCTURE_TYPE_SUBMIT_INFO_2};
    submit.waitSemaphoreInfoCount = 1;
    submit.pWaitSemaphoreInfos = &wait;
    submit.signalSemaphoreInfoCount = 1;
    submit.pSignalSemaphoreInfos = &signal;
    VkResult submitted = vkQueueSubmit2(d.queue, 1, &submit, retire->fence);
    if (submitted != VK_SUCCESS) {
        retire.reset();
        vkcheck(submitted, "forward decode producer fence");
    }
    retire->state.store(MINE_GFX_SUBMITTED);
    VkSemaphoreGetFdInfoKHR info{VK_STRUCTURE_TYPE_SEMAPHORE_GET_FD_INFO_KHR};
    info.semaphore = retire->producerSemaphore;
    info.handleType = VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_SYNC_FD_BIT;
    int fd = -1;
    VkResult got = d.getSemaphoreFd(d.device, &info, &fd);
    d.pending.push_back(retire);
    d.stats.queue_submits++;
    d.notify();
    if (got != VK_SUCCESS || fd < 0)
        throw Error(MINE_GFX_UNSUPPORTED, "producer sync_file export unavailable");
    return fd;
}
static void publishDecodeImage(Device &d, const mine_gfx_video_frame &frame, mine_gfx_video_image_export &out) {
    need(frame.image && frame.memory && frame.memory_size && frame.width && frame.height &&
         frame.device == d.device && frame.opaque && frame.retain && frame.release && frame.lock && frame.unlock,
         "invalid decode image export");
    if (!d.getMemoryFd || !d.drm.hasRender)
        throw Error(MINE_GFX_UNSUPPORTED, "decode image is not exportable as external memory on this physical device");
    VideoDevice::Allocation allocation;
    VideoDevice::Image image;
    bool haveAllocation=false,haveImage=false;
    {
        std::lock_guard guard(d.video.allocationMutex);
        auto memory=d.video.allocations.find(frame.memory);
        if(memory!=d.video.allocations.end()){allocation=memory->second;haveAllocation=true;}
        auto created=d.video.images.find(frame.image);
        if(created!=d.video.images.end()){image=created->second;haveImage=true;}
    }
    if(std::getenv("MINE_TRACE_CGL_FALLBACK"))
        std::fprintf(stderr,"mine: video export image=0x%llx memory=0x%llx layer=%u tiling=%u image_tracked=%u allocation_tracked=%u allocation_export=0x%x image_external=0x%x allocation_size=%llu\n",
            (unsigned long long)(uintptr_t)frame.image,(unsigned long long)(uintptr_t)frame.memory,
            frame.layer,unsigned(frame.tiling),unsigned(haveImage),unsigned(haveAllocation),
            allocation.exportTypes,image.externalTypes,(unsigned long long)allocation.size);
    if(!haveAllocation||!haveImage)
        throw Error(MINE_GFX_UNSUPPORTED,"decode image allocation export contract is unknown");
    if(image.tiling!=frame.tiling || image.format!=VK_FORMAT_G8_B8R8_2PLANE_420_UNORM ||
       image.extent.width!=frame.width || image.extent.height!=frame.height || image.extent.depth!=1 ||
       image.mips!=1 || frame.layer>=image.layers || allocation.size<frame.memory_size ||
       (allocation.dedicatedImage&&allocation.dedicatedImage!=frame.image))
        throw Error(MINE_GFX_UNSUPPORTED,"decode image does not match its producer allocation contract");
    const auto allowed=allocation.exportTypes & image.externalTypes;
    if(!(allowed&(VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT|VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT)))
        throw Error(MINE_GFX_UNSUPPORTED,"decode allocation was not created with an exportable fd handle type");
    // Video profile images cannot use DRM-modifier tiling
    // (VUID-VkImageCreateInfo-pNext-06811). LINEAR is the only tiling whose
    // plane layout another API can sample without a copy. OPTIMAL memory may
    // still export as an opaque fd; that is not an importer-visible layout.
    if (frame.tiling != VK_IMAGE_TILING_LINEAR && frame.tiling != VK_IMAGE_TILING_OPTIMAL)
        throw Error(MINE_GFX_UNSUPPORTED, "decode image tiling is not exportable without a copy");
    ExportFds fds;
    const bool preferOpaque=frame.tiling==VK_IMAGE_TILING_OPTIMAL &&
                            (allowed&VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT);
    const auto first=preferOpaque?VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT:VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
    const auto second=preferOpaque?VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT:VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT;
    fds.memory=exportMemoryFd(d,frame.memory,first,allowed);
    uint32_t handle=preferOpaque?MINE_GFX_VIDEO_EXPORT_OPAQUE_FD:MINE_GFX_VIDEO_EXPORT_DMA_BUF;
    if (fds.memory < 0) {
        fds.memory=exportMemoryFd(d,frame.memory,second,allowed);
        handle=preferOpaque?MINE_GFX_VIDEO_EXPORT_DMA_BUF:MINE_GFX_VIDEO_EXPORT_OPAQUE_FD;
    }
    if (fds.memory < 0)
        throw Error(MINE_GFX_UNSUPPORTED, "decode image is not exportable as external memory on this physical device");
    std::lock_guard frames(d.video.framesMutex);
    std::lock_guard queue(d.mutex);
    fds.fence = forwardProducerFence(d, frame);
    mine_gfx_video_image_export value{};
    value.fd = value.acquire_sync_fd = -1;
    value.handle_type = handle;
    value.render_major = uint32_t(d.drm.renderMajor);
    value.render_minor = uint32_t(d.drm.renderMinor);
    value.flags = MINE_GFX_VIDEO_EXPORT_FENCE;
    value.tiling = uint32_t(frame.tiling);
    value.width = frame.width;
    value.height = frame.height;
    value.layer = frame.layer;
    value.memory_size = allocation.size;
    value.modifier = DRM_FORMAT_MOD_INVALID;
    if (frame.tiling == VK_IMAGE_TILING_LINEAR) {
        value.modifier = DRM_FORMAT_MOD_LINEAR;
        value.flags |= MINE_GFX_VIDEO_EXPORT_LAYOUT;
    }
    if(value.flags & MINE_GFX_VIDEO_EXPORT_LAYOUT)for (uint32_t plane = 0; plane < 2; plane++) {
        VkImageSubresource sub{VkImageAspectFlags(plane ? VK_IMAGE_ASPECT_PLANE_1_BIT : VK_IMAGE_ASPECT_PLANE_0_BIT),
                               0, frame.layer};
        VkSubresourceLayout layout{};
        vkGetImageSubresourceLayout(d.device, frame.image, &sub, &layout);
        if (value.flags & MINE_GFX_VIDEO_EXPORT_LAYOUT) {
            need(layout.offset < frame.memory_size && layout.rowPitch && layout.rowPitch <= UINT32_MAX &&
                 layout.offset <= UINT32_MAX, "invalid exported NV12 plane layout");
        }
        value.offsets[plane] = layout.offset <= UINT32_MAX ? uint32_t(layout.offset) : 0;
        value.strides[plane] = layout.rowPitch <= UINT32_MAX ? uint32_t(layout.rowPitch) : 0;
    }
    value.fd = fds.memory;
    value.acquire_sync_fd = fds.fence;
    fds.released = true;
    out = value;
}
extern "C" int mine_gfx_video_render_node(const mine_gfx_device *handle, uint32_t *major, uint32_t *minor) {
    if (!handle || !handle->object || !major || !minor) return MINE_GFX_INVALID;
    if (!handle->object->drm.hasRender) return MINE_GFX_UNSUPPORTED;
    *major = uint32_t(handle->object->drm.renderMajor);
    *minor = uint32_t(handle->object->drm.renderMinor);
    return MINE_GFX_OK;
}
extern "C" int mine_gfx_video_same_device(const mine_gfx_device *handle, VkDevice device) {
    if (!handle || !handle->object || !device) return MINE_GFX_INVALID;
    return handle->object->device == device ? MINE_GFX_OK : MINE_GFX_UNSUPPORTED;
}
extern "C" int mine_gfx_video_export_image(mine_gfx_device *handle, const mine_gfx_video_frame *frame,
                                           mine_gfx_video_image_export *out, char *diag, size_t cap) {
    exportClear(out);
    return guarded(diag, cap, [&] {
        need(handle && handle->object && frame && out, "invalid decode image export");
        publishDecodeImage(*handle->object, *frame, *out);
    });
}
extern "C" int mine_gfx_video_plane_export(mine_gfx_target *plane, mine_gfx_video_image_export *out,
                                           char *diag, size_t cap) {
    exportClear(out);
    return guarded(diag, cap, [&] {
        need(plane && plane->object && out, "invalid decode plane export");
        auto src = plane->object;
        need(src->videoFrame.opaque && src->videoFrame.image && src->owner,
             "plane export requires a decode-image view; copy is not performed");
        publishDecodeImage(*src->owner, src->videoFrame, *out);
    });
}
static int importOpaqueDecode(mine_gfx_device *handle, const mine_gfx_video_image_export *image,
                              uint32_t plane, void *opaque, void *(*retain)(void *), void (*release)(void *),
                              mine_gfx_target **out) {
    auto d = handle->object;
    if (!d->getMemoryFdProperties)
        throw Error(MINE_GFX_UNSUPPORTED, "decode image external memory is not importable on this physical device");
    if (image->layer)
        throw Error(MINE_GFX_UNSUPPORTED, "layered decode image cannot be rebound; same-device view required, refusing a hidden copy");
    if (image->tiling != uint32_t(VK_IMAGE_TILING_OPTIMAL) && image->tiling != uint32_t(VK_IMAGE_TILING_LINEAR))
        throw Error(MINE_GFX_UNSUPPORTED, "decode image tiling is not importable without a copy");
    VkExternalMemoryHandleTypeFlagBits handleType = image->handle_type == MINE_GFX_VIDEO_EXPORT_DMA_BUF
        ? VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT
        : VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT;
    VkFormat format = VK_FORMAT_G8_B8R8_2PLANE_420_UNORM;
    VkImageUsageFlags usage = VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
    VkImageCreateFlags flags = VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT | VK_IMAGE_CREATE_EXTENDED_USAGE_BIT;
    VkPhysicalDeviceExternalImageFormatInfo externalInfo{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_IMAGE_FORMAT_INFO};
    externalInfo.handleType = handleType;
    VkPhysicalDeviceImageFormatInfo2 query{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2};
    query.pNext = &externalInfo;
    query.format = format;
    query.type = VK_IMAGE_TYPE_2D;
    query.tiling = VkImageTiling(image->tiling);
    query.usage = usage;
    query.flags = flags;
    VkExternalImageFormatProperties externalProperties{VK_STRUCTURE_TYPE_EXTERNAL_IMAGE_FORMAT_PROPERTIES};
    VkImageFormatProperties2 imageProperties{VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2, &externalProperties};
    if (vkGetPhysicalDeviceImageFormatProperties2(d->physical, &query, &imageProperties) != VK_SUCCESS ||
        !(externalProperties.externalMemoryProperties.externalMemoryFeatures & VK_EXTERNAL_MEMORY_FEATURE_IMPORTABLE_BIT))
        throw Error(MINE_GFX_UNSUPPORTED, "decode image external memory is not importable on this physical device");
    auto target = std::make_shared<Target>();
    target->owner = d;
    target->width = plane ? (image->width + 1) / 2 : image->width;
    target->height = plane ? (image->height + 1) / 2 : image->height;
    target->format = plane ? 30 : 10;
    target->sampleable = true;
    void *retained = retain(opaque);
    if (!retained) throw Error(MINE_GFX_FAILED, "cannot retain exported decode image");
    target->importedVideo = std::shared_ptr<void>(retained, release);
    if (image->flags & MINE_GFX_VIDEO_EXPORT_FENCE) {
        target->importedAcquireFd = fcntl(image->acquire_sync_fd, F_DUPFD_CLOEXEC, 0);
        if (target->importedAcquireFd < 0) throw Error(MINE_GFX_FAILED, "cannot retain producer sync_file");
    }
    VkExternalMemoryImageCreateInfo external{VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO};
    external.handleTypes = handleType;
    VkImageCreateInfo create{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
    create.pNext = &external;
    create.flags = flags;
    create.imageType = VK_IMAGE_TYPE_2D;
    create.format = format;
    create.extent = {image->width, image->height, 1};
    create.mipLevels = create.arrayLayers = 1;
    create.samples = VK_SAMPLE_COUNT_1_BIT;
    create.tiling = VkImageTiling(image->tiling);
    create.usage = usage;
    create.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
    vkcheck(vkCreateImage(d->device, &create, nullptr, &target->color.image), "create exported decode image");
    VkMemoryRequirements requirements{};
    vkGetImageMemoryRequirements(d->device, target->color.image, &requirements);
    if (image->memory_size < requirements.size ||
        image->memory_size > requirements.size + requirements.alignment + 65536)
        throw Error(MINE_GFX_UNSUPPORTED, "decode allocation is not a single exportable image; refusing a hidden copy");
    VkMemoryFdPropertiesKHR fdProperties{VK_STRUCTURE_TYPE_MEMORY_FD_PROPERTIES_KHR};
    vkcheck(d->getMemoryFdProperties(d->device, handleType, image->fd, &fdProperties), "query exported decode memory");
    VkMemoryDedicatedAllocateInfo dedicated{VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO};
    dedicated.image = target->color.image;
    VkImportMemoryFdInfoKHR import{VK_STRUCTURE_TYPE_IMPORT_MEMORY_FD_INFO_KHR};
    import.pNext = &dedicated;
    import.handleType = handleType;
    import.fd = fcntl(image->fd, F_DUPFD_CLOEXEC, 0);
    if (import.fd < 0) throw Error(MINE_GFX_FAILED, "cannot duplicate exported decode image");
    VkMemoryAllocateInfo allocation{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
    allocation.pNext = &import;
    allocation.allocationSize = image->memory_size;
    try { allocation.memoryTypeIndex = d->memoryType(requirements.memoryTypeBits & fdProperties.memoryTypeBits, 0); }
    catch (...) { close(import.fd); throw; }
    VkResult result = vkAllocateMemory(d->device, &allocation, nullptr, &target->color.memory);
    if (result != VK_SUCCESS) close(import.fd);
    vkcheck(result, "import exported decode image");
    vkcheck(vkBindImageMemory(d->device, target->color.image, target->color.memory, 0), "bind exported decode image");
    VkImageViewUsageCreateInfo usageInfo{VK_STRUCTURE_TYPE_IMAGE_VIEW_USAGE_CREATE_INFO};
    usageInfo.usage = VK_IMAGE_USAGE_SAMPLED_BIT;
    VkImageViewCreateInfo view{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
    view.pNext = &usageInfo;
    view.image = target->color.image;
    view.viewType = VK_IMAGE_VIEW_TYPE_2D;
    view.format = plane ? VK_FORMAT_R8G8_UNORM : VK_FORMAT_R8_UNORM;
    view.subresourceRange = {VkImageAspectFlags(plane ? VK_IMAGE_ASPECT_PLANE_1_BIT : VK_IMAGE_ASPECT_PLANE_0_BIT), 0, 1, 0, 1};
    vkcheck(vkCreateImageView(d->device, &view, nullptr, &target->computeView), "view of exported decode image");
    target->colorLayout = VK_IMAGE_LAYOUT_GENERAL;
    *out = new mine_gfx_target{std::move(target)};
    std::lock_guard lock(d->mutex);
    d->stats.target_creates++;
    return MINE_GFX_OK;
}
extern "C" int mine_gfx_video_image_import(mine_gfx_device *handle, const mine_gfx_video_image_export *image,
                                           uint32_t plane, void *opaque, void *(*retain)(void *), void (*release)(void *),
                                           mine_gfx_target **out, char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(handle && handle->object && image && out && plane < 2 && opaque && retain && release &&
             image->fd >= 0 && image->width && image->height && image->memory_size &&
             (image->handle_type == MINE_GFX_VIDEO_EXPORT_DMA_BUF || image->handle_type == MINE_GFX_VIDEO_EXPORT_OPAQUE_FD) &&
             !(image->flags & ~(MINE_GFX_VIDEO_EXPORT_FENCE | MINE_GFX_VIDEO_EXPORT_LAYOUT)) &&
             (!(image->flags & MINE_GFX_VIDEO_EXPORT_FENCE) || image->acquire_sync_fd >= 0),
             "invalid exported decode image");
        auto d = handle->object;
        if (!d->drm.hasRender || uint64_t(d->drm.renderMajor) != image->render_major ||
            uint64_t(d->drm.renderMinor) != image->render_minor)
            throw Error(MINE_GFX_UNSUPPORTED, "producer and consumer physical GPUs differ; refusing cross-GPU copy");
        if ((image->flags & MINE_GFX_VIDEO_EXPORT_LAYOUT) && image->handle_type == MINE_GFX_VIDEO_EXPORT_DMA_BUF &&
            image->modifier != DRM_FORMAT_MOD_INVALID && image->strides[plane]) {
            mine_gfx_video_dma_buf view{};
            view.width = plane ? (image->width + 1) / 2 : image->width;
            view.height = plane ? (image->height + 1) / 2 : image->height;
            view.format = plane ? 30 : 10;
            view.render_major = image->render_major;
            view.render_minor = image->render_minor;
            view.memory_plane_count = 1;
            view.fd = image->fd;
            view.modifier = image->modifier;
            view.object_size = image->memory_size;
            view.offsets[0] = image->offsets[plane];
            view.strides[0] = image->strides[plane];
            view.opaque = opaque;
            view.retain = retain;
            view.release = release;
            if (image->flags & MINE_GFX_VIDEO_EXPORT_FENCE) {
                view.flags = 1;
                view.acquire_sync_fd = image->acquire_sync_fd;
            }
            int status = mine_gfx_video_dma_buf_import(handle, &view, out, diag, cap);
            if (status) throw Error(status, diag && cap && diag[0] ? diag : "exported decode dma-buf is not sampleable");
            return;
        }
        importOpaqueDecode(handle, image, plane, opaque, retain, release, out);
    });
}
