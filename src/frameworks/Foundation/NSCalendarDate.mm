/* SPDX-License-Identifier: MIT */
#import "MineICU.hpp"
#import <Foundation/NSCalendarDate.h>
#import <Foundation/NSDateFormatter.h>
#import <Foundation/NSCalendar.h>
#include <cmath>
#include <memory>
#include <unicode/ucal.h>
#include <unicode/udat.h>

using namespace mine::intl;
namespace {
NSString *const defaultFormat = @"%Y-%m-%d %H:%M:%S %z";
using Calendar = std::unique_ptr<UCalendar, decltype(&ucal_close)>;
using Format = std::unique_ptr<UDateFormat, decltype(&udat_close)>;

Calendar gregorian(NSTimeZone *zone, double epoch, UErrorCode *status) {
    auto name = units(zone.name);
    Calendar calendar(ucal_open(name.data(), (int32_t)name.size(), "en_US_POSIX", UCAL_GREGORIAN, status), ucal_close);
    if (U_FAILURE(*status) || !calendar) return Calendar(nullptr, ucal_close);
    ucal_setGregorianChange(calendar.get(), -8.64e15, status);
    ucal_setMillis(calendar.get(), epoch * 1000, status);
    if (U_FAILURE(*status)) calendar.reset();
    return calendar;
}

void appendLiteral(NSMutableString *pattern, NSString *literal) {
    if (!literal.length) return;
    if ([literal isEqualToString:@"'"]) { [pattern appendString:@"''"]; return; }
    [pattern appendString:@"'"];
    for (NSUInteger i = 0; i < literal.length; ++i) {
        unichar ch = [literal characterAtIndex:i];
        if (ch == '\'') [pattern appendString:@"''"];
        else [pattern appendString:[NSString stringWithCharacters:&ch length:1]];
    }
    [pattern appendString:@"'"];
}

NSString *calendarPattern(NSString *format, NSDictionary *locale, unsigned depth, BOOL *hasZone) {
    if (depth > 4) return nil;
    NSMutableString *pattern = [NSMutableString string];
    NSUInteger position = 0;
    while (position < format.length) {
        NSUInteger start = position;
        while (position < format.length && [format characterAtIndex:position] != '%') ++position;
        appendLiteral(pattern, [format substringWithRange:NSMakeRange(start, position - start)]);
        if (position == format.length) break;
        start = position++;
        if (position == format.length) { appendLiteral(pattern, @"%"); break; }
        NSUInteger width = 0;
        unichar specifier = [format characterAtIndex:position++];
        while (specifier >= '0' && specifier <= '9' && position < format.length) {
            if (width > 32) return nil;
            width = width * 10 + specifier - '0';
            specifier = [format characterAtIndex:position++];
        }
        NSString *field = nil, *nestedFormat = nil;
        switch (specifier) {
        case 'Y': field = @"yyyy"; break;
        case 'y': field = @"yy"; break;
        case 'm': field = @"MM"; break;
        case 'b': case 'h': field = @"MMM"; width = 0; break;
        case 'B': field = @"MMMM"; width = 0; break;
        case 'd': field = @"dd"; break;
        case 'e': field = @"d"; break;
        case 'j': field = @"DDD"; break;
        case 'a': field = @"EEE"; width = 0; break;
        case 'A': field = @"EEEE"; width = 0; break;
        case 'w': field = @"e"; break;
        case 'H': field = @"HH"; break;
        case 'I': field = @"hh"; break;
        case 'M': field = @"mm"; break;
        case 'S': field = @"ss"; break;
        case 'F': field = @"SSS"; break;
        case 'p': field = @"a"; width = 0; break;
        case 'z': *hasZone = YES; field = @"Z"; width = 0; break;
        case 'Z': *hasZone = YES; field = @"z"; width = 0; break;
        case 'c': nestedFormat = locale[@"NSTimeDateFormatString"] ?: @"%A, %B %d, %Y %H:%M:%S %Z"; break;
        case 'x': nestedFormat = locale[@"NSDateFormatString"] ?: @"%A, %B %d, %Y"; break;
        case 'X': nestedFormat = locale[@"NSTimeFormatString"] ?: @"%H:%M:%S"; break;
        case '%': appendLiteral(pattern, @"%"); continue;
        default: appendLiteral(pattern, [format substringWithRange:NSMakeRange(start, position - start)]); continue;
        }
        if (nestedFormat) {
            if (![nestedFormat isKindOfClass:NSString.class]) return nil;
            field = calendarPattern(nestedFormat, locale, depth + 1, hasZone);
            width = 0;
        }
        if (!field || width > 32) return nil;
        if (width) {
            unichar unit = [field characterAtIndex:0];
            unichar repeated[32];
            for (NSUInteger i = 0; i < width; ++i) repeated[i] = unit;
            field = [NSString stringWithCharacters:repeated length:width];
        }
        [pattern appendString:field];
    }
    return pattern;
}

void applyCalendarSymbols(UDateFormat *formatter, NSDictionary *locale, UErrorCode *error) {
    struct Field { NSString *key; UDateFormatSymbolType type; int32_t first; int32_t count; };
    const Field fields[] = {{@"NSMonthNameArray", UDAT_MONTHS, 0, 12},
        {@"NSShortMonthNameArray", UDAT_SHORT_MONTHS, 0, 12}, {@"NSWeekDayNameArray", UDAT_WEEKDAYS, 1, 7},
        {@"NSShortWeekDayNameArray", UDAT_SHORT_WEEKDAYS, 1, 7}, {@"NSAMPMDesignation", UDAT_AM_PMS, 0, 2}};
    for (const auto &field : fields) {
        NSArray *items = locale[field.key];
        if (![items isKindOfClass:NSArray.class] || items.count != (NSUInteger)field.count) continue;
        for (int32_t i = 0; i < field.count; ++i) {
            NSString *value = items[i];
            if (![value isKindOfClass:NSString.class]) continue;
            auto text = units(value);
            udat_setSymbols(formatter, field.type, field.first + i, text.data(), (int32_t)text.size(), error);
        }
    }
}

Format calendarFormatter(NSString *format, NSTimeZone *zone, id locale, BOOL *hasZone) {
    NSDictionary *overrides = [locale isKindOfClass:NSDictionary.class] ? locale : nil;
    NSString *identifier = [locale isKindOfClass:NSLocale.class] ? [(NSLocale *)locale localeIdentifier] : @"en_US_POSIX";
    NSString *pattern = calendarPattern(format, overrides, 0, hasZone);
    if (!pattern) return Format(nullptr, udat_close);
    auto tz = units(zone.name), pat = units(pattern);
    UErrorCode status = U_ZERO_ERROR;
    const UChar empty = 0;
    Format formatter(udat_open(UDAT_PATTERN, UDAT_PATTERN, identifier.UTF8String,
        tz.data(), (int32_t)tz.size(), pat.empty() ? &empty : pat.data(), (int32_t)pat.size(), &status), udat_close);
    auto calendar = gregorian(zone, 0, &status);
    if (!formatter || !calendar || U_FAILURE(status)) return Format(nullptr, udat_close);
    ucal_setAttribute(calendar.get(), UCAL_FIRST_DAY_OF_WEEK, UCAL_SUNDAY);
    udat_setCalendar(formatter.get(), calendar.get());
    udat_setLenient(formatter.get(), false);
    applyCalendarSymbols(formatter.get(), overrides, &status);
    if (U_FAILURE(status)) formatter.reset();
    return formatter;
}

NSInteger component(NSCalendarDate *date, UCalendarDateFields field) {
    UErrorCode status = U_ZERO_ERROR;
    auto calendar = gregorian(date.timeZone, date.timeIntervalSince1970, &status);
    if (!calendar) return NSNotFound;
    int32_t value = ucal_get(calendar.get(), field, &status);
    return U_SUCCESS(status) ? value : NSNotFound;
}

constexpr UCalendarDateFields unitsOfDifference[] = {UCAL_YEAR, UCAL_MONTH, UCAL_DATE,
    UCAL_HOUR_OF_DAY, UCAL_MINUTE, UCAL_SECOND};
}

@implementation NSCalendarDate {
    NSString *_calendarFormat;
    NSTimeZone *_timeZone;
}
@synthesize calendarFormat = _calendarFormat, timeZone = _timeZone;
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)calendarDate { return [self date]; }
- (instancetype)initWithTimeIntervalSinceReferenceDate:(NSTimeInterval)interval {
    if ((self = [super initWithTimeIntervalSinceReferenceDate:interval])) {
        _calendarFormat = [defaultFormat copy];
        _timeZone = [NSTimeZone.defaultTimeZone copy];
    }
    return self;
}
+ (instancetype)dateWithYear:(NSInteger)year month:(NSUInteger)month day:(NSUInteger)day
    hour:(NSUInteger)hour minute:(NSUInteger)minute second:(NSUInteger)second timeZone:(NSTimeZone *)zone {
    return [[[self alloc] initWithYear:year month:month day:day hour:hour minute:minute second:second timeZone:zone] autorelease];
}
- (instancetype)initWithYear:(NSInteger)year month:(NSUInteger)month day:(NSUInteger)day
    hour:(NSUInteger)hour minute:(NSUInteger)minute second:(NSUInteger)second timeZone:(NSTimeZone *)zone {
    if (year < INT32_MIN || year > INT32_MAX || !month || month > 12 || !day || day > 31 ||
        hour > 23 || minute > 59 || second > 59) { [self release]; return nil; }
    zone = zone ?: NSTimeZone.defaultTimeZone;
    UErrorCode status = U_ZERO_ERROR;
    auto calendar = gregorian(zone, 0, &status);
    if (!calendar) { [self release]; return nil; }
    ucal_clear(calendar.get());
    ucal_setDateTime(calendar.get(), (int32_t)year, (int32_t)month - 1, (int32_t)day,
        (int32_t)hour, (int32_t)minute, (int32_t)second, &status);
    UDate time = ucal_getMillis(calendar.get(), &status);
    if (U_FAILURE(status) || !std::isfinite(time)) { [self release]; return nil; }
    if ((self = [self initWithTimeIntervalSince1970:time / 1000.0])) self.timeZone = zone;
    return self;
}
+ (instancetype)dateWithString:(NSString *)value calendarFormat:(NSString *)format {
    return [self dateWithString:value calendarFormat:format locale:nil];
}
+ (instancetype)dateWithString:(NSString *)value calendarFormat:(NSString *)format locale:(id)locale {
    return [[[self alloc] initWithString:value calendarFormat:format locale:locale] autorelease];
}
- (instancetype)initWithString:(NSString *)value {
    return [self initWithString:value calendarFormat:nil locale:nil];
}
- (instancetype)initWithString:(NSString *)value calendarFormat:(NSString *)format {
    return [self initWithString:value calendarFormat:format locale:nil];
}
- (instancetype)initWithString:(NSString *)value calendarFormat:(NSString *)format locale:(id)locale {
    format = format ?: defaultFormat;
    if (![value isKindOfClass:NSString.class] || !value.length) { [self release]; return nil; }
    NSTimeZone *zone = NSTimeZone.defaultTimeZone;
    BOOL hasZone = NO;
    auto formatter = calendarFormatter(format, zone, locale, &hasZone);
    if (!formatter) { [self release]; return nil; }
    UErrorCode status = U_ZERO_ERROR;
    Calendar calendar(ucal_clone(udat_getCalendar(formatter.get()), &status), ucal_close);
    if (!calendar || U_FAILURE(status)) { [self release]; return nil; }
    auto text = units(value);
    int32_t position = 0;
    udat_parseCalendar(formatter.get(), calendar.get(), text.data(), (int32_t)text.size(), &position, &status);
    UDate time = ucal_getMillis(calendar.get(), &status);
    if (U_FAILURE(status) || position != (int32_t)text.size() || !std::isfinite(time)) { [self release]; return nil; }
    if (hasZone) {
        NSString *parsedZone = output([&](UChar *dest, int32_t length, UErrorCode *error) {
            return ucal_getTimeZoneID(calendar.get(), dest, length, error);
        });
        zone = [NSTimeZone timeZoneWithName:parsedZone] ?: zone;
    }
    if ((self = [self initWithTimeIntervalSince1970:time / 1000.0])) {
        self.calendarFormat = format;
        self.timeZone = zone;
    }
    return self;
}
- (void)setCalendarFormat:(NSString *)format {
    NSString *old = _calendarFormat;
    _calendarFormat = [(format ?: defaultFormat) copy];
    [old release];
}
- (void)setTimeZone:(NSTimeZone *)zone {
    NSTimeZone *old = _timeZone;
    _timeZone = [(zone ?: NSTimeZone.defaultTimeZone) copy];
    [old release];
}
- (NSInteger)dayOfCommonEra {
    NSInteger julianDay = component(self, UCAL_JULIAN_DAY);
    return julianDay == NSNotFound ? NSNotFound : julianDay - 1721425;
}
- (NSInteger)dayOfMonth { return component(self, UCAL_DATE); }
- (NSInteger)dayOfWeek { return component(self, UCAL_DAY_OF_WEEK) - 1; }
- (NSInteger)dayOfYear { return component(self, UCAL_DAY_OF_YEAR); }
- (NSInteger)hourOfDay { return component(self, UCAL_HOUR_OF_DAY); }
- (NSInteger)minuteOfHour { return component(self, UCAL_MINUTE); }
- (NSInteger)monthOfYear { return component(self, UCAL_MONTH) + 1; }
- (NSInteger)secondOfMinute { return component(self, UCAL_SECOND); }
- (NSInteger)yearOfCommonEra { return component(self, UCAL_EXTENDED_YEAR); }
- (NSString *)descriptionWithCalendarFormat:(NSString *)format locale:(id)locale {
    BOOL hasZone = NO;
    auto formatter = calendarFormatter(format ?: _calendarFormat, _timeZone, locale, &hasZone);
    if (!formatter) return nil;
    return output([&](UChar *dest, int32_t length, UErrorCode *status) {
        return udat_format(formatter.get(), self.timeIntervalSince1970 * 1000.0, dest, length, NULL, status);
    });
}
- (NSString *)descriptionWithCalendarFormat:(NSString *)format {
    return [self descriptionWithCalendarFormat:format locale:nil];
}
- (NSString *)descriptionWithLocale:(id)locale { return [self descriptionWithCalendarFormat:nil locale:locale]; }
- (NSString *)description { return [self descriptionWithLocale:nil]; }
- (NSCalendarDate *)dateByAddingYears:(NSInteger)years months:(NSInteger)months days:(NSInteger)days
    hours:(NSInteger)hours minutes:(NSInteger)minutes seconds:(NSInteger)seconds {
    const NSInteger amounts[] = {years, months, days, hours, minutes, seconds};
    UErrorCode status = U_ZERO_ERROR;
    auto calendar = gregorian(_timeZone, self.timeIntervalSince1970, &status);
    if (!calendar) return nil;
    for (unsigned i = 0; i < 6; ++i) {
        if (amounts[i] < INT32_MIN || amounts[i] > INT32_MAX) return nil;
        ucal_add(calendar.get(), unitsOfDifference[i], (int32_t)amounts[i], &status);
    }
    UDate time = ucal_getMillis(calendar.get(), &status);
    if (U_FAILURE(status) || !std::isfinite(time)) return nil;
    return [[NSDate dateWithTimeIntervalSince1970:time / 1000.0] dateWithCalendarFormat:_calendarFormat timeZone:_timeZone];
}
- (void)years:(NSInteger *)years months:(NSInteger *)months days:(NSInteger *)days
    hours:(NSInteger *)hours minutes:(NSInteger *)minutes seconds:(NSInteger *)seconds sinceDate:(NSCalendarDate *)date {
    NSInteger *fields[] = {years, months, days, hours, minutes, seconds};
    UErrorCode status = U_ZERO_ERROR;
    auto calendar = gregorian(_timeZone, date.timeIntervalSince1970, &status);
    for (unsigned i = 0; i < 6; ++i) {
        if (!fields[i]) continue;
        int32_t diff = calendar && date ? ucal_getFieldDifference(calendar.get(), self.timeIntervalSince1970 * 1000.0,
            unitsOfDifference[i], &status) : 0;
        *fields[i] = U_SUCCESS(status) ? diff : 0;
    }
}
- (id)copyWithZone:(NSZone *)zone {
    NSCalendarDate *copy = [[[self class] allocWithZone:zone] initWithTimeIntervalSinceReferenceDate:self.timeIntervalSinceReferenceDate];
    copy.calendarFormat = _calendarFormat;
    copy.timeZone = _timeZone;
    return copy;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeDouble:self.timeIntervalSinceReferenceDate forKey:@"NS.time"];
    [coder encodeObject:_calendarFormat forKey:@"NS.format"];
    [coder encodeObject:_timeZone.name forKey:@"NS.timeZoneName"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [self initWithTimeIntervalSinceReferenceDate:[coder decodeDoubleForKey:@"NS.time"]])) {
        self.calendarFormat = [coder decodeObjectOfClass:NSString.class forKey:@"NS.format"];
        self.timeZone = [NSTimeZone timeZoneWithName:[coder decodeObjectOfClass:NSString.class forKey:@"NS.timeZoneName"]];
    }
    return self;
}
- (void)dealloc {
    [_calendarFormat release];
    [_timeZone release];
    [super dealloc];
}
@end
