/* SPDX-License-Identifier: MIT -- private Mine broker protocol, not Apple PlugInKit wire. */
#import <PlugInKit/PlugInKit.h>
#import <mine/plugin_requests.h>
#import <mine/xpc_services.h>
#import <mine/extension_context.h>
#include <pthread.h>
#include "../Foundation/XPCDispatch.h"
@protocol MinePKBroker <NSObject>
- (void)readyIdentifier:(NSString *)identifier protocol:(NSString *)protocol hostProtocol:(NSString *)hostProtocol reply:(void(^)(BOOL,NSError *))reply;
- (void)beginRequest:(NSUUID *)identifier items:(NSArray *)items reply:(void(^)(NSArray *,NSError *))reply;
- (void)cancelRequest:(NSUUID *)identifier reply:(void(^)(NSError *))reply;
@end
@interface NSXPCConnection (MinePluginBundle)
+ (instancetype)mineConnectionWithServiceBundle:(NSBundle *)bundle;
@end
@interface PKService (MineBroker)
- (void)minePrepareConnection:(NSXPCConnection *)connection identifier:(NSString *)identifier protocol:(NSString *)protocol hostProtocol:(NSString *)hostProtocol reply:(void(^)(BOOL,NSError *))reply;
@end
#import <mine/extension_metadata.h>
NSDictionary *pkPrincipalInfo(NSDictionary *info);
NSError *pkError(NSInteger code,NSString *reason);
NSXPCInterface *pkBrokerInterface(void);
extern NSString *const pkBrokerSlot;
