/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineTextEditing.h"
#include <math.h>

@interface MineDatePickerFormatter : NSFormatter
@property(nonatomic, assign) NSDatePickerCell *cell;
@end
@interface NSDatePickerCell (MineDatePicker)
- (NSDateFormatter *)mineDateFormatter;
- (BOOL)mineGetDate:(NSDate **)result interval:(NSTimeInterval *)interval string:(NSString *)string;
@end
@implementation MineDatePickerFormatter
- (NSString *)stringForObjectValue:(id)object {
    if (![object isKindOfClass:NSDate.class]) return @"";
    NSDateFormatter *formatter=[_cell mineDateFormatter];
    NSString *start=[formatter stringFromDate:object];
    if (_cell.datePickerMode!=NSRangeDateMode) return start;
    NSDate *end=[object dateByAddingTimeInterval:_cell.timeInterval];
    return [NSString stringWithFormat:@"%@ – %@",start,[formatter stringFromDate:end]];
}
- (BOOL)getObjectValue:(id *)object forString:(NSString *)string errorDescription:(NSString **)error {
    NSDate *date=nil;
    NSTimeInterval interval=_cell.timeInterval;
    if (![_cell mineGetDate:&date interval:&interval string:string]) {
        if (error) *error=NSLocalizedString(@"Enter a valid date.",nil);
        return NO;
    }
    _cell.timeInterval=interval;
    if (object) *object=date;
    return YES;
}
@end

@implementation NSDatePickerCell {
    NSDateFormatter *_formatter;
}
- (instancetype)init {
    if ((self=[super init])) {
        _datePickerElements=NSYearMonthDayDatePickerElementFlag;
        _locale=[NSLocale.currentLocale copy]; _timeZone=[NSTimeZone.defaultTimeZone copy];
        _calendar=[[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        self.usesSingleLineMode=YES; self.editable=YES; self.selectable=YES; self.bezeled=YES;
        self.dateValue=NSDate.date;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        self.datePickerStyle=[coder decodeIntegerForKey:@"NSDatePickerStyle"];
        self.datePickerMode=[coder decodeIntegerForKey:@"NSDatePickerMode"];
        if ([coder containsValueForKey:@"NSDatePickerElements"]) self.datePickerElements=[coder decodeIntegerForKey:@"NSDatePickerElements"];
        self.minDate=[coder decodeObjectForKey:@"NSMinDate"]; self.maxDate=[coder decodeObjectForKey:@"NSMaxDate"];
        id date=[coder decodeObjectForKey:@"NSDateValue"];
        if (date) self.dateValue=date;
        self.timeInterval=[coder decodeDoubleForKey:@"NSTimeInterval"];
    }
    return self;
}
- (void)mineInvalidateFormatter {
    [_formatter release]; _formatter=nil;
    self.controlView.needsDisplay=YES;
    [self.controlView invalidateIntrinsicContentSize];
}
- (void)setDatePickerElements:(NSDatePickerElementFlags)elements { _datePickerElements=elements; [self mineInvalidateFormatter]; }
- (void)setDatePickerMode:(NSDatePickerMode)mode { _datePickerMode=mode==NSRangeDateMode ? mode : NSSingleDateMode; [self mineInvalidateFormatter]; }
- (void)setLocale:(NSLocale *)locale { NSLocale *copy=[(locale ?: NSLocale.currentLocale) copy]; [_locale release]; _locale=copy; [self mineInvalidateFormatter]; }
- (void)setTimeZone:(NSTimeZone *)zone { NSTimeZone *copy=[(zone ?: NSTimeZone.defaultTimeZone) copy]; [_timeZone release]; _timeZone=copy; [self mineInvalidateFormatter]; }
- (void)setCalendar:(NSCalendar *)calendar { NSCalendar *copy=[calendar copy]; [_calendar release]; _calendar=copy; [self mineInvalidateFormatter]; }
- (NSDateFormatter *)mineDateFormatter {
    if (_formatter) return _formatter;
    _formatter=[NSDateFormatter new];
    NSString *identifier=_locale.localeIdentifier ?: @"en_US";
    if (_calendar.calendarIdentifier.length) {
        NSString *separator=[identifier containsString:@"@"] ? @";" : @"@";
        identifier=[NSString stringWithFormat:@"%@%@calendar=%@",identifier,separator,_calendar.calendarIdentifier];
    }
    _formatter.locale=[[[NSLocale alloc] initWithLocaleIdentifier:identifier] autorelease];
    _formatter.timeZone=_timeZone;
    NSMutableString *format=[NSMutableString string];
    if (_datePickerElements&0xc0) [format appendString:@"yMM"];
    if (_datePickerElements&0x20) [format appendString:@"d"];
    if (_datePickerElements&NSEraDatePickerElementFlag) [format appendString:@"G"];
    if (_datePickerElements&0xc) [format appendString:@"jm"];
    if (_datePickerElements&0x2) [format appendString:@"s"];
    if (_datePickerElements&NSTimeZoneDatePickerElementFlag) [format appendString:@"z"];
    [_formatter setLocalizedDateFormatFromTemplate:format.length ? format : @"yMd"];
    return _formatter;
}
- (NSDate *)mineClampedDate:(NSDate *)date {
    if (_minDate && [date compare:_minDate]==NSOrderedAscending) return _minDate;
    if (_maxDate && [date compare:_maxDate]==NSOrderedDescending) return _maxDate;
    return date;
}
- (NSDate *)dateValue { id date=super.objectValue; return [date isKindOfClass:NSDate.class] ? date : nil; }
- (void)setDateValue:(NSDate *)date { if ([date isKindOfClass:NSDate.class]) [super setObjectValue:[self mineClampedDate:date]]; }
- (void)setObjectValue:(id)value {
    if ([value isKindOfClass:NSString.class]) {
        NSDate *date=nil; NSTimeInterval interval=_timeInterval;
        if ([self mineGetDate:&date interval:&interval string:value]) { self.timeInterval=interval; self.dateValue=date; }
    } else self.dateValue=value;
}
- (void)setMinDate:(NSDate *)date {
    NSDate *copy=[date copy]; [_minDate release]; _minDate=copy;
    if (copy && _maxDate && [copy compare:_maxDate]==NSOrderedDescending) self.maxDate=copy;
    self.dateValue=self.dateValue;
}
- (void)setMaxDate:(NSDate *)date {
    NSDate *copy=[date copy]; [_maxDate release]; _maxDate=copy;
    if (copy && _minDate && [copy compare:_minDate]==NSOrderedAscending) self.minDate=copy;
    self.dateValue=self.dateValue;
}
- (void)setTimeInterval:(NSTimeInterval)interval { if (isfinite(interval) && interval>=0) { _timeInterval=interval; self.controlView.needsDisplay=YES; } }
- (NSString *)stringValue {
    MineDatePickerFormatter *formatter=[[[MineDatePickerFormatter alloc] init] autorelease];
    formatter.cell=self; return [formatter stringForObjectValue:self.dateValue];
}
- (BOOL)mineGetDate:(NSDate **)result interval:(NSTimeInterval *)interval string:(NSString *)string {
    NSArray *parts=_datePickerMode==NSRangeDateMode ? [string componentsSeparatedByString:@" – "] : @[string];
    NSDateFormatter *formatter=[self mineDateFormatter];
    NSDate *date=[formatter dateFromString:parts.firstObject];
    if (!date || parts.count>2) return NO;
    if (!(_datePickerElements&0x1e0) && self.dateValue) {
        NSCalendar *calendar=[[_calendar copy] autorelease] ?: [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        calendar.timeZone=_timeZone;
        NSCalendarUnit day=NSCalendarUnitEra|NSCalendarUnitYear|NSCalendarUnitMonth|NSCalendarUnitDay;
        NSDateComponents *components=[calendar components:day fromDate:self.dateValue];
        NSDateComponents *time=[calendar components:NSCalendarUnitHour|NSCalendarUnitMinute|NSCalendarUnitSecond fromDate:date];
        components.hour=time.hour; components.minute=time.minute; components.second=time.second;
        date=[calendar dateFromComponents:components] ?: date;
    }
    if (parts.count==2) {
        NSDate *end=[formatter dateFromString:parts.lastObject];
        if (!end || [end compare:date]==NSOrderedAscending) return NO;
        *interval=[end timeIntervalSinceDate:date];
    }
    id<NSDatePickerCellDelegate> delegate=self.delegate;
    if ([delegate respondsToSelector:@selector(datePickerCell:validateProposedDateValue:timeInterval:)])
        [delegate datePickerCell:self validateProposedDateValue:&date timeInterval:interval];
    if (![date isKindOfClass:NSDate.class] || !isfinite(*interval) || *interval<0) return NO;
    *result=[self mineClampedDate:date]; return YES;
}
- (void)dealloc {
    [_formatter release]; [_minDate release]; [_maxDate release]; [_locale release]; [_calendar release]; [_timeZone release]; [super dealloc];
}
@end

@implementation NSDatePicker {
    NSStepper *_stepper;
}
+ (void)initialize { if (self==NSDatePicker.class) [self setCellClass:NSDatePickerCell.class]; }
- (NSDatePickerCell *)mineDateCell { return (NSDatePickerCell *)self.cell; }
- (void)mineConfigurePicker {
    MineDatePickerFormatter *formatter=[[[MineDatePickerFormatter alloc] init] autorelease];
    formatter.cell=self.mineDateCell; self.formatter=formatter;
    if (!_stepper) {
        _stepper=[[NSStepper alloc] initWithFrame:NSMakeRect(0,0,18,20)];
        _stepper.minValue=-1000000; _stepper.maxValue=1000000;
        _stepper.target=self; _stepper.action=@selector(mineStepDate:);
        [self addSubview:_stepper];
    }
    _stepper.hidden=self.datePickerStyle==NSTextFieldDatePickerStyle;
    self.needsLayout=YES;
}
- (instancetype)initWithFrame:(NSRect)rect { if ((self=[super initWithFrame:rect])) [self mineConfigurePicker]; return self; }
- (instancetype)initWithCoder:(NSCoder *)coder { if ((self=[super initWithCoder:coder])) [self mineConfigurePicker]; return self; }
- (id)delegate { return [super delegate]; }
- (void)setDelegate:(id)delegate { [super setDelegate:delegate]; self.mineDateCell.delegate=delegate; }
- (NSDatePickerStyle)datePickerStyle { return self.mineDateCell.datePickerStyle; }
- (void)setDatePickerStyle:(NSDatePickerStyle)value { self.mineDateCell.datePickerStyle=value; _stepper.hidden=value==NSTextFieldDatePickerStyle; self.needsLayout=YES; }
#define PICKER_PROPERTY(type,property,Name) \
- (type)property { return self.mineDateCell.property; } \
- (void)set##Name:(type)value { self.mineDateCell.property=value; self.needsDisplay=YES; }
PICKER_PROPERTY(NSDatePickerMode,datePickerMode,DatePickerMode)
PICKER_PROPERTY(NSDatePickerElementFlags,datePickerElements,DatePickerElements)
PICKER_PROPERTY(NSDate *,dateValue,DateValue)
PICKER_PROPERTY(NSDate *,minDate,MinDate)
PICKER_PROPERTY(NSDate *,maxDate,MaxDate)
PICKER_PROPERTY(NSLocale *,locale,Locale)
PICKER_PROPERTY(NSCalendar *,calendar,Calendar)
PICKER_PROPERTY(NSTimeZone *,timeZone,TimeZone)
PICKER_PROPERTY(NSTimeInterval,timeInterval,TimeInterval)
#undef PICKER_PROPERTY
- (void)layout {
    [super layout];
    _stepper.frame=NSMakeRect(NSMaxX(self.bounds)-19,NSMidY(self.bounds)-10,18,20);
}
- (void)mineStepDate:(NSStepper *)sender {
    double amount=sender.doubleValue;
    if (!amount) return;
    sender.doubleValue=0;
    NSDate *old=self.dateValue;
    if (self.datePickerElements&0xc0) {
        NSCalendar *calendar=[[self.calendar copy] autorelease] ?: [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        calendar.timeZone=self.timeZone;
        NSDateComponents *parts=[calendar components:NSCalendarUnitEra|NSCalendarUnitYear|NSCalendarUnitMonth|NSCalendarUnitDay|
            NSCalendarUnitHour|NSCalendarUnitMinute|NSCalendarUnitSecond fromDate:old];
        parts.day += amount>0 ? 1 : -1;
        self.dateValue=[calendar dateFromComponents:parts] ?: [old dateByAddingTimeInterval:amount>0 ? 86400 : -86400];
    } else self.dateValue=[old dateByAddingTimeInterval:(amount>0 ? 1 : -1)*((self.datePickerElements&0x2) ? 1 : 60)];
    if (self.action && ![old isEqualToDate:self.dateValue]) [self sendAction:self.action to:self.target];
}
- (void)dealloc { [_stepper release]; [super dealloc]; }
@end
