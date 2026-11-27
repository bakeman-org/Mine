/* SPDX-License-Identifier: MIT -- independent visible-plane/padding and metadata oracle. */
#import <VideoToolbox/VideoToolbox.h>
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"pixel-transfer:%d %s\n",__LINE__,#x);exit(1);}}while(0)
static CVPixelBufferRef make(size_t width,size_t height,unsigned alignment,NSString *marker){
 NSDictionary *attrs=@{(id)kCVPixelBufferBytesPerRowAlignmentKey:@(alignment),marker:@"owned",(id)kCVImageBufferYCbCrMatrixKey:(id)kCVImageBufferYCbCrMatrix_ITU_R_601_4};CVPixelBufferRef pixel=NULL;CHECK(!CVPixelBufferCreate(NULL,width,height,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,(CFDictionaryRef)attrs,&pixel)&&pixel);return pixel;
}
static void fill(CVPixelBufferRef p,unsigned pattern){
 CHECK(!CVPixelBufferLockBaseAddress(p,0));
 for(size_t plane=0;plane<2;plane++){uint8_t *data=CVPixelBufferGetBaseAddressOfPlane(p,plane);size_t stride=CVPixelBufferGetBytesPerRowOfPlane(p,plane),height=CVPixelBufferGetHeightOfPlane(p,plane),width=CVPixelBufferGetWidthOfPlane(p,plane)*(plane?2:1);memset(data,0xa5,stride*height);for(size_t y=0;y<height;y++)for(size_t x=0;x<width;x++)data[y*stride+x]=(x*7+y*11+plane*67+pattern)&255;}
 CHECK(!CVPixelBufferUnlockBaseAddress(p,0));
}
static NSData *bytes(CVPixelBufferRef p){
 CHECK(!CVPixelBufferLockBaseAddress(p,kCVPixelBufferLock_ReadOnly));
 NSMutableData *copy=[NSMutableData dataWithLength:CVPixelBufferGetDataSize(p)];size_t offset=0;
 for(size_t plane=0;plane<CVPixelBufferGetPlaneCount(p);plane++){
  size_t size=CVPixelBufferGetBytesPerRowOfPlane(p,plane)*CVPixelBufferGetHeightOfPlane(p,plane);CHECK(size<=copy.length-offset);
  memcpy((uint8_t *)copy.mutableBytes+offset,CVPixelBufferGetBaseAddressOfPlane(p,plane),size);offset+=size;
 }
 CHECK(offset==copy.length);CHECK(!CVPixelBufferUnlockBaseAddress(p,kCVPixelBufferLock_ReadOnly));return copy;
}
static void one(VTPixelTransferSessionRef session,size_t width,size_t height){@autoreleasepool{
 CVPixelBufferRef source=make(width,height,16,@"SourceOnly"),dest=make(width,height,64,@"DestinationOnly");fill(source,3);fill(dest,129);NSData *sourceBefore=bytes(source);CFDictionaryRef prior=CVBufferGetAttachments(dest,kCVAttachmentMode_ShouldPropagate);CHECK(CFDictionaryGetValue(prior,CFSTR("DestinationOnly"))!=NULL);CHECK(!VTPixelTransferSessionTransferImage(session,source,dest));
 for(size_t plane=0;plane<2;plane++){const uint8_t *a=CVPixelBufferGetBaseAddressOfPlane(source,plane),*b=CVPixelBufferGetBaseAddressOfPlane(dest,plane);size_t as=CVPixelBufferGetBytesPerRowOfPlane(source,plane),bs=CVPixelBufferGetBytesPerRowOfPlane(dest,plane),h=CVPixelBufferGetHeightOfPlane(dest,plane),n=CVPixelBufferGetWidthOfPlane(dest,plane)*(plane?2:1);for(size_t y=0;y<h;y++){for(size_t x=0;x<n;x++)CHECK(b[y*bs+x]==a[y*as+x]);for(size_t x=n;x<bs;x++)CHECK(b[y*bs+x]==0xa5);}}
 CHECK([sourceBefore isEqual:bytes(source)]);CFDictionaryRef after=CVBufferGetAttachments(dest,kCVAttachmentMode_ShouldPropagate);CHECK(CFDictionaryGetValue(after,CFSTR("SourceOnly"))!=NULL&&!CFDictionaryGetValue(after,CFSTR("DestinationOnly")));CHECK(CFEqual(CFDictionaryGetValue(after,kCVImageBufferYCbCrMatrixKey),kCVImageBufferYCbCrMatrix_ITU_R_601_4));CHECK(CFEqual(after,CVBufferGetAttachments(source,kCVAttachmentMode_ShouldPropagate)));
 NSData *afterBytes=bytes(dest);CHECK(!VTPixelTransferSessionTransferImage(session,dest,dest));CHECK([afterBytes isEqual:bytes(dest)]);CVPixelBufferRelease(source);CHECK(CFDictionaryGetValue(CVBufferGetAttachments(dest,kCVAttachmentMode_ShouldPropagate),CFSTR("SourceOnly"))!=NULL);
 CVPixelBufferRef wrongSize=make(width+2,height,16,@"Untouched");NSData *wrongBefore=bytes(wrongSize);CFDictionaryRef wrongAttrs=CVBufferGetAttachments(wrongSize,kCVAttachmentMode_ShouldPropagate);CHECK(VTPixelTransferSessionTransferImage(session,dest,wrongSize)==kVTPixelTransferNotSupportedErr);CHECK([wrongBefore isEqual:bytes(wrongSize)]&&wrongAttrs==CVBufferGetAttachments(wrongSize,kCVAttachmentMode_ShouldPropagate));
 CHECK(VTPixelTransferSessionTransferImage(NULL,dest,dest)==kVTParameterErr);CHECK(VTPixelTransferSessionTransferImage(session,NULL,dest)==kVTParameterErr);CHECK(VTPixelTransferSessionTransferImage(session,dest,NULL)==kVTParameterErr);
 CVPixelBufferRelease(wrongSize);CVPixelBufferRelease(dest);
}}
int main(void){@autoreleasepool{CHECK(VTPixelTransferSessionCreate(NULL,NULL)==kVTParameterErr);VTPixelTransferSessionRef session=(void *)1;CHECK(VTPixelTransferSessionCreate((void *)1,&session)==kVTParameterErr&&session==NULL);CHECK(!VTPixelTransferSessionCreate(NULL,&session)&&session);one(session,32,18);one(session,7,5);VTPixelTransferSessionInvalidate(session);VTPixelTransferSessionInvalidate(session);CVPixelBufferRef src=make(7,5,16,@"Source"),dst=make(7,5,16,@"Destination");fill(dst,8);NSData *before=bytes(dst);CFDictionaryRef attrs=CVBufferGetAttachments(dst,kCVAttachmentMode_ShouldPropagate);CHECK(VTPixelTransferSessionTransferImage(session,src,dst)==kVTInvalidSessionErr);CHECK([before isEqual:bytes(dst)]&&attrs==CVBufferGetAttachments(dst,kCVAttachmentMode_ShouldPropagate));CVPixelBufferRelease(src);CVPixelBufferRelease(dst);CFRelease(session);VTPixelTransferSessionInvalidate(NULL);printf("pixel-transfer:%u checks same-size NV12 planes odd sizes padding metadata snapshot alias invalid lifecycle passed\n",checks);}return 0;}
