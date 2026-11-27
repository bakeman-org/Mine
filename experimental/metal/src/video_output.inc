// SPDX-License-Identifier: MIT -- DISTINCT output query/export; DPB stays OPTIMAL.
static bool videoFormatList(Device &d,const VkVideoProfileInfoKHR &info,VkImageUsageFlags usage,
                            std::vector<VkVideoFormatPropertiesKHR> &out) {
    auto formats=reinterpret_cast<PFN_vkGetPhysicalDeviceVideoFormatPropertiesKHR>(
        vkGetInstanceProcAddr(d.instance,"vkGetPhysicalDeviceVideoFormatPropertiesKHR"));
    if(!formats)return false;
    VkVideoProfileListInfoKHR profiles{VK_STRUCTURE_TYPE_VIDEO_PROFILE_LIST_INFO_KHR,nullptr,1,&info};
    VkPhysicalDeviceVideoFormatInfoKHR query{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VIDEO_FORMAT_INFO_KHR};
    query.pNext=&profiles;query.imageUsage=usage;
    uint32_t count=0;
    if(formats(d.physical,&query,&count,nullptr)!=VK_SUCCESS||!count)return false;
    out.assign(count,{});
    for(auto &choice:out)choice.sType=VK_STRUCTURE_TYPE_VIDEO_FORMAT_PROPERTIES_KHR;
    return formats(d.physical,&query,&count,out.data())==VK_SUCCESS;
}
static bool videoFormatHas(const std::vector<VkVideoFormatPropertiesKHR> &choices,VkFormat format,VkImageTiling tiling,
                           VkImageUsageFlags usage,VkImageCreateFlags flags=0) {
    for(const auto &choice:choices) {
        if(choice.format==format && choice.imageType==VK_IMAGE_TYPE_2D &&
           choice.imageTiling==tiling && (choice.imageUsageFlags&usage)==usage &&
           (choice.imageCreateFlags&flags)==flags)
            return true;
    }
    return false;
}
static bool videoOutputExportable(Device &d,const VkVideoProfileInfoKHR &info,VkFormat format,
                                  VkImageTiling tiling,uint32_t width,uint32_t height) {
    // Video images always carry VkVideoProfileListInfoKHR. That pNext chain
    // forbids DRM-modifier tiling (VUID-VkImageCreateInfo-pNext-06811), so a
    // modifier-tiled DPB or OUTPUT is never allocated. NVIDIA DPB stays
    // OPTIMAL. LINEAR is the only exportable DISTINCT destination the spec
    // allows on this chain.
    if(tiling==VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT)return false;
    if(!d.getMemoryFd)return false;
    VkVideoProfileListInfoKHR profiles{VK_STRUCTURE_TYPE_VIDEO_PROFILE_LIST_INFO_KHR,nullptr,1,&info};
    VkPhysicalDeviceExternalImageFormatInfo external{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_IMAGE_FORMAT_INFO};
    external.pNext=&profiles;external.handleType=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
    VkPhysicalDeviceImageFormatInfo2 query{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2};
    query.pNext=&external;query.format=format;query.type=VK_IMAGE_TYPE_2D;
    query.tiling=tiling;
    query.usage=VK_IMAGE_USAGE_VIDEO_DECODE_DST_BIT_KHR|VK_IMAGE_USAGE_SAMPLED_BIT|VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
    query.flags=VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT|VK_IMAGE_CREATE_EXTENDED_USAGE_BIT;
    VkExternalImageFormatProperties ext{VK_STRUCTURE_TYPE_EXTERNAL_IMAGE_FORMAT_PROPERTIES};
    VkImageFormatProperties2 props{VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2,&ext};
    if(vkGetPhysicalDeviceImageFormatProperties2(d.physical,&query,&props)!=VK_SUCCESS)return false;
    return (ext.externalMemoryProperties.externalMemoryFeatures&VK_EXTERNAL_MEMORY_FEATURE_EXPORTABLE_BIT) &&
           width<=props.imageFormatProperties.maxExtent.width && height<=props.imageFormatProperties.maxExtent.height;
}
extern "C" int mine_gfx_video_query_codec_output_depth(mine_gfx_video_device *lease,
        VkVideoCodecOperationFlagBitsKHR operation,uint8_t profile,uint8_t bitDepth,uint32_t width,uint32_t height,
        mine_gfx_video_output_caps *out,char *diag,size_t cap) {
    if(out)std::memset(out,0,sizeof(*out));
    return guarded(diag,cap,[&] {
        need(lease&&out&&bool(width)==bool(height),"invalid video output capability query");
        auto d=lease->owner;
        if(!(d->video.operations&operation))
            throw Error(MINE_GFX_UNSUPPORTED,"selected decode queue does not support this codec");
        auto capabilities=reinterpret_cast<PFN_vkGetPhysicalDeviceVideoCapabilitiesKHR>(
            vkGetInstanceProcAddr(d->instance,"vkGetPhysicalDeviceVideoCapabilitiesKHR"));
        need(capabilities,"vkGetPhysicalDeviceVideoCapabilitiesKHR unavailable");
        VkVideoDecodeH264ProfileInfoKHR h264{VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_PROFILE_INFO_KHR};
        VkVideoDecodeH265ProfileInfoKHR h265{VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_PROFILE_INFO_KHR};
        VkVideoDecodeAV1ProfileInfoKHR av1{VK_STRUCTURE_TYPE_VIDEO_DECODE_AV1_PROFILE_INFO_KHR};
        VkVideoDecodeH264CapabilitiesKHR h264Caps{VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_CAPABILITIES_KHR};
        VkVideoDecodeH265CapabilitiesKHR h265Caps{VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_CAPABILITIES_KHR};
        VkVideoDecodeAV1CapabilitiesKHR av1Caps{VK_STRUCTURE_TYPE_VIDEO_DECODE_AV1_CAPABILITIES_KHR};
        VkVideoProfileInfoKHR info{VK_STRUCTURE_TYPE_VIDEO_PROFILE_INFO_KHR};
        info.videoCodecOperation=operation;
        info.chromaSubsampling=VK_VIDEO_CHROMA_SUBSAMPLING_420_BIT_KHR;
        info.lumaBitDepth=info.chromaBitDepth=VK_VIDEO_COMPONENT_BIT_DEPTH_8_BIT_KHR;
        VkFormat format=VK_FORMAT_G8_B8R8_2PLANE_420_UNORM;
        VkVideoDecodeCapabilitiesKHR decodeCaps{VK_STRUCTURE_TYPE_VIDEO_DECODE_CAPABILITIES_KHR};
        if(bitDepth==10) {
            info.lumaBitDepth=info.chromaBitDepth=VK_VIDEO_COMPONENT_BIT_DEPTH_10_BIT_KHR;
            format=VK_FORMAT_G10X6_B10X6R10X6_2PLANE_420_UNORM_3PACK16;
        }
        if(operation==VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR) {
            need(bitDepth==8&&(profile==66||profile==77||profile==100),"unsupported H.264 profile");
            h264.stdProfileIdc=static_cast<StdVideoH264ProfileIdc>(profile);
            h264.pictureLayout=VK_VIDEO_DECODE_H264_PICTURE_LAYOUT_PROGRESSIVE_KHR;
            info.pNext=&h264;decodeCaps.pNext=&h264Caps;
        } else if(operation==VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR) {
            need((profile==STD_VIDEO_H265_PROFILE_IDC_MAIN && bitDepth==8) ||
                 (profile==STD_VIDEO_H265_PROFILE_IDC_MAIN_10 && (bitDepth==8 || bitDepth==10)),
                 "unsupported HEVC profile or depth");
            h265.stdProfileIdc=static_cast<StdVideoH265ProfileIdc>(profile);
            info.pNext=&h265;decodeCaps.pNext=&h265Caps;
        } else if(operation==VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR) {
            need(profile==STD_VIDEO_AV1_PROFILE_MAIN && (bitDepth==8 || bitDepth==10),
                 "unsupported AV1 profile or depth");
            av1.stdProfile=STD_VIDEO_AV1_PROFILE_MAIN;
            av1.filmGrainSupport=VK_TRUE;
            info.pNext=&av1;decodeCaps.pNext=&av1Caps;
        } else {
            throw Error(MINE_GFX_UNSUPPORTED,"unsupported video codec operation");
        }
        VkVideoCapabilitiesKHR caps{VK_STRUCTURE_TYPE_VIDEO_CAPABILITIES_KHR,&decodeCaps};
        if(capabilities(d->physical,&info,&caps)!=VK_SUCCESS)
            throw Error(MINE_GFX_UNSUPPORTED,"Vulkan Video profile is not supported");
        if(!width) {
            width=caps.minCodedExtent.width;
            height=caps.minCodedExtent.height;
        }
        if(!caps.maxDpbSlots||caps.maxDpbSlots>24||
           width<caps.minCodedExtent.width||height<caps.minCodedExtent.height||
           width>caps.maxCodedExtent.width||height>caps.maxCodedExtent.height)
            throw Error(MINE_GFX_UNSUPPORTED,"coded extent or DPB slot count is outside the video profile");
        constexpr auto coincideUsage=VK_IMAGE_USAGE_VIDEO_DECODE_DST_BIT_KHR|VK_IMAGE_USAGE_VIDEO_DECODE_DPB_BIT_KHR|
                                     VK_IMAGE_USAGE_SAMPLED_BIT|VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
        constexpr auto flags=VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT|VK_IMAGE_CREATE_EXTENDED_USAGE_BIT;
        mine_gfx_video_output_caps result{};
        if(d->drm.hasRender){result.render_major=uint32_t(d->drm.renderMajor);result.render_minor=uint32_t(d->drm.renderMinor);}
        if((decodeCaps.flags&VK_VIDEO_DECODE_CAPABILITY_DPB_AND_OUTPUT_COINCIDE_BIT_KHR) &&
           !(caps.flags&VK_VIDEO_CAPABILITY_SEPARATE_REFERENCE_IMAGES_BIT_KHR)) {
            std::vector<VkVideoFormatPropertiesKHR> coincide;
            if(videoFormatList(*d,info,coincideUsage,coincide) &&
               videoFormatHas(coincide,format,VK_IMAGE_TILING_OPTIMAL,coincideUsage,flags))
                result.flags|=MINE_GFX_VIDEO_OUTPUT_COINCIDE;
        }
        if(decodeCaps.flags&VK_VIDEO_DECODE_CAPABILITY_DPB_AND_OUTPUT_DISTINCT_BIT_KHR) {
            std::vector<VkVideoFormatPropertiesKHR> dpb,dst;
            const auto dpbUsage=VkImageUsageFlags(VK_IMAGE_USAGE_VIDEO_DECODE_DPB_BIT_KHR);
            const auto dstUsage=VkImageUsageFlags(VK_IMAGE_USAGE_VIDEO_DECODE_DST_BIT_KHR|VK_IMAGE_USAGE_SAMPLED_BIT|
                                                  VK_IMAGE_USAGE_TRANSFER_SRC_BIT);
            const auto dstSample=VkImageUsageFlags(VK_IMAGE_USAGE_VIDEO_DECODE_DST_BIT_KHR|VK_IMAGE_USAGE_SAMPLED_BIT);
            bool linear=videoFormatList(*d,info,dstUsage,dst) && videoFormatHas(dst,format,VK_IMAGE_TILING_LINEAR,dstUsage) &&
                        videoOutputExportable(*d,info,format,VK_IMAGE_TILING_LINEAR,width,height);
            if(!linear && format==VK_FORMAT_G8_B8R8_2PLANE_420_UNORM) {
                dst.clear();
                linear=videoFormatList(*d,info,dstSample,dst) && videoFormatHas(dst,format,VK_IMAGE_TILING_LINEAR,dstSample) &&
                       videoOutputExportable(*d,info,format,VK_IMAGE_TILING_LINEAR,width,height);
            }
            if(videoFormatList(*d,info,dpbUsage,dpb) && videoFormatHas(dpb,format,VK_IMAGE_TILING_OPTIMAL,dpbUsage) && linear) {
                result.flags|=MINE_GFX_VIDEO_OUTPUT_DISTINCT_EXPORT;
                result.output_tiling=uint32_t(VK_IMAGE_TILING_LINEAR);
                result.output_modifier=uint64_t(DRM_FORMAT_MOD_LINEAR);
            }
        }
        *out=result;
    });
}
extern "C" int mine_gfx_video_query_codec_output(mine_gfx_video_device *lease,
        VkVideoCodecOperationFlagBitsKHR operation,uint8_t profile,uint32_t width,uint32_t height,
        mine_gfx_video_output_caps *out,char *diag,size_t cap) {
    const uint8_t bitDepth=operation==VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR &&
                           profile==STD_VIDEO_H265_PROFILE_IDC_MAIN_10?10:8;
    return mine_gfx_video_query_codec_output_depth(lease,operation,profile,bitDepth,width,height,out,diag,cap);
}
extern "C" int mine_gfx_video_query_output(mine_gfx_video_device *lease,uint8_t profile,uint32_t width,uint32_t height,
                                           mine_gfx_video_output_caps *out,char *diag,size_t cap) {
    if(!width||!height) {
        if(out)std::memset(out,0,sizeof(*out));
        return guarded(diag,cap,[&]{need(false,"invalid video output capability query");});
    }
    return mine_gfx_video_query_codec_output(lease,VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR,
                                            profile,width,height,out,diag,cap);
}
extern "C" int mine_gfx_video_output_export(mine_gfx_device *handle,const mine_gfx_video_frame *frame,
                                            mine_gfx_video_dma_buf planes[2],char *diag,size_t cap) {
    if(planes)std::memset(planes,0,sizeof(mine_gfx_video_dma_buf)*2);
    return guarded(diag,cap,[&] {
        need(handle&&frame&&planes&&frame->image&&frame->memory&&frame->memory_size&&frame->width&&frame->height&&
             frame->device==handle->object->device,"invalid distinct video output export");
        auto d=handle->object;
        need(d->getMemoryFd&&d->drm.hasRender,"dma-buf export of decoded output is unavailable");
        // OPTIMAL video images have no importer-visible DRM plane layout. DRM
        // modifier tiling cannot be used on the video profile chain
        // (VUID-VkImageCreateInfo-pNext-06811). Only LINEAR DISTINCT output is exported.
        if(frame->tiling!=VK_IMAGE_TILING_LINEAR)
            throw Error(MINE_GFX_UNSUPPORTED,"decoded output tiling is not dma-buf exportable");
        VkMemoryGetFdInfoKHR info{VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR};
        info.memory=frame->memory;info.handleType=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
        int fd=-1;
        vkcheck(d->getMemoryFd(d->device,&info,&fd),"vkGetMemoryFdKHR(decoded LINEAR output)");
        struct Guard{int fd;bool keep=false;~Guard(){if(fd>=0&&!keep)close(fd);}} guard{fd};
        auto fill=[&](uint32_t plane) {
            uint32_t width=plane?(frame->width+1)/2:frame->width;
            uint32_t height=plane?(frame->height+1)/2:frame->height;
            VkImageSubresource sub{VkImageAspectFlags(plane?VK_IMAGE_ASPECT_PLANE_1_BIT:VK_IMAGE_ASPECT_PLANE_0_BIT),
                                   0,frame->layer};
            VkSubresourceLayout layout{};
            vkGetImageSubresourceLayout(d->device,frame->image,&sub,&layout);
            need(layout.offset<frame->memory_size&&layout.rowPitch&&layout.rowPitch<=UINT32_MAX&&
                 layout.offset<=UINT32_MAX,"invalid LINEAR NV12 plane layout");
            auto &view=planes[plane];
            view.width=width;view.height=height;view.format=plane?30u:10u;
            view.render_major=uint32_t(d->drm.renderMajor);view.render_minor=uint32_t(d->drm.renderMinor);
            view.memory_plane_count=1;view.fd=fd;view.modifier=uint64_t(DRM_FORMAT_MOD_LINEAR);
            view.object_size=frame->memory_size;view.offsets[0]=uint32_t(layout.offset);view.strides[0]=uint32_t(layout.rowPitch);
        };
        fill(0);fill(1);
        guard.keep=true;
    });
}
