/* SPDX-License-Identifier: MIT -- observed signatures, own bounded bundle/service implementation. */
#pragma once
#import <Foundation/Foundation.h>
#include <stdbool.h>
extern NSString *const PKProtocolAttribute;
@protocol PKPlugIn <NSObject>
@property(readonly,copy) NSString *identifier;
@property(readonly,copy) NSString *version;
@property(readonly,retain) NSURL *url, *containingUrl;
@property(readonly,copy) NSDictionary *attributes;
@property(readonly,copy) NSDictionary *bundleInfoDictionary;
@property(readonly,copy) NSString *localizedName;
@property(readonly) bool active;
@property(readonly) id plugInPrincipal;
- (void)setHostPrincipal:(id)principal withProtocol:(Protocol *)protocol;
- (void)beginUsing:(void(^)(NSError *))completion;
- (BOOL)beginUsingWithError:(NSError **)error;
- (void)endUsing:(void(^)(NSError *))completion;
- (BOOL)endUsingWithError:(NSError **)error;
@end
@interface PKHost : NSObject
+ (instancetype)defaultHost;
- (void)discoverPlugInsForAttributes:(NSDictionary *)attributes flags:(NSUInteger)flags found:(void(^)(NSSet *,NSError *))found;
@end
@protocol PKServiceDelegate <NSObject>
- (id)rootObjectForPlugIn:(NSString *)identifier;
@end
@interface PKService : NSObject <NSXPCListenerDelegate>
+ (instancetype)defaultService;
+ (void)main;
@property(retain) id<PKServiceDelegate> delegate;
- (void)run;
- (void)runUsingServiceListener:(BOOL)useServiceListener;
- (id)hostPrincipalForPlugInNamed:(NSString *)identifier;
- (id)plugInPrincipalForPlugInNamed:(NSString *)identifier;
@end
