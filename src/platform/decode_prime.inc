// SPDX-License-Identifier: MIT
// Share NV12 with a GPU that cannot sample the decoder's native modifier.
struct PrimeDecodeSurface {
    VADisplay display = nullptr;
    VASurfaceID surface = VA_INVALID_ID;
    int fd = -1;
    unsigned width = 0, height = 0, pitch = 0, chromaOffset = 0;
    uint64_t bytes = 0;

    ~PrimeDecodeSurface() {
        if (surface != VA_INVALID_ID) vaDestroySurfaces(display, &surface, 1);
        if (fd >= 0) close(fd);
    }
};

struct PrimeDecodePool {
    std::string node;
    std::mutex mutex;
    int fd = -1;
    gbm_device *gbm = nullptr;
    // At most a few completed frames are retained across a seek.
    std::array<std::unique_ptr<PrimeDecodeSurface>, 4> idle{};

    void clear() {
        for (auto &slot : idle) slot.reset();
        if (gbm) gbm_device_destroy(gbm);
        if (fd >= 0) close(fd);
    }

    void recycle(std::unique_ptr<PrimeDecodeSurface> surface) {
        std::lock_guard lock(mutex);
        for (auto &slot : idle) {
            if (!slot || slot->width != surface->width || slot->height != surface->height) {
                slot = std::move(surface);
                return;
            }
        }
    }

    std::unique_ptr<PrimeDecodeSurface> acquire(VADisplay display, unsigned width, unsigned height) {
        std::lock_guard lock(mutex);
        for (auto &slot : idle)
            if (slot && slot->width == width && slot->height == height) return std::move(slot);
        if (!gbm) {
            if (fd < 0) fd = open(node.c_str(), O_RDWR | O_CLOEXEC);
            if (fd < 0 || !(gbm = gbm_create_device(fd))) return {};
        }
        // One allocation shares a row stride for Y and interleaved UV.
        // Align the plane boundary for both GPUs' import requirements.
        if (!width || !height || width > 16384 || height > 16384) return {};
        unsigned rows = (height + 63) & ~63u;
        std::unique_ptr<gbm_bo, decltype(&gbm_bo_destroy)> storage(
            gbm_bo_create(gbm, (width + 255) & ~255u, rows + rows / 2,
                          GBM_FORMAT_R8, GBM_BO_USE_LINEAR), gbm_bo_destroy);
        if (!storage || gbm_bo_get_modifier(storage.get()) != DRM_FORMAT_MOD_LINEAR) return {};
        auto result = std::make_unique<PrimeDecodeSurface>();
        result->display = display;
        result->width = width;
        result->height = height;
        result->fd = gbm_bo_get_fd(storage.get());
        if (result->fd < 0) return {};
        auto size = lseek(result->fd, 0, SEEK_END);
        result->pitch = gbm_bo_get_stride(storage.get());
        if (size <= 0 || uint64_t(size) > UINT32_MAX ||
            uint64_t(result->pitch) * (rows + rows / 2) > uint64_t(size)) return {};
        result->bytes = size;
        result->chromaOffset = result->pitch * rows;
        VADRMPRIMESurfaceDescriptor desc{};
        desc.fourcc = VA_FOURCC_NV12;
        desc.width = width;
        desc.height = height;
        desc.num_objects = desc.num_layers = 1;
        desc.objects[0].fd = result->fd;
        desc.objects[0].size = size;
        desc.objects[0].drm_format_modifier = DRM_FORMAT_MOD_LINEAR;
        desc.layers[0].drm_format = DRM_FORMAT_NV12;
        desc.layers[0].num_planes = 2;
        desc.layers[0].pitch[0] = desc.layers[0].pitch[1] = result->pitch;
        desc.layers[0].offset[1] = result->chromaOffset;
        VASurfaceAttrib attrs[2]{};
        attrs[0].type = VASurfaceAttribMemoryType;
        attrs[0].flags = attrs[1].flags = VA_SURFACE_ATTRIB_SETTABLE;
        attrs[0].value.type = VAGenericValueTypeInteger;
        attrs[0].value.value.i = VA_SURFACE_ATTRIB_MEM_TYPE_DRM_PRIME_2;
        attrs[1].type = VASurfaceAttribExternalBufferDescriptor;
        attrs[1].value.type = VAGenericValueTypePointer;
        attrs[1].value.value.p = &desc;
        if (vaCreateSurfaces(display, VA_RT_FORMAT_YUV420, width, height, &result->surface,
                             1, attrs, 2) != VA_STATUS_SUCCESS) return {};
        return result;
    }
};
