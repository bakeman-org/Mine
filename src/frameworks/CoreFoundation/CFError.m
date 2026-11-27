/* SPDX-License-Identifier: MIT -- reuse the one real NSError object family. */
#import <CoreFoundation/CFError.h>
#import <Foundation/Foundation.h>
CFStringRef const kCFErrorLocalizedFailureReasonKey = CFSTR("NSLocalizedFailureReason");
static int supportedAllocator(CFAllocatorRef value) {
    return !value || value==kCFAllocatorSystemDefault || value==kCFAllocatorMalloc || value==kCFAllocatorMallocZone;
}
CFErrorRef CFErrorCreate(CFAllocatorRef allocator,CFStringRef domain,CFIndex code,CFDictionaryRef info) {
    if(!supportedAllocator(allocator) || !domain)return NULL;
    return (CFErrorRef)[[NSError alloc] initWithDomain:(NSString *)domain code:code userInfo:(NSDictionary *)info];
}
CFStringRef CFErrorGetDomain(CFErrorRef error) { return (CFStringRef)[(NSError *)error domain]; }
CFIndex CFErrorGetCode(CFErrorRef error) { return [(NSError *)error code]; }
CFDictionaryRef CFErrorCopyUserInfo(CFErrorRef error) { return (CFDictionaryRef)[[(NSError *)error userInfo] copy]; }
CFStringRef CFErrorCopyDescription(CFErrorRef error) { return (CFStringRef)[[(NSError *)error localizedDescription] copy]; }
CFStringRef CFErrorCopyFailureReason(CFErrorRef error) { return (CFStringRef)[[(NSError *)error localizedFailureReason] copy]; }
CFStringRef CFErrorCopyRecoverySuggestion(CFErrorRef error) { return (CFStringRef)[[(NSError *)error localizedRecoverySuggestion] copy]; }
