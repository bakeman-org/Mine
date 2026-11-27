/* SPDX-License-Identifier: MIT -- own value storage and existing Mine Calendar/ICU composition. */
#import <Foundation/NSDateComponents.h>
#import "FoundationPrivate.h"
#define COMPONENTS(X) \
    X(era,Era,0,NSCalendarUnitEra) X(year,Year,1,NSCalendarUnitYear) \
    X(month,Month,2,NSCalendarUnitMonth) X(day,Day,3,NSCalendarUnitDay) \
    X(hour,Hour,4,NSCalendarUnitHour) X(minute,Minute,5,NSCalendarUnitMinute) \
    X(second,Second,6,NSCalendarUnitSecond) X(nanosecond,Nanosecond,7,NSCalendarUnitNanosecond) \
    X(weekday,Weekday,8,NSCalendarUnitWeekday) X(weekdayOrdinal,WeekdayOrdinal,9,NSCalendarUnitWeekdayOrdinal) \
    X(quarter,Quarter,10,NSCalendarUnitQuarter) X(weekOfMonth,WeekOfMonth,11,NSCalendarUnitWeekOfMonth) \
    X(weekOfYear,WeekOfYear,12,NSCalendarUnitWeekOfYear) X(yearForWeekOfYear,YearForWeekOfYear,13,NSCalendarUnitYearForWeekOfYear)
static int indexForUnit(NSCalendarUnit unit) {
    if(unit==NSWeekCalendarUnit)unit=NSCalendarUnitWeekOfYear;
    switch(unit) {
#define INDEX(name,Name,index,unit) case unit:return index;
        COMPONENTS(INDEX)
#undef INDEX
        default:return -1;
    }
}
static BOOL equalObjects(id a,id b){return a==b||[a isEqual:b];}
static BOOL equalCalendars(NSCalendar *a,NSCalendar *b) {
    return a==b || (a&&b&&equalObjects(a.calendarIdentifier,b.calendarIdentifier)&&
        equalObjects(a.locale.localeIdentifier,b.locale.localeIdentifier)&&equalObjects(a.timeZone.name,b.timeZone.name)&&
        a.firstWeekday==b.firstWeekday&&a.minimumDaysInFirstWeek==b.minimumDaysInFirstWeek);
}
@implementation NSDateComponents {
    NSInteger _values[14];NSCalendar *_calendar;NSTimeZone *_timeZone;BOOL _leapMonth,_leapMonthSet;
}
- (instancetype)init {if((self=[super init]))for(unsigned i=0;i<14;++i)_values[i]=NSDateComponentUndefined;return self;}
- (void)dealloc {[_calendar release];[_timeZone release];[super dealloc];}
#define PROPERTY(name,Name,index,unit) - (NSInteger)name{return _values[index];} - (void)set##Name:(NSInteger)value{_values[index]=value;}
COMPONENTS(PROPERTY)
#undef PROPERTY
- (NSInteger)week{return self.weekOfYear;}
- (void)setWeek:(NSInteger)value{self.weekOfYear=value;}
- (NSCalendar *)calendar{return _calendar;}
- (void)setCalendar:(NSCalendar *)value {NSCalendar *copy=[value copy];[_calendar release];_calendar=copy;}
- (NSTimeZone *)timeZone{return _timeZone;}
- (void)setTimeZone:(NSTimeZone *)value {NSTimeZone *copy=[value copy];[_timeZone release];_timeZone=copy;}
- (BOOL)isLeapMonth{return _leapMonth;}
- (void)setLeapMonth:(BOOL)value{_leapMonth=!!value;_leapMonthSet=YES;}
- (NSDate *)date{return [_calendar dateFromComponents:self];}
- (BOOL)isValidDate{return _calendar&&[self isValidDateInCalendar:_calendar];}
- (NSInteger)valueForComponent:(NSCalendarUnit)unit {int i=indexForUnit(unit);return i<0?NSDateComponentUndefined:_values[i];}
- (void)setValue:(NSInteger)value forComponent:(NSCalendarUnit)unit {
    int i=indexForUnit(unit);if(i<0)mineRaise(NSInvalidArgumentException,@"A scalar calendar component is required");_values[i]=value;
}
- (BOOL)isValidDateInCalendar:(NSCalendar *)source {
    if(!source)return NO;
    if(self.nanosecond!=NSDateComponentUndefined&&(self.nanosecond<0||self.nanosecond>=1000000000))return NO;
    NSCalendar *calendar=[[source copy]autorelease];if(_timeZone)calendar.timeZone=_timeZone;
    NSDateComponents *whole=[[self copy]autorelease];whole.nanosecond=0;
    NSDate *date=[calendar dateFromComponents:whole];if(!date)return NO;
    NSCalendarUnit requested=0;
#define REQUEST(name,Name,index,unit) if(index!=7&&_values[index]!=NSDateComponentUndefined)requested|=unit;
    COMPONENTS(REQUEST)
#undef REQUEST
    if (_leapMonthSet) requested |= NSCalendarUnitMonth;
    NSDateComponents *back=[calendar components:requested fromDate:date];if(!back)return NO;
    if (_leapMonthSet && back.isLeapMonth != _leapMonth) return NO;
#define COMPARE(name,Name,index,unit) if(index!=7&&_values[index]!=NSDateComponentUndefined&&_values[index]!=[back valueForComponent:unit])return NO;
    COMPONENTS(COMPARE)
#undef COMPARE
    return YES;
}
- (id)copyWithZone:(NSZone *)zone {
    NSDateComponents *copy=[[[self class]alloc]init];
    for(unsigned i=0;i<14;++i)copy->_values[i]=_values[i];
    copy.calendar=_calendar;copy.timeZone=_timeZone;copy->_leapMonth=_leapMonth;copy->_leapMonthSet=_leapMonthSet;return copy;
}
- (BOOL)isEqual:(id)value {
    if(value==self)return YES;if(![value isKindOfClass:NSDateComponents.class])return NO;
    NSDateComponents *other=value;
    for(unsigned i=0;i<14;++i)if(_values[i]!=other->_values[i])return NO;
    return _leapMonthSet==other->_leapMonthSet&&_leapMonth==other->_leapMonth&&
        equalCalendars(_calendar,other->_calendar)&&equalObjects(_timeZone.name,other->_timeZone.name);
}
- (NSUInteger)hash {
    NSUInteger h=1469598103934665603ULL;
    for(unsigned i=0;i<14;++i)h=(h^(NSUInteger)_values[i])*1099511628211ULL;
    h^=_calendar.calendarIdentifier.hash^_calendar.locale.localeIdentifier.hash^_calendar.timeZone.name.hash;
    h^=_calendar.firstWeekday+7*_calendar.minimumDaysInFirstWeek+_timeZone.name.hash;
    return h^((NSUInteger)_leapMonthSet<<1)^_leapMonth;
}
@end
