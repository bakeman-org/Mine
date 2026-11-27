/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextField.h>
typedef NSUInteger NSDatePickerStyle, NSDatePickerMode, NSDatePickerElementFlags;
enum { NSTextFieldAndStepperDatePickerStyle, NSClockAndCalendarDatePickerStyle, NSTextFieldDatePickerStyle };
enum { NSSingleDateMode, NSRangeDateMode };
enum { NSHourMinuteDatePickerElementFlag=0x000c, NSHourMinuteSecondDatePickerElementFlag=0x000e,
       NSTimeZoneDatePickerElementFlag=0x0010, NSYearMonthDatePickerElementFlag=0x00c0,
       NSYearMonthDayDatePickerElementFlag=0x00e0, NSEraDatePickerElementFlag=0x0100 };
@class NSDatePickerCell;
@protocol NSDatePickerCellDelegate <NSObject>
@optional
- (void)datePickerCell:(NSDatePickerCell *)cell validateProposedDateValue:(NSDate **)date
                                              timeInterval:(NSTimeInterval *)interval;
@end
#define MINE_DATE_PICKER_PROPERTIES \
@property(nonatomic) NSDatePickerStyle datePickerStyle; \
@property(nonatomic) NSDatePickerMode datePickerMode; \
@property(nonatomic) NSDatePickerElementFlags datePickerElements; \
@property(nonatomic, copy) NSDate *dateValue, *minDate, *maxDate; \
@property(nonatomic, copy) NSLocale *locale; \
@property(nonatomic, copy) NSCalendar *calendar; \
@property(nonatomic, copy) NSTimeZone *timeZone; \
@property(nonatomic) NSTimeInterval timeInterval;
@interface NSDatePickerCell : NSTextFieldCell
MINE_DATE_PICKER_PROPERTIES
@property(nonatomic, assign) id<NSDatePickerCellDelegate> delegate;
@end
@interface NSDatePicker : NSTextField
MINE_DATE_PICKER_PROPERTIES
@property(nonatomic, assign) id<NSDatePickerCellDelegate, NSTextFieldDelegate> delegate;
@end
#undef MINE_DATE_PICKER_PROPERTIES
