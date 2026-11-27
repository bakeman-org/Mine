/* SPDX-License-Identifier: MIT -- VisionKit backed by CoreImage quirc barcode/QR detector. */
#import <VisionKit/VisionKit.h>
#import <CoreImage/CoreImage.h>
#include <dispatch/dispatch.h>

@interface VKImageAnalysis () {
@public NSString *_transcript; VKAnalysisTypes _foundTypes;
}
- (instancetype)initWithTranscript:(NSString *)transcript foundTypes:(VKAnalysisTypes)types;
@end
@implementation VKImageAnalysis
@synthesize transcript = _transcript;
- (instancetype)initWithTranscript:(NSString *)transcript foundTypes:(VKAnalysisTypes)types {
    if ((self = [super init])) {
        _transcript = [transcript copy] ?: [@"" copy];
        _foundTypes = types;
    }
    return self;
}
- (BOOL)hasResultsForAnalysisTypes:(VKAnalysisTypes)analysisTypes {
    return (_foundTypes & analysisTypes) != 0;
}
- (void)dealloc { [_transcript release]; [super dealloc]; }
@end

@interface VKImageAnalyzerRequest () {
@public VKAnalysisTypes _analysisTypes; CGImageRef _cgImage;
}
@end
@implementation VKImageAnalyzerRequest
@synthesize analysisTypes = _analysisTypes;
- (instancetype)initWithImage:(NSImage *)image orientation:(NSInteger)orientation requestTypes:(VKAnalysisTypes)analysisTypes {
    (void)orientation;
    CGImageRef cg = [image CGImageForProposedRect:NULL context:nil hints:nil];
    return [self initWithCGImage:cg orientation:orientation requestTypes:analysisTypes];
}
- (instancetype)initWithCGImage:(CGImageRef)image orientation:(NSInteger)orientation requestTypes:(VKAnalysisTypes)analysisTypes {
    (void)orientation;
    if ((self = [super init])) {
        _cgImage = image ? CGImageRetain(image) : NULL;
        _analysisTypes = analysisTypes;
    }
    return self;
}
- (void)dealloc { if (_cgImage) CGImageRelease(_cgImage); [super dealloc]; }
@end

@implementation VKImageAnalyzer
+ (BOOL)isSupported { return YES; }
+ (VKAnalysisTypes)supportedAnalysisTypes { return VKAnalysisTypeMachineReadableCode; }
- (void)processRequest:(VKImageAnalyzerRequest *)request
       progressHandler:(void (^)(double))progressHandler
     completionHandler:(void (^)(VKImageAnalysis *, NSError *))completionHandler {
    if (!request) {
        if (completionHandler) completionHandler(nil, [NSError errorWithDomain:NSCocoaErrorDomain code:1024 userInfo:nil]);
        return;
    }
    [request retain];
    void (^prog)(double) = [progressHandler copy];
    void (^done)(VKImageAnalysis *, NSError *) = [completionHandler copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSMutableArray<NSString *> *parts = [NSMutableArray array];
            VKAnalysisTypes found = VKAnalysisTypeNone;
            if (request->_cgImage && (request->_analysisTypes & VKAnalysisTypeMachineReadableCode)) {
                CIImage *ci = [CIImage imageWithCGImage:request->_cgImage];
                CIDetector *detector = [CIDetector detectorOfType:CIDetectorTypeQRCode context:nil options:@{CIDetectorAccuracy: CIDetectorAccuracyHigh}];
                NSArray<CIFeature *> *features = [detector featuresInImage:ci];
                for (CIFeature *f in features) {
                    if ([f isKindOfClass:CIQRCodeFeature.class]) {
                        NSString *msg = [(CIQRCodeFeature *)f messageString];
                        if (msg.length) {
                            [parts addObject:msg];
                            found |= VKAnalysisTypeMachineReadableCode;
                        }
                    }
                }
            }
            if (prog) prog(1.0);
            VKImageAnalysis *analysis = [[[VKImageAnalysis alloc]
                initWithTranscript:[parts componentsJoinedByString:@"\n"] foundTypes:found] autorelease];
            if (done) done(analysis, nil);
        }
        [request release];
        [prog release];
        [done release];
    });
}
@end

@implementation VKImageAnalysisOverlayView { VKImageAnalysis *_analysis; }
@synthesize analysis = _analysis;
- (void)dealloc { [_analysis release]; [super dealloc]; }
@end
