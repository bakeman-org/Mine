// SPDX-License-Identifier: MIT
// CUDA is loaded from the installed NVIDIA driver. No FFmpeg or GPU allocation is substituted
// across physical UUIDs.
// FFmpeg/NVENC caches registered CUdeviceptr values. The frames context retains all
// allocations until the encoder closes, and an AVBuffer reference gates reuse until NVENC returns
// each picture.
struct CUDAComposition {
    AVBufferRef *encoderFrames = nullptr;
    video_cuda::CudaPool *pool = nullptr;
    VkDevice device = VK_NULL_HANDLE;
    std::shared_ptr<DecodeVideo> decoder;
    unsigned width = 0, height = 0;
    AVPixelFormat format = AV_PIX_FMT_NONE;
    uint64_t copiedPlanes = 0, clearedPlanes = 0;
    static bool tracing() {
        const char *t = std::getenv("MINE_VIDEO_EXPORT_TRACE");
        return t && *t && std::strcmp(t, "0");
    }
    ~CUDAComposition() {
        if (tracing() && copiedPlanes)
            std::fprintf(
                stderr,
                "NVENC Vulkan region copy_commands=%llu planes_copied=%llu plane_clears=%llu\n",
                (unsigned long long)(copiedPlanes / 2), (unsigned long long)copiedPlanes,
                (unsigned long long)clearedPlanes);
        av_buffer_unref(&encoderFrames);
    }
    bool initialize(AVHWDeviceContext *origin,unsigned w,unsigned h,AVPixelFormat storage) {
        if (!origin || !origin->user_opaque)
            return false;
        decoder = *static_cast<std::shared_ptr<DecodeVideo> *>(origin->user_opaque);
        auto *lease = decoder->lease.get();
        uint8_t expected[16];
        if (mine_gfx_video_buffer_uuid(lease, expected))
            return false;
        encoderFrames=video_cuda::createFrames(expected,w,h,pool,storage);
        if(!encoderFrames)return false;
        width = w;
        height = h;
        format = storage;
        device = mine_gfx_video_device_context(lease)->device;
        return true;
    }
    int render(std::shared_ptr<Frame> &source, const mine_asset_video_region &r,
               mine_decode_image *image) {
        if (r.sx < 0 || r.sy < 0 || r.dx < 0 || r.dy < 0 || r.sw != r.dw || r.sh != r.dh || !r.sw ||
            !r.sh || source->cpuFormat!=format)
            return MINE_DECODE_UNAVAILABLE;
        mine_gfx_video_frame picture{};
        if (!describeVulkanPicture(source,picture,true) || picture.device != device)
            return MINE_DECODE_UNAVAILABLE;
        auto *hw = reinterpret_cast<AVHWFramesContext *>(source->gpu->hw_frames_ctx->data);
        auto *lease = video_lease(hw->device_ctx);
        auto output=std::make_shared<Frame>();
        output->gpu=av_frame_alloc();
        if(!output->gpu)return MINE_DECODE_FAILED;
        auto slot=pool->acquire(lease,nullptr,width,height);
        if(!slot) {
            if(tracing())std::fprintf(stderr,"NVENC origin buffer or CUDA import unavailable\n");
            return MINE_DECODE_UNAVAILABLE;
        }
        uint8_t black = source->gpu->color_range == AVCOL_RANGE_JPEG ? 0 : 16;
        int wrote = mine_gfx_video_buffer_write(slot->vk, &picture, r.sx, r.sy, r.dx, r.dy, r.sw,
                                                r.sh, black);
        if (!wrote) {
            copiedPlanes += 2;
            if (r.dx || r.dy || r.sw != width || r.sh != height)
                clearedPlanes += 2;
        }
        if (wrote || !slot->waitReady()) {
            if (tracing())
                std::fprintf(stderr, "NVENC region Vulkan=%d CUDA ready=%s\n", wrote,
                             wrote ? "skipped" : "unavailable");
            slot->failed = true;
            slot->busy = false;
            return MINE_DECODE_UNAVAILABLE;
        }
        if(!video_cuda::setFrame(*output->gpu,encoderFrames,slot,width,height)||
           av_frame_copy_props(output->gpu,source->gpu)<0)
            return MINE_DECODE_FAILED;
        output->layoutWidth = width;
        output->layoutHeight = height;
        output->cpuFormat = format;
        output->pixelFormat = source->pixelFormat;
        const unsigned row=width*(format==AV_PIX_FMT_P010LE?2:1);
        output->cpuStride[0] = output->cpuStride[1] = (row+63)&~63;
        output->renderMajor = source->renderMajor;
        output->renderMinor = source->renderMinor;
        uintptr_t key = nextFrame.fetch_add(1);
        {
            std::lock_guard guard(framesMutex);
            frames.emplace(key, output);
        }
        fill_image(*output, key, image);
        return MINE_DECODE_OK;
    }
};
