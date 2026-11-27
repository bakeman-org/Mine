/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFURL.h>
#include <CoreAudio/CoreAudioTypes.h>
#include <float.h>

typedef struct OpaqueMusicSequence *MusicSequence;
typedef struct OpaqueMusicTrack *MusicTrack;
typedef struct OpaqueMusicEventIterator *MusicEventIterator;
typedef double MusicTimeStamp;
typedef UInt32 MusicEventType, MusicSequenceLoadFlags, MusicSequenceFileTypeID;

enum {
    kMusicEventType_NULL=0, kMusicEventType_ExtendedTempo=3, kMusicEventType_Meta=5,
    kMusicEventType_MIDINoteMessage=6, kMusicEventType_MIDIChannelMessage=7, kMusicEventType_MIDIRawData=8,
    kMusicSequenceLoadSMF_PreserveTracks=0, kMusicSequenceLoadSMF_ChannelsToTracks=1,
    kMusicSequenceFile_AnyType=0, kMusicSequenceFile_MIDIType='midi',
    kSequenceTrackProperty_LoopInfo=0, kSequenceTrackProperty_OffsetTime=1,
    kSequenceTrackProperty_MuteStatus=2, kSequenceTrackProperty_SoloStatus=3,
    kSequenceTrackProperty_AutomatedParameters=4, kSequenceTrackProperty_TrackLength=5,
    kSequenceTrackProperty_TimeResolution=6,
    kAudioToolboxErr_InvalidSequenceType=-10846, kAudioToolboxErr_TrackIndexError=-10859,
    kAudioToolboxErr_TrackNotFound=-10858, kAudioToolboxErr_EndOfTrack=-10857,
    kAudioToolboxErr_StartOfTrack=-10856, kAudioToolboxErr_NoSequence=-10854,
};
#define kMusicTimeStamp_EndOfTrack DBL_MAX
typedef struct MIDINoteMessage { UInt8 channel,note,velocity,releaseVelocity; float duration; } MIDINoteMessage;
typedef struct MIDIChannelMessage { UInt8 status,data1,data2,reserved; } MIDIChannelMessage;
typedef struct MIDIRawData { UInt32 length; UInt8 data[1]; } MIDIRawData;
typedef struct MIDIMetaEvent { UInt8 metaEventType,unused1,unused2,unused3; UInt32 dataLength; UInt8 data[1]; } MIDIMetaEvent;
typedef struct ExtendedTempoEvent { double bpm; } ExtendedTempoEvent;
typedef struct MusicTrackLoopInfo { MusicTimeStamp loopDuration; int32_t numberOfLoops; } MusicTrackLoopInfo;

#ifdef __cplusplus
extern "C" {
#endif
OSStatus NewMusicSequence(MusicSequence *);
OSStatus DisposeMusicSequence(MusicSequence);
OSStatus MusicSequenceFileLoad(MusicSequence,CFURLRef,MusicSequenceFileTypeID,MusicSequenceLoadFlags);
OSStatus MusicSequenceFileLoadData(MusicSequence,CFDataRef,MusicSequenceFileTypeID,MusicSequenceLoadFlags);
OSStatus MusicSequenceGetTrackCount(MusicSequence,UInt32 *);
OSStatus MusicSequenceGetIndTrack(MusicSequence,UInt32,MusicTrack *);
OSStatus MusicSequenceGetTempoTrack(MusicSequence,MusicTrack *);
OSStatus MusicTrackGetProperty(MusicTrack,UInt32,void *,UInt32 *);
OSStatus NewMusicEventIterator(MusicTrack,MusicEventIterator *);
OSStatus DisposeMusicEventIterator(MusicEventIterator);
OSStatus MusicEventIteratorSeek(MusicEventIterator,MusicTimeStamp);
OSStatus MusicEventIteratorNextEvent(MusicEventIterator);
OSStatus MusicEventIteratorHasCurrentEvent(MusicEventIterator,Boolean *);
OSStatus MusicEventIteratorGetEventInfo(MusicEventIterator,MusicTimeStamp *,MusicEventType *,const void **,UInt32 *);
#ifdef __cplusplus
}
#endif
