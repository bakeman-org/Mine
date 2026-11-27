/* SPDX-License-Identifier: MIT -- original opt-in process-local event capture. */
#import <CoreAnalytics/CoreAnalytics.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

enum { QueueCapacity=64, MaxEventName=192, MaxPayloadCost=16*1024, MaxDepth=8, NodeCost=32 };
static pthread_mutex_t queueLock=PTHREAD_MUTEX_INITIALIZER;
static NSDictionary *events[QueueCapacity];
static NSUInteger first, count;

static BOOL consume(NSUInteger *budget, NSUInteger amount) {
    if (amount>*budget) return NO;
    *budget-=amount;
    return YES;
}

// Copy only supported value types and bound work before allocating containers.
// Node cost accounts for small values and protects against deeply branched payloads.
static id snapshot(id value, NSUInteger *budget, unsigned depth) {
    if (!value || depth>MaxDepth || !consume(budget,NodeCost)) return nil;
    if ([value isKindOfClass:NSString.class]) {
        NSUInteger length=[value length];
        if (length>*budget/2 || !consume(budget,2*length)) return nil;
        return [[value copy] autorelease];
    }
    if ([value isKindOfClass:NSData.class]) {
        if (!consume(budget,[value length])) return nil;
        return [[value copy] autorelease];
    }
    if ([value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSDate.class])
        return [[value copy] autorelease];
    if (value==NSNull.null) return value;
    if ([value isKindOfClass:NSArray.class]) {
        NSArray *source=value;
        if (source.count>*budget/NodeCost) return nil;
        NSMutableArray *result=[NSMutableArray arrayWithCapacity:source.count];
        for (id child in source) {
            id frozen=snapshot(child,budget,depth+1);
            if (!frozen) return nil;
            [result addObject:frozen];
        }
        return [[result copy] autorelease];
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        NSDictionary *source=value;
        if (source.count>*budget/(2*NodeCost)) return nil;
        NSMutableDictionary *result=[NSMutableDictionary dictionaryWithCapacity:source.count];
        for (id key in source) {
            if (![key isKindOfClass:NSString.class]) return nil;
            NSString *name=snapshot(key,budget,depth+1);
            id child=snapshot([source objectForKey:key],budget,depth+1);
            if (!name || !child) return nil;
            [result setObject:child forKey:name];
        }
        return [[result copy] autorelease];
    }
    return nil;
}

void AnalyticsSendEventLazy(NSString *name, AnalyticsEventBuilder builder) {
    const char *enabled=getenv("MINE_COREANALYTICS_LOCAL");
    if (!enabled || strcmp(enabled,"1") || !builder) return;
    @autoreleasepool {
        NSDictionary *event=nil;
        @try {
            if (![name isKindOfClass:NSString.class] || !name.length || name.length>MaxEventName) return;
            NSString *label=[[name copy] autorelease];
            NSDictionary *value=builder();
            if (![value isKindOfClass:NSDictionary.class]) return;
            NSUInteger budget=MaxPayloadCost;
            NSDictionary *frozen=snapshot(value,&budget,0);
            if (!frozen) return;
            event=[[NSDictionary alloc] initWithObjectsAndKeys:label,@"name",frozen,@"payload",nil];
        } @catch (NSException *exception) { return; }

        NSDictionary *expired=nil;
        pthread_mutex_lock(&queueLock);
        if (count==QueueCapacity) {
            expired=events[first];
            events[first]=event;
            first=(first+1)%QueueCapacity;
        } else {
            events[(first+count)%QueueCapacity]=event;
            count++;
        }
        pthread_mutex_unlock(&queueLock);
        [expired release];
    }
}

NSArray<NSDictionary *> *MineCoreAnalyticsCopyEvents(BOOL drain) {
    id ordered[QueueCapacity];
    pthread_mutex_lock(&queueLock);
    NSUInteger length=count;
    for (NSUInteger i=0;i<length;i++) {
        NSUInteger slot=(first+i)%QueueCapacity;
        ordered[i]=drain?events[slot]:[events[slot] retain];
        if(drain)events[slot]=nil;
    }
    if(drain){first=0;count=0;}
    pthread_mutex_unlock(&queueLock);
    NSArray *copy=[[NSArray alloc] initWithObjects:ordered count:length];
    for(NSUInteger i=0;i<length;i++)[ordered[i] release];
    return copy;
}
