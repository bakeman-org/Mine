/* SPDX-License-Identifier: MIT -- CoreMedia timing driven by the guest monotonic clock. */
#import <CoreMedia/CoreMedia.h>
#import <Foundation/NSObjCRuntime.h>
#import <CoreFoundation/CFNotificationCenter.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <math.h>
#include <limits.h>

CFStringRef const kCMTimebaseNotification_EffectiveRateChanged=CFSTR("CMTimebaseEffectiveRateChanged");

@interface MineCMHostClock : NSObject @end
@implementation MineCMHostClock @end
@interface MineCMTimebase : NSObject {
@public
    CMClockOrTimebaseRef source;
    CMTime localAnchor, sourceAnchor;
    double rate;
}
@end
@implementation MineCMTimebase
- (void)dealloc { if (source) CFRelease(source); [super dealloc]; }
@end
CFTypeID CMClockGetTypeID(void) { return (CFTypeID)MineCMHostClock.class; }
CFTypeID CMTimebaseGetTypeID(void) { return (CFTypeID)MineCMTimebase.class; }
CMClockRef CMClockGetHostTimeClock(void) {
    static MineCMHostClock *clock;
    static dispatch_once_t once;
    dispatch_once(&once,^{ clock=[MineCMHostClock new]; });
    return (CMClockRef)clock;
}
OSStatus CMAudioDeviceClockCreateFromAudioDeviceID(CFAllocatorRef a, uint32_t device, CMClockRef *out) {
    (void)a;(void)device;
    if (!out) return -50;
    *out = CMClockGetHostTimeClock();
    if (*out) CFRetain(*out);
    return 0;
}
static mach_timebase_info_data_t hostRatio(void) {
    static mach_timebase_info_data_t info;
    static dispatch_once_t once;
    dispatch_once(&once,^{ mach_timebase_info(&info); });
    return info;
}
CMTime CMClockMakeHostTimeFromSystemUnits(uint64_t units) {
    mach_timebase_info_data_t ratio=hostRatio();
    if (!ratio.denom) return kCMTimeInvalid;
    __uint128_t nanos=(__uint128_t)units*ratio.numer/ratio.denom;
    if (nanos<=INT64_MAX) return CMTimeMake((int64_t)nanos,1000000000);
    // Reduce the precision only when a large supplied tick count would overflow.
    const double seconds=(double)(uint64_t)(nanos>>64)*(18446744073709551616.0/1e9)
                         +(double)(uint64_t)nanos/1.0e9;
    return CMTimeMakeWithSeconds(seconds,1000000000);
}
uint64_t CMClockConvertHostTimeToSystemUnits(CMTime time) {
    if (!CMTIME_IS_VALID(time) || time.timescale<=0 || time.value<0 || (time.flags&kCMTimeFlags_ImpliedValueFlagsMask)) return 0;
    mach_timebase_info_data_t ratio=hostRatio();
    if (!ratio.numer) return 0;
    __uint128_t units=(__uint128_t)time.value*1000000000u*ratio.denom/((uint64_t)time.timescale*ratio.numer);
    return units>UINT64_MAX ? UINT64_MAX : (uint64_t)units;
}
CMTime CMClockGetTime(CMClockRef clock) {
    return clock==CMClockGetHostTimeClock() ? CMClockMakeHostTimeFromSystemUnits(mach_absolute_time()) : kCMTimeInvalid;
}
static BOOL numeric(CMTime time) {
    return CMTIME_IS_VALID(time) && !(time.flags&kCMTimeFlags_ImpliedValueFlagsMask) && time.timescale>0;
}
static void notifyRate(CMTimebaseRef value) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetLocalCenter(),kCMTimebaseNotification_EffectiveRateChanged,value,NULL,1);
}
static CMTime localAt(MineCMTimebase *base,CMTime sourceTime) {
    if (!base->rate) return base->localAnchor;
    CMTime delta=CMTimeSubtract(sourceTime,base->sourceAnchor);
    if (base->rate!=1.0) delta=CMTimeMultiplyByFloat64(delta,base->rate);
    delta.epoch=0;
    return CMTimeAdd(base->localAnchor,delta);
}
CMTime CMTimebaseGetTime(CMTimebaseRef value) {
    MineCMTimebase *base=(id)value;
    if (![base isKindOfClass:MineCMTimebase.class]) return kCMTimeInvalid;
    @synchronized(base) { return localAt(base,CMSyncGetTime(base->source)); }
}
CMTime CMSyncGetTime(CMClockOrTimebaseRef source) {
    return [(id)source isKindOfClass:MineCMTimebase.class] ? CMTimebaseGetTime((CMTimebaseRef)source) :
        CMClockGetTime((CMClockRef)source);
}
static OSStatus create(CFAllocatorRef allocator, id source, Class type, CMTimebaseRef *out) {
    if (!out) return kCMTimebaseError_MissingRequiredParameter;
    *out=NULL;
    if ((allocator && allocator!=kCFAllocatorSystemDefault && allocator!=kCFAllocatorMalloc && allocator!=kCFAllocatorMallocZone) ||
        ![source isKindOfClass:type]) return kCMTimebaseError_InvalidParameter;
    MineCMTimebase *base=[MineCMTimebase new];
    if (!base) return kCMTimebaseError_AllocationFailed;
    base->source=CFRetain((CFTypeRef)source);
    base->sourceAnchor=CMSyncGetTime(base->source);
    base->localAnchor=kCMTimeZero;
    *out=(CMTimebaseRef)base;
    return 0;
}
OSStatus CMTimebaseCreateWithSourceClock(CFAllocatorRef a,CMClockRef clock,CMTimebaseRef *out) {
    return create(a,(id)clock,MineCMHostClock.class,out);
}
OSStatus CMTimebaseCreateWithSourceTimebase(CFAllocatorRef a,CMTimebaseRef base,CMTimebaseRef *out) {
    return create(a,(id)base,MineCMTimebase.class,out);
}
CMTime CMTimebaseGetTimeWithTimeScale(CMTimebaseRef base,CMTimeScale scale,CMTimeRoundingMethod rounding) {
    return CMTimeConvertScale(CMTimebaseGetTime(base),scale,rounding);
}
double CMTimebaseGetRate(CMTimebaseRef value) {
    MineCMTimebase *base=(id)value;
    if (![base isKindOfClass:MineCMTimebase.class]) return 0;
    @synchronized(base) { return base->rate; }
}
double CMTimebaseGetEffectiveRate(CMTimebaseRef value) {
    MineCMTimebase *base=(id)value;
    if (![base isKindOfClass:MineCMTimebase.class])return 0;
    @synchronized(base) {
        double sourceRate=base->source==(CFTypeRef)CMClockGetHostTimeClock() ? 1.0 : CMTimebaseGetEffectiveRate((CMTimebaseRef)base->source);
        return base->rate*sourceRate;
    }
}
OSStatus CMTimebaseGetTimeAndRate(CMTimebaseRef value,CMTime *time,double *rate) {
    MineCMTimebase *base=(id)value;
    if (![base isKindOfClass:MineCMTimebase.class])return kCMTimebaseError_InvalidParameter;
    @synchronized(base) {
        if (time)*time=localAt(base,CMSyncGetTime(base->source));
        if (rate)*rate=base->rate;
    }
    return 0;
}
OSStatus CMTimebaseSetRateAndAnchorTime(CMTimebaseRef value,double rate,CMTime local,CMTime source) {
    MineCMTimebase *base=(id)value;
    if (![base isKindOfClass:MineCMTimebase.class] || !numeric(local) || !numeric(source) || !isfinite(rate))
        return kCMTimebaseError_InvalidParameter;
    BOOL changed;
    @synchronized(base) { changed=base->rate!=rate; base->localAnchor=local; base->sourceAnchor=source; base->rate=rate; }
    if (changed)notifyRate(value);
    return 0;
}
OSStatus CMTimebaseSetAnchorTime(CMTimebaseRef value,CMTime local,CMTime source) {
    MineCMTimebase *base=(id)value;
    if (![base isKindOfClass:MineCMTimebase.class] || !numeric(local) || !numeric(source))
        return kCMTimebaseError_InvalidParameter;
    @synchronized(base) { base->localAnchor=local; base->sourceAnchor=source; }
    return 0;
}
OSStatus CMTimebaseSetRate(CMTimebaseRef value,double rate) {
    MineCMTimebase *base=(id)value;
    if (![base isKindOfClass:MineCMTimebase.class] || !isfinite(rate)) return kCMTimebaseError_InvalidParameter;
    BOOL changed;
    @synchronized(base) {
        CMTime now=CMSyncGetTime(base->source);
        changed=base->rate!=rate;
        base->localAnchor=localAt(base,now);base->sourceAnchor=now;base->rate=rate;
    }
    if (changed)notifyRate(value);
    return 0;
}
OSStatus CMTimebaseSetTime(CMTimebaseRef value,CMTime local) {
    MineCMTimebase *base=(id)value;
    if (![base isKindOfClass:MineCMTimebase.class] || !numeric(local)) return kCMTimebaseError_InvalidParameter;
    @synchronized(base) {base->localAnchor=local;base->sourceAnchor=CMSyncGetTime(base->source);}
    return 0;
}
CMClockOrTimebaseRef CMTimebaseCopySource(CMTimebaseRef value) {
    MineCMTimebase *base=(id)value;
    if (![base isKindOfClass:MineCMTimebase.class])return NULL;
    @synchronized(base) { return CFRetain(base->source); }
}
CMTimebaseRef CMTimebaseCopySourceTimebase(CMTimebaseRef value) {
    CMClockOrTimebaseRef source=CMTimebaseCopySource(value);
    if ([(id)source isKindOfClass:MineCMTimebase.class])return (CMTimebaseRef)source;
    CFRelease(source);return NULL;
}
CMClockRef CMTimebaseCopySourceClock(CMTimebaseRef value) {
    CMClockOrTimebaseRef source=CMTimebaseCopySource(value);
    if (source==(CFTypeRef)CMClockGetHostTimeClock())return (CMClockRef)source;
    CFRelease(source);return NULL;
}
CMClockOrTimebaseRef CMTimebaseGetMaster(CMTimebaseRef value) {
    MineCMTimebase *base=(id)value;
    if (![base isKindOfClass:MineCMTimebase.class])return NULL;
    @synchronized(base) { return base->source; }
}
CMClockRef CMTimebaseGetUltimateMasterClock(CMTimebaseRef value) {
    // All timebases in the current Mine graph ultimately use its monotonic clock.
    return [(id)value isKindOfClass:MineCMTimebase.class] ? CMClockGetHostTimeClock() : NULL;
}
CMClockRef CMTimebaseCopyUltimateSourceClock(CMTimebaseRef value) {
    return (CMClockRef)CFRetain(CMTimebaseGetUltimateMasterClock(value));
}

static OSStatus setSource(CMTimebaseRef value,CMClockOrTimebaseRef source) {
    MineCMTimebase *base=(id)value;
    if (![base isKindOfClass:MineCMTimebase.class])return kCMTimebaseError_InvalidParameter;
    // Serialize topology changes so simultaneous assignments cannot create a cycle.
    @synchronized(MineCMTimebase.class) {
        for (CMClockOrTimebaseRef cursor=source;[(id)cursor isKindOfClass:MineCMTimebase.class];cursor=((MineCMTimebase *)cursor)->source)
            if (cursor==value)return kCMTimebaseError_InvalidParameter;
        @synchronized(base) {
            if (source==base->source)return 0;
            base->localAnchor=localAt(base,CMSyncGetTime(base->source));
            base->sourceAnchor=CMSyncGetTime(source);
            CMClockOrTimebaseRef old=base->source;
            base->source=CFRetain(source);
            CFRelease(old);
        }
    }
    notifyRate(value);
    return 0;
}
OSStatus CMTimebaseSetSourceClock(CMTimebaseRef value,CMClockRef source) {
    return source==CMClockGetHostTimeClock() ? setSource(value,source) : kCMTimebaseError_InvalidParameter;
}
OSStatus CMTimebaseSetSourceTimebase(CMTimebaseRef value,CMTimebaseRef source) {
    return [(id)source isKindOfClass:MineCMTimebase.class] ? setSource(value,source) : kCMTimebaseError_InvalidParameter;
}

static size_t clockDepth(CMClockOrTimebaseRef value) {
    size_t depth=0;
    while ([(id)value isKindOfClass:MineCMTimebase.class]) {
        value=((MineCMTimebase *)value)->source;
        ++depth;
    }
    return value==(CFTypeRef)CMClockGetHostTimeClock() ? depth : SIZE_MAX;
}
static CMTime toAncestor(CMTime time,CMClockOrTimebaseRef value,CMClockOrTimebaseRef ancestor) {
    if (value==ancestor)return time;
    MineCMTimebase *base=(id)value;
    @synchronized(base) {
        if (!numeric(time) || !base->rate || time.epoch!=base->localAnchor.epoch)return kCMTimeInvalid;
        CMTime offset=CMTimeSubtract(time,base->localAnchor);
        if (base->rate!=1.0)offset=CMTimeMultiplyByFloat64(offset,1.0/base->rate);
        return toAncestor(CMTimeAdd(base->sourceAnchor,offset),base->source,ancestor);
    }
}
static CMTime fromAncestor(CMTime time,CMClockOrTimebaseRef value,CMClockOrTimebaseRef ancestor) {
    if (value==ancestor)return time;
    MineCMTimebase *base=(id)value;
    @synchronized(base) { return localAt(base,fromAncestor(time,base->source,ancestor)); }
}
CMTime CMSyncConvertTime(CMTime time,CMClockOrTimebaseRef source,CMClockOrTimebaseRef target) {
    if (!source || !target || !numeric(time))return kCMTimeInvalid;
    @synchronized(MineCMTimebase.class) {
        size_t sourceDepth=clockDepth(source), targetDepth=clockDepth(target);
        if (sourceDepth==SIZE_MAX || targetDepth==SIZE_MAX)return kCMTimeInvalid;
        CMClockOrTimebaseRef a=source,b=target;
        for (;sourceDepth>targetDepth;--sourceDepth)a=((MineCMTimebase *)a)->source;
        for (;targetDepth>sourceDepth;--targetDepth)b=((MineCMTimebase *)b)->source;
        while (a!=b) {
            a=((MineCMTimebase *)a)->source;
            b=((MineCMTimebase *)b)->source;
        }
        CMTime common=toAncestor(time,source,a);
        return numeric(common) ? fromAncestor(common,target,a) : kCMTimeInvalid;
    }
}
