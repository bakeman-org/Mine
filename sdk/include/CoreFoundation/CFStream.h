/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFURL.h>
#include <CoreFoundation/CFError.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct __CFReadStream *CFReadStreamRef;
typedef struct __CFWriteStream *CFWriteStreamRef;
typedef CFIndex CFStreamStatus;
enum {
    kCFStreamStatusNotOpen, kCFStreamStatusOpening, kCFStreamStatusOpen,
    kCFStreamStatusReading, kCFStreamStatusWriting, kCFStreamStatusAtEnd, kCFStreamStatusClosed, kCFStreamStatusError
};
typedef struct { CFIndex domain; SInt32 error; } CFStreamError;
enum { kCFStreamErrorDomainCustom=-1, kCFStreamErrorDomainPOSIX=1, kCFStreamErrorDomainMacOSStatus=2 };
extern CFStringRef const kCFStreamPropertyFileCurrentOffset, kCFStreamPropertyAppendToFile;
extern CFStringRef const kCFStreamSocketSecurityLevelNegotiatedSSL, kCFStreamSocketSecurityLevelSSLv2, kCFStreamSocketSecurityLevelSSLv3, kCFStreamSocketSecurityLevelTLSv1;
extern CFStringRef const kCFStreamPropertyDataWritten;
Boolean CFReadStreamSetProperty(CFReadStreamRef, CFStringRef, CFTypeRef);
CFTypeRef CFReadStreamCopyProperty(CFReadStreamRef, CFStringRef);
CFStreamStatus CFReadStreamGetStatus(CFReadStreamRef);
CFStreamError CFReadStreamGetError(CFReadStreamRef);
CFErrorRef CFReadStreamCopyError(CFReadStreamRef);
CFWriteStreamRef CFWriteStreamCreateWithAllocatedBuffers(CFAllocatorRef, CFAllocatorRef);
CFWriteStreamRef CFWriteStreamCreateWithFile(CFAllocatorRef, CFURLRef);
Boolean CFWriteStreamOpen(CFWriteStreamRef);
void CFWriteStreamClose(CFWriteStreamRef);
CFIndex CFWriteStreamWrite(CFWriteStreamRef, const UInt8 *, CFIndex);
Boolean CFWriteStreamCanAcceptBytes(CFWriteStreamRef);
Boolean CFWriteStreamSetProperty(CFWriteStreamRef, CFStringRef, CFTypeRef);
CFTypeRef CFWriteStreamCopyProperty(CFWriteStreamRef, CFStringRef);
CFStreamStatus CFWriteStreamGetStatus(CFWriteStreamRef);
CFStreamError CFWriteStreamGetError(CFWriteStreamRef);
CFErrorRef CFWriteStreamCopyError(CFWriteStreamRef);
CFReadStreamRef CFReadStreamCreateWithBytesNoCopy(CFAllocatorRef, const UInt8 *, CFIndex, CFAllocatorRef);
CFReadStreamRef CFReadStreamCreateWithFile(CFAllocatorRef, CFURLRef);
Boolean CFReadStreamOpen(CFReadStreamRef);
CFIndex CFReadStreamRead(CFReadStreamRef, UInt8 *, CFIndex);
void CFReadStreamClose(CFReadStreamRef);
#ifdef __cplusplus
}
#endif
