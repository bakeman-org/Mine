/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <CoreServices/FSEvents.h>
#include <mine/fsevents_abi.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

@class MineFSEventStream;
@interface MineFSEventSchedule : NSObject {
  @public
    __weak MineFSEventStream *stream;
    CFRunLoopRef loop;
    CFStringRef mode;
    CFRunLoopSourceRef source;
    uint64_t signaledTicket;
    BOOL active;
}
@end

@interface MineFSEventStream : NSObject {
  @public
    NSArray *paths;
    FSEventStreamCallback callback;
    FSEventStreamContext context;
    FSEventStreamEventId lastEvent;
    FSEventStreamCreateFlags options;
    uint64_t latency;
    dispatch_queue_t target, delivery;
    dispatch_source_t input, timer;
    NSMutableArray<MineFSEventSchedule *> *schedules;
    void *watch;
    uint64_t generation;
    size_t nextRescan;
    BOOL waiting, delivering, invalid, rescan;
}
- (void)stop;
- (void)ready:(uint64_t)ticket;
- (void)signal:(uint64_t)ticket;
- (void)deliver:(uint64_t)ticket;
- (void)drain:(uint64_t)ticket;
@end

@implementation MineFSEventSchedule
- (void)dealloc { CFRelease(loop);CFRelease(mode);[super dealloc]; }
@end

static void performSchedule(void *context) {
    MineFSEventSchedule *schedule=context;
    MineFSEventStream *stream=[schedule->stream retain];
    if (!stream)return;
    uint64_t ticket;
    @synchronized(stream) { ticket=schedule->active ? schedule->signaledTicket : 0; }
    if (ticket)[stream deliver:ticket];
    [stream release];
}

static void removeSchedule(MineFSEventSchedule *schedule) {
    schedule->active=NO;
    CFRunLoopSourceInvalidate(schedule->source);
    CFRunLoopRemoveSource(schedule->loop,schedule->source,schedule->mode);
    CFRelease(schedule->source);schedule->source=NULL;
}

@implementation MineFSEventStream
- (void)stop {
    @synchronized(self) {
        if (!input) return;
        ++generation;
        watch = NULL;
        if (waiting) {
            dispatch_resume(input);
            waiting = NO;
        }
        dispatch_source_cancel(input);
        dispatch_source_cancel(timer);
        dispatch_release(input);
        dispatch_release(timer);
        input = timer = NULL;
    }
}
- (void)dealloc {
    [self stop];
    for (MineFSEventSchedule *schedule in schedules)removeSchedule(schedule);
    [schedules release];
    if (delivery) dispatch_release(delivery);
    if (target) dispatch_release(target);
    if (context.release) context.release(context.info);
    [paths release];
    [super dealloc];
}
- (void)ready:(uint64_t)ticket {
    @synchronized(self) {
        if (!watch || generation != ticket) return;
        if (!(options & kFSEventStreamCreateFlagNoDefer) && latency) {
            if (!waiting) {
                waiting = YES;
                dispatch_suspend(input);
                dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)latency),
                                          DISPATCH_TIME_FOREVER, latency / 10);
            }
            return;
        }
    }
    [self signal:ticket];
}
- (void)signal:(uint64_t)ticket {
    @synchronized(self) {
        if (!watch || generation!=ticket)return;
        if (schedules.count) {
            dispatch_source_set_timer(timer,DISPATCH_TIME_FOREVER,DISPATCH_TIME_FOREVER,0);
            if (!waiting) { dispatch_suspend(input);waiting=YES; }
            for (MineFSEventSchedule *schedule in schedules) {
                schedule->signaledTicket=ticket;
                CFRunLoopSourceSignal(schedule->source);
                CFRunLoopWakeUp(schedule->loop);
            }
            return;
        }
    }
    [self deliver:ticket];
}
- (void)deliver:(uint64_t)ticket {
    @synchronized(self) {
        if (!watch || generation != ticket || delivering) return;
        delivering = YES;
    }
    @try {
        [self drain:ticket];
    } @finally {
        @synchronized(self) {
            delivering = NO;
            if (watch && ticket != generation) {
                uint64_t updated = generation;
                __weak MineFSEventStream *owner = self;
                dispatch_async(delivery, ^{ [owner signal:updated]; });
            }
        }
    }
}
- (void)drain:(uint64_t)ticket {
    @autoreleasepool {
        enum { maxBatch = 128 };
        char *names[maxBatch];
        FSEventStreamEventFlags flags[maxBatch];
        FSEventStreamEventId ids[maxBatch];
        for (;;) {
            size_t count = 0;
            @synchronized(self) {
                if (!watch || generation != ticket) return;
                if (waiting) {
                    dispatch_source_set_timer(timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
                    dispatch_resume(input);
                    waiting = NO;
                }
                while (rescan && count < maxBatch) {
                    NSString *root = [paths objectAtIndex:nextRescan++];
                    rescan = nextRescan < paths.count;
                    const char *bytes = root.fileSystemRepresentation;
                    char *path = bytes ? strdup(bytes) : NULL;
                    if (!path) continue;
                    names[count] = path;
                    flags[count] = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped;
                    ids[count++] = mine_host_fsevents_id(1);
                }
                struct mine_fs_change event;
                while (count < maxBatch && mine_host_fsevents_read(watch, &event) > 0) {
                    if (count && strcmp(names[count - 1], event.path) == 0 && ids[count - 1] && event.id) {
                        flags[count - 1] |= event.flags;
                        ids[count - 1] = event.id;
                        continue;
                    }
                    char *path = strdup(event.path);
                    if (!path) {
                        nextRescan = 0;
                        rescan = YES;
                        break;
                    }
                    names[count] = path;
                    flags[count] = event.flags;
                    ids[count++] = event.id;
                }
                for (size_t i = 0; i < count; ++i)
                    if (ids[i] > lastEvent) lastEvent = ids[i];
            }
            if (!count) return;
            @try {
                void *eventPaths = names;
                if (options & kFSEventStreamCreateFlagUseCFTypes) {
                    NSMutableArray *values = [NSMutableArray arrayWithCapacity:count];
                    for (size_t i = 0; i < count; ++i) {
                        NSString *value = [NSString stringWithUTF8String:names[i]];
                        [values addObject:value ?: @""];
                    }
                    eventPaths = values;
                }
                callback((ConstFSEventStreamRef)self, context.info, count, eventPaths, flags, ids);
            } @finally {
                for (size_t i = 0; i < count; ++i) free(names[i]);
            }
            if (count < maxBatch) return;
        }
    }
}
@end

FSEventStreamRef FSEventStreamCreate(CFAllocatorRef allocator, FSEventStreamCallback callback,
    FSEventStreamContext *context, CFArrayRef paths, FSEventStreamEventId since,
    CFTimeInterval latency, FSEventStreamCreateFlags options) {
    const uint32_t supported = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer |
        kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagFileEvents;
    if ((allocator && allocator != kCFAllocatorSystemDefault && allocator != kCFAllocatorMalloc) ||
        !callback || (context && context->version) || (options & ~supported) ||
        !isfinite(latency) || latency < 0 || latency >= (double)INT64_MAX / NSEC_PER_SEC ||
        ![(id)paths isKindOfClass:NSArray.class] || ![(NSArray *)paths count]) return NULL;
    @autoreleasepool {
        NSMutableArray *roots = [NSMutableArray array];
        for (id value in (NSArray *)paths) {
            if (![value isKindOfClass:NSString.class] || ![value hasPrefix:@"/"]) return NULL;
            NSString *path = [value stringByStandardizingPath];
            if (![roots containsObject:path]) [roots addObject:path];
        }
        MineFSEventStream *stream = [MineFSEventStream new];
        stream->paths = [roots copy];
        stream->callback = callback;
        stream->options = options;
        stream->latency = (uint64_t)(latency * NSEC_PER_SEC);
        stream->rescan = since != kFSEventStreamEventIdSinceNow && since != FSEventsGetCurrentEventId();
        stream->lastEvent = since == kFSEventStreamEventIdSinceNow ? FSEventsGetCurrentEventId() : since;
        if (context) {
            stream->context = *context;
            if (context->retain) stream->context.info = (void *)context->retain(context->info);
        }
        return (FSEventStreamRef)stream;
    }
}

void FSEventStreamSetDispatchQueue(FSEventStreamRef value, dispatch_queue_t queue) {
    MineFSEventStream *stream = (id)value;
    @synchronized(stream) {
        if (!stream || stream->invalid || (queue == stream->target && !stream->schedules.count)) return;
        [stream stop];
        for (MineFSEventSchedule *schedule in stream->schedules)removeSchedule(schedule);
        [stream->schedules removeAllObjects];
        if (queue) dispatch_retain(queue);
        if (stream->target) dispatch_release(stream->target);
        if (stream->delivery) dispatch_release(stream->delivery);
        stream->target = queue;
        stream->delivery = queue ? dispatch_queue_create_with_target("org.mine.CoreServices.FSEvents",
            DISPATCH_QUEUE_SERIAL, queue) : NULL;
    }
}
void FSEventStreamScheduleWithRunLoop(FSEventStreamRef value,CFRunLoopRef loop,CFStringRef mode) {
    MineFSEventStream *stream=(id)value;
    if (!stream || !loop || !mode)return;
    @synchronized(stream) {
        if (stream->invalid || stream->target)return;
        for (MineFSEventSchedule *schedule in stream->schedules)
            if (schedule->loop==loop && CFEqual(schedule->mode,mode))return;
        MineFSEventSchedule *schedule=[MineFSEventSchedule new];
        schedule->stream=stream;
        schedule->loop=(CFRunLoopRef)CFRetain(loop);
        schedule->mode=(CFStringRef)CFRetain(mode);
        CFRunLoopSourceContext context={.info=schedule,.retain=CFRetain,.release=CFRelease,.perform=performSchedule};
        schedule->source=CFRunLoopSourceCreate(NULL,0,&context);
        if (!schedule->source) { [schedule release];return; }
        if (!stream->schedules)stream->schedules=[NSMutableArray new];
        if (!stream->delivery)stream->delivery=dispatch_queue_create("org.mine.CoreServices.FSEvents.RunLoop",DISPATCH_QUEUE_SERIAL);
        schedule->active=YES;
        [stream->schedules addObject:schedule];
        CFRunLoopAddSource(loop,schedule->source,mode);
        [schedule release];
    }
}
void FSEventStreamUnscheduleFromRunLoop(FSEventStreamRef value,CFRunLoopRef loop,CFStringRef mode) {
    MineFSEventStream *stream=(id)value;
    if (!stream || !loop || !mode)return;
    @synchronized(stream) {
        if (stream->invalid)return;
        for (NSUInteger index=0;index<stream->schedules.count;++index) {
            MineFSEventSchedule *schedule=stream->schedules[index];
            if (schedule->loop!=loop || !CFEqual(schedule->mode,mode))continue;
            removeSchedule(schedule);
            [stream->schedules removeObjectAtIndex:index];
            if (stream->schedules.count) {
                if (stream->waiting)[stream signal:stream->generation];
            } else {
                [stream stop];
                dispatch_release(stream->delivery);stream->delivery=NULL;
            }
            return;
        }
    }
}
Boolean FSEventStreamStart(FSEventStreamRef value) {
    MineFSEventStream *stream = (id)value;
    @autoreleasepool {
        @synchronized(stream) {
            if (!stream || stream->invalid || !stream->delivery) return NO;
            if (stream->watch) return YES;
            size_t count = stream->paths.count;
            const char **paths = calloc(count, sizeof(*paths));
            if (!paths) return NO;
            for (size_t i = 0; i < count; ++i)
                paths[i] = [[stream->paths objectAtIndex:i] fileSystemRepresentation];
            int fd = -1;
            void *watch = mine_host_fsevents_open(paths, count, stream->options, &fd);
            free(paths);
            if (!watch) return NO;
            dispatch_source_t input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, stream->delivery);
            dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, stream->delivery);
            if (!input || !timer) {
                if (input) { dispatch_activate(input); dispatch_release(input); }
                if (timer) { dispatch_activate(timer); dispatch_release(timer); }
                mine_host_fsevents_close(watch);
                return NO;
            }
            uint64_t ticket = ++stream->generation;
            __weak MineFSEventStream *weakStream = stream;
            dispatch_source_set_event_handler(input, ^{ [weakStream ready:ticket]; });
            dispatch_source_set_cancel_handler(input, ^{ mine_host_fsevents_close(watch); });
            dispatch_source_set_event_handler(timer, ^{ [weakStream signal:ticket]; });
            dispatch_source_set_timer(timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
            stream->watch = watch;
            stream->input = input;
            stream->timer = timer;
            dispatch_activate(input);
            dispatch_activate(timer);
            if (stream->rescan) dispatch_async(stream->delivery, ^{ [weakStream signal:ticket]; });
            return YES;
        }
    }
}
void FSEventStreamStop(FSEventStreamRef value) { [(MineFSEventStream *)value stop]; }
void FSEventStreamInvalidate(FSEventStreamRef value) {
    MineFSEventStream *stream = (id)value;
    @synchronized(stream) {
        if (!stream || stream->invalid) return;
        FSEventStreamSetDispatchQueue(value, NULL);
        stream->invalid = YES;
    }
}
void FSEventStreamRetain(FSEventStreamRef value) { [(id)value retain]; }
void FSEventStreamRelease(FSEventStreamRef value) { [(id)value release]; }
void FSEventStreamFlushSync(FSEventStreamRef value) {
    MineFSEventStream *stream = (id)value;
    dispatch_queue_t queue, target;
    uint64_t ticket;
    BOOL onScheduledRunLoop=NO;
    @synchronized(stream) {
        if (!stream || !stream->watch) return;
        queue = stream->delivery;
        target = stream->target;
        ticket = stream->generation;
        if (!target) {
            for (MineFSEventSchedule *schedule in stream->schedules)
                if (schedule->loop==CFRunLoopGetCurrent()) { onScheduledRunLoop=YES;break; }
        } else {
            dispatch_retain(queue);
            dispatch_retain(target);
        }
    }
    if (!target) {
        if (onScheduledRunLoop)[stream deliver:ticket];
        else [stream signal:ticket];
        return;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    // A callback or a caller already on the destination may flush inline.
    dispatch_queue_t current = dispatch_get_current_queue();
#pragma clang diagnostic pop
    if (current == queue || current == target || (target == dispatch_get_main_queue() && pthread_main_np()))
        [stream deliver:ticket];
    else
        dispatch_sync(queue, ^{ [stream deliver:ticket]; });
    dispatch_release(target);
    dispatch_release(queue);
}
CFArrayRef FSEventStreamCopyPathsBeingWatched(ConstFSEventStreamRef value) {
    MineFSEventStream *stream = (id)value;
    return stream ? (CFArrayRef)[stream->paths copy] : NULL;
}
dev_t FSEventStreamGetDeviceBeingWatched(ConstFSEventStreamRef value) {
    MineFSEventStream *stream = (id)value;
    if (!stream || !stream->paths.count) return 0;
    const char *path = [[stream->paths objectAtIndex:0] fileSystemRepresentation];
    struct stat status;
    if (!path || stat(path, &status) != 0) return 0;
    return status.st_dev;
}
FSEventStreamEventId FSEventStreamGetLatestEventId(ConstFSEventStreamRef value) {
    MineFSEventStream *stream = (id)value;
    @synchronized(stream) { return stream ? stream->lastEvent : 0; }
}
FSEventStreamEventId FSEventsGetCurrentEventId(void) { return mine_host_fsevents_id(0); }
