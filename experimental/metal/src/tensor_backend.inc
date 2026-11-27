// SPDX-License-Identifier: MIT -- same-device deferred tensor GPU commands.
#include "tensor_spv.h"
#include "tensor_half_spv.h"
struct TensorProgram:Track {
 VkDevice device{};VkDescriptorSetLayout set{};VkPipelineLayout layout{};VkPipeline pipeline{};VkShaderModule shader{};
 TensorProgram():Track(3){}
 ~TensorProgram(){if(pipeline)vkDestroyPipeline(device,pipeline,nullptr);if(shader)vkDestroyShaderModule(device,shader,nullptr);if(layout)vkDestroyPipelineLayout(device,layout,nullptr);if(set)vkDestroyDescriptorSetLayout(device,set,nullptr);}
};
struct TensorOperation {
 std::shared_ptr<Target>source,destination;mine_tensor_options options{};std::shared_ptr<Buffer>coefficients;size_t coefficientCount=0;
 std::shared_ptr<Target>secondary;mine_tensor_binary_options binary{};
 mine_tensor_rearrange_options rearrange{};
};
struct TensorCommand:Track {
 VkDevice device{};VkDescriptorPool descriptors{};
 std::vector<TensorOperation>operations;std::vector<std::shared_ptr<Buffer>>uploads;
 TensorCommand():Track(4){}
 ~TensorCommand(){if(descriptors)vkDestroyDescriptorPool(device,descriptors,nullptr);}
};
unsigned tensorVariant(const TensorOperation&operation){
 if(operation.rearrange.operation)return operation.source->half?7u:6u;
 if(operation.secondary){
  unsigned base=operation.binary.operation==MINE_TENSOR_MATMUL?8u:4u;
  return base+(operation.source->half?1u:0u);
 }
 return (operation.source->half?1u:0u)|(operation.destination->half?2u:0u);
}
TensorProgram *tensorProgram(Device&d,unsigned variant){
 auto&cached=d.tensorPrograms[variant];
 if(cached){d.pipelineHits.fetch_add(1,std::memory_order_relaxed);return cached.get();}
 uint32_t count=0;vkGetPhysicalDeviceQueueFamilyProperties(d.physical,&count,nullptr);std::vector<VkQueueFamilyProperties>families(count);vkGetPhysicalDeviceQueueFamilyProperties(d.physical,&count,families.data());
 if(!(families[d.family].queueFlags&VK_QUEUE_COMPUTE_BIT))throw Error(MINE_GFX_UNSUPPORTED,"gfx queue lacks compute capability");
 auto p=std::make_shared<TensorProgram>();p->device=d.device;VkDescriptorSetLayoutBinding b[3]{};
 bool binary=variant==4||variant==5||variant>=8;
 unsigned bindings=variant==6||variant==7?2:3;
 for(unsigned i=0;i<bindings;i++){b[i].binding=i==2&&binary?3:i;b[i].descriptorType=i==2&&!binary?VK_DESCRIPTOR_TYPE_STORAGE_BUFFER:VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;b[i].descriptorCount=1;b[i].stageFlags=VK_SHADER_STAGE_COMPUTE_BIT;}
 VkDescriptorSetLayoutCreateInfo set{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};set.bindingCount=bindings;set.pBindings=b;vkcheck(vkCreateDescriptorSetLayout(d.device,&set,nullptr,&p->set),"tensor descriptor layout");
 VkPushConstantRange push{VK_SHADER_STAGE_COMPUTE_BIT,0,128};VkPipelineLayoutCreateInfo layout{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};layout.setLayoutCount=1;layout.pSetLayouts=&p->set;layout.pushConstantRangeCount=1;layout.pPushConstantRanges=&push;vkcheck(vkCreatePipelineLayout(d.device,&layout,nullptr,&p->layout),"tensor layout");
 const struct {const uint32_t *words;size_t size;} modules[]={
  {mps_tensor_words,sizeof(mps_tensor_words)}, {mps_tensor_16_to_32,sizeof(mps_tensor_16_to_32)},
  {mps_tensor_32_to_16,sizeof(mps_tensor_32_to_16)}, {mps_tensor_16_to_16,sizeof(mps_tensor_16_to_16)},
  {mps_tensor_32_binary,sizeof(mps_tensor_32_binary)}, {mps_tensor_16_binary,sizeof(mps_tensor_16_binary)},
  {mps_tensor_32_rearrange,sizeof(mps_tensor_32_rearrange)}, {mps_tensor_16_rearrange,sizeof(mps_tensor_16_rearrange)},
  {mps_tensor_32_matmul,sizeof(mps_tensor_32_matmul)}, {mps_tensor_16_matmul,sizeof(mps_tensor_16_matmul)}};
 auto module=modules[variant];
 std::vector<uint32_t>profileWords;
 if((variant&&variant!=4&&variant<6)||variant==9){
  // f32 subnormals convert to signed half zero. Half inputs and products of
  // half values are either zero or normal f32. Finite half matrix sums
  // stay on the 2^-48 grid until the exact binary16 store. Sigmoid f32 subnormal
  // intermediates round to half zero as well.
  std::string reason;
  if(!mine_half::specialize(d.halfProfile,false,module.words,module.size/4,profileWords,reason))
   throw Error(MINE_GFX_UNSUPPORTED,reason);
  module={profileWords.data(),profileWords.size()*4};
 }
 VkShaderModuleCreateInfo shader{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};shader.codeSize=module.size;shader.pCode=module.words;vkcheck(vkCreateShaderModule(d.device,&shader,nullptr,&p->shader),"own tensor SPIR-V");
 VkComputePipelineCreateInfo info{VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO};info.layout=p->layout;info.stage.sType=VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;info.stage.stage=VK_SHADER_STAGE_COMPUTE_BIT;info.stage.module=p->shader;info.stage.pName="main";vkcheck(vkCreateComputePipelines(d.device,d.driverCache,1,&info,nullptr,&p->pipeline),"same-device tensor pipeline");d.scheduleDriverCache();d.pipelineCreates.fetch_add(1,std::memory_order_relaxed);cached=std::move(p);return cached.get();
}
void commitTensor(const std::shared_ptr<Command>&c,QueueSubmissionBatch *submission){
 auto d=c->owner;auto t=c->tensor;need(t&&!t->operations.empty(),"empty tensor command");
 // No external image may enter this private tensor path. Packed interop must
 // keep its independently verified ownership/quarantine implementation.
 auto start=Clock::now();t->device=d->device;
 std::array<TensorProgram*,10>programs{};
 std::vector<VkDescriptorSetLayout>layouts;
 layouts.reserve(t->operations.size());
 uint32_t binaryCount=0,coefficientCount=0;
 for(const auto&o:t->operations){
  need(o.source->tensor&&o.destination->tensor&&!o.source->external&&!o.destination->external,"tensor operation requires private images");
  unsigned variant=tensorVariant(o);
  binaryCount+=o.secondary!=nullptr;
  coefficientCount+=o.coefficients!=nullptr;
  if(!programs[variant])programs[variant]=tensorProgram(*d,variant);
  layouts.push_back(programs[variant]->set);
 }
 acquireCommandResources(c,!submission);
 uint32_t count=t->operations.size();VkDescriptorPoolSize sizes[]={{VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,count*2+binaryCount},{VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,coefficientCount}};VkDescriptorPoolCreateInfo dp{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};dp.maxSets=count;dp.poolSizeCount=coefficientCount?2:1;dp.pPoolSizes=sizes;vkcheck(vkCreateDescriptorPool(d->device,&dp,nullptr,&t->descriptors),"tensor descriptor pool");
 std::vector<VkDescriptorSet>sets(count);VkDescriptorSetAllocateInfo da{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};da.descriptorPool=t->descriptors;da.descriptorSetCount=count;da.pSetLayouts=layouts.data();vkcheck(vkAllocateDescriptorSets(d->device,&da,sets.data()),"tensor descriptors");
 VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};begin.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;vkcheck(vkBeginCommandBuffer(c->command,&begin),"tensor begin");
 struct State{VkImageLayout layout;VkAccessFlags access;VkPipelineStageFlags stage;bool initialized;};std::map<Target*,State>images;
 auto state=[&](Target&image)->State&{return images.try_emplace(&image,State{image.colorLayout,VK_ACCESS_MEMORY_READ_BIT|VK_ACCESS_MEMORY_WRITE_BIT,VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,image.colorLayout!=VK_IMAGE_LAYOUT_UNDEFINED}).first->second;};
 auto transition=[&](Target&image,VkImageLayout layout,VkAccessFlags access,VkPipelineStageFlags stage){auto&s=state(image);VkImageMemoryBarrier b{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};b.oldLayout=s.layout;b.newLayout=layout;b.srcAccessMask=s.layout==VK_IMAGE_LAYOUT_UNDEFINED?0:s.access;b.dstAccessMask=access;b.srcQueueFamilyIndex=b.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;b.image=image.color.image;b.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,image.arrayLength};vkCmdPipelineBarrier(c->command,s.layout==VK_IMAGE_LAYOUT_UNDEFINED?VkPipelineStageFlags(VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT):s.stage,stage,0,0,nullptr,0,nullptr,1,&b);s.layout=layout;s.access=access;s.stage=stage;};
 std::map<Target*,std::shared_ptr<Buffer>>uploaded;std::set<Target*>written;
 auto prepareSource=[&](Target&source){
  if(source.pendingUpload&&!uploaded.contains(&source)&&!written.contains(&source)){
   auto upload=source.pendingUpload;t->uploads.push_back(upload);uploaded.emplace(&source,upload);VkBufferMemoryBarrier h{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};h.srcAccessMask=VK_ACCESS_HOST_WRITE_BIT;h.dstAccessMask=VK_ACCESS_TRANSFER_READ_BIT;h.srcQueueFamilyIndex=h.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;h.buffer=upload->buffer;h.size=VK_WHOLE_SIZE;vkCmdPipelineBarrier(c->command,VK_PIPELINE_STAGE_HOST_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT,0,0,nullptr,1,&h,0,nullptr);
   transition(source,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,VK_ACCESS_TRANSFER_WRITE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);VkBufferImageCopy copy{};copy.imageSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,source.arrayLength};copy.imageExtent={source.width,source.height,1};vkCmdCopyBufferToImage(c->command,upload->buffer,source.color.image,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1,&copy);state(source).initialized=true;
  }
  need(state(source).initialized,"tensor source is uninitialized in this command");
  transition(source,VK_IMAGE_LAYOUT_GENERAL,VK_ACCESS_SHADER_READ_BIT,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);
 };
 for(unsigned i=0;i<count;i++){
  auto&o=t->operations[i];auto&source=*o.source;auto&destination=*o.destination;
  prepareSource(source);
  if(o.secondary&&o.secondary.get()!=&source)prepareSource(*o.secondary);
  transition(destination,VK_IMAGE_LAYOUT_GENERAL,VK_ACCESS_SHADER_WRITE_BIT,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);
  VkDescriptorImageInfo views[]={{VK_NULL_HANDLE,source.color.view,VK_IMAGE_LAYOUT_GENERAL},
   {VK_NULL_HANDLE,destination.color.view,VK_IMAGE_LAYOUT_GENERAL},
   {VK_NULL_HANDLE,o.secondary?o.secondary->color.view:VK_NULL_HANDLE,VK_IMAGE_LAYOUT_GENERAL}};
  VkDescriptorBufferInfo values{};
  if(o.coefficients)values={o.coefficients->buffer,0,o.coefficients->size};
  VkWriteDescriptorSet writes[3]{};
  unsigned bindings=o.rearrange.operation?2:3;
  for(unsigned j=0;j<bindings;j++){
   bool buffer=j==2&&!o.secondary;
   writes[j].sType=VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;writes[j].dstSet=sets[i];writes[j].dstBinding=j==2&&o.secondary?3:j;
   writes[j].descriptorCount=1;writes[j].descriptorType=buffer?VK_DESCRIPTOR_TYPE_STORAGE_BUFFER:VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
   if(buffer)writes[j].pBufferInfo=&values;else writes[j].pImageInfo=&views[j];
  }
  vkUpdateDescriptorSets(d->device,bindings,writes,0,nullptr);
  if(o.coefficients){
   VkBufferMemoryBarrier h{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};h.srcAccessMask=VK_ACCESS_HOST_WRITE_BIT;h.dstAccessMask=VK_ACCESS_SHADER_READ_BIT;h.srcQueueFamilyIndex=h.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;h.buffer=o.coefficients->buffer;h.size=VK_WHOLE_SIZE;vkCmdPipelineBarrier(c->command,VK_PIPELINE_STAGE_HOST_BIT,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,0,0,nullptr,1,&h,0,nullptr);
  }
  int32_t push[32]={(int32_t)source.width,(int32_t)source.height,(int32_t)o.options.input_channels,(int32_t)o.options.number_of_images,(int32_t)destination.width,(int32_t)destination.height,(int32_t)o.options.output_channels,(int32_t)o.options.operation,(int32_t)o.options.kernel_width,(int32_t)o.options.kernel_height,(int32_t)o.options.stride_x,(int32_t)o.options.stride_y,o.options.offset_x,o.options.offset_y,(int32_t)o.options.edge_mode,o.coefficientCount?1:0,(int32_t)o.options.padding_x,(int32_t)o.options.padding_y,(int32_t)o.options.padding_channels,0,0,0,0,0,(int32_t)o.options.groups,(int32_t)o.options.dilation_x,(int32_t)o.options.dilation_y,(int32_t)o.options.bias_present,o.options.kernel_offset_x,o.options.kernel_offset_y,(int32_t)o.options.activation,0};memcpy(push+20,&o.options.parameter_a,4);memcpy(push+21,&o.options.parameter_b,4);
  if(o.secondary){
   push[2]=o.binary.primary_channels;push[3]=o.binary.primary_batch;
   push[6]=o.binary.result_channels;push[7]=o.binary.operation;
   push[16]=o.secondary->width;push[17]=o.secondary->height;push[18]=o.binary.secondary_channels;push[19]=o.binary.secondary_batch;
   push[31]=o.binary.result_batch;
  }
  if(o.rearrange.operation){
   push[2]=o.rearrange.source_channels;push[3]=o.rearrange.source_batch;
   push[6]=o.rearrange.result_channels;push[7]=o.rearrange.operation;
   push[28]=o.rearrange.dimension_a;push[29]=o.rearrange.dimension_b;
   push[31]=o.rearrange.result_batch;
  }
  auto *program=programs[tensorVariant(o)];
  vkCmdBindPipeline(c->command,VK_PIPELINE_BIND_POINT_COMPUTE,program->pipeline);vkCmdBindDescriptorSets(c->command,VK_PIPELINE_BIND_POINT_COMPUTE,program->layout,0,1,&sets[i],0,nullptr);vkCmdPushConstants(c->command,program->layout,VK_SHADER_STAGE_COMPUTE_BIT,0,sizeof(push),push);vkCmdDispatch(c->command,(destination.width+7)/8,(destination.height+7)/8,destination.arrayLength);state(destination).initialized=true;written.insert(&destination);
 }
 // Intermediate values remain on the GPU. Only a separate explicit readback
 // call records a transfer and waits at the client's observation boundary.
 vkcheck(vkEndCommandBuffer(c->command),"tensor end");
 c->timing.encode_ns=ns(start);
 if(submission) {
  for(auto&[image,state]:images)submission->remember(image);
  submission->add(c);
 } else {
  start=Clock::now();
  VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
  submit.commandBufferCount=1;
  submit.pCommandBuffers=&c->command;
  auto result=vkQueueSubmit(d->queue,1,&submit,c->fence);
  c->timing.submit_ns=ns(start);
  if(result!=VK_SUCCESS){c->failure.store(result);c->state.store(MINE_GFX_COMMAND_FAILED);vkcheck(result,"tensor submit");}
 }
 for(auto&[image,s]:images)image->colorLayout=s.layout;
 for(auto&[image,upload]:uploaded)if(image->pendingUpload==upload)image->pendingUpload.reset();
 for(auto*image:written)image->pendingUpload.reset();
 for(auto&o:t->operations)o.destination->latestCommand=c;
 if(submission)return;
 c->state.store(MINE_GFX_SUBMITTED);d->pending.push_back(c);d->stats.queue_submits++;d->notify();
}
