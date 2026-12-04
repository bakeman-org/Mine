/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSData.h>
#import <Foundation/NSRunLoop.h>
#include <stdint.h>
@class NSURL, NSError, NSStream;
typedef NSUInteger NSStreamStatus;
enum {
    NSStreamStatusNotOpen,
    NSStreamStatusOpening,
    NSStreamStatusOpen,
    NSStreamStatusReading,
    NSStreamStatusWriting,
    NSStreamStatusAtEnd,
    NSStreamStatusClosed,
    NSStreamStatusError
};
typedef NS_OPTIONS(NSUInteger, NSStreamEvent) {
    NSStreamEventNone = 0,
    NSStreamEventOpenCompleted = 1UL << 0,
    NSStreamEventHasBytesAvailable = 1UL << 1,
    NSStreamEventHasSpaceAvailable = 1UL << 2,
    NSStreamEventErrorOccurred = 1UL << 3,
    NSStreamEventEndEncountered = 1UL << 4,
};
@protocol NSStreamDelegate <NSObject>
@optional
- (void)stream:(NSStream *)stream handleEvent:(NSStreamEvent)event;
@end
typedef NSString *NSStreamPropertyKey;
FOUNDATION_EXPORT NSStreamPropertyKey const NSStreamDataWrittenToMemoryStreamKey,
    NSStreamFileCurrentOffsetKey, NSStreamNetworkServiceType,
    NSStreamNetworkServiceTypeBackground, NSStreamNetworkServiceTypeVideo,
    NSStreamNetworkServiceTypeVoice, NSStreamNetworkServiceTypeVoIP,
    NSStreamNetworkServiceTypeCallSignaling;
FOUNDATION_EXPORT NSStreamPropertyKey const NSStreamSocketSecurityLevelKey,
    NSStreamSOCKSProxyConfigurationKey, NSStreamSOCKSProxyHostKey,
    NSStreamSOCKSProxyPortKey, NSStreamSOCKSProxyVersionKey,
    NSStreamSOCKSProxyUserKey, NSStreamSOCKSProxyPasswordKey;
FOUNDATION_EXPORT NSString *const NSStreamSocketSecurityLevelNone;
FOUNDATION_EXPORT NSString *const NSStreamSocketSecurityLevelSSLv2;
FOUNDATION_EXPORT NSString *const NSStreamSocketSecurityLevelSSLv3;
FOUNDATION_EXPORT NSString *const NSStreamSocketSecurityLevelTLSv1;
FOUNDATION_EXPORT NSString *const NSStreamSocketSecurityLevelNegotiatedSSL;
FOUNDATION_EXPORT NSString *const NSStreamSOCKSProxyVersion4;
FOUNDATION_EXPORT NSString *const NSStreamSOCKSProxyVersion5;
@interface NSStream : NSObject
- (void)open;
- (void)close;
@property(nonatomic, weak) id<NSStreamDelegate> delegate;
- (void)scheduleInRunLoop:(NSRunLoop *)runLoop forMode:(NSRunLoopMode)mode;
- (void)removeFromRunLoop:(NSRunLoop *)runLoop forMode:(NSRunLoopMode)mode;
@property(readonly) NSStreamStatus streamStatus;
@property(readonly, copy) NSError *streamError;
- (id)propertyForKey:(NSStreamPropertyKey)key;
- (BOOL)setProperty:(id)property forKey:(NSStreamPropertyKey)key;
@end
@interface NSInputStream : NSStream
+ (instancetype)inputStreamWithData:(NSData *)data;
+ (instancetype)inputStreamWithFileAtPath:(NSString *)path;
+ (instancetype)inputStreamWithURL:(NSURL *)url;
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithFileAtPath:(NSString *)path;
- (instancetype)initWithURL:(NSURL *)url;
- (NSInteger)read:(uint8_t *)buffer maxLength:(NSUInteger)length;
- (BOOL)getBuffer:(uint8_t **)buffer length:(NSUInteger *)length;
@property(readonly) BOOL hasBytesAvailable;
@end
@interface NSOutputStream : NSStream
+ (instancetype)outputStreamToMemory;
+ (instancetype)outputStreamToBuffer:(uint8_t *)buffer capacity:(NSUInteger)capacity;
+ (instancetype)outputStreamToFileAtPath:(NSString *)path append:(BOOL)append;
+ (instancetype)outputStreamWithURL:(NSURL *)url append:(BOOL)append;
- (instancetype)initToMemory;
- (instancetype)initToBuffer:(uint8_t *)buffer capacity:(NSUInteger)capacity;
- (instancetype)initToFileAtPath:(NSString *)path append:(BOOL)append;
- (instancetype)initWithURL:(NSURL *)url append:(BOOL)append;
- (NSInteger)write:(const uint8_t *)buffer maxLength:(NSUInteger)length;
@property(readonly) BOOL hasSpaceAvailable;
@end
