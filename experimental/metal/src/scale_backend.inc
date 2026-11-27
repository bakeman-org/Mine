// SPDX-License-Identifier: MIT -- deferred multi-target resampling on the current gfx queue.
#include "scale_spv.h"
#include "gaussian_spv.h"
struct ScaleProgram:Track {
 VkDevice device{};VkDescriptorSetLayout set{};VkPipelineLayout layout{};
 std::array<VkSampler,2>samplers{};std::array<VkShaderModule,6>shaders{};std::array<VkRenderPass,4>passes{};std::array<VkPipeline,9>pipelines{};
 ScaleProgram():Track(3){}
 ~ScaleProgram(){for(auto v:pipelines)if(v)vkDestroyPipeline(device,v,nullptr);for(auto v:shaders)if(v)vkDestroyShaderModule(device,v,nullptr);for(auto v:passes)if(v)vkDestroyRenderPass(device,v,nullptr);for(auto v:samplers)if(v)vkDestroySampler(device,v,nullptr);if(layout)vkDestroyPipelineLayout(device,layout,nullptr);if(set)vkDestroyDescriptorSetLayout(device,set,nullptr);}
};
struct ScaleOperation {
 std::shared_ptr<Target> source,destination;
 uint32_t kind;
 float sigma;
 uint32_t clampEdge;
 VkExtent2D inputExtent;
};
unsigned scaleFormatIndex(uint32_t format) {
 switch (format) {
 case 80: return 1;
 case 125: return 2;
 case 115: return 3;
 default: return 0;
 }
}
struct ScaleCommand:Track {
 VkDevice device{};bool failed=false;VkDescriptorPool pool{};std::vector<ScaleOperation>operations;
 std::shared_ptr<ScaleProgram>program;std::vector<std::shared_ptr<Target>>temporaries,externalTouched;std::vector<VkFramebuffer>framebuffers;
 ScaleCommand():Track(4){}
 ~ScaleCommand(){for(auto f:framebuffers)if(f)vkDestroyFramebuffer(device,f,nullptr);if(pool)vkDestroyDescriptorPool(device,pool,nullptr);}
};
void failScale(Command&command){command.scale->failed=true;command.state=MINE_GFX_COMMAND_FAILED;for(auto&t:command.scale->externalTouched)t->externalSyncFailed=true;}
void publishScale(Command&command){try{for(auto&t:command.scale->externalTouched)publishAvailability(command,*t);}catch(...){failScale(command);throw;}}
std::shared_ptr<ScaleProgram>scaleProgram(Device&d){
 if(d.scaleProgram)return d.scaleProgram;
 auto p=std::make_shared<ScaleProgram>();p->device=d.device;
 VkDescriptorSetLayoutBinding binding{0,VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,1,VK_SHADER_STAGE_FRAGMENT_BIT,nullptr};VkDescriptorSetLayoutCreateInfo set{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};set.bindingCount=1;set.pBindings=&binding;vkcheck(vkCreateDescriptorSetLayout(d.device,&set,nullptr,&p->set),"scale descriptor layout");
 VkPushConstantRange push{VK_SHADER_STAGE_FRAGMENT_BIT,0,24};VkPipelineLayoutCreateInfo layout{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};layout.setLayoutCount=1;layout.pSetLayouts=&p->set;layout.pushConstantRangeCount=1;layout.pPushConstantRanges=&push;vkcheck(vkCreatePipelineLayout(d.device,&layout,nullptr,&p->layout),"scale pipeline layout");
 for(unsigned i=0;i<2;i++){VkSamplerCreateInfo s{VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO};s.magFilter=s.minFilter=i?VK_FILTER_LINEAR:VK_FILTER_NEAREST;s.mipmapMode=VK_SAMPLER_MIPMAP_MODE_NEAREST;s.addressModeU=s.addressModeV=s.addressModeW=VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;s.maxLod=0;vkcheck(vkCreateSampler(d.device,&s,nullptr,&p->samplers[i]),"scale sampler");}
 const uint32_t*words[]={mps_scale_vertex,mps_scale_horizontal,mps_scale_vertical,mps_scale_bilinear,mps_gaussian_horizontal,mps_gaussian_vertical};size_t sizes[]={sizeof(mps_scale_vertex),sizeof(mps_scale_horizontal),sizeof(mps_scale_vertical),sizeof(mps_scale_bilinear),sizeof(mps_gaussian_horizontal),sizeof(mps_gaussian_vertical)};
 for(unsigned i=0;i<6;i++){VkShaderModuleCreateInfo s{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};s.codeSize=sizes[i];s.pCode=words[i];vkcheck(vkCreateShaderModule(d.device,&s,nullptr,&p->shaders[i]),"own scale shader");}
 constexpr VkFormat formats[]={VK_FORMAT_R8G8B8A8_UNORM,VK_FORMAT_B8G8R8A8_UNORM,
     VK_FORMAT_R32G32B32A32_SFLOAT,VK_FORMAT_R16G16B16A16_SFLOAT};
 for(unsigned i=0;i<std::size(formats);i++){
  VkFormatProperties features{};vkGetPhysicalDeviceFormatProperties(d.physical,formats[i],&features);
  constexpr VkFormatFeatureFlags required=VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT|VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT;
  if((features.optimalTilingFeatures&required)!=required)continue;
  VkAttachmentDescription color{};color.format=formats[i];color.samples=VK_SAMPLE_COUNT_1_BIT;color.loadOp=VK_ATTACHMENT_LOAD_OP_CLEAR;color.storeOp=VK_ATTACHMENT_STORE_OP_STORE;color.initialLayout=color.finalLayout=VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;VkAttachmentReference reference{0,VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};VkSubpassDescription sub{};sub.pipelineBindPoint=VK_PIPELINE_BIND_POINT_GRAPHICS;sub.colorAttachmentCount=1;sub.pColorAttachments=&reference;
  VkSubpassDependency deps[2]{};deps[0].srcSubpass=VK_SUBPASS_EXTERNAL;deps[0].dstSubpass=0;deps[0].srcStageMask=VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;deps[0].dstStageMask=VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;deps[0].srcAccessMask=VK_ACCESS_MEMORY_READ_BIT|VK_ACCESS_MEMORY_WRITE_BIT;deps[0].dstAccessMask=VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;deps[1].srcSubpass=0;deps[1].dstSubpass=VK_SUBPASS_EXTERNAL;deps[1].srcStageMask=VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;deps[1].dstStageMask=VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;deps[1].srcAccessMask=VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;deps[1].dstAccessMask=VK_ACCESS_MEMORY_READ_BIT|VK_ACCESS_MEMORY_WRITE_BIT;
  VkRenderPassCreateInfo info{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};info.attachmentCount=1;info.pAttachments=&color;info.subpassCount=1;info.pSubpasses=&sub;info.dependencyCount=2;info.pDependencies=deps;vkcheck(vkCreateRenderPass(d.device,&info,nullptr,&p->passes[i]),"scale color-only pass");
 }
 d.scaleProgram=p;return p;
}
VkPipeline scalePipeline(Device&d,ScaleProgram&p,unsigned kind){
 if(p.pipelines[kind]){d.pipelineHits.fetch_add(1,std::memory_order_relaxed);return p.pipelines[kind];}
 constexpr unsigned fragment[]={1,2,2,3,3,4,5,5,2};
 constexpr unsigned pass[]={2,0,1,0,1,2,0,1,3};
 need(p.passes[pass[kind]],"scale attachment format unavailable");
 VkPipelineShaderStageCreateInfo stages[2]{};for(unsigned i=0;i<2;i++){stages[i].sType=VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;stages[i].stage=i?VK_SHADER_STAGE_FRAGMENT_BIT:VK_SHADER_STAGE_VERTEX_BIT;stages[i].module=p.shaders[i?fragment[kind]:0];stages[i].pName="main";}
 VkPipelineVertexInputStateCreateInfo vertex{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};VkPipelineInputAssemblyStateCreateInfo assembly{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};assembly.topology=VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;VkPipelineViewportStateCreateInfo viewport{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO};viewport.viewportCount=viewport.scissorCount=1;VkPipelineRasterizationStateCreateInfo raster{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};raster.polygonMode=VK_POLYGON_MODE_FILL;raster.cullMode=VK_CULL_MODE_NONE;raster.frontFace=VK_FRONT_FACE_CLOCKWISE;raster.lineWidth=1;VkPipelineMultisampleStateCreateInfo multisample{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};multisample.rasterizationSamples=VK_SAMPLE_COUNT_1_BIT;VkPipelineDepthStencilStateCreateInfo depth{VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO};VkPipelineColorBlendAttachmentState attachment{};attachment.colorWriteMask=15;VkPipelineColorBlendStateCreateInfo blend{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};blend.attachmentCount=1;blend.pAttachments=&attachment;VkDynamicState dynamics[]={VK_DYNAMIC_STATE_VIEWPORT,VK_DYNAMIC_STATE_SCISSOR};VkPipelineDynamicStateCreateInfo dynamic{VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO};dynamic.dynamicStateCount=2;dynamic.pDynamicStates=dynamics;VkGraphicsPipelineCreateInfo info{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};info.stageCount=2;info.pStages=stages;info.pVertexInputState=&vertex;info.pInputAssemblyState=&assembly;info.pViewportState=&viewport;info.pRasterizationState=&raster;info.pMultisampleState=&multisample;info.pDepthStencilState=&depth;info.pColorBlendState=&blend;info.pDynamicState=&dynamic;info.layout=p.layout;info.renderPass=p.passes[pass[kind]];vkcheck(vkCreateGraphicsPipelines(d.device,d.driverCache,1,&info,nullptr,&p.pipelines[kind]),"scale graphics pipeline");d.pipelineCreates.fetch_add(1,std::memory_order_relaxed);return p.pipelines[kind];
}
bool scaleLinearSampling(Device&d,const Target&target){
 VkFormat format=target.format==80?VK_FORMAT_B8G8R8A8_UNORM:VK_FORMAT_R8G8B8A8_UNORM;
 if(!target.external){VkFormatProperties props{};vkGetPhysicalDeviceFormatProperties(d.physical,format,&props);return props.optimalTilingFeatures&VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT;}
 VkDrmFormatModifierPropertiesListEXT list{VK_STRUCTURE_TYPE_DRM_FORMAT_MODIFIER_PROPERTIES_LIST_EXT};VkFormatProperties2 props{VK_STRUCTURE_TYPE_FORMAT_PROPERTIES_2};props.pNext=&list;vkGetPhysicalDeviceFormatProperties2(d.physical,format,&props);std::vector<VkDrmFormatModifierPropertiesEXT>values(list.drmFormatModifierCount);list.pDrmFormatModifierProperties=values.data();vkGetPhysicalDeviceFormatProperties2(d.physical,format,&props);
 for(auto&value:values)if(value.drmFormatModifier==target.modifier)return value.drmFormatModifierTilingFeatures&VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT;
 return false;
}
void commitScale(const std::shared_ptr<Command>&c,QueueSubmissionBatch *submission){
 auto d=c->owner;auto s=c->scale;need(s&&!s->operations.empty(),"empty scale command");s->device=d->device;
 for(auto&o:s->operations)for(auto&t:{o.source,o.destination})if(t->external){requireExternalSync(*t);need(!t->consumerHeld,"scale image has an active external consumer");}
 auto start=Clock::now();s->program=scaleProgram(*d);auto p=s->program;
 acquireCommandResources(c,!submission);
 VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};begin.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;vkcheck(vkBeginCommandBuffer(c->command,&begin),"scale begin");
 unsigned passCount=0;for(auto&o:s->operations)passCount+=o.kind==1?1:2;
 VkDescriptorPoolSize size{VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,passCount};VkDescriptorPoolCreateInfo descriptors{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};descriptors.maxSets=passCount;descriptors.poolSizeCount=1;descriptors.pPoolSizes=&size;vkcheck(vkCreateDescriptorPool(d->device,&descriptors,nullptr,&s->pool),"scale descriptor pool");
 std::vector<VkDescriptorSetLayout>layouts(passCount,p->set);std::vector<VkDescriptorSet>sets(passCount);VkDescriptorSetAllocateInfo da{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};da.descriptorPool=s->pool;da.descriptorSetCount=passCount;da.pSetLayouts=layouts.data();vkcheck(vkAllocateDescriptorSets(d->device,&da,sets.data()),"scale descriptors");
 struct State{VkImageLayout layout;VkAccessFlags access;VkPipelineStageFlags stage;bool initialized;};std::map<Target*,State>images;
 auto transition=[&](const std::shared_ptr<Target>&t,VkImageLayout layout,VkAccessFlags access,VkPipelineStageFlags stage){
  auto it=images.find(t.get());bool first=it==images.end();if(first)it=images.emplace(t.get(),State{t->colorLayout,VK_ACCESS_MEMORY_READ_BIT|VK_ACCESS_MEMORY_WRITE_BIT,VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,t->colorLayout!=VK_IMAGE_LAYOUT_UNDEFINED}).first;auto&old=it->second;
  bool acquired=false;if(first&&t->external){s->externalTouched.push_back(t);if(!c->producerSemaphore)createAvailabilitySemaphore(*c);if(t->externalOwned){acquireExternalColor(*c,*t,layout,access,stage);acquired=true;}else importConsumers(*c,*t,stage);}
  if(first&&t->colorLayouts)transitionMixedColor(c->command,*t,layout,access,stage);
  else if(!acquired){VkImageMemoryBarrier b{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};b.oldLayout=old.layout;b.newLayout=layout;b.srcAccessMask=old.layout==VK_IMAGE_LAYOUT_UNDEFINED?0:old.access;b.dstAccessMask=access;b.srcQueueFamilyIndex=b.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;b.image=t->color.image;b.subresourceRange=t->colorRange();vkCmdPipelineBarrier(c->command,old.layout==VK_IMAGE_LAYOUT_UNDEFINED?VkPipelineStageFlags(VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT):old.stage,stage,0,0,nullptr,0,nullptr,1,&b);}
  old.layout=layout;old.access=access;old.stage=stage;
 };
 auto temporary=[&](uint32_t w,uint32_t h,uint32_t format,VkImageUsageFlags usage){auto t=std::make_shared<Target>();t->owner=d;t->width=w;t->height=h;t->format=format;allocateAttachment(*d,t->color,w,h,sampledColorFormat(format),usage,VK_IMAGE_ASPECT_COLOR_BIT);s->temporaries.push_back(t);d->stats.target_creates++;return t;};
 unsigned passIndex=0;
 std::vector<std::pair<Target *,std::shared_ptr<Buffer>>> uploaded;
 auto draw=[&](const std::shared_ptr<Target>&source,const std::shared_ptr<Target>&target,
               VkExtent2D inputExtent,unsigned kind,float sigma=0,uint32_t clampEdge=0){
  transition(source,VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,VK_ACCESS_SHADER_READ_BIT,VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT);transition(target,VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
  unsigned format=scaleFormatIndex(target->format);need(p->passes[format],"scale framebuffer format unavailable");VkFramebufferCreateInfo f{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};f.renderPass=p->passes[format];f.attachmentCount=1;f.pAttachments=&target->color.view;f.width=target->width;f.height=target->height;f.layers=1;s->framebuffers.push_back(VK_NULL_HANDLE);vkcheck(vkCreateFramebuffer(d->device,&f,nullptr,&s->framebuffers.back()),"scale color framebuffer");VkDescriptorImageInfo image{p->samplers[(kind==3||kind==4)?1:0],source->color.view,VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL};VkWriteDescriptorSet write{VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET};write.dstSet=sets[passIndex];write.dstBinding=0;write.descriptorCount=1;write.descriptorType=VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;write.pImageInfo=&image;vkUpdateDescriptorSets(d->device,1,&write,0,nullptr);
  VkClearValue clear{};VkRenderPassBeginInfo beginPass{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};beginPass.renderPass=p->passes[format];beginPass.framebuffer=s->framebuffers.back();beginPass.renderArea={{0,0},{target->width,target->height}};beginPass.clearValueCount=1;beginPass.pClearValues=&clear;vkCmdBeginRenderPass(c->command,&beginPass,VK_SUBPASS_CONTENTS_INLINE);VkViewport viewport{0,0,float(target->width),float(target->height),0,1};VkRect2D scissor{{0,0},{target->width,target->height}};vkCmdSetViewport(c->command,0,1,&viewport);vkCmdSetScissor(c->command,0,1,&scissor);vkCmdBindPipeline(c->command,VK_PIPELINE_BIND_POINT_GRAPHICS,scalePipeline(*d,*p,kind));vkCmdBindDescriptorSets(c->command,VK_PIPELINE_BIND_POINT_GRAPHICS,p->layout,0,1,&sets[passIndex++],0,nullptr);struct {uint32_t sw,sh,dw,dh;float sigma;uint32_t clamp;} shape{inputExtent.width,inputExtent.height,target->width,target->height,sigma,clampEdge};vkCmdPushConstants(c->command,p->layout,VK_SHADER_STAGE_FRAGMENT_BIT,0,sizeof(shape),&shape);vkCmdDraw(c->command,3,1,0,0);vkCmdEndRenderPass(c->command);images.at(target.get()).initialized=true;
 };
 for(const auto &operation:s->operations) {
  auto source=operation.source;
  const auto &destination=operation.destination;
  const auto extent=operation.inputExtent;
  if (auto upload=source->pendingUpload) {
   transition(source,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,VK_ACCESS_TRANSFER_WRITE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);
   VkMemoryBarrier host{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
   host.srcAccessMask=VK_ACCESS_HOST_WRITE_BIT;
   host.dstAccessMask=VK_ACCESS_TRANSFER_READ_BIT;
   vkCmdPipelineBarrier(c->command,VK_PIPELINE_STAGE_HOST_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT,
                        0,1,&host,0,nullptr,0,nullptr);
   VkBufferImageCopy region{};
   region.imageSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,1};
   region.imageExtent={source->width,source->height,1};
   vkCmdCopyBufferToImage(c->command,upload->buffer,source->color.image,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1,&region);
   c->renderUploads.push_back(upload);
   uploaded.emplace_back(source.get(),std::move(upload));
   images.at(source.get()).initialized=true;
  }
  auto previous=images.find(source.get());
  need(previous==images.end()?source->colorLayout!=VK_IMAGE_LAYOUT_UNDEFINED:previous->second.initialized,
       "scale source has no prior GPU contents");
  if(!source->sampleable||(operation.kind==1&&!scaleLinearSampling(*d,*source))) {
   auto copy=temporary(source->width,source->height,source->format,
                       VK_IMAGE_USAGE_TRANSFER_DST_BIT|VK_IMAGE_USAGE_SAMPLED_BIT);
   transition(source,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,VK_ACCESS_TRANSFER_READ_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);
   transition(copy,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,VK_ACCESS_TRANSFER_WRITE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);
   VkImageCopy region{};
   region.srcSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,1};
   region.dstSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,1};
   region.extent={source->width,source->height,1};
   vkCmdCopyImage(c->command,source->color.image,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                  copy->color.image,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1,&region);
   images.at(copy.get()).initialized=true;
   source=copy;
  }
  if(operation.kind==1) {
   draw(source,destination,extent,destination->format==80?4:3);
   continue;
  }
  auto mid=temporary(destination->width,extent.height,125,
                     VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT|VK_IMAGE_USAGE_SAMPLED_BIT);
  const bool blur=operation.kind==3;
  draw(source,mid,extent,blur?5:0,operation.sigma,operation.clampEdge);
  unsigned vertical=destination->format==80?2:1;
  if(blur)vertical+=5;
  if(destination->format==115)vertical=8;
  draw(mid,destination,{mid->width,mid->height},vertical,operation.sigma,operation.clampEdge);
 }
 if((c->options.flags&MINE_GFX_READBACK)&&!c->target->external){auto target=c->target;transition(target,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,VK_ACCESS_TRANSFER_READ_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);c->readback=allocateBuffer(d,uint64_t(target->width)*target->height*colorPixelBytes(target->format),0,VK_BUFFER_USAGE_TRANSFER_DST_BIT);VkBufferImageCopy region{};region.imageSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,1};region.imageExtent={target->width,target->height,1};vkCmdCopyImageToBuffer(c->command,target->color.image,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,c->readback->buffer,1,&region);VkBufferMemoryBarrier host{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};host.srcAccessMask=VK_ACCESS_TRANSFER_WRITE_BIT;host.dstAccessMask=VK_ACCESS_HOST_READ_BIT;host.srcQueueFamilyIndex=host.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;host.buffer=c->readback->buffer;host.size=VK_WHOLE_SIZE;vkCmdPipelineBarrier(c->command,VK_PIPELINE_STAGE_TRANSFER_BIT,VK_PIPELINE_STAGE_HOST_BIT,0,0,nullptr,1,&host,0,nullptr);}
 for(auto&t:s->externalTouched){auto&old=images.at(t.get());releaseExternalColor(*c,*t,old.layout,old.access,old.stage);}
 vkcheck(vkEndCommandBuffer(c->command),"scale end");
 c->timing.encode_ns=ns(start);
 if(submission) {
  for(auto&[image,state]:images)submission->remember(image);
  submission->add(c);
 } else {
  start=Clock::now();
  VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
  submit.commandBufferCount=1;
  submit.pCommandBuffers=&c->command;
  submit.waitSemaphoreCount=c->consumerSemaphores.size();
  submit.pWaitSemaphores=c->consumerSemaphores.data();
  submit.pWaitDstStageMask=c->consumerStages.data();
  if(c->producerSemaphore){submit.signalSemaphoreCount=1;submit.pSignalSemaphores=&c->producerSemaphore;}
  vkcheck(vkQueueSubmit(d->queue,1,&submit,c->fence),"scale same-queue submit");
  c->timing.submit_ns=ns(start);c->state=MINE_GFX_SUBMITTED;d->pending.push_back(c);d->stats.queue_submits++;d->notify();
 }
 for(auto&[image,old]:images)image->setUniformColorLayout(image->external?VK_IMAGE_LAYOUT_GENERAL:old.layout);
 for(auto&t:s->externalTouched)t->externalOwned=true;
 for(const auto &[image,upload]:uploaded)
  if(image->pendingUpload==upload)image->pendingUpload.reset();
 for(const auto &operation:s->operations) {
  operation.destination->pendingUpload.reset();
  operation.destination->latestCommand=c;
 }
 if(submission)return;
 // All touched external images remain closed until every replacement fence
 // publication succeeds. A partial publication failure closes the whole set.
 publishScale(*c);
}
