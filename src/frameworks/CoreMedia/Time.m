/* SPDX-License-Identifier: MIT
 * Rational media-time operations from public CoreMedia contracts. No Apple
 * implementation is used. Wider arithmetic uses libSystem's compiler-rt. */
#include <CoreMedia/CoreMedia.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
const CMTime kCMTimeInvalid={0},kCMTimeZero={0,1,kCMTimeFlags_Valid,0};
const CMTime kCMTimePositiveInfinity={0,0,kCMTimeFlags_Valid|kCMTimeFlags_PositiveInfinity,0};
const CMTime kCMTimeNegativeInfinity={0,0,kCMTimeFlags_Valid|kCMTimeFlags_NegativeInfinity,0};
const CMTime kCMTimeIndefinite={0,0,kCMTimeFlags_Valid|kCMTimeFlags_Indefinite,0};
const CMTimeRange kCMTimeRangeZero={{0,1,kCMTimeFlags_Valid,0},{0,1,kCMTimeFlags_Valid,0}};
const CMTimeRange kCMTimeRangeInvalid={{0},{0}};
static int category(CMTime t) {
    if(!(t.flags&kCMTimeFlags_Valid))return 4;
    if(t.flags&kCMTimeFlags_PositiveInfinity)return 3;
    if(t.flags&kCMTimeFlags_Indefinite)return 2;
    if(t.flags&kCMTimeFlags_NegativeInfinity)return 0;
    return t.timescale>0?1:4;
}
CMTime CMTimeMakeWithEpoch(CMTimeValue value,CMTimeScale scale,CMTimeEpoch epoch) {
    return scale>0?(CMTime){value,scale,kCMTimeFlags_Valid,epoch}:kCMTimeInvalid;
}
CMTime CMTimeMake(CMTimeValue value,CMTimeScale scale) { return CMTimeMakeWithEpoch(value,scale,0); }
double CMTimeGetSeconds(CMTime t) {
    int c=category(t);
    return c==0?-INFINITY:c==3?INFINITY:c==1?(double)t.value/t.timescale:NAN;
}
static __int128 quotient(__int128 n,__int128 d,CMTimeRoundingMethod mode,int32_t from,int32_t to,int *rounded) {
    __int128 q=n/d,r=n%d;
    if(!r)return q;
    *rounded=1;
    int sign=n<0?-1:1;
    __int128 magnitude=r<0?-r:r;
    if(mode==kCMTimeRoundingMethod_QuickTime) {
        mode=from>to?kCMTimeRoundingMethod_RoundTowardZero:kCMTimeRoundingMethod_RoundAwayFromZero;
        if(n<0 && q==0)return -1;
    }
    if((mode==kCMTimeRoundingMethod_RoundHalfAwayFromZero && magnitude*2>=d) ||
       mode==kCMTimeRoundingMethod_RoundAwayFromZero ||
       (mode==kCMTimeRoundingMethod_RoundTowardPositiveInfinity && sign>0) ||
       (mode==kCMTimeRoundingMethod_RoundTowardNegativeInfinity && sign<0))q+=sign;
    return q;
}
static CMTime fraction(__int128 n,__int128 d,int32_t scale,int64_t epoch,uint32_t flags,
                       CMTimeRoundingMethod method,int32_t from,int allowShrink) {
    int rounded=(flags&kCMTimeFlags_HasBeenRounded)!=0;
    for(;;) {
        __int128 value=quotient(n*scale,d,method,from,scale,&rounded);
        if(value>=INT64_MIN && value<=INT64_MAX)
            return (CMTime){(int64_t)value,scale,kCMTimeFlags_Valid|(rounded?kCMTimeFlags_HasBeenRounded:0),epoch};
        if(!allowShrink || scale==1)return value<0?kCMTimeNegativeInfinity:kCMTimePositiveInfinity;
        scale/=2;if(scale<1)scale=1;
    }
}
CMTime CMTimeMakeWithSeconds(double seconds,CMTimeScale preferred) {
    if(preferred<=0 || __builtin_isnan(seconds))return kCMTimeInvalid;
    if(__builtin_isinf(seconds))return seconds<0?kCMTimeNegativeInfinity:kCMTimePositiveInfinity;
    int32_t scale=preferred;
    for(;;) {
        long double n=(long double)seconds*scale;
        if(n>=-9223372036854775808.0L && n<9223372036854775808.0L) {
            int64_t value=(int64_t)n;
            long double remainder=n-value;
            if(!(remainder>=0.5L && value==INT64_MAX)) {
                if(remainder>=0.5L)++value;
                else if(remainder<=-0.5L && value!=INT64_MIN)--value;
                return (CMTime){value,scale,kCMTimeFlags_Valid|((long double)value!=n?kCMTimeFlags_HasBeenRounded:0),0};
            }
        }
        if(scale==1)return seconds<0?kCMTimeNegativeInfinity:kCMTimePositiveInfinity;
        scale/=2;if(scale<1)scale=1;
    }
}
CMTime CMTimeConvertScale(CMTime t,CMTimeScale scale,CMTimeRoundingMethod method) {
    if(scale<=0 || method<1 || method>6)return kCMTimeInvalid;
    if(category(t)!=1)return t;
    return fraction(t.value,t.timescale,scale,t.epoch,t.flags,method,t.timescale,0);
}
int32_t CMTimeCompare(CMTime a,CMTime b) {
    int ac=category(a),bc=category(b);
    if(ac!=bc)return ac<bc?-1:1;
    if(ac!=1)return 0;
    if(a.epoch!=b.epoch)return a.epoch<b.epoch?-1:1;
    __int128 left=(__int128)a.value*b.timescale,right=(__int128)b.value*a.timescale;
    return left<right?-1:left>right?1:0;
}
static int32_t gcd(int32_t a,int32_t b) { while(b){int32_t r=a%b;a=b;b=r;}return a; }
static uint64_t wideGCD(uint64_t a,uint64_t b) {
    while (b) {
        uint64_t remainder=a%b;
        a=b;
        b=remainder;
    }
    return a;
}
CMTime CMTimeMinimum(CMTime a,CMTime b) { return CMTimeCompare(a,b)<=0 ? a : b; }
CMTime CMTimeMaximum(CMTime a,CMTime b) { return CMTimeCompare(a,b)>=0 ? a : b; }
static CMTime arithmetic(CMTime a,CMTime b,int subtract) {
    int ac=category(a),bc=category(b);
    if(ac==4 || bc==4)return kCMTimeInvalid;
    int ai=ac==0?-1:ac==3?1:0,bi=bc==0?-1:bc==3?1:0;
    if(subtract)bi=-bi;
    if(ai || bi) {
        if(ai && bi && ai!=bi)return kCMTimeInvalid;
        return (ai?ai:bi)<0?kCMTimeNegativeInfinity:kCMTimePositiveInfinity;
    }
    if(ac==2 || bc==2)return kCMTimeIndefinite;
    if(a.epoch && b.epoch && a.epoch!=b.epoch)return kCMTimeInvalid;
    int64_t epoch=a.epoch==b.epoch?0:(a.epoch?a.epoch:b.epoch);
    int64_t lcm=(int64_t)(a.timescale/gcd(a.timescale,b.timescale))*b.timescale;
    int32_t scale=lcm>INT32_MAX?INT32_MAX:(int32_t)lcm;
    __int128 n=(__int128)a.value*b.timescale+(subtract?-1:1)*(__int128)b.value*a.timescale;
    return fraction(n,(__int128)a.timescale*b.timescale,scale,epoch,a.flags|b.flags,kCMTimeRoundingMethod_Default,scale,1);
}
CMTime CMTimeAdd(CMTime a,CMTime b) { return arithmetic(a,b,0); }
CMTime CMTimeSubtract(CMTime a,CMTime b) { return arithmetic(a,b,1); }
CMTime CMTimeAbsoluteValue(CMTime t) {
    int c=category(t);
    if(c==4)return kCMTimeInvalid;
    if(c==0) {
        t.flags=(t.flags&~kCMTimeFlags_NegativeInfinity)|kCMTimeFlags_PositiveInfinity;
        return t;
    }
    if(c!=1 || t.value>=0)return t;
    if(t.value!=INT64_MIN) { t.value=-t.value;return t; }
    return fraction(-(__int128)t.value,t.timescale,t.timescale,t.epoch,t.flags,
                    kCMTimeRoundingMethod_Default,t.timescale,1);
}

/* The finite product has at most 64 + 53 + 31 significant bits before
 * division. Three limbs keep that product exact, including values above
 * double's integer precision. They are divided by the input timescale
 * before applying the multiplier's binary exponent and default rounding. */
static unsigned timeProductBits(const uint64_t words[3]) {
    for(int i=2;i>=0;--i)
        if(words[i])return (unsigned)i*64+64-__builtin_clzll(words[i]);
    return 0;
}
static uint64_t timeProductShifted(const uint64_t words[3],unsigned shift) {
    unsigned index=shift/64,bits=shift%64;
    if(index>=3)return 0;
    uint64_t value=words[index]>>bits;
    if(bits && index+1<3)value|=words[index+1]<<(64-bits);
    return value;
}
static int timeProductHasLowBits(const uint64_t words[3],unsigned bits) {
    for(unsigned i=0;i<3 && bits;++i) {
        unsigned count=bits<64?bits:64;
        if(words[i] & (count==64?UINT64_MAX:((UINT64_C(1)<<count)-1)))return 1;
        bits-=count;
    }
    return 0;
}
static int timeFloatProduct(CMTime t,uint64_t mantissa,int exponent,int32_t scale,
                            int negative,int *rounded,int64_t *value) {
    uint64_t magnitude=t.value<0?(uint64_t)(-(__int128)t.value):(uint64_t)t.value;
    if(!magnitude || !mantissa) { *value=0;return 1; }
    __uint128_t product=(__uint128_t)magnitude*mantissa;
    __uint128_t low=(__uint128_t)(uint64_t)product*(uint32_t)scale;
    __uint128_t high=(product>>64)*(uint32_t)scale+(low>>64);
    uint64_t words[3]={(uint64_t)low,(uint64_t)high,(uint64_t)(high>>64)};
    uint64_t result,limit=negative?UINT64_C(1)<<63:INT64_MAX;
    if(exponent>=0) {
        __uint128_t n=((__uint128_t)words[1]<<64)|words[0];
        if(words[2] || exponent>=128 || n>(~(__uint128_t)0>>exponent)) {
            uint64_t d=(uint32_t)t.timescale;
            uint64_t remainder=(uint64_t)(product%d)*(uint32_t)scale%d,base=2%d;
            for(unsigned power=(unsigned)exponent;power;power>>=1) {
                if(power&1)remainder=remainder*base%d;
                base=base*base%d;
            }
            if(remainder)*rounded=1;
            return 0;
        }
        n<<=exponent;
        __uint128_t q=n/(uint32_t)t.timescale;
        uint32_t remainder=(uint32_t)(n%(uint32_t)t.timescale);
        if(remainder)*rounded=1;
        if((uint64_t)remainder*2>=(uint32_t)t.timescale)++q;
        if(q>limit)return 0;
        result=(uint64_t)q;
    } else {
        uint32_t remainder=0;
        for(int i=2;i>=0;--i) {
            __uint128_t n=((__uint128_t)remainder<<64)|words[i];
            words[i]=(uint64_t)(n/(uint32_t)t.timescale);
            remainder=(uint32_t)(n%(uint32_t)t.timescale);
        }
        unsigned shift=(unsigned)-exponent;
        if(remainder || timeProductHasLowBits(words,shift))*rounded=1;
        if(timeProductBits(words)>shift+64)return 0;
        result=timeProductShifted(words,shift);
        if(timeProductShifted(words,shift-1)&1) {
            if(result==UINT64_MAX)return 0;
            ++result;
        }
        if(result>limit)return 0;
    }
    *value=negative?(result==(UINT64_C(1)<<63)?INT64_MIN:-(int64_t)result):(int64_t)result;
    return 1;
}
CMTime CMTimeMultiply(CMTime time,int32_t multiplier) {
    int kind=category(time);
    if (kind==4) return kCMTimeInvalid;
    if (kind==2) return kCMTimeIndefinite;
    if (kind!=1) {
        if (!multiplier) return kCMTimeInvalid;
        CMTime result=(kind==0)!=(multiplier<0) ? kCMTimeNegativeInfinity : kCMTimePositiveInfinity;
        result.flags|=time.flags & kCMTimeFlags_HasBeenRounded;
        return result;
    }
    return fraction((__int128)time.value*multiplier,time.timescale,time.timescale,time.epoch,time.flags,
                    kCMTimeRoundingMethod_RoundHalfAwayFromZero,time.timescale,1);
}
CMTime CMTimeMultiplyByRatio(CMTime time,int32_t multiplier,int32_t divisor) {
    int kind=category(time);
    if (kind==4) return kCMTimeInvalid;
    if (kind==2) return kCMTimeIndefinite;
    if (kind!=1) return CMTimeMultiply(time,divisor<0 ? (multiplier<0)-(multiplier>0) : multiplier);
    __int128 numerator=(__int128)time.value*multiplier;
    if (!divisor) {
        if (!numerator) return kCMTimeInvalid;
        CMTime infinite=numerator<0 ? kCMTimeNegativeInfinity : kCMTimePositiveInfinity;
        infinite.flags|=time.flags&kCMTimeFlags_HasBeenRounded;
        return infinite;
    }
    int64_t magnitude=divisor;
    if (magnitude<0) {
        numerator=-numerator;
        magnitude=-magnitude;
    }
    uint64_t denominator=(uint64_t)time.timescale*(uint64_t)magnitude;
    uint64_t remainder=(uint64_t)((numerator<0 ? -numerator : numerator)%denominator);
    uint64_t common=wideGCD(remainder,denominator);
    numerator/=common;
    denominator/=common;
    __uint128_t preferred=(__uint128_t)(denominator/wideGCD(denominator,time.timescale))*time.timescale;
    int32_t scale=denominator<=INT32_MAX ? (int32_t)denominator : INT32_MAX;
    if (preferred<=INT32_MAX) {
        __int128 exact=numerator*(int64_t)(preferred/denominator);
        if (exact>=INT64_MIN && exact<=INT64_MAX) scale=(int32_t)preferred;
    }
    return fraction(numerator,denominator,scale,time.epoch,time.flags,
                    kCMTimeRoundingMethod_Default,time.timescale,1);
}
CMTime CMTimeMultiplyByFloat64(CMTime t,double multiplier) {
    int c=category(t);
    if(c==4 || __builtin_isnan(multiplier))return kCMTimeInvalid;
    if(c==2)return kCMTimeIndefinite;
    int negative=(c==0 || (c==1 && t.value<0))!=(__builtin_signbit(multiplier)!=0);
    if(c==0 || c==3 || __builtin_isinf(multiplier)) {
        if(multiplier==0 || (c==1 && t.value==0))return kCMTimeInvalid;
        CMTime result=negative?kCMTimeNegativeInfinity:kCMTimePositiveInfinity;
        result.flags|=t.flags&kCMTimeFlags_HasBeenRounded;
        return result;
    }
    uint64_t bits;
    memcpy(&bits,&multiplier,sizeof(bits));
    unsigned encoded=(unsigned)((bits>>52)&0x7ff);
    uint64_t mantissa=bits&UINT64_C(0x000fffffffffffff);
    int exponent=encoded?(int)encoded-1075:-1074;
    if(encoded)mantissa|=UINT64_C(1)<<52;
    int32_t scale=t.timescale;
    while(scale<65536)scale*=2;
    int rounded=(t.flags&kCMTimeFlags_HasBeenRounded)!=0;
    for(;;) {
        int64_t value;
        if(timeFloatProduct(t,mantissa,exponent,scale,negative,&rounded,&value))
            return (CMTime){value,scale,kCMTimeFlags_Valid|(rounded?kCMTimeFlags_HasBeenRounded:0),t.epoch};
        if(scale==1) {
            CMTime result=negative?kCMTimeNegativeInfinity:kCMTimePositiveInfinity;
            result.flags|=rounded?kCMTimeFlags_HasBeenRounded:0;
            return result;
        }
        scale/=2;
    }
}
static int rangeValid(CMTimeRange r) {
    return (r.start.flags&kCMTimeFlags_Valid) && (r.duration.flags&kCMTimeFlags_Valid) && !r.duration.epoch && r.duration.value>=0;
}
CMTimeRange CMTimeRangeMake(CMTime start,CMTime duration) { return (CMTimeRange){start,duration}; }
CMTimeRange CMTimeRangeFromTimeToTime(CMTime start,CMTime end) {
    if(start.epoch!=end.epoch)return kCMTimeRangeInvalid;
    return CMTimeRangeMake(start,CMTimeSubtract(end,start));
}
CMTime CMTimeRangeGetEnd(CMTimeRange r) { return rangeValid(r)?CMTimeAdd(r.start,r.duration):kCMTimeInvalid; }
CMTime CMTimeClampToRange(CMTime time,CMTimeRange range) {
    if (category(time)==4 || !rangeValid(range) || CMTimeCompare(range.duration,kCMTimeZero)==0)
        return kCMTimeInvalid;
    CMTime end=CMTimeRangeGetEnd(range);
    return category(end)==4 ? kCMTimeInvalid : CMTimeMinimum(CMTimeMaximum(time,range.start),end);
}
bool CMTimeRangeEqual(CMTimeRange a,CMTimeRange b) { return CMTimeCompare(a.start,b.start)==0 && CMTimeCompare(a.duration,b.duration)==0; }
static int rangesCompatible(CMTimeRange a,CMTimeRange b) { return rangeValid(a)&&rangeValid(b)&&a.start.epoch==b.start.epoch; }
CMTimeRange CMTimeRangeGetUnion(CMTimeRange a,CMTimeRange b) {
    if(!rangesCompatible(a,b))return kCMTimeRangeInvalid;
    CMTime start=CMTimeCompare(a.start,b.start)<=0?a.start:b.start;
    CMTime ae=CMTimeRangeGetEnd(a),be=CMTimeRangeGetEnd(b),end=CMTimeCompare(ae,be)>=0?ae:be;
    return CMTimeRangeFromTimeToTime(start,end);
}
CMTimeRange CMTimeRangeGetIntersection(CMTimeRange a,CMTimeRange b) {
    if(!rangesCompatible(a,b))return kCMTimeRangeInvalid;
    CMTime start=CMTimeCompare(a.start,b.start)>=0?a.start:b.start;
    CMTime ae=CMTimeRangeGetEnd(a),be=CMTimeRangeGetEnd(b),end=CMTimeCompare(ae,be)<=0?ae:be;
    return CMTimeCompare(end,start)<0?CMTimeRangeMake(start,kCMTimeZero):CMTimeRangeFromTimeToTime(start,end);
}
bool CMTimeRangeContainsTime(CMTimeRange r,CMTime t) {
    return rangeValid(r) && t.epoch==r.start.epoch && category(t)==1 && CMTimeCompare(t,r.start)>=0 && CMTimeCompare(t,CMTimeRangeGetEnd(r))<0;
}
bool CMTimeRangeContainsTimeRange(CMTimeRange a,CMTimeRange b) {
    return rangesCompatible(a,b) && CMTimeCompare(b.start,a.start)>=0 && CMTimeCompare(CMTimeRangeGetEnd(b),CMTimeRangeGetEnd(a))<=0;
}

/* Composition mappings reduce every integer factor before multiplying. No
 * floating-point round trip may move an edit boundary to a neighbouring tick. */
const CMTimeMapping kCMTimeMappingInvalid={{{0},{0}},{{0},{0}}};
static int mappingFinite(CMTime t){return (t.flags&kCMTimeFlags_Valid) && !(t.flags&kCMTimeFlags_ImpliedValueFlagsMask) && t.timescale>0 && !t.epoch;}
CMTime CMTimeMapDurationFromRangeToRange(CMTime time,CMTimeRange source,CMTimeRange target) {
    if(!mappingFinite(time)||!mappingFinite(source.duration)||!mappingFinite(target.duration)||source.duration.value<=0||target.duration.value<0)return kCMTimeInvalid;
    int negative=time.value<0;uint64_t magnitude=negative?0-(uint64_t)time.value:(uint64_t)time.value;
    uint64_t a[]={magnitude,(uint64_t)target.duration.value,(uint64_t)source.duration.timescale};
    uint64_t b[]={(uint64_t)time.timescale,(uint64_t)target.duration.timescale,(uint64_t)source.duration.value};
    for(unsigned i=0;i<3;++i)for(unsigned j=0;j<3;++j){uint64_t gcd=wideGCD(a[i],b[j]);if(gcd){a[i]/=gcd;b[j]/=gcd;}}
    __uint128_t numerator=1,denominator=1;
    for(unsigned i=0;i<3;++i){if(a[i] && numerator>(~(__uint128_t)0)/a[i])return kCMTimeInvalid;numerator*=a[i];denominator*=b[i];}
    if(numerator>(negative?((__uint128_t)INT64_MAX+1):INT64_MAX)||!denominator||denominator>INT32_MAX)return kCMTimeInvalid;
    int64_t value=negative?(int64_t)(0-(uint64_t)numerator):(int64_t)numerator;
    CMTime result=CMTimeMake(value,(int32_t)denominator);result.flags|=(time.flags|source.duration.flags|target.duration.flags)&kCMTimeFlags_HasBeenRounded;return result;
}
CMTime CMTimeMapTimeFromRangeToRange(CMTime time,CMTimeRange source,CMTimeRange target) {
    if(!mappingFinite(time)||!mappingFinite(source.start)||!mappingFinite(target.start))return kCMTimeInvalid;
    return CMTimeAdd(target.start,CMTimeMapDurationFromRangeToRange(CMTimeSubtract(time,source.start),source,target));
}
CMTimeMapping CMTimeMappingMake(CMTimeRange source,CMTimeRange target){
    if(!rangeValid(source)||!rangeValid(target)||!mappingFinite(source.start)||!mappingFinite(source.duration)||!mappingFinite(target.start)||!mappingFinite(target.duration))return kCMTimeMappingInvalid;
    return (CMTimeMapping){source,target};
}
CMTimeMapping CMTimeMappingMakeEmpty(CMTimeRange target){
    if(!rangeValid(target)||!mappingFinite(target.start)||!mappingFinite(target.duration))return kCMTimeMappingInvalid;
    return (CMTimeMapping){kCMTimeRangeInvalid,target};
}

const CFStringRef kCMTimeValueKey = (CFStringRef)@"value";
const CFStringRef kCMTimeScaleKey = (CFStringRef)@"timescale";
const CFStringRef kCMTimeFlagsKey = (CFStringRef)@"flags";
const CFStringRef kCMTimeEpochKey = (CFStringRef)@"epoch";
const CFStringRef kCMTimeRangeStartKey = (CFStringRef)@"start";
const CFStringRef kCMTimeRangeDurationKey = (CFStringRef)@"duration";

/* CFDictionary retains its entries. Consume each created value even if an
 * earlier allocation failed, so the complete representation is all or nothing. */
static CFDictionaryRef takeTimeDictionary(CFAllocatorRef allocator, const void **keys,
                                          const void **values, size_t count) {
    size_t i = 0;
    while (i < count && values[i]) ++i;
    CFDictionaryRef result = i == count
        ? CFDictionaryCreate(allocator, keys, values, (CFIndex)count,
                             &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks)
        : NULL;
    for (i = 0; i < count; ++i) {
        if (values[i]) CFRelease(values[i]);
    }
    return result;
}

CFDictionaryRef CMTimeCopyAsDictionary(CMTime time, CFAllocatorRef allocator) {
    const void *keys[] = {kCMTimeValueKey, kCMTimeScaleKey, kCMTimeFlagsKey, kCMTimeEpochKey};
    int64_t flags = time.flags;
    const void *values[] = {
        CFNumberCreate(allocator, kCFNumberSInt64Type, &time.value),
        CFNumberCreate(allocator, kCFNumberSInt32Type, &time.timescale),
        CFNumberCreate(allocator, kCFNumberSInt64Type, &flags),
        CFNumberCreate(allocator, kCFNumberSInt64Type, &time.epoch)
    };
    return takeTimeDictionary(allocator, keys, values, 4);
}

static bool readTimeInteger(CFDictionaryRef dictionary, CFStringRef key,
                            CFNumberType type, void *destination) {
    CFNumberRef number = CFDictionaryGetValue(dictionary, key);
    return number && CFGetTypeID(number) == CFNumberGetTypeID()
                  && CFNumberGetValue(number, type, destination);
}

static bool readTimeDictionary(CFDictionaryRef dictionary, CMTime *time) {
    int64_t flags = 0;
    if (!dictionary || CFGetTypeID(dictionary) != CFDictionaryGetTypeID()
        || !readTimeInteger(dictionary, kCMTimeValueKey, kCFNumberSInt64Type, &time->value)
        || !readTimeInteger(dictionary, kCMTimeScaleKey, kCFNumberSInt32Type, &time->timescale)
        || !readTimeInteger(dictionary, kCMTimeFlagsKey, kCFNumberSInt64Type, &flags)
        || flags < 0 || flags > UINT32_MAX
        || !readTimeInteger(dictionary, kCMTimeEpochKey, kCFNumberSInt64Type, &time->epoch)) {
        return false;
    }
    time->flags = (CMTimeFlags)flags;
    return true;
}

CMTime CMTimeMakeFromDictionary(CFDictionaryRef dictionary) {
    CMTime time;
    return readTimeDictionary(dictionary, &time) ? time : kCMTimeInvalid;
}

CFDictionaryRef CMTimeRangeCopyAsDictionary(CMTimeRange range, CFAllocatorRef allocator) {
    const void *keys[] = {kCMTimeRangeStartKey, kCMTimeRangeDurationKey};
    const void *values[] = {CMTimeCopyAsDictionary(range.start, allocator),
                            CMTimeCopyAsDictionary(range.duration, allocator)};
    return takeTimeDictionary(allocator, keys, values, 2);
}

CMTimeRange CMTimeRangeMakeFromDictionary(CFDictionaryRef dictionary) {
    CMTimeRange range;
    if (!dictionary || CFGetTypeID(dictionary) != CFDictionaryGetTypeID()
        || !readTimeDictionary(CFDictionaryGetValue(dictionary, kCMTimeRangeStartKey), &range.start)
        || !readTimeDictionary(CFDictionaryGetValue(dictionary, kCMTimeRangeDurationKey), &range.duration)
        || !rangeValid(range)) {
        return kCMTimeRangeInvalid;
    }
    return range;
}

/* The largest finite time has 19 integer digits. The two signed integer
 * fields, display seconds, flags and epoch fit together in 128 bytes. */
static void formatTime(CMTime time, char buffer[128]) {
    static const char *const special[] = {"-INFINITY", NULL, "INDEFINITE", "+INFINITY", "INVALID"};
    const char *name = special[category(time)];
    if (name) {
        snprintf(buffer, 128, "{%s}", name);
        return;
    }
    char epoch[40] = "";
    if (time.epoch) snprintf(epoch, sizeof(epoch), ", epoch %lld", (long long)time.epoch);
    const char *rounded = time.flags & kCMTimeFlags_HasBeenRounded ? ", rounded" : "";
    snprintf(buffer, 128, "{%lld/%d = %.3f%s%s}", (long long)time.value, time.timescale,
             CMTimeGetSeconds(time), epoch, rounded);
}

CFStringRef CMTimeCopyDescription(CFAllocatorRef allocator, CMTime time) {
    char buffer[128];
    formatTime(time, buffer);
    return CFStringCreateWithCString(allocator, buffer, kCFStringEncodingUTF8);
}

void CMTimeShow(CMTime time) {
    char buffer[128];
    formatTime(time,buffer);
    fprintf(stderr,"%s\n",buffer);
}

CFStringRef CMTimeRangeCopyDescription(CFAllocatorRef allocator, CMTimeRange range) {
    char start[128], duration[128], buffer[260];
    formatTime(range.start, start);
    formatTime(range.duration, duration);
    snprintf(buffer, sizeof(buffer), "{%s, %s}", start, duration);
    return CFStringCreateWithCString(allocator, buffer, kCFStringEncodingUTF8);
}
