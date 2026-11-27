// SPDX-License-Identifier: MIT -- true packed binary16 private image, not an f32 shadow.
extern "C" int mine_gfx_half_image_create(mine_gfx_device*h,uint32_t width,uint32_t height,mine_gfx_target**out,char*diag,size_t cap){
 if(out)*out=nullptr;
 return guarded(diag,cap,[&]{
  need(h&&out&&width&&height,"invalid half image arguments");auto d=h->object;std::lock_guard lock(d->mutex);
  if(!d->halfProfile.enabled)throw Error(MINE_GFX_UNSUPPORTED,d->halfProfile.reason);
  need(width<=d->properties.limits.maxImageDimension2D&&height<=d->properties.limits.maxImageDimension2D,"half dimensions exceed device limits");
  VkFormatProperties properties{};vkGetPhysicalDeviceFormatProperties(d->physical,VK_FORMAT_R16G16B16A16_SFLOAT,&properties);VkFormatFeatureFlags required=VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT|VK_FORMAT_FEATURE_TRANSFER_SRC_BIT|VK_FORMAT_FEATURE_TRANSFER_DST_BIT;
  if((properties.optimalTilingFeatures&required)!=required)throw Error(MINE_GFX_UNSUPPORTED,"RGBA16Float storage/transfer format unavailable");
  auto t=std::make_shared<Target>();t->owner=d;t->width=width;t->height=height;t->format=115;t->half=true;
  VkImageUsageFlags usage=VK_IMAGE_USAGE_STORAGE_BIT|VK_IMAGE_USAGE_TRANSFER_SRC_BIT|VK_IMAGE_USAGE_TRANSFER_DST_BIT;
  VkImageFormatProperties sampled{};
  if((properties.optimalTilingFeatures&VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT)&&
     vkGetPhysicalDeviceImageFormatProperties(d->physical,VK_FORMAT_R16G16B16A16_SFLOAT,VK_IMAGE_TYPE_2D,VK_IMAGE_TILING_OPTIMAL,usage|VK_IMAGE_USAGE_SAMPLED_BIT,0,&sampled)==VK_SUCCESS&&
     width<=sampled.maxExtent.width&&height<=sampled.maxExtent.height){usage|=VK_IMAGE_USAGE_SAMPLED_BIT;t->sampleable=true;}
  allocateAttachment(*d,t->color,width,height,VK_FORMAT_R16G16B16A16_SFLOAT,usage,VK_IMAGE_ASPECT_COLOR_BIT);
  *out=new mine_gfx_target{t};d->stats.target_creates++;
 });
}
