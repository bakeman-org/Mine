// SPDX-License-Identifier: MIT -- AVVulkanDeviceContext on the exact Metal device.
struct DecodeVideo {
    std::shared_ptr<mine_gfx_device> graphics;
    std::unique_ptr<mine_gfx_video_device,decltype(&mine_gfx_video_device_release)>
        lease{nullptr,mine_gfx_video_device_release};
    bool distinctOutput=false;
    uint32_t renderMajor=0,renderMinor=0;
};

class VideoFramesLock {
    mine_gfx_video_device *lease;
public:
    explicit VideoFramesLock(const std::shared_ptr<DecodeVideo> &video):lease(video?video->lease.get():nullptr) {
        if (lease) mine_gfx_video_frames_lock(lease);
    }
    ~VideoFramesLock() { if (lease) mine_gfx_video_frames_unlock(lease); }
    VideoFramesLock(const VideoFramesLock &)=delete;
    VideoFramesLock &operator=(const VideoFramesLock &)=delete;
};

mine_gfx_video_device *video_lease(AVHWDeviceContext *ctx) {
    return (*static_cast<std::shared_ptr<DecodeVideo> *>(ctx->user_opaque))->lease.get();
}

bool video_query_output(mine_gfx_video_device *lease,VkVideoCodecOperationFlagBitsKHR operation,
                        uint8_t profile,uint8_t bitDepth,uint32_t width,uint32_t height,
                        mine_gfx_video_output_caps &caps) {
    caps={};
    char diagnostic[256]{};
    const int status=lease?mine_gfx_video_query_codec_output_depth(lease,operation,profile,bitDepth,
        width,height,&caps,diagnostic,sizeof(diagnostic)):-1;
    if(status&&std::getenv("MINE_TRACE_CGL"))
        std::fprintf(stderr,"mine: Vulkan Video profile %u depth %u unavailable: %s\n",
                     unsigned(profile),unsigned(bitDepth),diagnostic);
    return !status &&
        (caps.flags&(MINE_GFX_VIDEO_OUTPUT_COINCIDE|MINE_GFX_VIDEO_OUTPUT_DISTINCT_EXPORT));
}

template<class T,class=void>
struct HasPreferDistinct : std::false_type {};
template<class T>
struct HasPreferDistinct<T,std::void_t<decltype(&T::prefer_distinct_output)>> : std::true_type {};
template<class T>
void set_prefer_distinct_output(T *vk,int value) {
    if constexpr (HasPreferDistinct<T>::value)
        vk->prefer_distinct_output=value;
}

AVBufferRef *make_video_device(std::shared_ptr<DecodeVideo> &video,std::shared_ptr<mine_gfx_device> graphics,
                               VkVideoCodecOperationFlagBitsKHR operation,
                               uint8_t profile,uint8_t bitDepth,uint32_t width,uint32_t height) {
    auto client=std::make_shared<DecodeVideo>();
    // Reuse the exact device validated by a cold CGL probe. Other output
    // paths still discover a video-capable device using the normal policy.
    client->graphics=graphics?std::move(graphics):metal_video_graphics_device();
    if (!client->graphics) return nullptr;
    mine_gfx_video_device *lease=nullptr;
    if (mine_gfx_video_device_acquire(client->graphics.get(),&lease,nullptr,0)) return nullptr;
    client->lease.reset(lease);
    mine_gfx_video_output_caps caps{};
    if (!video_query_output(lease,operation,profile,bitDepth,width,height,caps)) return nullptr;
    // Exportable DISTINCT LINEAR is preferred when the device supports it.
    // Otherwise graphics samples the coincident decode image itself.
    client->distinctOutput=(caps.flags&MINE_GFX_VIDEO_OUTPUT_DISTINCT_EXPORT)!=0;
    client->renderMajor=caps.render_major;
    client->renderMinor=caps.render_minor;
    const auto &gfx=*mine_gfx_video_device_context(lease);
    AVBufferRef *device=av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_VULKAN);
    if (!device) return nullptr;
    auto *av=reinterpret_cast<AVHWDeviceContext *>(device->data);
    auto *vk=static_cast<AVVulkanDeviceContext *>(av->hwctx);
    auto *owner=new(std::nothrow) std::shared_ptr<DecodeVideo>(client);
    if (!owner) { av_buffer_unref(&device); return nullptr; }
    av->user_opaque=owner;
    av->free=[](AVHWDeviceContext *ctx){delete static_cast<std::shared_ptr<DecodeVideo> *>(ctx->user_opaque);};
    vk->get_proc_addr=gfx.get_instance_proc_addr;
    vk->inst=gfx.instance;vk->phys_dev=gfx.physical;vk->act_dev=gfx.device;
    vk->device_features=gfx.enabled_features;
    vk->enabled_inst_extensions=gfx.instance_extensions;
    vk->nb_enabled_inst_extensions=gfx.instance_extension_count;
    vk->enabled_dev_extensions=gfx.device_extensions;
    vk->nb_enabled_dev_extensions=gfx.device_extension_count;
    set_prefer_distinct_output(vk,client->distinctOutput?1:0);
    vk->lock_queue=[](AVHWDeviceContext *ctx,uint32_t family,uint32_t){mine_gfx_video_queue_lock(video_lease(ctx),family);};
    vk->unlock_queue=[](AVHWDeviceContext *ctx,uint32_t family,uint32_t){mine_gfx_video_queue_unlock(video_lease(ctx),family);};
    vk->qf[0]={int(gfx.graphics_family),1,VkQueueFlagBits(gfx.graphics_flags),
               gfx.graphics_family==gfx.decode_family?VkVideoCodecOperationFlagBitsKHR(gfx.decode_operations):VkVideoCodecOperationFlagBitsKHR(0)};
    vk->nb_qf=1;
    if (gfx.graphics_family!=gfx.decode_family) {
        vk->qf[1]={int(gfx.decode_family),1,VkQueueFlagBits(gfx.decode_flags),VkVideoCodecOperationFlagBitsKHR(gfx.decode_operations)};
        vk->nb_qf=2;
    }
#if FF_API_VULKAN_FIXED_QUEUES
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
    vk->queue_family_index=vk->queue_family_comp_index=vk->queue_family_tx_index=int(gfx.graphics_family);
    vk->nb_graphics_queues=vk->nb_comp_queues=vk->nb_tx_queues=1;
    vk->queue_family_decode_index=int(gfx.decode_family);vk->nb_decode_queues=1;
    vk->queue_family_encode_index=-1;
#pragma GCC diagnostic pop
#endif
    VideoFramesLock guard(client);
    if (av_hwdevice_ctx_init(device)<0) { av_buffer_unref(&device); return nullptr; }
    if (std::getenv("MINE_TRACE_CGL")) {
        auto info=mine_gfx_device_info(client->graphics.get());
        const char *codec=operation==VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR?"AV1":
                          operation==VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR?"HEVC":"H.264";
        std::fprintf(stderr,"mine: VideoToolbox session decodes %s with Vulkan Video on %s (render node %u:%u, %s output)\n",
            codec,info.name,caps.render_major,caps.render_minor,
            client->distinctOutput?"distinct exportable LINEAR":"coincident decode image");
    }
    video=std::move(client);
    return device;
}
