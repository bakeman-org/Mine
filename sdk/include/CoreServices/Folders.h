/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreServices/Files.h>
#include <CoreServices/AEDataModel.h>

enum { kOnSystemDisk=-32768,kOnAppropriateDisk=-32767,kSystemDomain=-32766,
    kLocalDomain=-32765,kNetworkDomain=-32764,kUserDomain=-32763 };
enum { kApplicationSupportFolderType='asup',kCachedDataFolderType='cach',kPreferencesFolderType='pref',
    kTemporaryFolderType='temp',kApplicationsFolderType='apps',kDesktopFolderType='desk',
    kDocumentsFolderType='docs',kLibraryFolderType='dlib',kCurrentUserFolderType='cusr',
    kMusicDocumentsFolderType=0xb5646f63u,kPictureDocumentsFolderType='pdoc',kMovieDocumentsFolderType='mdoc' };

CF_EXTERN_C_BEGIN
OSErr FindFolder(FSVolumeRefNum domain,OSType type,Boolean create,FSVolumeRefNum *volume,int32_t *directory);
OSErr FSFindFolder(FSVolumeRefNum domain,OSType type,Boolean create,FSRef *folder);
CF_EXTERN_C_END
