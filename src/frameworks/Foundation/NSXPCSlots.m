/* SPDX-License-Identifier: MIT -- independently authored named interface registry for internal Mine framework services. */
#import "NSXPCInternal.h"
#include <Block.h>
NSString*const mineXPCDefaultSlot=@"org.mine.NSXPC.default";
@interface MXSlotDefinition:NSObject{@public NSXPCInterface*interface;id(^factory)(NSXPCConnection*,NSXPCInterface**);}
@end
@implementation MXSlotDefinition
- (void)dealloc{[interface release];if(factory)Block_release(factory);[super dealloc];}
@end
static NSMutableDictionary*definitions;
BOOL mineXPCSlotKnown(NSString*name){if(![name isKindOfClass:NSString.class])return NO;if([name isEqual:mineXPCDefaultSlot])return YES;@synchronized(NSXPCConnection.class){return definitions[name]!=nil;}}
id mineXPCCreateSlot(NSString*name,NSXPCConnection*connection,NSXPCInterface**interface){
 MXSlotDefinition*definition=nil;@synchronized(NSXPCConnection.class){definition=[definitions[name]retain];}
 if(!definition)mineXPCRaise(@"The Mine XPC service slot is not registered");id object=nil;
 @try{object=definition->factory(connection,interface);if(!object||!interface||!(*interface)||![(*interface)isKindOfClass:NSXPCInterface.class]||(*interface).protocol!=definition->interface.protocol)mineXPCRaise(@"The Mine XPC slot factory did not supply its registered object/interface");}
 @finally{[definition release];}return object;
}
@implementation NSXPCConnection (MineServiceRegistration)
+ (void)mineRegisterService:(NSString*)name interface:(NSXPCInterface*)interface factory:(id(^)(NSXPCConnection*,NSXPCInterface**))factory{
 if(![name isKindOfClass:NSString.class]||!name.length||[name isEqual:mineXPCDefaultSlot]||![interface isKindOfClass:NSXPCInterface.class]||!interface.protocol||!factory)mineXPCRaise(@"A Mine XPC service requires a unique name, protocol interface and factory");
 MXSlotDefinition*definition=[[[MXSlotDefinition alloc]init]autorelease];definition->interface=[interface retain];definition->factory=Block_copy(factory);
 @synchronized(NSXPCConnection.class){if(!definitions)definitions=[NSMutableDictionary new];if(definitions[name])mineXPCRaise(@"The Mine XPC service slot is already registered");definitions[name]=definition;}
}
@end
