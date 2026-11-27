/* SPDX-License-Identifier: MIT -- own public adapters to existing Mine NSNumberFormatter/ICU. */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import "CFPrivate.h"
CFStringRef const kCFNumberFormatterCurrencySymbol=(CFStringRef)@"kCFNumberFormatterCurrencySymbolKey";
CFTypeID CFNumberFormatterGetTypeID(void) { return (CFTypeID)NSNumberFormatter.class; }
CFNumberFormatterRef CFNumberFormatterCreate(CFAllocatorRef allocator,CFLocaleRef locale,CFNumberFormatterStyle style) {
    if(!mineCFSystemAllocator(allocator) || style<0 || style>10 || style==7 ||
       (locale && ![(id)locale isKindOfClass:NSLocale.class]))return NULL;
    @autoreleasepool {
        NSNumberFormatter *f=[[NSNumberFormatter alloc] init];
        if(locale)f.locale=(id)locale;f.numberStyle=style;return (CFNumberFormatterRef)f;
    }
}
CFStringRef CFNumberFormatterCreateStringWithNumber(CFAllocatorRef allocator,CFNumberFormatterRef formatter,CFNumberRef number) {
    if(!mineCFSystemAllocator(allocator) || !formatter || ![(id)number isKindOfClass:NSNumber.class])return NULL;
    @autoreleasepool {return (CFStringRef)[[(NSNumberFormatter *)formatter stringFromNumber:(NSNumber *)number] copy];}
}
CFStringRef CFNumberFormatterCreateStringWithValue(CFAllocatorRef allocator,CFNumberFormatterRef formatter,CFNumberType type,const void *value) {
    if(!mineCFSystemAllocator(allocator) || !formatter || !value)return NULL;
    CFNumberRef number=CFNumberCreate(NULL,type,value);if(!number)return NULL;
    CFStringRef result=CFNumberFormatterCreateStringWithNumber(allocator,formatter,number);CFRelease(number);return result;
}
void CFNumberFormatterSetProperty(CFNumberFormatterRef formatter,CFStringRef key,CFTypeRef value) {
    if(!formatter || !key)return;
    if([(id)key isEqual:(id)kCFNumberFormatterCurrencySymbol] && (!value || [(id)value isKindOfClass:NSString.class])) {
        [(NSNumberFormatter *)formatter setCurrencySymbol:(id)value];return;
    }
    [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Unsupported or invalid number formatter property" userInfo:nil] raise];
}
CFTypeRef CFNumberFormatterCopyProperty(CFNumberFormatterRef formatter,CFStringRef key) {
    if(!formatter || !key)return NULL;
    @autoreleasepool {
        if([(id)key isEqual:(id)kCFNumberFormatterCurrencySymbol])return (CFTypeRef)[[(NSNumberFormatter *)formatter currencySymbol] copy];
        return NULL;
    }
}
