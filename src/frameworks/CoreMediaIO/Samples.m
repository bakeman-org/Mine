/* SPDX-License-Identifier: MIT */
#import <CoreMediaIO/CoreMediaIO.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#include <string.h>

const CFStringRef kCMIOSampleBufferAttachmentKey_DiscontinuityFlags =
    CFSTR("com.apple.cmio.buffer_attachment.discontinuity_flags");
const CFStringRef kCMIOSampleBufferAttachmentKey_NoDataMarker =
    CFSTR("com.apple.cmio.buffer_attachment.marker.no_data");
const CFStringRef kCMIOSampleBufferAttachmentKey_NumberOfVideoFramesInBuffer =
    CFSTR("com.apple.cmio.buffer_attachment.video.number_of_frames_in_buffer");
const CFStringRef kCMIOSampleBufferAttachmentKey_PulldownCadenceInfo =
    CFSTR("com.apple.cmio.buffer_attachment.pulldown_cadence_info");
const CFStringRef kCMIOSampleBufferAttachmentKey_SMPTETime =
    CFSTR("com.apple.cmio.buffer_attachment.core_audio_smpte_time");
static const CFStringRef sequenceKey = CFSTR("com.apple.cmio.buffer_attachment.sequence_number");

static void setSampleAttachments(CMSampleBufferRef sample, uint64_t sequence, UInt32 flags) {
    @autoreleasepool {
        CMSetAttachment(sample, sequenceKey, (CFTypeRef)@(sequence), kCMAttachmentMode_ShouldPropagate);
        CMSetAttachment(sample, kCMIOSampleBufferAttachmentKey_DiscontinuityFlags,
                        (CFTypeRef)@(flags), kCMAttachmentMode_ShouldPropagate);
    }
}

OSStatus CMIOSampleBufferCreate(CFAllocatorRef allocator, CMBlockBufferRef data, CMFormatDescriptionRef format,
    UInt32 count, UInt32 timingCount, const CMSampleTimingInfo *timing, UInt32 sizeCount, const size_t *sizes,
    uint64_t sequence, UInt32 flags, CMSampleBufferRef *sample) {
    if (!sample) return -50;
    *sample = NULL;
    if (!format || !timing ||
        (CMFormatDescriptionGetMediaType(format) == 'vide' && (count != 1 || sizeCount != 1))) return -50;
    OSStatus status = CMSampleBufferCreateReady(allocator, data, format, count, timingCount, timing, sizeCount, sizes, sample);
    if (!status) setSampleAttachments(*sample, sequence, flags);
    return status;
}

OSStatus CMIOSampleBufferCreateForImageBuffer(CFAllocatorRef allocator, CVImageBufferRef image,
    CMVideoFormatDescriptionRef format, const CMSampleTimingInfo *timing, uint64_t sequence, UInt32 flags,
    CMSampleBufferRef *sample) {
    if (!sample) return -50;
    *sample = NULL;
    if (!format || !timing) return -50;
    OSStatus status = CMSampleBufferCreateReadyWithImageBuffer(allocator, image, format, timing, sample);
    if (!status) setSampleAttachments(*sample, sequence, flags);
    return status;
}

uint64_t CMIOSampleBufferGetSequenceNumber(CMSampleBufferRef sample) {
    if (!sample) return UINT64_MAX;
    NSNumber *number = (NSNumber *)CMGetAttachment(sample, sequenceKey, NULL);
    return [number isKindOfClass:NSNumber.class] ? number.unsignedLongLongValue : UINT64_MAX;
}

CFDictionaryRef CMIOMetadataCopyAsDictionary(CFAllocatorRef allocator, CFTypeRef keySpace, CFTypeRef key,
    CFTypeRef value, CFDictionaryRef properties) {
    if (!keySpace || !key || !value) return NULL;
    const void *keys[] = {CFSTR("com.apple.cmio.metadata_dictionary_key.key_space"),
                          CFSTR("com.apple.cmio.metadata_dictionary_key.key"),
                          CFSTR("com.apple.cmio.metadata_dictionary_key.value"),
                          CFSTR("com.apple.cmio.metadata_dictionary_key.properties")};
    const void *values[] = {keySpace, key, value, properties};
    return CFDictionaryCreate(allocator, keys, values, properties ? 4 : 3,
                              &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
}

static const CFStringRef formatKey = CFSTR("com.apple.cmio.audio.compressionoptions.asbd");
static const CFStringRef layoutKey = CFSTR("com.apple.cmio.audio.compressionoptions.acl");
static const CFStringRef settingsKey = CFSTR("com.apple.cmio.audio.compressionoptions.settings");
static const CFStringRef cookieKey = CFSTR("com.apple.cmio.audio.compressionoptions.magiccookie");

OSStatus CMIOUnitUtilityCreateAudioCompressionOptionsDictionary(CFAllocatorRef allocator,
    const AudioStreamBasicDescription *format, const AudioChannelLayout *layout, UInt32 layoutSize,
    CFPropertyListRef settings, const void *cookie, UInt32 cookieSize, CFDictionaryRef *result) {
    if (!result) return -50;
    *result = NULL;
    if ((!layout && layoutSize) || (!cookie && cookieSize)) return -50;
    const void *keys[4], *values[4];
    CFDataRef bytes[3] = {NULL, NULL, NULL};
    const void *fields[] = {format, layout, cookie};
    const CFIndex sizes[] = {sizeof(*format), layoutSize, cookieSize};
    const CFStringRef byteKeys[] = {formatKey, layoutKey, cookieKey};
    CFIndex count = 0;
    for (unsigned index = 0; index < 3; ++index) {
        if (!fields[index]) continue;
        bytes[index] = CFDataCreate(allocator, fields[index], sizes[index]);
        if (!bytes[index]) goto cleanup;
        keys[count] = byteKeys[index];
        values[count++] = bytes[index];
    }
    if (settings) {
        keys[count] = settingsKey;
        values[count++] = settings;
    }
    *result = CFDictionaryCreate(allocator, keys, values, count,
                                 &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
cleanup:
    for (unsigned index = 0; index < 3; ++index)
        if (bytes[index]) CFRelease(bytes[index]);
    return *result ? 0 : -108;
}

static OSStatus compressionData(CFDictionaryRef options, CFStringRef key, CFDataRef *data, UInt32 *size) {
    *data = CFDictionaryGetValue(options, key);
    if (!*data) { *size = 0; return 0; }
    if (CFGetTypeID(*data) != CFDataGetTypeID()) return -50;
    CFIndex length = CFDataGetLength(*data);
    if (length < 0 || (uint64_t)length > UINT32_MAX) return -67443;
    *size = (UInt32)length;
    return 0;
}

OSStatus CMIOUnitUtilityGetAudioCompressionOptionsDictionaryFields(CFDictionaryRef options,
    AudioStreamBasicDescription *format, UInt32 layoutCapacity, AudioChannelLayout *layout, UInt32 *layoutSize,
    CFPropertyListRef *settings, UInt32 cookieCapacity, void *cookie, UInt32 *cookieSize) {
    if (!options || CFGetTypeID(options) != CFDictionaryGetTypeID()) return -50;
    CFDataRef formatData, layoutData, cookieData;
    UInt32 formatLength, layoutLength, cookieLength;
    OSStatus status = compressionData(options, formatKey, &formatData, &formatLength);
    if (!status) status = compressionData(options, layoutKey, &layoutData, &layoutLength);
    if (!status) status = compressionData(options, cookieKey, &cookieData, &cookieLength);
    if (status) return status;
    if (layoutSize) *layoutSize = layoutLength;
    if (cookieSize) *cookieSize = cookieLength;
    if ((formatData && formatLength != sizeof(*format)) ||
        (layout && layoutCapacity != layoutLength) || (cookie && cookieCapacity != cookieLength)) return -67443;
    if (format) {
        if (formatData) memcpy(format, CFDataGetBytePtr(formatData), sizeof(*format));
        else memset(format, 0, sizeof(*format));
    }
    if (layout && layoutLength) memcpy(layout, CFDataGetBytePtr(layoutData), layoutLength);
    if (cookie && cookieLength) memcpy(cookie, CFDataGetBytePtr(cookieData), cookieLength);
    if (settings) *settings = CFDictionaryGetValue(options, settingsKey);
    return 0;
}
