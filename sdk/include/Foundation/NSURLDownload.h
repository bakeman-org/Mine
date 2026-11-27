/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSURLResponse.h>
#import <Foundation/NSError.h>
@class NSURLDownload;
@protocol NSURLDownloadDelegate <NSObject>
@optional
- (void)downloadDidBegin:(NSURLDownload *)download;
- (NSURLRequest *)download:(NSURLDownload *)download willSendRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)response;
- (void)download:(NSURLDownload *)download didReceiveResponse:(NSURLResponse *)response;
- (void)download:(NSURLDownload *)download decideDestinationWithSuggestedFilename:(NSString *)filename;
- (void)download:(NSURLDownload *)download didCreateDestination:(NSString *)path;
- (void)download:(NSURLDownload *)download didReceiveDataOfLength:(NSUInteger)length;
- (void)downloadDidFinish:(NSURLDownload *)download;
- (void)download:(NSURLDownload *)download didFailWithError:(NSError *)error;
@end
@interface NSURLDownload : NSObject
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id<NSURLDownloadDelegate>)delegate;
@property(readonly,copy) NSURLRequest *request;
@property BOOL deletesFileUponFailure;
@property(readonly,copy) NSData *resumeData;
+ (BOOL)canResumeDownloadDecodedWithEncodingMIMEType:(NSString *)type;
- (void)setDestination:(NSString *)path allowOverwrite:(BOOL)overwrite;
- (void)cancel;
@end
