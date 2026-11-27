/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CFNumber.h>
#include <Security/Security.h>

CFStringRef const kSecDigestSHA1 = CFSTR("SHA1 Digest");
CFStringRef const kSecTransformInputAttributeName = CFSTR("INPUT");
CFStringRef const kSecTransformOutputAttributeName = CFSTR("OUTPUT");
CFStringRef const kSecTransformErrorDomain = CFSTR("com.apple.security.transforms.error");
CFStringRef const kSecBase64Encoding = CFSTR("base64");
CFStringRef const kSecEncodeTypeAttribute = CFSTR("EncodeType");
CFStringRef const kSecDecodeTypeAttribute = CFSTR("DecodeType");
CFStringRef const kSecEncodeLineLengthAttribute = CFSTR("LineLength");
CFStringRef const kSecLineLength64 = CFSTR("64");
CFStringRef const kSecLineLength76 = CFSTR("76");

@interface MineBase64Transform : NSObject {
@public
    NSData *input;
    NSData *output;
    NSNumber *lineLength;
    BOOL decoding;
    BOOL executed;
}
@end

@implementation MineBase64Transform
- (void)dealloc {
    [input release];
    [output release];
    [lineLength release];
    [super dealloc];
}
@end

static void transformError(CFErrorRef *error, CFIndex code, NSString *description) {
    if (error)
        *error = CFErrorCreate(NULL, kSecTransformErrorDomain, code,
                               (CFDictionaryRef)@{NSLocalizedDescriptionKey: description});
}

static SecTransformRef createTransform(CFTypeRef encoding, CFErrorRef *error, BOOL decoding) {
    if (error) *error = NULL;
    if (encoding && !CFEqual(encoding, kSecBase64Encoding)) {
        transformError(error, kSecTransformErrorInvalidInput, @"Unsupported encoding");
        return NULL;
    }
    MineBase64Transform *transform = [MineBase64Transform new];
    transform->decoding = decoding;
    return (SecTransformRef)transform;
}

SecTransformRef SecEncodeTransformCreate(CFTypeRef encoding, CFErrorRef *error) {
    return createTransform(encoding, error, NO);
}

SecTransformRef SecDecodeTransformCreate(CFTypeRef encoding, CFErrorRef *error) {
    return createTransform(encoding, error, YES);
}

static BOOL isTransform(SecTransformRef transform) {
    return [(id)transform isKindOfClass:[MineBase64Transform class]];
}

Boolean SecTransformSetAttribute(SecTransformRef reference, CFStringRef key, CFTypeRef value,
                                 CFErrorRef *error) {
    if (error) *error = NULL;
    if (!isTransform(reference) || !key) {
        transformError(error, kSecTransformInvalidArgument, @"Invalid transform or attribute");
        return false;
    }
    MineBase64Transform *transform = (id)reference;
    @synchronized (transform) {
        if (transform->executed) {
            transformError(error, kSecTransformErrorUnsupportedAttribute, @"Transform has already executed");
            return false;
        }
        if (CFEqual(key, kSecTransformInputAttributeName)) {
            if (value && CFGetTypeID(value) != CFDataGetTypeID()) {
                transformError(error, kSecTransformErrorInvalidType, @"Base64 input must be data");
                return false;
            }
            NSData *inputCopy = [(NSData *)value copy];
            [transform->input release];
            transform->input = inputCopy;
            return true;
        }
        if (!transform->decoding && CFEqual(key, kSecEncodeLineLengthAttribute)) {
            double length = 0;
            if (value && CFGetTypeID(value) == CFNumberGetTypeID())
                length = [(NSNumber *)value doubleValue];
            else if (value && CFEqual(value, kSecLineLength64))
                length = 64;
            else if (value && CFEqual(value, kSecLineLength76))
                length = 76;
            else if (value) {
                transformError(error, kSecTransformErrorInvalidType, @"Line length must be numeric");
                return false;
            }
            if (!(length >= 0 && length <= INT32_MAX) || (uint32_t)length != length) {
                transformError(error, kSecTransformErrorInvalidInput, @"Invalid line length");
                return false;
            }
            NSNumber *newLength = [[NSNumber alloc] initWithUnsignedInt:(uint32_t)length];
            [transform->lineLength release];
            transform->lineLength = newLength;
            return true;
        }
        transformError(error, kSecTransformErrorAttributeNotFound, @"Unknown or read-only attribute");
        return false;
    }
}

CFTypeRef SecTransformGetAttribute(SecTransformRef reference, CFStringRef key) {
    if (!isTransform(reference) || !key) return NULL;
    MineBase64Transform *transform = (id)reference;
    @synchronized (transform) {
        if (CFEqual(key, kSecTransformInputAttributeName)) return (CFTypeRef)transform->input;
        if (CFEqual(key, kSecTransformOutputAttributeName)) return (CFTypeRef)transform->output;
        if (!transform->decoding && CFEqual(key, kSecEncodeLineLengthAttribute))
            return (CFTypeRef)transform->lineLength;
        CFStringRef type = transform->decoding ? kSecDecodeTypeAttribute : kSecEncodeTypeAttribute;
        return CFEqual(key, type) ? kSecBase64Encoding : NULL;
    }
}

static NSData *encodeBase64(NSData *input, NSUInteger lineLength) {
    NSData *encoded = [input base64EncodedDataWithOptions:0];
    if (!lineLength || lineLength >= encoded.length)
        return encoded;
    lineLength = lineLength < 4 ? 4 : lineLength - lineLength % 4;
    const uint8_t *bytes = encoded.bytes;
    NSUInteger length = encoded.length;
    if (length > NSUIntegerMax - (length - 1) / lineLength)
        return nil;
    NSMutableData *lines = [NSMutableData dataWithCapacity:length + (length - 1) / lineLength];
    for (NSUInteger offset = 0; offset < length;) {
        if (offset) [lines appendBytes:"\n" length:1];
        NSUInteger available = length - offset;
        NSUInteger chunk = available < lineLength ? available : lineLength;
        [lines appendBytes:bytes + offset length:chunk];
        offset += chunk;
    }
    return lines;
}

static NSData *decodeBase64(NSData *input) {
    const uint8_t *bytes = input.bytes;
    NSUInteger start = 0;
    NSMutableData *filtered = nil;
    for (NSUInteger i = 0; i < input.length; ++i) {
        uint8_t c = bytes[i];
        if (c != ' ' && c != '\t' && c != '\n' && c != '\r') continue;
        if (!filtered) filtered = [NSMutableData dataWithCapacity:input.length];
        [filtered appendBytes:bytes + start length:i - start];
        start = i + 1;
    }
    if (filtered) [filtered appendBytes:bytes + start length:input.length - start];
    return [[[NSData alloc] initWithBase64EncodedData:filtered ?: input options:0] autorelease];
}

CFTypeRef SecTransformExecute(SecTransformRef reference, CFErrorRef *error) {
    if (error) *error = NULL;
    if (!isTransform(reference)) {
        transformError(error, kSecTransformInvalidArgument, @"Invalid transform");
        return NULL;
    }
    MineBase64Transform *transform = (id)reference;
    @synchronized (transform) {
        if (transform->executed) {
            transformError(error, kSecTransformErrorMoreThanOneOutput, @"Transform has already executed");
            return NULL;
        }
        if (!transform->input) {
            transformError(error, kSecTransformErrorNotInitializedCorrectly, @"Missing transform input");
            return NULL;
        }
        transform->executed = YES;
        NSData *output = transform->decoding ? decodeBase64(transform->input)
                                             : encodeBase64(transform->input, transform->lineLength.unsignedIntValue);
        if (!output) {
            transformError(error, kSecTransformErrorInvalidInput, @"Invalid Base64 data");
            return NULL;
        }
        transform->output = [output copy];
        return (CFTypeRef)[transform->output retain];
    }
}

CFStringRef SecCopyErrorMessageString(OSStatus status, void *reserved) {
    (void)reserved;
    CFStringRef message;
    switch (status) {
        case errSecSuccess: message = CFSTR("No error."); break;
        case errSecUnimplemented: message = CFSTR("This operation is unavailable."); break;
        case errSecParam: message = CFSTR("An invalid parameter was supplied."); break;
        case errSecAllocate: message = CFSTR("Memory allocation failed."); break;
        case errSecNotAvailable: message = CFSTR("No keychain is available."); break;
        case errSecAuthFailed: message = CFSTR("Authentication failed."); break;
        case errSecDuplicateItem: message = CFSTR("The item already exists."); break;
        case errSecItemNotFound: message = CFSTR("The item could not be found."); break;
        case errSecBufferTooSmall: message = CFSTR("The output buffer is too small."); break;
        case errSecInvalidSearchRef: message = CFSTR("The search reference is invalid."); break;
        case errSecInteractionNotAllowed: message = CFSTR("User interaction is unavailable."); break;
        case errSecPolicyNotFound: message = CFSTR("The security policy could not be found."); break;
        case errSecUnknownFormat: message = CFSTR("The data format is unknown."); break;
        case errSecDecode: message = CFSTR("The data could not be decoded."); break;
        case errSecInvalidCertificateRef: message = CFSTR("The certificate reference is invalid."); break;
        case errSecVerifyFailed: message = CFSTR("The signature could not be verified."); break;
        case errSecMissingEntitlement: message = CFSTR("A required entitlement is missing."); break;
        default: return NULL;
    }
    return (CFStringRef)CFRetain(message);
}
