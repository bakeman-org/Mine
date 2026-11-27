/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

typedef NSUInteger ITLibInitOptions;
enum { ITLibInitOptionNone = 0, ITLibInitOptionLazyLoadData = 1 };

typedef NSUInteger ITLibMediaItemLocationType;
enum {
    ITLibMediaItemLocationTypeUnknown = 0, ITLibMediaItemLocationTypeFile = 1,
    ITLibMediaItemLocationTypeURL = 2, ITLibMediaItemLocationTypeRemote = 3
};
typedef NSUInteger ITLibMediaItemMediaKind;
enum {
    ITLibMediaItemMediaKindUnknown = 1, ITLibMediaItemMediaKindSong = 2,
    ITLibMediaItemMediaKindMovie = 3, ITLibMediaItemMediaKindPodcast = 4,
    ITLibMediaItemMediaKindAudiobook = 5, ITLibMediaItemMediaKindMusicVideo = 7,
    ITLibMediaItemMediaKindTVShow = 8, ITLibMediaItemMediaKindHomeVideo = 12,
    ITLibMediaItemMediaKindRingtone = 14, ITLibMediaItemMediaKindVoiceMemo = 17,
    ITLibMediaItemMediaKindiTunesU = 18, ITLibMediaItemMediaKindBook = 19
};
typedef NSUInteger ITLibPlaylistKind;
enum { ITLibPlaylistKindRegular = 0, ITLibPlaylistKindSmart = 1, ITLibPlaylistKindGenius = 2,
       ITLibPlaylistKindFolder = 3, ITLibPlaylistKindGeniusMix = 4 };
typedef NSUInteger ITLibDistinguishedPlaylistKind;
enum {
    ITLibDistinguishedPlaylistKindNone = 0, ITLibDistinguishedPlaylistKindMovies = 1,
    ITLibDistinguishedPlaylistKindTVShows = 2, ITLibDistinguishedPlaylistKindMusic = 3,
    ITLibDistinguishedPlaylistKindAudiobooks = 4, ITLibDistinguishedPlaylistKindRingtones = 5,
    ITLibDistinguishedPlaylistKindPodcasts = 7, ITLibDistinguishedPlaylistKindVoiceMemos = 14,
    ITLibDistinguishedPlaylistKindPurchases = 16, ITLibDistinguishedPlaylistKindiTunesU = 26,
    ITLibDistinguishedPlaylistKindMusicVideos = 47, ITLibDistinguishedPlaylistKindHomeVideos = 50
};

@interface ITLibMediaEntity : NSObject
@property(readonly, retain) NSNumber *persistentID;
@end

@interface ITLibArtist : NSObject
@property(readonly, copy) NSString *name;
@property(readonly, copy) NSString *sortName;
@property(readonly, retain) NSNumber *persistentID;
@end

@interface ITLibAlbum : NSObject
@property(readonly, copy) NSString *title;
@property(readonly, copy) NSString *sortTitle;
@property(readonly, retain) ITLibArtist *artist;
@property(readonly, copy) NSString *albumArtist;
@property(readonly, getter=isCompilation) BOOL compilation;
@property(readonly) NSUInteger trackCount, discCount, discNumber;
@property(readonly, retain) NSNumber *persistentID;
@end

@interface ITLibMediaItem : ITLibMediaEntity
@property(readonly, copy) NSString *title;
@property(readonly, copy) NSString *sortTitle;
@property(readonly, retain) ITLibArtist *artist;
@property(readonly, retain) ITLibAlbum *album;
@property(readonly, copy) NSString *genre, *kind, *composer;
@property(readonly, copy) NSURL *location;
@property(readonly) ITLibMediaItemLocationType locationType;
@property(readonly) ITLibMediaItemMediaKind mediaKind;
@property(readonly, getter=isVideo) BOOL video;
@property(readonly, getter=isDRMProtected) BOOL drmProtected;
@property(readonly) NSUInteger totalTime, startTime, stopTime, trackNumber, year;
@property(readonly) unsigned long long fileSize;
@end

@interface ITLibPlaylist : ITLibMediaEntity
@property(readonly, copy) NSString *name;
@property(readonly, copy) NSArray<ITLibMediaItem *> *items;
@property(readonly, retain) NSNumber *parentID;
@property(readonly) ITLibPlaylistKind kind;
@property(readonly) ITLibDistinguishedPlaylistKind distinguishedKind;
@property(readonly, getter=isPrimary) BOOL primary;
@property(readonly, getter=isVisible) BOOL visible;
- (BOOL)isMaster;
@end

@interface ITLibrary : NSObject
+ (instancetype)libraryWithAPIVersion:(NSString *)version error:(NSError **)error;
+ (instancetype)libraryWithAPIVersion:(NSString *)version options:(ITLibInitOptions)options error:(NSError **)error;
- (instancetype)initWithAPIVersion:(NSString *)version error:(NSError **)error;
- (instancetype)initWithAPIVersion:(NSString *)version options:(ITLibInitOptions)options error:(NSError **)error;
@property(readonly) NSUInteger apiMajorVersion, apiMinorVersion;
@property(readonly, copy) NSString *applicationVersion;
@property(readonly, copy) NSURL *mediaFolderLocation, *musicFolderLocation;
@property(readonly) BOOL shouldShowContentRating;
@property(readonly, copy) NSArray<ITLibMediaItem *> *allMediaItems;
@property(readonly, copy) NSArray<ITLibPlaylist *> *allPlaylists;
- (BOOL)reloadData;
- (void)unloadData;
@end
