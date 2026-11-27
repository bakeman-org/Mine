/* SPDX-License-Identifier: MIT -- independently declared public CoreFoundation ABI. */
#pragma once
#include <CoreFoundation/CFBase.h>
#include <CoreFoundation/CFDate.h>
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFTimeZone.h>
typedef const struct __CFCalendar *CFCalendarRef;
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kCFGregorianCalendar;
extern CFStringRef const kCFCalendarIdentifierGregorian;
CFTypeID CFCalendarGetTypeID(void);
CFCalendarRef CFCalendarCopyCurrent(void);
CFCalendarRef CFCalendarCreateWithIdentifier(CFAllocatorRef, CFStringRef);
void CFCalendarSetTimeZone(CFCalendarRef, CFTimeZoneRef);
Boolean CFCalendarComposeAbsoluteTime(CFCalendarRef, CFAbsoluteTime *, const char *, ...);
Boolean CFCalendarDecomposeAbsoluteTime(CFCalendarRef, CFAbsoluteTime, const char *, ...);
CFIndex CFCalendarGetFirstWeekday(CFCalendarRef);
#ifdef __cplusplus
}
#endif
