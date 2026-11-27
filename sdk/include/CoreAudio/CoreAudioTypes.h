/* SPDX-License-Identifier: MIT -- LP64 Core Audio public data layout. */
#pragma once
#include <stdint.h>
typedef int32_t OSStatus;
typedef uint32_t UInt32, AudioFormatID, AudioFormatFlags, AudioChannelLayoutTag;
typedef struct AudioStreamBasicDescription {
    double mSampleRate;
    UInt32 mFormatID, mFormatFlags, mBytesPerPacket, mFramesPerPacket, mBytesPerFrame,
           mChannelsPerFrame, mBitsPerChannel, mReserved;
} AudioStreamBasicDescription;
typedef struct AudioFormatListItem {
    AudioStreamBasicDescription mASBD;
    AudioChannelLayoutTag mChannelLayoutTag;
} AudioFormatListItem;
typedef struct AudioStreamPacketDescription {
    int64_t mStartOffset;
    UInt32 mVariableFramesInPacket, mDataByteSize;
} AudioStreamPacketDescription;
typedef struct AudioBuffer { UInt32 mNumberChannels, mDataByteSize; void *mData; } AudioBuffer;
typedef struct AudioBufferList { UInt32 mNumberBuffers; AudioBuffer mBuffers[1]; } AudioBufferList;
typedef struct SMPTETime {
    int16_t mSubframes, mSubframeDivisor;
    UInt32 mCounter, mType, mFlags;
    int16_t mHours, mMinutes, mSeconds, mFrames;
} SMPTETime;
typedef struct AudioTimeStamp {
    double mSampleTime; uint64_t mHostTime; double mRateScalar; uint64_t mWordClockTime;
    SMPTETime mSMPTETime; UInt32 mFlags, mReserved;
} AudioTimeStamp;
typedef struct AudioChannelDescription {
    UInt32 mChannelLabel, mChannelFlags; float mCoordinates[3];
} AudioChannelDescription;
typedef struct AudioChannelLayout {
    UInt32 mChannelLayoutTag, mChannelBitmap, mNumberChannelDescriptions;
    AudioChannelDescription mChannelDescriptions[1];
} AudioChannelLayout;
enum {
    kAudioFormatMPEG4AAC='aac ', kAudioFormatLinearPCM='lpcm', kAudioFormatFlagIsFloat=1, kAudioFormatFlagIsBigEndian=2,
    kAudioFormatFlagIsSignedInteger=4, kAudioFormatFlagIsPacked=8,
    kAudioFormatFlagIsAlignedHigh=16, kAudioFormatFlagIsNonInterleaved=32,
    kAudioTimeStampSampleTimeValid=1, kAudioTimeStampHostTimeValid=2,
    kAudioChannelLayoutTag_UseChannelDescriptions=0, kAudioChannelLayoutTag_UseChannelBitmap=1u<<16,
    kAudioChannelLayoutTag_Mono=(100u<<16)|1, kAudioChannelLayoutTag_Stereo=(101u<<16)|2,
    kAudioChannelLayoutTag_Unknown=0xffff0000u
};
