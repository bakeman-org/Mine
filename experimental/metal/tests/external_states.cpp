/* SPDX-License-Identifier: MIT -- copied review cases with fail-closed assertions.
 * CPU state machine only; no Vulkan instance/device/ICD/window is created. */
#include "graphics.cpp"
#include <sys/eventfd.h>
static unsigned calls=0,failAt=0,created=0,destroyed=0,memoryCalls=0;static int dmaSeed=-1;
static unsigned commandPools=0,commandFences=0,poolResets=0,fenceResets=0,poolDestroys=0,fenceDestroys=0;
static unsigned descriptorCreates=0,descriptorResets=0,descriptorDestroys=0;
static VkResult resetResult=VK_SUCCESS;
static VkResult submitResult=VK_SUCCESS;
static uint32_t submittedBuffers=0;
static std::map<VkFence,VkResult> fenceStatuses;
extern "C" VKAPI_ATTR VkResult VKAPI_CALL vkGetFenceStatus(VkDevice,VkFence fence) {
    return fenceStatuses.at(fence);
}
extern "C" VKAPI_ATTR VkResult VKAPI_CALL vkQueueSubmit(VkQueue,uint32_t count,const VkSubmitInfo *submit,VkFence){
 submittedBuffers=count==1?submit->commandBufferCount:0;
 return submitResult;
}
extern "C" VKAPI_ATTR VkResult VKAPI_CALL vkCreateCommandPool(VkDevice,const VkCommandPoolCreateInfo*,const VkAllocationCallbacks*,VkCommandPool*out){*out=(VkCommandPool)(uintptr_t)(++commandPools);return VK_SUCCESS;}
extern "C" VKAPI_ATTR VkResult VKAPI_CALL vkAllocateCommandBuffers(VkDevice,const VkCommandBufferAllocateInfo*,VkCommandBuffer*out){*out=(VkCommandBuffer)(uintptr_t)commandPools;return VK_SUCCESS;}
extern "C" VKAPI_ATTR VkResult VKAPI_CALL vkCreateFence(VkDevice,const VkFenceCreateInfo*,const VkAllocationCallbacks*,VkFence*out){*out=(VkFence)(uintptr_t)(++commandFences);return VK_SUCCESS;}
extern "C" VKAPI_ATTR VkResult VKAPI_CALL vkResetCommandPool(VkDevice,VkCommandPool,VkCommandPoolResetFlags){poolResets++;return resetResult;}
extern "C" VKAPI_ATTR VkResult VKAPI_CALL vkResetFences(VkDevice,uint32_t,const VkFence*){fenceResets++;return resetResult;}
extern "C" VKAPI_ATTR void VKAPI_CALL vkDestroyCommandPool(VkDevice,VkCommandPool,const VkAllocationCallbacks*){poolDestroys++;}
extern "C" VKAPI_ATTR void VKAPI_CALL vkDestroyFence(VkDevice,VkFence,const VkAllocationCallbacks*){fenceDestroys++;}
extern "C" VKAPI_ATTR VkResult VKAPI_CALL vkCreateDescriptorPool(VkDevice,const VkDescriptorPoolCreateInfo*,const VkAllocationCallbacks*,VkDescriptorPool*out){*out=(VkDescriptorPool)(uintptr_t)(++descriptorCreates);return VK_SUCCESS;}
extern "C" VKAPI_ATTR VkResult VKAPI_CALL vkResetDescriptorPool(VkDevice,VkDescriptorPool,VkDescriptorPoolResetFlags){descriptorResets++;return VK_SUCCESS;}
extern "C" VKAPI_ATTR void VKAPI_CALL vkDestroyDescriptorPool(VkDevice,VkDescriptorPool,const VkAllocationCallbacks*){descriptorDestroys++;}
extern "C" VKAPI_ATTR VkResult VKAPI_CALL vkCreateSemaphore(VkDevice,const VkSemaphoreCreateInfo*,const VkAllocationCallbacks*,VkSemaphore*out){*out=(VkSemaphore)(uintptr_t)(++created);return VK_SUCCESS;}
extern "C" VKAPI_ATTR void VKAPI_CALL vkDestroySemaphore(VkDevice,VkSemaphore,const VkAllocationCallbacks*){destroyed++;}
extern "C" VKAPI_ATTR void VKAPI_CALL vkGetImageSubresourceLayout(VkDevice,VkImage,const VkImageSubresource*,VkSubresourceLayout*out){*out={};out->rowPitch=4;out->size=4;}
static VkResult VKAPI_CALL importMock(VkDevice,const VkImportSemaphoreFdInfoKHR*in){++calls;if(calls==failAt)return VK_ERROR_INVALID_EXTERNAL_HANDLE;if(in->fd>=0)close(in->fd);return VK_SUCCESS;}
static VkResult VKAPI_CALL fenceFail(VkDevice,const VkSemaphoreGetFdInfoKHR*,int*){return VK_ERROR_TOO_MANY_OBJECTS;}
static VkResult VKAPI_CALL memoryMock(VkDevice,const VkMemoryGetFdInfoKHR*,int*out){memoryCalls++;*out=dup(dmaSeed);return *out<0?VK_ERROR_TOO_MANY_OBJECTS:VK_SUCCESS;}
static unsigned checks=0;static void check(bool ok,const char*name){checks++;if(!ok)throw std::runtime_error(name);}
static std::shared_ptr<Target>target(const std::shared_ptr<Device>&d){auto t=std::make_shared<Target>();t->owner=d;t->external=t->externalOwned=true;t->width=t->height=1;t->format=80;t->colorLayout=VK_IMAGE_LAYOUT_GENERAL;return t;}
static std::shared_ptr<Command>command(const std::shared_ptr<Device>&d,const std::shared_ptr<Target>&t){auto c=std::make_shared<Command>();c->owner=d;c->target=t;c->state=MINE_GFX_SUBMITTED;t->latestCommand=c;return c;}
static void closeDescriptor(mine_gfx_dmabuf&desc){for(int fd:desc.fds)if(fd>=0)close(fd);if(desc.sync_fd>=0)close(desc.sync_fd);}
static mine_gfx_dmabuf descriptor(){mine_gfx_dmabuf x{};x.struct_size=sizeof(x);std::fill(std::begin(x.fds),std::end(x.fds),-1);x.sync_fd=-1;return x;}
int main(){try{
 {
  auto device=std::make_shared<Device>();
  const Device::ComputeDescriptorCapacity small{2,2,0,0,0};
  auto program=std::make_shared<ComputeCode>();
  auto makeDescriptorLeaf=[&](const std::shared_ptr<ComputeCode> &code){
   auto leaf=makeComputeLeaf(device);
   leaf->compute->operations.emplace_back().code=code;
   auto &pool=leaf->compute->descriptors;
   acquireComputeDescriptors(*device,*leaf->compute,small,1);
   if(pool.groups.empty())pool.groups.push_back({code,{(VkDescriptorSet)(uintptr_t)descriptorCreates}});
   return leaf;
  };
  auto original=makeDescriptorLeaf(program);
  const auto previousPool=original->compute->descriptors.pool;
  const auto previousSets=original->compute->descriptors.groups[0].sets;
  auto held=original;
  original->state=MINE_GFX_COMPLETED;
  original.reset();
  check(device->idleComputeDescriptorCount==0,"a held compute descriptor pool is not returned by completion alone");
  held.reset();
  check(descriptorResets==0&&device->idleComputeDescriptorCount==1,"completed final compute reference returns intact descriptors");
  auto different=makeDescriptorLeaf(std::make_shared<ComputeCode>());
  check(different->compute->descriptors.pool!=previousPool&&device->idleComputeDescriptorCount==1,
        "equal capacities with a different layout do not share descriptor sets");
  different.reset();
  auto reused=makeDescriptorLeaf(program);
  check(reused->compute->descriptors.pool==previousPool&&reused->compute->descriptors.groups[0].sets==previousSets&&
        descriptorCreates==2,"an exact layout match reuses the retired descriptor set handles");
  reused->state=MINE_GFX_COMMAND_FAILED;
  reused.reset();
  check(descriptorResets==0&&descriptorDestroys==2&&device->idleComputeDescriptorCount==0,"a failed or unsubmitted leaf destroys its descriptor pool");
  std::vector<std::shared_ptr<Command>> leaves;
  const size_t limit=device->idleComputeDescriptors.size();
  for(size_t i=0;i<=limit;++i){
   auto leaf=makeDescriptorLeaf(program);
   leaf->state=MINE_GFX_COMPLETED;
   leaves.push_back(std::move(leaf));
  }
  leaves.clear();
  check(device->idleComputeDescriptorCount==limit,"compute descriptor cache remains bounded");
  device.reset();
  check(descriptorCreates==descriptorDestroys,"all descriptor pools are destroyed on final device teardown");
 }
 {
  auto poolDevice=std::make_shared<Device>();
  auto leaf=std::make_shared<Command>();leaf->owner=poolDevice;
  check(!acquireCommandResources(leaf),"first command allocates resources");
  auto retained=leaf;auto oldPool=leaf->pool;leaf->state=MINE_GFX_COMPLETED;leaf.reset();
  check(poolResets==0&&fenceResets==0&&poolDevice->idleCommandCount==0,"completed command retains its resources while referenced");
  retained.reset();check(poolResets==1&&fenceResets==1&&poolDevice->idleCommandCount==1,"last completed reference resets and returns resources once");
  leaf=std::make_shared<Command>();leaf->owner=poolDevice;
  check(acquireCommandResources(leaf)&&leaf->pool==oldPool&&commandPools==1&&commandFences==1,"next command reuses same-device retired resources");
  leaf.reset();check(poolDevice->idleCommandCount==0&&poolDestroys==1&&fenceDestroys==1,"unsubmitted encoding resources are destroyed without caching");
  leaf=std::make_shared<Command>();leaf->owner=poolDevice;acquireCommandResources(leaf);leaf->state=MINE_GFX_COMMAND_FAILED;leaf.reset();
  check(poolDevice->idleCommandCount==0&&poolDestroys==2&&fenceDestroys==2,"failed command resources never enter cache");
  leaf=std::make_shared<Command>();leaf->owner=poolDevice;acquireCommandResources(leaf);leaf->state=MINE_GFX_COMPLETED;resetResult=VK_ERROR_DEVICE_LOST;leaf.reset();resetResult=VK_SUCCESS;
  check(poolDevice->idleCommandCount==0&&poolDestroys==3&&fenceDestroys==3,"reset failure destroys resources instead of reusing them");
  std::vector<std::shared_ptr<Command>> batch;
  const auto limit=poolDevice->idleCommandResources.size();
  for(size_t i=0;i<limit+2;i++){leaf=std::make_shared<Command>();leaf->owner=poolDevice;acquireCommandResources(leaf);leaf->state=MINE_GFX_COMPLETED;batch.push_back(std::move(leaf));}
  batch.clear();check(poolDevice->idleCommandCount==limit,"retired command cache remains bounded");
  poolDevice.reset();check(poolDestroys==commandPools&&fenceDestroys==commandFences,"device teardown destroys every allocated command resource");
  printf("{\"case\":\"command_resource_retirement\",\"CPU_only\":true,\"final_reference_required\":true,\"failed_work_reused\":false,\"bounded_cache\":true,\"pools_created\":%u,\"pools_destroyed\":%u}\n",commandPools,poolDestroys);
 }
 {
  auto device=std::make_shared<Device>();
  auto image=std::make_shared<Target>();
  image->owner=device;
  image->colorLayout=VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
  image->depthLayout=VK_IMAGE_LAYOUT_UNDEFINED;
  auto upload=std::make_shared<Buffer>();
  upload->owner=device;
  image->pendingUpload=upload;
  auto producer=command(device,image);
  std::array<std::shared_ptr<Command>,2> leaves;
  QueueSubmissionBatch submission(*device);
  for(auto &leaf:leaves){
   leaf=std::make_shared<Command>();
   leaf->owner=device;
   leaf->target=image;
   acquireCommandResources(leaf,false);
   submission.remember(image.get());
   submission.add(leaf);
   image->colorLayout=VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
   image->depthLayout=VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL;
   image->latestCommand=leaf;
   image->pendingUpload.reset();
  }
  bool rejected=false;
  submitResult=VK_ERROR_OUT_OF_DEVICE_MEMORY;
  try{ submission.flush(); }catch(const Error &){ rejected=true; }
  submitResult=VK_SUCCESS;
  check(rejected&&submittedBuffers==2&&device->pending.empty()&&!device->stats.queue_submits,
        "driver submission failure cannot publish unfinished leaves");
  for(auto &leaf:leaves)check(leaf->state==MINE_GFX_COMMAND_FAILED,"rejected leaf is terminal");
  check(image->colorLayout==VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL&&
        image->depthLayout==VK_IMAGE_LAYOUT_UNDEFINED&&
        image->latestCommand.lock()==producer&&image->pendingUpload==upload,
        "rejected run restores initial image layout, upload and producer");
 }
 {
  auto device=std::make_shared<Device>();
  auto batch=std::make_shared<BatchCompletion>(device->device);
  batch->fence=reinterpret_cast<VkFence>(uintptr_t(101));
  for (unsigned i=0; i<4; ++i) {
   auto command=std::make_shared<Command>();
   command->owner=device;
   command->state=MINE_GFX_SUBMITTED;
   if (i<2) command->batchCompletion=batch;
   else command->fence=reinterpret_cast<VkFence>(uintptr_t(100+i));
   fenceStatuses[command->completionFence()]=VK_NOT_READY;
   device->pending.push_back(std::move(command));
  }
  std::vector<std::shared_ptr<Command>> retired;
  retireQueuePrefixLocked(*device,retired);
  check(retired.empty()&&device->pending.size()==4&&device->stats.completion_polls==1,
        "an unsignaled queue head suppresses later driver polls");
  fenceStatuses[batch->fence]=VK_SUCCESS;
  retireQueuePrefixLocked(*device,retired);
  check(retired.size()==2&&device->pending.size()==2&&device->stats.completion_polls==3&&
        retired[0]->state==MINE_GFX_COMPLETED&&retired[1]->state==MINE_GFX_COMPLETED,
        "one shared fence retires both batch leaves before the first blocked leaf");
  for (const auto &command:device->pending) fenceStatuses[command->fence]=VK_ERROR_DEVICE_LOST;
  retireQueuePrefixLocked(*device,retired);
  check(retired.size()==4&&device->pending.empty()&&device->stats.completion_polls==5&&
        retired[2]->state==MINE_GFX_COMMAND_FAILED&&retired[3]->failure==VK_ERROR_DEVICE_LOST,
        "driver failure still retires and fails the work that cannot complete");
  fenceStatuses.clear();
 }
 auto d=std::make_shared<Device>();d->importSemaphoreFd=importMock;d->getSemaphoreFd=fenceFail;d->getMemoryFd=memoryMock;dmaSeed=eventfd(0,EFD_CLOEXEC|EFD_NONBLOCK);check(dmaSeed>=0,"eventfd");
 auto t=target(d);for(unsigned i=0;i<2;i++){auto r=std::make_shared<ExternalRead>();r->target=t;r->importFd=eventfd(0,EFD_CLOEXEC|EFD_NONBLOCK);check(r->importFd>=0,"reader fd");t->readers.push_back(r);}auto first=t->readers[0],second=t->readers[1];failAt=2;
 auto failed=command(d,t);bool threw=false;try{importConsumers(*failed,*t);}catch(const Error&){threw=true;}check(threw&&first->importFd==-1&&second->importFd>=0&&t->externalSyncFailed,"partial imports poison target");failed.reset();auto retry=command(d,t);calls=0;failAt=0;bool blocked=false;try{importConsumers(*retry,*t);}catch(const Error&e){blocked=e.code==MINE_GFX_FAILED;}check(blocked&&calls==0&&retry->consumerSemaphores.empty(),"retry cannot omit consumed dependency");
 printf("{\"case\":\"partial_import_failure_then_retry\",\"CPU_only\":true,\"retry_blocked\":true,\"retry_imports\":%u,\"destroyed_semaphores\":%u}\n",calls,destroyed);
 char diagnostic[256];mine_gfx_command handle{retry};retry->state=MINE_GFX_ENCODING;check(mine_gfx_command_commit(&handle,diagnostic,sizeof(diagnostic))==MINE_GFX_FAILED,"poisoned commit rejects before Vulkan allocation");retry->state=MINE_GFX_SUBMITTED;retry->readback=std::make_shared<Buffer>();retry->readback->owner=d;retry->readback->size=4;unsigned char bytes[4]{};check(mine_gfx_command_readback(&handle,bytes,sizeof(bytes),0,diagnostic,sizeof(diagnostic))==MINE_GFX_FAILED&&mine_gfx_command_state(&handle)==MINE_GFX_COMMAND_FAILED,"cached readback and state still check poison");auto desc=descriptor();check(mine_gfx_command_export_dmabuf(&handle,&desc,diagnostic,sizeof(diagnostic))==MINE_GFX_FAILED&&memoryCalls==0,"poison export rejects before Vulkan memory export");handle.object.reset();retry.reset();first->target.reset();second->target.reset();t->readers.clear();first.reset();second.reset();t.reset();
 t=target(d);auto importedReader=std::make_shared<ExternalRead>();importedReader->target=t;importedReader->importFd=eventfd(0,EFD_CLOEXEC|EFD_NONBLOCK);t->readers.push_back(importedReader);auto notSubmitted=command(d,t);importConsumers(*notSubmitted,*t);check(t->externalSyncFailed&&importedReader->importFd==-1,"successful imports remain closed until submit publication");notSubmitted.reset();auto later=command(d,t);handle.object=later;later->state=MINE_GFX_ENCODING;check(mine_gfx_command_commit(&handle,diagnostic,sizeof(diagnostic))==MINE_GFX_FAILED,"unsubmitted imported waits cannot be bypassed by another commit");later->state=MINE_GFX_SUBMITTED;desc=descriptor();check(mine_gfx_command_export_dmabuf(&handle,&desc,diagnostic,sizeof(diagnostic))==MINE_GFX_FAILED,"unsubmitted imported waits cannot be bypassed by export");printf("{\"case\":\"successful_import_then_attempt_abandoned\",\"CPU_only\":true,\"new_commit_blocked\":true,\"new_export_blocked\":true,\"GPU_submit_attempted\":false}\n");handle.object.reset();later.reset();importedReader->target.reset();importedReader.reset();t.reset();
 t=target(d);t->availabilityFd=eventfd(1,EFD_CLOEXEC|EFD_NONBLOCK);check(t->availabilityFd>=0,"old fence");auto original=command(d,t);Command copy;copy.owner=d;copy.target=t;copy.producerSemaphore=(VkSemaphore)(uintptr_t)999;bool publicationFailed=false;try{publishAvailability(copy,*t);}catch(const Error&){publicationFailed=true;}
 handle.object=original;desc=descriptor();int exported=mine_gfx_command_export_dmabuf(&handle,&desc,diagnostic,sizeof(diagnostic));check(publicationFailed&&t->externalSyncFailed&&t->availabilityFd==-1&&exported==MINE_GFX_FAILED&&memoryCalls==0,"post submit publication fails closed");
 printf("{\"case\":\"post_copy_availability_publication_failure\",\"CPU_only\":true,\"old_fence_retained\":false,\"export_return\":%d,\"stale_export_allowed\":false,\"GPU_race_reproduced\":false}\n",exported);
 handle.object.reset();original.reset();copy.target.reset();t.reset();
 t=target(d);original=command(d,t);handle.object=original;desc=descriptor();check(mine_gfx_command_export_dmabuf(&handle,&desc,diagnostic,sizeof(diagnostic))==0&&d->activeExternalLeases.size()==1,"export pins active allocation");closeDescriptor(desc);std::weak_ptr<Target>weak=t;handle.object.reset();original.reset();t.reset();check(!weak.expired(),"active lease survives every producer handle release");
 auto recovery=command(d,weak.lock());handle.object=recovery;check(mine_gfx_command_release_dmabuf(&handle,-1,diagnostic,sizeof(diagnostic))==0&&d->activeExternalLeases.empty(),"safe before-read cancellation releases active pin");handle.object.reset();recovery.reset();for(auto&r:d->externalReads)r->target.reset();d->externalReads.clear();check(weak.expired(),"stub cancellation cleanup releases allocation");
 printf("{\"case\":\"unsafe_consumer_lease_lifetime\",\"CPU_only\":true,\"retained_without_producer_handles\":true,\"cleanup\":\"explicit cancellation before any GPU read in this stub test\",\"unsafe_unknown_fence_not_claimed_retired\":true}\n");
 close(dmaSeed);printf("{\"checks\":%u,\"failures\":0,\"CPU_only\":true,\"GPU_device_created\":false}\n",checks);return 0;
 }catch(const std::exception&e){fprintf(stderr,"state error regression failed: %s\n",e.what());return 1;}}
