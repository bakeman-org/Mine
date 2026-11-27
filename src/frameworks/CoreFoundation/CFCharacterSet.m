/* SPDX-License-Identifier: MIT -- use existing immutable/mutable ICU-backed sets. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CFCharacterSet.h>
#import "CFPrivate.h"
Boolean CFCharacterSetIsLongCharacterMember(CFCharacterSetRef set,uint32_t character) {
    @autoreleasepool {
        if(![(id)set isKindOfClass:NSCharacterSet.class])return 0;
        return [(NSCharacterSet *)set longCharacterIsMember:character];
    }
}

CFTypeID CFCharacterSetGetTypeID(void) { return (CFTypeID)NSCharacterSet.class; }
CFCharacterSetRef CFCharacterSetGetPredefined(CFCharacterSetPredefinedSet kind) {
    static NSCharacterSet *sets[kCFCharacterSetNewline+1];
    if (kind < kCFCharacterSetControl || kind > kCFCharacterSetNewline) return NULL;
    @synchronized(NSCharacterSet.class) {
        if (!sets[kind]) {
            NSCharacterSet *value;
            switch (kind) {
            case kCFCharacterSetControl: value = NSCharacterSet.controlCharacterSet; break;
            case kCFCharacterSetWhitespace: value = NSCharacterSet.whitespaceCharacterSet; break;
            case kCFCharacterSetWhitespaceAndNewline: value = NSCharacterSet.whitespaceAndNewlineCharacterSet; break;
            case kCFCharacterSetDecimalDigit: value = NSCharacterSet.decimalDigitCharacterSet; break;
            case kCFCharacterSetLetter: value = NSCharacterSet.letterCharacterSet; break;
            case kCFCharacterSetLowercaseLetter: value = NSCharacterSet.lowercaseLetterCharacterSet; break;
            case kCFCharacterSetUppercaseLetter: value = NSCharacterSet.uppercaseLetterCharacterSet; break;
            case kCFCharacterSetNonBase: value = NSCharacterSet.nonBaseCharacterSet; break;
            case kCFCharacterSetDecomposable: value = NSCharacterSet.decomposableCharacterSet; break;
            case kCFCharacterSetAlphaNumeric: value = NSCharacterSet.alphanumericCharacterSet; break;
            case kCFCharacterSetPunctuation: value = NSCharacterSet.punctuationCharacterSet; break;
            case kCFCharacterSetIllegal: value = NSCharacterSet.illegalCharacterSet; break;
            case kCFCharacterSetCapitalizedLetter: value = NSCharacterSet.capitalizedLetterCharacterSet; break;
            case kCFCharacterSetSymbol: value = NSCharacterSet.symbolCharacterSet; break;
            case kCFCharacterSetNewline: value = NSCharacterSet.newlineCharacterSet; break;
            default: return NULL;
            }
            sets[kind] = [value retain];
        }
        return (CFCharacterSetRef)sets[kind];
    }
}
CFCharacterSetRef CFCharacterSetCreateCopy(CFAllocatorRef a, CFCharacterSetRef set) {
    return mineCFSystemAllocator(a) ? (CFCharacterSetRef)[(NSCharacterSet *)set copy] : NULL;
}
CFMutableCharacterSetRef CFCharacterSetCreateMutable(CFAllocatorRef a) {
    return mineCFSystemAllocator(a) ? (CFMutableCharacterSetRef)[NSMutableCharacterSet new] : NULL;
}
CFMutableCharacterSetRef CFCharacterSetCreateMutableCopy(CFAllocatorRef a, CFCharacterSetRef set) {
    return mineCFSystemAllocator(a) ? (CFMutableCharacterSetRef)[(NSCharacterSet *)set mutableCopy] : NULL;
}
static BOOL validRange(CFRange r) {
    return r.location>=0 && r.length>=0 && r.length<=0x110000 && r.location<=0x110000-r.length;
}
CFCharacterSetRef CFCharacterSetCreateWithCharactersInRange(CFAllocatorRef a, CFRange r) {
    return mineCFSystemAllocator(a) && validRange(r) ? (CFCharacterSetRef)[[NSCharacterSet characterSetWithRange:NSMakeRange(r.location,r.length)] retain] : NULL;
}
CFCharacterSetRef CFCharacterSetCreateWithCharactersInString(CFAllocatorRef a, CFStringRef s) {
    return mineCFSystemAllocator(a) && s ? (CFCharacterSetRef)[[NSCharacterSet characterSetWithCharactersInString:(id)s] retain] : NULL;
}
CFDataRef CFCharacterSetCreateBitmapRepresentation(CFAllocatorRef a, CFCharacterSetRef set) {
    return mineCFSystemAllocator(a) ? (CFDataRef)[[(NSCharacterSet *)set bitmapRepresentation] retain] : NULL;
}
CFCharacterSetRef CFCharacterSetCreateWithBitmapRepresentation(CFAllocatorRef a, CFDataRef bits) {
    return mineCFSystemAllocator(a) ? (CFCharacterSetRef)[[NSCharacterSet characterSetWithBitmapRepresentation:(NSData *)bits] retain] : NULL;
}
CFCharacterSetRef CFCharacterSetCreateInvertedSet(CFAllocatorRef a, CFCharacterSetRef set) {
    return mineCFSystemAllocator(a) ? (CFCharacterSetRef)[[(NSCharacterSet *)set invertedSet] retain] : NULL;
}
Boolean CFCharacterSetIsCharacterMember(CFCharacterSetRef set, UniChar c) { return [(NSCharacterSet *)set characterIsMember:c]; }
Boolean CFCharacterSetHasMemberInPlane(CFCharacterSetRef set, CFIndex plane) {
    return plane>=0 && plane<=16 && [(NSCharacterSet *)set hasMemberInPlane:(uint8_t)plane];
}
Boolean CFCharacterSetIsSupersetOfSet(CFCharacterSetRef a, CFCharacterSetRef b) { return [(NSCharacterSet *)a isSupersetOfSet:(id)b]; }
void CFCharacterSetAddCharactersInRange(CFMutableCharacterSetRef set, CFRange r) { [(NSMutableCharacterSet *)set addCharactersInRange:NSMakeRange(r.location,r.length)]; }
void CFCharacterSetRemoveCharactersInRange(CFMutableCharacterSetRef set, CFRange r) { [(NSMutableCharacterSet *)set removeCharactersInRange:NSMakeRange(r.location,r.length)]; }
void CFCharacterSetAddCharactersInString(CFMutableCharacterSetRef set, CFStringRef s) { [(NSMutableCharacterSet *)set addCharactersInString:(id)s]; }
void CFCharacterSetRemoveCharactersInString(CFMutableCharacterSetRef set, CFStringRef s) { [(NSMutableCharacterSet *)set removeCharactersInString:(id)s]; }
void CFCharacterSetUnion(CFMutableCharacterSetRef set, CFCharacterSetRef other) { [(NSMutableCharacterSet *)set formUnionWithCharacterSet:(id)other]; }
void CFCharacterSetIntersect(CFMutableCharacterSetRef set, CFCharacterSetRef other) { [(NSMutableCharacterSet *)set formIntersectionWithCharacterSet:(id)other]; }
void CFCharacterSetInvert(CFMutableCharacterSetRef set) { [(NSMutableCharacterSet *)set invert]; }
