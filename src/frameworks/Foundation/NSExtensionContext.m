/* SPDX-License-Identifier: MIT -- terminal request ownership connected to a real Mine host callback. */
#import <Foundation/Foundation.h>
#import <mine/extension_context.h>
#include <Block.h>
#include <pthread.h>
#include "XPCDispatch.h"
@implementation NSExtensionContext {
 NSArray *_items; NSUUID *_identifier; void(^_completion)(NSArray *,NSError *); pthread_mutex_t _mutex; BOOL _terminal;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init { return [self initWithInputItems:@[]]; }
- (instancetype)initWithInputItems:(NSArray *)items { return [self initWithInputItems:items contextUUID:NSUUID.UUID]; }
- (instancetype)initWithInputItems:(NSArray *)items contextUUID:(NSUUID *)identifier { return [self mineInitWithInputItems:items identifier:identifier completion:nil]; }
- (instancetype)mineInitWithInputItems:(NSArray *)items identifier:(NSUUID *)identifier completion:(void(^)(NSArray *,NSError *))completion {
 if(!(self=[super init]))return nil;
 pthread_mutex_init(&_mutex,NULL);
 if(items&&![items isKindOfClass:NSArray.class]){[self release];@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"Extension input items must be an array" userInfo:nil];}
 _items=[(items?:@[])copy];_identifier=[(identifier?:NSUUID.UUID)copy];if(completion)_completion=Block_copy(completion);return self;
}
- (NSArray *)inputItems { return _items; }
- (NSUUID *)mineRequestIdentifier { return _identifier; }
- (NSUUID *)_UUID { return _identifier; }
- (void)mineFinish:(NSArray *)items error:(NSError *)error {
 if(items&&![items isKindOfClass:NSArray.class])@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"Extension result items must be an array" userInfo:nil];
 pthread_mutex_lock(&_mutex);BOOL terminal=_terminal;BOOL attached=_completion!=nil;id callback=nil;if(!terminal&&attached){_terminal=YES;callback=_completion;_completion=nil;}pthread_mutex_unlock(&_mutex);
 if(terminal)@throw[NSException exceptionWithName:NSInternalInconsistencyException reason:@"The extension request has already terminated" userInfo:nil];
 if(!attached)@throw[NSException exceptionWithName:NSInternalInconsistencyException reason:@"This decoded or standalone context has no active host request" userInfo:nil];
 @try{((void(^)(NSArray *,NSError *))callback)(items,error);}@finally{Block_release(callback);}
}
- (void)completeRequestReturningItems:(NSArray *)items completionHandler:(void(^)(BOOL))completion { [self mineFinish:items?:@[] error:nil];if(completion){dispatch_queue_t queue=dispatch_queue_create("org.mine.extension.completion",NULL);dispatch_async(queue,^{completion(NO);});dispatch_release(queue);} }
- (void)completeRequestReturningItems:(NSArray *)items { [self completeRequestReturningItems:items completionHandler:nil]; }
- (void)cancelRequestWithError:(NSError *)error { if(![error isKindOfClass:NSError.class])@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"Extension cancellation requires an NSError" userInfo:nil];[self mineFinish:nil error:error]; }
- (void)mineDisconnectWithError:(NSError *)error { pthread_mutex_lock(&_mutex);BOOL terminal=_terminal;pthread_mutex_unlock(&_mutex);if(!terminal)@try{[self mineFinish:nil error:error];}@catch(NSException *e){(void)e;} }
- (void)openURL:(NSURL *)url completionHandler:(void(^)(BOOL))completion { (void)url;(void)completion;@throw[NSException exceptionWithName:NSInternalInconsistencyException reason:@"Extension URL opening requires an implemented host URL policy" userInfo:nil]; }
- (id)copyWithZone:(NSZone *)zone { return [[[self class]allocWithZone:zone]initWithInputItems:_items contextUUID:_identifier]; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_items forKey:@"inputItems"];[coder encodeObject:_identifier forKey:@"identifier"]; }
- (instancetype)initWithCoder:(NSCoder *)coder { NSArray *items=[coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class,NSExtensionItem.class,NSDictionary.class,NSString.class,NSNumber.class,NSData.class,NSDate.class,NSURL.class,NSNull.class,nil] forKey:@"inputItems"];return[self initWithInputItems:items contextUUID:[coder decodeObjectOfClass:NSUUID.class forKey:@"identifier"]]; }
- (void)dealloc { if(_completion)Block_release(_completion);[_items release];[_identifier release];pthread_mutex_destroy(&_mutex);[super dealloc]; }
@end
