// SPDX-License-Identifier: MIT -- private Float32 and Float16 tensor resources.
extern "C" int mine_gfx_tensor_create(mine_gfx_device*h,uint32_t width,uint32_t height,uint32_t layers,mine_gfx_target**out,char*diag,size_t cap){
 return mine_gfx_tensor_create_format(h,width,height,layers,125,out,diag,cap);
}
extern "C" int mine_gfx_tensor_create_format(mine_gfx_device*h,uint32_t width,uint32_t height,uint32_t layers,uint32_t pixelFormat,mine_gfx_target**out,char*diag,size_t cap){
 if(out)*out=nullptr;
 return guarded(diag,cap,[&]{
  need(h&&out&&width&&height&&layers,"invalid tensor image arguments");auto d=h->object;std::lock_guard lock(d->mutex);
  need(pixelFormat==125||pixelFormat==115,"tensor image requires RGBA32Float or RGBA16Float");
  bool half=pixelFormat==115;
  if(half&&!d->halfProfile.enabled)throw Error(MINE_GFX_UNSUPPORTED,d->halfProfile.reason);
  VkFormat format=half?VK_FORMAT_R16G16B16A16_SFLOAT:VK_FORMAT_R32G32B32A32_SFLOAT;
  need(width<=d->properties.limits.maxImageDimension2D&&height<=d->properties.limits.maxImageDimension2D&&layers<=d->properties.limits.maxImageArrayLayers,"tensor dimensions exceed device limits");
  VkFormatProperties properties{};vkGetPhysicalDeviceFormatProperties(d->physical,format,&properties);
  VkFormatFeatureFlags required=VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT;
  if(half)required|=VK_FORMAT_FEATURE_TRANSFER_SRC_BIT|VK_FORMAT_FEATURE_TRANSFER_DST_BIT;
  if((properties.optimalTilingFeatures&required)!=required)throw Error(MINE_GFX_UNSUPPORTED,"tensor storage array format is unavailable");
  auto t=std::make_shared<Target>();t->owner=d;t->width=width;t->height=height;t->arrayLength=layers;t->format=pixelFormat;t->tensor=true;t->half=half;
  VkImageCreateInfo image{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};image.imageType=VK_IMAGE_TYPE_2D;image.format=format;image.extent={width,height,1};image.mipLevels=1;image.arrayLayers=layers;image.samples=VK_SAMPLE_COUNT_1_BIT;image.tiling=VK_IMAGE_TILING_OPTIMAL;image.usage=VK_IMAGE_USAGE_STORAGE_BIT|VK_IMAGE_USAGE_TRANSFER_SRC_BIT|VK_IMAGE_USAGE_TRANSFER_DST_BIT;
  VkFormat viewFormat=format;
  if(half){
   // R16G16B16A16_UINT is format-compatible with the SFLOAT image. Writing
   // the integer view stores the already-rounded bits, without format rounding.
   viewFormat=VK_FORMAT_R16G16B16A16_UINT;
   VkFormatProperties viewProperties{};
   vkGetPhysicalDeviceFormatProperties(d->physical,viewFormat,&viewProperties);
   image.flags=VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT;
   VkImageFormatProperties supported{};
   if(!(viewProperties.optimalTilingFeatures&VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT)||
      vkGetPhysicalDeviceImageFormatProperties(d->physical,format,image.imageType,image.tiling,image.usage,image.flags,&supported)!=VK_SUCCESS||
      width>supported.maxExtent.width||height>supported.maxExtent.height||layers>supported.maxArrayLayers)
    throw Error(MINE_GFX_UNSUPPORTED,"binary16 image does not support the exact-bit tensor storage view");
  }
  if (layers == 1 && (properties.optimalTilingFeatures & VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT)) {
   VkImageFormatProperties sampled{};
   VkImageUsageFlags usage = image.usage | VK_IMAGE_USAGE_SAMPLED_BIT;
   if (vkGetPhysicalDeviceImageFormatProperties(d->physical,image.format,image.imageType,image.tiling,usage,image.flags,&sampled) == VK_SUCCESS &&
       width <= sampled.maxExtent.width && height <= sampled.maxExtent.height) {
    image.usage = usage;
    t->sampleable = true;
   }
  }
  vkcheck(vkCreateImage(d->device, &image, nullptr, &t->color.image), "private tensor array image");
  VkMemoryRequirements requirements{};
  vkGetImageMemoryRequirements(d->device, t->color.image, &requirements);
  VkMemoryAllocateInfo allocation{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
  allocation.allocationSize = requirements.size;
  allocation.memoryTypeIndex = d->memoryType(requirements.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
  vkcheck(d->allocateMemory(allocation, t->color.memory, t->color.allocation), "tensor memory");
  vkcheck(vkBindImageMemory(d->device, t->color.image, t->color.memory, 0), "tensor bind memory");
  VkImageViewUsageCreateInfo viewUsage{VK_STRUCTURE_TYPE_IMAGE_VIEW_USAGE_CREATE_INFO};viewUsage.usage=VK_IMAGE_USAGE_STORAGE_BIT;
  VkImageViewCreateInfo view{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};view.image=t->color.image;view.viewType=VK_IMAGE_VIEW_TYPE_2D_ARRAY;view.format=viewFormat;view.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,layers};if(half)view.pNext=&viewUsage;vkcheck(vkCreateImageView(d->device,&view,nullptr,&t->color.view),"tensor array view");*out=new mine_gfx_target{t};d->stats.target_creates++;
 });
}
extern "C" int mine_gfx_tensor_upload(mine_gfx_target*h,const void*data,size_t bytes,char*diag,size_t cap){
 return guarded(diag,cap,[&]{need(h&&data,"invalid tensor upload arguments");auto t=h->object;auto d=t->owner;std::lock_guard lock(d->mutex);need(t->tensor&&!t->external&&bytes==mine_tensor::bytes(t->width,t->height,t->arrayLength,t->half?8:16),"tensor upload byte extent mismatch");auto buffer=allocateBuffer(d,bytes,0,VK_BUFFER_USAGE_TRANSFER_SRC_BIT);memcpy(buffer->mapped,data,bytes);t->pendingUpload=buffer;});
}
extern "C" int mine_gfx_tensor_command_create(mine_gfx_device*h,mine_gfx_command**out,char*diag,size_t cap){
 if(out)*out=nullptr;
 return guarded(diag,cap,[&]{need(h&&out,"invalid tensor command arguments");auto d=h->object;std::lock_guard lock(d->mutex);auto c=std::make_shared<Command>();c->owner=d;c->tensor=std::make_shared<TensorCommand>();*out=new mine_gfx_command{c};d->stats.command_creates++;});
}
extern "C" int mine_gfx_tensor_command_append(mine_gfx_command*h,mine_gfx_target*source,mine_gfx_target*destination,const mine_tensor_options*options,const void*values,size_t count,char*diag,size_t cap){
 return guarded(diag,cap,[&]{need(h&&source&&destination&&options&&(!count||values),"invalid tensor encoding arguments");auto c=activeCommand(h->object);auto d=c->owner;std::lock_guard lock(d->mutex);need(h->object->state.load()==MINE_GFX_ENCODING&&c->tensor&&c->state.load()==MINE_GFX_ENCODING,"tensor encoding requires uncommitted tensor command");auto a=source->object,b=destination->object;need(a->owner==d&&b->owner==d&&a!=b&&a->tensor&&b->tensor&&!a->external&&!b->external,"tensor requires distinct same-device private images");
  need((a->half!=b->half)==(options->operation==MINE_TENSOR_CAST),"tensor dtype may change only through a cast");
  if((a->half||b->half)&&(!mine_tensor_half_operation(options->operation)||options->activation))
   throw Error(MINE_GFX_UNSUPPORTED,"unsupported binary16 tensor operation or fused activation");
  try{mine_tensor::validate(*options,a->width,a->height,a->arrayLength,b->width,b->height,b->arrayLength,count);}catch(const std::invalid_argument&e){throw Error(MINE_GFX_UNSUPPORTED,e.what());}
  need(std::isfinite(options->parameter_a)&&std::isfinite(options->parameter_b),"nonfinite neuron parameters unsupported");need(options->operation!=MINE_TENSOR_RELUN||(options->parameter_a>=0&&options->parameter_b>=0),"negative ReLUN parameters unsupported");need((uint64_t(b->width)+7)/8<=d->properties.limits.maxComputeWorkGroupCount[0]&&(uint64_t(b->height)+7)/8<=d->properties.limits.maxComputeWorkGroupCount[1]&&b->arrayLength<=d->properties.limits.maxComputeWorkGroupCount[2],"tensor dispatch exceeds device limits");need(c->tensor->operations.size()<1024,"tensor command operation bound exceeded");
  const size_t width=a->half?sizeof(uint16_t):sizeof(float);
  const size_t limit=d->properties.limits.maxStorageBufferRange&~size_t(3);
  need(count<=limit/width,"tensor coefficient array exceeds device limit");
  const size_t bytes=count*width,allocation=std::max<size_t>(16,(bytes+3)&~size_t(3));
  auto coefficients=allocateBuffer(d,allocation,0,VK_BUFFER_USAGE_STORAGE_BUFFER_BIT);memset(coefficients->mapped,0,coefficients->size);if(count)memcpy(coefficients->mapped,values,bytes);c->tensor->operations.push_back({a,b,*options,coefficients,count});c->target=b;
 });
}
extern "C" int mine_gfx_tensor_command_append_binary(mine_gfx_command*h,mine_gfx_target*primary,mine_gfx_target*secondary,
                                                    mine_gfx_target*destination,const mine_tensor_binary_options*o,char*diag,size_t cap){
 return guarded(diag,cap,[&]{
  need(h&&primary&&secondary&&destination&&o&&o->struct_size==sizeof(*o),"invalid binary tensor arguments");
  bool matmul=o->operation==MINE_TENSOR_MATMUL;
  need(matmul||o->operation==MINE_TENSOR_ADD||o->operation==MINE_TENSOR_MULTIPLY,"unsupported binary tensor operation");
  auto c=activeCommand(h->object);auto d=c->owner;std::lock_guard lock(d->mutex);
  need(h->object->state.load()==MINE_GFX_ENCODING&&c->tensor&&c->state.load()==MINE_GFX_ENCODING,"binary tensor requires an uncommitted command");
  auto a=primary->object,b=secondary->object,out=destination->object;
  auto image=[&](const Target&t,uint32_t channels,uint32_t batch){
   need(t.owner==d&&t.tensor&&!t.external&&t.format==a->format&&channels&&channels<=INT32_MAX-3&&batch&&
        batch<=INT32_MAX&&t.arrayLength==mine_tensor::layers(channels,batch),"binary tensor image shape, format or device mismatch");
  };
  image(*a,o->primary_channels,o->primary_batch);image(*b,o->secondary_channels,o->secondary_batch);image(*out,o->result_channels,o->result_batch);
  need(a!=out&&b!=out,"binary tensor output must not alias an input");
  auto broadcast=[](uint32_t x,uint32_t y,uint32_t n){return (x==y||x==1||y==1)&&n==std::max(x,y);};
  bool compatible=matmul?
   a->width==b->height&&a->height==out->height&&b->width==out->width:
   broadcast(a->width,b->width,out->width)&&broadcast(a->height,b->height,out->height);
  if(!compatible||!broadcast(o->primary_channels,o->secondary_channels,o->result_channels)||
     !broadcast(o->primary_batch,o->secondary_batch,o->result_batch))
   throw Error(MINE_GFX_UNSUPPORTED,"binary tensor dimensions are incompatible");
  need((uint64_t(out->width)+7)/8<=d->properties.limits.maxComputeWorkGroupCount[0]&&
       (uint64_t(out->height)+7)/8<=d->properties.limits.maxComputeWorkGroupCount[1]&&
       out->arrayLength<=INT32_MAX&&out->arrayLength<=d->properties.limits.maxComputeWorkGroupCount[2],"binary tensor dispatch exceeds device limits");
  need(c->tensor->operations.size()<1024,"tensor command operation bound exceeded");
  TensorOperation op{};op.source=std::move(a);op.secondary=std::move(b);op.destination=out;op.binary=*o;
  c->tensor->operations.push_back(std::move(op));c->target=out;
 });
}
extern "C" int mine_gfx_tensor_command_append_rearrange(mine_gfx_command*h,mine_gfx_target*source,mine_gfx_target*destination,
                                                       const mine_tensor_rearrange_options*o,char*diag,size_t cap){
 return guarded(diag,cap,[&]{
  need(h&&source&&destination&&o&&o->struct_size==sizeof(*o),"invalid tensor layout arguments");
  need(o->operation==MINE_TENSOR_RESHAPE||o->operation==MINE_TENSOR_SWAP_AXES,"unsupported tensor layout operation");
  auto c=activeCommand(h->object);auto d=c->owner;std::lock_guard lock(d->mutex);
  need(h->object->state.load()==MINE_GFX_ENCODING&&c->tensor&&c->state.load()==MINE_GFX_ENCODING,"tensor layout requires an uncommitted command");
  auto a=source->object,out=destination->object;
  need(a!=out,"tensor layout output must not alias its input");
  using Extents=std::array<uint32_t,4>;
  auto dimensions=[&](const Target&t,uint32_t channels,uint32_t batch)->Extents{
   need(t.owner==d&&t.tensor&&!t.external&&t.format==a->format&&channels&&channels<=INT32_MAX-3&&batch&&batch<=INT32_MAX&&
        t.arrayLength<=INT32_MAX&&t.arrayLength==mine_tensor::layers(channels,batch),"tensor layout shape, format or device mismatch");
   return {batch,channels,t.height,t.width};
  };
  auto volume=[](const Extents&dims){
   uint32_t count=1;
   for(uint32_t dim:dims){
    need(dim&&count<=UINT32_MAX/dim,"tensor layout exceeds the shader's linear index range");
    count*=dim;
   }
   return count;
  };
  Extents in=dimensions(*a,o->source_channels,o->source_batch),result=dimensions(*out,o->result_channels,o->result_batch);
  need(volume(in)==volume(result),"tensor layout must preserve element count");
  if(o->operation==MINE_TENSOR_SWAP_AXES){
   need(o->dimension_a<4&&o->dimension_b<4,"tensor layout axis is out of bounds");
   std::swap(in[o->dimension_a],in[o->dimension_b]);
   need(in==result,"tensor transpose output shape mismatch");
  }
  need((uint64_t(out->width)+7)/8<=d->properties.limits.maxComputeWorkGroupCount[0]&&
       (uint64_t(out->height)+7)/8<=d->properties.limits.maxComputeWorkGroupCount[1]&&
       out->arrayLength<=d->properties.limits.maxComputeWorkGroupCount[2],"tensor layout dispatch exceeds device limits");
  need(c->tensor->operations.size()<1024,"tensor command operation bound exceeded");
  TensorOperation op{};op.source=std::move(a);op.destination=out;op.rearrange=*o;
  c->tensor->operations.push_back(std::move(op));c->target=out;
 });
}
extern "C" int mine_gfx_tensor_command_readback(mine_gfx_command*h,void*data,size_t bytes,uint64_t timeout,char*diag,size_t cap){
 if(!h||!data)return guarded(diag,cap,[&]{throw Error(MINE_GFX_INVALID,"invalid tensor readback arguments");});
 std::shared_ptr<Command>copy;auto c=h->object;
 if(!c->children.empty()){mine_gfx_command leaf;int status=guarded(diag,cap,[&]{std::lock_guard lock(c->owner->mutex);need(commandSubmitted(c->state.load()),"compound producer is not successfully submitted");leaf.object=outputCommand(c);});return status?status:mine_gfx_tensor_command_readback(&leaf,data,bytes,timeout,diag,cap);}
 auto d=c->owner;
 int status=guarded(diag,cap,[&]{std::lock_guard lock(d->mutex);const auto image=c->imageOutput();need((c->tensor||c->compute)&&image&&commandSubmitted(c->state.load()),"tensor readback requires a submitted successful producer");auto&t=*image;need(t.tensor&&!t.external&&t.latestCommand.lock()==c,"tensor image is not this command's current output");need(bytes==mine_tensor::bytes(t.width,t.height,t.arrayLength,t.half?8:16),"tensor readback byte extent mismatch");
  if(!c->readbackCommand){
   auto q=std::make_shared<Command>();q->owner=d;q->target=image;q->readback=allocateBuffer(d,bytes,0,VK_BUFFER_USAGE_TRANSFER_DST_BIT);VkCommandPoolCreateInfo pool{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};pool.queueFamilyIndex=d->family;vkcheck(vkCreateCommandPool(d->device,&pool,nullptr,&q->pool),"tensor read pool");VkCommandBufferAllocateInfo allocation{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};allocation.commandPool=q->pool;allocation.level=VK_COMMAND_BUFFER_LEVEL_PRIMARY;allocation.commandBufferCount=1;vkcheck(vkAllocateCommandBuffers(d->device,&allocation,&q->command),"tensor read command");VkFenceCreateInfo fence{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};vkcheck(vkCreateFence(d->device,&fence,nullptr,&q->fence),"tensor read fence");VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};begin.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;vkcheck(vkBeginCommandBuffer(q->command,&begin),"tensor read begin");
   VkImageMemoryBarrier image{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};image.oldLayout=t.colorLayout;image.newLayout=VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;image.srcAccessMask=VK_ACCESS_MEMORY_WRITE_BIT|VK_ACCESS_MEMORY_READ_BIT;image.dstAccessMask=VK_ACCESS_TRANSFER_READ_BIT;image.srcQueueFamilyIndex=image.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;image.image=t.color.image;image.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,t.arrayLength};vkCmdPipelineBarrier(q->command,VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT,0,0,nullptr,0,nullptr,1,&image);VkBufferImageCopy region{};region.imageSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,t.arrayLength};region.imageExtent={t.width,t.height,1};vkCmdCopyImageToBuffer(q->command,t.color.image,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,q->readback->buffer,1,&region);VkBufferMemoryBarrier host{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};host.srcAccessMask=VK_ACCESS_TRANSFER_WRITE_BIT;host.dstAccessMask=VK_ACCESS_HOST_READ_BIT;host.srcQueueFamilyIndex=host.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;host.buffer=q->readback->buffer;host.size=VK_WHOLE_SIZE;vkCmdPipelineBarrier(q->command,VK_PIPELINE_STAGE_TRANSFER_BIT,VK_PIPELINE_STAGE_HOST_BIT,0,0,nullptr,1,&host,0,nullptr);vkcheck(vkEndCommandBuffer(q->command),"tensor read end");VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};submit.commandBufferCount=1;submit.pCommandBuffers=&q->command;vkcheck(vkQueueSubmit(d->queue,1,&submit,q->fence),"tensor explicit read submit");q->state.store(MINE_GFX_SUBMITTED);d->pending.push_back(q);d->stats.queue_submits++;d->interopStats.cpu_readbacks++;d->interopStats.cpu_readback_bytes+=bytes;t.colorLayout=VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;c->readbackCommand=q;d->notify();
  }copy=c->readbackCommand;
 });if(status)return status;mine_gfx_command wrapper{copy};status=mine_gfx_command_finish(&wrapper,timeout,diag,cap);if(status)return status;memcpy(data,copy->readback->mapped,bytes);return MINE_GFX_OK;
}
