/* SPDX-License-Identifier: MIT -- local thumbnails from Mine's bitmap and PDF decoders. */
#import <Foundation/NSURL.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuickLook/QuickLook.h>
#include "../CoreGraphics/ImageDecode.h"
#include <mine/pdf_abi.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

CFStringRef const kQLThumbnailOptionIconModeKey=(CFStringRef)@"IconMode";
CFStringRef const kQLThumbnailOptionScaleFactorKey=(CFStringRef)@"ScaleFactor";

static uint8_t *readFile(NSURL *url,size_t *length) {
    if(!url.fileURL)return NULL;
    const char *path=url.fileSystemRepresentation;
    if(!path)return NULL;
    int fd=open(path,O_RDONLY|O_CLOEXEC|O_NONBLOCK);
    if(fd<0)return NULL;
    struct stat st;
    if(fstat(fd,&st)<0 || !S_ISREG(st.st_mode) || st.st_size<=0 || st.st_size>MINE_PDF_MAX_BYTES) {
        close(fd);
        return NULL;
    }
    *length=(size_t)st.st_size;
    uint8_t *bytes=malloc(*length);
    if(!bytes){close(fd);return NULL;}
    size_t readBytes=0;
    while(readBytes<*length) {
        ssize_t n=read(fd,bytes+readBytes,*length-readBytes);
        if(n<0 && errno==EINTR)continue;
        if(n<=0)break;
        readBytes+=(size_t)n;
    }
    close(fd);
    if(readBytes!=*length){free(bytes);return NULL;}
    return bytes;
}

static void resample(uint32_t *out,size_t outWidth,size_t outHeight,size_t stride,
    const uint32_t *source,size_t width,size_t height) {
    if(width==outWidth && height==outHeight) {
        for(size_t y=0;y<height;++y)
            memcpy(out+y*stride,source+y*width,width*sizeof(*out));
        return;
    }
    // Bilinear sampling of premultiplied channels preserves transparent edges.
    double sx=(double)width/outWidth,sy=(double)height/outHeight;
    for(size_t y=0;y<outHeight;++y) {
        double top=fmin(height-1,fmax(0,(y+0.5)*sy-0.5));
        size_t y0=(size_t)top,y1=y0+1<height?y0+1:y0;
        double fy=top-y0;
        for(size_t x=0;x<outWidth;++x) {
            double left=fmin(width-1,fmax(0,(x+0.5)*sx-0.5));
            size_t x0=(size_t)left,x1=x0+1<width?x0+1:x0;
            double fx=left-x0;
            uint32_t pixel=0;
            for(unsigned shift=0;shift<32;shift+=8) {
                double a=(source[y0*width+x0]>>shift)&255,b=(source[y0*width+x1]>>shift)&255;
                double c=(source[y1*width+x0]>>shift)&255,d=(source[y1*width+x1]>>shift)&255;
                double upper=a+(b-a)*fx,lower=c+(d-c)*fx;
                pixel|=(uint32_t)(upper+(lower-upper)*fy+0.5)<<shift;
            }
            out[y*stride+x]=pixel;
        }
    }
}

static void decorate(uint32_t *pixels,size_t width,size_t height,size_t inset) {
    // An inset sheet edge and a lower-right shadow distinguish the icon
    // representation from the unadorned content while keeping the same extent.
    for(size_t y=0;y<height;++y) {
        for(size_t x=0;x<width;++x) {
            uint32_t *p=pixels+y*width+x;
            if(x>=inset && y>=inset && x<width-inset && y<height-inset)continue;
            if(!x || !y)*p=0;
            else if(x+1==width || y+1==height)*p=0x40000000;
            else *p=0xffd9d9d9;
        }
    }
}

static void releaseThumbnail(void *info,const void *pixels,size_t length) {
    (void)length;
    CFAllocatorDeallocate((CFAllocatorRef)info,(void *)pixels);
    CFRelease(info);
}

CGImageRef QLThumbnailImageCreate(CFAllocatorRef allocator,CFURLRef url,CGSize maxSize,CFDictionaryRef options) {
    if(!url || CFGetTypeID(url)!=CFURLGetTypeID() ||
       (options && CFGetTypeID(options)!=CFDictionaryGetTypeID()))return NULL;
    double scale=1;
    CFTypeRef scaleOption=options?CFDictionaryGetValue(options,kQLThumbnailOptionScaleFactorKey):NULL;
    if(scaleOption && (CFGetTypeID(scaleOption)!=CFNumberGetTypeID() ||
                       !CFNumberGetValue(scaleOption,kCFNumberDoubleType,&scale)))return NULL;
    double maxWidth=maxSize.width*scale,maxHeight=maxSize.height*scale;
    if(!isfinite(maxWidth) || !isfinite(maxHeight) || !isfinite(scale) ||
       scale<=0 || maxWidth<1 || maxHeight<1)return NULL;
    maxWidth=floor(fmin(maxWidth,MINE_PDF_MAX_SIDE));
    maxHeight=floor(fmin(maxHeight,MINE_PDF_MAX_SIDE));
    CFTypeRef iconOption=options?CFDictionaryGetValue(options,kQLThumbnailOptionIconModeKey):NULL;
    bool icon=iconOption && CFGetTypeID(iconOption)==CFBooleanGetTypeID() &&
        CFBooleanGetValue((CFBooleanRef)iconOption);

    size_t length;
    uint8_t *bytes=readFile((NSURL *)url,&length);
    if(!bytes)return NULL;
    uint32_t *source=NULL;
    double sourceWidth=0,sourceHeight=0;
    int pdf=-1;
    if(length>=5 && !memcmp(bytes,"%PDF-",5)) {
        struct mine_pdf_info info;
        pdf=mine_pdf_open(bytes,length,&info);
        if(pdf>=0) {
            bool rotated=info.rotation%180!=0;
            sourceWidth=info.boxes[1][rotated?3:2];
            sourceHeight=info.boxes[1][rotated?2:3];
        }
    } else {
        int width,height;
        source=mineDecodeBitmap(bytes,length,&width,&height);
        if(source){sourceWidth=width;sourceHeight=height;}
    }
    free(bytes);
    if(!(sourceWidth>0 && sourceHeight>0 && isfinite(sourceWidth) && isfinite(sourceHeight))) {
        if(pdf>=0)mine_pdf_close(pdf);
        free(source);
        return NULL;
    }
    double ratio=fmin(maxWidth/sourceWidth,maxHeight/sourceHeight);
    ratio=fmin(ratio,sqrt((double)MINE_PDF_MAX_PIXELS/sourceWidth/sourceHeight));
    if(source)ratio=fmin(ratio,1);
    size_t width=(size_t)fmax(1,floor(sourceWidth*ratio));
    size_t height=(size_t)fmax(1,floor(sourceHeight*ratio));
    size_t side=width<height?width:height;
    size_t inset=icon && side>=8 ? 2+side/64 : 0;
    size_t innerWidth=width-2*inset,innerHeight=height-2*inset;
    size_t byteCount=width*height*sizeof(uint32_t);
    if(!allocator)allocator=CFAllocatorGetDefault();
    uint32_t *pixels=CFAllocatorAllocate(allocator,(CFIndex)byteCount,0);
    bool rendered=false;
    if(pixels) {
        if(source) {
            resample(pixels+inset*(width+1),innerWidth,innerHeight,width,
                     source,(size_t)sourceWidth,(size_t)sourceHeight);
            rendered=true;
        } else if(!inset) {
            rendered=mine_pdf_raster(pdf,0,(int)width,(int)height,pixels)==0;
        } else {
            uint32_t *page=malloc(innerWidth*innerHeight*sizeof(*page));
            if(page) {
                rendered=mine_pdf_raster(pdf,0,(int)innerWidth,(int)innerHeight,page)==0;
                if(rendered)resample(pixels+inset*(width+1),innerWidth,innerHeight,width,
                                     page,innerWidth,innerHeight);
                free(page);
            }
        }
        if(rendered && inset)decorate(pixels,width,height,inset);
    }
    free(source);
    if(pdf>=0)mine_pdf_close(pdf);
    if(!rendered){CFAllocatorDeallocate(allocator,pixels);return NULL;}

    CGDataProviderRef provider=CGDataProviderCreateWithData((void *)allocator,pixels,byteCount,releaseThumbnail);
    if(!provider){CFAllocatorDeallocate(allocator,pixels);return NULL;}
    CFRetain(allocator);
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image=CGImageCreate(width,height,8,32,width*sizeof(*pixels),space,
        kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst,provider,NULL,true,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return image;
}
