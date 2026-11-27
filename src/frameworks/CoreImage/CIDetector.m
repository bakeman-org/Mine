/* SPDX-License-Identifier: MIT */
#import "MineQRCode.h"
#include <quirc.h>
#include <math.h>
#include <stdlib.h>

@implementation CIFeature
- (NSString *)type { return nil; }
- (CGRect)bounds { return CGRectZero; }
@end

@interface CIQRCodeFeature ()
- (instancetype)initWithCode:(const struct quirc_code *)code data:(const struct quirc_data *)data extent:(CGRect)extent;
@end
@implementation CIQRCodeFeature {
    CGRect _bounds;
    CGPoint _corners[4];
    NSString *_message;
    NSData *_payloadData;
}
- (instancetype)initWithCode:(const struct quirc_code *)code data:(const struct quirc_data *)data extent:(CGRect)extent {
    if (!(self=[super init])) return nil;
    for (size_t i=0; i<4; ++i) {
        _corners[i]=CGPointMake(extent.origin.x+code->corners[i].x, CGRectGetMaxY(extent)-code->corners[i].y);
    }
    CGFloat xmin=_corners[0].x,xmax=xmin,ymin=_corners[0].y,ymax=ymin;
    for (size_t i=1; i<4; ++i) {
        xmin=fmin(xmin,_corners[i].x);xmax=fmax(xmax,_corners[i].x);
        ymin=fmin(ymin,_corners[i].y);ymax=fmax(ymax,_corners[i].y);
    }
    _bounds=CGRectMake(xmin,ymin,xmax-xmin,ymax-ymin);
    if (data) {
        _payloadData=[[NSData alloc] initWithBytes:data->payload length:data->payload_len];
        NSStringEncoding encoding=NSUTF8StringEncoding;
        if (data->eci==QUIRC_ECI_ISO_8859_1 || data->eci==3) encoding=NSISOLatin1StringEncoding;
        else if(data->eci && data->eci!=QUIRC_ECI_UTF_8) return self;
        _message=[[NSString alloc] initWithBytes:data->payload length:data->payload_len encoding:encoding];
        if(!_message && !data->eci)
            _message=[[NSString alloc] initWithBytes:data->payload length:data->payload_len encoding:NSISOLatin1StringEncoding];
    }
    return self;
}
- (NSString *)type { return CIFeatureTypeQRCode; }
- (CGRect)bounds { return _bounds; }
- (CGPoint)topLeft { return _corners[0]; }
- (CGPoint)topRight { return _corners[1]; }
- (CGPoint)bottomRight { return _corners[2]; }
- (CGPoint)bottomLeft { return _corners[3]; }
- (NSString *)messageString { return _message; }
- (NSData *)minePayloadData { return _payloadData; }
- (void)dealloc { [_message release]; [_payloadData release]; [super dealloc]; }
@end

static BOOL validQRImageExtent(CGRect extent) {
    CGFloat width=extent.size.width,height=extent.size.height;
    return isfinite(extent.origin.x) && isfinite(extent.origin.y) &&
        width>0 && height>0 && width<=16384 && height<=16384 && width*height<=67108864;
}

@implementation CIDetector {
    CIContext *_context;
    struct quirc *_reader;
}
+ (CIDetector *)detectorOfType:(NSString *)type context:(CIContext *)context options:(NSDictionary *)options {
    if (![type isEqual:CIDetectorTypeQRCode] || (context && ![context isKindOfClass:CIContext.class])) return nil;
    if (options && ![options isKindOfClass:NSDictionary.class]) return nil;
    for(id key in options) {
        if(![key isEqual:CIDetectorAccuracy])return nil;
        id accuracy=options[key];
        if(![accuracy isEqual:CIDetectorAccuracyHigh] && ![accuracy isEqual:CIDetectorAccuracyLow]) return nil;
    }
    CIDetector *detector=[self new];
    detector->_reader=quirc_new();
    detector->_context=[(context ?: [CIContext contextWithOptions:nil]) retain];
    if(!detector->_reader || !detector->_context) { [detector release];return nil; }
    return [detector autorelease];
}
- (NSArray<CIFeature *> *)featuresInImage:(CIImage *)image { return [self featuresInImage:image options:nil]; }
- (NSArray<CIFeature *> *)featuresInImage:(CIImage *)image options:(NSDictionary *)options {
    if(![image isKindOfClass:CIImage.class] || (options && ![options isKindOfClass:NSDictionary.class])) return nil;
    CGRect raw=image.extent;
    if(!validQRImageExtent(raw)) return nil;
    CGRect extent=CGRectIntegral(raw);
    if(!validQRImageExtent(extent)) return nil;
    size_t width=extent.size.width,height=extent.size.height;
    CGImageRef raster=[_context createCGImage:image fromRect:extent];
    if(!raster) return nil;
    CFDataRef pixelData=CGDataProviderCopyData(CGImageGetDataProvider(raster));
    size_t stride=CGImageGetBytesPerRow(raster);
    CGImageRelease(raster);
    if(!pixelData || stride<width*4 || CFDataGetLength(pixelData)<stride*height) {
        if(pixelData)CFRelease(pixelData);
        return nil;
    }
    @try {
        return [self mineQRFeaturesInExtent:extent fillGrayscale:^BOOL(uint8_t *gray,size_t w,size_t h) {
            const uint8_t *bgra=CFDataGetBytePtr(pixelData);
            for(size_t y=0;y<h;y++) {
                const uint8_t *p=bgra+y*stride;
                for(size_t x=0;x<w;x++,p+=4) gray[y*w+x]=(29u*p[0]+150u*p[1]+77u*p[2]+128u)>>8;
            }
            return YES;
        }];
    } @finally { CFRelease(pixelData); }
}
- (NSArray<CIQRCodeFeature *> *)mineQRFeaturesInExtent:(CGRect)extent
    fillGrayscale:(BOOL (^)(uint8_t *,size_t,size_t))fill {
    if(!_reader || !validQRImageExtent(extent) || !fill) return nil;
    size_t width=extent.size.width,height=extent.size.height;
    if(width!=extent.size.width || height!=extent.size.height) return nil;
    NSMutableArray *result=[NSMutableArray array];
    @synchronized(self) {
        int priorW,priorH;
        quirc_begin(_reader,&priorW,&priorH);
        if(((size_t)priorW!=width || (size_t)priorH!=height) && quirc_resize(_reader,width,height)<0) return nil;
        uint8_t *gray=quirc_begin(_reader,NULL,NULL);
        if (!fill(gray,width,height)) return nil;
        quirc_end(_reader);
        int count=quirc_count(_reader);
        for(int i=0;i<count;++i) {
            struct quirc_code code;
            struct quirc_data data;
            quirc_extract(_reader,i,&code);
            quirc_decode_error_t status=quirc_decode(&code,&data);
            if(status==QUIRC_ERROR_DATA_ECC) { quirc_flip(&code);status=quirc_decode(&code,&data); }
            CIQRCodeFeature *feature=[[CIQRCodeFeature alloc] initWithCode:&code data:status ? NULL:&data extent:extent];
            if(feature){[result addObject:feature];[feature release];}
        }
    }
    return [[result copy] autorelease];
}
- (void)dealloc { quirc_destroy(_reader);[_context release];[super dealloc]; }
@end
