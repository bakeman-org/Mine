/* SPDX-License-Identifier: MIT -- CF mutation reuses the existing attributed storage. */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/NSAttributedString.h>
#import <Foundation/NSException.h>
#import "CFPrivate.h"
@interface MineCFMutableAttributedString : NSMutableAttributedString {
@public CFIndex maximum;
}
@end
@implementation MineCFMutableAttributedString
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)text {
    NSUInteger length=self.length;
    if(range.length>length || range.location>length-range.length)
        [[NSException exceptionWithName:NSRangeException reason:@"Attributed range outside string" userInfo:nil] raise];
    NSUInteger remaining=length-range.length;
    if(text.length>NSUIntegerMax-remaining || (maximum && remaining+text.length>(NSUInteger)maximum))
        [[NSException exceptionWithName:NSRangeException reason:@"Attributed string exceeds its maximum length" userInfo:nil] raise];
    [super replaceCharactersInRange:range withString:text];
}
@end
CFTypeID CFAttributedStringGetTypeID(void) { return (CFTypeID)NSAttributedString.class; }

CFAttributedStringRef CFAttributedStringCreate(CFAllocatorRef allocator,CFStringRef text,CFDictionaryRef attributes) {
    if (!mineCFSystemAllocator(allocator) || ![(id)text isKindOfClass:NSString.class] ||
        (attributes && ![(id)attributes isKindOfClass:NSDictionary.class])) return NULL;
    return (CFAttributedStringRef)[[NSAttributedString alloc] initWithString:(NSString *)text
                                                                  attributes:(NSDictionary *)attributes];
}

CFAttributedStringRef CFAttributedStringCreateCopy(CFAllocatorRef allocator,CFAttributedStringRef value) {
    if (!mineCFSystemAllocator(allocator) || ![(id)value isKindOfClass:NSAttributedString.class]) return NULL;
    return (CFAttributedStringRef)[(NSAttributedString *)value copy];
}

CFStringRef CFAttributedStringGetString(CFAttributedStringRef value) {
    return (CFStringRef)[(NSAttributedString *)value string];
}

CFIndex CFAttributedStringGetLength(CFAttributedStringRef value) {
    return (CFIndex)[(NSAttributedString *)value length];
}

CFDictionaryRef CFAttributedStringGetAttributes(CFAttributedStringRef value,CFIndex index,CFRange *range) {
    if (index < 0 || index >= CFAttributedStringGetLength(value)) return NULL;
    NSRange effective;
    NSDictionary *attributes = [(NSAttributedString *)value attributesAtIndex:(NSUInteger)index
                                                                effectiveRange:range ? &effective : NULL];
    if (range) *range = CFRangeMake((CFIndex)effective.location, (CFIndex)effective.length);
    return (CFDictionaryRef)attributes;
}

CFTypeRef CFAttributedStringGetAttribute(CFAttributedStringRef value,CFIndex index,CFStringRef key,CFRange *range) {
    if (!key || index < 0 || index >= CFAttributedStringGetLength(value)) return NULL;
    NSRange effective;
    id attribute = [(NSAttributedString *)value attribute:(NSString *)key atIndex:(NSUInteger)index
                                           effectiveRange:range ? &effective : NULL];
    if (range) *range = CFRangeMake((CFIndex)effective.location, (CFIndex)effective.length);
    return (CFTypeRef)attribute;
}

CFMutableAttributedStringRef CFAttributedStringCreateMutable(CFAllocatorRef allocator,CFIndex maxLength) {
    if(!mineCFSystemAllocator(allocator) || maxLength<0)return NULL;
    MineCFMutableAttributedString *value=[[MineCFMutableAttributedString alloc] initWithString:@""];
    value->maximum=maxLength;return (CFMutableAttributedStringRef)value;
}
void CFAttributedStringReplaceString(CFMutableAttributedStringRef value,CFRange range,CFStringRef text) {
    [(NSMutableAttributedString *)value replaceCharactersInRange:NSMakeRange(range.location,range.length) withString:(NSString *)text];
}
void CFAttributedStringSetAttribute(CFMutableAttributedStringRef value,CFRange range,CFStringRef name,CFTypeRef attribute) {
    [(NSMutableAttributedString *)value addAttribute:(NSString *)name value:(id)attribute range:NSMakeRange(range.location,range.length)];
}
void CFAttributedStringRemoveAttribute(CFMutableAttributedStringRef value,CFRange range,CFStringRef name) {
    [(NSMutableAttributedString *)value removeAttribute:(NSString *)name range:NSMakeRange(range.location,range.length)];
}
