// SPDX-License-Identifier: MIT
// libva VideoProc renders an NV12 source into the surface pool shared with the encoder.

struct VAComposition {
    std::shared_ptr<SharedVADevice> device;
    AVBufferRef *pool=nullptr;
    VADisplay display=nullptr;
    VAConfigID config=VA_INVALID_ID;
    VAContextID context=VA_INVALID_ID;
    uint32_t width=0,height=0;
    ~VAComposition() {
        if(context!=VA_INVALID_ID)vaDestroyContext(display,context);
        if(config!=VA_INVALID_ID)vaDestroyConfig(display,config);
        av_buffer_unref(&pool);
    }
    bool initialize(const std::shared_ptr<Frame> &source,uint32_t w,uint32_t h) {
        auto *input=reinterpret_cast<AVHWFramesContext *>(source->gpu->hw_frames_ctx->data);
        device=source->vaDevice;
        if(!device || input->sw_format!=AV_PIX_FMT_NV12)return false;
        auto *ctx=reinterpret_cast<AVHWDeviceContext *>(device->reference->data);
        display=static_cast<AVVAAPIDeviceContext *>(ctx->hwctx)->display;
        VAConfigAttrib format{VAConfigAttribRTFormat,0};
        if(vaGetConfigAttributes(display,VAProfileNone,VAEntrypointVideoProc,&format,1)!=VA_STATUS_SUCCESS ||
           format.value==VA_ATTRIB_NOT_SUPPORTED || !(format.value&VA_RT_FORMAT_YUV420))return false;
        format.value=VA_RT_FORMAT_YUV420;
        if(vaCreateConfig(display,VAProfileNone,VAEntrypointVideoProc,&format,1,&config)!=VA_STATUS_SUCCESS)return false;
        pool=av_hwframe_ctx_alloc(device->reference);if(!pool)return false;
        auto *out=reinterpret_cast<AVHWFramesContext *>(pool->data);
        out->format=AV_PIX_FMT_VAAPI;out->sw_format=AV_PIX_FMT_NV12;out->width=w;out->height=h;
        if(av_hwframe_ctx_init(pool)<0)return false;
        if(vaCreateContext(display,config,w,h,VA_PROGRESSIVE,nullptr,0,&context)!=VA_STATUS_SUCCESS)return false;
        width=w;height=h;return true;
    }
    int render(const std::shared_ptr<Frame> &source,const mine_asset_video_region &r,mine_decode_image *image) {
        const auto *input=source->gpu;
        if(!input || input->format!=AV_PIX_FMT_VAAPI || source->vaDevice!=device || source->writableCPU ||
           r.sx<0 || r.sy<0 || !r.sw || !r.sh || uint64_t(r.sx)+r.sw>static_cast<unsigned>(input->width) ||
           uint64_t(r.sy)+r.sh>static_cast<unsigned>(input->height) || r.dx<0 || r.dy<0 || !r.dw || !r.dh ||
           uint64_t(r.dx)+r.dw>width || uint64_t(r.dy)+r.dh>height)return MINE_DECODE_UNAVAILABLE;
        auto output=std::make_shared<Frame>();output->vaDevice=device;output->gpu=av_frame_alloc();
        if(!output->gpu || av_hwframe_get_buffer(pool,output->gpu,0)<0)return MINE_DECODE_FAILED;
        VASurfaceID inputID=static_cast<VASurfaceID>(reinterpret_cast<uintptr_t>(input->data[3]));
        VASurfaceID outputID=static_cast<VASurfaceID>(reinterpret_cast<uintptr_t>(output->gpu->data[3]));
        VARectangle crop{static_cast<int16_t>(r.sx),static_cast<int16_t>(r.sy),static_cast<uint16_t>(r.sw),static_cast<uint16_t>(r.sh)};
        VARectangle target{static_cast<int16_t>(r.dx),static_cast<int16_t>(r.dy),static_cast<uint16_t>(r.dw),static_cast<uint16_t>(r.dh)};
        VAProcPipelineParameterBuffer params{};
        params.surface=inputID;params.surface_region=&crop;params.output_region=&target;
        params.output_background_color=0xff000000;params.filter_flags=VA_FRAME_PICTURE|VA_FILTER_INTERPOLATION_BILINEAR;
        VAProcColorStandardType color=input->colorspace==AVCOL_SPC_BT709?VAProcColorStandardBT709:
            input->colorspace==AVCOL_SPC_BT2020_NCL?VAProcColorStandardBT2020:VAProcColorStandardBT601;
        params.surface_color_standard=params.output_color_standard=color;
        VABufferID buffer=VA_INVALID_ID;
        if(vaCreateBuffer(display,context,VAProcPipelineParameterBufferType,sizeof(params),1,&params,&buffer)!=VA_STATUS_SUCCESS)return MINE_DECODE_UNAVAILABLE;
        VAStatus status=vaBeginPicture(display,context,outputID);
        if(status==VA_STATUS_SUCCESS){
            status=vaRenderPicture(display,context,&buffer,1);
            VAStatus end=vaEndPicture(display,context);if(status==VA_STATUS_SUCCESS)status=end;
        }
        vaDestroyBuffer(display,buffer);
        if(status!=VA_STATUS_SUCCESS || vaSyncSurface(display,outputID)!=VA_STATUS_SUCCESS)return MINE_DECODE_UNAVAILABLE;
        output->vaReady=true;surfaceSynchronizations++;
        if(av_frame_copy_props(output->gpu,input)<0)return MINE_DECODE_FAILED;
        output->layoutWidth=width;output->layoutHeight=height;output->cpuStride[0]=output->cpuStride[1]=(width+63)&~63;
        output->renderMajor=source->renderMajor;output->renderMinor=source->renderMinor;
        uintptr_t key=nextFrame.fetch_add(1);
        {std::lock_guard guard(framesMutex);frames.emplace(key,output);}
        fill_image(*output,key,image);return MINE_DECODE_OK;
    }
};
