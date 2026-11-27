/* SPDX-License-Identifier: MIT -- independently declared public CoreFoundation ABI. */
#pragma once
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFArray.h>
typedef const struct __CFLocale *CFLocaleRef;
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kCFLocaleIdentifier;
extern CFStringRef const kCFLocaleLanguageCode;
extern CFStringRef const kCFLocaleCountryCode;
extern CFStringRef const kCFLocaleScriptCode;
extern CFStringRef const kCFLocaleVariantCode;
extern CFStringRef const kCFLocaleCalendarIdentifier;
extern CFStringRef const kCFLocaleCalendar;
extern CFStringRef const kCFLocaleCollationIdentifier;
extern CFStringRef const kCFLocaleCollatorIdentifier;
extern CFStringRef const kCFLocaleExemplarCharacterSet;
extern CFStringRef const kCFLocaleUsesMetricSystem;
extern CFStringRef const kCFLocaleCurrencyCode;
extern CFStringRef const kCFLocaleCurrencySymbol;
extern CFStringRef const kCFLocaleDecimalSeparator;
extern CFStringRef const kCFLocaleGroupingSeparator;
extern CFStringRef const kCFLocaleMeasurementSystem;
extern CFStringRef const kCFLocaleQuotationBeginDelimiterKey;
extern CFStringRef const kCFLocaleQuotationEndDelimiterKey;
extern CFStringRef const kCFLocaleAlternateQuotationBeginDelimiterKey;
extern CFStringRef const kCFLocaleAlternateQuotationEndDelimiterKey;

CFTypeID CFLocaleGetTypeID(void);
CFLocaleRef CFLocaleCreate(CFAllocatorRef,CFStringRef);
CFStringRef CFLocaleCreateCanonicalLanguageIdentifierFromString(CFAllocatorRef,CFStringRef);
CFLocaleRef CFLocaleCopyCurrent(void);
CFStringRef CFLocaleGetIdentifier(CFLocaleRef);
CFArrayRef CFLocaleCopyAvailableLocaleIdentifiers(void);
CFTypeRef CFLocaleGetValue(CFLocaleRef,CFStringRef);
CFArrayRef CFLocaleCopyPreferredLanguages(void);
CFStringRef CFLocaleCopyDisplayNameForPropertyValue(CFLocaleRef,CFStringRef,CFStringRef);
#ifdef __cplusplus
}
#endif
