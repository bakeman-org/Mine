/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <string.h>
static void perform(void *info) {}
static void calendarDifferences(void) {
    NSCalendar *calendar=[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone=[NSTimeZone timeZoneForSecondsFromGMT:0];
    NSDateFormatter *format=[NSDateFormatter new];format.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    format.timeZone=calendar.timeZone;format.dateFormat=@"yyyy-MM-dd HH:mm:ss";
    NSDate *start=[format dateFromString:@"2024-01-31 12:00:00"],*end=[format dateFromString:@"2024-03-02 14:30:00"];
    NSCalendarUnit units=NSCalendarUnitMonth|NSCalendarUnitDay|NSCalendarUnitHour|NSCalendarUnitMinute;
    NSDateComponents *parts=[calendar components:units fromDate:start toDate:end options:0];
    CHECK(parts.month==1 && parts.day==2 && parts.hour==2 && parts.minute==30 && parts.year==NSDateComponentUndefined);
    parts=[calendar components:units fromDate:end toDate:start options:0];
    CHECK(parts.month==-1 && parts.day==-2 && parts.hour==-2 && parts.minute==-30);
    CHECK([calendar components:NSCalendarUnitDay fromDate:start toDate:end options:0].day==31);
    parts=[calendar components:NSWeekCalendarUnit|NSCalendarUnitDay fromDate:start toDate:end options:0];
    CHECK(parts.weekOfYear==4 && parts.day==3);
    parts=[calendar components:NSCalendarUnitQuarter|NSCalendarUnitMonth|NSCalendarUnitDay fromDate:start
        toDate:[format dateFromString:@"2024-05-30 12:00:00"] options:0];CHECK(parts.quarter==1 && parts.month==1 && parts.day==0);
    calendar.timeZone=[NSTimeZone timeZoneWithName:@"America/New_York"];format.timeZone=calendar.timeZone;
    start=[format dateFromString:@"2024-03-09 12:00:00"];end=[format dateFromString:@"2024-03-10 12:00:00"];
    parts=[calendar components:NSCalendarUnitDay|NSCalendarUnitHour fromDate:start toDate:end options:0];CHECK(parts.day==1 && parts.hour==0);
    CHECK([calendar components:NSCalendarUnitHour fromDate:start toDate:end options:0].hour==23);
    CHECK([calendar components:NSCalendarUnitHour fromDate:end toDate:start options:0].hour==-23);
    start=[format dateFromString:@"2024-11-02 12:00:00"];end=[format dateFromString:@"2024-11-03 12:00:00"];
    CHECK([calendar components:NSCalendarUnitDay fromDate:start toDate:end options:0].day==1);
    CHECK([calendar components:NSCalendarUnitHour fromDate:start toDate:end options:0].hour==25);
    start=[NSDate dateWithTimeIntervalSinceReferenceDate:.125];end=[NSDate dateWithTimeIntervalSinceReferenceDate:1.5];
    parts=[calendar components:NSCalendarUnitSecond|NSCalendarUnitNanosecond fromDate:start toDate:end options:0];
    CHECK(parts.second==1 && parts.nanosecond==375000000);
    parts=[calendar components:NSCalendarUnitSecond|NSCalendarUnitNanosecond fromDate:end toDate:start options:0];
    CHECK(parts.second==-1 && parts.nanosecond==-375000000);
    start=[NSDate dateWithTimeIntervalSinceReferenceDate:0];end=[start dateByAddingTimeInterval:6307200000.0];
    CHECK([calendar components:NSCalendarUnitSecond fromDate:start toDate:end options:0].second==6307200000LL);
    parts=[calendar components:NSCalendarUnitCalendar|NSCalendarUnitTimeZone fromDate:start toDate:end options:0];
    CHECK([parts.calendar.calendarIdentifier isEqual:calendar.calendarIdentifier] && [parts.timeZone.name isEqual:calendar.timeZone.name]);
    CHECK(![calendar components:NSCalendarUnitDay fromDate:nil toDate:end options:0]);
    [format release];
}
int main(void) {
    @autoreleasepool {
        calendarDifferences();
        NSCalendar *calendar=[NSCalendar calendarWithIdentifier:NSGregorianCalendar];
        calendar.timeZone=[NSTimeZone timeZoneForSecondsFromGMT:0];
        NSDateFormatter *format=[NSDateFormatter new];
        format.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        format.timeZone=calendar.timeZone;format.dateFormat=@"yyyy-MM-dd HH:mm:ss";
        NSArray *dates=@[@"2024-02-29 12:00:00",@"2024-12-31 12:00:00",@"2023-12-31 12:00:00"];
        NSUInteger expected[]={60,366,365};
        for(NSUInteger i=0;i<dates.count;++i){
            NSDate *date=[format dateFromString:dates[i]];CHECK(date);
            CHECK([calendar ordinalityOfUnit:NSDayCalendarUnit inUnit:NSYearCalendarUnit forDate:date]==expected[i]);
        }
        NSDate *boundary=[format dateFromString:@"2024-01-01 01:30:00"];
        CHECK([calendar ordinalityOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitYear forDate:boundary]==1);
        calendar.timeZone=[NSTimeZone timeZoneWithName:@"America/Los_Angeles"];
        CHECK([calendar ordinalityOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitYear forDate:boundary]==365);
        CHECK([calendar component:NSCalendarUnitYear fromDate:boundary]==2023 &&
              [calendar component:NSCalendarUnitMonth fromDate:boundary]==12);
        NSCalendar *copy=[calendar copy];CHECK(copy!=calendar && [copy.timeZone isEqualToTimeZone:calendar.timeZone]);
        copy.firstWeekday=2;CHECK(calendar.firstWeekday!=copy.firstWeekday || calendar.firstWeekday==2);
        CHECK(![NSCalendar calendarWithIdentifier:@"mine-invalid-calendar"]);
        [copy release];[format release];

        CHECK(!kCFAllocatorDefault && kCFAllocatorSystemDefault && CFAllocatorGetDefault()==kCFAllocatorSystemDefault);
        CHECK(CFRetain(kCFAllocatorSystemDefault)==kCFAllocatorSystemDefault);CFRelease(kCFAllocatorSystemDefault);
        unsigned char *bytes=CFAllocatorAllocate(kCFAllocatorSystemDefault,32,0);CHECK(bytes);
        memset(bytes,0x73,32);bytes=CFAllocatorReallocate(NULL,bytes,128,0);CHECK(bytes);
        for(int i=0;i<32;++i)CHECK(bytes[i]==0x73);
        CHECK(!CFAllocatorReallocate(NULL,bytes,-1,0) && bytes[0]==0x73);
        CHECK(CFAllocatorGetPreferredSizeForSize(NULL,33,0)>=33);
        CFAllocatorDeallocate(NULL,bytes);
        CFStringRef text=CFStringCreateWithCString(kCFAllocatorSystemDefault,"system allocator",kCFStringEncodingUTF8);
        CHECK(text && CFStringGetLength(text)==16);CFRelease(text);
        CFRunLoopSourceContext context={.version=0,.perform=perform};
        CFRunLoopSourceRef source=CFRunLoopSourceCreate(kCFAllocatorSystemDefault,0,&context);
        CHECK(source);CFRelease(source);
        void *cf=dlopen("/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation",RTLD_NOW|RTLD_FIRST);
        CHECK(cf && dlsym(cf,"OBJC_CLASS_$_NSCalendar")==NSCalendar.class);
        CHECK(*(id *)dlsym(cf,"NSGregorianCalendar")==NSGregorianCalendar);
        CHECK(dlsym(cf,"OBJC_CLASS_$_NSArray")==NSArray.class);CHECK(!dlclose(cf));
    }
    puts("calendar:ICU leap year timezone day ordinals and real CF system allocations");return 0;
}
