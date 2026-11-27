/* SPDX-License-Identifier: MIT -- actual bundle registry, attribute snapshots and owned service leases. */
#import "PKInternal.h"
#import <mine/extension_metadata.h>
#include <Block.h>
#include <objc/runtime.h>
NSString *const PKProtocolAttribute=@"NSExtensionPointName";
NSString *const pkBrokerSlot=@"org.mine.PlugInKit";
NSError *pkError(NSInteger code,NSString *reason){return[NSError errorWithDomain:@"org.mine.PlugInKit" code:code userInfo:@{NSLocalizedDescriptionKey:reason?:@"Plug-in request failed"}];}
NSDictionary *pkPrincipalInfo(NSDictionary *info) {
    NSDictionary *legacy = info[@"PlugInKit"];
    if (legacy) return [legacy isKindOfClass:NSDictionary.class] ? legacy : nil;
    NSDictionary *extension = info[@"NSExtension"];
    NSString *principal = extension[@"NSExtensionPrincipalClass"];
    if (![principal isKindOfClass:NSString.class] || !principal.length || extension[@"NSExtensionMainStoryboard"])
        return nil;
    NSMutableDictionary *metadata = [NSMutableDictionary dictionaryWithDictionary:@{
        @"PrincipalClass":principal, @"Protocol":NSStringFromProtocol(@protocol(NSExtensionRequestHandling))
    }];
    if (extension[@"Subsystems"]) metadata[@"Subsystems"] = extension[@"Subsystems"];
    return metadata;
}
NSXPCInterface *pkBrokerInterface(void){NSXPCInterface*i=[NSXPCInterface interfaceWithProtocol:@protocol(MinePKBroker)];NSSet*values=[NSSet setWithObjects:NSArray.class,NSExtensionItem.class,NSDictionary.class,NSString.class,NSNumber.class,NSData.class,NSDate.class,NSURL.class,NSNull.class,nil];[i setClasses:values forSelector:@selector(beginRequest:items:reply:) argumentIndex:1 ofReply:NO];[i setClasses:values forSelector:@selector(beginRequest:items:reply:) argumentIndex:0 ofReply:YES];return i;}
@interface MinePKPlugIn:NSObject<MinePKRequesting>{
 NSBundle *_bundle;NSDictionary *_attributes,*_info;NSString *_identifier;id _host;Protocol *_hostProtocol;NSXPCConnection *_connection;id _principal;NSUInteger _uses;BOOL _activating;pthread_mutex_t _mutex;pthread_cond_t _changed;dispatch_queue_t _queue;
}
- (instancetype)initWithBundle:(NSBundle *)bundle attributes:(NSDictionary *)attributes;
@end
@implementation MinePKPlugIn
- (instancetype)initWithBundle:(NSBundle *)bundle attributes:(NSDictionary *)attributes{if((self=[super init])){_bundle=[bundle retain];_identifier=[bundle.bundleIdentifier copy];_attributes=[attributes copy];_info=[mineExtensionInfo(bundle,NULL) copy];pthread_mutex_init(&_mutex,NULL);pthread_cond_init(&_changed,NULL);_queue=dispatch_queue_create("org.mine.plugin.lease",NULL);}return self;}
- (NSString *)identifier{return _identifier;}
- (NSURL *)url{return _bundle.bundleURL;}
- (NSURL *)containingUrl{return mineExtensionContainer(_bundle).bundleURL;}
- (NSString *)version{return _info[@"CFBundleVersion"]?:_info[@"CFBundleShortVersionString"]?:@"";}
- (NSDictionary *)attributes{return _attributes;}
- (NSDictionary *)bundleInfoDictionary{return _info;}
- (NSString *)localizedName{return _info[@"CFBundleDisplayName"]?:_info[@"CFBundleName"]?:_identifier;}
- (bool)active{pthread_mutex_lock(&_mutex);BOOL active=_uses!=0;pthread_mutex_unlock(&_mutex);return active;}
- (id)plugInPrincipal{pthread_mutex_lock(&_mutex);id principal=[_principal retain];pthread_mutex_unlock(&_mutex);return[principal autorelease];}
- (void)setHostPrincipal:(id)principal withProtocol:(Protocol *)protocol{if((principal&&!protocol)||(!principal&&protocol))@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"A host root and its actual protocol must be supplied together" userInfo:nil];NSXPCInterface*policy=protocol?[NSXPCInterface interfaceWithProtocol:protocol]:nil;(void)policy;[principal retain];pthread_mutex_lock(&_mutex);if(_uses||_activating){pthread_mutex_unlock(&_mutex);[principal release];@throw[NSException exceptionWithName:NSInternalInconsistencyException reason:@"An active plug-in host principal cannot be replaced" userInfo:nil];}id old=_host;_host=principal;_hostProtocol=protocol;pthread_mutex_unlock(&_mutex);[old release];}
- (BOOL)beginUsingWithError:(NSError **)error{
 pthread_mutex_lock(&_mutex);while(_activating)pthread_cond_wait(&_changed,&_mutex);if(_uses){_uses++;pthread_mutex_unlock(&_mutex);return YES;}_activating=YES;id host=[_host retain];Protocol*hostProtocol=_hostProtocol;pthread_mutex_unlock(&_mutex);
 __block NSError*failure=nil;NSXPCConnection*connection=nil;id principal=nil;BOOL ready=NO;
 @try{
  NSDictionary*metadata=pkPrincipalInfo(_info),*service=_info[@"XPCService"];
  NSString*protocolName=[metadata isKindOfClass:NSDictionary.class]?metadata[@"Protocol"]:nil;Protocol*protocol=[protocolName isKindOfClass:NSString.class]?NSProtocolFromString(protocolName):nil;
  if(![metadata isKindOfClass:NSDictionary.class]||![metadata[@"PrincipalClass"]isKindOfClass:NSString.class]||!protocol)failure=pkError(2,@"The plug-in requires an implemented principal class and Objective-C request protocol");
  else if(![service[@"ServiceType"]isEqual:@"Application"]||![service[@"RunLoopType"]isEqual:@"NSRunLoop"]||service[@"_AdditionalSubServices"]||metadata[@"Subsystems"])failure=pkError(3,@"This plug-in requires an unsupported application or subsystem host");
  else{
   connection=[[NSXPCConnection mineConnectionWithServiceBundle:_bundle]retain];connection.remoteObjectInterface=[NSXPCInterface interfaceWithProtocol:protocol];if(host){connection.exportedObject=host;connection.exportedInterface=[NSXPCInterface interfaceWithProtocol:hostProtocol];}[connection resume];
   id<MinePKBroker>broker=[connection mineRemoteObjectProxyForService:pkBrokerSlot interface:pkBrokerInterface() synchronous:YES errorHandler:^(NSError*e){failure=[[e retain]autorelease];}];
   __block BOOL accepted=NO;__block NSError*remoteError=nil;[broker readyIdentifier:_identifier protocol:protocolName hostProtocol:hostProtocol?NSStringFromProtocol(hostProtocol):nil reply:^(BOOL success,NSError*e){accepted=success;remoteError=[[e retain]autorelease];}];if(accepted&&!remoteError&&!failure){ready=YES;principal=[[connection remoteObjectProxy]retain];}else failure=failure?:remoteError?:pkError(4,@"The plug-in did not acknowledge an actual principal");
  }
 }@catch(NSException*exception){failure=pkError(4,exception.reason);}
 [host release];pthread_mutex_lock(&_mutex);if(ready){_connection=connection;_principal=principal;_uses=1;}pthread_mutex_unlock(&_mutex);if(!ready){[connection invalidate];[connection release];[principal release];}pthread_mutex_lock(&_mutex);_activating=NO;pthread_cond_broadcast(&_changed);pthread_mutex_unlock(&_mutex);if(!ready&&error)*error=failure;return ready;
}
- (BOOL)endUsingWithError:(NSError **)error{pthread_mutex_lock(&_mutex);while(_activating)pthread_cond_wait(&_changed,&_mutex);if(!_uses){pthread_mutex_unlock(&_mutex);if(error)*error=pkError(5,@"This plug-in has no active use to end");return NO;}if(--_uses){pthread_mutex_unlock(&_mutex);return YES;}NSXPCConnection*c=_connection;id principal=_principal;_connection=nil;_principal=nil;pthread_mutex_unlock(&_mutex);[c invalidate];[principal release];[c release];return YES;}
- (void)beginUsing:(void(^)(NSError *))completion{if(!completion)@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"Plug-in activation requires a completion" userInfo:nil];dispatch_async(_queue,^{@autoreleasepool{NSError*error=nil;[self beginUsingWithError:&error];completion(error);}});}
- (void)endUsing:(void(^)(NSError *))completion{if(!completion)@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"Plug-in termination requires a completion" userInfo:nil];dispatch_async(_queue,^{@autoreleasepool{NSError*error=nil;[self endUsingWithError:&error];completion(error);}});}
- (NSUUID *)mineBeginRequestWithItems:(NSArray *)items completion:(void(^)(NSArray *,NSError *))completion {
    NSUUID *identifier = NSUUID.UUID;
    if ([self mineBeginRequest:identifier items:items completion:completion]) return identifier;
    completion(nil, pkError(5, @"The plug-in is inactive"));
    return nil;
}
- (BOOL)mineBeginRequest:(NSUUID *)identifier items:(NSArray *)items completion:(void(^)(NSArray *,NSError *))completion {
    if (![identifier isKindOfClass:NSUUID.class] || ![items isKindOfClass:NSArray.class] || !completion)
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"A request requires an identifier, input items and completion" userInfo:nil];
    pthread_mutex_lock(&_mutex);
    NSXPCConnection *connection = [_connection retain];
    pthread_mutex_unlock(&_mutex);
    if (!connection) return NO;
    @try {
        id<MinePKBroker> broker = [connection mineRemoteObjectProxyForService:pkBrokerSlot
            interface:pkBrokerInterface() synchronous:NO errorHandler:^(NSError *error) { completion(nil,error); }];
        [broker beginRequest:identifier items:items reply:completion];
    } @finally {
        [connection release];
    }
    return YES;
}
- (void)mineCancelRequest:(NSUUID *)identifier completion:(void(^)(NSError *))completion{pthread_mutex_lock(&_mutex);NSXPCConnection*c=[_connection retain];pthread_mutex_unlock(&_mutex);if(!c){if(completion)completion(pkError(5,@"The plug-in is inactive"));return;}id<MinePKBroker>broker=[c mineRemoteObjectProxyForService:pkBrokerSlot interface:pkBrokerInterface() synchronous:NO errorHandler:^(NSError*e){if(completion)completion(e);}];[broker cancelRequest:identifier reply:^(NSError*e){if(completion)completion(e);}];[c release];}
- (void)dealloc{[_connection invalidate];[_connection release];[_principal release];[_host release];[_bundle release];[_attributes release];[_info release];[_identifier release];if(_queue)dispatch_release(_queue);pthread_cond_destroy(&_changed);pthread_mutex_destroy(&_mutex);[super dealloc];}
@end
static void addContainer(NSMutableArray*containers,NSMutableSet*seen,NSBundle*b){NSString*path=b.bundlePath;if(!path||[seen containsObject:path])return;[seen addObject:path];[containers addObject:b];}
static NSArray *pluginBundles(void){NSMutableArray*containers=[NSMutableArray array];NSMutableSet*seen=[NSMutableSet set];addContainer(containers,seen,NSBundle.mainBundle);for(NSBundle*b in NSBundle.allFrameworks)addContainer(containers,seen,b);for(NSBundle*b in NSBundle.allBundles)addContainer(containers,seen,b);NSMutableArray*plugins=[NSMutableArray array];NSFileManager*fs=NSFileManager.defaultManager;NSMutableSet*paths=[NSMutableSet set];for(NSBundle*container in containers){for(NSString*directory in @[[container.bundlePath stringByAppendingPathComponent:@"Contents/PlugIns"],[container.bundlePath stringByAppendingPathComponent:@"PlugIns"]])for(NSString*entry in[fs contentsOfDirectoryAtPath:directory error:NULL]){NSString*ext=entry.pathExtension.lowercaseString;if(![ext isEqual:@"appex"]&&![ext isEqual:@"pluginkit"])continue;NSString*path=[directory stringByAppendingPathComponent:entry];if([paths containsObject:path])continue;[paths addObject:path];NSBundle*b=[NSBundle bundleWithPath:path];if(b)[plugins addObject:b];}}return plugins;}
static NSDictionary *bundleAttributes(NSBundle*b,NSError**error){NSDictionary*info=mineExtensionInfo(b,error);if(!info)return nil;NSDictionary*legacy=info[@"PlugInKit"],*extension=info[@"NSExtension"];NSMutableDictionary*attributes=[NSMutableDictionary dictionary];NSString*point=nil;
 if([extension isKindOfClass:NSDictionary.class]){id values=extension[@"NSExtensionAttributes"];if(values&&![values isKindOfClass:NSDictionary.class]){if(error)*error=pkError(1,@"Malformed extension attributes");return nil;}if(values)[attributes addEntriesFromDictionary:values];point=extension[@"NSExtensionPointIdentifier"];}
 else if([legacy isKindOfClass:NSDictionary.class]){id values=legacy[@"Attributes"];if(values&&![values isKindOfClass:NSDictionary.class]){if(error)*error=pkError(1,@"Malformed legacy plug-in attributes");return nil;}if(values)[attributes addEntriesFromDictionary:values];point=attributes[@"com.apple.protocol"];}
 else {if(error)*error=pkError(1,@"A candidate plug-in has no extension metadata");return nil;}
 if(!b.bundleIdentifier.length||![info[@"CFBundlePackageType"]isEqual:@"XPC!"]||![point isKindOfClass:NSString.class]||!point.length){if(error)*error=pkError(1,@"A candidate plug-in has no valid package identity or extension point");return nil;}if(!attributes[PKProtocolAttribute])attributes[PKProtocolAttribute]=point;attributes[@"CFBundleIdentifier"]=b.bundleIdentifier;return[[attributes copy]autorelease];}
@implementation PKHost {dispatch_queue_t _queue;}
+ (instancetype)defaultHost{static PKHost*host;@synchronized(self){if(!host)host=[self new];}return host;}
- (instancetype)init{if((self=[super init]))_queue=dispatch_queue_create("org.mine.plugin.discovery",NULL);return self;}
- (void)discoverPlugInsForAttributes:(NSDictionary *)query flags:(NSUInteger)flags found:(void(^)(NSSet *,NSError *))found{if(!found)@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"Discovery requires a completion" userInfo:nil];NSDictionary*criteria=[query copy];dispatch_async(_queue,^{@autoreleasepool{NSError*error=nil;NSMutableSet*matches=[NSMutableSet set];NSMutableDictionary*identities=[NSMutableDictionary dictionary];if(flags)error=pkError(6,@"These discovery flags require an unimplemented system registry policy");else if(criteria&&![criteria isKindOfClass:NSDictionary.class])error=pkError(1,@"Discovery attributes must be a dictionary");else{for(id key in criteria)if(![key isKindOfClass:NSString.class]){error=pkError(1,@"Discovery keys must be strings");break;}if(!error)for(NSBundle*b in pluginBundles()){NSDictionary*attributes=bundleAttributes(b,&error);if(!attributes)break;NSString*prior=identities[b.bundleIdentifier];if(prior&&![prior isEqual:b.bundlePath]){error=pkError(7,@"Embedded plug-in identifiers are ambiguous");break;}identities[b.bundleIdentifier]=b.bundlePath;BOOL matched=YES;for(NSString*key in criteria)if(![attributes[key]isEqual:criteria[key]]){matched=NO;break;}if(matched)[matches addObject:[[[MinePKPlugIn alloc]initWithBundle:b attributes:attributes]autorelease]];}}found(error?nil:[[matches copy]autorelease],error);}[criteria release];});}
- (void)dealloc{if(_queue)dispatch_release(_queue);[super dealloc];}
@end
