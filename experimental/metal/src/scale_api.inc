// SPDX-License-Identifier: MIT -- own deferred packed resampler entry points.
extern "C" int mine_gfx_scale_command_create(mine_gfx_device*h,mine_gfx_command**out,char*diag,size_t cap){
 return mine_gfx_scale_command_create_options(h,MINE_GFX_READBACK,out,diag,cap);
}
extern "C" int mine_gfx_scale_command_create_options(mine_gfx_device *h,uint32_t flags,
    mine_gfx_command **out,char *diag,size_t cap) {
 if(out)*out=nullptr;
 return guarded(diag,cap,[&]{
  need(h&&out&&!(flags&~MINE_GFX_READBACK),"invalid scale command options");
  auto d=h->object;
  std::lock_guard lock(d->mutex);
  auto c=std::make_shared<Command>();
  c->owner=d;
  c->options.flags=flags;
  c->scale=std::make_shared<ScaleCommand>();
  *out=new mine_gfx_command{c};
  d->stats.command_creates++;
 });
}
static int appendImageFilter(mine_gfx_command*h,mine_gfx_target*source,mine_gfx_target*destination,uint32_t kind,float sigma,uint32_t clampEdge,char*diag,size_t cap){
 return guarded(diag,cap,[&]{need(h&&source&&destination&&(kind==1||kind==2||kind==3),"invalid resampling arguments");auto c=activeCommand(h->object);auto d=c->owner;std::lock_guard lock(d->mutex);need(h->object->state.load()==MINE_GFX_ENCODING&&c->scale&&!c->scale->failed&&c->state.load()==MINE_GFX_ENCODING,"resampling requires an encoding scale command; render/compute encoder mixing is unsupported");need(c->scale->operations.empty(),"packed scale command currently admits one MPS operation; multiple public destination producer views are not implemented");auto a=source->object,b=destination->object;need(a->owner==d&&b->owner==d&&a!=b&&!a->tensor&&!b->tensor&&a->arrayLength==1&&b->arrayLength==1&&a->format==b->format&&(a->format==70||a->format==80),"resampling requires distinct same-device same-format packed images");
  if(kind==3)need(std::isfinite(sigma)&&sigma>0.0f&&sigma<=1024&&clampEdge<=1&&a->width==b->width&&a->height==b->height,"Gaussian blur requires a positive finite filter width and equal-sized images");
  if(kind==2)need(uint64_t(a->width)<=uint64_t(b->width)*8&&uint64_t(a->height)<=uint64_t(b->height)*8,"Lanczos reduction exceeds complete bounded three-lobe support");
  VkFormatProperties format{};vkGetPhysicalDeviceFormatProperties(d->physical,a->format==80?VK_FORMAT_B8G8R8A8_UNORM:VK_FORMAT_R8G8B8A8_UNORM,&format);need(format.optimalTilingFeatures&VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT,"resampler source format cannot be sampled");if(kind==1)need(format.optimalTilingFeatures&VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT,"bilinear format cannot be linearly sampled");
  c->scale->operations.push_back({a,b,kind,sigma,clampEdge,{a->width,a->height}});c->target=b;
 });
}
extern "C" int mine_gfx_scale_command_append(mine_gfx_command*h,mine_gfx_target*a,mine_gfx_target*b,uint32_t kind,char*diag,size_t cap){
 return appendImageFilter(h,a,b,kind,0,0,diag,cap);
}
extern "C" int mine_gfx_gaussian_command_append(mine_gfx_command*h,mine_gfx_target*a,mine_gfx_target*b,float sigma,uint32_t clampEdge,char*diag,size_t cap){
 return appendImageFilter(h,a,b,3,sigma,clampEdge,diag,cap);
}
extern "C" int mine_gfx_spatial_scale_command_append(mine_gfx_command *handle,
    mine_gfx_target *source,mine_gfx_target *destination,uint32_t width,uint32_t height,
    char *diag,size_t cap) {
 return guarded(diag,cap,[&]{
  need(handle&&source&&destination&&width&&height,"invalid spatial scaler arguments");
  auto command=activeCommand(handle->object);
  auto device=command->owner;
  std::lock_guard lock(device->mutex);
  need(handle->object->state.load()==MINE_GFX_ENCODING&&command->state.load()==MINE_GFX_ENCODING&&
       command->scale&&!command->scale->failed&&command->scale->operations.empty(),
       "spatial scaling requires an empty encoding scale command");
  auto input=source->object,output=destination->object;
  const bool unorm=(input->format==70||input->format==80)&&(output->format==70||output->format==80);
  const bool half=input->format==115&&output->format==115;
  need(input->owner==device&&output->owner==device&&input!=output&&(unorm||half)&&
       input->arrayLength==1&&input->mipLevels==1&&!input->cubeTexture&&
       input->samples==VK_SAMPLE_COUNT_1_BIT&&!input->videoFrame.opaque&&!input->importedVideo&&
       output->framebuffer&&output->arrayLength==1&&output->mipLevels==1&&!output->cubeTexture&&
       width<=input->width&&height<=input->height&&width<=output->width&&height<=output->height,
       "spatial scaling requires matching single-sample color textures and a valid upscale region");
  VkFormatProperties properties{};
  vkGetPhysicalDeviceFormatProperties(device->physical,sampledColorFormat(input->format),&properties);
  need(properties.optimalTilingFeatures&VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT,
       "spatial scaler input cannot be sampled");
  command->scale->operations.push_back({input,output,2,0,0,{width,height}});
  command->target=std::move(output);
 });
}
