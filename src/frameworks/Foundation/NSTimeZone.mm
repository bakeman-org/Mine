/* SPDX-License-Identifier: MIT */
#import <Foundation/NSNotification.h>
#import "MineICU.hpp"
#import <Foundation/NSLocale.h>
#import <Foundation/NSTimeZone.h>
#include <memory>
#include <unicode/ucal.h>
#include <unicode/uenum.h>
using namespace mine::intl;
namespace {
using Calendar = std::unique_ptr<UCalendar, decltype(&ucal_close)>;
Calendar calendar(NSString *zone, NSDate *date) {
    Units id = units(zone);
    UErrorCode status = U_ZERO_ERROR;
    Calendar cal(ucal_open(id.data(), id.size(), "en_US_POSIX", UCAL_GREGORIAN, &status),
                 ucal_close);
    if (cal && date)
        ucal_setMillis(cal.get(), date.timeIntervalSince1970 * 1000, &status);
    if (U_FAILURE(status))
        cal.reset();
    return cal;
}
NSInteger offset(NSString *name, NSDate *date, bool daylightOnly) {
    auto cal = calendar(name, date);
    if (!cal)
        return 0;
    UErrorCode e = U_ZERO_ERROR;
    int daylight = ucal_get(cal.get(), UCAL_DST_OFFSET, &e);
    int raw = daylightOnly ? 0 : ucal_get(cal.get(), UCAL_ZONE_OFFSET, &e);
    return U_SUCCESS(e) ? (raw + daylight) / 1000 : 0;
}
NSTimeZone *systemZone, *userZone;
} // namespace
@implementation NSTimeZone
+ (NSTimeZone *)timeZoneWithName:(NSString *)name {
    return [[[self alloc] initWithName:name] autorelease];
}
- (instancetype)initWithName:(NSString *)name {
    if (!(self = [super init]))
        return nil;
    if (!name.length) {
        [self release];
        return nil;
    }
    Units input = units(name);
    UBool system = false;
    NSString *canonical = output([&](UChar *out, int32_t n, UErrorCode *e) {
        return ucal_getCanonicalTimeZoneID(input.data(), input.size(), out, n, &system, e);
    });
    if (!canonical || [canonical isEqual:@"Etc/Unknown"]) {
        [self release];
        return nil;
    }
    _name = [name copy];
    return self;
}
+ (NSTimeZone *)timeZoneForSecondsFromGMT:(NSInteger)s {
    if (s < -18 * 3600 || s > 18 * 3600)
        return nil;
    if (!s)
        return [self timeZoneWithName:@"GMT"];
    NSInteger n = s < 0 ? -s : s;
    NSString *name =
        [NSString stringWithFormat:@"GMT%c%02ld:%02ld", s < 0 ? '-' : '+', n / 3600, (n / 60) % 60];
    if (n % 60)
        name = [name stringByAppendingFormat:@":%02ld", n % 60];
    return [self timeZoneWithName:name];
}
+ (NSTimeZone *)systemTimeZone {
    @synchronized(NSTimeZone.class) {
        if (!systemZone) {
            const char *env = getenv("TZ");
            NSTimeZone *z = nil;
            if (env && *env)
                z = [self
                    timeZoneWithName:[NSString stringWithUTF8String:*env == ':' ? env + 1 : env]];
            if (!z) {
                NSString *id = output([](UChar *p, int32_t n, UErrorCode *e) {
                    return ucal_getDefaultTimeZone(p, n, e);
                });
                z = [self timeZoneWithName:id];
            }
            systemZone = [(z ?: [self timeZoneWithName:@"GMT"]) retain];
        }
        return [[systemZone retain] autorelease];
    }
}
+ (void)resetSystemTimeZone {
    BOOL changed;
    @synchronized(NSTimeZone.class) {
        NSTimeZone *previous=systemZone;
        systemZone=nil;
        changed=previous && ![previous.name isEqual:[self systemTimeZone].name];
        [previous release];
    }
    if(changed) [NSNotificationCenter.defaultCenter postNotificationName:NSSystemTimeZoneDidChangeNotification object:nil];
}
+ (NSTimeZone *)defaultTimeZone {
    @synchronized(NSTimeZone.class) {
        return userZone ? [[userZone retain] autorelease] : [self systemTimeZone];
    }
}
+ (NSTimeZone *)localTimeZone {
    return [self defaultTimeZone];
}
+ (void)setDefaultTimeZone:(NSTimeZone *)zone {
    @synchronized(NSTimeZone.class) {
        NSTimeZone *old = userZone;
        userZone = [zone copy];
        [old release];
    }
}
+ (NSArray *)knownTimeZoneNames {
    UErrorCode e = U_ZERO_ERROR;
    UEnumeration *all = ucal_openTimeZoneIDEnumeration(UCAL_ZONE_TYPE_ANY, NULL, NULL, &e);
    NSMutableArray *names = [NSMutableArray array];
    if (all) {
        int32_t n;
        while (const UChar *s = uenum_unext(all, &n, &e))
            [names addObject:string(s, n)];
        uenum_close(all);
    }
    return [[names copy] autorelease];
}
+ (NSString *)timeZoneDataVersion {
    UErrorCode e = U_ZERO_ERROR;
    const char *v = ucal_getTZDataVersion(&e);
    return v && U_SUCCESS(e) ? [NSString stringWithUTF8String:v] : nil;
}
+ (NSDictionary *)abbreviationDictionary {
    return @{
        @"UTC" : @"UTC",
        @"GMT" : @"GMT",
        @"EST" : @"America/New_York",
        @"EDT" : @"America/New_York",
        @"CST" : @"America/Chicago",
        @"CDT" : @"America/Chicago",
        @"MST" : @"America/Denver",
        @"MDT" : @"America/Denver",
        @"PST" : @"America/Los_Angeles",
        @"PDT" : @"America/Los_Angeles",
        @"JST" : @"Asia/Tokyo",
        @"CET" : @"Europe/Paris",
        @"CEST" : @"Europe/Paris"
    };
}
+ (NSTimeZone *)timeZoneWithAbbreviation:(NSString *)a {
    NSString *name = self.abbreviationDictionary[a];
    return [self timeZoneWithName:name ?: a];
}
- (NSInteger)secondsFromGMTForDate:(NSDate *)d {
    return offset(_name, d, false);
}
- (NSInteger)secondsFromGMT {
    return [self secondsFromGMTForDate:NSDate.date];
}
- (NSTimeInterval)daylightSavingTimeOffsetForDate:(NSDate *)d {
    return offset(_name, d, true);
}
- (NSTimeInterval)daylightSavingTimeOffset {
    return [self daylightSavingTimeOffsetForDate:NSDate.date];
}
- (BOOL)isDaylightSavingTimeForDate:(NSDate *)d {
    return [self daylightSavingTimeOffsetForDate:d] != 0;
}
- (BOOL)isDaylightSavingTime {
    return [self isDaylightSavingTimeForDate:NSDate.date];
}
- (NSDate *)nextDaylightSavingTimeTransitionAfterDate:(NSDate *)d {
    auto cal = calendar(_name, d);
    if (!cal)
        return nil;
    UErrorCode e = U_ZERO_ERROR;
    UDate transition = 0;
    // A change in standard offset can occur without changing daylight saving.
    for (;;) {
        int before = ucal_get(cal.get(), UCAL_DST_OFFSET, &e);
        if (!ucal_getTimeZoneTransitionDate(cal.get(), UCAL_TZ_TRANSITION_NEXT, &transition, &e) ||
            U_FAILURE(e))
            return nil;
        ucal_setMillis(cal.get(), transition, &e);
        int after = ucal_get(cal.get(), UCAL_DST_OFFSET, &e);
        if (U_FAILURE(e))
            return nil;
        if (before != after)
            return [NSDate dateWithTimeIntervalSince1970:transition / 1000.0];
    }
}
- (NSDate *)nextDaylightSavingTimeTransition {
    return [self nextDaylightSavingTimeTransitionAfterDate:NSDate.date];
}
- (NSString *)localizedName:(NSTimeZoneNameStyle)style locale:(NSLocale *)locale {
    auto cal = calendar(_name, nil);
    if (!cal)
        return nil;
    UCalendarDisplayNameType kind =
        style == NSTimeZoneNameStyleDaylightSaving        ? UCAL_DST
        : style == NSTimeZoneNameStyleShortDaylightSaving ? UCAL_SHORT_DST
        : style == NSTimeZoneNameStyleShortStandard || style == NSTimeZoneNameStyleShortGeneric
            ? UCAL_SHORT_STANDARD
            : UCAL_STANDARD;
    const char *id = (locale ?: NSLocale.currentLocale).localeIdentifier.UTF8String;
    return output([&](UChar *p, int32_t n, UErrorCode *e) {
        return ucal_getTimeZoneDisplayName(cal.get(), kind, id, p, n, e);
    });
}
- (NSString *)abbreviationForDate:(NSDate *)d {
    return [self
        localizedName:[self isDaylightSavingTimeForDate:d] ? NSTimeZoneNameStyleShortDaylightSaving
                                                           : NSTimeZoneNameStyleShortStandard
               locale:[NSLocale localeWithLocaleIdentifier:@"en_US"]];
}
- (NSString *)abbreviation {
    return [self abbreviationForDate:NSDate.date];
}
- (BOOL)isEqualToTimeZone:(NSTimeZone *)o {
    return o && [_name isEqual:o.name];
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:NSTimeZone.class] && [self isEqualToTimeZone:o];
}
- (NSUInteger)hash {
    return _name.hash;
}
- (NSString *)description {
    return _name;
}
- (id)copyWithZone:(NSZone *)z {
    return [self retain];
}
- (void)dealloc {
    [_name release];
    [super dealloc];
}
@end

NSString *const NSSystemTimeZoneDidChangeNotification=@"NSSystemTimeZoneDidChangeNotification";
