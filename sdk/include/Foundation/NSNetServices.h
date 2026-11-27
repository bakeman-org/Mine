/* SPDX-License-Identifier: MIT -- public Objective-C DNS-SD surface. */
#pragma once
#import <Foundation/Foundation.h>
@class NSNetService,NSNetServiceBrowser,NSInputStream,NSOutputStream;
FOUNDATION_EXPORT NSString *const NSNetServicesErrorCode,*const NSNetServicesErrorDomain;
enum { NSNetServicesUnknownError=-72000,NSNetServicesCollisionError=-72001,
       NSNetServicesNotFoundError=-72002,NSNetServicesActivityInProgress=-72003,
       NSNetServicesBadArgumentError=-72004,NSNetServicesCancelledError=-72005,
       NSNetServicesInvalidError=-72006,NSNetServicesTimeoutError=-72007 };
typedef NS_OPTIONS(NSUInteger, NSNetServiceOptions) {
    NSNetServiceNoAutoRename = 1UL << 0,
    NSNetServiceListenForConnections = 1UL << 1,
};
@protocol NSNetServiceBrowserDelegate <NSObject>
@optional
- (void)netServiceBrowserWillSearch:(NSNetServiceBrowser *)browser;
- (void)netServiceBrowserDidStopSearch:(NSNetServiceBrowser *)browser;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didNotSearch:(NSDictionary *)error;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didFindDomain:(NSString *)domain moreComing:(BOOL)more;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didRemoveDomain:(NSString *)domain moreComing:(BOOL)more;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didFindService:(NSNetService *)service moreComing:(BOOL)more;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didRemoveService:(NSNetService *)service moreComing:(BOOL)more;
@end
@protocol NSNetServiceDelegate <NSObject>
@optional
- (void)netServiceWillPublish:(NSNetService *)service;
- (void)netServiceDidPublish:(NSNetService *)service;
- (void)netService:(NSNetService *)service didNotPublish:(NSDictionary *)error;
- (void)netService:(NSNetService *)service didAcceptConnectionWithInputStream:(NSInputStream *)inputStream
      outputStream:(NSOutputStream *)outputStream;
- (void)netServiceWillResolve:(NSNetService *)service;
- (void)netServiceDidResolveAddress:(NSNetService *)service;
- (void)netService:(NSNetService *)service didUpdateTXTRecordData:(NSData *)data;
- (void)netServiceDidStop:(NSNetService *)service;
- (void)netService:(NSNetService *)service didNotResolve:(NSDictionary *)error;
@end
@interface NSNetService : NSObject
- (instancetype)initWithDomain:(NSString *)domain type:(NSString *)type name:(NSString *)name;
- (instancetype)initWithDomain:(NSString *)domain type:(NSString *)type name:(NSString *)name port:(NSInteger)port;
@property(nonatomic,weak) id<NSNetServiceDelegate> delegate;
@property(readonly,copy) NSString *domain,*type,*name,*hostName;
@property(readonly) NSInteger port;
@property(readonly,copy) NSArray *addresses;
@property(readonly,copy) NSData *TXTRecordData;
- (BOOL)setTXTRecordData:(NSData *)data;
- (void)publish;
- (void)publishWithOptions:(NSNetServiceOptions)options;
- (void)resolveWithTimeout:(NSTimeInterval)timeout;
- (void)startMonitoring;
- (void)stopMonitoring;
- (void)stop;
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
+ (NSDictionary *)dictionaryFromTXTRecordData:(NSData *)data;
+ (NSData *)dataFromTXTRecordDictionary:(NSDictionary *)dictionary;
@end
@interface NSNetServiceBrowser : NSObject
@property(nonatomic,weak) id<NSNetServiceBrowserDelegate> delegate;
@property BOOL includesPeerToPeer;
- (void)searchForBrowsableDomains;
- (void)searchForRegistrationDomains;
- (void)searchForServicesOfType:(NSString *)type inDomain:(NSString *)domain;
- (void)stop;
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
@end
