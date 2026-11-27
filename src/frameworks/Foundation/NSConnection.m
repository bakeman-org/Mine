/* SPDX-License-Identifier: MIT -- legacy distributed objects on Mine's actual
 * local XPC transport. This is Mine wire, not Apple's NSPortCoder wire. */
#import "FoundationPrivate.h"
#import "NSXPCInternal.h"
#import <objc/message.h>
#import <Foundation/NSConnection.h>
#import <Foundation/NSDistantObject.h>
#import <Foundation/NSLock.h>
#import <CommonCrypto/CommonDigest.h>
#include <float.h>
#include <stdio.h>
#include <math.h>
#include <unistd.h>
#include <string.h>
#include <stdlib.h>

NSNotificationName const NSConnectionDidInitializeNotification=@"NSConnectionDidInitializeNotification";
NSNotificationName const NSConnectionDidDieNotification=@"NSConnectionDidDieNotification";
NSString *const NSPortTimeoutException=@"NSPortTimeoutException";
NSString *const NSInvalidSendPortException=@"NSInvalidSendPortException";
NSString *const NSInvalidReceivePortException=@"NSInvalidReceivePortException";
@protocol MineDistributedObjectWire
- (void)request:(NSDictionary *)request reply:(void (^)(NSDictionary *))reply;
@end
@interface NSXPCConnection (MineDistributedObjectTransport)
- (instancetype)mineInitWithFD:(int)fd;
- (void)mineEnableReentrantDelivery;
- (id)mineSynchronousProxyWithSendTimeout:(double)sendTimeout replyTimeout:(double)replyTimeout errorHandler:(void(^)(NSError *))handler;
@end
@interface NSXPCListener (MineDistributedObjectTransport)
- (instancetype)mineInitAtAddress:(const struct mine_xpc_endpoint *)address;
@end
@interface MineDOReply : NSObject {
@public NSCondition *condition;NSDictionary *value;NSError *error;BOOL done;
}
@end
@implementation MineDOReply
- (instancetype)init {if((self=[super init]))condition=[NSCondition new];return self;}
- (void)dealloc {[condition release];[value release];[error release];[super dealloc];}
@end
@class MineDOChannel;
@interface NSConnection () <NSXPCListenerDelegate> {
@public
    NSXPCConnection *_wire;
    NSXPCListener *_listener;
    MineDOChannel *_channel;
    NSString *_registeredName;
    id _rootObject;
    __weak id _delegate;
    __weak NSConnection *_parent;
    NSMutableArray *_children;
    NSHashTable *_proxies;
    NSMapTable *_proxyCache;
    NSTimeInterval _requestTimeout,_replyTimeout;
    BOOL _valid;
    uint64_t _sent,_received;
}
- (void)mineInstallWire:(NSXPCConnection *)wire;
- (NSDictionary *)mineRequest:(NSDictionary *)request;
- (id)mineRoot;
- (void)minePeerEnded;
- (NSDistantObject *)mineProxy:(uint64_t)identifier;
- (void)mineReleaseRemote:(uint64_t)identifier leases:(uint64_t)leases proxy:(NSDistantObject *)proxy;
@end
@interface NSDistantObject () {
    NSConnection *_connection;
    uint64_t _identifier,_leases;
    Protocol *_protocol;
    NSMutableDictionary *_signatures;
}
- (instancetype)mineInit:(NSConnection *)connection identifier:(uint64_t)identifier;
- (uint64_t)mineIdentifier;
- (void)mineAcquireLease;
@end
@interface MineDOChannel : NSObject <MineDistributedObjectWire> {
@public __weak NSConnection *owner;NSMutableDictionary *objects,*objectIDs,*references;uint64_t next;
}
- (id)object:(uint64_t)identifier;
- (NSDictionary *)packObject:(id)object byCopy:(BOOL)copy byReference:(BOOL)reference;
- (id)unpackObject:(NSDictionary *)record;
@end
static NSHashTable *allConnections;
static NSMutableDictionary *registrations;
static __thread id currentConversation;
static void doRaise(NSString *name,NSString *reason) {
    [[NSException exceptionWithName:name reason:reason userInfo:nil] raise];
}
static const char *baseType(const char *type) {while(*type && strchr("rnNoORV",*type))++type;return type;}
static BOOL serviceAddress(NSString *name,struct mine_xpc_endpoint *endpoint) {
    if(![name isKindOfClass:NSString.class]||!name.length)return NO;
    NSData *data=[name dataUsingEncoding:NSUTF8StringEncoding];
    if(data.length>UINT32_MAX)return NO;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,digest);
    memset(endpoint,0,sizeof(*endpoint));
    int count=snprintf((char *)endpoint->address+1,sizeof(endpoint->address)-1,"mine-do-%u-",(unsigned)getuid());
    if(count<0 || (size_t)count+1+sizeof(digest)>sizeof(endpoint->address))return NO;
    memcpy(endpoint->address+1+count,digest,sizeof(digest));endpoint->length=1+count+sizeof(digest);return YES;
}
static BOOL localHost(NSString *host) {
    return !host.length||[host isEqual:@"localhost"]||[host isEqual:@"127.0.0.1"]||[host isEqual:@"::1"]||[host isEqual:NSProcessInfo.processInfo.hostName];
}
static NSString *signatureText(NSMethodSignature *signature) {
    NSMutableString *text=[NSMutableString stringWithUTF8String:signature.methodReturnType];
    for(NSUInteger i=0;i<signature.numberOfArguments;++i)[text appendString:[NSString stringWithUTF8String:[signature getArgumentTypeAtIndex:i]]];
    return text;
}
static BOOL copyClass(id value) {
    for(Class cls in @[NSString.class,NSNumber.class,NSData.class,NSArray.class,NSDictionary.class,NSSet.class,NSDate.class,NSURL.class,NSValue.class,NSNull.class,NSUUID.class,NSError.class])
        if([value isKindOfClass:cls])return YES;
    return NO;
}
@implementation MineDOChannel
- (instancetype)init {if((self=[super init])){objects=[NSMutableDictionary new];objectIDs=[NSMutableDictionary new];references=[NSMutableDictionary new];next=1;}return self;}
- (id)object:(uint64_t)identifier {
    NSConnection *connection=owner;
    if(!connection.isValid)doRaise(NSInvalidReceivePortException,@"The distributed-object connection is invalid");
    if(!identifier)return [connection mineRoot];
    @synchronized(self){id result=objects[@(identifier)];if(!result)doRaise(NSInvalidReceivePortException,@"The exported distributed object was released");return [[result retain]autorelease];}
}
- (NSDictionary *)packObject:(id)value byCopy:(BOOL)copy byReference:(BOOL)reference {
    if(!value)return @{@"kind":@"nil"};
    if(object_getClass(value)==NSDistantObject.class && [(NSDistantObject *)value connectionForProxy]==owner)
        return @{@"kind":@"backref",@"id":@([(NSDistantObject *)value mineIdentifier])};
    if(copy || (!reference&&copyClass(value))) {
        NSError *error=nil;NSData *archive=[NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:NO error:&error];
        if(!archive)doRaise(NSInvalidSendPortException,error.localizedDescription?:@"The by-copy object cannot be encoded");
        return @{@"kind":@"copy",@"archive":archive};
    }
    @synchronized(self){
        NSNumber *key=@((uintptr_t)value),*identifier=objectIDs[key];
        if(!identifier){identifier=@(next++);objectIDs[key]=identifier;objects[identifier]=value;}
        references[identifier]=@([references[identifier]unsignedLongLongValue]+1);
        return @{@"kind":@"reference",@"id":identifier};
    }
}
- (id)unpackObject:(NSDictionary *)record {
    NSString *kind=record[@"kind"];
    if([kind isEqual:@"nil"])return nil;
    if([kind isEqual:@"copy"]) {
        NSData *archive=record[@"archive"];
        if(![archive isKindOfClass:NSData.class])doRaise(NSInvalidReceivePortException,@"Missing distributed-object archive");
        return [NSKeyedUnarchiver unarchiveObjectWithData:archive];
    }
    NSNumber *identifier=record[@"id"];
    if(![identifier isKindOfClass:NSNumber.class])doRaise(NSInvalidReceivePortException,@"Missing distributed-object identifier");
    if([kind isEqual:@"backref"])return [self object:identifier.unsignedLongLongValue];
    if([kind isEqual:@"reference"])return [owner mineProxy:identifier.unsignedLongLongValue];
    doRaise(NSInvalidReceivePortException,@"Unknown distributed-object value");return nil;
}
- (void)request:(NSDictionary *)request reply:(void (^)(NSDictionary *))reply {
    NSConnection *connection=owner;id previous=currentConversation;currentConversation=connection;
    @try {
        if(!connection.isValid)doRaise(NSInvalidReceivePortException,@"The connection has ended");
        @synchronized(connection){connection->_received++;}
        NSString *kind=request[@"kind"];uint64_t identifier=[request[@"target"]unsignedLongLongValue];
        if([kind isEqual:@"release"]){
            if(identifier)@synchronized(self){
                NSNumber *key=@(identifier);uint64_t count=[request[@"leases"]unsignedLongLongValue],held=[references[key]unsignedLongLongValue];
                if(!count||count>held)doRaise(NSInvalidArgumentException,@"Invalid distributed-object reference release");
                if(count==held){id object=objects[key];[objectIDs removeObjectForKey:@((uintptr_t)object)];[references removeObjectForKey:key];[objects removeObjectForKey:key];}
                else references[key]=@(held-count);
            }
            reply(@{});return;
        }
        id target=[self object:identifier];
        if([kind isEqual:@"root"]){reply(@{@"root":[self packObject:target byCopy:NO byReference:YES]});return;}
        SEL selector=NSSelectorFromString(request[@"selector"]);
        NSMethodSignature *signature=[target methodSignatureForSelector:selector];
        if([kind isEqual:@"signature"]){reply(signature?@{@"signature":signatureText(signature)}:@{});return;}
        if(![kind isEqual:@"invoke"]||!signature)doRaise(NSInvalidArgumentException,@"The distributed object does not implement this selector");
        NSArray *arguments=request[@"arguments"];
        if(![arguments isKindOfClass:NSArray.class]||arguments.count+2!=signature.numberOfArguments)
            doRaise(NSInvalidArgumentException,@"Distributed-object argument count mismatch");
        NSInvocation *invocation=[NSInvocation invocationWithMethodSignature:signature];invocation.selector=selector;
        NSMutableArray *pins=[NSMutableArray array];
        for(NSUInteger i=0;i<arguments.count;++i) {
            const char *type=[signature getArgumentTypeAtIndex:i+2],*base=baseType(type);NSDictionary *record=arguments[i];
            NSUInteger size=0;NSGetSizeAndAlignment(base,&size,NULL);void *storage=calloc(size?:1,1);
            @try {
                if(*base=='@'&&base[1]!='?'){id value=[self unpackObject:record];if(value)[pins addObject:value];memcpy(storage,&value,sizeof(value));}
                else if(*base==':'){SEL value=NSSelectorFromString(record[@"selector"]);memcpy(storage,&value,sizeof(value));}
                else if(*base=='#'){Class value=NSClassFromString(record[@"class"]);memcpy(storage,&value,sizeof(value));}
                else if(*base=='*'){NSData *bytes=record[@"bytes"];const char *value=bytes?bytes.bytes:NULL;if(bytes)[pins addObject:bytes];memcpy(storage,&value,sizeof(value));}
                else {NSData *bytes=record[@"bytes"];if(![bytes isKindOfClass:NSData.class]||bytes.length!=size||*base=='^'||(*base=='@'&&base[1]=='?'))doRaise(NSInvalidArgumentException,@"Unsupported distributed-object argument type or size");memcpy(storage,bytes.bytes,size);}
                [invocation setArgument:storage atIndex:i+2];
            } @finally {free(storage);}
        }
        [invocation retainArguments];[invocation invokeWithTarget:target];
        const char *type=signature.methodReturnType,*base=baseType(type);NSUInteger size=signature.methodReturnLength;
        void *storage=calloc(size?:1,1);
        @try {
            [invocation getReturnValue:storage];NSDictionary *result=nil;
            if(*base=='v')result=@{@"kind":@"void"};
            else if(*base=='@'&&base[1]!='?')result=[self packObject:*(id *)storage byCopy:strchr(type,'O')!=NULL byReference:strchr(type,'R')!=NULL];
            else if(*base==':')result=@{@"selector":NSStringFromSelector(*(SEL *)storage)?:@""};
            else if(*base=='#')result=@{@"class":NSStringFromClass(*(Class *)storage)?:@""};
            else if(*base=='*'){const char *value=*(const char **)storage;result=value?@{@"bytes":[NSData dataWithBytes:value length:strlen(value)+1]}:@{};}
            else {if(*base=='^'||(*base=='@'&&base[1]=='?'))doRaise(NSInvalidArgumentException,@"Unsupported distributed-object return type");result=@{@"bytes":[NSData dataWithBytes:storage length:size]};}
            reply(@{@"result":result});
        } @finally {free(storage);}
    } @catch(NSException *exception) {
        reply(@{@"exception":exception.name?:NSGenericException,@"reason":exception.reason?:@"Remote distributed-object exception"});
    } @finally {currentConversation=previous;}
}
- (void)dealloc {[objects release];[objectIDs release];[references release];[super dealloc];}
@end
@implementation NSConnection
+ (instancetype)defaultConnection {
    NSMutableDictionary *dictionary=NSThread.currentThread.threadDictionary;
    NSConnection *connection=dictionary[@"MineDefaultNSConnection"];
    if(!connection||!connection.isValid){connection=[[[self alloc]init]autorelease];dictionary[@"MineDefaultNSConnection"]=connection;}
    return connection;
}
+ (NSArray *)allConnections {@synchronized(NSConnection.class){return [[allConnections.allObjects copy]autorelease]?:@[];}}
+ (id)currentConversation {return currentConversation;}
- (instancetype)init {
    if((self=[super init])) {
        _valid=YES;_requestTimeout=_replyTimeout=DBL_MAX;_children=[NSMutableArray new];_proxies=[[NSHashTable weakObjectsHashTable]retain];_proxyCache=[[NSMapTable strongToWeakObjectsMapTable]retain];
        @synchronized(NSConnection.class){if(!allConnections)allConnections=[[NSHashTable weakObjectsHashTable]retain];[allConnections addObject:self];}
        [NSNotificationCenter.defaultCenter postNotificationName:NSConnectionDidInitializeNotification object:self];
    }
    return self;
}
+ (instancetype)connectionWithRegisteredName:(NSString *)name host:(NSString *)host {
    if(!localHost(host))return nil;struct mine_xpc_endpoint address;if(!serviceAddress(name,&address))return nil;
    int fd=mine_xpc_connect(&address);if(fd<0)return nil;
    NSXPCConnection *wire=[[NSXPCConnection alloc]mineInitWithFD:fd];if(!wire)return nil;
    NSConnection *connection=[[[self alloc]init]autorelease];[connection mineInstallWire:wire];[wire release];return connection;
}
+ (NSDistantObject *)rootProxyForConnectionWithRegisteredName:(NSString *)name host:(NSString *)host {return [[self connectionWithRegisteredName:name host:host]rootProxy];}
+ (instancetype)serviceConnectionWithName:(NSString *)name rootObject:(id)object {
    NSConnection *connection=[[[self alloc]init]autorelease];connection.rootObject=object;return [connection registerName:name]?connection:nil;
}
- (void)mineInstallWire:(NSXPCConnection *)wire {
    _wire=[wire retain];[_wire mineEnableReentrantDelivery];_channel=[MineDOChannel new];_channel->owner=self;
    NSXPCInterface *interface=[NSXPCInterface interfaceWithProtocol:@protocol(MineDistributedObjectWire)];
    _wire.exportedObject=_channel;_wire.exportedInterface=interface;_wire.remoteObjectInterface=interface;
    __weak NSConnection *weakSelf=self;
    _wire.invalidationHandler=^{[weakSelf minePeerEnded];};_wire.interruptionHandler=^{[weakSelf minePeerEnded];};[_wire resume];
}
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)wire {
    NSConnection *child=[[[NSConnection alloc]init]autorelease];child->_parent=self;[child mineInstallWire:wire];
    id delegate=self.delegate;
    SEL accept=sel_registerName("connection:shouldMakeNewConnection:");
    if([delegate respondsToSelector:accept]&&!((BOOL(*)(id,SEL,id,id))objc_msgSend)(delegate,accept,self,child)){[child invalidate];return NO;}
    @synchronized(self){if(!_valid){[child invalidate];return NO;}[_children addObject:child];}return YES;
}
- (BOOL)registerName:(NSString *)name {
    if(!self.valid)return NO;
    if(name&&![name isKindOfClass:NSString.class])doRaise(NSInvalidArgumentException,@"A service name must be a string");
    NSXPCListener *listener=nil;
    if(name) {
        @synchronized(self){if([_registeredName isEqual:name])return YES;}
        struct mine_xpc_endpoint address;if(!serviceAddress(name,&address))return NO;
        listener=[[NSXPCListener alloc]mineInitAtAddress:&address];if(!listener)return NO;listener.delegate=self;[listener resume];
    }
    NSString *oldName=nil;NSXPCListener *old=nil;
    @synchronized(NSConnection.class) {
        @synchronized(self){oldName=_registeredName;old=_listener;_registeredName=[name copy];_listener=listener;}
        if(oldName&&registrations[oldName]==self)[registrations removeObjectForKey:oldName];
        if(name){if(!registrations)registrations=[NSMutableDictionary new];registrations[name]=self;}
    }
    [old invalidate];[old release];[oldName release];return YES;
}
- (id)mineRoot {NSConnection *parent=_parent;return parent?[parent mineRoot]:self.rootObject;}
- (id)rootObject {@synchronized(self){return [[_rootObject retain]autorelease];}}
- (void)setRootObject:(id)value {@synchronized(self){[value retain];[_rootObject release];_rootObject=value;}}
- (id)delegate {return _delegate;}
- (void)setDelegate:(id)value {_delegate=value;}
- (BOOL)isValid {@synchronized(self){return _valid;}}
- (NSTimeInterval)requestTimeout {@synchronized(self){return _requestTimeout;}}
- (void)setRequestTimeout:(NSTimeInterval)value {if(isnan(value)||value<0)doRaise(NSInvalidArgumentException,@"Invalid send timeout");@synchronized(self){_requestTimeout=value;}}
- (NSTimeInterval)replyTimeout {@synchronized(self){return _replyTimeout;}}
- (void)setReplyTimeout:(NSTimeInterval)value {if(isnan(value)||value<0)doRaise(NSInvalidArgumentException,@"Invalid reply timeout");@synchronized(self){_replyTimeout=value;}}
- (NSDistantObject *)mineProxy:(uint64_t)identifier {
    @synchronized(self){
        NSDistantObject *proxy=[_proxyCache objectForKey:@(identifier)];
        if(proxy){[proxy mineAcquireLease];return [[proxy retain]autorelease];}
        proxy=[[[NSDistantObject alloc]mineInit:self identifier:identifier]autorelease];[_proxies addObject:proxy];[_proxyCache setObject:proxy forKey:@(identifier)];return proxy;
    }
}
- (NSDistantObject *)rootProxy {
    if(!_wire)return nil;
    NSDictionary *result=[self mineRequest:@{@"kind":@"root",@"target":@0}];return [_channel unpackObject:result[@"root"]];
}
- (NSDictionary *)mineRequest:(NSDictionary *)request {
    if(!self.isValid||!_wire)doRaise(NSInvalidSendPortException,@"The distributed-object connection has ended");
    MineDOReply *pending=[[MineDOReply new]autorelease];
    id<MineDistributedObjectWire> proxy=[_wire mineSynchronousProxyWithSendTimeout:self.requestTimeout replyTimeout:self.replyTimeout errorHandler:^(NSError *error){
        [pending->condition lock];if(!pending->done){pending->error=[error retain];pending->done=YES;[pending->condition broadcast];}[pending->condition unlock];
    }];
    @synchronized(self){_sent++;}
    [proxy request:request reply:^(NSDictionary *value){[pending->condition lock];if(!pending->done){pending->value=[value copy];pending->done=YES;[pending->condition broadcast];}[pending->condition unlock];}];
    NSTimeInterval timeout=self.replyTimeout;NSDate *deadline=timeout>=DBL_MAX?NSDate.distantFuture:[NSDate dateWithTimeIntervalSinceNow:timeout];
    [pending->condition lock];
    while(!pending->done)if(![pending->condition waitUntilDate:deadline])break;
    BOOL done=pending->done;NSError *error=[[pending->error retain]autorelease];NSDictionary *result=[[pending->value retain]autorelease];
    [pending->condition unlock];
    if(!done)doRaise(NSPortTimeoutException,@"The distributed-object reply timed out");
    if(error)doRaise(error.code==4110?NSPortTimeoutException:NSInvalidReceivePortException,error.localizedDescription);
    if(result[@"exception"])doRaise(result[@"exception"],result[@"reason"]);
    return result;
}
- (void)mineReleaseRemote:(uint64_t)identifier leases:(uint64_t)leases proxy:(NSDistantObject *)distantObject {
    @synchronized(self){id current=[_proxyCache objectForKey:@(identifier)];if(!current||current==distantObject)[_proxyCache removeObjectForKey:@(identifier)];}
    if(!identifier||!self.valid)return;
    id<MineDistributedObjectWire> proxy=[_wire remoteObjectProxyWithErrorHandler:^(NSError *error){(void)error;}];
    [proxy request:@{@"kind":@"release",@"target":@(identifier),@"leases":@(leases)} reply:^(NSDictionary *value){(void)value;}];
}
- (void)minePeerEnded {[self invalidate];}
- (void)invalidate {
    [self retain];
    @synchronized(self){if(!_valid){[self release];return;}_valid=NO;}
    NSString *name=nil;NSArray *children=nil;
    @synchronized(NSConnection.class){@synchronized(self){name=[_registeredName retain];children=[_children copy];[_children removeAllObjects];}if(name&&registrations[name]==self)[registrations removeObjectForKey:name];}
    [_listener invalidate];[_wire invalidate];if(_channel)@synchronized(_channel){[_channel->objectIDs removeAllObjects];[_channel->references removeAllObjects];[_channel->objects removeAllObjects];}for(NSConnection *child in children)[child invalidate];
    NSConnection *parent=_parent;if(parent)@synchronized(parent){[parent->_children removeObjectIdenticalTo:self];}
    [NSNotificationCenter.defaultCenter postNotificationName:NSConnectionDidDieNotification object:self];
    [name release];[children release];[self release];
}
- (NSArray *)localObjects {
    @synchronized(_channel){NSHashTable *set=[NSHashTable hashTableWithOptions:NSHashTableObjectPointerPersonality];for(id object in _channel?[_channel->objects allValues]:@[])[set addObject:object];id root=[self mineRoot];if(root)[set addObject:root];return [[set.allObjects copy]autorelease];}
}
- (NSArray *)remoteObjects {@synchronized(self){return [[_proxies.allObjects copy]autorelease];}}
- (NSDictionary *)statistics {@synchronized(self){return @{@"messagesSent":@(_sent),@"messagesReceived":@(_received)};}}
- (void)dealloc {
    [_listener invalidate];[_wire invalidate];[_wire release];[_listener release];[_channel release];[_registeredName release];[_rootObject release];[_children release];[_proxies release];[_proxyCache release];[super dealloc];
}
@end
static const char *protocolType(Protocol *protocol,SEL selector) {
    if(!protocol)return NULL;
    for(int required=1;required>=0;--required){struct objc_method_description d=protocol_getMethodDescription(protocol,selector,required,YES);if(d.types)return d.types;}
    unsigned count=0;Protocol *__unsafe_unretained *parents=protocol_copyProtocolList(protocol,&count);const char *result=NULL;
    for(unsigned i=0;i<count&&!result;++i)result=protocolType(parents[i],selector);free(parents);return result;
}
@implementation NSDistantObject
- (instancetype)mineInit:(NSConnection *)connection identifier:(uint64_t)identifier {_connection=[connection retain];_identifier=identifier;_leases=1;_signatures=[NSMutableDictionary new];return self;}
- (NSConnection *)connectionForProxy {return _connection;}
- (uint64_t)mineIdentifier {return _identifier;}
- (void)mineAcquireLease {@synchronized(self){++_leases;}}
- (void)setProtocolForProxy:(Protocol *)protocol {@synchronized(self){_protocol=protocol;[_signatures removeAllObjects];}}
- (BOOL)respondsToSelector:(SEL)selector {return [super respondsToSelector:selector]||[self methodSignatureForSelector:selector]!=nil;}
- (BOOL)conformsToProtocol:(Protocol *)protocol {return (_protocol&&(_protocol==protocol||protocol_conformsToProtocol(_protocol,protocol)))||[super conformsToProtocol:protocol];}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    NSMethodSignature *local=[super methodSignatureForSelector:selector];if(local)return local;
    NSString *key=NSStringFromSelector(selector);@synchronized(self){NSMethodSignature *cached=_signatures[key];if(cached)return cached;}
    const char *type=protocolType(_protocol,selector);NSString *encoding=type?[NSString stringWithUTF8String:type]:nil;
    if(!encoding)encoding=[_connection mineRequest:@{@"kind":@"signature",@"target":@(_identifier),@"selector":key}][@"signature"];
    NSMethodSignature *signature=encoding?[NSMethodSignature signatureWithObjCTypes:encoding.UTF8String]:nil;
    if(signature)@synchronized(self){_signatures[key]=signature;}return signature;
}
- (void)forwardInvocation:(NSInvocation *)invocation {
    NSMethodSignature *signature=invocation.methodSignature;NSMutableArray *arguments=[NSMutableArray array];
    for(NSUInteger i=2;i<signature.numberOfArguments;++i) {
        const char *type=[signature getArgumentTypeAtIndex:i],*base=baseType(type);NSUInteger size=0;NSGetSizeAndAlignment(base,&size,NULL);void *storage=calloc(size?:1,1);
        @try {
            [invocation getArgument:storage atIndex:i];NSDictionary *record=nil;
            if(*base=='@'&&base[1]!='?')record=[_connection->_channel packObject:*(id *)storage byCopy:strchr(type,'O')!=NULL byReference:strchr(type,'R')!=NULL];
            else if(*base==':')record=@{@"selector":NSStringFromSelector(*(SEL *)storage)?:@""};
            else if(*base=='#')record=@{@"class":NSStringFromClass(*(Class *)storage)?:@""};
            else if(*base=='*'){const char *value=*(const char **)storage;record=value?@{@"bytes":[NSData dataWithBytes:value length:strlen(value)+1]}:@{};}
            else {if(*base=='^'||(*base=='@'&&base[1]=='?'))doRaise(NSInvalidArgumentException,@"Unsupported distributed-object argument");record=@{@"bytes":[NSData dataWithBytes:storage length:size]};}
            [arguments addObject:record];
        } @finally {free(storage);}
    }
    NSDictionary *result=[_connection mineRequest:@{@"kind":@"invoke",@"target":@(_identifier),@"selector":NSStringFromSelector(invocation.selector),@"arguments":arguments}][@"result"];
    const char *base=baseType(signature.methodReturnType);NSUInteger size=signature.methodReturnLength;void *storage=calloc(size?:1,1);
    @try {
        if(*base=='@'&&base[1]!='?'){id value=[_connection->_channel unpackObject:result];memcpy(storage,&value,sizeof(value));}
        else if(*base==':'){SEL value=NSSelectorFromString(result[@"selector"]);memcpy(storage,&value,sizeof(value));}
        else if(*base=='#'){Class value=NSClassFromString(result[@"class"]);memcpy(storage,&value,sizeof(value));}
        else if(*base=='*'){NSData *bytes=result[@"bytes"];const char *value=bytes?bytes.bytes:NULL;memcpy(storage,&value,sizeof(value));}
        else if(*base!='v'){NSData *bytes=result[@"bytes"];if(![bytes isKindOfClass:NSData.class]||bytes.length!=size)doRaise(NSInvalidReceivePortException,@"Distributed-object return size mismatch");memcpy(storage,bytes.bytes,size);}
        [invocation setReturnValue:storage];
    } @finally {free(storage);}
}
- (void)encodeWithCoder:(NSCoder *)coder {(void)coder;doRaise(NSInvalidArgumentException,@"NSDistantObject requires a distributed-object coder, not an archive");}
- (instancetype)initWithCoder:(NSCoder *)coder {(void)coder;[self release];doRaise(NSInvalidArgumentException,@"NSDistantObject cannot be decoded from an archive");return nil;}
- (void)dealloc {[_connection mineReleaseRemote:_identifier leases:_leases proxy:self];[_connection release];[_signatures release];[super dealloc];}
@end
