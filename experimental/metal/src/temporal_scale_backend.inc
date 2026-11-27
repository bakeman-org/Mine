// SPDX-License-Identifier: MIT -- MetalFX temporal reconstruction on the graphics queue.
#include "temporal_scale_spv.h"

struct TemporalProgram {
    VkDevice device{};
    VkDescriptorSetLayout set{};
    VkPipelineLayout layout{};
    VkSampler nearest{}, linear{};
    VkShaderModule vertex{}, fragment{};
    std::array<VkRenderPass,3> passes{};
    std::array<VkPipeline,3> pipelines{};

    ~TemporalProgram() {
        for (auto pipeline : pipelines)
            if (pipeline) vkDestroyPipeline(device,pipeline,nullptr);
        for (auto pass : passes)
            if (pass) vkDestroyRenderPass(device,pass,nullptr);
        for (auto shader : {vertex,fragment})
            if (shader) vkDestroyShaderModule(device,shader,nullptr);
        for (auto sampler : {nearest,linear})
            if (sampler) vkDestroySampler(device,sampler,nullptr);
        if (layout) vkDestroyPipelineLayout(device,layout,nullptr);
        if (set) vkDestroyDescriptorSetLayout(device,set,nullptr);
    }
};

struct TemporalHistory {
    std::shared_ptr<Target> color, depth;
};

struct TemporalScaler {
    std::shared_ptr<Device> owner;
    mine_gfx_temporal_descriptor description{};
    std::array<TemporalHistory,2> history;
    uint32_t lastWidth=0, lastHeight=0;
    bool lastReversed=false;
    unsigned writeIndex=0;
};

struct TemporalPush {
    uint32_t width,height;
    float outputWidth,outputHeight;
    float jitterX,jitterY,motionX,motionY,preExposure;
    uint32_t flags;
};
static_assert(sizeof(TemporalPush)==40);

struct TemporalCommand {
    std::shared_ptr<TemporalScaler> scaler;
    std::shared_ptr<Target> color,depth,motion,exposure;
    TemporalPush push{};
    bool reset=false,reversed=false;
    VkDescriptorPool pool{};
    VkFramebuffer framebuffer{};

    ~TemporalCommand() {
        auto device=scaler->owner->device;
        if (framebuffer) vkDestroyFramebuffer(device,framebuffer,nullptr);
        if (pool) vkDestroyDescriptorPool(device,pool,nullptr);
    }
};

bool temporalDeviceSupports(Device &device) {
    constexpr auto sampled=VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT;
    constexpr auto attachment=VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT;
    constexpr auto half=sampled|attachment|VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT;
    const auto &limits=device.properties.limits;
    return limits.maxColorAttachments>=3 && limits.maxPerStageDescriptorSamplers>=6 &&
        (optimalFormatFeatures(device,VK_FORMAT_R16G16B16A16_SFLOAT)&half)==half &&
        (optimalFormatFeatures(device,VK_FORMAT_R32_SFLOAT)&(sampled|attachment))==(sampled|attachment) &&
        (optimalFormatFeatures(device,VK_FORMAT_R16G16_SFLOAT)&sampled) &&
        (optimalFormatFeatures(device,VK_FORMAT_D32_SFLOAT)&sampled);
}

TemporalProgram &temporalProgram(Device &device) {
    if (device.temporalProgram) return *device.temporalProgram;
    auto program=std::make_shared<TemporalProgram>();
    program->device=device.device;
    VkDescriptorSetLayoutBinding bindings[6]{};
    for (unsigned i=0;i<std::size(bindings);++i)
        bindings[i]={i,VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,1,VK_SHADER_STAGE_FRAGMENT_BIT,nullptr};
    VkDescriptorSetLayoutCreateInfo set{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    set.bindingCount=std::size(bindings);
    set.pBindings=bindings;
    vkcheck(vkCreateDescriptorSetLayout(device.device,&set,nullptr,&program->set),"temporal set layout");

    VkPushConstantRange push{VK_SHADER_STAGE_FRAGMENT_BIT,0,sizeof(TemporalPush)};
    VkPipelineLayoutCreateInfo layout{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    layout.setLayoutCount=1;
    layout.pSetLayouts=&program->set;
    layout.pushConstantRangeCount=1;
    layout.pPushConstantRanges=&push;
    vkcheck(vkCreatePipelineLayout(device.device,&layout,nullptr,&program->layout),"temporal pipeline layout");

    VkSamplerCreateInfo sampler{VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO};
    sampler.magFilter=sampler.minFilter=VK_FILTER_NEAREST;
    sampler.mipmapMode=VK_SAMPLER_MIPMAP_MODE_NEAREST;
    sampler.addressModeU=sampler.addressModeV=sampler.addressModeW=VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    vkcheck(vkCreateSampler(device.device,&sampler,nullptr,&program->nearest),"temporal nearest sampler");
    sampler.magFilter=sampler.minFilter=VK_FILTER_LINEAR;
    vkcheck(vkCreateSampler(device.device,&sampler,nullptr,&program->linear),"temporal history sampler");

    VkShaderModuleCreateInfo module{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};
    module.codeSize=sizeof(mps_scale_vertex);
    module.pCode=mps_scale_vertex;
    vkcheck(vkCreateShaderModule(device.device,&module,nullptr,&program->vertex),"temporal vertex shader");
    module.codeSize=sizeof(temporal_scale_fragment);
    module.pCode=temporal_scale_fragment;
    vkcheck(vkCreateShaderModule(device.device,&module,nullptr,&program->fragment),"temporal fragment shader");
    device.temporalProgram=std::move(program);
    return *device.temporalProgram;
}

unsigned temporalOutputIndex(uint32_t format) {
    switch (format) {
    case 70: return 0;
    case 80: return 1;
    case 115: return 2;
    default: throw Error(MINE_GFX_UNSUPPORTED,"temporal scaler output format unavailable");
    }
}

void prepareTemporalPipeline(Device &device,TemporalProgram &program,uint32_t output) {
    const unsigned index=temporalOutputIndex(output);
    if (program.pipelines[index]) return;
    auto &pass=program.passes[index];
    if (!pass) {
        VkAttachmentDescription attachments[3]{};
        VkAttachmentReference references[3]{};
        const VkFormat formats[]={sampledColorFormat(output),VK_FORMAT_R16G16B16A16_SFLOAT,VK_FORMAT_R32_SFLOAT};
        for (unsigned i=0;i<std::size(formats);++i) {
            attachments[i].format=formats[i];
            attachments[i].samples=VK_SAMPLE_COUNT_1_BIT;
            attachments[i].loadOp=VK_ATTACHMENT_LOAD_OP_DONT_CARE;
            attachments[i].storeOp=VK_ATTACHMENT_STORE_OP_STORE;
            attachments[i].stencilLoadOp=VK_ATTACHMENT_LOAD_OP_DONT_CARE;
            attachments[i].stencilStoreOp=VK_ATTACHMENT_STORE_OP_DONT_CARE;
            attachments[i].initialLayout=attachments[i].finalLayout=VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;
            references[i]={i,VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
        }
        VkSubpassDescription subpass{};
        subpass.pipelineBindPoint=VK_PIPELINE_BIND_POINT_GRAPHICS;
        subpass.colorAttachmentCount=std::size(references);
        subpass.pColorAttachments=references;
        VkRenderPassCreateInfo info{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};
        info.subpassCount=1;
        info.pSubpasses=&subpass;
        info.attachmentCount=std::size(attachments);
        info.pAttachments=attachments;
        vkcheck(vkCreateRenderPass(device.device,&info,nullptr,&pass),"temporal render pass");
    }

    const VkPipelineShaderStageCreateInfo stages[]={
        {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,nullptr,0,VK_SHADER_STAGE_VERTEX_BIT,program.vertex,"main",nullptr},
        {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,nullptr,0,VK_SHADER_STAGE_FRAGMENT_BIT,program.fragment,"main",nullptr}
    };
    VkPipelineVertexInputStateCreateInfo vertex{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    VkPipelineInputAssemblyStateCreateInfo assembly{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
    assembly.topology=VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
    VkPipelineViewportStateCreateInfo viewport{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO};
    viewport.viewportCount=viewport.scissorCount=1;
    VkPipelineRasterizationStateCreateInfo raster{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
    raster.lineWidth=1;
    VkPipelineMultisampleStateCreateInfo samples{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
    samples.rasterizationSamples=VK_SAMPLE_COUNT_1_BIT;
    VkPipelineColorBlendAttachmentState outputs[3]{};
    for (auto &attachment : outputs)
        attachment.colorWriteMask=VK_COLOR_COMPONENT_R_BIT|VK_COLOR_COMPONENT_G_BIT|
                                  VK_COLOR_COMPONENT_B_BIT|VK_COLOR_COMPONENT_A_BIT;
    VkPipelineColorBlendStateCreateInfo blend{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
    blend.attachmentCount=std::size(outputs);
    blend.pAttachments=outputs;
    const VkDynamicState dynamic[]={VK_DYNAMIC_STATE_VIEWPORT,VK_DYNAMIC_STATE_SCISSOR};
    VkPipelineDynamicStateCreateInfo dynamicInfo{VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO};
    dynamicInfo.dynamicStateCount=std::size(dynamic);
    dynamicInfo.pDynamicStates=dynamic;
    VkGraphicsPipelineCreateInfo pipeline{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};
    pipeline.stageCount=std::size(stages);
    pipeline.pStages=stages;
    pipeline.pVertexInputState=&vertex;
    pipeline.pInputAssemblyState=&assembly;
    pipeline.pViewportState=&viewport;
    pipeline.pRasterizationState=&raster;
    pipeline.pMultisampleState=&samples;
    pipeline.pColorBlendState=&blend;
    pipeline.pDynamicState=&dynamicInfo;
    pipeline.layout=program.layout;
    pipeline.renderPass=pass;
    vkcheck(vkCreateGraphicsPipelines(device.device,device.driverCache,1,&pipeline,nullptr,
            &program.pipelines[index]),"temporal pipeline");
    device.pipelineCreates.fetch_add(1,std::memory_order_relaxed);
}

std::shared_ptr<Target> allocateTemporalHistory(const std::shared_ptr<Device> &device,
    uint32_t width,uint32_t height,uint32_t format) {
    auto image=std::make_shared<Target>();
    image->owner=device;
    image->width=width;
    image->height=height;
    image->format=format;
    allocateAttachment(*device,image->color,width,height,sampledColorFormat(format),
                       VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT|VK_IMAGE_USAGE_SAMPLED_BIT,VK_IMAGE_ASPECT_COLOR_BIT);
    device->stats.target_creates++;
    return image;
}

void temporalTransition(VkCommandBuffer command,const Target &target,VkImageLayout oldLayout,
    VkImageLayout layout,VkPipelineStageFlags stage,VkAccessFlags access) {
    const bool depth=target.format==MINE_GFX_DEPTH32_FLOAT;
    const auto [oldStage,oldAccess]=layoutSyncSource(oldLayout);
    VkImageMemoryBarrier barrier{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
    barrier.srcAccessMask=oldAccess;
    barrier.dstAccessMask=access;
    barrier.oldLayout=oldLayout;
    barrier.newLayout=layout;
    barrier.srcQueueFamilyIndex=barrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
    barrier.image=depth?target.depth.image:target.color.image;
    barrier.subresourceRange=depth?VkImageSubresourceRange{VK_IMAGE_ASPECT_DEPTH_BIT,0,1,0,1}:target.colorRange();
    vkCmdPipelineBarrier(command,oldStage,stage,0,0,nullptr,0,nullptr,1,&barrier);
}

void commitTemporal(const std::shared_ptr<Command> &command) {
    auto &device=*command->owner;
    auto &frame=*command->temporal;
    auto &scaler=*frame.scaler;
    auto &program=temporalProgram(device);
    const auto start=Clock::now();
    const unsigned index=temporalOutputIndex(scaler.description.output_format);
    const auto &destination=command->target;
    const auto &next=scaler.history[scaler.writeIndex];
    const auto &previous=scaler.history[scaler.writeIndex^1u];
    // A content resize changes motion coordinates. Start a new sequence then.
    const bool hasHistory=!frame.reset && scaler.lastWidth==frame.push.width &&
        scaler.lastHeight==frame.push.height && scaler.lastReversed==frame.reversed;
    auto push=frame.push;
    push.flags=(hasHistory?1u:0u)|(frame.reversed?2u:0u)|(frame.exposure?4u:0u);

    acquireCommandResources(command);
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    begin.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    vkcheck(vkBeginCommandBuffer(command->command,&begin),"begin temporal scale");

    constexpr VkImageLayout sampleLayout=VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    constexpr VkImageLayout renderLayout=VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;
    const std::array<Target *,6> sources={frame.color.get(),frame.depth.get(),frame.motion.get(),
        hasHistory?previous.color.get():nullptr,hasHistory?previous.depth.get():nullptr,frame.exposure.get()};
    for (auto *source : sources) {
        if (!source) continue;
        const bool depth=source->format==MINE_GFX_DEPTH32_FLOAT;
        auto layout=depth?source->depthLayout:source->colorLayout;
        if (source->pendingUpload) {
            temporalTransition(command->command,*source,layout,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                               VK_PIPELINE_STAGE_TRANSFER_BIT,VK_ACCESS_TRANSFER_WRITE_BIT);
            VkMemoryBarrier host{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
            host.srcAccessMask=VK_ACCESS_HOST_WRITE_BIT;
            host.dstAccessMask=VK_ACCESS_TRANSFER_READ_BIT;
            vkCmdPipelineBarrier(command->command,VK_PIPELINE_STAGE_HOST_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT,
                                 0,1,&host,0,nullptr,0,nullptr);
            VkBufferImageCopy region{};
            region.imageSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,1};
            region.imageExtent={source->width,source->height,1};
            vkCmdCopyBufferToImage(command->command,source->pendingUpload->buffer,source->color.image,
                                   VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1,&region);
            command->renderUploads.push_back(source->pendingUpload);
            layout=VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        }
        need(layout!=VK_IMAGE_LAYOUT_UNDEFINED,"temporal input has no GPU contents");
        if (layout!=sampleLayout)
            temporalTransition(command->command,*source,layout,sampleLayout,
                               VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,VK_ACCESS_SHADER_READ_BIT);
    }
    const std::array<Target *,3> attachments={destination.get(),next.color.get(),next.depth.get()};
    for (auto *output : attachments)
        temporalTransition(command->command,*output,output->colorLayout,renderLayout,
                           VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT);

    VkDescriptorPoolSize size{VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,6};
    VkDescriptorPoolCreateInfo pool{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};
    pool.maxSets=1;
    pool.poolSizeCount=1;
    pool.pPoolSizes=&size;
    vkcheck(vkCreateDescriptorPool(device.device,&pool,nullptr,&frame.pool),"temporal descriptor pool");
    VkDescriptorSetAllocateInfo allocation{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};
    allocation.descriptorPool=frame.pool;
    allocation.descriptorSetCount=1;
    allocation.pSetLayouts=&program.set;
    VkDescriptorSet set{};
    vkcheck(vkAllocateDescriptorSets(device.device,&allocation,&set),"temporal descriptor set");
    VkDescriptorImageInfo info[6]{};
    VkWriteDescriptorSet writes[6]{};
    for (unsigned i=0;i<std::size(info);++i) {
        // The shader skips absent history and exposure. Bind a live input in
        // those slots so every static sampler has a valid descriptor.
        const auto *source=sources[i]?sources[i]:frame.color.get();
        const auto view=source->format==MINE_GFX_DEPTH32_FLOAT?source->depth.view:source->sampledView();
        info[i]={i==3&&hasHistory?program.linear:program.nearest,view,sampleLayout};
        writes[i]={VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,nullptr,set,i,0,1,
                   VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,&info[i],nullptr,nullptr};
    }
    vkUpdateDescriptorSets(device.device,std::size(writes),writes,0,nullptr);

    VkImageView views[]={destination->color.view,next.color->color.view,next.depth->color.view};
    VkFramebufferCreateInfo framebuffer{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
    framebuffer.renderPass=program.passes[index];
    framebuffer.attachmentCount=std::size(views);
    framebuffer.pAttachments=views;
    framebuffer.width=destination->width;
    framebuffer.height=destination->height;
    framebuffer.layers=1;
    vkcheck(vkCreateFramebuffer(device.device,&framebuffer,nullptr,&frame.framebuffer),"temporal framebuffer");

    VkRenderPassBeginInfo pass{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
    pass.renderPass=framebuffer.renderPass;
    pass.framebuffer=frame.framebuffer;
    pass.renderArea={{0,0},{framebuffer.width,framebuffer.height}};
    vkCmdBeginRenderPass(command->command,&pass,VK_SUBPASS_CONTENTS_INLINE);
    VkViewport viewport{0,0,float(framebuffer.width),float(framebuffer.height),0,1};
    vkCmdSetViewport(command->command,0,1,&viewport);
    vkCmdSetScissor(command->command,0,1,&pass.renderArea);
    vkCmdBindPipeline(command->command,VK_PIPELINE_BIND_POINT_GRAPHICS,program.pipelines[index]);
    vkCmdBindDescriptorSets(command->command,VK_PIPELINE_BIND_POINT_GRAPHICS,program.layout,0,1,&set,0,nullptr);
    vkCmdPushConstants(command->command,program.layout,VK_SHADER_STAGE_FRAGMENT_BIT,0,sizeof(push),&push);
    vkCmdDraw(command->command,3,1,0,0);
    vkCmdEndRenderPass(command->command);
    vkcheck(vkEndCommandBuffer(command->command),"end temporal scale");
    command->timing.encode_ns=ns(start);

    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    submit.commandBufferCount=1;
    submit.pCommandBuffers=&command->command;
    const auto submitting=Clock::now();
    vkcheck(vkQueueSubmit(device.queue,1,&submit,command->fence),"submit temporal scale");
    command->timing.submit_ns=ns(submitting);

    // History is a property of the actual queue sequence. Encoding or dropping
    // an uncommitted command never consumes it. GPU barriers serialize reuse.
    for (auto *source : sources) {
        if (!source) continue;
        if (source->format==MINE_GFX_DEPTH32_FLOAT) source->depthLayout=sampleLayout;
        else source->setUniformColorLayout(sampleLayout);
        source->pendingUpload.reset();
    }
    for (auto *output : attachments) output->setUniformColorLayout(renderLayout);
    destination->pendingUpload.reset();
    destination->latestCommand=command;
    scaler.lastWidth=push.width;
    scaler.lastHeight=push.height;
    scaler.lastReversed=frame.reversed;
    scaler.writeIndex^=1u;
    command->state=MINE_GFX_SUBMITTED;
    device.pending.push_back(command);
    ++device.stats.queue_submits;
    device.notify();
}
