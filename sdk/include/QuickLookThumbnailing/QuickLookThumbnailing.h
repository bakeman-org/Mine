/* SPDX-License-Identifier: MIT */
#pragma once
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

typedef enum QLThumbnailGenerationRequestRepresentationTypes : NSUInteger
    QLThumbnailGenerationRequestRepresentationTypes;
enum __attribute__((flag_enum)) QLThumbnailGenerationRequestRepresentationTypes : NSUInteger {
    QLThumbnailGenerationRequestRepresentationTypeIcon = 1,
    QLThumbnailGenerationRequestRepresentationTypeLowQualityThumbnail = 1 << 1,
    QLThumbnailGenerationRequestRepresentationTypeThumbnail = 1 << 2,
    QLThumbnailGenerationRequestRepresentationTypeAll = NSUIntegerMax,
};
typedef enum QLThumbnailRepresentationType : NSInteger QLThumbnailRepresentationType;
enum QLThumbnailRepresentationType : NSInteger {
    QLThumbnailRepresentationTypeIcon = 0,
    QLThumbnailRepresentationTypeLowQualityThumbnail = 1,
    QLThumbnailRepresentationTypeThumbnail = 2,
};
typedef enum QLThumbnailError : NSInteger QLThumbnailError;
enum QLThumbnailError : NSInteger {
    QLThumbnailErrorGenerationFailed = 0,
    QLThumbnailErrorSavingToURLFailed,
    QLThumbnailErrorNoCachedThumbnail,
    QLThumbnailErrorNoCloudThumbnail,
    QLThumbnailErrorRequestInvalid,
    QLThumbnailErrorRequestCancelled,
};
FOUNDATION_EXPORT NSErrorDomain const QLThumbnailErrorDomain;

@interface QLThumbnailGenerationRequest : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithFileAtURL:(NSURL *)url
                            size:(CGSize)size
                           scale:(CGFloat)scale
             representationTypes:(QLThumbnailGenerationRequestRepresentationTypes)types;
@property(nonatomic, readonly) CGSize size;
@property(nonatomic, readonly) CGFloat scale;
@property(nonatomic, readonly) QLThumbnailGenerationRequestRepresentationTypes representationTypes;
@property(nonatomic) CGFloat minimumDimension;
@property(nonatomic) BOOL iconMode;
@end

@interface QLThumbnailRepresentation : NSObject
@property(nonatomic, readonly) CGImageRef CGImage;
@property(nonatomic, readonly) QLThumbnailRepresentationType type;
@end

@interface QLThumbnailGenerator : NSObject
+ (instancetype)sharedGenerator;
- (void)generateBestRepresentationForRequest:(QLThumbnailGenerationRequest *)request
                          completionHandler:(void (^)(QLThumbnailRepresentation *, NSError *))handler;
- (void)cancelRequest:(QLThumbnailGenerationRequest *)request;
@end
