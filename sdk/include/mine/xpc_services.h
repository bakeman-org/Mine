/* SPDX-License-Identifier: MIT -- private Mine framework integration, not Apple public API or wire. */
#pragma once
#import <Foundation/NSXPCConnection.h>
@class NSString,NSBundle;
/* The registered name is the wire whitelist. Factory executes outside connection/registry locks,
 * returns an autoreleased actual object, and sets an autoreleased actual per-connection interface.
 * The interface protocol must equal the registered template; its allowed classes/subinterfaces may vary.
 * Factory must only construct the lightweight service root; Cocoa UI work belongs to the main run loop.
 */
@interface NSXPCConnection (MineNamedServices)
/* Internal scoped invocation context for thread-affine framework forwarding. Does not change NSThread identity. */
+ (void)minePerformWithCurrentConnection:(NSXPCConnection*)connection block:(void(^)(void))block;
+ (void)mineRegisterService:(NSString*)name
                  interface:(NSXPCInterface*)interface
                    factory:(id(^)(NSXPCConnection*,NSXPCInterface**))factory;
/* Uses a real supplied protocol without mutating the connection's public remoteObjectInterface.
 * Destination remains the peer's ordinary exported object/interface; this grants no extra receiver methods. */
- (id)mineRemoteObjectProxyForInterface:(NSXPCInterface*)interface
                           synchronous:(BOOL)synchronous
                          errorHandler:(void(^)(NSError*))handler;
- (id)mineRemoteObjectProxyForService:(NSString*)name
                           interface:(NSXPCInterface*)interface
                         synchronous:(BOOL)synchronous
                        errorHandler:(void(^)(NSError*))handler;
@end

/* Exact framework-discovered bundle; same genuine Application-service validator and PID handshake. */
@interface NSXPCConnection (MineBundleServices)
+ (instancetype)mineConnectionWithServiceBundle:(NSBundle*)bundle;
@end
