/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVAssetTrack.h>
#import <CoreGraphics/CGAffineTransform.h>

typedef NSUInteger AVMovieWritingOptions;
enum {
    AVMovieWritingAddMovieHeaderToDestination=0,
    AVMovieWritingTruncateDestinationToMovieHeaderOnly=1
};

@class AVMovieTrack;
@interface AVMediaDataStorage : NSObject
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options;
- (NSURL *)URL;
@end

@interface AVMovie : AVAsset <NSCopying,NSMutableCopying>
+ (instancetype)movieWithURL:(NSURL *)url options:(NSDictionary *)options;
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options;
+ (instancetype)movieWithData:(NSData *)data options:(NSDictionary *)options;
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options;
+ (NSArray<NSString *> *)movieTypes;
@property(nonatomic,readonly,copy) NSURL *URL;
@property(nonatomic,readonly,copy) NSData *data;
@property(nonatomic,readonly,copy) NSArray<AVAssetTrack *> *tracks;
@property(nonatomic,readonly,retain) AVMediaDataStorage *defaultMediaDataStorage;
@property(nonatomic,readonly) BOOL canContainMovieFragments;
@property(nonatomic,readonly) BOOL containsMovieFragments;
@property(nonatomic,readonly) float preferredRate;
@property(nonatomic,readonly) float preferredVolume;
@property(nonatomic,readonly) CGAffineTransform preferredTransform;
- (BOOL)isCompatibleWithFileType:(NSString *)fileType;
- (NSData *)movieHeaderWithFileType:(NSString *)fileType error:(NSError **)error;
- (BOOL)writeMovieHeaderToURL:(NSURL *)url fileType:(NSString *)fileType options:(AVMovieWritingOptions)options error:(NSError **)error;
@end

@interface AVMutableMovie : AVMovie
+ (instancetype)movieWithURL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error;
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error;
+ (instancetype)movieWithData:(NSData *)data options:(NSDictionary *)options error:(NSError **)error;
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options error:(NSError **)error;
@property(nonatomic,getter=isModified) BOOL modified;
@property(nonatomic,retain) AVMediaDataStorage *defaultMediaDataStorage;
@property(nonatomic) float preferredRate;
@property(nonatomic) float preferredVolume;
@property(nonatomic) CGAffineTransform preferredTransform;
@end

@interface AVMovieTrack : AVAssetTrack
@property(nonatomic,readonly,getter=isEnabled) BOOL enabled;
@property(nonatomic,readonly) CMTimeScale timescale;
@property(nonatomic,readonly) CMTimeScale naturalTimeScale;
@property(nonatomic,readonly) CGAffineTransform preferredTransform;
@property(nonatomic,readonly) float preferredVolume;
@property(nonatomic,readonly,retain) AVMediaDataStorage *mediaDataStorage;
@end

@interface AVMutableMovieTrack : AVMovieTrack
@property(nonatomic,getter=isEnabled) BOOL enabled;
@property(nonatomic) CGAffineTransform preferredTransform;
@property(nonatomic) float preferredVolume;
@property(nonatomic,retain) AVMediaDataStorage *mediaDataStorage;
@end
