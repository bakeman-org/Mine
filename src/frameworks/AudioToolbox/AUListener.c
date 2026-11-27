/* SPDX-License-Identifier: MIT */
#include <AudioToolbox/AudioUnitUtilities.h>
#include <Block.h>
#include <limits.h>
#include <mach/mach_time.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>
#include "../AudioUnit/MineAudioUnit.h"

typedef struct Subscription {
    AudioUnitEvent event;
    void *object;
    struct Subscription *next;
} Subscription;

typedef struct Delivery {
    Subscription *subscription;
    AudioUnitParameterValue value;
    uint64_t time, sequence;
    struct Delivery *next;
} Delivery;

struct AUListenerBase {
    atomic_uint references;
    bool legacy, immediate, scheduled, disposed;
    double interval, granularity;
    CFRunLoopRef loop;
    CFStringRef mode;
    CFRunLoopSourceRef source;
    CFRunLoopTimerRef timer;
    dispatch_queue_t queue;
    AUEventListenerBlock callback;
    Subscription *subscriptions;
    Delivery *pending, **tail;
    uint64_t sequence;
    struct AUListenerBase *next, *immediateNext;
};

static pthread_mutex_t listenerLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_once_t observerOnce = PTHREAD_ONCE_INIT;
static AUEventListenerRef listeners;

static const void *retain_listener(const void *context) {
    AUEventListenerRef listener = (AUEventListenerRef)context;
    atomic_fetch_add_explicit(&listener->references, 1, memory_order_relaxed);
    return listener;
}

static void release_listener(const void *context) {
    AUEventListenerRef listener = (AUEventListenerRef)context;
    if (atomic_fetch_sub_explicit(&listener->references, 1, memory_order_acq_rel) != 1) return;
    if (listener->queue) dispatch_release(listener->queue);
    if (listener->mode) CFRelease(listener->mode);
    if (listener->loop) CFRelease(listener->loop);
    Block_release(listener->callback);
    free(listener);
}

static AudioUnit event_unit(const AudioUnitEvent *event) {
    return event->mEventType == kAudioUnitEvent_PropertyChange ?
        event->mArgument.mProperty.mAudioUnit : event->mArgument.mParameter.mAudioUnit;
}

static bool same_parameter(const AudioUnitParameter *a, const AudioUnitParameter *b) {
    return a->mAudioUnit == b->mAudioUnit && a->mParameterID == b->mParameterID &&
           a->mScope == b->mScope && a->mElement == b->mElement;
}

static bool matches(const AudioUnitEvent *subscription, const AudioUnitEvent *event) {
    if (subscription->mEventType != event->mEventType) return false;
    if (event->mEventType == kAudioUnitEvent_PropertyChange) {
        const AudioUnitProperty *a = &subscription->mArgument.mProperty;
        const AudioUnitProperty *b = &event->mArgument.mProperty;
        return a->mAudioUnit == b->mAudioUnit && a->mPropertyID == b->mPropertyID &&
               a->mScope == b->mScope && a->mElement == b->mElement;
    }
    const AudioUnitParameter *parameter = &event->mArgument.mParameter;
    if (event->mEventType == kAudioUnitEvent_ParameterValueChange &&
        parameter->mParameterID == kAUParameterListener_AnyParameter)
        return event_unit(subscription) == parameter->mAudioUnit;
    return same_parameter(&subscription->mArgument.mParameter, parameter);
}

static Delivery *unlink_delivery(AUEventListenerRef listener, Delivery **link) {
    Delivery *delivery = *link;
    *link = delivery->next;
    if (!*link) listener->tail = link;
    return delivery;
}

static void remove_subscription(AUEventListenerRef listener, Subscription **link) {
    Subscription *subscription = *link;
    for (Delivery **item = &listener->pending; *item;) {
        if ((*item)->subscription == subscription)
            free(unlink_delivery(listener, item));
        else
            item = &(*item)->next;
    }
    *link = subscription->next;
    free(subscription);
}

static AUEventListenerRef find_listener(AUEventListenerRef listener) {
    for (AUEventListenerRef entry = listeners; entry; entry = entry->next)
        if (entry == listener) return entry;
    return NULL;
}

static void perform_delivery(void *context);

static void dispatch_delivery(void *context) {
    perform_delivery(context);
    release_listener(context);
}

static void timer_delivery(CFRunLoopTimerRef timer, void *context) {
    AUEventListenerRef listener = context;
    pthread_mutex_lock(&listenerLock);
    bool valid = listener->timer == timer;
    if (valid) listener->timer = NULL;
    pthread_mutex_unlock(&listenerLock);
    if (valid) {
        perform_delivery(listener);
        CFRelease(timer);
    }
}

static void arm_delivery(AUEventListenerRef listener) {
    listener->scheduled = true;
    if (listener->queue) {
        retain_listener(listener);
        if (listener->interval > 0) {
            double nanoseconds = listener->interval * (double)NSEC_PER_SEC;
            int64_t delay = nanoseconds >= (double)INT64_MAX ? INT64_MAX : (int64_t)nanoseconds;
            dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, delay), listener->queue,
                             listener, dispatch_delivery);
        } else {
            dispatch_async_f(listener->queue, listener, dispatch_delivery);
        }
        return;
    }
    if (listener->interval > 0) {
        CFRunLoopTimerContext context = {.info = listener, .retain = retain_listener,
                                        .release = release_listener};
        listener->timer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + listener->interval,
                                               0, 0, 0, timer_delivery, &context);
        if (listener->timer)
            CFRunLoopAddTimer(listener->loop, listener->timer, listener->mode);
    }
    if (!listener->timer) CFRunLoopSourceSignal(listener->source);
    CFRunLoopWakeUp(listener->loop);
}

static void perform_delivery(void *context) {
    AUEventListenerRef listener = context;
    pthread_mutex_lock(&listenerLock);
    uint64_t cutoff = listener->sequence;
    while (!listener->disposed && listener->pending &&
           (listener->immediate || listener->pending->sequence <= cutoff)) {
        Delivery *delivery = unlink_delivery(listener, &listener->pending);
        const AudioUnitEvent event = delivery->subscription->event;
        void *object = delivery->subscription->object;
        pthread_mutex_unlock(&listenerLock);
        listener->callback(object, &event, delivery->time, delivery->value);
        free(delivery);
        pthread_mutex_lock(&listenerLock);
    }
    listener->scheduled = false;
    if (!listener->disposed && listener->pending) arm_delivery(listener);
    pthread_mutex_unlock(&listenerLock);
}

static OSStatus enqueue(AUEventListenerRef listener, Subscription *subscription,
                        uint64_t time, AudioUnitParameterValue value) {
    Delivery *delivery = NULL;
    if (subscription->event.mEventType == kAudioUnitEvent_ParameterValueChange) {
        Delivery **previous = NULL;
        for (Delivery **link = &listener->pending; *link; link = &(*link)->next) {
            Subscription *queued = (*link)->subscription;
            if (queued == subscription) {
                previous = link;
            } else if (queued->object == subscription->object &&
                       queued->event.mEventType != kAudioUnitEvent_PropertyChange &&
                       queued->event.mEventType != kAudioUnitEvent_ParameterValueChange &&
                       same_parameter(&queued->event.mArgument.mParameter,
                                      &subscription->event.mArgument.mParameter)) {
                previous = NULL;
            }
        }
        if (previous && ((listener->legacy && listener->interval > 0) ||
                         (double)(time - (*previous)->time) < listener->granularity))
            delivery = unlink_delivery(listener, previous);
    }
    if (!delivery) delivery = malloc(sizeof(*delivery));
    if (!delivery) return -108;
    *delivery = (Delivery){subscription, value, time, ++listener->sequence, NULL};
    *listener->tail = delivery;
    listener->tail = &delivery->next;
    return 0;
}

static OSStatus broadcast(AUEventListenerRef sender, void *object, const AudioUnitEvent *event,
                          const AudioUnitParameterValue *value) {
    if (!event || event->mEventType > kAudioUnitEvent_PropertyChange || !event_unit(event)) return -50;
    AUEventListenerRef immediate = NULL;
    OSStatus result = 0;
    bool change = event->mEventType == kAudioUnitEvent_ParameterValueChange;
    bool wildcard = change && event->mArgument.mParameter.mParameterID == kAUParameterListener_AnyParameter;
    bool fetched = value != NULL;
    AudioUnitParameterValue current = value ? *value : 0;
    OSStatus readStatus = 0;
    pthread_mutex_lock(&listenerLock);
    uint64_t time = mach_absolute_time();
    for (AUEventListenerRef listener = listeners; listener; listener = listener->next) {
        for (Subscription *sub = listener->subscriptions; sub; sub = sub->next) {
            if (!matches(&sub->event, event) ||
                (listener == sender && (!object || sub->object == object))) continue;
            if (change && (!fetched || wildcard)) {
                const AudioUnitParameter *p = &sub->event.mArgument.mParameter;
                readStatus = AudioUnitGetParameter(p->mAudioUnit, p->mParameterID, p->mScope,
                                                   p->mElement, &current);
                fetched = true;
            }
            OSStatus status = readStatus ? readStatus : enqueue(listener, sub, time, current);
            if (status && !result) result = status;
        }
        if (!listener->pending || listener->scheduled) continue;
        if (listener->immediate) {
            listener->scheduled = true;
            listener->immediateNext = immediate;
            immediate = listener;
            retain_listener(listener);
        } else {
            arm_delivery(listener);
        }
    }
    pthread_mutex_unlock(&listenerLock);
    while (immediate) {
        AUEventListenerRef listener = immediate;
        immediate = listener->immediateNext;
        perform_delivery(listener);
        release_listener(listener);
    }
    return result;
}

static void observe_unit(AudioUnit unit, const AudioUnitProperty *property) {
    if (property) {
        AudioUnitEvent event = {kAudioUnitEvent_PropertyChange, {.mProperty = *property}};
        broadcast(NULL, NULL, &event, NULL);
        return;
    }
    pthread_mutex_lock(&listenerLock);
    for (AUEventListenerRef listener = listeners; listener; listener = listener->next) {
        for (Subscription **link = &listener->subscriptions; *link;) {
            if (event_unit(&(*link)->event) == unit) remove_subscription(listener, link);
            else link = &(*link)->next;
        }
    }
    pthread_mutex_unlock(&listenerLock);
}

static void install_observer(void) {
    mine_audio_unit_set_observer(observe_unit);
}

static OSStatus create_listener(AUEventListenerRef *out, CFRunLoopRef loop, CFStringRef mode,
                               dispatch_queue_t queue, float interval, float grain,
                               bool legacy, AUEventListenerBlock callback) {
    if (!out) return -50;
    *out = NULL;
    if (!callback || !isfinite(interval) || interval < 0 || !isfinite(grain) || grain < 0) return -50;
    AUEventListenerRef listener = calloc(1, sizeof(*listener));
    if (!listener) return -108;
    atomic_init(&listener->references, 1);
    listener->legacy = legacy;
    listener->immediate = legacy && !queue && interval == 0;
    listener->interval = interval;
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    listener->granularity = (double)grain * NSEC_PER_SEC * timebase.denom / timebase.numer;
    listener->callback = Block_copy(callback);
    listener->tail = &listener->pending;
    if (!listener->callback) {
        free(listener);
        return -108;
    }
    if (queue) {
        listener->queue = queue;
        dispatch_retain(queue);
    } else if (!listener->immediate) {
        listener->loop = (CFRunLoopRef)CFRetain(loop ? loop : CFRunLoopGetCurrent());
        listener->mode = (CFStringRef)CFRetain(mode ? mode : kCFRunLoopDefaultMode);
        CFRunLoopSourceContext context = {.info = listener, .retain = retain_listener,
            .release = release_listener, .perform = perform_delivery};
        listener->source = CFRunLoopSourceCreate(NULL, 0, &context);
        if (!listener->source) {
            release_listener(listener);
            return -108;
        }
        CFRunLoopAddSource(listener->loop, listener->source, listener->mode);
    }
    pthread_once(&observerOnce, install_observer);
    pthread_mutex_lock(&listenerLock);
    listener->next = listeners;
    listeners = listener;
    pthread_mutex_unlock(&listenerLock);
    *out = listener;
    return 0;
}

OSStatus AUListenerCreate(AUParameterListenerProc callback, void *data, CFRunLoopRef loop,
                          CFStringRef mode, float interval, AUParameterListenerRef *out) {
    if (!callback) {
        if (out) *out = NULL;
        return -50;
    }
    return create_listener(out, loop, mode, NULL, interval, 0, true,
        ^(void *object, const AudioUnitEvent *event, uint64_t time, AudioUnitParameterValue value) {
            (void)time;
            callback(data, object, &event->mArgument.mParameter, value);
        });
}

OSStatus AUEventListenerCreate(AUEventListenerProc callback, void *data, CFRunLoopRef loop,
                               CFStringRef mode, float interval, float grain, AUEventListenerRef *out) {
    if (!callback) {
        if (out) *out = NULL;
        return -50;
    }
    return create_listener(out, loop, mode, NULL, interval, grain, false,
        ^(void *object, const AudioUnitEvent *event, uint64_t time, AudioUnitParameterValue value) {
            callback(data, object, event, time, value);
        });
}

OSStatus AUListenerCreateWithDispatchQueue(AUParameterListenerRef *out, float interval,
                                           dispatch_queue_t queue, AUParameterListenerBlock callback) {
    if (!queue || !callback) {
        if (out) *out = NULL;
        return -50;
    }
    return create_listener(out, NULL, NULL, queue, interval, 0, true,
        ^(void *object, const AudioUnitEvent *event, uint64_t time, AudioUnitParameterValue value) {
            (void)time;
            callback(object, &event->mArgument.mParameter, value);
        });
}

OSStatus AUEventListenerCreateWithDispatchQueue(AUEventListenerRef *out, float interval, float grain,
                                                dispatch_queue_t queue, AUEventListenerBlock callback) {
    if (!queue) {
        if (out) *out = NULL;
        return -50;
    }
    return create_listener(out, NULL, NULL, queue, interval, grain, false, callback);
}

OSStatus AUListenerDispose(AUParameterListenerRef listener) {
    pthread_mutex_lock(&listenerLock);
    AUEventListenerRef *link = &listeners;
    while (*link && *link != listener) link = &(*link)->next;
    if (!*link) {
        pthread_mutex_unlock(&listenerLock);
        return -50;
    }
    *link = listener->next;
    listener->disposed = true;
    while (listener->subscriptions) remove_subscription(listener, &listener->subscriptions);
    CFRunLoopTimerRef timer = listener->timer;
    listener->timer = NULL;
    pthread_mutex_unlock(&listenerLock);
    if (listener->source) {
        CFRunLoopSourceInvalidate(listener->source);
        CFRelease(listener->source);
    }
    if (timer) {
        CFRunLoopTimerInvalidate(timer);
        CFRelease(timer);
    }
    release_listener(listener);
    return 0;
}

static OSStatus change_subscription(AUEventListenerRef listener, void *object,
                                    const AudioUnitEvent *event, bool add, bool parameterAPI) {
    if (!event || event->mEventType > kAudioUnitEvent_PropertyChange || !event_unit(event) ||
        (event->mEventType != kAudioUnitEvent_PropertyChange &&
         event->mArgument.mParameter.mParameterID == kAUParameterListener_AnyParameter)) return -50;
    pthread_mutex_lock(&listenerLock);
    if (!find_listener(listener) || (!parameterAPI && listener->legacy)) {
        pthread_mutex_unlock(&listenerLock);
        return -50;
    }
    Subscription **link = &listener->subscriptions;
    while (*link && ((*link)->object != object || !matches(&(*link)->event, event)))
        link = &(*link)->next;
    OSStatus status = 0;
    if (add && !*link) {
        Subscription *subscription = malloc(sizeof(*subscription));
        if (subscription) {
            *subscription = (Subscription){*event, object, NULL};
            *link = subscription;
        } else status = -108;
    } else if (!add && *link) {
        remove_subscription(listener, link);
    }
    pthread_mutex_unlock(&listenerLock);
    return status;
}

OSStatus AUEventListenerAddEventType(AUEventListenerRef listener, void *object, const AudioUnitEvent *event) {
    return change_subscription(listener, object, event, true, false);
}

OSStatus AUEventListenerRemoveEventType(AUEventListenerRef listener, void *object, const AudioUnitEvent *event) {
    return change_subscription(listener, object, event, false, false);
}

static AudioUnitEvent parameter_event(const AudioUnitParameter *parameter) {
    return (AudioUnitEvent){kAudioUnitEvent_ParameterValueChange, {.mParameter = *parameter}};
}

OSStatus AUListenerAddParameter(AUParameterListenerRef listener, void *object,
                                const AudioUnitParameter *parameter) {
    if (!parameter) return -50;
    AudioUnitEvent event = parameter_event(parameter);
    return change_subscription(listener, object, &event, true, true);
}

OSStatus AUListenerRemoveParameter(AUParameterListenerRef listener, void *object,
                                   const AudioUnitParameter *parameter) {
    if (!parameter) return -50;
    AudioUnitEvent event = parameter_event(parameter);
    return change_subscription(listener, object, &event, false, true);
}

OSStatus AUEventListenerNotify(AUEventListenerRef sender, void *object, const AudioUnitEvent *event) {
    if (!event || event->mEventType == kAudioUnitEvent_PropertyChange) return -50;
    return broadcast(sender, object, event, NULL);
}

OSStatus AUParameterListenerNotify(AUParameterListenerRef sender, void *object,
                                   const AudioUnitParameter *parameter) {
    if (!parameter) return -50;
    AudioUnitEvent event = parameter_event(parameter);
    return broadcast(sender, object, &event, NULL);
}

OSStatus AUParameterSet(AUParameterListenerRef sender, void *object, const AudioUnitParameter *parameter,
                        AudioUnitParameterValue value, UInt32 bufferOffset) {
    if (!parameter) return -50;
    OSStatus status = AudioUnitSetParameter(parameter->mAudioUnit, parameter->mParameterID,
                                            parameter->mScope, parameter->mElement, value, bufferOffset);
    if (status) return status;
    AudioUnitEvent event = parameter_event(parameter);
    return broadcast(sender, object, &event, &value);
}

static bool parameter_range(const AudioUnitParameter *p, AudioUnitParameterInfo *info) {
    UInt32 size = sizeof(*info);
    if (!p || AudioUnitGetProperty(p->mAudioUnit, kAudioUnitProperty_ParameterInfo, p->mScope,
                                  p->mParameterID, info, &size)) return false;
    if ((info->flags & kAudioUnitParameterFlag_CFNameRelease) && info->cfNameString)
        CFRelease(info->cfNameString);
    return true;
}

AudioUnitParameterValue AUParameterValueFromLinear(float value, const AudioUnitParameter *parameter) {
    AudioUnitParameterInfo info;
    return parameter_range(parameter, &info) ?
        info.minValue + value * (info.maxValue - info.minValue) : value;
}

float AUParameterValueToLinear(AudioUnitParameterValue value, const AudioUnitParameter *parameter) {
    AudioUnitParameterInfo info;
    if (!parameter_range(parameter, &info)) return value;
    if (info.maxValue == info.minValue) return 0;
    return (value - info.minValue) / (info.maxValue - info.minValue);
}
