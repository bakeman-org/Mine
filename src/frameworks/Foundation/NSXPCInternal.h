/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <Foundation/NSProxy.h>
#import <objc/runtime.h>
#include <mine/xpc_transport.h>
#include <pthread.h>
#include <stdint.h>
@interface MXMethod:NSObject {
@public NSMethodSignature *signature,*replySignature;NSArray *types,*replyTypes;NSInteger replyIndex;
}
@end
@interface NSXPCInterface (MineXPC)
- (MXMethod *)mineMethod:(SEL)selector;
- (NSSet *)mineAllAllowedClasses;
@end
@interface NSXPCListenerEndpoint (MineXPC)
- (instancetype)mineInitWithAddress:(const struct mine_xpc_endpoint *)address;
- (BOOL)mineGetAddress:(struct mine_xpc_endpoint *)address;
@end
NSError *mineXPCError(NSInteger code,NSString *reason);
void mineXPCRaise(NSString *reason);
NSArray *mineXPCTypes(NSString *encoding,NSMutableDictionary *blocks);
NSString *mineXPCBaseType(NSString *encoding);
BOOL mineXPCScalarType(NSString *type);
BOOL mineXPCObjectAllowed(id object,NSSet *classes,NSString *declaredType);
NSSet *mineXPCNaturalClasses(void);

@class NSBundle,NSTask;
NSBundle *mineXPCResolveService(NSString*,NSError**);
NSXPCListenerEndpoint *mineXPCFreshServiceEndpoint(void);
NSTask *mineXPCLaunchService(NSBundle*,NSXPCListenerEndpoint*,NSError**);
void mineXPCRetireService(NSTask*);

#import <mine/xpc_services.h>
extern NSString*const mineXPCDefaultSlot;
BOOL mineXPCSlotKnown(NSString*);
id mineXPCCreateSlot(NSString*,NSXPCConnection*,NSXPCInterface**);

BOOL mineXPCValidateServiceBundle(NSBundle*,NSError**);
