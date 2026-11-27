/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <mine/distributed_abi.h>

NSDistributedNotificationCenterType const NSLocalNotificationCenterType =
    @"NSLocalNotificationCenterType";
@interface MineDistributedObserver : NSObject {
  @public
    NSString *name, *sender;
    __weak id token;
    NSNotificationSuspensionBehavior behavior;
    NSNotificationCenter *delivery;
    BOOL active;
}
@end
@implementation MineDistributedObserver
- (instancetype)init {
    if ((self = [super init])) {
        delivery = [NSNotificationCenter new];
        active = YES;
    }
    return self;
}
- (void)dealloc {
    [delivery release];
    [name release];
    [sender release];
    [super dealloc];
}
@end
@interface MineDistributedWork : NSObject
@property(retain) MineDistributedObserver *registration;
@property(retain) NSNotification *note;
@end
@implementation MineDistributedWork
- (void)dealloc {
    [_registration release];
    [_note release];
    [super dealloc];
}
@end
static BOOL same(id a, id b) {
    return a == b || [a isEqual:b];
}
static BOOL matches(MineDistributedObserver *r, NSNotification *n) {
    return (!r->name || [r->name isEqual:n.name]) && (!r->sender || [r->sender isEqual:n.object]);
}
static NSString *sessionName(void) {
    return NSProcessInfo.processInfo.environment[@"XDG_SESSION_ID"] ?: @"";
}
static NSDistributedNotificationCenter *defaultCenter;
static BOOL applicationSuspended;

@interface NSDistributedNotificationCenter ()
- (instancetype)initWithMineSuspension:(BOOL)suspended;
@end

void mineSetDistributedNotificationApplicationSuspended(BOOL suspended) {
    NSDistributedNotificationCenter *center;
    @synchronized(NSDistributedNotificationCenter.class) {
        applicationSuspended = suspended;
        center = defaultCenter;
    }
    [center setSuspended:suspended];
}

@implementation NSDistributedNotificationCenter {
    NSMutableArray *_registrations, *_pending;
    BOOL _paused;
    uintptr_t _endpoint;
    dispatch_source_t _input;
    NSString *_session;
}
+ (NSDistributedNotificationCenter *)defaultCenter {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      @synchronized(NSDistributedNotificationCenter.class) {
          defaultCenter = [[NSDistributedNotificationCenter alloc] initWithMineSuspension:applicationSuspended];
      }
    });
    return defaultCenter;
}
+ (NSDistributedNotificationCenter *)notificationCenterForType:
    (NSDistributedNotificationCenterType)type {
    return [type isEqual:NSLocalNotificationCenterType] ? self.defaultCenter : nil;
}
- (instancetype)init {
    return [self initWithMineSuspension:NO];
}
- (instancetype)initWithMineSuspension:(BOOL)suspended {
    if ((self = [super init])) {
        _paused = suspended;
        _endpoint = mine_distributed_open();
        if (!_endpoint) {
            [self release];
            return nil;
        }
        _registrations = [NSMutableArray new];
        _pending = [NSMutableArray new];
        _session = [sessionName() copy];
        _input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, mine_distributed_fd(_endpoint),
                                        0, dispatch_get_main_queue());
        if (!_input) {
            [self release];
            return nil;
        }
        __weak NSDistributedNotificationCenter *weakSelf = self;
        uintptr_t endpoint = _endpoint;
        dispatch_source_set_event_handler(_input, ^{
          @autoreleasepool {
              [weakSelf mineDrain];
          }
        });
        dispatch_source_set_cancel_handler(_input, ^{
          mine_distributed_close(endpoint);
        });
        dispatch_resume(_input);
    }
    return self;
}
- (MineDistributedObserver *)mineRegistration:(NSString *)name
                                       sender:(id)sender
                                     behavior:(NSNotificationSuspensionBehavior)b {
    if ((sender && ![sender isKindOfClass:NSString.class]) ||
        (name && ![name isKindOfClass:NSString.class]) || b < 1 || b > 4)
        mineRaise(NSInvalidArgumentException, @"Invalid distributed notification registration");
    MineDistributedObserver *r = [[[MineDistributedObserver alloc] init] autorelease];
    r->name = [name copy];
    r->sender = [sender copy];
    r->behavior = b;
    return r;
}
- (void)addObserver:(id)o selector:(SEL)s name:(NSString *)name object:(id)sender {
    [self addObserver:o
                  selector:s
                      name:name
                    object:sender
        suspensionBehavior:NSNotificationSuspensionBehaviorCoalesce];
}
- (void)addObserver:(id)o
              selector:(SEL)s
                  name:(NSString *)name
                object:(NSString *)sender
    suspensionBehavior:(NSNotificationSuspensionBehavior)b {
    MineDistributedObserver *r = [self mineRegistration:name sender:sender behavior:b];
    r->token = o;
    [r->delivery addObserver:o selector:s name:nil object:nil];
    @synchronized(self) {
        [_registrations addObject:r];
    }
}
- (id<NSObject>)addObserverForName:(NSString *)name
                            object:(id)sender
                             queue:(NSOperationQueue *)queue
                        usingBlock:(void (^)(NSNotification *))handler {
    MineDistributedObserver *r = [self mineRegistration:name
                                                 sender:sender
                                               behavior:NSNotificationSuspensionBehaviorCoalesce];
    id token = [r->delivery addObserverForName:nil object:nil queue:queue usingBlock:handler];
    r->token = token;
    @synchronized(self) {
        [_registrations addObject:r];
    }
    return token;
}
- (void)removeObserver:(id)o name:(NSString *)name object:(id)sender {
    if (!o)
        return;
    @synchronized(self) {
        for (MineDistributedObserver *r in [[_registrations copy] autorelease]) {
            if (r->token != o || (name && !same(name, r->name)) ||
                (sender && !same(sender, r->sender)))
                continue;
            r->active = NO;
            [r->delivery removeObserver:o];
            [_registrations removeObjectIdenticalTo:r];
            for (NSUInteger i = _pending.count; i > 0; i--) {
                MineDistributedWork *w = _pending[i - 1];
                if (w.registration == r)
                    [_pending removeObjectAtIndex:i - 1];
            }
        }
    }
}
- (BOOL)isSuspended {
    @synchronized(self) {
        return _paused;
    }
}
- (BOOL)suspended {
    return self.isSuspended;
}
- (void)mineDeliver:(NSArray *)batch {
    for (MineDistributedWork *w in batch) {
        MineDistributedObserver *r = w.registration;
        @synchronized(self) {
            if (!r->active || !r->token)
                continue;
        }
        [r->delivery postNotification:w.note];
    }
}
- (void)setSuspended:(BOOL)p {
    NSArray *batch = nil;
    @synchronized(self) {
        _paused = p;
        if (!p && _pending.count) {
            batch = [[_pending copy] autorelease];
            [_pending removeAllObjects];
        }
    }
    if (batch) {
        if (NSThread.isMainThread)
            [self mineDeliver:batch];
        else
            [NSRunLoop.mainRunLoop performBlock:^{
              [self mineDeliver:batch];
            }];
    }
}
- (void)mineReceived:(NSNotification *)note immediate:(BOOL)immediate {
    NSMutableArray *batch = [NSMutableArray array];
    @synchronized(self) {
        for (MineDistributedObserver *r in [[_registrations copy] autorelease]) {
            if (!r->token) {
                r->active = NO;
                [_registrations removeObjectIdenticalTo:r];
                continue;
            }
            if (_paused && r->behavior == NSNotificationSuspensionBehaviorDeliverImmediately &&
                matches(r, note))
                immediate = YES;
        }
        if (immediate) {
            [batch addObjectsFromArray:_pending];
            [_pending removeAllObjects];
        }
        for (MineDistributedObserver *r in _registrations) {
            if (!matches(r, note))
                continue;
            if (_paused && !immediate && r->behavior == NSNotificationSuspensionBehaviorDrop)
                continue;
            MineDistributedWork *w = [[[MineDistributedWork alloc] init] autorelease];
            w.registration = r;
            w.note = note;
            if (!_paused || immediate) {
                [batch addObject:w];
                continue;
            }
            if (r->behavior == NSNotificationSuspensionBehaviorCoalesce) {
                for (NSUInteger i = _pending.count; i > 0; i--) {
                    MineDistributedWork *prior = _pending[i - 1];
                    if (prior.registration == r && same(prior.note.name, note.name) &&
                        same(prior.note.object, note.object)) {
                        [_pending removeObjectAtIndex:i - 1];
                        break;
                    }
                }
            }
            [_pending addObject:w];
            if (_pending.count >= 1024) {
                [batch addObjectsFromArray:_pending];
                [_pending removeAllObjects];
            }
        }
    }
    [self mineDeliver:batch];
}
- (void)mineDrain {
    NSMutableData *packet = [NSMutableData dataWithLength:MINE_DISTRIBUTED_PACKET_MAX];
    void *bytes = packet.mutableBytes;
    for (unsigned i = 0; i < 64; i++) {
        @autoreleasepool {
            int n = mine_distributed_receive(_endpoint, bytes, MINE_DISTRIBUTED_PACKET_MAX);
            if (n < 0)
                break;
            if (!n)
                continue;
            NSData *payload = [NSData dataWithBytesNoCopy:bytes length:n freeWhenDone:NO];
            NSDictionary *envelope = [NSPropertyListSerialization propertyListWithData:payload
                                                                               options:0
                                                                                format:NULL
                                                                                 error:NULL];
            if (![envelope isKindOfClass:NSDictionary.class])
                continue;
            NSString *name = envelope[@"name"], *sender = envelope[@"sender"],
                     *session = envelope[@"session"];
            NSDictionary *info = envelope[@"info"];
            NSNumber *flags = envelope[@"flags"];
            if (![name isKindOfClass:NSString.class] || ![session isKindOfClass:NSString.class] ||
                ![flags isKindOfClass:NSNumber.class] ||
                (sender && ![sender isKindOfClass:NSString.class]) ||
                (info && ![info isKindOfClass:NSDictionary.class]))
                continue;
            NSUInteger options = flags.unsignedIntegerValue;
            if (!(options & NSDistributedNotificationPostToAllSessions) &&
                ![_session isEqual:session])
                continue;
            [self mineReceived:[NSNotification notificationWithName:name
                                                             object:sender
                                                           userInfo:info]
                     immediate:(options & NSDistributedNotificationDeliverImmediately) != 0];
        }
    }
}
- (void)postNotification:(NSNotification *)n {
    [self postNotificationName:n.name object:n.object userInfo:n.userInfo options:0];
}
- (void)postNotificationName:(NSString *)name
                      object:(NSString *)sender
                    userInfo:(NSDictionary *)info
          deliverImmediately:(BOOL)b {
    [self postNotificationName:name
                        object:sender
                      userInfo:info
                       options:b ? NSDistributedNotificationDeliverImmediately : 0];
}
- (void)postNotificationName:(NSString *)name
                      object:(NSString *)sender
                    userInfo:(NSDictionary *)info
                     options:(NSDistributedNotificationOptions)opts {
    if (![name isKindOfClass:NSString.class] ||
        (sender && ![sender isKindOfClass:NSString.class]) ||
        (info && ![info isKindOfClass:NSDictionary.class]))
        mineRaise(
            NSInvalidArgumentException,
            @"Distributed notifications require a name, string sender and property-list user info");
    NSMutableDictionary *envelope = [NSMutableDictionary
        dictionaryWithDictionary:@{@"name" : name, @"session" : _session, @"flags" : @(opts)}];
    if (sender)
        envelope[@"sender"] = sender;
    if (info)
        envelope[@"info"] = info;
    NSData *wire = [NSPropertyListSerialization dataWithPropertyList:envelope
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:NULL];
    if (!wire || wire.length > MINE_DISTRIBUTED_PACKET_MAX)
        mineRaise(NSInvalidArgumentException, @"Invalid or oversized distributed notification");
    if (mine_distributed_send(_endpoint, wire.bytes, wire.length) < 0)
        mineRaise(NSInternalInconsistencyException,
                  @"Distributed notification endpoint unavailable");
}
- (void)dealloc {
    if (_input) {
        dispatch_source_cancel(_input);
        dispatch_release(_input);
    } else if (_endpoint)
        mine_distributed_close(_endpoint);
    [_session release];
    [_registrations release];
    [_pending release];
    [super dealloc];
}
@end
