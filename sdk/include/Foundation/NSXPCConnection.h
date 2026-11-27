/* SPDX-License-Identifier: MIT -- independently authored public NSXPC declarations. */
#pragma once
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSCoder.h>
#include <sys/types.h>
@class NSString,NSSet,NSMethodSignature,NSError,NSXPCConnection,NSXPCInterface,NSXPCListener;
@protocol NSXPCProxyCreating
- (id)remoteObjectProxy;
- (id)remoteObjectProxyWithErrorHandler:(void(^)(NSError *))handler;
- (id)synchronousRemoteObjectProxyWithErrorHandler:(void(^)(NSError *))handler;
@end
@interface NSXPCInterface:NSObject
+ (instancetype)interfaceWithProtocol:(Protocol *)protocol;
@property(assign) Protocol *protocol;
- (void)setClasses:(NSSet *)classes forSelector:(SEL)selector argumentIndex:(NSUInteger)index ofReply:(BOOL)reply;
- (NSSet *)classesForSelector:(SEL)selector argumentIndex:(NSUInteger)index ofReply:(BOOL)reply;
- (void)setInterface:(NSXPCInterface *)interface forSelector:(SEL)selector argumentIndex:(NSUInteger)index ofReply:(BOOL)reply;
- (NSXPCInterface *)interfaceForSelector:(SEL)selector argumentIndex:(NSUInteger)index ofReply:(BOOL)reply;
@end
@interface NSXPCListenerEndpoint:NSObject<NSSecureCoding>
@end
@protocol NSXPCListenerDelegate<NSObject>
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)connection;
@end
@interface NSXPCListener:NSObject
+ (instancetype)anonymousListener;
+ (instancetype)serviceListener;
- (instancetype)initWithMachServiceName:(NSString *)name;
@property(assign) id<NSXPCListenerDelegate> delegate;
@property(readonly,retain) NSXPCListenerEndpoint *endpoint;
- (void)resume;
- (void)suspend;
- (void)invalidate;
@end
typedef NSUInteger NSXPCConnectionOptions;
enum {NSXPCConnectionPrivileged=1u<<12};
@interface NSXPCConnection:NSObject<NSXPCProxyCreating>
- (instancetype)initWithListenerEndpoint:(NSXPCListenerEndpoint *)endpoint;
- (instancetype)initWithServiceName:(NSString *)name;
- (instancetype)initWithMachServiceName:(NSString *)name options:(NSXPCConnectionOptions)options;
@property(retain) id exportedObject;
@property(retain) NSXPCInterface *exportedInterface;
@property(retain) NSXPCInterface *remoteObjectInterface;
@property(copy) void(^invalidationHandler)(void);
@property(copy) void(^interruptionHandler)(void);
@property(readonly,copy) NSString *serviceName;
@property(readonly) pid_t processIdentifier;
@property(readonly) uid_t effectiveUserIdentifier;
@property(readonly) gid_t effectiveGroupIdentifier;
+ (NSXPCConnection *)currentConnection;
- (void)resume;
- (void)suspend;
- (void)invalidate;
@end
