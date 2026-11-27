// SPDX-License-Identifier: MIT
// CUDA imports pitched, device-local 4:2:0 buffers and both binary fences.
#include "video_encode_nv12_spv.h"
#include "video_encode_host_nv12_spv.h"

namespace {
struct VideoEncodeProgram {
    VkDevice device{};
    VkSampler sampler{};
    VkDescriptorSetLayout descriptors{};
    VkPipelineLayout layout{};
    VkPipeline pipeline{};
    ~VideoEncodeProgram() {
        if(pipeline)vkDestroyPipeline(device,pipeline,nullptr);
        if(layout)vkDestroyPipelineLayout(device,layout,nullptr);
        if(descriptors)vkDestroyDescriptorSetLayout(device,descriptors,nullptr);
        if(sampler)vkDestroySampler(device,sampler,nullptr);
    }
};
struct VideoEncodePush {
    uint32_t width,height,pitchWords,fullRange;
    float kr,kb;
    uint32_t sourcePitchWords;
};
std::shared_ptr<VideoEncodeProgram> videoEncodeProgram(Device &d,bool hostSource) {
    auto &cached=hostSource?d.hostVideoEncoder:d.videoEncoder;
    if(cached)return cached;
    auto program=std::make_shared<VideoEncodeProgram>();
    program->device=d.device;
    VkSamplerCreateInfo sampler{VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO};
    sampler.magFilter=sampler.minFilter=VK_FILTER_NEAREST;
    sampler.mipmapMode=VK_SAMPLER_MIPMAP_MODE_NEAREST;
    sampler.addressModeU=sampler.addressModeV=sampler.addressModeW=VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    if(!hostSource)vkcheck(vkCreateSampler(d.device,&sampler,nullptr,&program->sampler),"create encoder sampler");
    const auto sourceType=hostSource?VK_DESCRIPTOR_TYPE_STORAGE_BUFFER:VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    VkDescriptorSetLayoutBinding bindings[]={
        {0,sourceType,1,VK_SHADER_STAGE_COMPUTE_BIT,hostSource?nullptr:&program->sampler},
        {1,VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,1,VK_SHADER_STAGE_COMPUTE_BIT,nullptr}
    };
    VkDescriptorSetLayoutCreateInfo set{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    set.bindingCount=2;
    set.pBindings=bindings;
    vkcheck(vkCreateDescriptorSetLayout(d.device,&set,nullptr,&program->descriptors),"create encoder descriptor layout");
    VkPushConstantRange push{VK_SHADER_STAGE_COMPUTE_BIT,0,sizeof(VideoEncodePush)};
    VkPipelineLayoutCreateInfo layout{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    layout.setLayoutCount=1;
    layout.pSetLayouts=&program->descriptors;
    layout.pushConstantRangeCount=1;
    layout.pPushConstantRanges=&push;
    vkcheck(vkCreatePipelineLayout(d.device,&layout,nullptr,&program->layout),"create encoder pipeline layout");
    VkShaderModuleCreateInfo code{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};
    code.codeSize=hostSource?sizeof(video_encode_host_nv12_spv):sizeof(video_encode_nv12_spv);
    code.pCode=hostSource?video_encode_host_nv12_spv:video_encode_nv12_spv;
    VkShaderModule shader{};
    vkcheck(vkCreateShaderModule(d.device,&code,nullptr,&shader),"create encoder NV12 shader");
    VkComputePipelineCreateInfo create{VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO};
    create.stage={VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,nullptr,0,VK_SHADER_STAGE_COMPUTE_BIT,shader,"main",nullptr};
    create.layout=program->layout;
    VkResult result=vkCreateComputePipelines(d.device,d.driverCache,1,&create,nullptr,&program->pipeline);
    vkDestroyShaderModule(d.device,shader,nullptr);
    vkcheck(result,"create encoder NV12 pipeline");
    d.pipelineCreates.fetch_add(1,std::memory_order_relaxed);
    cached=program;
    return program;
}
}

struct mine_gfx_video_export_buffer {
    std::shared_ptr<Buffer> image;
    std::unique_ptr<Command> work;
    std::shared_ptr<VideoEncodeProgram> program;
    VkDescriptorPool descriptorPool{};
    VkDescriptorSet descriptors{};
    VkSemaphore ready{}, consumed{};
    uint32_t width = 0, height = 0, pitch = 0;
    uint32_t lumaBytes = 1;
    bool conversion = false;
    bool hostSource = false;
    bool used = false;
    ~mine_gfx_video_export_buffer() {
        if (image) {
            if(work && work->target)
                vkWaitForFences(image->owner->device,1,&work->fence,VK_TRUE,UINT64_MAX);
            if(descriptorPool)
                vkDestroyDescriptorPool(image->owner->device,descriptorPool,nullptr);
            if (ready)
                vkDestroySemaphore(image->owner->device, ready, nullptr);
            if (consumed)
                vkDestroySemaphore(image->owner->device, consumed, nullptr);
        }
    }
};
static int videoBufferUUID(Device &d,uint8_t uuid[16]) {
    if (d.properties.vendorID != 0x10de)
        return MINE_GFX_UNSUPPORTED;
    VkPhysicalDeviceIDProperties id{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ID_PROPERTIES};
    VkPhysicalDeviceProperties2 properties{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &id};
    vkGetPhysicalDeviceProperties2(d.physical, &properties);
    uint32_t count = 0;
    if (vkEnumeratePhysicalDeviceGroups(d.instance, &count, nullptr) != VK_SUCCESS)
        return MINE_GFX_UNSUPPORTED;
    try {
        std::vector<VkPhysicalDeviceGroupProperties> groups(
            count, {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_GROUP_PROPERTIES});
        if (vkEnumeratePhysicalDeviceGroups(d.instance, &count, groups.data()) != VK_SUCCESS)
            return MINE_GFX_UNSUPPORTED;
        for (const auto &group : groups)
            if (group.physicalDeviceCount == 1 && group.physicalDevices[0] == d.physical) {
                std::memcpy(uuid, id.deviceUUID, 16);
                return 0;
            }
    } catch (const std::bad_alloc &) {
        return MINE_GFX_FAILED;
    }
    return MINE_GFX_UNSUPPORTED;
}
extern "C" int mine_gfx_video_buffer_uuid(mine_gfx_video_device *lease, uint8_t uuid[16]) {
    return lease&&uuid?videoBufferUUID(*lease->owner,uuid):MINE_GFX_INVALID;
}
extern "C" int mine_gfx_video_packed_identity(mine_gfx_command *source,VkDevice *device,uint8_t uuid[16]) {
    if(!source||!device||!uuid)return MINE_GFX_INVALID;
    auto &owner=*source->object->owner;
    int status=videoBufferUUID(owner,uuid);
    if(!status)*device=owner.device;
    return status;
}
extern "C" int mine_gfx_video_host_supported(mine_gfx_device *handle) {
    if(!handle)return MINE_GFX_INVALID;
    auto &d=*handle->object;
    return d.getMemoryHostPointerProperties&&d.queueCompute ? MINE_GFX_OK : MINE_GFX_UNSUPPORTED;
}
static int createVideoExportBuffer(const std::shared_ptr<Device> &d,uint32_t width,uint32_t height,
                                   bool conversion,uint32_t lumaBytes,mine_gfx_video_export_buffer **out,
                                   mine_gfx_video_buffer_export *info) {
    if (!out || !info)
        return MINE_GFX_INVALID;
    *out = nullptr;
    *info = {-1, -1, -1, 0, 0, 0};
    return guarded(nullptr, 0, [&] {
        need(d && width >= 2 && height >= 2 && width <= 16384 && height <= 16384 &&
                 !((width | height) & 1),
             "invalid encoder picture");
        auto memoryFd = reinterpret_cast<PFN_vkGetMemoryFdKHR>(
            vkGetDeviceProcAddr(d->device, "vkGetMemoryFdKHR"));
        auto semaphoreFd = reinterpret_cast<PFN_vkGetSemaphoreFdKHR>(
            vkGetDeviceProcAddr(d->device, "vkGetSemaphoreFdKHR"));
        need(memoryFd && semaphoreFd, "external memory or semaphore fd unavailable");
        VkPhysicalDeviceExternalBufferInfo query{
            VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_BUFFER_INFO};
        query.usage = conversion ? VK_BUFFER_USAGE_STORAGE_BUFFER_BIT : VK_BUFFER_USAGE_TRANSFER_DST_BIT;
        query.handleType = VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT;
        VkExternalBufferProperties properties{VK_STRUCTURE_TYPE_EXTERNAL_BUFFER_PROPERTIES};
        vkGetPhysicalDeviceExternalBufferProperties(d->physical, &query, &properties);
        need(properties.externalMemoryProperties.externalMemoryFeatures &
                 VK_EXTERNAL_MEMORY_FEATURE_EXPORTABLE_BIT,
             "unexportable encoder buffer");
        VkPhysicalDeviceExternalSemaphoreInfo sq{
            VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_SEMAPHORE_INFO};
        sq.handleType = VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_OPAQUE_FD_BIT;
        VkExternalSemaphoreProperties sp{VK_STRUCTURE_TYPE_EXTERNAL_SEMAPHORE_PROPERTIES};
        vkGetPhysicalDeviceExternalSemaphoreProperties(d->physical, &sq, &sp);
        need(sp.externalSemaphoreFeatures & VK_EXTERNAL_SEMAPHORE_FEATURE_EXPORTABLE_BIT,
             "unexportable encoder semaphore");
        auto exported = std::make_unique<mine_gfx_video_export_buffer>();
        exported->width = width;
        exported->height = height;
        exported->conversion = conversion;
        exported->lumaBytes = lumaBytes;
        exported->pitch = (width*lumaBytes + 255u) & ~255u;
        auto storage = std::make_shared<Buffer>();
        exported->image = storage;
        storage->owner = d;
        storage->size = uint64_t(exported->pitch) * (height+height/2);
        if(conversion&&storage->size>d->properties.limits.maxStorageBufferRange)
            throw Error(MINE_GFX_UNSUPPORTED,"encoder NV12 allocation exceeds storage buffer limits");
        VkExternalMemoryBufferCreateInfo external{
            VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO};
        external.handleTypes = query.handleType;
        VkBufferCreateInfo bi{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, &external};
        bi.size = storage->size;
        bi.usage = query.usage;
        bi.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
        vkcheck(vkCreateBuffer(d->device, &bi, nullptr, &storage->buffer), "create export buffer");
        VkMemoryRequirements req;
        vkGetBufferMemoryRequirements(d->device, storage->buffer, &req);
        VkMemoryDedicatedAllocateInfo dedicated{VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO};
        dedicated.buffer = storage->buffer;
        VkExportMemoryAllocateInfo ex{VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO, &dedicated};
        ex.handleTypes = query.handleType;
        VkMemoryAllocateInfo alloc{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &ex};
        alloc.allocationSize = req.size;
        alloc.memoryTypeIndex =
            d->memoryType(req.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
        vkcheck(d->allocateMemory(alloc, storage->memory, storage->allocation),
                "allocate encoder memory");
        vkcheck(vkBindBufferMemory(d->device, storage->buffer, storage->memory, 0),
                "bind encoder memory");
        VkExportSemaphoreCreateInfo se{VK_STRUCTURE_TYPE_EXPORT_SEMAPHORE_CREATE_INFO};
        se.handleTypes = sq.handleType;
        VkSemaphoreCreateInfo sci{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO, &se};
        vkcheck(vkCreateSemaphore(d->device, &sci, nullptr, &exported->ready),
                "create frame-ready semaphore");
        vkcheck(vkCreateSemaphore(d->device, &sci, nullptr, &exported->consumed),
                "create frame-read semaphore");
        VkMemoryGetFdInfoKHR mi{VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR};
        mi.memory = storage->memory;
        mi.handleType = query.handleType;
        VkSemaphoreGetFdInfoKHR si{VK_STRUCTURE_TYPE_SEMAPHORE_GET_FD_INFO_KHR};
        si.handleType = sq.handleType;
        int fds[3] = {-1, -1, -1};
        VkResult status = memoryFd(d->device, &mi, &fds[0]);
        si.semaphore = exported->ready;
        if (status == VK_SUCCESS)
            status = semaphoreFd(d->device, &si, &fds[1]);
        si.semaphore = exported->consumed;
        if (status == VK_SUCCESS)
            status = semaphoreFd(d->device, &si, &fds[2]);
        if (status != VK_SUCCESS) {
            for (int fd : fds)
                if (fd >= 0)
                    close(fd);
            vkcheck(status, "export encoder handles");
        }
        *info = {fds[0], fds[1], fds[2], exported->pitch, req.size, storage->size};
        *out = exported.release();
    });
}
extern "C" int mine_gfx_video_buffer_create(mine_gfx_video_device *lease,uint32_t width,
                                            uint32_t height,mine_gfx_video_export_buffer **out,
                                            mine_gfx_video_buffer_export *info) {
    return createVideoExportBuffer(lease?lease->owner:nullptr,width,height,false,1,out,info);
}
extern "C" int mine_gfx_video_buffer_create_p010(mine_gfx_video_device *lease,uint32_t width,
                                                 uint32_t height,mine_gfx_video_export_buffer **out,
                                                 mine_gfx_video_buffer_export *info) {
    return createVideoExportBuffer(lease?lease->owner:nullptr,width,height,false,2,out,info);
}
extern "C" int mine_gfx_video_packed_create(mine_gfx_command *source,uint32_t width,
                                           uint32_t height,mine_gfx_video_export_buffer **out,
                                           mine_gfx_video_buffer_export *info) {
    return createVideoExportBuffer(source?source->object->owner:nullptr,width,height,true,1,out,info);
}
extern "C" int mine_gfx_video_host_create(mine_gfx_device *source,uint32_t width,
                                         uint32_t height,mine_gfx_video_export_buffer **out,
                                         mine_gfx_video_buffer_export *info) {
    if(int status=mine_gfx_video_host_supported(source))return status;
    int status=createVideoExportBuffer(source->object,width,height,true,1,out,info);
    if(!status)(*out)->hostSource=true;
    return status;
}
extern "C" void mine_gfx_video_buffer_release(mine_gfx_video_export_buffer *buffer) {
    delete buffer;
}
static Command &beginVideoExport(mine_gfx_video_export_buffer &buffer) {
    auto d=buffer.image->owner;
    if(!buffer.work) {
        auto work=std::make_unique<Command>();
        work->owner=d;
        VkCommandPoolCreateInfo pool{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
        pool.queueFamilyIndex=d->family;
        vkcheck(vkCreateCommandPool(d->device,&pool,nullptr,&work->pool),"create encoder command pool");
        VkCommandBufferAllocateInfo ai{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
        ai.commandPool=work->pool;
        ai.level=VK_COMMAND_BUFFER_LEVEL_PRIMARY;
        ai.commandBufferCount=1;
        vkcheck(vkAllocateCommandBuffers(d->device,&ai,&work->command),"allocate encoder command");
        VkFenceCreateInfo fc{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
        vkcheck(vkCreateFence(d->device,&fc,nullptr,&work->fence),"create encoder fence");
        buffer.work=std::move(work);
    } else {
        auto &work=*buffer.work;
        if(work.target) {
            // Normally already complete when NVENC releases this slot. The
            // fence also covers failed CUDA handoffs and command-pool reuse.
            const auto status=vkGetFenceStatus(d->device,work.fence);
            vkcheck(status==VK_NOT_READY?vkWaitForFences(d->device,1,&work.fence,VK_TRUE,UINT64_MAX):status,
                    "retire encoder input");
            work.target.reset();
        }
        for(VkSemaphore sem:work.consumerSemaphores)vkDestroySemaphore(d->device,sem,nullptr);
        work.consumerSemaphores.clear();
        work.consumerStages.clear();
        if(work.producerSemaphore)vkDestroySemaphore(d->device,work.producerSemaphore,nullptr);
        if(work.producerFence>=0)close(work.producerFence);
        work.producerSemaphore=VK_NULL_HANDLE;
        work.producerFence=-1;
        work.producerFenceExported=false;
        vkcheck(vkResetCommandPool(d->device,work.pool,0),"reuse encoder command pool");
        vkcheck(vkResetFences(d->device,1,&work.fence),"reuse encoder fence");
    }
    auto &q=*buffer.work;
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    begin.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    vkcheck(vkBeginCommandBuffer(q.command,&begin),"begin encoder buffer");
    return q;
}
extern "C" int mine_gfx_video_buffer_write(mine_gfx_video_export_buffer *buffer,
                                           const mine_gfx_video_frame *frame, uint32_t sx,
                                           uint32_t sy, uint32_t dx, uint32_t dy, uint32_t width,
                                           uint32_t height, uint8_t blackY) {
    return guarded(nullptr, 0, [&] {
        need(buffer && !buffer->conversion && frame && frame->image && frame->identity && frame->lock && frame->unlock &&
                 frame->opaque && width && height && !((sx | sy | dx | dy | width | height) & 1) &&
                 !((dx*buffer->lumaBytes) & 3) && uint64_t(sx) + width <= frame->width &&
                 uint64_t(sy) + height <= frame->height && uint64_t(dx) + width <= buffer->width &&
                 uint64_t(dy) + height <= buffer->height,
             "invalid encoder region");
        auto storage = buffer->image;
        auto d = storage->owner;
        need(frame->device == d->device, "decoder and export buffer devices differ");
        {
            std::lock_guard frames(d->video.framesMutex);
            std::lock_guard queue(d->mutex);
            auto *q=&beginVideoExport(*buffer);
            VkBufferMemoryBarrier barrier{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
            barrier.buffer = storage->buffer;
            barrier.size = VK_WHOLE_SIZE;
            if (buffer->used) {
                barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_EXTERNAL;
                barrier.dstQueueFamilyIndex = d->family;
                barrier.dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
                vkCmdPipelineBarrier(q->command, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
                                     VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, nullptr, 1, &barrier, 0,
                                     nullptr);
            }
            VideoReadSet reads;
            reads.use(q->command, *frame, VK_PIPELINE_STAGE_2_COPY_BIT,
                      VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_2_TRANSFER_READ_BIT);
            uint64_t split = uint64_t(buffer->pitch) * buffer->height;
            const bool p010=buffer->lumaBytes==2;
            if (dx || dy || width != buffer->width || height != buffer->height) {
                vkCmdFillBuffer(q->command, storage->buffer, 0, split,
                                uint32_t(blackY) * (p010?0x01000100u:0x01010101u));
                vkCmdFillBuffer(q->command, storage->buffer, split, storage->size - split,
                                p010?0x80008000u:0x80808080u);
                barrier.srcQueueFamilyIndex = barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
                barrier.srcAccessMask = barrier.dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
                vkCmdPipelineBarrier(q->command, VK_PIPELINE_STAGE_TRANSFER_BIT,
                                     VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, nullptr, 1, &barrier, 0,
                                     nullptr);
            }
            VkBufferImageCopy copies[2]{};
            copies[0].bufferRowLength = buffer->pitch/buffer->lumaBytes;
            const uint32_t columnBytes=dx*buffer->lumaBytes;
            copies[0].bufferOffset = uint64_t(dy) * buffer->pitch + columnBytes;
            copies[0].imageOffset = {int32_t(sx), int32_t(sy), 0};
            copies[0].imageExtent = {width, height, 1};
            copies[0].imageSubresource = {VK_IMAGE_ASPECT_PLANE_0_BIT, 0, frame->layer, 1};
            copies[1].bufferRowLength = copies[0].bufferRowLength / 2;
            copies[1].bufferOffset = split + uint64_t(dy / 2) * buffer->pitch + columnBytes;
            copies[1].imageOffset = {int32_t(sx / 2), int32_t(sy / 2), 0};
            copies[1].imageExtent = {width / 2, height / 2, 1};
            copies[1].imageSubresource = {VK_IMAGE_ASPECT_PLANE_1_BIT, 0, frame->layer, 1};
            vkCmdCopyImageToBuffer(q->command, frame->image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                                   storage->buffer, 2, copies);
            reads.restore(q->command);
            barrier.srcQueueFamilyIndex = d->family;
            barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_EXTERNAL;
            barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
            barrier.dstAccessMask = 0;
            vkCmdPipelineBarrier(q->command, VK_PIPELINE_STAGE_TRANSFER_BIT,
                                 VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, nullptr, 1, &barrier,
                                 0, nullptr);
            vkcheck(vkEndCommandBuffer(q->command), "end encoder buffer");
            std::vector<VkSemaphore> waits;
            if (buffer->used)
                waits.push_back(buffer->consumed);
            vkcheck(reads.submit(d->queue, q->command, q->fence, waits,
                                 {VK_PIPELINE_STAGE_TRANSFER_BIT}, buffer->ready),
                    "submit encoder region");
        }
        vkcheck(vkWaitForFences(d->device, 1, &buffer->work->fence, VK_TRUE, UINT64_MAX),
                "wait encoder output commands");
        buffer->used = true;
    });
}
static void bindVideoEncode(mine_gfx_video_export_buffer &buffer,Command &work,
                            const Target *target,const Buffer *host,uint32_t sourceStride,
                            float kr,float kb,uint32_t fullRange) {
    auto &d=*buffer.image->owner;
    if(!buffer.program)buffer.program=videoEncodeProgram(d,host!=nullptr);
    auto &program=*buffer.program;
    if(!buffer.descriptors) {
        const VkDescriptorPoolSize sizes[]={{VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,host?2u:1u},
                                            {VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,1}};
        VkDescriptorPoolCreateInfo pool{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};
        pool.maxSets=1;
        pool.poolSizeCount=host?1:2;
        pool.pPoolSizes=sizes;
        vkcheck(vkCreateDescriptorPool(d.device,&pool,nullptr,&buffer.descriptorPool),"create encoder descriptor pool");
        VkDescriptorSetAllocateInfo allocate{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};
        allocate.descriptorPool=buffer.descriptorPool;
        allocate.descriptorSetCount=1;
        allocate.pSetLayouts=&program.descriptors;
        vkcheck(vkAllocateDescriptorSets(d.device,&allocate,&buffer.descriptors),"allocate encoder descriptor set");
    }
    const VkDescriptorImageInfo image{VK_NULL_HANDLE,target?target->color.view:VK_NULL_HANDLE,
                                      VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL};
    const VkDescriptorBufferInfo input{host?host->buffer:VK_NULL_HANDLE,0,host?host->size:0};
    const VkDescriptorBufferInfo storage{buffer.image->buffer,0,buffer.image->size};
    VkWriteDescriptorSet writes[]={
        {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,nullptr,buffer.descriptors,0,0,1,
         host?VK_DESCRIPTOR_TYPE_STORAGE_BUFFER:VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
         host?nullptr:&image,host?&input:nullptr,nullptr},
        {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,nullptr,buffer.descriptors,1,0,1,
         VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,nullptr,&storage,nullptr}
    };
    vkUpdateDescriptorSets(d.device,2,writes,0,nullptr);
    vkCmdBindPipeline(work.command,VK_PIPELINE_BIND_POINT_COMPUTE,program.pipeline);
    vkCmdBindDescriptorSets(work.command,VK_PIPELINE_BIND_POINT_COMPUTE,program.layout,0,1,
                            &buffer.descriptors,0,nullptr);
    const VideoEncodePush push{buffer.width,buffer.height,buffer.pitch/4,fullRange,kr,kb,sourceStride/4};
    vkCmdPushConstants(work.command,program.layout,VK_SHADER_STAGE_COMPUTE_BIT,0,sizeof(push),&push);
}

extern "C" int mine_gfx_video_host_convert(mine_gfx_video_export_buffer *buffer,const void *bytes,
                                           size_t allocation,uint32_t stride,float kr,float kb,
                                           int fullRange,char *diag,size_t cap) {
    return guarded(diag,cap,[&] {
        need(buffer&&buffer->hostSource&&bytes&&!(stride&3)&&stride>=buffer->width*4&&
             uint64_t(stride)*buffer->height<=allocation&&kr>0&&kb>0&&kr+kb<1,
             "invalid host video input");
        auto d=buffer->image->owner;
        const uint64_t length=uint64_t(stride)*buffer->height;
        if(length>d->properties.limits.maxStorageBufferRange)
            throw Error(MINE_GFX_UNSUPPORTED,"host video input exceeds the Vulkan storage range");
        auto input=importHostBuffer(d,const_cast<void *>(bytes),allocation,length,
                                    VK_BUFFER_USAGE_STORAGE_BUFFER_BIT);
        {
            std::lock_guard queue(d->mutex);
            auto &work=beginVideoExport(*buffer);
            constexpr VkPipelineStageFlags stage=VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT;
            VkBufferMemoryBarrier barrier{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
            barrier.srcQueueFamilyIndex=barrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
            barrier.srcAccessMask=VK_ACCESS_HOST_WRITE_BIT;
            barrier.dstAccessMask=VK_ACCESS_SHADER_READ_BIT;
            barrier.buffer=input->buffer;
            barrier.size=VK_WHOLE_SIZE;
            vkCmdPipelineBarrier(work.command,VK_PIPELINE_STAGE_HOST_BIT,stage,0,0,nullptr,1,&barrier,0,nullptr);
            barrier.buffer=buffer->image->buffer;
            if(buffer->used) {
                barrier.srcQueueFamilyIndex=VK_QUEUE_FAMILY_EXTERNAL;
                barrier.dstQueueFamilyIndex=d->family;
                barrier.srcAccessMask=0;
                barrier.dstAccessMask=VK_ACCESS_SHADER_WRITE_BIT;
                vkCmdPipelineBarrier(work.command,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,stage,
                                     0,0,nullptr,1,&barrier,0,nullptr);
            }
            bindVideoEncode(*buffer,work,nullptr,input.get(),stride,kr,kb,fullRange!=0);
            vkCmdDispatch(work.command,(buffer->width+31)/32,(buffer->height+15)/16,1);
            barrier.srcQueueFamilyIndex=d->family;
            barrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_EXTERNAL;
            barrier.srcAccessMask=VK_ACCESS_SHADER_WRITE_BIT;
            barrier.dstAccessMask=0;
            vkCmdPipelineBarrier(work.command,stage,VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT,
                                 0,0,nullptr,1,&barrier,0,nullptr);
            vkcheck(vkEndCommandBuffer(work.command),"end host video conversion");
            VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
            submit.waitSemaphoreCount=buffer->used?1:0;
            submit.pWaitSemaphores=&buffer->consumed;
            submit.pWaitDstStageMask=&stage;
            submit.commandBufferCount=1;
            submit.pCommandBuffers=&work.command;
            submit.signalSemaphoreCount=1;
            submit.pSignalSemaphores=&buffer->ready;
            vkcheck(vkQueueSubmit(d->queue,1,&submit,work.fence),"submit host video conversion");
            d->stats.queue_submits++;
        }
        vkcheck(vkWaitForFences(d->device,1,&buffer->work->fence,VK_TRUE,UINT64_MAX),"finish host video input");
        buffer->used=true;
    });
}

static int convertPackedVideo(mine_gfx_video_export_buffer *buffer,mine_gfx_command *handle,
                              float kr,float kb,int fullRange,bool synchronous,char *diag,size_t cap) {
    return guarded(diag,cap,[&] {
        need(buffer&&buffer->conversion&&!buffer->hostSource&&handle&&kr>0&&kb>0&&kr+kb<1,
             "invalid packed encoder conversion");
        auto storage=buffer->image;
        auto d=storage->owner;
        need(handle->object->owner==d,"Metal and CUDA buffer devices differ");
        if(!d->queueCompute)throw Error(MINE_GFX_UNSUPPORTED,"encoder conversion requires a compute queue");
        bool published=true;
        {
            std::lock_guard queue(d->mutex);
            auto source=outputCommand(handle->object);
            auto image=source->imageOutput();
            need(bool(image),"encoder source has no image output");
            auto &target=*image;
            if(target.format!=80||target.width!=buffer->width||target.height!=buffer->height||!target.sampleable||
               target.samples!=VK_SAMPLE_COUNT_1_BIT||target.latestCommand.lock()!=source||
               source->state.load()==MINE_GFX_ENCODING||source->state.load()==MINE_GFX_COMMAND_FAILED||
               target.colorLayoutAt(0,0)==VK_IMAGE_LAYOUT_UNDEFINED||target.consumerHeld)
                throw Error(MINE_GFX_UNSUPPORTED,"encoder conversion requires the current BGRA producer");
            if(target.external)requireExternalSync(target);
            auto &work=beginVideoExport(*buffer);
            work.consumerSemaphores.reserve(target.readers.size()+1);
            work.consumerStages.reserve(target.readers.size()+1);
            bindVideoEncode(*buffer,work,&target,nullptr,0,kr,kb,fullRange!=0);
            constexpr VkPipelineStageFlags stage=VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT;
            constexpr VkImageLayout layout=VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
            VkBufferMemoryBarrier barrier{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
            barrier.buffer=storage->buffer;
            barrier.size=VK_WHOLE_SIZE;
            if(buffer->used) {
                barrier.srcQueueFamilyIndex=VK_QUEUE_FAMILY_EXTERNAL;
                barrier.dstQueueFamilyIndex=d->family;
                barrier.dstAccessMask=VK_ACCESS_SHADER_WRITE_BIT;
                vkCmdPipelineBarrier(work.command,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,stage,
                                     0,0,nullptr,1,&barrier,0,nullptr);
            }
            VkImageMemoryBarrier sourceBarrier{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
            sourceBarrier.srcQueueFamilyIndex=sourceBarrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
            sourceBarrier.image=target.color.image;
            sourceBarrier.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1};
            if(target.external) {
                createAvailabilitySemaphore(work);
                acquireExternalColor(work,target,layout,VK_ACCESS_SHADER_READ_BIT,stage);
            } else {
                sourceBarrier.srcAccessMask=VK_ACCESS_MEMORY_WRITE_BIT;
                sourceBarrier.dstAccessMask=VK_ACCESS_SHADER_READ_BIT;
                sourceBarrier.oldLayout=target.colorLayoutAt(0,0);
                sourceBarrier.newLayout=layout;
                vkCmdPipelineBarrier(work.command,VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,stage,
                                     0,0,nullptr,0,nullptr,1,&sourceBarrier);
            }
            vkCmdDispatch(work.command,(target.width+31)/32,(target.height+15)/16,1);
            if(target.external) {
                releaseExternalColor(work,target,layout,VK_ACCESS_SHADER_READ_BIT,stage);
            } else {
                std::swap(sourceBarrier.oldLayout,sourceBarrier.newLayout);
                sourceBarrier.srcAccessMask=VK_ACCESS_SHADER_READ_BIT;
                sourceBarrier.dstAccessMask=VK_ACCESS_MEMORY_READ_BIT|VK_ACCESS_MEMORY_WRITE_BIT;
                vkCmdPipelineBarrier(work.command,stage,VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
                                     0,0,nullptr,0,nullptr,1,&sourceBarrier);
            }
            barrier.srcQueueFamilyIndex=d->family;
            barrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_EXTERNAL;
            barrier.srcAccessMask=VK_ACCESS_SHADER_WRITE_BIT;
            barrier.dstAccessMask=0;
            vkCmdPipelineBarrier(work.command,stage,VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT,
                                 0,0,nullptr,1,&barrier,0,nullptr);
            vkcheck(vkEndCommandBuffer(work.command),"end encoder conversion");
            if(buffer->used) {
                work.consumerSemaphores.push_back(buffer->consumed);
                work.consumerStages.push_back(stage);
            }
            const VkSemaphore signals[]={buffer->ready,work.producerSemaphore};
            VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
            submit.waitSemaphoreCount=work.consumerSemaphores.size();
            submit.pWaitSemaphores=work.consumerSemaphores.data();
            submit.pWaitDstStageMask=work.consumerStages.data();
            submit.commandBufferCount=1;
            submit.pCommandBuffers=&work.command;
            submit.signalSemaphoreCount=target.external?2:1;
            submit.pSignalSemaphores=signals;
            const VkResult result=vkQueueSubmit(d->queue,1,&submit,work.fence);
            // The slot owns the persistent CUDA fence, unlike the temporary imports.
            if(buffer->used) {
                work.consumerSemaphores.pop_back();
                work.consumerStages.pop_back();
            }
            vkcheck(result,"submit encoder conversion");
            work.target=std::move(image);
            buffer->used=true;
            d->stats.queue_submits++;
            if(target.external) {
                try {publishAvailability(work,target);}
                catch(...) {published=false;}
            }
        }
        if(synchronous) {
            vkcheck(vkWaitForFences(d->device,1,&buffer->work->fence,VK_TRUE,UINT64_MAX),"wait encoder conversion");
            buffer->work->target.reset();
        }
        if(!published)throw Error(MINE_GFX_FAILED,"publish encoder source ownership");
    });
}

extern "C" int mine_gfx_video_packed_convert(mine_gfx_video_export_buffer *buffer,mine_gfx_command *source,
                                             float kr,float kb,int fullRange,char *diag,size_t cap) {
    return convertPackedVideo(buffer,source,kr,kb,fullRange,true,diag,cap);
}
extern "C" int mine_gfx_video_packed_submit(mine_gfx_video_export_buffer *buffer,mine_gfx_command *source,
                                            float kr,float kb,int fullRange,char *diag,size_t cap) {
    return convertPackedVideo(buffer,source,kr,kb,fullRange,false,diag,cap);
}
