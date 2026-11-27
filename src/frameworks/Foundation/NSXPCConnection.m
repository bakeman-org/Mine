/* SPDX-License-Identifier: MIT -- real Mine-to-Mine NSXPC RPC; own wire, kernel peers, existing Cocoa invocation/coding. */
#import "NSXPCInternal.h"
#import <mine/extension_metadata.h>
#import <mine/launch_jobs.h>
#import <objc/message.h>
#import <Foundation/NSTask.h>
#import <Foundation/NSBundle.h>
#import <Foundation/NSRunLoop.h>
#include "XPCDispatch.h"
#include <Block.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <stdlib.h>
#include <time.h>
#include <float.h>
#include <math.h>
#include <sys/socket.h>
static __thread NSXPCConnection *currentConnection;
static NSString*referenceKey(uint64_t,NSString*,uint64_t);
enum {MXInterrupted=4097,MXInvalid=4099,MXReplyInvalid=4101};

static const char *machServiceName(NSString *name) {
    if (![name isKindOfClass:NSString.class]) return NULL;
    const char *bytes = name.UTF8String;
    return bytes && bytes[0] && strlen(bytes) == [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding]
        ? bytes : NULL;
}
@interface MXPending:NSObject{
@public uint64_t identifier,generation;NSString*slot;BOOL synchronous,done,expectsReply,sent,trackSending;uint64_t sentAt;pthread_cond_t changed;
 id replyBlock;NSMethodSignature *replySignature;NSArray *replyTypes,*values,*replyPins;NSError *error;NSXPCInterface *interface;SEL selector;void(^errorHandler)(NSError*);
}
@end
@implementation MXPending
- (instancetype)init{if((self=[super init]))pthread_cond_init(&changed,NULL);return self;}
- (void)dealloc{if(replyBlock)Block_release(replyBlock);if(errorHandler)Block_release(errorHandler);[replySignature release];[replyTypes release];[values release];[replyPins release];[error release];[interface release];[slot release];pthread_cond_destroy(&changed);[super dealloc];}
@end
@interface NSXPCConnection (MineTransport)
- (instancetype)mineInitWithFD:(int)fd;
- (BOOL)mineConsumeData:(NSData*)data error:(NSError**)error;
- (void)mineReaderEndedFD:(int)fd generation:(uint64_t)generation failure:(NSError*)failure;
- (void)mineForward:(NSInvocation*)invocation interface:(NSXPCInterface*)interface target:(uint64_t)target generation:(uint64_t)generation slot:(NSString*)slot ownerEpoch:(uint64_t)ownerEpoch synchronous:(BOOL)synchronous sendTimeout:(double)sendTimeout replyTimeout:(double)replyTimeout errorHandler:(void(^)(NSError*))handler;
- (NSDictionary*)mineEncodeReference:(id)value interface:(NSXPCInterface*)interface slot:(NSString*)slot leases:(NSMutableArray*)leases;
- (id)mineDecodeReference:(NSDictionary*)record interface:(NSXPCInterface*)interface generation:(uint64_t)generation slot:(NSString*)slot;
- (id)mineSlotRoot:(NSString*)slot generation:(uint64_t)generation interface:(NSXPCInterface**)interface;
- (uint64_t)mineCurrentGeneration;
- (void)mineRollbackLeases:(NSArray*)leases;
- (void)mineReleaseReference:(uint64_t)identifier generation:(uint64_t)generation slot:(NSString*)slot ownerEpoch:(uint64_t)ownerEpoch;
- (void)mineWriteFailedFD:(int)fd generation:(uint64_t)generation;
- (void)mineSendReply:(uint64_t)identifier types:(NSArray*)types values:(NSArray*)values generation:(uint64_t)generation slot:(NSString*)slot;
- (void)mineReplyFailure:(uint64_t)identifier error:(NSError*)error generation:(uint64_t)generation slot:(NSString*)slot;
- (void)mineHandleFrame:(NSDictionary*)frame generation:(uint64_t)generation;
@end
@interface MXProxy:NSProxy{
 NSXPCConnection *_connection;NSXPCInterface *_interface;uint64_t _target,_generation,_ownerEpoch;NSString*_slot;BOOL _synchronous;double _sendTimeout,_replyTimeout;void(^_errorHandler)(NSError*);
}
- (instancetype)mineInit:(NSXPCConnection*)connection interface:(NSXPCInterface*)interface target:(uint64_t)target generation:(uint64_t)generation slot:(NSString*)slot ownerEpoch:(uint64_t)ownerEpoch synchronous:(BOOL)sync errorHandler:(void(^)(NSError*))handler;
- (void)mineSetSendTimeout:(double)sendTimeout replyTimeout:(double)replyTimeout;
- (BOOL)mineBelongsTo:(NSXPCConnection*)connection;
- (uint64_t)mineTarget;
- (uint64_t)mineGeneration;
- (NSXPCInterface*)mineInterface;
- (NSString*)mineSlot;
- (uint64_t)mineOwnerEpoch;
@end
@implementation MXProxy
- (instancetype)mineInit:(NSXPCConnection*)c interface:(NSXPCInterface*)i target:(uint64_t)target generation:(uint64_t)generation slot:(NSString*)slot ownerEpoch:(uint64_t)ownerEpoch synchronous:(BOOL)sync errorHandler:(void(^)(NSError*))handler{_connection=[c retain];_interface=[i retain];_target=target;_generation=generation;_slot=[slot copy];_ownerEpoch=ownerEpoch;_synchronous=sync;_sendTimeout=_replyTimeout=DBL_MAX;if(handler)_errorHandler=Block_copy(handler);return self;}
- (void)mineSetSendTimeout:(double)sendTimeout replyTimeout:(double)replyTimeout{_sendTimeout=sendTimeout;_replyTimeout=replyTimeout;}
- (NSMethodSignature*)methodSignatureForSelector:(SEL)s{MXMethod*m=[_interface mineMethod:s];return m?m->signature:[super methodSignatureForSelector:s];}
- (BOOL)respondsToSelector:(SEL)s{return[_interface mineMethod:s]!=nil||[super respondsToSelector:s];}
- (BOOL)conformsToProtocol:(Protocol*)p{return p&&(_interface.protocol==p||protocol_conformsToProtocol(_interface.protocol,p)||[super conformsToProtocol:p]);}
- (BOOL)mineBelongsTo:(NSXPCConnection*)connection{return connection==_connection;}
- (uint64_t)mineTarget{return _target;}
- (uint64_t)mineGeneration{return _generation;}
- (NSXPCInterface*)mineInterface{return _interface;}
- (NSString*)mineSlot{return _slot;}
- (uint64_t)mineOwnerEpoch{return _ownerEpoch;}
- (void)forwardInvocation:(NSInvocation*)i{[_connection mineForward:i interface:_interface target:_target generation:_generation slot:_slot ownerEpoch:_ownerEpoch synchronous:_synchronous sendTimeout:_sendTimeout replyTimeout:_replyTimeout errorHandler:_errorHandler];}
- (void)dealloc{if(_target>1)[_connection mineReleaseReference:_target generation:_generation slot:_slot ownerEpoch:_ownerEpoch];[_connection release];[_interface release];[_slot release];if(_errorHandler)Block_release(_errorHandler);[super dealloc];}
@end
struct MXBlockDescriptor {unsigned long reserved,size;void(*copy)(void*,const void*);void(*dispose)(const void*);const char*signature;};
@interface MXForeignBlock:NSObject{
@public NSXPCConnection *connection;NSXPCInterface *interface;NSString *signatureString;NSMethodSignature *signature;NSArray *types;SEL selector;uint64_t identifier,generation;NSString*slot;BOOL used;struct MXBlockDescriptor descriptor;
}
@end
@implementation MXForeignBlock
- (void)dealloc{[connection release];[interface release];[signatureString release];[signature release];[types release];[slot release];[super dealloc];}
@end
struct MXLiteral {void*isa;int flags,reserved;void*invoke;struct MXBlockDescriptor*descriptor;MXForeignBlock*context;};
extern void *_NSConcreteStackBlock[32];extern void mineXPCBlockCapture(void);
static void copyForeign(void*dst,const void*src){((struct MXLiteral*)dst)->context=[((const struct MXLiteral*)src)->context retain];}
static void disposeForeign(const void*src){[((const struct MXLiteral*)src)->context release];}
static const char *blockEncoding(const void*value){if(!value)return NULL;const struct MXLiteral*b=value;if(!(b->flags&(1u<<30)))return NULL;const unsigned char*d=(const unsigned char*)b->descriptor+2*sizeof(unsigned long);if(b->flags&(1u<<25))d+=2*sizeof(void*);return*(const char*const*)d;}
static BOOL voidResult(NSMethodSignature*s){const char*t=s.methodReturnType;while(*t&&strchr("rnNoORV",*t))t++;return t[0]=='v'&&!t[1];}
static BOOL compatible(NSString*a,NSString*b){a=mineXPCBaseType(a);b=mineXPCBaseType(b);if([a hasPrefix:@"@"]&&[b hasPrefix:@"@"])return[a isEqual:@"@?"]==[b isEqual:@"@?"];return[a isEqual:b];}
static NSSet*argumentClasses(NSXPCInterface*policy,SEL selector,NSUInteger index,BOOL reply,NSString*type){
 NSMutableSet*classes=[NSMutableSet setWithSet:mineXPCNaturalClasses()];NSSet*specified=[policy classesForSelector:selector argumentIndex:index ofReply:reply];if(specified)[classes unionSet:specified];const char*p=mineXPCBaseType(type).UTF8String;if(p[0]=='@'&&p[1]=='"'){const char*end=strchr(p+2,'"');if(end){NSString*name=[[[NSString alloc]initWithBytes:p+2 length:end-p-2 encoding:NSUTF8StringEncoding]autorelease];Class cls=NSClassFromString(name);if(cls)[classes addObject:cls];}}return[[classes copy]autorelease];
}
static NSDictionary *encodeValue(NSXPCConnection*connection,NSString*type,const void*bytes,NSXPCInterface*policy,SEL selector,NSUInteger index,BOOL reply,NSMutableArray*leases,NSString*slot){
 NSString*t=mineXPCBaseType(type);const char*c=t.UTF8String;
 if(*c=='@'&&c[1]!='?'){id value=*(id const*)bytes;NSXPCInterface*sub=[policy interfaceForSelector:selector argumentIndex:index ofReply:reply];if(sub)return[connection mineEncodeReference:value interface:sub slot:slot leases:leases];if(!mineXPCObjectAllowed(value,[policy classesForSelector:selector argumentIndex:index ofReply:reply],type))mineXPCRaise(@"XPC object class is not allowed for this argument");if(!value)return@{@"kind":@"nil"};NSError*error=nil;NSData*archive=[NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:YES error:&error];if(!archive)mineXPCRaise(error.localizedDescription?:@"The XPC argument cannot be securely encoded");return@{@"kind":@"object",@"archive":archive};}
 if(mineXPCScalarType(t)){NSUInteger size;NSGetSizeAndAlignment(c,&size,NULL);return@{@"kind":@"scalar",@"type":t,@"bytes":[NSData dataWithBytes:bytes length:size]};}
 if([t isEqual:@"*"]){const char*value=*(const char*const*)bytes;return value?@{@"kind":@"cstring",@"bytes":[NSData dataWithBytes:value length:strlen(value)+1]}:@{@"kind":@"nil"};}
 mineXPCRaise(@"XPC argument type is not implemented");return nil;
}
static NSData *decodeValue(NSXPCConnection*connection,NSDictionary*record,NSString*type,NSXPCInterface*policy,SEL selector,NSUInteger index,BOOL reply,NSMutableArray*keepers,uint64_t generation,NSString*slot){
 if(![record isKindOfClass:NSDictionary.class])mineXPCRaise(@"Invalid XPC typed argument");NSString*t=mineXPCBaseType(type),*kind=record[@"kind"];const char*c=t.UTF8String;
 if(*c=='@'&&c[1]!='?'){id value=nil;NSXPCInterface*sub=[policy interfaceForSelector:selector argumentIndex:index ofReply:reply];if(sub){value=[connection mineDecodeReference:record interface:sub generation:generation slot:slot];if(value)[keepers addObject:value];return[NSData dataWithBytes:&value length:sizeof(value)];}if([kind isEqual:@"object"]){NSData*archive=record[@"archive"];if(![archive isKindOfClass:NSData.class])mineXPCRaise(@"The XPC argument is missing its secure archive");NSError*error=nil;value=[NSKeyedUnarchiver unarchivedObjectOfClasses:argumentClasses(policy,selector,index,reply,type) fromData:archive error:&error];if(!value)mineXPCRaise(error.localizedDescription?:@"The XPC argument class is not allowed for this slot/method");}else if(![kind isEqual:@"nil"])mineXPCRaise(@"XPC object kind mismatch");if(!mineXPCObjectAllowed(value,[policy classesForSelector:selector argumentIndex:index ofReply:reply],type))mineXPCRaise(@"Received XPC object class is not allowed");if(value)[keepers addObject:value];return[NSData dataWithBytes:&value length:sizeof(value)];}
 if(mineXPCScalarType(t)){NSData*d=record[@"bytes"];NSUInteger size;NSGetSizeAndAlignment(c,&size,NULL);if(![kind isEqual:@"scalar"]||![record[@"type"]isEqual:t]||![d isKindOfClass:NSData.class]||d.length!=size)mineXPCRaise(@"XPC scalar type/size mismatch");return d;}
 if([t isEqual:@"*"]){const char*value=NULL;if([kind isEqual:@"cstring"]){NSData*d=record[@"bytes"];if(![d isKindOfClass:NSData.class]||!d.length||((const char*)d.bytes)[d.length-1])mineXPCRaise(@"Invalid XPC C string");[keepers addObject:d];value=d.bytes;}else if(![kind isEqual:@"nil"])mineXPCRaise(@"XPC C string kind mismatch");return[NSData dataWithBytes:&value length:sizeof(value)];}
 mineXPCRaise(@"Received XPC type is not implemented");return nil;
}
#import "MineInvocationABI.h"
#if defined(__arm64__)
typedef struct MineInvocationFrame MXCapture;
#else
typedef struct {uint64_t integers[6];unsigned char vectors[8][16];const void *stack;} MXCapture;
#endif
static void invokeReply(NSXPCConnection*connection,MXPending*p,NSArray*values){
    if (!p->replyBlock) return;
    if (values.count != p->replyTypes.count) mineXPCRaise(@"XPC reply argument count mismatch");
    struct MineInvocationFrame frame = {0};
    frame.integers[0] = (uintptr_t)p->replyBlock;
    MineABICursor cursor = {.integers = 1};
    NSMutableData *stack = nil;
    NSMutableArray *keepers = [NSMutableArray array];
    for (NSUInteger i = 0; i < values.count; ++i) {
        const char *type = [mineXPCBaseType(p->replyTypes[i]) UTF8String];
        NSData *data = decodeValue(connection, values[i], p->replyTypes[i], p->interface,
                                   p->selector, i, YES, keepers, p->generation, p->slot);
        if (data.length > 8) mineXPCRaise(@"Aggregate XPC reply is not implemented");
        MineABIShape shape = mineABIClassify(type);
        if (mineABIInRegisters(shape, &cursor)) {
            if (mineABIIntegerScalar(*type))
                frame.integers[cursor.integers++] = mineABIExtendInteger(*type, data.bytes, shape.size);
            else
                mineABIPackWords(shape, data.bytes, frame.integers, frame.vectors, &cursor);
        } else {
            NSUInteger offset = mineABIStackOffset(shape, &cursor);
            if (!stack) stack = [NSMutableData data];
            [stack setLength:cursor.stackBytes];
            memcpy((char *)stack.mutableBytes + offset, data.bytes, shape.size);
        }
    }
    frame.stack = stack.bytes;
    frame.stackBytes = cursor.stackBytes;
    mineInvocationCall(((struct MXLiteral *)p->replyBlock)->invoke, &frame);
}
void mineXPCHandleBlockFrame(void*literal,MXCapture*frame){@autoreleasepool{
 MXForeignBlock*c=((struct MXLiteral*)literal)->context;NSMutableArray*leases=[NSMutableArray array];@synchronized(c){if(c->used){mineXPCRaise(@"XPC reply block has already been used");return;}c->used=YES;}
 @try {
    if ([c->connection mineCurrentGeneration] != c->generation) return;
    MineABICursor cursor = {.integers = 1};
    NSMutableArray *values = [NSMutableArray array];
    for (NSUInteger i = 0; i < c->types.count; ++i) {
        MineABIShape shape = mineABIClassify([mineXPCBaseType(c->types[i]) UTF8String]);
        uint64_t argument = 0;
        const void *bytes = &argument;
        if (mineABIInRegisters(shape, &cursor))
            mineABIUnpackWords(shape, &argument, frame->integers, frame->vectors, &cursor);
        else
            bytes = (const char *)frame->stack + mineABIStackOffset(shape, &cursor);
        [values addObject:encodeValue(c->connection, c->types[i], bytes, c->interface,
                                      c->selector, i, YES, leases, c->slot)];
    }
    [c->connection mineSendReply:c->identifier types:c->types values:values generation:c->generation slot:c->slot];
 }
 @catch(NSException*e){[c->connection mineRollbackLeases:leases];[c->connection mineReplyFailure:c->identifier error:mineXPCError(MXReplyInvalid,e.reason) generation:c->generation slot:c->slot];}
}}
static id foreignReply(NSXPCConnection*connection,NSXPCInterface*policy,SEL selector,uint64_t identifier,NSString*encoding,NSArray*expectedTypes,uint64_t generation,NSString*slot){
 NSArray*t=mineXPCTypes(encoding,nil);if(t.count<2||![mineXPCBaseType(t[0])isEqual:@"v"]||![mineXPCBaseType(t[1])isEqual:@"@?"])mineXPCRaise(@"Invalid XPC reply block signature");NSArray*args=[t subarrayWithRange:NSMakeRange(2,t.count-2)];if(expectedTypes){if(args.count!=expectedTypes.count)mineXPCRaise(@"XPC reply signature argument count mismatch");for(NSUInteger i=0;i<args.count;i++)if(!compatible(args[i],expectedTypes[i]))mineXPCRaise(@"XPC reply signature type mismatch");}
 for(NSString*a in args){NSString*base=mineXPCBaseType(a);if(!mineXPCScalarType(base)&&![base isEqual:@"*"]&&(![base hasPrefix:@"@"]||[base isEqual:@"@?"]))mineXPCRaise(@"XPC reply signature type is not implemented");}
 MXForeignBlock*c=[[MXForeignBlock alloc]init];c->connection=[connection retain];c->interface=[policy retain];c->selector=selector;c->identifier=identifier;c->generation=generation;c->slot=[slot copy];c->signatureString=[encoding copy];c->types=[(expectedTypes?:args)copy];c->descriptor=(struct MXBlockDescriptor){0,sizeof(struct MXLiteral),copyForeign,disposeForeign,c->signatureString.UTF8String};struct MXLiteral literal={_NSConcreteStackBlock,(1u<<25)|(1u<<30),0,(void*)mineXPCBlockCapture,&c->descriptor,c};id block=(id)Block_copy(&literal);[c release];return[block autorelease];
}
struct MXReaderStart {id connection;int fd;uint64_t generation;};
static void*readerStart(void*argument){
 struct MXReaderStart*s=argument;NSError*failure=nil;
 for(;;){void*bytes=NULL;uint32_t size=0;int result=mine_xpc_receive(s->fd,&bytes,&size);if(result<=0){@autoreleasepool{failure=[mineXPCError(result?MXReplyInvalid:MXInterrupted,result?@"The XPC message stream was truncated":@"The XPC peer disconnected")retain];}break;}
  BOOL keep=YES;@autoreleasepool{NSXPCConnection*c=objc_loadWeak(&s->connection);if(!c){free(bytes);keep=NO;}else{NSData*data=[[NSData alloc]initWithBytesNoCopy:bytes length:size freeWhenDone:YES];NSError*error=nil;keep=[c mineConsumeData:data error:&error];if(error)failure=[error retain];[data release];}}if(!keep)break;
 }
 @autoreleasepool{NSXPCConnection*c=objc_loadWeak(&s->connection);if(c)[c mineReaderEndedFD:s->fd generation:s->generation failure:failure];else close(s->fd);[failure release];}objc_storeWeak(&s->connection,nil);free(s);return NULL;
}
@interface MXExport:NSObject{@public id object;NSXPCInterface*interface;uint64_t references,pins,identifier,epoch;NSString*key,*slot;}
@end
@implementation MXExport
- (void)dealloc{[object release];[interface release];[key release];[slot release];[super dealloc];}
@end
// Separate send completion and reply deadlines for synchronous users. Ordinary
// public NSXPC proxies retain their unlimited default and existing serial queue.
static BOOL mineXPCDeadline(uint64_t start,double seconds,struct timespec *deadline){
 if(!isfinite(seconds)||seconds>=DBL_MAX)return NO;
 long double value=(long double)start/1000000000.L+seconds;
 if(value>INT64_MAX)return NO;
 deadline->tv_sec=(time_t)value;deadline->tv_nsec=(long)((value-deadline->tv_sec)*1000000000.L);return YES;
}
@implementation NSXPCConnection {
 pthread_mutex_t _state,_writer,_lifecycle;int _fd;uint64_t _generation,_next;BOOL _readerStarted,_accepted,_invalid,_invalidateQueued,_invalidNotified,_interrupted;NSUInteger _suspends;
 struct mine_xpc_identity _peer;NSXPCListenerEndpoint *_endpoint;NSString *_serviceName;NSBundle *_directServiceBundle;NSXPCConnectionOptions _options;BOOL _machService;
 id _exportedObject;NSXPCInterface *_exportedInterface,*_remoteObjectInterface;NSMutableDictionary *_pending,*_exports,*_exportKeys,*_slotRoots,*_slotInterfaces,*_remoteSlotInterfaces,*_slotNextObjects;NSMutableArray *_outgoing,*_incoming,*_deferredNotifiers;NSUInteger _syncDeliveries;
 void(^_invalidationHandler)(void);void(^_interruptionHandler)(void);dispatch_queue_t _queue,_sendQueue;NSTask*_serviceTask;
}
- (instancetype)init{if((self=[super init])){pthread_mutex_init(&_state,NULL);pthread_mutex_init(&_writer,NULL);pthread_mutex_init(&_lifecycle,NULL);_fd=-1;_peer.uid=UINT32_MAX;_peer.gid=UINT32_MAX;_suspends=1;_next=1;_pending=[NSMutableDictionary new];_exports=[NSMutableDictionary new];_exportKeys=[NSMutableDictionary new];_slotRoots=[NSMutableDictionary new];_slotInterfaces=[NSMutableDictionary new];_remoteSlotInterfaces=[NSMutableDictionary new];_slotNextObjects=[NSMutableDictionary new];_outgoing=[NSMutableArray new];_incoming=[NSMutableArray new];_deferredNotifiers=[NSMutableArray new];_queue=dispatch_queue_create("org.mine.nsxpc.connection",NULL);_sendQueue=dispatch_queue_create("org.mine.nsxpc.send",NULL);}return self;}
- (instancetype)initWithListenerEndpoint:(NSXPCListenerEndpoint*)endpoint{if(!(self=[self init]))return nil;if(![endpoint isKindOfClass:NSXPCListenerEndpoint.class]){[self release];return nil;}_endpoint=[endpoint retain];return self;}
- (instancetype)initWithServiceName:(NSString*)name{if(!(self=[self init]))return nil;if(![name isKindOfClass:NSString.class]||!name.length){[self release];return nil;}_serviceName=[name copy];return self;}
+ (instancetype)mineConnectionWithServiceBundle:(NSBundle*)bundle{if(![bundle isKindOfClass:NSBundle.class]||!bundle.bundleIdentifier.length)return nil;NSXPCConnection*c=[[[self alloc]initWithServiceName:bundle.bundleIdentifier]autorelease];c->_directServiceBundle=[bundle retain];return c;}
- (instancetype)initWithMachServiceName:(NSString *)name options:(NSXPCConnectionOptions)options {
    if (!machServiceName(name)) {
        [self release];
        return nil;
    }
    if ((self = [self initWithServiceName:name])) {
        _machService = YES;
        _options = options;
    }
    return self;
}
- (instancetype)mineInitWithFD:(int)fd{if((self=[self init])){_fd=fd;_accepted=YES;if(mine_xpc_peer_identity(fd,&_peer)<0){close(fd);_fd=-1;[self release];return nil;}}return self;}
+ (NSXPCConnection*)currentConnection{return currentConnection;}
+ (void)minePerformWithCurrentConnection:(NSXPCConnection*)connection block:(void(^)(void))block{NSXPCConnection*previous=currentConnection;currentConnection=connection;@try{if(block)block();}@finally{currentConnection=previous;}}
- (pid_t)processIdentifier{pthread_mutex_lock(&_state);pid_t n=_peer.pid;pthread_mutex_unlock(&_state);return n;}
- (uid_t)effectiveUserIdentifier{pthread_mutex_lock(&_state);uid_t n=_peer.uid;pthread_mutex_unlock(&_state);return n;}
- (gid_t)effectiveGroupIdentifier{pthread_mutex_lock(&_state);gid_t n=_peer.gid;pthread_mutex_unlock(&_state);return n;}
- (NSString*)serviceName{pthread_mutex_lock(&_state);NSString*v=[_serviceName retain];pthread_mutex_unlock(&_state);return[v autorelease];}
#define MX_PROPERTY(type,name,Name,field) \
- (type)name{pthread_mutex_lock(&_state);id v=[field retain];pthread_mutex_unlock(&_state);return[v autorelease];} \
- (void)set##Name:(type)v{[v retain];pthread_mutex_lock(&_state);id old=field;field=v;pthread_mutex_unlock(&_state);[old release];}
MX_PROPERTY(id,exportedObject,ExportedObject,_exportedObject)
MX_PROPERTY(NSXPCInterface*,exportedInterface,ExportedInterface,_exportedInterface)
MX_PROPERTY(NSXPCInterface*,remoteObjectInterface,RemoteObjectInterface,_remoteObjectInterface)
#undef MX_PROPERTY
- (void(^)(void))invalidationHandler{pthread_mutex_lock(&_state);id b=_invalidationHandler?Block_copy(_invalidationHandler):nil;pthread_mutex_unlock(&_state);return[b autorelease];}
- (void)setInvalidationHandler:(void(^)(void))value{id b=value?Block_copy(value):nil;pthread_mutex_lock(&_state);id old=_invalidationHandler;_invalidationHandler=b;pthread_mutex_unlock(&_state);if(old)Block_release(old);}
- (void(^)(void))interruptionHandler{pthread_mutex_lock(&_state);id b=_interruptionHandler?Block_copy(_interruptionHandler):nil;pthread_mutex_unlock(&_state);return[b autorelease];}
- (void)setInterruptionHandler:(void(^)(void))value{id b=value?Block_copy(value):nil;pthread_mutex_lock(&_state);id old=_interruptionHandler;_interruptionHandler=b;pthread_mutex_unlock(&_state);if(old)Block_release(old);}
- (void)mineEnableReentrantDelivery {
 pthread_mutex_lock(&_state);
 if(_readerStarted||!_suspends){pthread_mutex_unlock(&_state);mineXPCRaise(@"Reentrant delivery must be selected before the connection starts");}
 dispatch_queue_t old=_queue;_queue=dispatch_queue_create("mine.distributed-objects",&_dispatch_queue_attr_concurrent);
 pthread_mutex_unlock(&_state);dispatch_release(old);
}
- (id)mineSynchronousProxyWithSendTimeout:(double)sendTimeout replyTimeout:(double)replyTimeout errorHandler:(void(^)(NSError*))handler {
 MXProxy*proxy=[[[MXProxy alloc]mineInit:self interface:self.remoteObjectInterface target:1 generation:0 slot:mineXPCDefaultSlot ownerEpoch:0 synchronous:YES errorHandler:handler]autorelease];
 [proxy mineSetSendTimeout:sendTimeout replyTimeout:replyTimeout];return proxy;
}
- (id)remoteObjectProxy{return[self remoteObjectProxyWithErrorHandler:nil];}
- (id)remoteObjectProxyWithErrorHandler:(void(^)(NSError*))handler{return[[[MXProxy alloc]mineInit:self interface:self.remoteObjectInterface target:1 generation:0 slot:mineXPCDefaultSlot ownerEpoch:0 synchronous:NO errorHandler:handler]autorelease];}
- (id)synchronousRemoteObjectProxyWithErrorHandler:(void(^)(NSError*))handler{return[[[MXProxy alloc]mineInit:self interface:self.remoteObjectInterface target:1 generation:0 slot:mineXPCDefaultSlot ownerEpoch:0 synchronous:YES errorHandler:handler]autorelease];}
- (void)mineReleaseReplyPins:(MXPending*)p{
 pthread_mutex_lock(&_state);NSArray*pins=p->replyPins;p->replyPins=nil;
 for(MXExport*entry in pins){if(entry->pins)entry->pins--;NSString*key=referenceKey(entry->epoch,entry->slot,entry->identifier);if(!entry->pins&&!entry->references&&_exports[key]==entry){[_exportKeys removeObjectForKey:entry->key];[_exports removeObjectForKey:key];}}
 pthread_mutex_unlock(&_state);[pins release];
}
- (void)mineDeliver:(MXPending*)p{NSXPCConnection*previous=currentConnection;currentConnection=self;@try{if(p->error){if(p->errorHandler)p->errorHandler(p->error);}else if(p->expectsReply){@try{invokeReply(self,p,p->values);}@catch(NSException*e){if(p->errorHandler)p->errorHandler(mineXPCError(MXReplyInvalid,e.reason));}}}@finally{currentConnection=previous;[self mineReleaseReplyPins:p];}}
- (void)mineComplete:(uint64_t)identifier error:(NSError*)error values:(NSArray*)values acknowledgement:(BOOL)ack{
 pthread_mutex_lock(&_state);MXPending*p=[_pending[@(identifier)]retain];if(!p||p->done||(ack&&!error&&p->expectsReply)){pthread_mutex_unlock(&_state);[p release];return;}
 // Only natural outer records are inspected under the lock. No custom secure decoder or user code runs here.
 if(!error&&p->expectsReply&&values){NSMutableArray*pins=[NSMutableArray array];for(id record in values){if(![record isKindOfClass:NSDictionary.class]||![record[@"kind"]isEqual:@"backref"]||![record[@"slot"]isEqual:p->slot])continue;NSNumber*epoch=record[@"epoch"],*objectID=record[@"id"];if(![epoch isKindOfClass:NSNumber.class]||![objectID isKindOfClass:NSNumber.class]||epoch.unsignedLongLongValue!=p->generation||objectID.unsignedLongLongValue<=1)continue;MXExport*entry=_exports[referenceKey(p->generation,p->slot,objectID.unsignedLongLongValue)];if(entry){entry->pins++;[pins addObject:entry];}}p->replyPins=[pins copy];}
 p->error=[error retain];p->values=[values copy];p->done=YES;if(p->synchronous)_syncDeliveries++;[_pending removeObjectForKey:@(identifier)];pthread_cond_broadcast(&p->changed);BOOL asynchronous=!p->synchronous;pthread_mutex_unlock(&_state);
 if(asynchronous)dispatch_async(_queue,^{@autoreleasepool{[self mineDeliver:p];}});[p release];
}
- (void)mineNotify:(void(^)(void))notification{
 id block=Block_copy(notification);pthread_mutex_lock(&_state);BOOL deferred=_syncDeliveries!=0;if(deferred)[_deferredNotifiers addObject:block];pthread_mutex_unlock(&_state);if(!deferred)dispatch_async(_queue,block);Block_release(block);
}
- (void)mineSynchronousDelivered{
 pthread_mutex_lock(&_state);if(_syncDeliveries)_syncDeliveries--;NSArray*ready=_syncDeliveries?nil:[_deferredNotifiers copy];if(ready)[_deferredNotifiers removeAllObjects];pthread_mutex_unlock(&_state);for(id block in ready)dispatch_async(_queue,block);[ready release];
}
- (void)mineCloseWithError:(NSError*)error interruption:(BOOL)interruption invalid:(BOOL)invalid{
 pthread_mutex_lock(&_lifecycle);pthread_mutex_lock(&_state);if(invalid||_invalidateQueued)_invalid=YES;if(_invalid)interruption=NO;int fd=_fd;if(fd>=0)shutdown(fd,SHUT_RDWR);if(!_readerStarted&&fd>=0){close(fd);_fd=-1;}
 NSTask*retiredTask=nil;if(_invalid){retiredTask=_serviceTask;_serviceTask=nil;}id retiredRoot=nil;if(_invalid){retiredRoot=_exportedObject;_exportedObject=nil;}NSArray*retired=[_exports.allValues copy];NSArray*retiredSlots=[_slotRoots.allValues copy];for(MXExport*entry in retired){entry->references=0;if(!entry->pins)[_exports removeObjectForKey:referenceKey(entry->epoch,entry->slot,entry->identifier)];}[_exportKeys removeAllObjects];[_slotRoots removeAllObjects];[_slotInterfaces removeAllObjects];[_slotNextObjects removeAllObjects];
 NSArray*pending=[_pending.allValues copy];[_outgoing removeAllObjects];[_incoming removeAllObjects];BOOL notifyInterruption=interruption&&!_interrupted;if(interruption)_interrupted=YES;id interrupted=notifyInterruption&&_interruptionHandler?Block_copy(_interruptionHandler):nil;id invalidated=nil;
 if(invalid&&!_invalidNotified&&!_readerStarted){_invalidNotified=YES;if(_invalidationHandler)invalidated=Block_copy(_invalidationHandler);}pthread_mutex_unlock(&_state);
 for(MXPending*p in pending)[self mineComplete:p->identifier error:error values:nil acknowledgement:NO];[pending release];
 if(interrupted){[self mineNotify:^{@autoreleasepool{((void(^)(void))interrupted)();}}];Block_release(interrupted);}
 if(invalidated){[self mineNotify:^{@autoreleasepool{((void(^)(void))invalidated)();}}];Block_release(invalidated);}
 pthread_mutex_unlock(&_lifecycle);[retired release];[retiredSlots release];[retiredRoot release];if(retiredTask){mineXPCRetireService(retiredTask);[retiredTask release];}
}
- (BOOL)mineStartReaderLocked{
 if(_readerStarted)return YES;if(_fd<0)return NO;struct MXReaderStart*s=calloc(1,sizeof(*s));if(!s)return NO;objc_storeWeak(&s->connection,self);s->fd=_fd;s->generation=++_generation;pthread_t t;int result=pthread_create(&t,NULL,readerStart,s);if(result){objc_storeWeak(&s->connection,nil);free(s);return NO;}_readerStarted=YES;pthread_detach(t);return YES;
}
- (BOOL)mineOpenNamedServiceLocked {
    if (_options) return NO;
    struct mine_xpc_identity peer = {0};
    pthread_mutex_unlock(&_state);
    int fd = mineLaunchJobConnect(_serviceName, &peer);
    pthread_mutex_lock(&_state);
    if (fd < 0) return NO;
    if (_invalid || _invalidateQueued) {
        close(fd);
        return NO;
    }
    _fd = fd;
    _peer = peer;
    _interrupted = NO;
    return YES;
}
- (void)mineStartNamedService {
    pthread_mutex_lock(&_writer);
    pthread_mutex_lock(&_state);
    BOOL activate = !_invalid && !_invalidateQueued && !_suspends && _fd < 0;
    BOOL ready = !activate || ([self mineOpenNamedServiceLocked] && [self mineStartReaderLocked]);
    pthread_mutex_unlock(&_state);
    pthread_mutex_unlock(&_writer);
    if (!ready)
        [self mineCloseWithError:mineXPCError(MXInvalid, @"The named XPC listener could not be reached")
                    interruption:NO invalid:YES];
}
- (BOOL)mineActivateService:(NSError**)error{
 pthread_mutex_lock(&_state);BOOL invalid=_invalid;NSString*name=[_serviceName retain];NSXPCConnectionOptions options=_options;NSTask*existing=[_serviceTask retain];NSXPCListenerEndpoint*endpoint=[_endpoint retain];pthread_mutex_unlock(&_state);
 if(invalid||!name||options){[name release];[existing release];[endpoint release];if(error)*error=mineXPCError(MXInvalid,@"A bundled Application service is not configured");return NO;}
 if(existing.running&&endpoint){[existing release];[endpoint release];[name release];return YES;}[existing release];[endpoint release];
 NSBundle*b=_directServiceBundle?(mineXPCValidateServiceBundle(_directServiceBundle,error)?_directServiceBundle:nil):mineXPCResolveService(name,error);[name release];if(!b)return NO;endpoint=[mineXPCFreshServiceEndpoint()retain];NSTask*task=[mineXPCLaunchService(b,endpoint,error)retain];if(!task){[endpoint release];return NO;}
 pthread_mutex_lock(&_state);invalid=_invalid;NSXPCListenerEndpoint*oldEndpoint=_endpoint;NSTask*oldTask=_serviceTask;if(!invalid){_endpoint=endpoint;_serviceTask=task;}pthread_mutex_unlock(&_state);
 if(invalid){mineXPCRetireService(task);[task release];[endpoint release];return NO;}[oldEndpoint release];[oldTask release];return YES;
}
- (BOOL)mineWriteFrame:(NSDictionary*)frame{
 if([frame[@"_mineTimeoutTracked"]boolValue]){pthread_mutex_lock(&_state);BOOL pending=_pending[frame[@"id"]]!=nil;pthread_mutex_unlock(&_state);if(!pending)return NO;}
 NSError*error=nil;NSData*data=nil;NSMutableDictionary*wire=[NSMutableDictionary dictionaryWithDictionary:frame];NSNumber*required=frame[@"_mineLocalGeneration"];[wire removeObjectForKey:@"_mineLocalGeneration"];if(frame[@"_mineTimeoutTracked"])[wire removeObjectForKey:@"_mineTimeoutTracked"];@try{data=[NSKeyedArchiver archivedDataWithRootObject:wire requiringSecureCoding:YES error:&error];}@catch(NSException*e){error=mineXPCError(MXReplyInvalid,e.reason);}if(!data){[self mineCloseWithError:error?:mineXPCError(MXReplyInvalid,@"XPC message cannot be encoded") interruption:NO invalid:YES];return NO;}
 pthread_mutex_lock(&_writer);pthread_mutex_lock(&_state);
 if(_invalid){pthread_mutex_unlock(&_state);pthread_mutex_unlock(&_writer);return NO;}
 if(required&&(_fd<0||required.unsignedLongLongValue!=_generation)){pthread_mutex_unlock(&_state);pthread_mutex_unlock(&_writer);if([frame[@"kind"]isEqual:@"call"])[self mineComplete:[frame[@"id"]unsignedLongLongValue] error:mineXPCError(MXReplyInvalid,@"The XPC object belongs to an ended connection") values:nil acknowledgement:NO];return NO;}
 if(_fd<0&&_machService&&![self mineOpenNamedServiceLocked]){
  pthread_mutex_unlock(&_state);pthread_mutex_unlock(&_writer);
  [self mineCloseWithError:mineXPCError(MXInvalid,@"The named XPC listener could not be reached") interruption:NO invalid:YES];return NO;
 }
 if(_fd<0){BOOL service=_serviceName!=nil;if(service){pthread_mutex_unlock(&_state);BOOL activated=[self mineActivateService:&error];pthread_mutex_lock(&_state);if(!activated||_invalid){pthread_mutex_unlock(&_state);pthread_mutex_unlock(&_writer);[self mineCloseWithError:error?:mineXPCError(MXInvalid,@"The XPC service could not be started") interruption:NO invalid:YES];return NO;}}
  struct mine_xpc_endpoint address;if(!_endpoint||![_endpoint mineGetAddress:&address]){pthread_mutex_unlock(&_state);pthread_mutex_unlock(&_writer);[self mineCloseWithError:mineXPCError(MXInvalid,@"XPC service activation is not available for this connection") interruption:NO invalid:YES];return NO;}
  int fd=mine_xpc_connect(&address);if(service&&fd<0){NSTask*task=[_serviceTask retain];pthread_mutex_unlock(&_state);for(int retry=0;retry<300&&fd<0;retry++){pthread_mutex_lock(&_state);BOOL stop=_invalid;pthread_mutex_unlock(&_state);if(stop||!task.running)break;usleep(10000);fd=mine_xpc_connect(&address);}[task release];pthread_mutex_lock(&_state);}
  struct mine_xpc_identity peer={0};if(fd<0||mine_xpc_peer_identity(fd,&peer)<0||(service&&(_invalid||peer.pid!=_serviceTask.processIdentifier))){if(fd>=0)close(fd);pthread_mutex_unlock(&_state);pthread_mutex_unlock(&_writer);[self mineCloseWithError:mineXPCError(MXInvalid,@"The XPC listener could not be reached") interruption:NO invalid:YES];return NO;}_fd=fd;_peer=peer;_interrupted=NO;
 }
 if(![self mineStartReaderLocked]){pthread_mutex_unlock(&_state);pthread_mutex_unlock(&_writer);[self mineCloseWithError:mineXPCError(MXInvalid,@"The XPC receive queue could not start") interruption:NO invalid:YES];return NO;}
 int fd=_fd;uint64_t generation=_generation;BOOL trackSend=NO;if([frame[@"kind"]isEqual:@"call"]){MXPending*pending=_pending[frame[@"id"]];if(pending){pending->generation=generation;trackSend=pending->trackSending;}}pthread_mutex_unlock(&_state);int rc=data.length>UINT32_MAX?-1:mine_xpc_send(fd,data.bytes,(uint32_t)data.length);pthread_mutex_unlock(&_writer);
 if(rc<0){[self mineWriteFailedFD:fd generation:generation];return NO;}
 if(trackSend){pthread_mutex_lock(&_state);MXPending*pending=_pending[frame[@"id"]];if(pending&&pending->generation==generation){pending->sent=YES;pending->sentAt=clock_gettime_nsec_np(CLOCK_REALTIME);pthread_cond_broadcast(&pending->changed);}pthread_mutex_unlock(&_state);}return YES;
}
- (void)mineWriteFailedFD:(int)fd generation:(uint64_t)generation{
 pthread_mutex_lock(&_writer);pthread_mutex_lock(&_state);BOOL current=fd==_fd&&generation==_generation;BOOL accepted=_accepted;pthread_mutex_unlock(&_state);
 if(current)[self mineCloseWithError:mineXPCError(MXInterrupted,@"The XPC peer closed the connection") interruption:YES invalid:accepted];pthread_mutex_unlock(&_writer);
}
- (void)mineQueueFrame:(NSDictionary*)frame{pthread_mutex_lock(&_state);BOOL invalid=_invalid||_invalidateQueued,suspended=_suspends!=0;if(!invalid&&suspended)[_outgoing addObject:frame];pthread_mutex_unlock(&_state);if(invalid){NSNumber*i=frame[@"id"];if([i isKindOfClass:NSNumber.class])[self mineComplete:i.unsignedLongLongValue error:mineXPCError(MXInvalid,@"The XPC connection is invalid") values:nil acknowledgement:NO];}else if(!suspended)dispatch_async(_sendQueue,^{@autoreleasepool{[self mineWriteFrame:frame];}});}
- (void)resume{
 pthread_mutex_lock(&_state);if(_invalid){pthread_mutex_unlock(&_state);return;}if(!_suspends){pthread_mutex_unlock(&_state);mineXPCRaise(@"Unbalanced XPC resume");return;}_suspends--;BOOL active=_suspends==0;BOOL ok=YES;if(active&&_accepted)ok=[self mineStartReaderLocked];NSArray*out=active?[_outgoing copy]:nil;NSArray*in=active?[_incoming copy]:nil;if(active){[_outgoing removeAllObjects];[_incoming removeAllObjects];}pthread_mutex_unlock(&_state);
 if(active&&_machService)dispatch_async(_sendQueue,^{@autoreleasepool{[self mineStartNamedService];}});
 if(!ok)[self mineCloseWithError:mineXPCError(MXInvalid,@"The XPC receive queue could not start") interruption:NO invalid:YES];for(NSDictionary*f in out)dispatch_async(_sendQueue,^{@autoreleasepool{[self mineWriteFrame:f];}});for(NSDictionary*f in in)[self mineHandleFrame:f[@"frame"] generation:[f[@"generation"]unsignedLongLongValue]];[out release];[in release];
}
- (void)suspend{pthread_mutex_lock(&_state);if(!_invalid)_suspends++;pthread_mutex_unlock(&_state);}
- (void)invalidate{
 pthread_mutex_lock(&_state);BOOL done=_invalid||_invalidateQueued;BOOL drain=!done&&currentConnection==self;if(drain)_invalidateQueued=YES;pthread_mutex_unlock(&_state);if(done)return;
 if(drain)dispatch_async(_sendQueue,^{@autoreleasepool{[self mineCloseWithError:mineXPCError(MXInvalid,@"The XPC connection was invalidated") interruption:NO invalid:YES];}});
 else[self mineCloseWithError:mineXPCError(MXInvalid,@"The XPC connection was invalidated") interruption:NO invalid:YES];
}
static NSString*referenceKey(uint64_t epoch,NSString*slot,uint64_t identifier){return[NSString stringWithFormat:@"%llu:%@:%llu",(unsigned long long)epoch,slot,(unsigned long long)identifier];}
- (id)mineRemoteObjectProxyForInterface:(NSXPCInterface*)interface synchronous:(BOOL)sync errorHandler:(void(^)(NSError*))handler{
 if(![interface isKindOfClass:NSXPCInterface.class]||!interface.protocol)mineXPCRaise(@"A Mine explicit-interface proxy requires a real protocol interface");return[[[MXProxy alloc]mineInit:self interface:interface target:1 generation:0 slot:mineXPCDefaultSlot ownerEpoch:0 synchronous:sync errorHandler:handler]autorelease];
}
- (id)mineRemoteObjectProxyForService:(NSString*)slot interface:(NSXPCInterface*)interface synchronous:(BOOL)sync errorHandler:(void(^)(NSError*))handler{
 if(!mineXPCSlotKnown(slot)||[slot isEqual:mineXPCDefaultSlot]||![interface isKindOfClass:NSXPCInterface.class]||!interface.protocol)mineXPCRaise(@"A named Mine XPC proxy needs its registered slot and real protocol interface");
 pthread_mutex_lock(&_state);_remoteSlotInterfaces[slot]=interface;pthread_mutex_unlock(&_state);return[[[MXProxy alloc]mineInit:self interface:interface target:1 generation:0 slot:slot ownerEpoch:0 synchronous:sync errorHandler:handler]autorelease];
}
- (id)mineSlotRoot:(NSString*)slot generation:(uint64_t)generation interface:(NSXPCInterface**)interface{
 if([slot isEqual:mineXPCDefaultSlot]){*interface=self.exportedInterface;return self.exportedObject;}
 if(!mineXPCSlotKnown(slot))mineXPCRaise(@"The Mine XPC service slot is not registered");
 pthread_mutex_lock(&_state);id root=[_slotRoots[slot]retain];NSXPCInterface*policy=[_slotInterfaces[slot]retain];BOOL ended=_invalid||_invalidateQueued||generation!=_generation;pthread_mutex_unlock(&_state);
 if(ended){[root release];[policy release];mineXPCRaise(@"The Mine XPC slot belongs to an ended connection");}
 if(!root){NSXPCInterface*createdPolicy=nil;id created=mineXPCCreateSlot(slot,self,&createdPolicy);[created retain];[createdPolicy retain];pthread_mutex_lock(&_state);ended=_invalid||_invalidateQueued||generation!=_generation;if(!ended){root=[_slotRoots[slot]retain];policy=[_slotInterfaces[slot]retain];if(!root){_slotRoots[slot]=created;_slotInterfaces[slot]=createdPolicy;root=[created retain];policy=[createdPolicy retain];}}pthread_mutex_unlock(&_state);[created release];[createdPolicy release];if(ended)mineXPCRaise(@"The Mine XPC slot ended while its factory was running");}
 *interface=[policy autorelease];return[root autorelease];
}
- (NSDictionary*)mineEncodeReference:(id)value interface:(NSXPCInterface*)interface slot:(NSString*)slot leases:(NSMutableArray*)leases{
 if(!value)return@{@"kind":@"nil"};if(!mineXPCSlotKnown(slot))mineXPCRaise(@"The Mine XPC reference slot is not registered");
 if([value isKindOfClass:MXProxy.class]){MXProxy*proxy=value;if(![proxy mineBelongsTo:self]||![[proxy mineSlot]isEqual:slot])mineXPCRaise(@"The XPC proxy belongs to a different connection or slot");pthread_mutex_lock(&_state);BOOL stale=[proxy mineTarget]>1&&(_fd<0||[proxy mineGeneration]!=_generation);pthread_mutex_unlock(&_state);if(stale)mineXPCRaise(@"The XPC proxy belongs to an ended connection");if([proxy mineInterface].protocol!=interface.protocol)mineXPCRaise(@"XPC proxy interface mismatch");return@{@"kind":@"backref",@"id":@([proxy mineTarget]),@"slot":slot,@"epoch":@([proxy mineOwnerEpoch])};}
 pthread_mutex_lock(&_state);uint64_t epoch=_generation+(_readerStarted&&!_interrupted?0:1);NSString*key=[NSString stringWithFormat:@"%llu:%@:%p:%p",(unsigned long long)epoch,slot,value,interface];NSString*stored=_exportKeys[key];MXExport*entry=stored?_exports[stored]:nil;
 if(!entry){uint64_t identifier=[_slotNextObjects[slot]unsignedLongLongValue];if(identifier<2)identifier=2;_slotNextObjects[slot]=@(identifier+1);entry=[[[MXExport alloc]init]autorelease];entry->identifier=identifier;entry->epoch=epoch;entry->slot=[slot copy];entry->object=[value retain];entry->interface=[interface retain];entry->key=[key copy];stored=referenceKey(epoch,slot,identifier);_exports[stored]=entry;_exportKeys[key]=stored;}entry->references++;NSDictionary*record=@{@"kind":@"proxy",@"id":@(entry->identifier),@"slot":slot,@"epoch":@(entry->epoch)};pthread_mutex_unlock(&_state);[leases addObject:record];return record;
}
- (uint64_t)mineCurrentGeneration{pthread_mutex_lock(&_state);uint64_t generation=_fd>=0&&!_invalid&&!_invalidateQueued&&!_interrupted?_generation:0;pthread_mutex_unlock(&_state);return generation;}
- (id)mineDecodeReference:(NSDictionary*)record interface:(NSXPCInterface*)interface generation:(uint64_t)generation slot:(NSString*)slot{
 NSString*kind=record[@"kind"];if([kind isEqual:@"nil"])return nil;NSNumber*identifier=record[@"id"],*epoch=record[@"epoch"];if(![record[@"slot"]isEqual:slot]||!mineXPCSlotKnown(slot)||![identifier isKindOfClass:NSNumber.class]||![epoch isKindOfClass:NSNumber.class]||identifier.unsignedLongLongValue<1)mineXPCRaise(@"Invalid scoped XPC object reference");
 if([kind isEqual:@"proxy"]){if(identifier.unsignedLongLongValue==1||!epoch.unsignedLongLongValue)mineXPCRaise(@"Invalid XPC leased reference");return[[[MXProxy alloc]mineInit:self interface:interface target:identifier.unsignedLongLongValue generation:generation slot:slot ownerEpoch:epoch.unsignedLongLongValue synchronous:NO errorHandler:nil]autorelease];}
 if([kind isEqual:@"backref"]){id object=nil;NSXPCInterface*actual=nil;if(identifier.unsignedLongLongValue==1){if(epoch.unsignedLongLongValue)mineXPCRaise(@"Invalid XPC root backreference epoch");object=[self mineSlotRoot:slot generation:generation interface:&actual];}else{if(epoch.unsignedLongLongValue!=generation)mineXPCRaise(@"The XPC backreference belongs to an ended owner epoch");pthread_mutex_lock(&_state);MXExport*entry=[_exports[referenceKey(epoch.unsignedLongLongValue,slot,identifier.unsignedLongLongValue)]retain];pthread_mutex_unlock(&_state);if(entry){object=[[entry->object retain]autorelease];actual=[[entry->interface retain]autorelease];}[entry release];}if(!object||actual.protocol!=interface.protocol)mineXPCRaise(@"The XPC backreference is unavailable in this slot");return object;}
 mineXPCRaise(@"XPC object reference kind mismatch");return nil;
}
- (void)mineRollbackLeases:(NSArray*)leases{
 NSMutableArray*retired=[NSMutableArray array];pthread_mutex_lock(&_state);for(NSDictionary*record in leases){NSString*key=referenceKey([record[@"epoch"]unsignedLongLongValue],record[@"slot"],[record[@"id"]unsignedLongLongValue]);MXExport*entry=_exports[key];if(entry&&entry->references){entry->references--;if(!entry->references&&!entry->pins){[retired addObject:entry];[_exportKeys removeObjectForKey:entry->key];[_exports removeObjectForKey:key];}}}pthread_mutex_unlock(&_state);
}
- (void)mineReleaseReference:(uint64_t)identifier generation:(uint64_t)generation slot:(NSString*)slot ownerEpoch:(uint64_t)ownerEpoch{
 pthread_mutex_lock(&_state);BOOL current=!_invalid&&!_interrupted&&_fd>=0&&_generation==generation;pthread_mutex_unlock(&_state);if(current)[self mineQueueFrame:@{@"MineXPC":@4,@"kind":@"release",@"id":@(identifier),@"slot":slot,@"targetEpoch":@(ownerEpoch),@"_mineLocalGeneration":@(generation)}];
}
- (void)mineForward:(NSInvocation*)invocation interface:(NSXPCInterface*)policy target:(uint64_t)target generation:(uint64_t)generation slot:(NSString*)slot ownerEpoch:(uint64_t)ownerEpoch synchronous:(BOOL)sync sendTimeout:(double)sendTimeout replyTimeout:(double)replyTimeout errorHandler:(void(^)(NSError*))handler{
 const uint64_t started=isfinite(sendTimeout)&&sendTimeout<DBL_MAX?clock_gettime_nsec_np(CLOCK_REALTIME):0;
 MXMethod*m=[policy mineMethod:invocation.selector];MXPending*p=[[MXPending alloc]init];p->synchronous=sync;p->trackSending=sync&&((isfinite(sendTimeout)&&sendTimeout<DBL_MAX)||(isfinite(replyTimeout)&&replyTimeout<DBL_MAX));p->slot=[slot copy];p->selector=invocation.selector;p->interface=[policy retain];if(handler)p->errorHandler=Block_copy(handler);
 pthread_mutex_lock(&_state);p->identifier=_next++;_pending[@(p->identifier)]=p;pthread_mutex_unlock(&_state);
 NSDictionary*frame=nil;NSMutableArray*leases=[NSMutableArray array];
 @try{pthread_mutex_lock(&_state);BOOL stale=target>1&&(_fd<0||_generation!=generation);pthread_mutex_unlock(&_state);if(stale)mineXPCRaise(@"The XPC object belongs to an ended connection");if(!m||!voidResult(m->signature)||m->replyIndex==-2)mineXPCRaise(@"XPC method must return void and have at most one reply block");NSMutableArray*args=[NSMutableArray array];for(NSUInteger i=0;i<m->types.count;i++){NSString*t=mineXPCBaseType(m->types[i]);NSUInteger size;NSGetSizeAndAlignment(t.UTF8String,&size,NULL);if(size>8)mineXPCRaise(@"Aggregate XPC arguments are not implemented");uint64_t value=0;[invocation getArgument:&value atIndex:i+2];if([t isEqual:@"@?"]){const char*signature=blockEncoding((void*)(uintptr_t)value);if(!signature)mineXPCRaise(@"XPC reply block lacks a signature");NSString*encoding=[NSString stringWithUTF8String:signature];NSArray*types=mineXPCTypes(encoding,nil);if(types.count<2||![mineXPCBaseType(types[0])isEqual:@"v"])mineXPCRaise(@"XPC reply block must return void");NSArray*reply=[types subarrayWithRange:NSMakeRange(2,types.count-2)];if(m->replyTypes){if(reply.count!=m->replyTypes.count)mineXPCRaise(@"XPC reply signature mismatch");for(NSUInteger j=0;j<reply.count;j++)if(!compatible(reply[j],m->replyTypes[j]))mineXPCRaise(@"XPC reply type mismatch");}for(NSString*r in reply){NSString*b=mineXPCBaseType(r);if(!mineXPCScalarType(b)&&![b isEqual:@"*"]&&(![b hasPrefix:@"@"]||[b isEqual:@"@?"]))mineXPCRaise(@"XPC reply type is not implemented");}p->expectsReply=YES;p->replyBlock=Block_copy((void*)(uintptr_t)value);p->replyTypes=[(m->replyTypes?:reply)copy];p->replySignature=[[NSMethodSignature signatureWithObjCTypes:signature]retain];[args addObject:@{@"kind":@"block",@"signature":encoding,@"id":@(p->identifier)}];}
  else[args addObject:encodeValue(self,m->types[i],&value,policy,invocation.selector,i,NO,leases,slot)];}
 NSMutableDictionary*call=[NSMutableDictionary dictionaryWithDictionary:@{@"MineXPC":@4,@"kind":@"call",@"id":@(p->identifier),@"target":@(target),@"slot":slot,@"targetEpoch":@(ownerEpoch),@"selector":NSStringFromSelector(invocation.selector),@"arguments":args}];if(target>1)call[@"_mineLocalGeneration"]=@(generation);if(p->trackSending)call[@"_mineTimeoutTracked"]=@YES;frame=call;}
 @catch(NSException*e){[self mineRollbackLeases:leases];if(!handler){pthread_mutex_lock(&_state);[_pending removeObjectForKey:@(p->identifier)];pthread_mutex_unlock(&_state);[p release];@throw;}[self mineComplete:p->identifier error:mineXPCError(MXReplyInvalid,e.reason) values:nil acknowledgement:NO];}
 if(frame)[self mineQueueFrame:frame];
 if(sync){
  BOOL sendExpired=NO,replyExpired=NO;
  pthread_mutex_lock(&_state);
  struct timespec deadline;BOOL finite=mineXPCDeadline(started,sendTimeout,&deadline);
  while(p->trackSending&&!p->done&&!p->sent){int status=finite?pthread_cond_timedwait(&p->changed,&_state,&deadline):pthread_cond_wait(&p->changed,&_state);if(status==ETIMEDOUT&&!p->done&&!p->sent){sendExpired=YES;break;}}
  finite=mineXPCDeadline(p->sentAt,replyTimeout,&deadline);
  while(!sendExpired&&!p->done){int status=finite?pthread_cond_timedwait(&p->changed,&_state,&deadline):pthread_cond_wait(&p->changed,&_state);if(status==ETIMEDOUT&&!p->done){replyExpired=YES;break;}}
  pthread_mutex_unlock(&_state);
  if(sendExpired||replyExpired){[self mineComplete:p->identifier error:mineXPCError(4110,sendExpired?@"The distributed-object request could not be sent before its timeout":@"The distributed-object reply timed out") values:nil acknowledgement:NO];if(sendExpired)[self invalidate];}
  @try{[self mineDeliver:p];}@finally{[self mineSynchronousDelivered];}
 }[p release];
}
- (void)mineSendReply:(uint64_t)identifier types:(NSArray*)types values:(NSArray*)values generation:(uint64_t)generation slot:(NSString*)slot{(void)types;[self mineQueueFrame:@{@"MineXPC":@4,@"kind":@"reply",@"id":@(identifier),@"arguments":values,@"slot":slot,@"_mineLocalGeneration":@(generation)}];}
- (void)mineReplyFailure:(uint64_t)identifier error:(NSError*)error generation:(uint64_t)generation slot:(NSString*)slot{[self mineQueueFrame:@{@"MineXPC":@4,@"kind":@"ack",@"id":@(identifier),@"error":error,@"slot":slot,@"_mineLocalGeneration":@(generation)}];}
- (void)mineInvokeCall:(NSDictionary*)frame generation:(uint64_t)generation{
 if([self mineCurrentGeneration]!=generation)return;
 NSString*slot=frame[@"slot"];NSNumber*identifier=frame[@"id"];NSString*name=frame[@"selector"];NSArray*args=frame[@"arguments"];NSError*error=nil;NSXPCConnection*previous=currentConnection;currentConnection=self;
 @try{if(![name isKindOfClass:NSString.class]||![args isKindOfClass:NSArray.class])mineXPCRaise(@"Invalid XPC method record");SEL selector=NSSelectorFromString(name);NSNumber*objectID=frame[@"target"];if(![objectID isKindOfClass:NSNumber.class]||objectID.unsignedLongLongValue<1)mineXPCRaise(@"Invalid XPC object target");NSXPCInterface*policy=nil;id target=nil;
  if(objectID.unsignedLongLongValue==1){target=[self mineSlotRoot:slot generation:generation interface:&policy];}else{NSNumber*epoch=frame[@"targetEpoch"];if(![epoch isKindOfClass:NSNumber.class]||epoch.unsignedLongLongValue!=generation)mineXPCRaise(@"The XPC target belongs to an ended owner epoch");pthread_mutex_lock(&_state);MXExport*entry=[_exports[referenceKey(generation,slot,objectID.unsignedLongLongValue)]retain];pthread_mutex_unlock(&_state);if(entry){policy=[[entry->interface retain]autorelease];target=[[entry->object retain]autorelease];}[entry release];}MXMethod*m=[policy mineMethod:selector];if(!m||!target||!voidResult(m->signature)||m->replyIndex==-2||m->types.count!=args.count)mineXPCRaise(@"XPC exported method is not available");NSInvocation*inv=[NSInvocation invocationWithMethodSignature:m->signature];inv.selector=selector;NSMutableArray*keepers=[NSMutableArray array];for(NSUInteger i=0;i<args.count;i++){NSString*t=mineXPCBaseType(m->types[i]);if([t isEqual:@"@?"]){NSDictionary*r=args[i];if(![r[@"kind"]isEqual:@"block"]||![r[@"signature"]isKindOfClass:NSString.class]||![r[@"id"]isEqual:identifier])mineXPCRaise(@"Invalid XPC reply reference");id block=foreignReply(self,policy,selector,identifier.unsignedLongLongValue,r[@"signature"],m->replyTypes,generation,slot);[inv setArgument:&block atIndex:i+2];}
  else{NSData*d=decodeValue(self,args[i],m->types[i],policy,selector,i,NO,keepers,generation,slot);if(d.length>8)mineXPCRaise(@"Aggregate XPC arguments are not implemented");[inv setArgument:(void*)d.bytes atIndex:i+2];}}[inv retainArguments];[inv invokeWithTarget:target];}
 @catch(NSException*e){error=mineXPCError(MXReplyInvalid,e.reason);}
 @finally{currentConnection=previous;}
 NSMutableDictionary*ack=[NSMutableDictionary dictionaryWithDictionary:@{@"MineXPC":@4,@"kind":@"ack",@"id":identifier,@"slot":slot,@"_mineLocalGeneration":@(generation)}];if(error)ack[@"error"]=error;[self mineQueueFrame:ack];
}
- (void)mineHandleFrame:(NSDictionary*)frame generation:(uint64_t)generation{
 if(![frame isKindOfClass:NSDictionary.class]||![frame[@"MineXPC"]isEqual:@4]||![frame[@"kind"]isKindOfClass:NSString.class]){[self mineCloseWithError:mineXPCError(MXReplyInvalid,@"Invalid Mine XPC wire record") interruption:NO invalid:YES];return;}
 pthread_mutex_lock(&_state);BOOL invalid=_invalid||_invalidateQueued||generation!=_generation,suspended=_suspends!=0;if(!invalid&&suspended)[_incoming addObject:@{@"frame":frame,@"generation":@(generation)}];pthread_mutex_unlock(&_state);if(invalid||suspended)return;
 NSString*slot=frame[@"slot"];if(!mineXPCSlotKnown(slot)){[self mineCloseWithError:mineXPCError(MXReplyInvalid,@"The Mine XPC wire service slot is not registered") interruption:NO invalid:YES];return;}NSString*kind=frame[@"kind"];if([kind isEqual:@"invalid"]){[self mineCloseWithError:frame[@"error"]?:mineXPCError(MXInvalid,@"XPC connection was refused") interruption:NO invalid:YES];return;}
 NSNumber*identifier=frame[@"id"];if(![identifier isKindOfClass:NSNumber.class]){[self mineCloseWithError:mineXPCError(MXReplyInvalid,@"XPC request identifier is absent") interruption:NO invalid:YES];return;}
 if([kind isEqual:@"release"]){NSNumber*epoch=frame[@"targetEpoch"];if(![epoch isKindOfClass:NSNumber.class]||epoch.unsignedLongLongValue!=generation)return;NSDictionary*reference=@{@"id":identifier,@"slot":slot,@"epoch":epoch};dispatch_async(_queue,^{@autoreleasepool{[self mineRollbackLeases:@[reference]];}});}
 else if([kind isEqual:@"call"]){dispatch_async(_queue,^{@autoreleasepool{[self mineInvokeCall:frame generation:generation];}});}
 else if([kind isEqual:@"reply"]){pthread_mutex_lock(&_state);MXPending*pending=_pending[identifier];BOOL match=!pending||[pending->slot isEqual:slot];pthread_mutex_unlock(&_state);if(!match){[self mineCloseWithError:mineXPCError(MXReplyInvalid,@"The XPC reply service slot does not match its request") interruption:NO invalid:YES];return;}NSArray*args=frame[@"arguments"];if(![args isKindOfClass:NSArray.class]){[self mineComplete:identifier.unsignedLongLongValue error:mineXPCError(MXReplyInvalid,@"Invalid XPC reply arguments") values:nil acknowledgement:NO];return;}[self mineComplete:identifier.unsignedLongLongValue error:nil values:args acknowledgement:NO];}
 else if([kind isEqual:@"ack"]){pthread_mutex_lock(&_state);MXPending*pending=_pending[identifier];BOOL match=!pending||[pending->slot isEqual:slot];pthread_mutex_unlock(&_state);if(!match){[self mineCloseWithError:mineXPCError(MXReplyInvalid,@"The XPC acknowledgement slot does not match its request") interruption:NO invalid:YES];return;}id error=frame[@"error"];if(error&&![error isKindOfClass:NSError.class])error=mineXPCError(MXReplyInvalid,@"Invalid XPC error");[self mineComplete:identifier.unsignedLongLongValue error:error values:nil acknowledgement:YES];}
 else[self mineCloseWithError:mineXPCError(MXReplyInvalid,@"Unknown XPC wire operation") interruption:NO invalid:YES];
}
- (BOOL)mineConsumeData:(NSData*)data error:(NSError**)error{
 NSSet*allowed=mineXPCNaturalClasses();id frame=[NSKeyedUnarchiver unarchivedObjectOfClasses:allowed fromData:data error:error];if(!frame){if(error&&!*error)*error=mineXPCError(MXReplyInvalid,@"The XPC message cannot be decoded");return NO;}pthread_mutex_lock(&_state);uint64_t generation=_generation;pthread_mutex_unlock(&_state);[self mineHandleFrame:frame generation:generation];pthread_mutex_lock(&_state);BOOL invalid=_invalid;pthread_mutex_unlock(&_state);return !invalid;
}
- (void)mineReaderEndedFD:(int)fd generation:(uint64_t)generation failure:(NSError*)failure{
 pthread_mutex_lock(&_writer);pthread_mutex_lock(&_state);BOOL current=fd==_fd&&generation==_generation,invalid=_invalid;if(current){_fd=-1;_readerStarted=NO;}close(fd);pthread_mutex_unlock(&_state);
 if(current)[self mineCloseWithError:failure?:mineXPCError(MXInterrupted,@"The XPC peer disconnected") interruption:!invalid invalid:invalid||_accepted];pthread_mutex_unlock(&_writer);
}
- (void)dealloc{if(_fd>=0){shutdown(_fd,SHUT_RDWR);if(!_readerStarted)close(_fd);}[_endpoint release];[_serviceName release];[_directServiceBundle release];[_exportedObject release];[_exportedInterface release];[_remoteObjectInterface release];[_pending release];[_exports release];[_exportKeys release];[_slotRoots release];[_slotInterfaces release];[_remoteSlotInterfaces release];[_slotNextObjects release];[_outgoing release];[_incoming release];[_deferredNotifiers release];if(_invalidationHandler)Block_release(_invalidationHandler);if(_interruptionHandler)Block_release(_interruptionHandler);[_serviceTask release];if(_queue)dispatch_release(_queue);if(_sendQueue)dispatch_release(_sendQueue);pthread_mutex_destroy(&_state);pthread_mutex_destroy(&_writer);pthread_mutex_destroy(&_lifecycle);[super dealloc];}
@end
@interface NSXPCListener (MineTransport)
- (void)mineAcceptFD:(int)fd;
- (instancetype)mineInitAtAddress:(const struct mine_xpc_endpoint*)address;
@end
struct MXListenerPump {pthread_mutex_t mutex;pthread_cond_t changed;int references,fd,registration;BOOL started,invalid;NSUInteger suspends;id listener;};
static void retainPump(struct MXListenerPump*p){__atomic_add_fetch(&p->references,1,__ATOMIC_RELAXED);}
static void releasePump(struct MXListenerPump*p){if(__atomic_sub_fetch(&p->references,1,__ATOMIC_ACQ_REL)==0){objc_storeWeak(&p->listener,nil);pthread_mutex_destroy(&p->mutex);pthread_cond_destroy(&p->changed);free(p);}}
static void *listenerStart(void*argument){struct MXListenerPump*p=argument;
 for(;;){pthread_mutex_lock(&p->mutex);while(p->suspends&&!p->invalid)pthread_cond_wait(&p->changed,&p->mutex);BOOL stop=p->invalid;int fd=p->fd;pthread_mutex_unlock(&p->mutex);if(stop)break;
  int32_t pid;int peer=mine_xpc_accept(fd,&pid);if(peer<0){pthread_mutex_lock(&p->mutex);stop=p->invalid;pthread_mutex_unlock(&p->mutex);if(stop)break;continue;}
  pthread_mutex_lock(&p->mutex);while(p->suspends&&!p->invalid)pthread_cond_wait(&p->changed,&p->mutex);stop=p->invalid;pthread_mutex_unlock(&p->mutex);if(stop){close(peer);break;}
  @autoreleasepool{NSXPCListener*listener=objc_loadWeak(&p->listener);if(listener)[listener mineAcceptFD:peer];else{close(peer);break;}}
 }
 pthread_mutex_lock(&p->mutex);if(p->fd>=0){close(p->fd);p->fd=-1;}pthread_mutex_unlock(&p->mutex);releasePump(p);return NULL;
}
@implementation NSXPCListener {struct MXListenerPump*_pump;NSXPCListenerEndpoint*_endpoint;id _delegate;BOOL _serviceListener,_named;NSString*_serviceLoop;}
- (instancetype)mineInitAtAddress:(const struct mine_xpc_endpoint *)address name:(const char *)name {
    if (!(self = [super init])) return nil;
    _pump = calloc(1, sizeof(*_pump));
    if (!_pump) {
        [self release];
        return nil;
    }
    pthread_mutex_init(&_pump->mutex, NULL);
    pthread_cond_init(&_pump->changed, NULL);
    _pump->references = 1;
    _pump->suspends = 1;
    _pump->registration = -1;

    struct mine_xpc_endpoint generated;
    if (address) {
        _pump->fd = mine_xpc_listen_at(address);
    } else {
        _pump->fd = mine_xpc_listen(&generated);
        address = &generated;
    }
    if (_pump->fd < 0 || fcntl(_pump->fd, F_SETFD, FD_CLOEXEC) < 0) {
        [self release];
        return nil;
    }
    if (name) {
        _pump->registration = mineLaunchJobPublish([NSString stringWithUTF8String:name], address);
        if (_pump->registration < 0) {
            [self release];
            return nil;
        }
        _named = YES;
    }
    _endpoint = [[NSXPCListenerEndpoint alloc] mineInitWithAddress:address];
    if (!_endpoint) {
        [self release];
        return nil;
    }
    objc_storeWeak(&_pump->listener, self);
    return self;
}
- (instancetype)mineInitAtAddress:(const struct mine_xpc_endpoint *)address {
    return [self mineInitAtAddress:address name:NULL];
}
+ (instancetype)anonymousListener{return[[[self alloc]mineInitAtAddress:NULL]autorelease];}
+ (instancetype)serviceListener{
 static NSXPCListener*listener;@synchronized(self){if(listener)return listener;const char*value=getenv("MINE_NSXPC_SERVICE_ENDPOINT");if(!value)return nil;NSData*data=[[[NSData alloc]initWithBase64EncodedString:[NSString stringWithUTF8String:value] options:0]autorelease];if(data.length!=sizeof(struct mine_xpc_endpoint))return nil;const char*identifier=getenv("MINE_NSXPC_SERVICE_IDENTIFIER");NSBundle*b=NSBundle.mainBundle;if(!identifier||![b.bundleIdentifier isEqual:[NSString stringWithUTF8String:identifier]])return nil;NSDictionary*service=mineExtensionInfo(b,NULL)[@"XPCService"];if(![service isKindOfClass:NSDictionary.class]||![service[@"ServiceType"]isEqual:@"Application"]||![b.infoDictionary[@"CFBundlePackageType"]isEqual:@"XPC!"])return nil;NSString*loop=service[@"RunLoopType"];if(loop&&![loop isEqual:@"dispatch_main"]&&![loop isEqual:@"NSRunLoop"])return nil;listener=[[self alloc]mineInitAtAddress:data.bytes];listener->_serviceListener=YES;listener->_serviceLoop=[loop copy];return listener;}
}
- (instancetype)initWithMachServiceName:(NSString *)name {
    const char *bytes = machServiceName(name);
    if (bytes) return [self mineInitAtAddress:NULL name:bytes];
    [self release];
    return nil;
}
- (id<NSXPCListenerDelegate>)delegate{return objc_loadWeak(&_delegate);}
- (void)setDelegate:(id<NSXPCListenerDelegate>)delegate{objc_storeWeak(&_delegate,delegate);}
- (NSXPCListenerEndpoint*)endpoint{return[[_endpoint retain]autorelease];}
- (void)mineAcceptFD:(int)fd{
 if(_named&&fcntl(fd,F_SETFD,FD_CLOEXEC)<0){close(fd);return;}
 NSXPCConnection*connection=[[NSXPCConnection alloc]mineInitWithFD:fd];if(!connection)return;
 if(_named&&connection.effectiveUserIdentifier!=geteuid()){[connection invalidate];[connection release];return;}
 id<NSXPCListenerDelegate>delegate=self.delegate;BOOL accepted=NO;@try{if([delegate respondsToSelector:@selector(listener:shouldAcceptNewConnection:)])accepted=[delegate listener:self shouldAcceptNewConnection:connection];}@catch(NSException*e){(void)e;accepted=NO;}
 if(!accepted){NSError*error=mineXPCError(MXInvalid,@"The XPC listener refused the connection");NSData*data=[NSKeyedArchiver archivedDataWithRootObject:@{@"MineXPC":@4,@"kind":@"invalid",@"slot":mineXPCDefaultSlot,@"error":error} requiringSecureCoding:YES error:NULL];if(data)mine_xpc_send(fd,data.bytes,(uint32_t)data.length);[connection invalidate];}[connection release];
}
- (void)resume{if(!_pump)return;pthread_mutex_lock(&_pump->mutex);if(_pump->invalid){pthread_mutex_unlock(&_pump->mutex);return;}if(!_pump->suspends){pthread_mutex_unlock(&_pump->mutex);mineXPCRaise(@"Unbalanced XPC listener resume");return;}_pump->suspends--;if(!_pump->suspends&&!_pump->started){pthread_t t;retainPump(_pump);int result=pthread_create(&t,NULL,listenerStart,_pump);if(result){releasePump(_pump);pthread_mutex_unlock(&_pump->mutex);mineXPCRaise(@"The XPC listener queue could not start");return;}_pump->started=YES;pthread_detach(t);}pthread_cond_broadcast(&_pump->changed);pthread_mutex_unlock(&_pump->mutex);if(_serviceListener){if([_serviceLoop isEqual:@"NSRunLoop"])[[NSRunLoop mainRunLoop]run];dispatch_main();abort();}}
- (void)suspend{if(!_pump)return;pthread_mutex_lock(&_pump->mutex);if(!_pump->invalid)_pump->suspends++;pthread_mutex_unlock(&_pump->mutex);}
- (void)invalidate{if(!_pump)return;pthread_mutex_lock(&_pump->mutex);if(!_pump->invalid){_pump->invalid=YES;pthread_cond_broadcast(&_pump->changed);if(_pump->fd>=0){shutdown(_pump->fd,SHUT_RDWR);if(!_pump->started){close(_pump->fd);_pump->fd=-1;}}if(_pump->registration>=0){close(_pump->registration);_pump->registration=-1;}}pthread_mutex_unlock(&_pump->mutex);}
- (void)dealloc{[self invalidate];[_serviceLoop release];objc_storeWeak(&_delegate,nil);if(_pump){objc_storeWeak(&_pump->listener,nil);releasePump(_pump);}[_endpoint release];[super dealloc];}
@end
