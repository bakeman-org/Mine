/* SPDX-License-Identifier: MIT */
#import <CoreImage/CIFilterBuiltins.h>
#import <AVFoundation/AVFoundation.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#include <mine/half.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "Core Image filters line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

enum { Width=12, Height=10, OutWidth=14, OutHeight=12 };
static const unsigned shape[][2]={{3,3},{5,5},{7,7},{9,1},{1,9}};

static NSArray *filterNames(void) {
    return @[@"CIConvolution3X3",@"CIConvolution5X5",@"CIConvolution7X7",
             @"CIConvolution9Horizontal",@"CIConvolution9Vertical",
             @"CIConvolutionRGB3X3",@"CIConvolutionRGB5X5",@"CIConvolutionRGB7X7",
             @"CIConvolutionRGB9Horizontal",@"CIConvolutionRGB9Vertical"];
}

static void makeWeights(CGFloat weights[49], unsigned columns, unsigned rows) {
    for (unsigned i=0;i<columns*rows;++i) weights[i]=((int)(i%7)-3)*.027;
    weights[columns*rows/2]=.82;
    weights[0]=.14;
    weights[columns*rows-1]=-.12;
}

static CIContext *context(BOOL software) {
    return [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer:@(software),
        kCIContextWorkingColorSpace:NSNull.null,kCIContextOutputColorSpace:NSNull.null}];
}

static NSArray *morphologyNames(void) {
    return @[@"CIMorphologyMinimum",@"CIMorphologyMaximum",@"CIMorphologyGradient",
             @"CIMorphologyRectangleMinimum",@"CIMorphologyRectangleMaximum"];
}

static int checkMorphologySoftware(void) {
    float source[Height][Width][4], output[Height][Width][4];
    for (int y=0;y<Height;++y) for (int x=0;x<Width;++x) {
        source[y][x][3]=((3*x+7*y)%23)/23.f;
        for (int c=0;c<3;++c)
            source[y][x][c]=(((x*(4+c)+y*(6-c))%19)-4)*source[y][x][3]/8.f;
    }
    CIImage *image=[CIImage imageWithBitmapData:[NSData dataWithBytes:source length:sizeof(source)]
        bytesPerRow:sizeof(source[0]) size:CGSizeMake(Width,Height) format:kCIFormatRGBAf colorSpace:NULL];
    image=[image imageByApplyingTransform:CGAffineTransformMakeTranslation(7,-6)];
    CIContext *software=context(YES);
    NSArray *typed=@[[CIFilter morphologyMinimumFilter],[CIFilter morphologyMaximumFilter],
        [CIFilter morphologyGradientFilter],[CIFilter morphologyRectangleMinimumFilter],
        [CIFilter morphologyRectangleMaximumFilter]];
    NSArray *protocols=@[@protocol(CIMorphologyMinimum),@protocol(CIMorphologyMaximum),@protocol(CIMorphologyGradient),
        @protocol(CIMorphologyRectangleMinimum),@protocol(CIMorphologyRectangleMaximum)];
    NSArray *category=[CIFilter filterNamesInCategory:kCICategoryBlur];
    for (int i=0;i<5;++i) {
        NSString *name=morphologyNames()[i];
        CIFilter *filter=typed[i];
        CHECK([category containsObject:name] && [filter conformsToProtocol:protocols[i]]);
        CHECK(!filter.outputImage && [filter.attributes[@"CIAttributeFilterName"] isEqual:name]);
        CHECK([[filter valueForKey:i<3 ? @"inputRadius" : @"inputHeight"] intValue]==(i<2 ? 0 : 5));
        [filter setValue:image forKey:kCIInputImageKey];
        if (i<3) [filter setValue:@2.5 forKey:@"inputRadius"];
        else { [filter setValue:@7 forKey:@"inputWidth"];[filter setValue:@3 forKey:@"inputHeight"]; }
        CIImage *result=filter.outputImage;
        int rx=i<3 ? 2 : 3, ry=i<3 ? 2 : 1;
        CGRect expected=i==2 ? image.extent : CGRectInset(image.extent,i==3 ? rx : -rx,i==3 ? ry : -ry);
        CHECK(result && CGRectEqualToRect(result.extent,expected));
        [filter setDefaults];
        [software render:result toBitmap:output rowBytes:sizeof(output[0]) bounds:image.extent
            format:kCIFormatRGBAf colorSpace:NULL];
        for (int y=0;y<Height;++y) for (int x=0;x<Width;++x) for (int c=0;c<4;++c) {
            float lo=INFINITY,hi=-INFINITY;
            for (int dy=-ry;dy<=ry;++dy) for (int dx=-rx;dx<=rx;++dx) {
                if (i<3 && dx*dx+dy*dy>4) continue;
                int sx=x+dx,sy=y+dy;
                float sample=sx>=0 && sx<Width && sy>=0 && sy<Height ? source[sy][sx][c] : 0;
                lo=fminf(lo,sample);hi=fmaxf(hi,sample);
            }
            float target=i==0 || i==3 ? lo : i==2 && c!=3 ? (hi-lo)*.5f : hi;
            if (i==3 && (x<rx || x>=Width-rx || y<ry || y>=Height-ry)) target=0;
            CHECK(fabsf(output[y][x][c]-target)<2e-6f);
        }
        CHECK([CIFilter filterWithName:name withInputParameters:@{kCIInputImageKey:image}].outputImage);
    }
    CIFilter<CIMorphologyGradient> *gradient=[CIFilter morphologyGradientFilter];
    gradient.inputImage=image;
    gradient.radius=-1;
    [software render:gradient.outputImage toBitmap:output rowBytes:sizeof(output[0]) bounds:image.extent
        format:kCIFormatRGBAf colorSpace:NULL];
    CHECK(output[2][1][3]==source[2][1][3] && output[2][1][0]==0);
    float white[]={1,1,1,1}, impulse[3][4];
    CIFilter<CIMorphologyMaximum> *maximum=[CIFilter morphologyMaximumFilter];
    maximum.inputImage=[CIImage imageWithBitmapData:[NSData dataWithBytes:white length:sizeof(white)]
        bytesPerRow:sizeof(white) size:CGSizeMake(1,1) format:kCIFormatRGBAf colorSpace:NULL];
    maximum.radius=12;
    [software render:maximum.outputImage toBitmap:impulse rowBytes:sizeof(impulse)
        bounds:CGRectMake(3,2,3,1) format:kCIFormatRGBAf colorSpace:NULL];
    CHECK(impulse[0][3]==1 && impulse[1][3]==0 && impulse[2][3]==1);
    puts("Core Image morphology scalar oracle passed");
    return 0;
}

static int checkSoftware(void) {
    float source[Height][Width][4], output[OutHeight][OutWidth][4];
    for (unsigned y=0;y<Height;++y) for (unsigned x=0;x<Width;++x) {
        float a=(10+x+2*y)/40.f;
        source[y][x][0]=((x*3+y)%9)*a/9;
        source[y][x][1]=((x+4*y)%11)*a/11;
        source[y][x][2]=((x+2*y)%7)*a/7;
        source[y][x][3]=a;
    }
    const CGRect bounds=CGRectMake(9,19,OutWidth,OutHeight);
    CIImage *input=[CIImage imageWithBitmapData:[NSData dataWithBytes:source length:sizeof(source)]
        bytesPerRow:sizeof(source[0]) size:CGSizeMake(Width,Height) format:kCIFormatRGBAf colorSpace:NULL];
    input=[input imageByApplyingTransform:CGAffineTransformMakeTranslation(10,20)];
    CHECK(input);
    CIContext *software=context(YES);
    NSArray *typed=@[[CIFilter convolution3X3Filter],[CIFilter convolution5X5Filter],
        [CIFilter convolution7X7Filter],[CIFilter convolution9HorizontalFilter],[CIFilter convolution9VerticalFilter],
        [CIFilter convolutionRGB3X3Filter],[CIFilter convolutionRGB5X5Filter],[CIFilter convolutionRGB7X7Filter],
        [CIFilter convolutionRGB9HorizontalFilter],[CIFilter convolutionRGB9VerticalFilter]];
    NSArray *category=[CIFilter filterNamesInCategory:kCICategoryStylize];
    for (unsigned i=0;i<10;++i) {
        NSString *name=filterNames()[i];
        unsigned columns=shape[i%5][0], rows=shape[i%5][1], count=columns*rows;
        CIFilter<CIConvolution> *filter=typed[i];
        CHECK([category containsObject:name] && filter.weights.count==count);
        CHECK(filter.bias==0 && [filter.weights valueAtIndex:count/2]==1 && !filter.outputImage);
        CHECK([filter.attributes[@"CIAttributeFilterName"] isEqual:name]);
        CHECK([filter.inputKeys containsObject:kCIInputWeightsKey] && [filter.inputKeys containsObject:kCIInputBiasKey]);
        filter.inputImage=input;
        CHECK(CGRectEqualToRect(filter.outputImage.extent,input.extent));
        CGFloat weights[49];
        makeWeights(weights,columns,rows);
        filter.weights=[CIVector vectorWithValues:weights count:count];
        CHECK(CGRectEqualToRect(filter.outputImage.extent,CGRectInset(input.extent,-(int)(columns/2),-(int)(rows/2))));
        filter.bias=.035;
        CIImage *snapshot=filter.outputImage;
        CHECK(CGRectIsInfinite(snapshot.extent));
        [filter setDefaults];
        [software render:snapshot toBitmap:output rowBytes:sizeof(output[0]) bounds:bounds
            format:kCIFormatRGBAf colorSpace:NULL];
        for (unsigned y=0;y<OutHeight;++y) for (unsigned x=0;x<OutWidth;++x) for (unsigned c=0;c<4;++c) {
            float expected=.035f;
            for (unsigned r=0;r<rows;++r) for (unsigned k=0;k<columns;++k) {
                int sx=(int)x-1+(int)k-(int)columns/2;
                int sy=(int)y-1+(int)r-(int)rows/2;
                if (sx>=0 && sx<Width && sy>=0 && sy<Height)
                    expected+=source[sy][sx][c]*weights[r*columns+k];
            }
            if (i>=5 && c==3)
                expected=x>0 && x<=Width && y>0 && y<=Height ? source[y-1][x-1][3] : 0;
            CHECK(fabsf(expected-output[y][x][c])<2e-6f);
        }
        CIVector *custom=[CIVector vectorWithValues:weights count:count];
        CIFilter *named=[CIFilter filterWithName:name withInputParameters:@{kCIInputImageKey:input,
            kCIInputWeightsKey:custom,kCIInputBiasKey:@0.035}];
        CHECK([named valueForKey:kCIInputWeightsKey]==custom && named.outputImage);
        [named setValue:[CIVector vectorWithX:1] forKey:kCIInputWeightsKey];
        CHECK(!named.outputImage);
    }
    CIFilter<CIConvolution> *rgb=[CIFilter convolutionRGB3X3Filter];
    float texel[4]={.65f,.25f,.95f,.96f}, high[2][4]={0};
    CGFloat gain[9]={0,0,0,0,2,0,0,0,0};
    rgb.inputImage=[CIImage imageWithBitmapData:[NSData dataWithBytes:texel length:sizeof(texel)]
        bytesPerRow:sizeof(texel) size:CGSizeMake(1,1) format:kCIFormatRGBAf colorSpace:NULL];
    rgb.weights=[CIVector vectorWithValues:gain count:9];
    rgb.bias=-.125f;
    [software render:rgb.outputImage toBitmap:high rowBytes:sizeof(high) bounds:CGRectMake(0,0,2,1)
        format:kCIFormatRGBAf colorSpace:NULL];
    CHECK(fabsf(high[0][0]-1.175f)<1e-6f && fabsf(high[0][2]-1.775f)<1e-6f && high[0][3]==.96f);
    CHECK(high[1][0]==-.125f && high[1][1]==-.125f && high[1][2]==-.125f && high[1][3]==0);
    puts("Core Image convolution scalar oracle passed");
    return checkMorphologySoftware();
}

static int checkGPUFloat(CIImage *source, CIContext *gpu) {
    IOSurfaceRef output=IOSurfaceCreate((CFDictionaryRef)@{
        (id)kIOSurfaceWidth:@2,(id)kIOSurfaceHeight:@1,(id)kIOSurfaceBytesPerElement:@8,
        (id)kIOSurfacePixelFormat:@((uint32_t)'RGhA')});
    CHECK(output);
    const CGRect bounds=CGRectMake(-1,0,2,1);
    CGFloat gain[9]={0,0,0,0,10,0,0,0,0};
    CIImage *image=[source imageByApplyingFilter:@"CIConvolutionRGB3X3" withInputParameters:@{
        kCIInputWeightsKey:[CIVector vectorWithValues:gain count:9], kCIInputBiasKey:@(-.125)}];
    [gpu render:image toIOSurface:output bounds:bounds colorSpace:NULL];
    CHECK(!IOSurfaceLock(output,IOSurfaceLockReadOnly,NULL));
    const uint16_t *actual=IOSurfaceGetBaseAddress(output);
    CHECK(actual && mine_half_to_float(actual[0])==-.125f && actual[3]==0);
    CHECK(fabsf(mine_half_to_float(actual[4])-(740.f/255-.125f))<.002f);
    CHECK(fabsf(mine_half_to_float(actual[7])-80.f/255)<.0003f);
    IOSurfaceUnlock(output,IOSurfaceLockReadOnly,NULL);
    CFRelease(output);
    return 0;
}

static int checkGPU(const char *video) {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if (!device) return 77;
    [device release];
    NSDictionary *attrs=@{(id)kCVPixelBufferIOSurfacePropertiesKey:@{},
                          (id)kCVPixelBufferMetalCompatibilityKey:@YES};
    CVPixelBufferRef input=NULL, output=NULL;
    CMSampleBufferRef sample=NULL;
    if (video) {
        NSURL *url=[NSURL fileURLWithPath:[NSString stringWithUTF8String:video]];
        AVURLAsset *asset=[AVURLAsset URLAssetWithURL:url options:nil];
        AVAssetTrack *track=[asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        AVAssetReader *reader=[AVAssetReader assetReaderWithAsset:asset error:NULL];
        AVAssetReaderTrackOutput *source=[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
            outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                             (id)kCVPixelBufferMetalCompatibilityKey:@YES}];
        source.alwaysCopiesSampleData=NO;
        CHECK(track && [reader canAddOutput:source]);
        [reader addOutput:source];
        CHECK([reader startReading]);
        sample=[source copyNextSampleBuffer];
        input=CMSampleBufferGetImageBuffer(sample);
        CHECK(input && CVPixelBufferIsPlanar(input));
    } else {
        CHECK(!CVPixelBufferCreate(NULL,Width,Height,kCVPixelFormatType_32BGRA,(CFDictionaryRef)attrs,&input));
    }
    CHECK(!CVPixelBufferCreate(NULL,OutWidth,OutHeight,kCVPixelFormatType_32BGRA,(CFDictionaryRef)attrs,&output));
    CHECK(CVPixelBufferGetIOSurface(input) && CVPixelBufferGetIOSurface(output));
    if (!video) {
        CHECK(!CVPixelBufferLockBaseAddress(input,0));
        uint8_t *bytes=CVPixelBufferGetBaseAddress(input);
        size_t stride=CVPixelBufferGetBytesPerRow(input);
        for (unsigned y=0;y<Height;++y) for (unsigned x=0;x<Width;++x) {
            uint8_t *p=bytes+y*stride+4*x;
            p[3]=80+(15*x+6*y)%175;
            for (unsigned c=0;c<3;++c) p[c]=(23*x+8*y+37*c)%p[3];
        }
        CVPixelBufferUnlockBaseAddress(input,0);
    }
    CIImage *source=[CIImage imageWithCVPixelBuffer:input options:@{kCIImageColorSpace:NSNull.null}];
    CIContext *software=context(YES),*gpu=context(NO);
    CGRect bounds=CGRectMake(-1,-1,OutWidth,OutHeight);
    uint8_t expected[OutHeight][OutWidth*4];
    for (unsigned i=0;i<16;++i) {
        CIImage *image;
        if (i<10) {
            CGFloat weights[49];
            makeWeights(weights,shape[i%5][0],shape[i%5][1]);
            image=[source imageByApplyingFilter:filterNames()[i] withInputParameters:@{
                kCIInputWeightsKey:[CIVector vectorWithValues:weights count:shape[i%5][0]*shape[i%5][1]], kCIInputBiasKey:@0.035}];
        } else if (i<15) {
            image=[source imageByApplyingFilter:morphologyNames()[i-10] withInputParameters:
                i<13 ? @{@"inputRadius":@2.5} : @{@"inputWidth":@7,@"inputHeight":@3}];
        } else {
            image=[source imageByApplyingFilter:@"CIMorphologyMaximum" withInputParameters:@{@"inputRadius":@12}];
        }
        CHECK(image);
        image=[image imageByCroppingToRect:bounds];
        [gpu render:image toCVPixelBuffer:output bounds:bounds colorSpace:NULL];
        [software render:image toBitmap:expected rowBytes:sizeof(expected[0]) bounds:bounds format:kCIFormatBGRA8 colorSpace:NULL];
        CHECK(!CVPixelBufferLockBaseAddress(output,kCVPixelBufferLock_ReadOnly));
        const uint8_t *actual=CVPixelBufferGetBaseAddress(output);
        size_t stride=CVPixelBufferGetBytesPerRow(output);
        for (unsigned y=0;y<OutHeight;++y) for (unsigned x=0;x<4*OutWidth;++x) {
            int delta=(int)actual[y*stride+x]-expected[y][x];
            if (delta<-1 || delta>1)
                fprintf(stderr,"Filter %u, planar %u, pixel (%u,%u) channel %u, got %u expected %u\n",
                        i,video!=NULL,x/4,y,x%4,actual[y*stride+x],expected[y][x]);
            CHECK(delta>=-1 && delta<=1);
        }
        CVPixelBufferUnlockBaseAddress(output,kCVPixelBufferLock_ReadOnly);
    }
    if (!video) CHECK(!checkGPUFloat(source,gpu));
    CVPixelBufferRelease(output);
    if (sample) CFRelease(sample); else CVPixelBufferRelease(input);
    puts(video ? "Core Image convolution NV12 Metal passed" : "Core Image convolution BGRA Metal passed");
    puts(video ? "Core Image morphology NV12 Metal passed" : "Core Image morphology BGRA Metal passed");
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc==1) return checkSoftware();
        CHECK(argc==2 || argc==3);
        CHECK(!strcmp(argv[1],"gpu"));
        return checkGPU(argc==3 ? argv[2] : NULL);
    }
}
