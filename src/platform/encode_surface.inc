// SPDX-License-Identifier: MIT
// Import a packed Metal render target on the same VA device. VideoProc writes
// encoder-owned NV12 surfaces; neither the source nor the destination is mapped.

struct EncodeSurfaceRead {
    std::shared_ptr<mine_gfx_command> command;
    mine_gfx_dmabuf image{};
    bool acquired=false,released=false;

    bool acquire() {
        image.struct_size=sizeof(image);
        acquired=!mine_gfx_command_export_dmabuf(command.get(),&image,nullptr,0);
        return acquired;
    }

    bool wait() const {
        if(image.sync_fd<0)return true;
        pollfd event{image.sync_fd,POLLIN,0};
        int result;
        do { result=poll(&event,1,5000); } while(result<0&&errno==EINTR);
        return result==1&&event.revents==POLLIN;
    }

    bool idle() const {
        pollfd state{image.fds[0],POLLOUT,0};
        return poll(&state,1,0)==1 && state.revents==POLLOUT;
    }

    bool publishReadFence() {
        // The caller held the Metal lease and observed an idle reservation before
        // vaBeginPicture. A newly pending shared fence belongs to the submitted read.
        pollfd writers{image.fds[0],POLLIN,0};
        if(poll(&writers,1,0)!=1 || writers.revents!=POLLIN)return false;
        dma_buf_export_sync_file read{DMA_BUF_SYNC_WRITE,-1};
        if(ioctl(image.fds[0],DMA_BUF_IOCTL_EXPORT_SYNC_FILE,&read)<0)return false;
        pollfd state{read.fd,POLLIN,0};
        if(poll(&state,1,0)==0 && !mine_gfx_command_release_dmabuf(command.get(),read.fd,nullptr,0)) {
            released=true; // gfx owns the sync_file and waits before the next writer.
            return true;
        }
        close(read.fd);
        return false;
    }

    ~EncodeSurfaceRead() {
        if(!acquired)return;
        if(!released)mine_gfx_command_release_dmabuf(command.get(),-1,nullptr,0);
        for(int fd:image.fds)if(fd>=0)close(fd);
        if(image.sync_fd>=0)close(image.sync_fd);
    }
};

// Retire the imported input with the VA output frame, including encoder errors
// and early frame disposal. Keep the original pool reference through retirement.
struct VAConversionInput {
    VADisplay display;
    VASurfaceID input,output;
    AVBufferRef *poolSurface,*frames;
    static void release(void *opaque,uint8_t *) {
        std::unique_ptr<VAConversionInput> read(static_cast<VAConversionInput *>(opaque));
        VASurfaceStatus state{};
        if(vaQuerySurfaceStatus(read->display,read->output,&state)!=VA_STATUS_SUCCESS || state!=VASurfaceReady)
            vaSyncSurface(read->display,read->output);
        vaDestroySurfaces(read->display,&read->input,1);
        av_buffer_unref(&read->poolSurface);
        av_buffer_unref(&read->frames);
    }
    static bool retain(AVFrame &frame,VADisplay display,VASurfaceID input,VASurfaceID output) {
        auto *surface=frame.buf[0];
        if(!surface)return false;
        auto read=std::unique_ptr<VAConversionInput>(new(std::nothrow) VAConversionInput{display,input,output,surface,nullptr});
        if(!read || !(read->frames=av_buffer_ref(frame.hw_frames_ctx)))return false;
        auto *held=av_buffer_create(surface->data,surface->size,release,read.get(),
                                    av_buffer_is_writable(surface)?0:AV_BUFFER_FLAG_READONLY);
        if(!held) { av_buffer_unref(&read->frames); return false; }
        read.release();
        frame.buf[0]=held;
        return true;
    }
};

struct VASurfaceEncoder {
    AVBufferRef *frames=nullptr;
    VADisplay display=nullptr;
    VAConfigID config=VA_INVALID_ID;
    VAContextID context=VA_INVALID_ID;
    uint32_t renderMajor=0,renderMinor=0;
    std::string devicePath;
    const std::string &path() const { return devicePath; }

    void close() {
        if(context!=VA_INVALID_ID)vaDestroyContext(display,context);
        if(config!=VA_INVALID_ID)vaDestroyConfig(display,config);
        context=config=VA_INVALID_ID;
        av_buffer_unref(&frames);
        display=nullptr;
        devicePath.clear();
    }
    ~VASurfaceEncoder(){close();}

    bool initializeProcessor(uint32_t major,uint32_t minor,const mine_encode_config &options) {
        auto *pool=reinterpret_cast<AVHWFramesContext *>(frames->data);
        display=static_cast<AVVAAPIDeviceContext *>(pool->device_ctx->hwctx)->display;
        VAConfigAttrib format{VAConfigAttribRTFormat,VA_RT_FORMAT_YUV420};
        if(vaCreateConfig(display,VAProfileNone,VAEntrypointVideoProc,&format,1,&config)!=VA_STATUS_SUCCESS||
           vaCreateContext(display,config,options.width,options.height,VA_PROGRESSIVE,nullptr,0,&context)!=VA_STATUS_SUCCESS) {
            close();
            return false;
        }
        renderMajor=major;
        renderMinor=minor;
        return true;
    }

    bool initialize(const decode_devices::Device &node,const mine_encode_config &options) {
        AVBufferRef *device=nullptr;
        if(av_hwdevice_ctx_create(&device,AV_HWDEVICE_TYPE_VAAPI,node.path.c_str(),nullptr,0)<0)
            return false;
        frames=av_hwframe_ctx_alloc(device);
        av_buffer_unref(&device);
        if(!frames)return false;
        auto *pool=reinterpret_cast<AVHWFramesContext *>(frames->data);
        pool->format=AV_PIX_FMT_VAAPI;
        pool->sw_format=AV_PIX_FMT_NV12;
        pool->width=int(options.width);
        pool->height=int(options.height);
        if(av_hwframe_ctx_init(frames)<0){close();return false;}
        if(!initializeProcessor(node.device_major,node.device_minor,options))return false;
        devicePath=node.path;
        return true;
    }

    bool supports(const mine_gfx_interop_info &info,const mine_encode_config &options,
                  AVBufferRef *existing,const std::string &path) {
        if(frames&&(!existing||frames->data==existing->data))
            return info.render_major==renderMajor&&info.render_minor==renderMinor;
        close();
        if(existing) {
            uint32_t major=0,minor=0;
            if(!decode_devices::character_device(path,major,minor)||
               info.render_major!=major||info.render_minor!=minor)return false;
            frames=av_buffer_ref(existing);
            if(!frames)return false;
            if(!initializeProcessor(major,minor,options))return false;
            devicePath=path;
            return true;
        }
        const char *requested=std::getenv("MINE_VAAPI_DEVICE");
        if(requested&&*requested) {
            uint32_t major=0,minor=0;
            if(!decode_devices::character_device(requested,major,minor)||
               major!=info.render_major||minor!=info.render_minor)return false;
        }
        for(const auto &node:decode_devices::enumerate())
            if(node.device_major==info.render_major&&node.device_minor==info.render_minor)
                return node.vendor!=0x10de&&initialize(node,options);
        return false;
    }

    int prepare(const std::shared_ptr<mine_gfx_command> &command,const mine_gfx_interop_info &identity,
                const mine_encode_config &options,AVBufferRef *existing,const std::string &devicePath,
                AVFrame **out) {
        EncodeSurfaceRead source{command};
        if(!identity.external||!supports(identity,options,existing,devicePath)||!source.acquire())
            return MINE_ENCODE_UNSUPPORTED;
        auto &image=source.image;
        if(image.width!=options.width||image.height!=options.height||
           image.fourcc!=DRM_FORMAT_ARGB8888||image.plane_count!=1||image.fds[0]<0||
           image.strides[0]<options.width*4)
            return MINE_ENCODE_UNSUPPORTED;
        const off_t bytes=lseek(image.fds[0],0,SEEK_END);
        if(bytes<=0||uint64_t(bytes)>UINT32_MAX||image.offsets[0]>=uint64_t(bytes))
            return MINE_ENCODE_UNSUPPORTED;

        VADRMPRIMESurfaceDescriptor import{};
        import.fourcc=VA_FOURCC_BGRA;
        import.width=image.width;
        import.height=image.height;
        import.num_objects=1;
        import.objects[0]={image.fds[0],uint32_t(bytes),image.modifier};
        import.num_layers=1;
        import.layers[0].drm_format=image.fourcc;
        import.layers[0].num_planes=1;
        import.layers[0].offset[0]=image.offsets[0];
        import.layers[0].pitch[0]=image.strides[0];
        VASurfaceAttrib attrs[2]{};
        attrs[0].type=VASurfaceAttribMemoryType;
        attrs[0].flags=VA_SURFACE_ATTRIB_SETTABLE;
        attrs[0].value.type=VAGenericValueTypeInteger;
        attrs[0].value.value.i=VA_SURFACE_ATTRIB_MEM_TYPE_DRM_PRIME_2;
        attrs[1].type=VASurfaceAttribExternalBufferDescriptor;
        attrs[1].flags=VA_SURFACE_ATTRIB_SETTABLE;
        attrs[1].value.type=VAGenericValueTypePointer;
        attrs[1].value.value.p=&import;
        VASurfaceID input=VA_INVALID_ID;
        if(vaCreateSurfaces(display,VA_RT_FORMAT_RGB32,image.width,image.height,&input,1,attrs,2)!=VA_STATUS_SUCCESS)
            return MINE_ENCODE_UNSUPPORTED;
        if(!source.wait()) {
            vaDestroySurfaces(display,&input,1);
            return MINE_ENCODE_UNSUPPORTED;
        }
        return convert(input,options,out,source.idle()?&source:nullptr);
    }

    int prepareHost(const mine_encode_input &picture,const mine_encode_config &options,
                    AVBufferRef *existing,const std::string &devicePath,AVFrame **out) {
        uint32_t major=0,minor=0;
        decode_devices::character_device(devicePath,major,minor);
        if(existing) {
            if(!frames||frames->data!=existing->data) {
                close();
                frames=av_buffer_ref(existing);
                if(!frames||!initializeProcessor(major,minor,options))return MINE_ENCODE_UNSUPPORTED;
                this->devicePath=devicePath;
            }
        } else {
            if(!major&&!minor)return MINE_ENCODE_UNSUPPORTED;
            if(frames&&this->devicePath!=devicePath)close();
            if(!supports(mine_gfx_interop_info{sizeof(mine_gfx_interop_info),0,major,minor},
                         options,nullptr,devicePath))return MINE_ENCODE_UNSUPPORTED;
        }
        uintptr_t address=reinterpret_cast<uintptr_t>(picture.planes[0]);
        VASurfaceAttribExternalBuffers import{};
        import.pixel_format=VA_FOURCC_BGRA;
        import.width=options.width;
        import.height=options.height;
        import.data_size=picture.allocation_size;
        import.num_planes=1;
        import.pitches[0]=picture.strides[0];
        import.buffers=&address;
        import.num_buffers=1;
        import.flags=VA_SURFACE_EXTBUF_DESC_CACHED;
        VASurfaceAttrib attributes[2]{};
        attributes[0].type=VASurfaceAttribMemoryType;
        attributes[0].flags=VA_SURFACE_ATTRIB_SETTABLE;
        attributes[0].value.type=VAGenericValueTypeInteger;
        attributes[0].value.value.i=VA_SURFACE_ATTRIB_MEM_TYPE_USER_PTR;
        attributes[1].type=VASurfaceAttribExternalBufferDescriptor;
        attributes[1].flags=VA_SURFACE_ATTRIB_SETTABLE;
        attributes[1].value.type=VAGenericValueTypePointer;
        attributes[1].value.value.p=&import;
        VASurfaceID input=VA_INVALID_ID;
        VAStatus status=vaCreateSurfaces(display,VA_RT_FORMAT_RGB32,options.width,options.height,&input,1,attributes,2);
        if(status!=VA_STATUS_SUCCESS) {
            if(std::getenv("MINE_TRACE_VIDEO_ENCODE"))
                std::fprintf(stderr,"mine: VAAPI shared host BGRA import unavailable: %s\n",vaErrorStr(status));
            return MINE_ENCODE_UNSUPPORTED;
        }
        return convert(input,options,out);
    }

    int convert(VASurfaceID input,const mine_encode_config &options,AVFrame **out,EncodeSurfaceRead *source=nullptr) {
        AVFrame *frame=av_frame_alloc();
        if(!frame||av_hwframe_get_buffer(frames,frame,0)<0) {
            av_frame_free(&frame);
            vaDestroySurfaces(display,&input,1);
            return MINE_ENCODE_FAILED;
        }

        VASurfaceID output=static_cast<VASurfaceID>(reinterpret_cast<uintptr_t>(frame->data[3]));
        VAProcPipelineParameterBuffer parameters{};
        parameters.surface=input;
        parameters.filter_flags=VA_FRAME_PICTURE;
        const auto standard=options.color_matrix==1?VAProcColorStandardBT709:
            options.color_matrix==7?VAProcColorStandardSMPTE240M:
            options.color_matrix==9?VAProcColorStandardBT2020:VAProcColorStandardBT601;
        parameters.surface_color_standard=standard;
        parameters.output_color_standard=standard;
        parameters.input_color_properties.color_range=VA_SOURCE_RANGE_FULL;
        parameters.output_color_properties.color_range=options.color_range?VA_SOURCE_RANGE_FULL:VA_SOURCE_RANGE_REDUCED;
        VABufferID buffer=VA_INVALID_ID;
        VAStatus status=vaCreateBuffer(display,context,VAProcPipelineParameterBufferType,sizeof(parameters),1,&parameters,&buffer);
        if(status==VA_STATUS_SUCCESS) {
            status=vaBeginPicture(display,context,output);
            if(status==VA_STATUS_SUCCESS) {
                status=vaRenderPicture(display,context,&buffer,1);
                VAStatus end=vaEndPicture(display,context);
                if(status==VA_STATUS_SUCCESS)status=end;
                if(status==VA_STATUS_SUCCESS && source && source->publishReadFence() &&
                   VAConversionInput::retain(*frame,display,input,output)) {
                    input=VA_INVALID_ID;
                } else {
                    // Borrowed host pixels or drivers without a new read fence
                    // require completion before returning the allocation.
                    VAStatus sync=vaSyncSurface(display,output);
                    if(status==VA_STATUS_SUCCESS)status=sync;
                }
            }
            vaDestroyBuffer(display,buffer);
        }
        if(input!=VA_INVALID_ID)vaDestroySurfaces(display,&input,1);
        if(status!=VA_STATUS_SUCCESS) {
            av_frame_free(&frame);
            if(std::getenv("MINE_TRACE_VIDEO_ENCODE"))
                std::fprintf(stderr,"mine: VAAPI BGRA VideoProc unavailable: %s\n",vaErrorStr(status));
            // A rejected VPP submission may leave its context in an
            // unusable picture state. Keep the encoder's own pool reference.
            close();
            return MINE_ENCODE_UNSUPPORTED;
        }
        *out=frame;
        return MINE_ENCODE_OK;
    }
};

struct CUDASurfaceEncoder {
    AVBufferRef *frames=nullptr,*hostFrames=nullptr;
    video_cuda::CudaPool *pool=nullptr;
    video_cuda::CudaPool *hostPool=nullptr;
    std::shared_ptr<mine_gfx_device> hostGraphics;
    VkDevice device=VK_NULL_HANDLE;
    ~CUDASurfaceEncoder(){
        av_buffer_unref(&frames);
        av_buffer_unref(&hostFrames);
    }

    bool selectDevice(VkDevice physical,const uint8_t uuid[16],const mine_encode_config &options) {
        if(frames&&physical!=device)return false;
        if(!frames) {
            frames=video_cuda::createFrames(uuid,options.width,options.height,pool);
            if(!frames)return false;
            device=physical;
        }
        return true;
    }

    int prepare(mine_gfx_command *source,const mine_encode_input *host,
                const mine_encode_config &options,AVFrame **out) {
        auto *slots=host?hostPool:pool;
        AVFrame *frame=av_frame_alloc();
        if(!frame)return MINE_ENCODE_FAILED;
        auto slot=slots->acquire(nullptr,source,options.width,options.height,
                                 host?hostGraphics.get():nullptr);
        if(!slot) {
            av_frame_free(&frame);
            return MINE_ENCODE_UNSUPPORTED;
        }
        char diagnostic[256];
        float kr=.299f,kb=.114f;
        switch(options.color_matrix) {
            case 1: kr=.2126f;kb=.0722f;break;
            case 7: kr=.2122f;kb=.0865f;break;
            case 9: kr=.2627f;kb=.0593f;break;
        }
        const int status=host?
            mine_gfx_video_host_convert(slot->vk,host->planes[0],host->allocation_size,
                                        host->strides[0],kr,kb,options.color_range,diagnostic,sizeof(diagnostic)):
            mine_gfx_video_packed_submit(slot->vk,source,kr,kb,options.color_range,diagnostic,sizeof(diagnostic));
        // The bundled FFmpeg NVENC backend sets its input and output streams
        // to this AVHWFramesContext's CUDA stream via nvEncSetIOCudaStreams.
        if(status||!slot->waitReady(true)) {
            if(std::getenv("MINE_TRACE_VIDEO_ENCODE"))
                std::fprintf(stderr,"mine: %s BGRA NVENC import unavailable: %s\n",
                             host?"host":"Metal",status?diagnostic:"CUDA fence wait failed");
            if(status!=MINE_GFX_UNSUPPORTED)slot->failed=true;
            slot->busy=false;
            av_frame_free(&frame);
            return MINE_ENCODE_UNSUPPORTED;
        }
        if(!video_cuda::setFrame(*frame,host?hostFrames:frames,slot,options.width,options.height)) {
            av_frame_free(&frame);
            return MINE_ENCODE_FAILED;
        }
        *out=frame;
        return MINE_ENCODE_OK;
    }

    int prepare(mine_gfx_command *source,const mine_encode_config &options,AVFrame **out) {
        uint8_t uuid[16];
        VkDevice physical=VK_NULL_HANDLE;
        if(mine_gfx_video_packed_identity(source,&physical,uuid)||!selectDevice(physical,uuid,options))
            return MINE_ENCODE_UNSUPPORTED;
        return prepare(source,nullptr,options,out);
    }

    int prepareHost(const mine_encode_input &picture,const mine_encode_config &options,AVFrame **out) {
        if(!hostGraphics) {
            mine_gfx_adapter adapters[16]{};
            size_t count=0;
            if(mine_gfx_device_list(0x10de,adapters,16,&count,nullptr,0))
                return MINE_ENCODE_UNSUPPORTED;
            for(size_t i=0;i<std::min(count,size_t(16));i++) {
                auto candidate=metal_encode_graphics_device(adapters[i].uuid);
                if(candidate && !mine_gfx_video_host_supported(candidate.get()) &&
                   (hostFrames=video_cuda::createFrames(adapters[i].uuid,options.width,options.height,hostPool))) {
                    hostGraphics=std::move(candidate);
                    break;
                }
            }
            if(!hostGraphics)return MINE_ENCODE_UNSUPPORTED;
        }
        return prepare(nullptr,&picture,options,out);
    }
};
