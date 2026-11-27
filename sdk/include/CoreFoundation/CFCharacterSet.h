/* SPDX-License-Identifier: MIT -- Foundation character-set toll-free query. */
#pragma once
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFString.h>
typedef const struct __CFCharacterSet *CFCharacterSetRef;
typedef struct __CFCharacterSet *CFMutableCharacterSetRef;
typedef CFIndex CFCharacterSetPredefinedSet;
enum {
    kCFCharacterSetControl=1, kCFCharacterSetWhitespace, kCFCharacterSetWhitespaceAndNewline,
    kCFCharacterSetDecimalDigit, kCFCharacterSetLetter, kCFCharacterSetLowercaseLetter, kCFCharacterSetUppercaseLetter,
    kCFCharacterSetNonBase, kCFCharacterSetDecomposable, kCFCharacterSetAlphaNumeric, kCFCharacterSetPunctuation,
    kCFCharacterSetIllegal, kCFCharacterSetCapitalizedLetter, kCFCharacterSetSymbol, kCFCharacterSetNewline
};
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CFCharacterSetGetTypeID(void);
CFCharacterSetRef CFCharacterSetGetPredefined(CFCharacterSetPredefinedSet);
CFCharacterSetRef CFCharacterSetCreateCopy(CFAllocatorRef, CFCharacterSetRef);
CFMutableCharacterSetRef CFCharacterSetCreateMutable(CFAllocatorRef);
CFMutableCharacterSetRef CFCharacterSetCreateMutableCopy(CFAllocatorRef, CFCharacterSetRef);
CFCharacterSetRef CFCharacterSetCreateWithCharactersInRange(CFAllocatorRef, CFRange);
CFCharacterSetRef CFCharacterSetCreateWithCharactersInString(CFAllocatorRef, CFStringRef);
CFDataRef CFCharacterSetCreateBitmapRepresentation(CFAllocatorRef, CFCharacterSetRef);
CFCharacterSetRef CFCharacterSetCreateWithBitmapRepresentation(CFAllocatorRef, CFDataRef);
CFCharacterSetRef CFCharacterSetCreateInvertedSet(CFAllocatorRef, CFCharacterSetRef);
Boolean CFCharacterSetIsCharacterMember(CFCharacterSetRef, UniChar);
Boolean CFCharacterSetHasMemberInPlane(CFCharacterSetRef, CFIndex);
Boolean CFCharacterSetIsSupersetOfSet(CFCharacterSetRef, CFCharacterSetRef);
void CFCharacterSetAddCharactersInRange(CFMutableCharacterSetRef, CFRange);
void CFCharacterSetRemoveCharactersInRange(CFMutableCharacterSetRef, CFRange);
void CFCharacterSetAddCharactersInString(CFMutableCharacterSetRef, CFStringRef);
void CFCharacterSetRemoveCharactersInString(CFMutableCharacterSetRef, CFStringRef);
void CFCharacterSetUnion(CFMutableCharacterSetRef, CFCharacterSetRef);
void CFCharacterSetIntersect(CFMutableCharacterSetRef, CFCharacterSetRef);
void CFCharacterSetInvert(CFMutableCharacterSetRef);
Boolean CFCharacterSetIsLongCharacterMember(CFCharacterSetRef set,uint32_t character);
#ifdef __cplusplus
}
#endif
