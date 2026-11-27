// SPDX-License-Identifier: MIT
#pragma once

extern "C" {
#include <ffnvcodec/dynlink_cuda.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_cuda.h>
#include <libavutil/frame.h>
}
#include "decode_devices.hpp"
#include <mine_gfx_video.h>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <memory>
#include <new>
#include <unistd.h>
#include <vector>

namespace mine::video_cuda {
struct CudaAPI {
    void *library = nullptr;
    tcuInit *init{};
    tcuDeviceGetCount *count{};
    tcuDeviceGet *device{};
    tcuDeviceGetUuid *uuid{};
    tcuCtxPushCurrent_v2 *push{};
    tcuCtxPopCurrent_v2 *pop{};
    tcuImportExternalMemory *importMemory{};
    tcuExternalMemoryGetMappedBuffer *mapBuffer{};
    tcuMemFree_v2 *freeMemory{};
    tcuDestroyExternalMemory *destroyMemory{};
    tcuImportExternalSemaphore *importSemaphore{};
    tcuDestroyExternalSemaphore *destroySemaphore{};
    tcuWaitExternalSemaphoresAsync *wait{};
    tcuSignalExternalSemaphoresAsync *signal{};
    tcuStreamSynchronize *sync{};
    bool load() {
        library = dlopen("libcuda.so.1", RTLD_NOW | RTLD_LOCAL);
        if (!library)
            return false;
#define GPU_FUNCTION(member, name)                                                                 \
    member = reinterpret_cast<decltype(member)>(dlsym(library, name));                             \
    if (!member)                                                                                   \
    return false
        GPU_FUNCTION(init, "cuInit");
        GPU_FUNCTION(count, "cuDeviceGetCount");
        GPU_FUNCTION(device, "cuDeviceGet");
        GPU_FUNCTION(uuid, "cuDeviceGetUuid");
        GPU_FUNCTION(push, "cuCtxPushCurrent_v2");
        GPU_FUNCTION(pop, "cuCtxPopCurrent_v2");
        GPU_FUNCTION(importMemory, "cuImportExternalMemory");
        GPU_FUNCTION(mapBuffer, "cuExternalMemoryGetMappedBuffer");
        GPU_FUNCTION(freeMemory, "cuMemFree_v2");
        GPU_FUNCTION(destroyMemory, "cuDestroyExternalMemory");
        GPU_FUNCTION(importSemaphore, "cuImportExternalSemaphore");
        GPU_FUNCTION(destroySemaphore, "cuDestroyExternalSemaphore");
        GPU_FUNCTION(wait, "cuWaitExternalSemaphoresAsync");
        GPU_FUNCTION(signal, "cuSignalExternalSemaphoresAsync");
        GPU_FUNCTION(sync, "cuStreamSynchronize");
#undef GPU_FUNCTION
        return init(0) == CUDA_SUCCESS;
    }
    ~CudaAPI() {
        if (library)
            dlclose(library);
    }
};
struct CudaExportDevice {
    CudaAPI api;
    AVBufferRef *device = nullptr;
    AVCUDADeviceContext *context = nullptr;
    ~CudaExportDevice() {
        av_buffer_unref(&device);
    }
};
struct CudaCurrent {
    CudaExportDevice &gpu;
    bool valid;
    explicit CudaCurrent(CudaExportDevice &g)
        : gpu(g), valid(g.api.push(g.context->cuda_ctx) == CUDA_SUCCESS) {}
    ~CudaCurrent() {
        if (valid) {
            CUcontext previous;
            gpu.api.pop(&previous);
        }
    }
};
struct CudaSlot {
    std::shared_ptr<CudaExportDevice> gpu;
    mine_gfx_video_export_buffer *vk = nullptr;
    mine_gfx_video_buffer_export storage{-1, -1, -1, 0, 0, 0};
    CUexternalMemory memory = nullptr;
    CUdeviceptr pointer = 0;
    CUexternalSemaphore ready = nullptr, consumed = nullptr;
    std::atomic_bool busy{false}, failed{false};
    bool importSem(int &fd, CUexternalSemaphore *output) {
        CUDA_EXTERNAL_SEMAPHORE_HANDLE_DESC desc{};
        desc.type = CU_EXTERNAL_SEMAPHORE_HANDLE_TYPE_OPAQUE_FD;
        desc.handle.fd = fd;
        if (gpu->api.importSemaphore(output, &desc) != CUDA_SUCCESS)
            return false;
        fd = -1;
        return true;
    }
    bool init(mine_gfx_video_device *lease,mine_gfx_command *source,mine_gfx_device *host,
              unsigned w,unsigned h,AVPixelFormat format) {
        int result=host?mine_gfx_video_host_create(host,w,h,&vk,&storage):
            source?mine_gfx_video_packed_create(source,w,h,&vk,&storage):
            format==AV_PIX_FMT_P010LE?mine_gfx_video_buffer_create_p010(lease,w,h,&vk,&storage):
                                      mine_gfx_video_buffer_create(lease,w,h,&vk,&storage);
        if(result)
            return false;
        CudaCurrent current(*gpu);
        if (!current.valid)
            return false;
        CUDA_EXTERNAL_MEMORY_HANDLE_DESC desc{};
        desc.type = CU_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD;
        desc.handle.fd = storage.memory_fd;
        desc.size = storage.allocation_bytes;
        desc.flags = 1; // Dedicated Vulkan allocation.
        if (gpu->api.importMemory(&memory, &desc) != CUDA_SUCCESS)
            return false;
        storage.memory_fd = -1;
        CUDA_EXTERNAL_MEMORY_BUFFER_DESC buffer{};
        buffer.size = storage.buffer_bytes;
        return gpu->api.mapBuffer(&pointer, memory, &buffer) == CUDA_SUCCESS &&
               importSem(storage.ready_fd, &ready) && importSem(storage.consumed_fd, &consumed);
    }
    bool waitReady(bool encoderStream=false) {
        CudaCurrent current(*gpu);
        if (!current.valid)
            return false;
        CUDA_EXTERNAL_SEMAPHORE_WAIT_PARAMS params{};
        return gpu->api.wait(&ready, &params, 1, gpu->context->stream) == CUDA_SUCCESS &&
               (encoderStream || gpu->api.sync(gpu->context->stream) == CUDA_SUCCESS);
    }
    void releaseInput() {
        CudaCurrent current(*gpu);
        CUDA_EXTERNAL_SEMAPHORE_SIGNAL_PARAMS params{};
        // Vulkan waits on consumed before reusing the slot, including when this signal is still
        // queued.
        if (!current.valid ||
            gpu->api.signal(&consumed, &params, 1, gpu->context->stream) != CUDA_SUCCESS)
            failed = true;
        busy = false;
    }
    ~CudaSlot() {
        for (int fd : {storage.memory_fd, storage.ready_fd, storage.consumed_fd})
            if (fd >= 0)
                close(fd);
        if (gpu && gpu->context) {
            CudaCurrent current(*gpu);
            if (current.valid) {
                if (consumed)
                    gpu->api.sync(gpu->context->stream);
                if (pointer)
                    gpu->api.freeMemory(pointer);
                if (memory)
                    gpu->api.destroyMemory(memory);
                if (ready)
                    gpu->api.destroySemaphore(ready);
                if (consumed)
                    gpu->api.destroySemaphore(consumed);
            }
        }
        mine_gfx_video_buffer_release(vk);
    }
};
struct CudaPool {
    std::shared_ptr<CudaExportDevice> gpu;
    std::vector<std::shared_ptr<CudaSlot>> slots;
    AVPixelFormat format=AV_PIX_FMT_NV12;

    std::shared_ptr<CudaSlot> acquire(mine_gfx_video_device *lease,mine_gfx_command *source,
                                      unsigned width,unsigned height,mine_gfx_device *host=nullptr) {
        for(const auto &slot:slots)
            if(!slot->failed&&!slot->busy.exchange(true))
                return slot;
        auto slot=std::make_shared<CudaSlot>();
        slot->gpu=gpu;
        if(!slot->init(lease,source,host,width,height,format))return {};
        slots.push_back(slot);
        slot->busy=true;
        return slot;
    }
};

inline AVBufferRef *createFrames(const uint8_t uuid[16],unsigned width,unsigned height,CudaPool *&pool,
                                 AVPixelFormat format=AV_PIX_FMT_NV12) {
    auto gpu=std::make_shared<CudaExportDevice>();
    if(!gpu->api.load())return nullptr;
    int count=0,index=-1;
    if(gpu->api.count(&count)!=CUDA_SUCCESS)return nullptr;
    for(int i=0;i<count;++i) {
        CUdevice device;
        CUuuid id;
        if(gpu->api.device(&device,i)==CUDA_SUCCESS&&gpu->api.uuid(&id,device)==CUDA_SUCCESS&&
           !std::memcmp(uuid,id.bytes,16)) {
            index=i;
            break;
        }
    }
    if(index<0)return nullptr;
    if(const char *forced=std::getenv("MINE_NVENC_DEVICE");forced&&*forced) {
        uint32_t value=0;
        if(!decode_devices::number(forced,value)||value!=static_cast<uint32_t>(index))return nullptr;
    }
    auto owner=std::make_unique<CudaPool>();
    const std::string deviceIndex=std::to_string(index);
    AVDictionary *options=nullptr;
    av_dict_set(&options,"primary_ctx","1",0);
    const int status=av_hwdevice_ctx_create(&gpu->device,AV_HWDEVICE_TYPE_CUDA,
                                           deviceIndex.c_str(),options,0);
    av_dict_free(&options);
    if(status<0)return nullptr;
    auto *device=reinterpret_cast<AVHWDeviceContext *>(gpu->device->data);
    gpu->context=static_cast<AVCUDADeviceContext *>(device->hwctx);
    auto *frames=av_hwframe_ctx_alloc(gpu->device);
    if(!frames)return nullptr;
    auto *context=reinterpret_cast<AVHWFramesContext *>(frames->data);
    context->format=AV_PIX_FMT_CUDA;
    context->sw_format=format;
    context->width=width;
    context->height=height;
    if(av_hwframe_ctx_init(frames)<0){av_buffer_unref(&frames);return nullptr;}
    owner->gpu=std::move(gpu);
    owner->format=format;
    pool=owner.release();
    context->user_opaque=pool;
    context->free=[](AVHWFramesContext *value){delete static_cast<CudaPool *>(value->user_opaque);};
    return frames;
}

inline bool setFrame(AVFrame &frame,AVBufferRef *frames,const std::shared_ptr<CudaSlot> &slot,
                     unsigned width,unsigned height) {
    auto *reference=new(std::nothrow) std::shared_ptr<CudaSlot>(slot);
    if(!reference){slot->releaseInput();return false;}
    auto *data=reinterpret_cast<uint8_t *>(slot->pointer);
    frame.buf[0]=av_buffer_create(data,slot->storage.buffer_bytes,
        [](void *opaque,uint8_t *) {
            std::unique_ptr<std::shared_ptr<CudaSlot>> held(static_cast<std::shared_ptr<CudaSlot> *>(opaque));
            (*held)->releaseInput();
        },reference,0);
    if(!frame.buf[0]) {
        delete reference;
        slot->releaseInput();
        return false;
    }
    frame.hw_frames_ctx=av_buffer_ref(frames);
    if(!frame.hw_frames_ctx)return false;
    frame.format=AV_PIX_FMT_CUDA;
    frame.width=width;
    frame.height=height;
    frame.data[0]=data;
    frame.data[1]=data+uint64_t(slot->storage.pitch)*height;
    frame.linesize[0]=frame.linesize[1]=slot->storage.pitch;
    return true;
}
} // namespace mine::video_cuda
