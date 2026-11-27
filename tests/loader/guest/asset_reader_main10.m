// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { width=320, height=192, frames=12, fps=30 };
#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr, "AssetReader Main10 line %d: %s\n", __LINE__, #test); return 1; \
} } while (0)

static AVAssetReaderTrackOutput *newOutput(AVAssetTrack *track, BOOL full, BOOL metal) {
    OSType pixelFormat=full ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
    NSDictionary *settings=@{(id)kCVPixelBufferPixelFormatTypeKey:@(pixelFormat),
                             (id)kCVPixelBufferMetalCompatibilityKey:@(metal)};
    return [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:settings];
}

static BOOL hdrMatches(CFTypeRef mastering,CFTypeRef light,BOOL hdr) {
    if (!hdr) return !mastering && !light;
    static const uint8_t expectedMastering[]={
        0x21,0x34,0x9b,0xaa,0x19,0x96,0x08,0xfc,0x8a,0x48,0x39,0x08,
        0x3d,0x13,0x40,0x42,0x00,0x98,0x96,0x80,0x00,0x00,0x00,0x32};
    static const uint8_t expectedLight[]={0x04,0x1a,0x01,0x5e};
    return [(id)mastering isEqual:[NSData dataWithBytes:expectedMastering length:sizeof(expectedMastering)]] &&
           [(id)light isEqual:[NSData dataWithBytes:expectedLight length:sizeof(expectedLight)]];
}

static BOOL formatHDRMatches(CMFormatDescriptionRef format,BOOL hdr) {
    return format && hdrMatches(CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_MasteringDisplayColorVolume),
                                CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_ContentLightLevelInfo),hdr);
}

static BOOL formatRangeMatches(CMFormatDescriptionRef format,BOOL full) {
    return format && CFEqual(CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_FullRangeVideo),
                             full ? kCFBooleanTrue : kCFBooleanFalse);
}

static int readAsset(const char *path, BOOL full, BOOL metal,BOOL hdr) {
    NSURL *url=[NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
    AVURLAsset *asset=[AVURLAsset URLAssetWithURL:url options:nil];
    AVAssetTrack *track=[asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    CHECK(track);
    CMFormatDescriptionRef trackFormat=(CMFormatDescriptionRef)track.formatDescriptions.firstObject;
    CHECK(formatHDRMatches(trackFormat,hdr));
    CHECK(formatRangeMatches(trackFormat,full));
    NSError *error=nil;
    AVAssetReader *referenceReader=[AVAssetReader assetReaderWithAsset:asset error:&error];
    AVAssetReaderSampleReferenceOutput *referenceOutput=[AVAssetReaderSampleReferenceOutput assetReaderSampleReferenceOutputWithTrack:track];
    CHECK(referenceReader && !error && [referenceReader canAddOutput:referenceOutput]);
    [referenceReader addOutput:referenceOutput];
    CHECK([referenceReader startReading]);
    CMSampleBufferRef reference=[referenceOutput copyNextSampleBuffer];
    CHECK(reference && formatHDRMatches(CMSampleBufferGetFormatDescription(reference),hdr));
    CHECK(formatRangeMatches(CMSampleBufferGetFormatDescription(reference),full));
    CFRelease(reference);
    [referenceReader cancelReading];

    AVAssetReader *reader=[AVAssetReader assetReaderWithAsset:asset error:&error];
    AVAssetReaderTrackOutput *output=newOutput(track,full,metal);
    CHECK(reader && !error && [reader canAddOutput:output]);
    output.alwaysCopiesSampleData=NO;
    [reader addOutput:output];
    if (![reader startReading]) {
        NSError *underlying=reader.error.userInfo[NSUnderlyingErrorKey];
        fprintf(stderr, "AssetReader could not start on %s: %s (underlying %ld)\n", path,
                reader.error.description.UTF8String, (long)underlying.code);
        return 1;
    }
    unsigned index=0;
    OSType expected=full ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
    for (;;) {
        CMSampleBufferRef sample=[output copyNextSampleBuffer];
        if (!sample) break;
        CHECK(index<frames && CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample),CMTimeMake(index,fps))==0);
        CVPixelBufferRef image=CMSampleBufferGetImageBuffer(sample);
        CHECK(image && CVPixelBufferGetPixelFormatType(image)==expected &&
              CVPixelBufferGetWidth(image)==width && CVPixelBufferGetHeight(image)==height &&
              CVPixelBufferGetPlaneCount(image)==2);
        CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
        CHECK(CMFormatDescriptionGetMediaSubType(format)==expected && formatHDRMatches(format,hdr));
        CHECK(CMVideoFormatDescriptionMatchesImageBuffer(format,image));
        CVAttachmentMode masteringMode=kCVAttachmentMode_ShouldNotPropagate,lightMode=masteringMode;
        CFTypeRef mastering=CVBufferGetAttachment(image,kCVImageBufferMasteringDisplayColorVolumeKey,&masteringMode);
        CFTypeRef light=CVBufferGetAttachment(image,kCVImageBufferContentLightLevelInfoKey,&lightMode);
        CHECK(hdrMatches(mastering,light,hdr));
        CHECK(!hdr || (masteringMode==kCVAttachmentMode_ShouldPropagate && lightMode==kCVAttachmentMode_ShouldPropagate));
        CHECK(CFEqual(CVBufferGetAttachment(image,kCVImageBufferColorPrimariesKey,NULL),kCVImageBufferColorPrimaries_ITU_R_2020));
        CHECK(CFEqual(CVBufferGetAttachment(image,kCVImageBufferTransferFunctionKey,NULL),kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ));
        CHECK(CFEqual(CVBufferGetAttachment(image,kCVImageBufferYCbCrMatrixKey,NULL),kCVImageBufferYCbCrMatrix_ITU_R_2020));
        id range=(id)CVBufferGetAttachment(image,kCMFormatDescriptionExtension_FullRangeVideo,NULL);
        CHECK(range && [range boolValue]==full);
        CHECK(!CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly));
        for (unsigned plane=0;plane<2;plane++) {
            const uint8_t *data=CVPixelBufferGetBaseAddressOfPlane(image,plane);
            size_t stride=CVPixelBufferGetBytesPerRowOfPlane(image,plane);
            size_t rows=CVPixelBufferGetHeightOfPlane(image,plane);
            CHECK(data && stride>=width*2 && rows==(plane?height/2:height));
            for (size_t row=0;row<rows;row++)
                CHECK(fwrite(data+row*stride,width*2,1,stdout)==1);
        }
        CHECK(!CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly));
        CFRelease(sample);
        index++;
    }
    if (reader.status!=AVAssetReaderStatusCompleted || index!=frames) {
        fprintf(stderr, "AssetReader stopped at frame %u with status %ld: %s\n", index,(long)reader.status,
                reader.error.description.UTF8String ?: "<no error>");
        return 1;
    }

    AVAssetReader *wrong=[AVAssetReader assetReaderWithAsset:asset error:&error];
    AVAssetReaderTrackOutput *wrongOutput=newOutput(track,!full,metal);
    CHECK(wrong && [wrong canAddOutput:wrongOutput]);
    [wrong addOutput:wrongOutput];
    CHECK(![wrong startReading] && wrong.status==AVAssetReaderStatusFailed && wrong.error);
    return 0;
}

int main(int argc,char **argv) {
    if (argc!=5) return 2;
    @autoreleasepool {
        return readAsset(argv[1],!strcmp(argv[2],"full"),!strcmp(argv[3],"metal"),!strcmp(argv[4],"hdr"));
    }
}
