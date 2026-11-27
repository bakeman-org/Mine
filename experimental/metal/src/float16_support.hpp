// SPDX-License-Identifier: MIT -- query and enable real strict-half features on the existing VkDevice.
#pragma once
#include <vulkan/vulkan.h>
#include <vector>
#include <string>
#include <cstring>
#include <glslang/SPIRV/spirv.hpp11>
namespace mine_half {
struct Profile {
 bool enabled=false;std::string reason="strict Float16 feature profile not queried";
 bool denorm32=false,flush32=false;
 VkShaderFloatControlsIndependence denormIndependence=VK_SHADER_FLOAT_CONTROLS_INDEPENDENCE_NONE;
 VkPhysicalDeviceShaderFloat16Int8Features features{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FLOAT16_INT8_FEATURES};
};
inline bool strict(bool shader,bool denorm16,bool zero16,bool rte16,bool denorm32,bool zero32,bool rte32,VkShaderFloatControlsIndependence independence){
 return shader&&denorm16&&zero16&&rte16&&zero32&&rte32&&
        (denorm32||independence==VK_SHADER_FLOAT_CONTROLS_INDEPENDENCE_ALL);
}
// This is only applied to a private pipeline copy. Unmarked AIR keeps its
// canonical strict16/32 modes; explicit software FTZ has no f32 denormal mode.
// No unsupported execution mode reaches Vulkan.
// Vulkan Runtime SPIR-V VUID 06290/06297: independent widths require ALL here;
// a false shaderDenormPreserveFloat32 forbids DenormPreserve32. Keep the more
// restrictive profile on NONE/32_BIT_ONLY rather than infer unused64 rules.
inline bool specialize(const Profile&p,bool needsDenorm32,const uint32_t*words,size_t count,
                       std::vector<uint32_t>&out,std::string&reason,bool flush32=false){
 if(!p.enabled){reason=p.reason;return false;}
 if(!words||count<5||words[0]!=0x07230203){reason="invalid strict-half SPIR-V";return false;}
 if(flush32){
  if(needsDenorm32){reason="conflicting f32 preserve/software-FTZ requirements";return false;}
  if(p.denormIndependence!=VK_SHADER_FLOAT_CONTROLS_INDEPENDENCE_ALL){reason="software f32 FTZ with strict half requires ALL width independence";return false;}
  for(size_t i=5;i<count;){
   uint32_t n=words[i]>>16,op=words[i]&0xffff;
   if(!n||n>count-i){reason="invalid software-FTZ SPIR-V instruction length";return false;}
   if(op==uint32_t(spv::Op::OpExecutionMode)&&n==4&&words[i+3]==32&&
      (words[i+2]==uint32_t(spv::ExecutionMode::DenormPreserve)||words[i+2]==uint32_t(spv::ExecutionMode::DenormFlushToZero))){
    reason="software f32 FTZ must not request a hardware f32 denormal mode";return false;
   }
   i+=n;
  }
  out.assign(words,words+count);return true;
 }
 if(!p.denorm32&&(needsDenorm32||p.denormIndependence!=VK_SHADER_FLOAT_CONTROLS_INDEPENDENCE_ALL)){
  reason=needsDenorm32?"AIR contains observable f32 operations but device lacks DenormPreserve32":"half-only denorm profile requires ALL width independence";return false;
 }
 std::vector<uint32_t>copy(words,words+5);unsigned removed=0;
 for(size_t i=5;i<count;){
  uint32_t n=words[i]>>16,op=words[i]&0xffff;
  if(!n||n>count-i){reason="invalid strict-half SPIR-V instruction length";return false;}
  bool drop=!p.denorm32&&op==uint32_t(spv::Op::OpExecutionMode)&&n==4&&
    words[i+2]==uint32_t(spv::ExecutionMode::DenormPreserve)&&words[i+3]==32;
  if(drop)removed++;else copy.insert(copy.end(),words+i,words+i+n);
  i+=n;
 }
 if(!p.denorm32&&removed!=1){reason="canonical half module must contain one DenormPreserve32 mode";return false;}
 out=std::move(copy);return true;
}
inline Profile query(VkPhysicalDevice device){
 Profile out;uint32_t count=0;
 if(vkEnumerateDeviceExtensionProperties(device,nullptr,&count,nullptr)!=VK_SUCCESS){out.reason="cannot enumerate strict Float16 extensions";return out;}
 std::vector<VkExtensionProperties>extensions(count);
 if(vkEnumerateDeviceExtensionProperties(device,nullptr,&count,extensions.data())!=VK_SUCCESS){out.reason="cannot read strict Float16 extensions";return out;}
 auto has=[&](const char*name){for(auto&e:extensions)if(!std::strcmp(e.extensionName,name))return true;return false;};
 // This runtime requests Vulkan1.1. Do not silently use promoted1.2 features
 // without their advertised KHR extension names on that effective API.
 if(!has(VK_KHR_SHADER_FLOAT16_INT8_EXTENSION_NAME)||!has(VK_KHR_SHADER_FLOAT_CONTROLS_EXTENSION_NAME)){out.reason="Float16 requires KHR_shader_float16_int8 and KHR_shader_float_controls on Vulkan1.1";return out;}
 VkPhysicalDeviceShaderFloat16Int8Features supported{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FLOAT16_INT8_FEATURES};VkPhysicalDeviceFeatures2 features{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2};features.pNext=&supported;vkGetPhysicalDeviceFeatures2(device,&features);
 VkPhysicalDeviceFloatControlsProperties controls{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FLOAT_CONTROLS_PROPERTIES};VkPhysicalDeviceProperties2 properties{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2};properties.pNext=&controls;vkGetPhysicalDeviceProperties2(device,&properties);
 out.denorm32=controls.shaderDenormPreserveFloat32;out.flush32=controls.shaderDenormFlushToZeroFloat32;
 out.denormIndependence=controls.denormBehaviorIndependence;
 out.enabled=strict(supported.shaderFloat16,controls.shaderDenormPreserveFloat16,controls.shaderSignedZeroInfNanPreserveFloat16,controls.shaderRoundingModeRTEFloat16,out.denorm32,controls.shaderSignedZeroInfNanPreserveFloat32,controls.shaderRoundingModeRTEFloat32,out.denormIndependence);
 out.reason=out.enabled?(out.denorm32?"strict mixed16/32 IEEE Float16 enabled":"strict independent16 IEEE Float16 enabled; f32-denorm operations remain unsupported"):"device lacks strict Float16/RTE/signed-zero-Inf-NaN or independent16 denorm profile";
 out.features.shaderFloat16=out.enabled?VK_TRUE:VK_FALSE;out.features.shaderInt8=VK_FALSE;return out;
}
}
