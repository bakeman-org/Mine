/* SPDX-License-Identifier: MIT -- independently declared public CoreFoundation ABI. */
#pragma once
#include <CoreFoundation/CFNumber.h>
#include <CoreFoundation/CFLocale.h>
typedef const struct __CFNumberFormatter *CFNumberFormatterRef;
typedef CFIndex CFNumberFormatterStyle;
enum { kCFNumberFormatterNoStyle=0,kCFNumberFormatterDecimalStyle=1,kCFNumberFormatterCurrencyStyle=2,
       kCFNumberFormatterPercentStyle=3,kCFNumberFormatterScientificStyle=4,kCFNumberFormatterSpellOutStyle=5,
       kCFNumberFormatterOrdinalStyle=6,kCFNumberFormatterCurrencyISOCodeStyle=8,
       kCFNumberFormatterCurrencyPluralStyle=9,kCFNumberFormatterCurrencyAccountingStyle=10 };
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kCFNumberFormatterCurrencySymbol;
CFTypeID CFNumberFormatterGetTypeID(void);
CFNumberFormatterRef CFNumberFormatterCreate(CFAllocatorRef,CFLocaleRef,CFNumberFormatterStyle);
CFStringRef CFNumberFormatterCreateStringWithNumber(CFAllocatorRef,CFNumberFormatterRef,CFNumberRef);
CFStringRef CFNumberFormatterCreateStringWithValue(CFAllocatorRef,CFNumberFormatterRef,CFNumberType,const void *);
void CFNumberFormatterSetProperty(CFNumberFormatterRef,CFStringRef,CFTypeRef);
CFTypeRef CFNumberFormatterCopyProperty(CFNumberFormatterRef,CFStringRef);
#ifdef __cplusplus
}
#endif
