// SPDX-License-Identifier: MIT -- shape admission and overflow-safe array layout.
#pragma once
#include "mine_tensor.h"
#include <algorithm>
#include <cstdint>
#include <limits>
#include <stdexcept>
namespace mine_tensor {
inline uint32_t slices(uint32_t channels){return channels/4+(channels%4!=0);}
inline uint64_t layers(uint32_t channels,uint32_t images){return uint64_t(slices(channels))*images;}
inline uint64_t bytes(uint32_t width,uint32_t height,uint32_t arrayLength,unsigned pixelBytes=16){
 uint64_t a=uint64_t(width)*height;
 if((pixelBytes!=8&&pixelBytes!=16)||(arrayLength&&a>std::numeric_limits<uint64_t>::max()/arrayLength/pixelBytes))
  throw std::invalid_argument("tensor byte extent overflow");
 return a*arrayLength*pixelBytes;
}
inline void validate(const mine_tensor_options&o,uint32_t sw,uint32_t sh,uint32_t sl,
                     uint32_t dw,uint32_t dh,uint32_t dl,size_t values){
 auto require=[](bool v,const char*message){if(!v)throw std::invalid_argument(message);};
 require(o.struct_size==sizeof(o)&&!o.reserved&&!o.reserved_tail[0]&&!o.reserved_tail[1],"tensor ABI/reserved fields invalid");
 require(sw&&sh&&dw&&dh&&o.input_channels&&o.output_channels&&o.number_of_images,"empty tensor shape unsupported");
 require(sw<=INT32_MAX&&sh<=INT32_MAX&&dw<=INT32_MAX&&dh<=INT32_MAX,"tensor dimensions exceed shader coordinate range");
 require(o.input_channels<=INT32_MAX-3&&o.output_channels<=INT32_MAX-3&&o.number_of_images<=INT32_MAX,"tensor channels/batch exceed shader coordinate range");
 require(layers(o.input_channels,o.number_of_images)==sl&&layers(o.output_channels,o.number_of_images)==dl,"tensor channel/batch array layout mismatch");
 require(o.operation>=MINE_TENSOR_RELU&&o.operation<=MINE_TENSOR_CAST,"tensor operation unsupported");
 require(o.edge_mode<=1,"tensor edge mode unsupported");
 if(o.operation<=MINE_TENSOR_TANH||o.operation==MINE_TENSOR_CAST){
  require(sw==dw&&sh==dh&&o.input_channels==o.output_channels,"neuron source/destination shapes differ");
  require(!o.offset_x&&!o.offset_y&&o.stride_x==1&&o.stride_y==1,"neuron spatial transform unsupported");
  require(!values,"neuron has unexpected coefficient array");
 }else if(o.operation<=6){
  require(o.input_channels==o.output_channels,"pooling channel count differs");
  require(o.kernel_width&&o.kernel_height&&o.kernel_width<=31&&o.kernel_height<=31&&o.stride_x&&o.stride_y,"pooling kernel/stride invalid or unsupported");
  require(o.stride_x<=INT32_MAX&&o.stride_y<=INT32_MAX,"pooling stride exceeds shader coordinate range");
  int64_t left=int64_t(o.offset_x)-o.kernel_width/2,top=int64_t(o.offset_y)-o.kernel_height/2;
  int64_t right=left+int64_t(dw-1)*o.stride_x+o.kernel_width-1;
  int64_t bottom=top+int64_t(dh-1)*o.stride_y+o.kernel_height-1;
  require(left>=INT32_MIN&&top>=INT32_MIN&&right<=INT32_MAX&&bottom<=INT32_MAX,"pooling shader coordinate overflow");
  require(!values,"pooling has unexpected coefficient array");
  if(!o.edge_mode){
   require(left>=0&&top>=0&&right<sw&&bottom<sh,"zero-edge pooling boundary normalization is not admitted; use a valid window or explicit pad");
  }
 }else if(o.operation==7){
  require(!o.offset_x&&!o.offset_y&&o.stride_x==1&&o.stride_y==1,"pad spatial kernel transform unsupported");
  require(uint64_t(o.padding_x)+sw<=dw&&uint64_t(o.padding_y)+sh<=dh&&uint64_t(o.padding_channels)+o.input_channels<=o.output_channels,"pad input does not fit declared destination");
  require(values==0||values==o.output_channels,"pad fill array must cover destination channels");
 }else{
  require(o.kernel_width&&o.kernel_height&&o.kernel_width<=31&&o.kernel_height<=31&&o.dilation_x&&o.dilation_y&&o.dilation_x<=31&&o.dilation_y<=31&&o.stride_x&&o.stride_y&&o.stride_x<=INT32_MAX&&o.stride_y<=INT32_MAX,"convolution kernel, dilation or stride unsupported");
  require(o.groups&&o.input_channels%o.groups==0&&o.output_channels%o.groups==0,"convolution groups must divide channels");
  require(o.groups==1||((o.input_channels/o.groups)%4==0&&(o.output_channels/o.groups)%4==0),"public grouped convolution requires four-channel multiples per group");
  require(o.bias_present<=1&&o.activation<=4,"convolution bias/activation encoding unsupported");
  uint64_t weights=uint64_t(o.output_channels)*o.kernel_width*o.kernel_height*(o.input_channels/o.groups);
  require(weights<=INT32_MAX&&values==weights+(o.bias_present?o.output_channels:0),"OHWI weights/bias coefficient extent mismatch");
  int64_t effectiveX=int64_t(o.kernel_width-1)*o.dilation_x+1,effectiveY=int64_t(o.kernel_height-1)*o.dilation_y+1;
  int64_t startX=o.offset_x,startY=o.offset_y,endX,endY;
  if(o.operation==8){require(!o.kernel_offset_x&&!o.kernel_offset_y,"forward convolution has no transpose kernel offset");endX=int64_t(dw-1)*o.stride_x;endY=int64_t(dh-1)*o.stride_y;}
  else {require(o.input_channels==1&&o.output_channels==1&&o.groups==1&&o.edge_mode==0,"transpose currently requires scalar channels, group1 and zero extension; multi-channel orientation awaits Native oracle");require(startX*o.stride_x>=INT32_MIN&&startX*o.stride_x<=INT32_MAX&&startY*o.stride_y>=INT32_MIN&&startY*o.stride_y<=INT32_MAX,"transpose offset multiplication overflow");startX=startX*o.stride_x+o.kernel_offset_x;startY=startY*o.stride_y+o.kernel_offset_y;endX=dw-1;endY=dh-1;}
  require(endX<=INT32_MAX&&endY<=INT32_MAX&&startX<=INT32_MAX&&startY<=INT32_MAX,"convolution intermediate coordinate overflow");
  require(startX-effectiveX/2>=INT32_MIN&&startY-effectiveY/2>=INT32_MIN&&startX+endX+effectiveX-1-effectiveX/2<=INT32_MAX&&startY+endY+effectiveY-1-effectiveY/2<=INT32_MAX,"convolution coordinates overflow shader range");
 }
}
}
