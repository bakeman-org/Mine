/* SPDX-License-Identifier: MIT */
#include <CoreFoundation/CoreFoundation.h>
#include <CoreServices/LaunchServices.h>
#include <CoreServices/UTType.h>
#include <string.h>

typedef void *FSEventStreamRef;
typedef const void *ConstFSEventStreamRef;

CFStringRef const kUTTypeUTF8PlainText = CFSTR("public.utf8-plain-text");

static const struct { int unused; } mine_converter = { 0 };

void FSEventStreamFlushAsync(FSEventStreamRef stream)
{
    (void)stream;
}

CFStringRef FSEventStreamCopyDescription(ConstFSEventStreamRef stream)
{
    (void)stream;
    return (CFStringRef)CFRetain(CFSTR("Mine FSEventStream"));
}

void FSEventsPurgeEventsForDeviceUpToEventId(unsigned int device, unsigned long long eventId)
{
    (void)device;
    (void)eventId;
}

OSStatus LSCanURLAcceptURL(CFURLRef appURL, CFURLRef itemURL, LSRolesMask roles,
    uint32_t acceptFlags, Boolean *accepts)
{
    (void)appURL;
    (void)itemURL;
    (void)roles;
    (void)acceptFlags;
    if (accepts) *accepts = 0;
    return 0;
}

CFURLRef LSCopyDefaultApplicationURLForURL(CFURLRef url, LSRolesMask roles, CFErrorRef *error)
{
    (void)url;
    (void)roles;
    if (error) *error = NULL;
    return NULL;
}

CFStringRef LSCopyDefaultHandlerForURLScheme(CFStringRef scheme)
{
    (void)scheme;
    return NULL;
}

CFStringRef LSCopyDefaultRoleHandlerForContentType(CFStringRef contentType, LSRolesMask roles)
{
    (void)contentType;
    (void)roles;
    return NULL;
}

OSStatus LSSetDefaultHandlerForURLScheme(CFStringRef scheme, CFStringRef handler)
{
    (void)scheme;
    (void)handler;
    return 0;
}

OSStatus LSSetDefaultRoleHandlerForContentType(CFStringRef contentType, LSRolesMask roles, CFStringRef handler)
{
    (void)contentType;
    (void)roles;
    (void)handler;
    return 0;
}

void _CSCheckFixDisable(uint64_t flags) { (void)flags; }

OSErr AESendMessage(void) { return -1; }
OSErr AEStreamCreateEvent(void) { return -1; }
OSErr AEStreamWriteKeyDesc(void) { return -1; }
OSErr AEStreamClose(void) { return -1; }
OSErr Gestalt(void) { return -1; }
const void *GetMacOSStatusCommentString(void) { return NULL; }
void HLock(void) {}
void HUnlock(void) {}

TextEncoding CreateTextEncoding(TextEncoding base, TextEncodingVariant variant, TextEncodingFormat format)
{
    return base | (variant << 8) | format;
}

OSStatus TECCreateConverter(TECObjectRef *converter, TextEncoding inputEncoding, TextEncoding outputEncoding)
{
    (void)inputEncoding;
    (void)outputEncoding;
    if (converter) *converter = (TECObjectRef)&mine_converter;
    return 0;
}

OSStatus TECConvertText(TECObjectRef converter, ConstTextPtr input, unsigned long inputLength,
    unsigned long *actualInputLength, TextPtr output, unsigned long outputLength, unsigned long *actualOutputLength)
{
    unsigned long copied = inputLength;
    (void)converter;
    if (actualInputLength) *actualInputLength = inputLength;
    if (output && copied > outputLength) copied = outputLength;
    if (output && copied > 0 && input) memcpy(output, input, (size_t)copied);
    if (actualOutputLength) *actualOutputLength = copied;
    return 0;
}
