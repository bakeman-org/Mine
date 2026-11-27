/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreAudio/CoreAudioTypes.h>
#include <CoreFoundation/CFURL.h>

typedef struct OpaqueAudioFileID *AudioFileID;
typedef uint32_t AudioFileTypeID, AudioFilePropertyID, AudioFileFlags;
typedef int8_t AudioFilePermissions;

enum {
    kAudioFileReadPermission=1, kAudioFileWritePermission=2, kAudioFileReadWritePermission=3,
    kAudioFileFlags_EraseFile=1, kAudioFileFlags_DontPageAlignAudioData=2,
    kAudioFileCAFType='caff', kAudioFileWAVEType='WAVE', kAudioFileAIFFType='AIFF',
    kAudioFileAIFCType='AIFC', kAudioFileMP3Type='MPG3', kAudioFileM4AType='m4af',
    kAudioFileFLACType='flac',
    kAudioFileUnspecifiedError='wht?', kAudioFileUnsupportedFileTypeError='typ?',
    kAudioFileUnsupportedDataFormatError='fmt?', kAudioFileUnsupportedPropertyError='pty?',
    kAudioFileBadPropertySizeError='!siz', kAudioFilePermissionsError='prm?',
    kAudioFileNotOptimizedError='optm', kAudioFileInvalidChunkError='chk?',
    kAudioFileDoesNotAllow64BitDataSizeError='off?', kAudioFileInvalidPacketOffsetError='pck?',
    kAudioFileInvalidFileError='dta?', kAudioFileOperationNotSupportedError=0x6f703f3f,
    kAudioFileNotOpenError=-38, kAudioFileEndOfFileError=-39, kAudioFilePositionError=-40,
    kAudioFileFileNotFoundError=-43,
    kAudioFilePropertyFileFormat='ffmt', kAudioFilePropertyDataFormat='dfmt',
    kAudioFilePropertyIsOptimized='optm', kAudioFilePropertyMagicCookieData='mgic',
    kAudioFilePropertyAudioDataByteCount='bcnt', kAudioFilePropertyAudioDataPacketCount='pcnt',
    kAudioFilePropertyMaximumPacketSize='psze', kAudioFilePropertyDataOffset='doff',
    kAudioFilePropertyChannelLayout='cmap', kAudioFilePropertyDeferSizeUpdates='dszu',
    kAudioFilePropertyChunkIDs='chid', kAudioFilePropertyInfoDictionary='info',
    kAudioFilePropertyPacketTableInfo='pnfo', kAudioFilePropertyFormatList='flst',
    kAudioFilePropertyPacketSizeUpperBound='pkub', kAudioFilePropertyEstimatedDuration='edur',
    kAudioFilePropertyBitRate='brat', kAudioFilePropertyAudioTrackCount='atct',
};
typedef struct AudioFilePacketTableInfo {
    int64_t mNumberValidFrames;
    int32_t mPrimingFrames, mRemainderFrames;
} AudioFilePacketTableInfo;

#ifdef __cplusplus
extern "C" {
#endif
OSStatus AudioFileCreateWithURL(CFURLRef,AudioFileTypeID,const AudioStreamBasicDescription *,AudioFileFlags,AudioFileID *);
OSStatus AudioFileOpenURL(CFURLRef,AudioFilePermissions,AudioFileTypeID,AudioFileID *);
OSStatus AudioFileClose(AudioFileID);
OSStatus AudioFileGetPropertyInfo(AudioFileID,AudioFilePropertyID,UInt32 *,UInt32 *);
OSStatus AudioFileGetProperty(AudioFileID,AudioFilePropertyID,UInt32 *,void *);
OSStatus AudioFileSetProperty(AudioFileID,AudioFilePropertyID,UInt32,const void *);
OSStatus AudioFileReadBytes(AudioFileID,Boolean,int64_t,UInt32 *,void *);
OSStatus AudioFileWriteBytes(AudioFileID,Boolean,int64_t,UInt32 *,const void *);
OSStatus AudioFileReadPacketData(AudioFileID,Boolean,UInt32 *,AudioStreamPacketDescription *,int64_t,UInt32 *,void *);
OSStatus AudioFileWritePackets(AudioFileID,Boolean,UInt32,const AudioStreamPacketDescription *,int64_t,UInt32 *,const void *);
OSStatus AudioFileCountUserData(AudioFileID,UInt32,UInt32 *);
OSStatus AudioFileGetUserDataSize(AudioFileID,UInt32,UInt32,UInt32 *);
OSStatus AudioFileGetUserData(AudioFileID,UInt32,UInt32,UInt32 *,void *);
OSStatus AudioFileSetUserData(AudioFileID,UInt32,UInt32,UInt32,const void *);
OSStatus AudioFileRemoveUserData(AudioFileID,UInt32,UInt32);
OSStatus AudioFileGetGlobalInfoSize(AudioFilePropertyID,UInt32,void *,UInt32 *);
OSStatus AudioFileGetGlobalInfo(AudioFilePropertyID,UInt32,void *,UInt32 *,void *);
#ifdef __cplusplus
}
#endif
