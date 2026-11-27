/* SPDX-License-Identifier: MIT -- independently declared public CoreFoundation ABI. */
#pragma once
#include <CoreFoundation/CFDate.h>
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFLocale.h>
typedef const struct __CFDateFormatter *CFDateFormatterRef;
typedef CFStringRef CFDateFormatterKey;
typedef CFIndex CFDateFormatterStyle;
enum { kCFDateFormatterNoStyle=0,kCFDateFormatterShortStyle=1,kCFDateFormatterMediumStyle=2,
       kCFDateFormatterLongStyle=3,kCFDateFormatterFullStyle=4 };
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kCFDateFormatterAMSymbol;
extern CFStringRef const kCFDateFormatterPMSymbol;
extern CFStringRef const kCFDateFormatterMonthSymbols;
extern CFStringRef const kCFDateFormatterShortMonthSymbols;
extern CFStringRef const kCFDateFormatterVeryShortMonthSymbols;
extern CFStringRef const kCFDateFormatterStandaloneMonthSymbols;
extern CFStringRef const kCFDateFormatterShortStandaloneMonthSymbols;
extern CFStringRef const kCFDateFormatterVeryShortStandaloneMonthSymbols;
extern CFStringRef const kCFDateFormatterWeekdaySymbols;
extern CFStringRef const kCFDateFormatterShortWeekdaySymbols;
extern CFStringRef const kCFDateFormatterVeryShortWeekdaySymbols;
extern CFStringRef const kCFDateFormatterStandaloneWeekdaySymbols;
extern CFStringRef const kCFDateFormatterShortStandaloneWeekdaySymbols;
extern CFStringRef const kCFDateFormatterVeryShortStandaloneWeekdaySymbols;
extern CFStringRef const kCFDateFormatterTimeZone;
extern CFStringRef const kCFDateFormatterIsLenient;

CFTypeID CFDateFormatterGetTypeID(void);
CFDateFormatterRef CFDateFormatterCreate(CFAllocatorRef,CFLocaleRef,CFDateFormatterStyle,CFDateFormatterStyle);
CFLocaleRef CFDateFormatterGetLocale(CFDateFormatterRef);
CFDateFormatterStyle CFDateFormatterGetDateStyle(CFDateFormatterRef);
CFDateFormatterStyle CFDateFormatterGetTimeStyle(CFDateFormatterRef);
CFStringRef CFDateFormatterGetFormat(CFDateFormatterRef);
void CFDateFormatterSetFormat(CFDateFormatterRef,CFStringRef);
CFStringRef CFDateFormatterCreateStringWithDate(CFAllocatorRef,CFDateFormatterRef,CFDateRef);
CFStringRef CFDateFormatterCreateStringWithAbsoluteTime(CFAllocatorRef,CFDateFormatterRef,CFAbsoluteTime);
CFTypeRef CFDateFormatterCopyProperty(CFDateFormatterRef,CFDateFormatterKey);
void CFDateFormatterSetProperty(CFDateFormatterRef,CFDateFormatterKey,CFTypeRef);
#ifdef __cplusplus
}
#endif
