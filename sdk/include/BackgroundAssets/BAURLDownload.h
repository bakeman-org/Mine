/* SPDX-License-Identifier: MIT */
#pragma once
#import <BackgroundAssets/BADownload.h>

NS_ASSUME_NONNULL_BEGIN

@interface BAURLDownload : BADownload
- (instancetype)initWithIdentifier:(NSString *)identifier request:(NSURLRequest *)request
         applicationGroupIdentifier:(NSString *)applicationGroupIdentifier;
- (instancetype)initWithIdentifier:(NSString *)identifier request:(NSURLRequest *)request
         applicationGroupIdentifier:(NSString *)applicationGroupIdentifier
                          priority:(BADownloaderPriority)priority;
- (instancetype)initWithIdentifier:(NSString *)identifier request:(NSURLRequest *)request
                          fileSize:(NSUInteger)fileSize
         applicationGroupIdentifier:(NSString *)applicationGroupIdentifier;
- (instancetype)initWithIdentifier:(NSString *)identifier request:(NSURLRequest *)request
                         essential:(BOOL)essential fileSize:(NSUInteger)fileSize
         applicationGroupIdentifier:(NSString *)applicationGroupIdentifier
                          priority:(BADownloaderPriority)priority;
@end

NS_ASSUME_NONNULL_END
