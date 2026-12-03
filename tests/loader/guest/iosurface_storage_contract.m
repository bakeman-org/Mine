/* SPDX-License-Identifier: MIT -- CPU storage contract regression, no GPU device or window. */
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <CoreVideo/CoreVideo.h>
#include <stdio.h>
#include <stdint.h>
static unsigned checks,failures;
#define CHECK(x) do{checks++;if(!(x)){failures++;fprintf(stderr,"FAIL %d %s\n",__LINE__,#x);}}while(0)
int main(void){@autoreleasepool{
 CHECK(CFEqual(kCVPixelBufferIOSurfaceCoreAnimationCompatibilityKey,CFSTR("IOSurfaceCoreAnimationCompatibility")));
 const uint32_t formats[]={0x42475241,0x52474241};
 for(unsigned f=0;f<2;f++){
  IOSurfaceRef s=IOSurfaceCreate((CFDictionaryRef)@{@"IOSurfaceWidth":@9,@"IOSurfaceHeight":@7,@"IOSurfaceBytesPerElement":@4,@"IOSurfaceBytesPerRow":@64,@"IOSurfaceAllocSize":@512,@"IOSurfacePixelFormat":@(formats[f])});CHECK(s!=NULL);if(!s)continue;
  CHECK(IOSurfaceGetWidth(s)==9&&IOSurfaceGetHeight(s)==7&&IOSurfaceGetAllocSize(s)==512&&IOSurfaceGetBytesPerRow(s)==64&&IOSurfaceGetPixelFormat(s)==formats[f]);CHECK(IOSurfaceGetPlaneCount(s)==0&&IOSurfaceGetBytesPerElement(s)==4);CHECK(IOSurfaceGetWidthOfPlane(s,1)==0&&IOSurfaceGetBaseAddressOfPlane(s,1)==NULL);
  uint32_t seed=123;CHECK(IOSurfaceLock(s,0,&seed)==0&&seed==0);uint8_t*p=IOSurfaceGetBaseAddress(s);CHECK(p!=NULL);for(unsigned i=0;i<512;i++){CHECK(p[i]==0);p[i]=(uint8_t)(i*19+f*33);}
  CHECK(IOSurfaceUnlock(s,0,&seed)==0&&seed==1);CHECK(IOSurfaceLock(s,1,&seed)==0&&seed==1);uint8_t*q=IOSurfaceGetBaseAddress(s);CHECK(q==p);for(unsigned i=0;i<512;i++)CHECK(q[i]==(uint8_t)(i*19+f*33));CHECK(IOSurfaceUnlock(s,1,&seed)==0&&seed==1);CHECK(IOSurfaceLock(s,2,NULL)!=0);CFRelease((CFTypeRef)s);
 }
 CVPixelBufferRef pixel=NULL;CHECK(CVPixelBufferCreate(NULL,9,7,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,NULL,&pixel)==0&&pixel!=NULL);if(pixel){IOSurfaceRef s=CVPixelBufferGetIOSurface(pixel);CHECK(s!=NULL&&IOSurfaceGetPlaneCount(s)==2);CHECK(IOSurfaceGetWidthOfPlane(s,0)==9&&IOSurfaceGetHeightOfPlane(s,0)==7);CHECK(IOSurfaceGetWidthOfPlane(s,1)==5&&IOSurfaceGetHeightOfPlane(s,1)==4);CHECK(IOSurfaceGetBytesPerElementOfPlane(s,0)==1&&IOSurfaceGetBytesPerElementOfPlane(s,1)==2);CHECK(IOSurfaceGetAllocSize(s)==CVPixelBufferGetDataSize(pixel));CHECK(IOSurfaceGetBaseAddressOfPlane(s,0)==CVPixelBufferGetBaseAddressOfPlane(pixel,0));CHECK(IOSurfaceGetBaseAddressOfPlane(s,1)==CVPixelBufferGetBaseAddressOfPlane(pixel,1));
  CHECK(!CVPixelBufferLockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly));
  CHECK(CVPixelBufferUnlockBaseAddress(pixel,0)==kCVReturnInvalidArgument);
  CHECK(!CVPixelBufferLockBaseAddress(pixel,0));
  CHECK(!CVPixelBufferUnlockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly));
  CHECK(CVPixelBufferUnlockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly)==kCVReturnInvalidArgument);
  CHECK(!CVPixelBufferUnlockBaseAddress(pixel,0));
  CVPixelBufferRelease(pixel);}
 }printf("{\"checks\":%u,\"failures\":%u,\"GPU_device_created\":false,\"formats\":[\"BGRA\",\"RGBA\",\"NV12\"]}\n",checks,failures);return failures?1:0;}
