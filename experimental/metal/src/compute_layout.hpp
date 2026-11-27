// SPDX-License-Identifier: MIT -- shared CPU-testable dispatch/transfer arithmetic.
#pragma once
#include <array>
#include <cstdint>
#include <limits>
#include <stdexcept>
namespace mine_compute {
struct Grid {std::array<uint32_t,3> extent,groups,local;};
inline Grid grid(const uint32_t requested[3],const uint32_t local[3],bool groupMode,
                 const uint32_t maxLocal[3],uint32_t maxThreads,const uint32_t maxGroups[3]){
 Grid result{};uint64_t product=1;
 for(unsigned i=0;i<3;i++){
  if(!local[i]||local[i]>maxLocal[i])throw std::invalid_argument("compute local dimension exceeds device/compiler support");
  product*=local[i];if(product>maxThreads||product>1024)throw std::invalid_argument("compute local invocation count exceeds device/compiler support");
  uint64_t extent=groupMode?uint64_t(requested[i])*local[i]:requested[i];
  if(extent>UINT32_MAX)throw std::invalid_argument("AIR uint grid extent overflow");
  uint64_t groups=(extent+local[i]-1)/local[i];if(groups>maxGroups[i])throw std::invalid_argument("compute group count exceeds device limit");
  result.extent[i]=uint32_t(extent);result.groups[i]=uint32_t(groups);result.local[i]=local[i];
 }
 return result;
}
struct Region {
 std::array<uint32_t,3> local{}, groups{}, threadOrigin{}, groupOrigin{};
};
struct Regions { std::array<Region,8> items{}; unsigned count=0; };
inline Regions dispatchRegions(const Grid &grid,bool exact){
 Regions result;
 // A zero-sized dispatch has no invocations, including along any partial axis.
 if(!exact || !grid.extent[0] || !grid.extent[1] || !grid.extent[2]){
  result.items[0]={grid.local,grid.groups};
  result.count=1;
  return result;
 }
 for(unsigned tails=0;tails<8;++tails){
  Region region;
  for(unsigned axis=0;axis<3;++axis){
   const uint32_t local=grid.local[axis],full=grid.extent[axis]/local,tail=grid.extent[axis]%local;
   if(tails&(1u<<axis)){
    region.local[axis]=tail;
    region.groups[axis]=tail?1:0;
    region.groupOrigin[axis]=full;
    region.threadOrigin[axis]=full*local;
   }else{
    region.local[axis]=local;
    region.groups[axis]=full;
   }
  }
  if(region.groups[0] && region.groups[1] && region.groups[2])
   result.items[result.count++]=region;
 }
 return result;
}
inline uint64_t transfer(uint32_t imageWidth,uint32_t imageHeight,uint32_t x,uint32_t y,
 uint32_t width,uint32_t height,uint64_t offset,uint64_t row,uint64_t imageStride,uint64_t capacity,uint32_t pixelBytes=16){
 if(pixelBytes!=1&&pixelBytes!=2&&pixelBytes!=4&&pixelBytes!=8&&pixelBytes!=16)
  throw std::invalid_argument("unsupported image texel width");
 if(!width||!height||x>imageWidth||y>imageHeight||width>imageWidth-x||height>imageHeight-y)
  throw std::invalid_argument("image transfer region out of bounds");
 if(offset%pixelBytes||row%pixelBytes||row<uint64_t(width)*pixelBytes||row/pixelBytes>UINT32_MAX)
  throw std::invalid_argument("image transfer offset/row alignment or extent invalid");
 if(row&&height>UINT64_MAX/row)throw std::invalid_argument("image transfer plane size overflow");
 if(imageStride&&imageStride<row*height)throw std::invalid_argument("image transfer image stride too small");
 if(row&&uint64_t(height-1)>(UINT64_MAX-uint64_t(width)*pixelBytes)/row)
  throw std::invalid_argument("image transfer byte extent overflow");
 uint64_t bytes=uint64_t(height-1)*row+uint64_t(width)*pixelBytes;
 if(offset>capacity||bytes>capacity-offset)throw std::invalid_argument("image transfer buffer range out of bounds");
 return bytes;
}
}
