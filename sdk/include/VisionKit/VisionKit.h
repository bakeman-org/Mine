/* SPDX-License-Identifier: MIT -- VisionKit public interface. */
#pragma once
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>

typedef NS_OPTIONS(NSUInteger, VKAnalysisTypes) {
    VKAnalysisTypeNone = 0, VKAnalysisTypeText = 1 << 0,
    VKAnalysisTypeDataDetectors = 1 << 1, VKAnalysisTypeMachineReadableCode = 1 << 2,
};

@interface VKImageAnalysis : NSObject
@property(nonatomic, readonly) NSString *transcript;
- (BOOL)hasResultsForAnalysisTypes:(VKAnalysisTypes)analysisTypes;
@end

@interface VKImageAnalyzerRequest : NSObject
@property(nonatomic, readonly) VKAnalysisTypes analysisTypes;
- (instancetype)initWithImage:(NSImage *)image orientation:(NSInteger)orientation requestTypes:(VKAnalysisTypes)analysisTypes;
- (instancetype)initWithCGImage:(CGImageRef)image orientation:(NSInteger)orientation requestTypes:(VKAnalysisTypes)analysisTypes;
@end

@interface VKImageAnalyzer : NSObject
@property(class, nonatomic, readonly) BOOL isSupported;
@property(class, nonatomic, readonly) VKAnalysisTypes supportedAnalysisTypes;
- (void)processRequest:(VKImageAnalyzerRequest *)request
       progressHandler:(void (^)(double progress))progressHandler
     completionHandler:(void (^)(VKImageAnalysis *analysis, NSError *error))completionHandler;
@end

@interface VKImageAnalysisOverlayView : NSView
@property(nonatomic, retain) VKImageAnalysis *analysis;
@end
