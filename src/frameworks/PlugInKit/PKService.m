/* SPDX-License-Identifier: MIT -- actual per-connection principal bootstrap and extension requests. */
#import "PKInternal.h"
#include <Block.h>
@interface PKConnectionBox:NSObject { @public NSXPCConnection *connection; }
@end
@implementation PKConnectionBox
- (void)dealloc{[connection release];[super dealloc];}
@end
@interface MinePKBrokerActor:NSObject<MinePKBroker> { @public __weak NSXPCConnection *connection; NSMutableDictionary *requests; }
@end
static void onMain(void(^work)(void)){if(NSThread.isMainThread)work();else[[NSRunLoop mainRunLoop]performBlock:work];}
@implementation MinePKBrokerActor
- (instancetype)init{if((self=[super init]))requests=[NSMutableDictionary new];return self;}
- (void)readyIdentifier:(NSString *)identifier protocol:(NSString *)protocol hostProtocol:(NSString *)hostProtocol reply:(void(^)(BOOL,NSError *))reply{[[PKService defaultService]minePrepareConnection:connection identifier:identifier protocol:protocol hostProtocol:hostProtocol reply:reply];}
- (void)beginRequest:(NSUUID *)identifier items:(NSArray *)items reply:(void(^)(NSArray *,NSError *))reply{NSXPCConnection*c=connection;onMain(^{@autoreleasepool{
 if(!c||!c.exportedObject){reply(nil,pkError(5,@"The plug-in principal is not active"));return;}
 if(![identifier isKindOfClass:NSUUID.class]||![items isKindOfClass:NSArray.class]){reply(nil,pkError(1,@"Invalid extension request identity or input items"));return;}
 NSString*key=identifier.UUIDString;BOOL duplicate;@synchronized(self){duplicate=requests[key]!=nil;}if(duplicate){reply(nil,pkError(1,@"An extension request identifier was reused"));return;}
 id principal=c.exportedObject;if(![principal respondsToSelector:@selector(beginRequestWithExtensionContext:)]){reply(nil,pkError(8,@"The actual plug-in principal does not handle extension contexts"));return;}
 id contextName=mineExtensionInfo(NSBundle.mainBundle,NULL)[@"NSExtension"][@"NSExtensionContextClass"];
 Class contextType=contextName && [contextName isKindOfClass:NSString.class]?NSClassFromString(contextName):NSExtensionContext.class;
 if(![contextType isSubclassOfClass:NSExtensionContext.class] || (contextName && ![contextName isKindOfClass:NSString.class])) {reply(nil,pkError(8,@"The declared extension context class is unavailable"));return;}
 __weak MinePKBrokerActor*weakSelf=self;NSExtensionContext*context=[[[contextType alloc]mineInitWithInputItems:items identifier:identifier completion:^(NSArray*results,NSError*error){MinePKBrokerActor*actor=weakSelf;if(actor){@synchronized(actor){[actor->requests removeObjectForKey:key];}}reply(results,error);}]autorelease];@synchronized(self){requests[key]=context;}
 @try{[NSXPCConnection minePerformWithCurrentConnection:c block:^{[(id<NSExtensionRequestHandling>)principal beginRequestWithExtensionContext:context];}];}@catch(NSException*exception){[context mineDisconnectWithError:pkError(8,exception.reason)];}
 }});}
- (void)cancelRequest:(NSUUID *)identifier reply:(void(^)(NSError *))reply{onMain(^{@autoreleasepool{NSExtensionContext*context=nil;@synchronized(self){context=[requests[identifier.UUIDString]retain];}if(!context){reply(pkError(9,@"No such active extension request exists"));return;}[context mineDisconnectWithError:pkError(10,@"The host cancelled the extension request")];[context release];reply(nil);}});}
- (void)dealloc{NSArray*pending=[requests.allValues copy];[requests removeAllObjects];for(NSExtensionContext*context in pending)[context mineDisconnectWithError:pkError(5,@"The plug-in connection ended")];[pending release];[requests release];connection=nil;[super dealloc];}
@end
@implementation PKService {id<PKServiceDelegate>_delegate;NSXPCListener*_listener;NSMutableArray*_connections;}
+ (void)load{[NSXPCConnection mineRegisterService:pkBrokerSlot interface:pkBrokerInterface() factory:^id(NSXPCConnection*c,NSXPCInterface**interface){MinePKBrokerActor*actor=[[[MinePKBrokerActor alloc]init]autorelease];actor->connection=c;*interface=pkBrokerInterface();return actor;}];}
+ (instancetype)defaultService{static PKService*service;@synchronized(self){if(!service)service=[self new];}return service;}
+ (void)main{[[self defaultService]runUsingServiceListener:YES];}
- (instancetype)init{if((self=[super init]))_connections=[NSMutableArray new];return self;}
- (id<PKServiceDelegate>)delegate{@synchronized(self){return[[_delegate retain]autorelease];}}
- (void)setDelegate:(id<PKServiceDelegate>)delegate{[delegate retain];@synchronized(self){id old=_delegate;_delegate=delegate;[old release];}}
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)connection{
 (void)listener;NSDictionary*metadata=pkPrincipalInfo(mineExtensionInfo(NSBundle.mainBundle,NULL));
 NSString*name=metadata[@"Protocol"];Protocol*protocol=[name isKindOfClass:NSString.class]?NSProtocolFromString(name):nil;
 if(!protocol)return NO;
 connection.exportedInterface=[NSXPCInterface interfaceWithProtocol:protocol];
 PKConnectionBox*box=[PKConnectionBox new];box->connection=[connection retain];
 @synchronized(self){[_connections addObject:box];}
 __weak PKService*weakService=self;__weak PKConnectionBox*weakBox=box;
 connection.invalidationHandler=^{PKService*service=weakService;PKConnectionBox*ended=weakBox;if(service&&ended)onMain(^{@synchronized(service){[service->_connections removeObject:ended];}});};
 [box release];[connection resume];return YES;
}
- (void)minePrepareConnection:(NSXPCConnection *)connection identifier:(NSString *)identifier protocol:(NSString *)protocolName hostProtocol:(NSString *)hostProtocolName reply:(void(^)(BOOL,NSError *))reply{onMain(^{@autoreleasepool{
 NSDictionary*metadata=pkPrincipalInfo(mineExtensionInfo(NSBundle.mainBundle,NULL));NSError*error=nil;Protocol*protocol=NSProtocolFromString(protocolName);Protocol*hostProtocol=hostProtocolName?NSProtocolFromString(hostProtocolName):nil;
 if(!connection||![identifier isEqual:NSBundle.mainBundle.bundleIdentifier]||![protocolName isEqual:metadata[@"Protocol"]]||!protocol||(hostProtocolName&&!hostProtocol))error=pkError(1,@"The principal handshake does not match the real service bundle or protocols");
 else if(connection.exportedObject)error=pkError(1,@"This connection already initialized its actual principal");
 else @try{if(hostProtocol)connection.remoteObjectInterface=[NSXPCInterface interfaceWithProtocol:hostProtocol];__block id principal=nil;[NSXPCConnection minePerformWithCurrentConnection:connection block:^{id<PKServiceDelegate>delegate=self.delegate;if(delegate)principal=[delegate rootObjectForPlugIn:identifier];else{NSString*name=metadata[@"PrincipalClass"];Class cls=[name isKindOfClass:NSString.class]?NSClassFromString(name):Nil;if(cls)principal=[[[cls alloc]init]autorelease];}}];if(!principal||![principal conformsToProtocol:protocol])error=pkError(4,@"The service did not construct an actual conforming principal");else connection.exportedObject=principal;}@catch(NSException*exception){error=pkError(4,exception.reason);}
 reply(error==nil,error);
 }});}
- (NSXPCConnection *)mineCurrentConnection:(NSString *)identifier{if(identifier&&![identifier isEqual:NSBundle.mainBundle.bundleIdentifier])return nil;NSXPCConnection*current=NSXPCConnection.currentConnection;if(current)return[[current retain]autorelease];NSXPCConnection*only=nil;@synchronized(self){for(PKConnectionBox*box in _connections){NSXPCConnection*c=box->connection;if(!c.exportedObject)continue;if(only)return nil;only=c;}[only retain];}return[only autorelease];}
- (id)hostPrincipalForPlugInNamed:(NSString *)identifier{NSXPCConnection*c=[self mineCurrentConnection:identifier];return c.remoteObjectInterface?[c remoteObjectProxy]:nil;}
- (id)plugInPrincipalForPlugInNamed:(NSString *)identifier{return[self mineCurrentConnection:identifier].exportedObject;}
- (void)run{[self runUsingServiceListener:YES];}
- (void)runUsingServiceListener:(BOOL)useServiceListener{if(!useServiceListener||!NSThread.isMainThread)@throw[NSException exceptionWithName:NSInternalInconsistencyException reason:@"This plug-in host requires its real bundled service listener on the main thread" userInfo:nil];NSDictionary*service=mineExtensionInfo(NSBundle.mainBundle,NULL)[@"XPCService"];if(![service[@"RunLoopType"]isEqual:@"NSRunLoop"])@throw[NSException exceptionWithName:NSInternalInconsistencyException reason:@"This plug-in host requires a supported main NSRunLoop" userInfo:nil];@synchronized(self){if(_listener)@throw[NSException exceptionWithName:NSInternalInconsistencyException reason:@"The plug-in service is already running" userInfo:nil];_listener=[NSXPCListener.serviceListener retain];if(!_listener)@throw[NSException exceptionWithName:NSInternalInconsistencyException reason:@"No actual bundled service activation endpoint exists" userInfo:nil];_listener.delegate=self;}[_listener resume];}
- (void)dealloc{[_listener invalidate];[_listener release];[_delegate release];[_connections release];[super dealloc];}
@end
