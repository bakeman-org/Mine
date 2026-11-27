/* SPDX-License-Identifier: MIT */
#import <CryptoTokenKit/TKTokenWatcher.h>
#include <Block.h>
#include <dispatch/dispatch.h>
#include <mine/token_watcher.h>
#include <stdlib.h>
#include <string.h>
typedef void (^TokenHandler)(NSString *);
static NSArray *tokenList(void) {
    unsigned size=1024;
    for (;;) {
        char *data=malloc(size);if(!data)return nil;
        int n=mine_token_snapshot(data,size);
        if(n<=0){free(data);return nil;}
        if ((unsigned)n>size){free(data);size=n;continue;}
        NSMutableArray *list=[NSMutableArray array];
        for (const char *s=data;*s;s+=strlen(s)+1) {
            NSString *name=[NSString stringWithUTF8String:s];if(name)[list addObject:name];
        }
        free(data);return list;
    }
}
@interface MineTokenHandler : NSObject {@public TokenHandler callback;}
@end
@implementation MineTokenHandler
- (void)dealloc {if (callback)Block_release(callback);[super dealloc];}
@end
@implementation TKTokenWatcher {
    NSArray *_known;TokenHandler _insert;NSMutableDictionary *_remove;dispatch_source_t _timer;NSUInteger _observers;
}
- (instancetype)init {return [self initWithInsertionHandler:nil];}
- (instancetype)initWithInsertionHandler:(TokenHandler)handler {
    if ((self=[super init])) {
        _known=[tokenList() copy];_remove=[NSMutableDictionary new];[self setInsertionHandler:handler];
    }
    return self;
}
- (NSArray *)tokenIDs {
    @synchronized(self) {
        if (!_timer) {
            NSArray *current=tokenList();
            if (current) {[_known release];_known=[current copy];}
        }
        return [[(_known ?: @[]) retain] autorelease];
    }
}
- (void)updateTimer {
    if (!_insert && !_remove.count && !_observers) {
        if (_timer){dispatch_source_cancel(_timer);dispatch_release(_timer);_timer=NULL;}
        return;
    }
    if (_timer) return;
    _timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_global_queue(0,0));if (!_timer)return;
    __weak TKTokenWatcher *owner=self;
    dispatch_source_set_event_handler(_timer,^{@autoreleasepool {[owner refresh];}});
    dispatch_source_set_timer(_timer,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),NSEC_PER_SEC,NSEC_PER_SEC/4);
    dispatch_resume(_timer);
}
- (void)setInsertionHandler:(TokenHandler)handler {
    [self refresh];
    NSArray *registered=nil;
    TokenHandler notify=NULL;
    @synchronized(self) {
        TokenHandler replacement=handler ? Block_copy(handler) : NULL;
        if (_insert) Block_release(_insert);
        _insert=replacement;
        if (_insert) {notify=Block_copy(_insert);registered=[_known copy];}
        [self updateTimer];
    }
    for (NSString *name in registered) notify(name);
    [registered release];
    if (notify) Block_release(notify);
}
- (void)addRemovalHandler:(TokenHandler)handler forTokenID:(NSString *)name {
    if (!name) return;
    [self refresh];
    BOOL missing=NO;
    @synchronized(self) {
        if (!handler) [_remove removeObjectForKey:name];
        else if (![_known containsObject:name]) missing=YES;
        else {
            MineTokenHandler *box=[[[MineTokenHandler alloc] init] autorelease];box->callback=Block_copy(handler);_remove[name]=box;
        }
        [self updateTimer];
    }
    if (missing) handler(name);
}
- (void)addObserver:(NSObject *)observer forKeyPath:(NSString *)path options:(NSUInteger)options context:(void *)context {
    [super addObserver:observer forKeyPath:path options:options context:context];
    if ([path isEqual:@"tokenIDs"]) @synchronized(self) {_observers++;[self updateTimer];}
}
- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)path {
    [super removeObserver:observer forKeyPath:path];
    if ([path isEqual:@"tokenIDs"]) @synchronized(self) {if (_observers) _observers--;[self updateTimer];}
}
- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)path context:(void *)context {
    [super removeObserver:observer forKeyPath:path context:context];
    if ([path isEqual:@"tokenIDs"]) @synchronized(self) {if (_observers) _observers--;[self updateTimer];}
}
- (void)refresh {
    NSArray *current=tokenList();if (!current)return;
    NSMutableDictionary *removed=[NSMutableDictionary dictionary];NSMutableArray *inserted=[NSMutableArray array];
    TokenHandler insert=NULL;
    @synchronized(self) {
        if ([_known isEqual:current])return;
        if (_insert) {insert=Block_copy(_insert);for(NSString *name in current) if(![_known containsObject:name])[inserted addObject:name];}
        for(NSString *name in _known) if (![current containsObject:name] && _remove[name]) {
            removed[name]=_remove[name];[_remove removeObjectForKey:name];
        }
        [self willChangeValueForKey:@"tokenIDs"];
        [_known release];_known=[current copy];
        [self didChangeValueForKey:@"tokenIDs"];
        [self updateTimer];
    }
    if(insert){for(NSString *name in inserted)insert(name);Block_release(insert);}
    for(NSString *name in removed){MineTokenHandler *box=removed[name];box->callback(name);}
}
- (void)dealloc {if(_timer){dispatch_source_cancel(_timer);dispatch_release(_timer);}if(_insert)Block_release(_insert);
    [_known release];[_remove release];[super dealloc];}
@end
