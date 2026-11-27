/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#include <Block.h>
#import <Foundation/NSNotification.h>
#import <Foundation/NSMapTable.h>
#import <Foundation/NSNull.h>
#import <Foundation/NSOperation.h>
#import <objc/message.h>
#include <pthread.h>

@implementation NSNotification
@synthesize name = _name, object = _object, userInfo = _userInfo;
+ (instancetype)notificationWithName:(NSString *)name object:(id)sender {
    return [self notificationWithName:name object:sender userInfo:nil];
}
+ (instancetype)notificationWithName:(NSString *)name
                              object:(id)sender
                            userInfo:(NSDictionary *)info {
    return [[[self alloc] initWithName:name object:sender userInfo:info] autorelease];
}
- (instancetype)initWithName:(NSString *)name object:(id)sender userInfo:(NSDictionary *)info {
    if (!name) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Notification needs a name");
    }
    if ((self = [super init])) {
        _name = [name copy];
        _object = [sender retain];
        _userInfo = [info copy];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (void)dealloc {
    [_name release];
    [_object release];
    [_userInfo release];
    [super dealloc];
}
@end

@interface MineObservation : NSObject {
  @public
    __weak id observer, sender;
    BOOL filtersSender, active;
    SEL selector;
    NSString *name;
    uint64_t order;
    NSOperationQueue *queue;
    void (^handler)(NSNotification *);
}
@end
@implementation MineObservation
- (void)dealloc {
    [name release];
    [queue release];
    if (handler)
        Block_release(handler);
    [super dealloc];
}
@end

static NSNotificationCenter *defaultCenter;
extern id objc_loadWeakRetained(id *location);
static id retainedObserver(MineObservation *entry) {
    return objc_loadWeakRetained((id *)(void *)&entry->observer);
}
static pthread_once_t centerOnce = PTHREAD_ONCE_INIT;
static void createCenter(void) {
    defaultCenter = [NSNotificationCenter new];
}
@implementation NSNotificationCenter {
    NSMapTable *_entriesByName;
    uint64_t _nextOrder;
}
+ (NSNotificationCenter *)defaultCenter {
    pthread_once(&centerOnce, createCenter);
    return defaultCenter;
}
- (instancetype)init {
    if ((self = [super init]))
        _entriesByName = [NSMapTable new];
    return self;
}
- (MineObservation *)mineEntryForName:(NSString *)name sender:(id)sender {
    MineObservation *entry = [[MineObservation new] autorelease];
    entry->name = [name copy];
    entry->sender = sender;
    entry->filtersSender = sender != nil;
    entry->active = YES;
    return entry;
}
- (void)mineRegisterEntry:(MineObservation *)entry {
    @synchronized(self) {
        id key = entry->name ?: (id)NSNull.null;
        NSMutableArray *entries = [_entriesByName objectForKey:key];
        if (!entries) {
            entries = [NSMutableArray array];
            [_entriesByName setObject:entries forKey:key];
        }
        entry->order = _nextOrder++;
        [entries addObject:entry];
    }
}
- (void)addObserver:(id)observer selector:(SEL)selector name:(NSString *)name object:(id)sender {
    if (!observer || !selector)
        mineRaise(NSInvalidArgumentException, @"Notification observer requires a selector");
    MineObservation *entry = [self mineEntryForName:name sender:sender];
    entry->selector = selector;
    entry->observer = observer;
    [self mineRegisterEntry:entry];
}
- (id<NSObject>)addObserverForName:(NSString *)name
                            object:(id)sender
                             queue:(NSOperationQueue *)queue
                        usingBlock:(void (^)(NSNotification *))block {
    if (!block)
        mineRaise(NSInvalidArgumentException, @"Missing notification handler");
    MineObservation *entry = [self mineEntryForName:name sender:sender];
    entry->handler = Block_copy(block);
    entry->queue = [queue retain];
    [self mineRegisterEntry:entry];
    return entry;
}
- (void)removeObserver:(id)observer {
    [self removeObserver:observer name:nil object:nil];
}
- (void)removeObserver:(id)observer name:(NSString *)name object:(id)sender {
    NSMutableArray *removed = [[NSMutableArray alloc] init];
    @try {
        @synchronized(self) {
            NSArray *keys = name ? @[name] : _entriesByName.keyEnumerator.allObjects;
            for (id key in keys) {
                NSMutableArray *entries = [_entriesByName objectForKey:key];
                for (NSUInteger i = entries.count; i; i--) {
                    MineObservation *entry = [entries objectAtIndex:i - 1];
                    if (observer && observer != entry) {
                        id registered = retainedObserver(entry);
                        BOOL matches = registered == observer;
                        [registered release];
                        if (!matches)
                            continue;
                    }
                    if (sender && (!entry->filtersSender || sender != entry->sender))
                        continue;
                    [removed addObject:entry];
                    entry->active = NO;
                    [entries removeObjectAtIndex:i - 1];
                }
                if (!entries.count) [_entriesByName removeObjectForKey:key];
            }
        }
    } @finally {
        [removed release];
    }
}
- (void)postNotificationName:(NSString *)name object:(id)sender {
    [self postNotificationName:name object:sender userInfo:nil];
}
- (void)postNotificationName:(NSString *)name object:(id)sender userInfo:(NSDictionary *)info {
    [self postNotification:[NSNotification notificationWithName:name object:sender userInfo:info]];
}
- (void)postNotification:(NSNotification *)note {
    if (!note)
        mineRaise(NSInvalidArgumentException, @"Missing notification");
    NSString *name = note.name;
    id sender = note.object;
    NSArray *named, *wildcards;
    @synchronized(self) {
        named = name ? [[_entriesByName objectForKey:name] copy] : nil;
        wildcards = [[_entriesByName objectForKey:NSNull.null] copy];
    }
    @try {
        NSUInteger i = 0, j = 0, namedCount = named.count, wildcardCount = wildcards.count;
        while (i < namedCount || j < wildcardCount) {
            MineObservation *exact = i < namedCount ? named[i] : nil;
            MineObservation *any = j < wildcardCount ? wildcards[j] : nil;
            BOOL useExact = exact && (!any || exact->order < any->order);
            MineObservation *entry = useExact ? exact : any;
            if (useExact) ++i; else ++j;
            id observer = nil;
            BOOL expired = NO;
            @synchronized(self) {
                if (!entry->active)
                    continue;
                if (entry->filtersSender && !entry->sender)
                    expired = YES;
                else if (entry->filtersSender && entry->sender != sender)
                    continue;
                if (entry->selector) {
                    observer = retainedObserver(entry);
                    if (!observer)
                        expired = YES;
                }
            }
            @try {
                if (expired) {
                    [self removeObserver:entry];
                    continue;
                }
                if (observer) {
                    ((void (*)(id, SEL, id))objc_msgSend)(observer, entry->selector, note);
                    continue;
                }
                if (!entry->queue || entry->queue == [NSOperationQueue currentQueue])
                    entry->handler(note);
                else {
                    NSBlockOperation *work = [NSBlockOperation blockOperationWithBlock:^{
                      entry->handler(note);
                    }];
                    [entry->queue addOperation:work];
                    [work waitUntilFinished];
                }
            } @finally {
                [observer release];
            }
        }
    } @finally {
        [named release];
        [wildcards release];
    }
}
- (void)dealloc {
    [_entriesByName release];
    [super dealloc];
}
@end
