// SPDX-License-Identifier: MIT -- Compute on the existing graphics Vulkan device and queue.
#include "compute_subrange.inc"
struct ComputeCode:Track {
 VkDevice device{};VkPipelineLayout layout{};VkPipeline pipeline{};
 std::vector<uint32_t> subrangeWords;
 std::mutex subrangeMutex;
 std::list<std::pair<ComputeSubranges,std::shared_ptr<SubrangePipeline>>> subranges;
 std::array<VkDescriptorSetLayout,3>sets{};std::array<uint32_t,3>local{};
 uint32_t setCount=2;
 bool fullWorkgroups=false,regions=false,source=false,indirectOnly=false;
 std::vector<VkSampler>samplers;
 std::vector<mine_air_resource>resources;std::string entry;
 VkFormatFeatureFlags sampledFeatures=VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT;
 ComputeCode():Track(3){}
 ~ComputeCode(){if(pipeline)vkDestroyPipeline(device,pipeline,nullptr);if(layout)vkDestroyPipelineLayout(device,layout,nullptr);for(auto set:sets)if(set)vkDestroyDescriptorSetLayout(device,set,nullptr);for(auto sampler:samplers)if(sampler)vkDestroySampler(device,sampler,nullptr);}
};
struct ComputeResource {
 mine_air_resource info{};std::shared_ptr<Buffer>buffer;std::shared_ptr<Target>image;uint64_t offset=0,size=0;
};
// std430 uint3 members begin at successive 16-byte offsets.
struct ComputeDispatchPush {
 std::array<uint32_t,3> extent{}; uint32_t pad0=0;
 std::array<uint32_t,3> threadOrigin{}; uint32_t pad1=0;
 std::array<uint32_t,3> groupOrigin{}; uint32_t pad2=0;
 std::array<uint32_t,3> groupCount{}; uint32_t pad3=0;
 std::array<uint32_t,3> requestedLocal{};
};
static_assert(sizeof(ComputeDispatchPush)==76);
struct ComputeRegion {
 std::shared_ptr<ComputeCode> code;
 std::shared_ptr<SubrangePipeline> subrange;
 ComputeDispatchPush push;
 std::array<uint32_t,3> groups{};
};
struct ComputeRangeMask {
 struct Record {
  std::array<uint32_t,3> groups;
  uint32_t slot;
 };
 static_assert(sizeof(Record)==16);
 std::shared_ptr<Buffer> source, output;
 std::vector<Record> records;
 uint64_t offset=0;
 uint32_t capacity=0;
};
struct ComputeOperation : ComputeRegion {
 enum Kind {Dispatch,BufferToImage,ImageToBuffer,ImageToImage,GenerateMipmaps,BufferToBuffer,Barrier,RangeMask} kind=Dispatch;
 std::vector<ComputeResource> resources;
 std::vector<ComputeRegion> tails;
 std::shared_ptr<Buffer>buffer;std::shared_ptr<Target>image,source;
 mine_gfx_subresource destination{},sourceRegion{};
 uint32_t width=0,height=0;
 uint64_t offset=0,row=0,bufferSize=0;
 std::shared_ptr<Buffer>sourceBuffer;
 std::shared_ptr<Buffer>indirectBuffer;
 uint64_t indirectOffset=0;
 std::shared_ptr<ComputeRangeMask> range;
 uint32_t rangeSlot=0;
 VkBufferCopy bufferCopy{};
};
static void createComputePipeline(Device &device,const ComputeCode &code,
        const uint32_t *words,size_t bytes,VkPipeline &pipeline,const ArchiveSelection &archive = {}) {
    const auto flags=archivePipelineFlags(device,archive);
    VkShaderModuleCreateInfo shaderInfo{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};
    shaderInfo.codeSize=bytes;shaderInfo.pCode=words;
    VkShaderModule shader{};
    vkcheck(vkCreateShaderModule(device.device,&shaderInfo,nullptr,&shader),"compute SPIR-V module");
    VkComputePipelineCreateInfo info{VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO};
    info.flags=flags;
    info.layout=code.layout;
    info.stage.sType=VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    info.stage.stage=VK_SHADER_STAGE_COMPUTE_BIT;
    info.stage.module=shader;info.stage.pName=code.entry.c_str();
    const auto status=vkCreateComputePipelines(device.device,archive.archive ? archive.cache() : device.driverCache,
                                               1,&info,nullptr,&pipeline);
    vkDestroyShaderModule(device.device,shader,nullptr);
    checkArchivePipeline(status,"same-device compute pipeline");
    if (!archive.archive) device.scheduleDriverCache();
    device.pipelineCreates.fetch_add(1,std::memory_order_relaxed);
}
static std::shared_ptr<SubrangePipeline> computeSubrangePipeline(Device &device,ComputeCode &code,
                                                                  const ComputeSubranges &ranges) {
    std::lock_guard lock(code.subrangeMutex);
    auto &cache=code.subranges;
    for(auto entry=cache.begin();entry!=cache.end();++entry) if(entry->first==ranges) {
        cache.splice(cache.begin(),cache,entry);
        device.pipelineHits.fetch_add(1,std::memory_order_relaxed);
        return cache.front().second;
    }
    auto words=relocateComputeBlocks(code.subrangeWords,ranges);
    auto variant=std::make_shared<SubrangePipeline>();
    variant->device=device.device;
    createComputePipeline(device,code,words.data(),words.size()*sizeof(uint32_t),variant->pipeline);
    cache.emplace_front(ranges,variant);
    // In-flight operations retain evicted pipelines until their GPU fence completes.
    if(cache.size()>64)cache.pop_back();
    return variant;
}
struct ComputeBatch:Track {
 VkDevice device{};Device::ComputeDescriptorPool descriptors;
 std::mutex recordingMutex;
 bool recordingClosed=false;
 std::vector<ComputeOperation>operations;std::vector<std::shared_ptr<Buffer>>uploads;
 std::vector<std::shared_ptr<ComputeRangeMask>> ranges;
 size_t encoderBegin=0;
 ComputeBatch():Track(4){}
 ~ComputeBatch(){if(descriptors.pool)vkDestroyDescriptorPool(device,descriptors.pool,nullptr);}
};
void recycleComputeDescriptors(Command &command) {
 auto &descriptors=command.compute->descriptors;
 if(descriptors.groups.empty())return;
 auto &device=*command.owner;
 // The successful fence and command-buffer retirement make the sets safe to
 // update. Reuse the sets with the same ordered layouts after rebinding every resource.
 Device::ComputeDescriptorPool retired;
 {
  std::lock_guard lock(device.computeDescriptorMutex);
  const size_t limit=device.idleComputeDescriptors.size();
  const size_t slot=device.idleComputeDescriptorCount<limit ? device.idleComputeDescriptorCount++
      : device.nextComputeDescriptorEviction++%limit;
  auto &idle=device.idleComputeDescriptors[slot];
  retired=std::move(idle);
  idle.pool=std::exchange(descriptors.pool,VK_NULL_HANDLE);
  idle.groups=std::move(descriptors.groups);
 }
 if(retired.pool)vkDestroyDescriptorPool(device.device,retired.pool,nullptr);
}
static bool matchesComputeDescriptorGroups(const Device::ComputeDescriptorPool &pool,const ComputeBatch &batch) {
 size_t index=0;
 auto matches=[&](const auto &code) {
  return index<pool.groups.size()&&pool.groups[index++].code==code;
 };
 for(const auto &op:batch.operations) if(op.code) {
  if(!matches(op.code))return false;
  for(const auto &tail:op.tails)
   if(!tail.code->samplers.empty()&&!matches(tail.code))return false;
 }
 return index==pool.groups.size();
}
static void acquireComputeDescriptors(Device &device,ComputeBatch &batch,Device::ComputeDescriptorCapacity wanted,
                                      size_t groupCount) {
 if(wanted.cacheable()) {
  std::lock_guard lock(device.computeDescriptorMutex);
  for(size_t i=0;i<device.idleComputeDescriptorCount;++i) {
   auto &idle=device.idleComputeDescriptors[i];
   if(idle.groups.size()!=groupCount||!matchesComputeDescriptorGroups(idle,batch))continue;
   batch.descriptors.pool=std::exchange(idle.pool,VK_NULL_HANDLE);
   batch.descriptors.groups=std::move(idle.groups);
   auto &last=device.idleComputeDescriptors[--device.idleComputeDescriptorCount];
   if(&idle!=&last) {
    idle.pool=std::exchange(last.pool,VK_NULL_HANDLE);
    idle.groups=std::move(last.groups);
   }
   return;
  }
 }
 // Reserve after lookup so borrowing an exact descriptor shape needs no allocation.
 if(wanted.cacheable())batch.descriptors.groups.reserve(groupCount);
 std::array<VkDescriptorPoolSize,4> sizes{};
 uint32_t sizeCount=0;
 if(wanted.buffers)sizes[sizeCount++]={VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,wanted.buffers};
 if(wanted.storageImages)sizes[sizeCount++]={VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,wanted.storageImages};
 if(wanted.sampledImages)sizes[sizeCount++]={VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,wanted.sampledImages};
 if(wanted.samplers)sizes[sizeCount++]={VK_DESCRIPTOR_TYPE_SAMPLER,wanted.samplers};
 VkDescriptorPoolCreateInfo descriptors{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};
 descriptors.maxSets=wanted.sets;
 descriptors.poolSizeCount=sizeCount;
 descriptors.pPoolSizes=sizes.data();
 vkcheck(vkCreateDescriptorPool(device.device,&descriptors,nullptr,&batch.descriptors.pool),"compute descriptor pool");
}
std::shared_ptr<Target> computeWriteOutput(const ComputeOperation &op) {
    for (auto i=op.resources.rbegin();i!=op.resources.rend();++i)
        if (i->image&&(i->info.access&MINE_AIR_WRITE)) return i->image;
    return {};
}
std::shared_ptr<Target> lastComputeOutput(const ComputeBatch &batch) {
    for (auto i=batch.operations.rbegin();i!=batch.operations.rend();++i)
        if (auto image=computeWriteOutput(*i)) return image;
    return {};
}
std::shared_ptr<Command> makeComputeLeaf(const std::shared_ptr<Device> &device) {
    auto command=std::make_shared<Command>();
    command->owner=device;
    command->compute=std::make_shared<ComputeBatch>();
    command->compute->device=device->device;
    return command;
}
const mine_gfx_compute_limits &computeLimits(Device &d) {
    if (d.computeCapabilities.execution_width)
        return d.computeCapabilities;

    if (!d.queueCompute)
        throw Error(MINE_GFX_UNSUPPORTED, "graphics queue has no compute capability");

    VkPhysicalDeviceSubgroupProperties subgroup{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_PROPERTIES};
    VkPhysicalDeviceProperties2 properties{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2};
    properties.pNext = &subgroup;
    vkGetPhysicalDeviceProperties2(d.physical, &properties);
    if (!subgroup.subgroupSize || !(subgroup.supportedStages & VK_SHADER_STAGE_COMPUTE_BIT))
        throw Error(MINE_GFX_UNSUPPORTED, "compute subgroup width unavailable");

    const auto &limits = d.properties.limits;
    auto &result = d.computeCapabilities;
    result.max_threads = std::min(1024u, limits.maxComputeWorkGroupInvocations);
    result.execution_width = subgroup.subgroupSize;
    for (size_t axis = 0; axis < 3; ++axis)
        result.local[axis] = std::min(limits.maxComputeWorkGroupSize[axis], result.max_threads);
    std::copy_n(limits.maxComputeWorkGroupCount, 3, result.groups);
    return result;
}
VkSampler constexprSampler(Device &d,const mine_air_sampler &sampler) {
 need(sampler.mag_filter<=1 && sampler.min_filter==sampler.mag_filter &&
      sampler.address_s<=3 && sampler.address_t<=3 &&
      sampler.address_r<=3 && sampler.pixel_coordinates<=1 &&
      (!sampler.pixel_coordinates || (sampler.address_s<=1 && sampler.address_t<=1)) &&
      !sampler.lod_min_half_bits && sampler.lod_max_half_bits<=0x7bff,"invalid AIR constexpr sampler state");
 constexpr VkSamplerAddressMode modes[]={VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER,
     VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,VK_SAMPLER_ADDRESS_MODE_REPEAT,VK_SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT};
 VkSamplerCreateInfo info{VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO};
 info.magFilter=info.minFilter=sampler.mag_filter?VK_FILTER_LINEAR:VK_FILTER_NEAREST;
 info.mipmapMode=VK_SAMPLER_MIPMAP_MODE_NEAREST;
 info.addressModeU=modes[sampler.address_s];
 info.addressModeV=modes[sampler.address_t];
 info.addressModeW=modes[sampler.address_r];
 info.borderColor=VK_BORDER_COLOR_FLOAT_TRANSPARENT_BLACK;
 info.unnormalizedCoordinates=sampler.pixel_coordinates;
 // The admitted shader and view use only mip zero. Zero clamps also satisfy
 // the Vulkan unnormalized-coordinate sampler requirements.
 VkSampler result{};
 vkcheck(vkCreateSampler(d.device,&info,nullptr,&result),"AIR constexpr sampler");
 return result;
}
size_t sourceLocalSizeWord(const uint32_t *words,size_t wordCount,const char *entry) {
    need(words[0]==spv::MagicNumber,"invalid source compute SPIR-V header");
    uint32_t function=0;
    for(size_t offset=5;offset<wordCount;) {
        const uint32_t count=words[offset]>>16;
        need(count&&count<=wordCount-offset,"invalid source compute SPIR-V instruction");
        const auto opcode=spv::Op(words[offset]&0xffff);
        const auto *inst=words+offset;
        if(opcode==spv::Op::OpEntryPoint&&count>=4&&inst[1]==uint32_t(spv::ExecutionModel::GLCompute)) {
            const auto *name=reinterpret_cast<const char *>(inst+3);
            need(std::memchr(name,0,(count-3)*sizeof(*words)),"unterminated source compute entry name");
            if(std::strcmp(name,entry)==0) function=inst[2];
        }
        if(opcode==spv::Op::OpExecutionMode&&count>=3&&function&&inst[1]==function&&
           inst[2]==uint32_t(spv::ExecutionMode::LocalSize)) {
            need(count==6&&inst[3]==1&&inst[4]==1&&inst[5]==1,"source compute requires canonical LocalSize {1,1,1}");
            return offset+3;
        }
        offset+=count;
    }
    throw Error(MINE_GFX_INVALID,"source compute entry has no LocalSize execution mode");
}
struct ComputeProgramInput {
    const uint32_t *words=nullptr;
    size_t bytes=0;
    const char *entry=nullptr;
    const mine_air_resource *resources=nullptr;
    size_t count=0;
    uint32_t requirements=0;
    const uint32_t *local=nullptr;
    const mine_air_sampler *samplers=nullptr;
    size_t samplerCount=0;
    bool source=false, cacheable=true, regions=false, indirectOnly=false;
};
std::shared_ptr<ComputeCode>computeProgram(Device&d,const ComputeProgramInput &input,
                                          const mine_gfx_archive_use *archiveUse = nullptr){
 auto [words,bytes,entry,resources,count,requirements,local,samplers,samplerCount,source,cacheable,regions,indirectOnly]=input;
 need(words&&bytes>=20&&bytes%4==0&&entry&&*entry&&local&&(!count||resources)&&(!samplerCount||samplers),
     "invalid compute module metadata");
 if(requirements&~(MINE_AIR_REQUIRE_FLOAT16_IEEE|MINE_AIR_REQUIRE_FLOAT32_DENORM|MINE_AIR_REQUIRE_FLOAT32_SOFTWARE_FTZ|MINE_AIR_REQUIRE_FULL_WORKGROUPS|MINE_AIR_REQUIRE_STORAGE8))throw Error(MINE_GFX_UNSUPPORTED,"unknown compute device requirements");
 need(!(requirements&(MINE_AIR_REQUIRE_FLOAT32_DENORM|MINE_AIR_REQUIRE_FLOAT32_SOFTWARE_FTZ))||(requirements&MINE_AIR_REQUIRE_FLOAT16_IEEE),"invalid compute float profile requirements");
 need(!((requirements&MINE_AIR_REQUIRE_FLOAT32_DENORM)&&(requirements&MINE_AIR_REQUIRE_FLOAT32_SOFTWARE_FTZ)),"conflicting compute f32 preserve/flush requirements");
 std::vector<uint32_t>profileWords;
 if((requirements&MINE_AIR_REQUIRE_STORAGE8) && !d.storage8)
     throw Error(MINE_GFX_UNSUPPORTED,"AIR byte buffer requires storageBuffer8BitAccess");
 if(requirements&MINE_AIR_REQUIRE_FLOAT16_IEEE){std::string reason;if(!mine_half::specialize(d.halfProfile,requirements&MINE_AIR_REQUIRE_FLOAT32_DENORM,words,bytes/4,profileWords,reason,requirements&MINE_AIR_REQUIRE_FLOAT32_SOFTWARE_FTZ))throw Error(MINE_GFX_UNSUPPORTED,reason);words=profileWords.data();bytes=profileWords.size()*4;}
 auto limits=computeLimits(d);uint32_t one[3]={1,1,1};mine_compute::grid(one,local,false,limits.local,limits.max_threads,limits.groups);
 const size_t keyHeader[]={bytes,count,samplerCount,requirements,source,regions};
 std::string key(reinterpret_cast<const char*>(keyHeader),sizeof(keyHeader));
 key.append(reinterpret_cast<const char*>(words),bytes);
 if(count)key.append(reinterpret_cast<const char*>(resources),count*sizeof(*resources));
 if(samplerCount)key.append(reinterpret_cast<const char*>(samplers),samplerCount*sizeof(*samplers));
 key.append(reinterpret_cast<const char*>(local),12);
 key.append(entry);
 auto archive=selectArchive(d,archiveUse,'C',key);
 auto existing=cacheable?d.computeCodes.find(key):d.computeCodes.end();
 if(existing!=d.computeCodes.end()&&!archive.add){d.pipelineHits.fetch_add(1,std::memory_order_relaxed);return existing->second;}
 std::vector<uint32_t> localWords;
 if(source) {
  const size_t offset=sourceLocalSizeWord(words,bytes/sizeof(*words),entry);
  if(!std::equal(local,local+3,one)) {
   localWords.assign(words,words+bytes/sizeof(*words));
   std::copy_n(local,3,localWords.begin()+offset);
   words=localWords.data();
  }
 }
 if(existing!=d.computeCodes.end()) {
  VkPipeline compiled{};
  createComputePipeline(d,*existing->second,words,bytes,compiled,archive);
  vkDestroyPipeline(d.device,compiled,nullptr);
  archive.record();
  d.pipelineHits.fetch_add(1,std::memory_order_relaxed);
  return existing->second;
 }
 auto code=std::make_shared<ComputeCode>();code->device=d.device;code->entry=entry;std::copy(local,local+3,code->local.begin());if(count)code->resources.assign(resources,resources+count);
 code->regions=regions;
 code->source=source;
 code->indirectOnly=indirectOnly;
 code->fullWorkgroups=(requirements&MINE_AIR_REQUIRE_FULL_WORKGROUPS)!=0;
 std::array<std::vector<VkDescriptorSetLayoutBinding>,3>bindings;std::set<std::pair<uint32_t,uint32_t>>used;
 uint32_t sampledImages=0,storageImages=0;
 for(auto&r:code->resources){
  need(!r.reserved&&r.access&&!(r.access&~3u)&&used.emplace(r.descriptor_set,r.binding).second,"invalid/duplicate AIR descriptor metadata");
  VkDescriptorSetLayoutBinding b{};b.binding=r.binding;b.descriptorCount=1;b.stageFlags=VK_SHADER_STAGE_COMPUTE_BIT;
  if(r.kind==MINE_AIR_RESOURCE_BUFFER){need(r.descriptor_set==0&&r.components==1&&(r.scalar_kind==MINE_AIR_U8 ? r.stride==1 && (requirements&MINE_AIR_REQUIRE_STORAGE8) : r.stride>=4 && r.stride%4==0)&&r.binding<31,"unsupported AIR buffer layout");b.descriptorType=VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;}
  else if(r.kind==MINE_AIR_RESOURCE_IMAGE_2D){
   const bool formatless=r.image_format==MINE_AIR_IMAGE_NONE&&r.access==MINE_AIR_WRITE&&
       (r.scalar_kind==MINE_AIR_F32||r.scalar_kind==MINE_AIR_F16);
   const bool typed=(r.image_format==MINE_AIR_IMAGE_RGBA32_FLOAT&&r.scalar_kind==MINE_AIR_F32)||
       (r.image_format==MINE_AIR_IMAGE_RGBA16_FLOAT&&r.scalar_kind==MINE_AIR_F16);
   need(r.descriptor_set==1&&(typed||formatless)&&r.components==4&&r.binding<128,"unsupported compute storage image layout");
   if(formatless&&!d.coreFeatures.shaderStorageImageWriteWithoutFormat)
    throw Error(MINE_GFX_UNSUPPORTED,"GPU cannot write storage images without a shader format");
   b.descriptorType=VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
   storageImages++;
  }
  else if(r.kind==MINE_AIR_RESOURCE_SAMPLED_IMAGE_2D){
   need(r.descriptor_set==1 && ((r.image_format==MINE_AIR_IMAGE_RGBA32_FLOAT&&r.scalar_kind==MINE_AIR_F32)||
        (r.image_format==MINE_AIR_IMAGE_RGBA16_FLOAT&&r.scalar_kind==MINE_AIR_F16)) &&
        r.access==MINE_AIR_READ && r.components==4 && r.binding<128,"unsupported AIR sampled image layout");
   b.descriptorType=VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE;
   sampledImages++;
  }
  else throw Error(MINE_GFX_UNSUPPORTED,"unsupported AIR resource kind");
  bindings[r.descriptor_set].push_back(b);
 }
 const auto &vkLimits=d.properties.limits;
 if(bindings[0].size()>vkLimits.maxPerStageDescriptorStorageBuffers || bindings[0].size()>vkLimits.maxDescriptorSetStorageBuffers ||
    storageImages>vkLimits.maxPerStageDescriptorStorageImages || storageImages>vkLimits.maxDescriptorSetStorageImages ||
    sampledImages>vkLimits.maxPerStageDescriptorSampledImages || sampledImages>vkLimits.maxDescriptorSetSampledImages ||
    samplerCount>vkLimits.maxPerStageDescriptorSamplers || samplerCount>vkLimits.maxDescriptorSetSamplers ||
    count+samplerCount>vkLimits.maxPerStageResources || (samplerCount && vkLimits.maxBoundDescriptorSets<3))
  throw Error(MINE_GFX_UNSUPPORTED,"AIR descriptors exceed device limits");
 // Shader component type does not force a particular sampled pixel format.
 // Validate the actual bound allocation and its requested filters at dispatch.
 for(size_t i=0;i<samplerCount;i++)if(samplers[i].mag_filter==1)
  code->sampledFeatures|=VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT;
 if(samplerCount) {
  code->setCount=3;
  code->samplers.resize(samplerCount);
  for(size_t i=0;i<samplerCount;i++) {
   const auto &sampler=samplers[i];
   need(sampler.descriptor_set==2 && sampler.binding<128 &&
        used.emplace(2,sampler.binding).second,"invalid AIR compute constexpr sampler binding");
   code->samplers[i]=constexprSampler(d,sampler);
   bindings[2].push_back({sampler.binding,VK_DESCRIPTOR_TYPE_SAMPLER,1,VK_SHADER_STAGE_COMPUTE_BIT,&code->samplers[i]});
  }
 }
 for(unsigned i=0;i<code->setCount;i++){VkDescriptorSetLayoutCreateInfo info{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};info.bindingCount=bindings[i].size();info.pBindings=bindings[i].data();vkcheck(vkCreateDescriptorSetLayout(d.device,&info,nullptr,&code->sets[i]),"compute descriptor layout");}
 VkPushConstantRange push{VK_SHADER_STAGE_COMPUTE_BIT,0,regions?uint32_t(sizeof(ComputeDispatchPush)):12u};VkPipelineLayoutCreateInfo layout{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};layout.setLayoutCount=code->setCount;layout.pSetLayouts=code->sets.data();layout.pushConstantRangeCount=1;layout.pPushConstantRanges=&push;vkcheck(vkCreatePipelineLayout(d.device,&layout,nullptr,&code->layout),"compute pipeline layout");
 if(!source&&!bindings[0].empty())code->subrangeWords.assign(words,words+bytes/sizeof(*words));
 createComputePipeline(d,*code,words,bytes,code->pipeline,archive);
 archive.record();
 if(cacheable) d.computeCodes.emplace(std::move(key),code);
 return code;
}
std::shared_ptr<ComputeCode>computeProgram(Device&d,const mine_air_module*module,
                                          const mine_gfx_archive_use *archive = nullptr,bool indirect=false){
 need(module&&bool(mine_air_module_flags(module)&MINE_AIR_DISPATCH_GUARD)!=indirect,
      "AIR indirect dispatch requires native workgroup geometry; direct dispatch requires a bounds-aware module");
 if (mine_air_module_dynamic_threadgroup_mask(module)) throw Error(MINE_GFX_INVALID,"compute requires dispatch-time threadgroup memory lengths");
 if(mine_air_module_workgroup_bytes(module)>d.properties.limits.maxComputeSharedMemorySize)
     throw Error(MINE_GFX_UNSUPPORTED,"total threadgroup memory exceeds device limit");
 ComputeProgramInput input;
 input.words=mine_air_module_words(module,&input.bytes);
 input.entry=mine_air_module_entry(module);
 input.resources=mine_air_module_resources(module,&input.count);
 input.requirements=mine_air_module_requirements(module);
 input.regions=(input.requirements&MINE_AIR_REQUIRE_FULL_WORKGROUPS) && (mine_air_module_flags(module)&MINE_AIR_DISPATCH_REGIONS);
 input.indirectOnly=indirect;
 input.local=mine_air_module_local_size(module);
 // Per-dispatch allocations use the bridge's bounded retained pipeline variants.
 input.cacheable=!mine_air_module_has_sized_threadgroup(module);
 input.samplers=mine_air_module_samplers(module,&input.samplerCount);
 return computeProgram(d,input,archive);
}
void requireComputeImage(const Target&t){need((t.tensor||t.half)&&!t.external&&(t.format==125||t.format==115)&&t.arrayLength==1,"AIR compute requires same-device private single-layer RGBA16Float/32Float 2D image");}
uint32_t blitPixelBytes(const Target &target,bool write) {
 if(target.framebuffer&&(!write||target.uploadable))return colorPixelBytes(target.format);
 if(target.blittable) return colorPixelBytes(target.format);
 requireComputeImage(target);
 return target.half ? 8 : 16;
}
VkImageView computeView(Target&t){
 requireComputeImage(t);if(t.computeView)return t.computeView;
 VkImageViewCreateInfo view{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};view.image=t.color.image;view.viewType=VK_IMAGE_VIEW_TYPE_2D;view.format=t.half?VK_FORMAT_R16G16B16A16_SFLOAT:VK_FORMAT_R32G32B32A32_SFLOAT;view.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1};vkcheck(vkCreateImageView(t.owner->device,&view,nullptr,&t.computeView),"AIR 2D image view");return t.computeView;
}
void requireComputeStorage(Target &target,uint32_t format) {
 if(!target.shaderWritable) requireComputeImage(target);
 if(format==MINE_AIR_IMAGE_NONE) {
  if(!supportsFormatlessStorageWrite(*target.owner,sampledColorFormat(target.format)))
   throw Error(MINE_GFX_UNSUPPORTED,"bound texture format does not support formatless compute writes");
 } else {
  need(target.format==(format==MINE_AIR_IMAGE_RGBA16_FLOAT?115u:125u),"bound image storage format differs from AIR reflection");
 }
}
VkImageView computeStorageView(Target &target) {
 return target.shaderWritable?target.color.view:computeView(target);
}
#include "compute_video.inc"
VkFormat computeSampleFormat(const Target&t){
 auto format=sampledColorFormat(t.format);
 if(format==VK_FORMAT_UNDEFINED)
  throw Error(MINE_GFX_UNSUPPORTED,"AIR sampling requires a supported floating/UNORM 2D image");
 return format;
}
VkFormatFeatureFlags modifierFormatFeatures(Device &device,VkFormat format,uint64_t modifier) {
 std::lock_guard lock(device.formatFeaturesMutex);
 const auto key=std::pair{format,modifier};
 if(const auto found=device.modifierSamplingFeatures.find(key);found!=device.modifierSamplingFeatures.end())
  return found->second;
 VkDrmFormatModifierPropertiesListEXT list{VK_STRUCTURE_TYPE_DRM_FORMAT_MODIFIER_PROPERTIES_LIST_EXT};
 VkFormatProperties2 properties{VK_STRUCTURE_TYPE_FORMAT_PROPERTIES_2,&list};
 vkGetPhysicalDeviceFormatProperties2(device.physical,format,&properties);
 std::vector<VkDrmFormatModifierPropertiesEXT> modifiers(list.drmFormatModifierCount);
 list.pDrmFormatModifierProperties=modifiers.data();
 vkGetPhysicalDeviceFormatProperties2(device.physical,format,&properties);
 VkFormatFeatureFlags features=0;
 for(const auto &entry:modifiers)if(entry.drmFormatModifier==modifier) {
  features=entry.drmFormatModifierTilingFeatures;
  break;
 }
 device.modifierSamplingFeatures.emplace(key,features);
 return features;
}
void requireComputeSampled(const Target&t,VkFormatFeatureFlags required){
 need(t.sampleable&&t.arrayLength==1&&!t.arrayTexture,"AIR sampling requires a sampled single-layer 2D allocation");
 VkFormat format=computeSampleFormat(t);VkFormatFeatureFlags supported=0;
 if(t.importedVideo)supported=t.importedSamplingFeatures;
 else if(t.external)supported=modifierFormatFeatures(*t.owner,format,t.modifier);
 else supported=optimalFormatFeatures(*t.owner,format);
 if((supported&required)!=required)throw Error(MINE_GFX_UNSUPPORTED,"AIR sampled allocation does not support the requested sampler/filter");
}
VkImageView computeSampledView(Target&t){
 if(t.videoFrame.opaque||t.importedVideo){need(t.computeView,"decoded plane has no 2D sampling view");return t.computeView;}
 if(t.tensor||t.half)return computeView(t);
 return t.sampledView();
}
#include "compute_image_sync.inc"
#include "compute_buffer_sync.inc"
#include "compute_buffer_copies.inc"
#include "compute_icb_range_spv.h"

static void prepareComputeRanges(const std::shared_ptr<Device> &device,ComputeBatch &batch) {
 if(batch.ranges.empty())return;
 for(auto &range:batch.ranges)range->records.clear();
 for(auto &op:batch.operations) {
  if(op.kind!=ComputeOperation::Dispatch||!op.range)continue;
  auto &records=op.range->records;
  op.indirectOffset=uint64_t(records.size())*sizeof(VkDispatchIndirectCommand);
  records.push_back({op.groups,op.rangeSlot});
  for(const auto &tail:op.tails)records.push_back({tail.groups,op.rangeSlot});
 }
 const auto &limits=device->properties.limits;
 const uint32_t local[]={64,1,1};
 const mine_air_resource bindings[]={
  {0,0,0,MINE_AIR_RESOURCE_BUFFER,MINE_AIR_READ,MINE_AIR_U32,1,4,0,0},
  {1,0,1,MINE_AIR_RESOURCE_BUFFER,MINE_AIR_READ,MINE_AIR_U32,1,4,0,0},
  {2,0,2,MINE_AIR_RESOURCE_BUFFER,MINE_AIR_WRITE,MINE_AIR_U32,1,4,0,0},
 };
 for(auto &op:batch.operations) {
  if(op.kind!=ComputeOperation::RangeMask)continue;
  auto &range=*op.range;
  auto records=std::move(range.records);
  if(records.empty())continue;
  const uint64_t count=records.size();
  const uint64_t inputBytes=count*sizeof(ComputeRangeMask::Record), outputBytes=count*sizeof(VkDispatchIndirectCommand);
  const uint64_t leading=range.offset%limits.minStorageBufferOffsetAlignment;
  need(count<=UINT32_MAX/3 && (count+63)/64<=limits.maxComputeWorkGroupCount[0] &&
       inputBytes<=limits.maxStorageBufferRange && outputBytes<=limits.maxStorageBufferRange &&
       leading+8<=limits.maxStorageBufferRange,"compute indirect command selection exceeds device limits");
  auto table=allocateBuffer(device,inputBytes,MINE_GFX_STORAGE_BUFFER,VK_BUFFER_USAGE_STORAGE_BUFFER_BIT);
  std::memcpy(table->mapped,records.data(),inputBytes);
  range.output=allocateBuffer(device,outputBytes,MINE_GFX_PRIVATE_BUFFER|MINE_GFX_STORAGE_BUFFER|MINE_GFX_INDIRECT_BUFFER,
      VK_BUFFER_USAGE_STORAGE_BUFFER_BIT|VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT,false,PrivateBufferInitialization::Deferred);
  ComputeProgramInput program{compute_icb_range_spv,sizeof(compute_icb_range_spv),"main",bindings,3,0,local};
  op.code=computeProgram(*device,program);
  op.resources={{bindings[0],range.source,{},range.offset-leading,leading+8},
                {bindings[1],std::move(table),{},0,inputBytes},
                {bindings[2],range.output,{},0,outputBytes}};
  op.groups={uint32_t((count+63)/64),1,1};
  op.push.extent={uint32_t(count),uint32_t(leading/4),range.capacity};
 }
 for(auto &op:batch.operations)
  if(op.kind==ComputeOperation::Dispatch&&op.range)op.indirectBuffer=op.range->output;
}

void commitCompute(const std::shared_ptr<Command>&c,QueueSubmissionBatch *submission=nullptr){
 auto d=c->owner;auto batch=c->compute;need(bool(batch),"missing compute batch");auto start=Clock::now();
 VideoReadSet videoReads;
 ForeignVideoReadSet foreignReads;
 prepareComputeRanges(d,*batch);
 acquireCommandResources(c,!submission);
 uint64_t setCount=0,bufferCount=0,imageCount=0,sampledCount=0,samplerCount=0;
 size_t mostBindings=0,groupCount=0;
 for(auto &op : batch->operations) if(op.code) {
  // A variant's immutable samplers belong to its own descriptor layout.
  // Without immutable samplers every exact-size variant can reuse one set.
  const unsigned copies=op.code->samplers.empty()?1:1+op.tails.size();
  groupCount+=copies;
  setCount+=copies*op.code->setCount;
  samplerCount+=copies*op.code->samplers.size();
  mostBindings=std::max(mostBindings,op.resources.size());
  for(auto &resource : op.resources) {
   if(resource.buffer) bufferCount+=copies;
   else if(resource.info.kind==MINE_AIR_RESOURCE_SAMPLED_IMAGE_2D) sampledCount+=copies;
   else imageCount+=copies;
  }
 }
 if(setCount) {
  need(std::max({setCount,bufferCount,imageCount,sampledCount,samplerCount})<=UINT32_MAX,
       "compute descriptors exceed Vulkan pool count range");
  acquireComputeDescriptors(*d,*batch,{uint32_t(setCount),uint32_t(bufferCount),uint32_t(imageCount),
                                      uint32_t(sampledCount),uint32_t(samplerCount)},groupCount);
 }
 std::vector<VkDescriptorBufferInfo> buffers(mostBindings);
 std::vector<VkDescriptorImageInfo> views(mostBindings);
 std::vector<VkWriteDescriptorSet> writes(mostBindings);
 size_t groupIndex=0;
 VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};begin.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;vkcheck(vkBeginCommandBuffer(c->command,&begin),"compute begin");
 recordPassFenceWaits(*c);
 ComputeBufferSync bufferSync(c->command,batch->operations);
 ComputeBufferCopies bufferCopies(c->command,bufferSync);
 ComputeImageSync imageSync(*c);
 auto subresource=[](mine_gfx_subresource region){
  return VkImageSubresourceRange{VK_IMAGE_ASPECT_COLOR_BIT,region.level,1,region.slice,1};
 };
 std::map<Target*,std::shared_ptr<Buffer>>uploaded;std::set<Target*>written;
 auto upload=[&](Target&t){
  if(!t.pendingUpload||uploaded.contains(&t)||written.contains(&t))return;
  if(!t.framebuffer)requireComputeImage(t);
  // Queuing the submission makes the CPU writes to this private staging
  // buffer visible before the copy. No GPU command can write the buffer.
  auto b=t.pendingUpload;batch->uploads.push_back(b);uploaded.emplace(&t,b);
  imageSync.use(t,subresource({}),VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,VK_ACCESS_TRANSFER_WRITE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);
  imageSync.flush();
  VkBufferImageCopy copy{};copy.imageSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,1};copy.imageExtent={t.width,t.height,1};vkCmdCopyBufferToImage(c->command,b->buffer,t.color.image,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1,&copy);
  imageSync.markWritten(t);written.insert(&t);
 };
 for(auto position=batch->operations.cbegin();position!=batch->operations.cend();) {
  const auto &o=*position;
  if(o.kind==ComputeOperation::BufferToBuffer) {
   position=bufferCopies.record(position,batch->operations.cend());
   continue;
  }
  ++position;
  if(o.kind==ComputeOperation::RangeMask&&!o.code)continue;
  if(o.kind==ComputeOperation::Barrier) {
   constexpr VkPipelineStageFlags stages=VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT|VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT;
   VkMemoryBarrier barrier{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
   barrier.srcAccessMask=VK_ACCESS_SHADER_WRITE_BIT;
   barrier.dstAccessMask=VK_ACCESS_SHADER_READ_BIT|VK_ACCESS_SHADER_WRITE_BIT|VK_ACCESS_INDIRECT_COMMAND_READ_BIT;
   vkCmdPipelineBarrier(c->command,stages,stages,0,1,&barrier,0,nullptr,0,nullptr);
   continue;
  }
  bufferSync.before(o);
  if(o.kind==ComputeOperation::GenerateMipmaps) {
   auto &texture=*o.image;
   upload(texture);
   need(imageSync.initialized(texture),"mipmap base level is uninitialized");
   imageSync.use(texture,{VK_IMAGE_ASPECT_COLOR_BIT,1,texture.mipLevels-1,0,texture.arrayLength},
       VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,VK_ACCESS_TRANSFER_WRITE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);
   for(uint32_t level=1;level<texture.mipLevels;++level){
    imageSync.use(texture,{VK_IMAGE_ASPECT_COLOR_BIT,level-1,1,0,texture.arrayLength},
        VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,VK_ACCESS_TRANSFER_READ_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);
    imageSync.flush();
    VkImageBlit region{};
    region.srcSubresource={VK_IMAGE_ASPECT_COLOR_BIT,level-1,0,texture.arrayLength};
    region.dstSubresource={VK_IMAGE_ASPECT_COLOR_BIT,level,0,texture.arrayLength};
    region.srcOffsets[1]={int32_t(texture.mipWidth(level-1)),int32_t(texture.mipHeight(level-1)),1};
    region.dstOffsets[1]={int32_t(texture.mipWidth(level)),int32_t(texture.mipHeight(level)),1};
    vkCmdBlitImage(c->command,texture.color.image,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
        texture.color.image,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1,&region,VK_FILTER_LINEAR);
   }
   written.insert(&texture);
   continue;
  }
  if(o.kind==ComputeOperation::ImageToImage){
   auto &source=*o.source,&destination=*o.image;
   upload(source);
   need(imageSync.initialized(source),"texture blit source is uninitialized");
   upload(destination);
   constexpr auto sourceLayout=VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
   constexpr auto destinationLayout=VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
   imageSync.use(source,subresource(o.sourceRegion),sourceLayout,VK_ACCESS_TRANSFER_READ_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);
   imageSync.use(destination,subresource(o.destination),destinationLayout,VK_ACCESS_TRANSFER_WRITE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);
   imageSync.flush();
   VkImageCopy copy{};
   copy.srcSubresource={VK_IMAGE_ASPECT_COLOR_BIT,o.sourceRegion.level,o.sourceRegion.slice,1};
   copy.dstSubresource={VK_IMAGE_ASPECT_COLOR_BIT,o.destination.level,o.destination.slice,1};
   copy.srcOffset={int32_t(o.sourceRegion.x),int32_t(o.sourceRegion.y),0};
   copy.dstOffset={int32_t(o.destination.x),int32_t(o.destination.y),0};
   copy.extent={o.width,o.height,1};
   vkCmdCopyImage(c->command,source.color.image,sourceLayout,destination.color.image,destinationLayout,1,&copy);
   imageSync.markWritten(destination);written.insert(&destination);
   continue;
  }
  if(o.kind==ComputeOperation::BufferToImage||o.kind==ComputeOperation::ImageToBuffer){
   auto&t=*o.image;
   const bool write=o.kind==ComputeOperation::BufferToImage;
   upload(t);
   VkBufferImageCopy copy{};
   copy.bufferOffset=o.offset;
   copy.bufferRowLength=o.row/blitPixelBytes(t,write);
   copy.imageSubresource={VK_IMAGE_ASPECT_COLOR_BIT,o.destination.level,o.destination.slice,1};
   copy.imageOffset={int32_t(o.destination.x),int32_t(o.destination.y),0};
   copy.imageExtent={o.width,o.height,1};
   if(!write)need(imageSync.initialized(t),"compute blit source is uninitialized");
   const auto layout=write?VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL:VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
   imageSync.use(t,subresource(o.destination),layout,write?VK_ACCESS_TRANSFER_WRITE_BIT:VK_ACCESS_TRANSFER_READ_BIT,
       VK_PIPELINE_STAGE_TRANSFER_BIT);
   imageSync.flush();
   if(write){
    vkCmdCopyBufferToImage(c->command,o.buffer->buffer,t.color.image,layout,1,&copy);
    imageSync.markWritten(t);written.insert(&t);
   } else vkCmdCopyImageToBuffer(c->command,t.color.image,layout,o.buffer->buffer,1,&copy);
   continue;
  }
  struct ImageAccess {
   VkAccessFlags flags=0;
   bool storage=false,sampled=false;
   VkImageLayout layout() const {return storage?VK_IMAGE_LAYOUT_GENERAL:VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;}
  };
  std::map<Target*,ImageAccess>accesses;
  for(auto&r:o.resources){VkAccessFlags access=(r.info.access&MINE_AIR_READ?VK_ACCESS_SHADER_READ_BIT:0)|(r.info.access&MINE_AIR_WRITE?VK_ACCESS_SHADER_WRITE_BIT:0);
   if(!r.buffer) {
    if(r.image->videoFrame.opaque){videoReads.use(c->command,r.image->videoFrame);continue;}
    if(r.image->importedVideo){foreignReads.use(*c,*r.image,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);continue;}
    upload(*r.image);
    if(r.info.access&MINE_AIR_READ)need(imageSync.initialized(*r.image),"AIR image source is uninitialized");
    auto &use=accesses[r.image.get()];
    use.flags|=access;
    if(r.info.kind==MINE_AIR_RESOURCE_SAMPLED_IMAGE_2D)use.sampled=true;
    else use.storage=true;
   }
  }
  for(auto &[image,use]:accesses) {
   if(use.sampled&&(use.flags&VK_ACCESS_SHADER_WRITE_BIT))
    throw Error(MINE_GFX_UNSUPPORTED,"same-dispatch sampled image and storage write alias unsupported");
   auto range=use.sampled&&image->mipView&&!image->tensor&&!image->half?image->colorRange():subresource({});
   imageSync.use(*image,range,use.layout(),use.flags,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);
  }
  imageSync.flush();
  std::array<VkDescriptorSet,3> sets{};
  auto bindResources=[&](const std::shared_ptr<ComputeCode> &program){
   const auto &code=*program;
   auto &descriptors=batch->descriptors;
   if(groupIndex<descriptors.groups.size()) sets=descriptors.groups[groupIndex++].sets;
   else {
    VkDescriptorSetAllocateInfo set{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};
    set.descriptorPool=descriptors.pool;set.descriptorSetCount=code.setCount;set.pSetLayouts=code.sets.data();
    vkcheck(vkAllocateDescriptorSets(d->device,&set,sets.data()),"compute resource sets");
    if(descriptors.groups.capacity()) {
     descriptors.groups.push_back({program,sets});
     ++groupIndex;
    }
   }
   const size_t n=o.resources.size();
   for(size_t i=0;i<n;i++){auto&r=o.resources[i];auto&w=writes[i];w={VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET};w.dstSet=sets[r.info.descriptor_set];w.dstBinding=r.info.binding;w.descriptorCount=1;
    if(r.buffer){buffers[i]={r.buffer->buffer,r.offset,r.size};w.descriptorType=VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;w.pBufferInfo=&buffers[i];}
    else{bool video=r.image->videoFrame.opaque||bool(r.image->importedVideo);views[i]={VK_NULL_HANDLE,r.info.kind==MINE_AIR_RESOURCE_SAMPLED_IMAGE_2D?computeSampledView(*r.image):computeStorageView(*r.image),video?VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL:accesses.at(r.image.get()).layout()};w.descriptorType=r.info.kind==MINE_AIR_RESOURCE_SAMPLED_IMAGE_2D?VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE:VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;w.pImageInfo=&views[i];}
   }
   vkUpdateDescriptorSets(d->device,uint32_t(n),writes.data(),0,nullptr);
   vkCmdBindDescriptorSets(c->command,VK_PIPELINE_BIND_POINT_COMPUTE,code.layout,0,code.setCount,sets.data(),0,nullptr);
  };
  uint64_t argumentsOffset=o.indirectOffset;
  auto dispatch=[&](const ComputeRegion &region){
   const auto &code=*region.code;
   vkCmdBindPipeline(c->command,VK_PIPELINE_BIND_POINT_COMPUTE,region.subrange?region.subrange->pipeline:code.pipeline);
   vkCmdPushConstants(c->command,code.layout,VK_SHADER_STAGE_COMPUTE_BIT,0,code.regions?sizeof(region.push):12,&region.push);
   if(o.indirectBuffer) {
    vkCmdDispatchIndirect(c->command,o.indirectBuffer->buffer,argumentsOffset);
    argumentsOffset+=sizeof(VkDispatchIndirectCommand);
   } else
    vkCmdDispatch(c->command,region.groups[0],region.groups[1],region.groups[2]);
  };
  bindResources(o.code);
  dispatch(o);
  for(const auto &tail:o.tails) {
   if(!tail.code->samplers.empty()) bindResources(tail.code);
   dispatch(tail);
  }
  bool nonempty=o.groups[0]&&o.groups[1]&&o.groups[2];if(nonempty)for(auto&r:o.resources)if(r.image&&(r.info.access&MINE_AIR_WRITE)){imageSync.markWritten(*r.image);written.insert(r.image.get());}
 }
 bufferSync.publishHostReads();
 videoReads.restore(c->command);
 foreignReads.restore(c->command,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);
 imageSync.releaseExternal();
 recordPassFenceUpdates(*c);
 vkcheck(vkEndCommandBuffer(c->command),"compute end");
 imageSync.prepareLayouts(submission);
 c->timing.encode_ns=ns(start);
 if(submission) {
  submission->add(c);
 } else {
  d->reservePending(1);
  start=Clock::now();
  auto result=videoReads.submit(d->queue,c->command,c->fence,c->consumerSemaphores,c->consumerStages,c->producerSemaphore);
  c->timing.submit_ns=ns(start);
  if(result!=VK_SUCCESS){c->failure.store(result);vkcheck(result,"compute submit");}
  markPassFenceSignals(*c,PassFenceState::Submitted);
 }
 imageSync.publishLayouts();
 for(auto&[image,b]:uploaded)if(image->pendingUpload==b)image->pendingUpload.reset();
 for(auto*image:written){image->pendingUpload.reset();image->latestCommand=c;}
 if(submission)return;
 c->state.store(MINE_GFX_SUBMITTED);d->pending.push_back(c);d->stats.queue_submits++;d->notify();
 // Publication can fail after submission: pending already owns every resource.
 imageSync.publishExternal();
}
