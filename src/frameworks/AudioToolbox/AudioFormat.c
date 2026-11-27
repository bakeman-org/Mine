/* SPDX-License-Identifier: MIT */
#include <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <stddef.h>
#include <string.h>

static OSStatus layoutLabels(AudioFormatPropertyID id, UInt32 specSize, const void *spec,
                             UInt32 labels[32], UInt32 *count) {
    if (!spec || specSize != sizeof(UInt32))
        return kAudioFormatBadSpecifierSizeError;
    UInt32 value;
    memcpy(&value, spec, sizeof(value));
    *count = 0;
    if (id == kAudioFormatProperty_ChannelLayoutForBitmap) {
        // The height-channel bitmap positions are sparse and differ from their labels.
        static const UInt32 bitmapLabels[32] = {1,  2,  3,  4,  5,  6,  7,  8, 9, 10, 11,
                                                12, 13, 14, 15, 16, 17, 18, 0, 0, 0,  49,
                                                0,  51, 52, 53, 54, 0,  0,  0, 0, 0};
        for (unsigned bit = 0; bit < 32; ++bit)
            if (value & (1u << bit)) {
                if (!bitmapLabels[bit])
                    return kAudioConverterErr_FormatNotSupported;
                labels[(*count)++] = bitmapLabels[bit];
            }
    } else if (value == kAudioChannelLayoutTag_Mono) {
        labels[(*count)++] = 3;
    } else if (value == kAudioChannelLayoutTag_Stereo) {
        labels[(*count)++] = 1;
        labels[(*count)++] = 2;
    } else
        return kAudioConverterErr_FormatNotSupported;
    return 0;
}
OSStatus AudioFormatGetPropertyInfo(AudioFormatPropertyID id, UInt32 specSize, const void *spec,
                                    UInt32 *size) {
    if (!size)
        return -50;
    if (id == kAudioFormatProperty_FormatInfo) {
        *size = sizeof(AudioStreamBasicDescription);
        return 0;
    }
    if (id != kAudioFormatProperty_ChannelLayoutForBitmap &&
        id != kAudioFormatProperty_ChannelLayoutForTag)
        return kAudioConverterErr_PropertyNotSupported;
    UInt32 labels[32], count;
    OSStatus error = layoutLabels(id, specSize, spec, labels, &count);
    if (!error)
        *size = offsetof(AudioChannelLayout, mChannelDescriptions) +
                count * sizeof(AudioChannelDescription);
    return error;
}
OSStatus AudioFormatGetProperty(AudioFormatPropertyID id, UInt32 specSize, const void *spec,
                                UInt32 *size, void *out) {
    if (!size || !out)
        return -50;
    UInt32 required;
    OSStatus error = AudioFormatGetPropertyInfo(id, specSize, spec, &required);
    if (error)
        return error;
    if (*size < required)
        return kAudioFormatBadPropertySizeError;
    if (id == kAudioFormatProperty_FormatInfo) {
        AudioStreamBasicDescription *f = out;
        if (f->mFormatID != kAudioFormatLinearPCM || !f->mChannelsPerFrame || !f->mBitsPerChannel ||
            f->mBitsPerChannel > 64)
            return kAudioConverterErr_FormatNotSupported;
        uint32_t bytes = (f->mBitsPerChannel + 7) / 8;
        if (!(f->mFormatFlags & kAudioFormatFlagIsNonInterleaved)) {
            if (f->mChannelsPerFrame > UINT32_MAX / bytes)
                return kAudioConverterErr_FormatNotSupported;
            bytes *= f->mChannelsPerFrame;
        }
        f->mFramesPerPacket = 1;
        f->mBytesPerPacket = f->mBytesPerFrame = bytes;
    } else {
        UInt32 labels[32], count;
        error = layoutLabels(id, specSize, spec, labels, &count);
        if (error)
            return error;
        AudioChannelLayout *layout = out;
        memset(out, 0, required);
        layout->mNumberChannelDescriptions = count;
        for (UInt32 i = 0; i < count; ++i)
            layout->mChannelDescriptions[i].mChannelLabel = labels[i];
    }
    *size = required;
    return 0;
}
