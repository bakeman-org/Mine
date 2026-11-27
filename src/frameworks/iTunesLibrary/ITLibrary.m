/* SPDX-License-Identifier: MIT */
#import <iTunesLibrary/ITLibrary.h>
#include <errno.h>
#include <stdlib.h>

static NSString *string(NSDictionary *row, NSString *key) {
    id value = row[key];
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static NSNumber *number(NSDictionary *row, NSString *key) {
    id value = row[key];
    return [value isKindOfClass:NSNumber.class] ? value : nil;
}

static BOOL flag(NSDictionary *row, NSString *key) { return [number(row, key) boolValue]; }
static NSUInteger nonnegative(NSDictionary *row, NSString *key) {
    NSNumber *value = number(row, key);
    return [value longLongValue] >= 0 ? [value unsignedIntegerValue] : 0;
}

static NSNumber *identifier(NSString *hex) {
    if (!hex.length || hex.length > 16) return nil;
    unsigned long long value = 0;
    const unsigned char *p = (const unsigned char *)hex.UTF8String;
    if (!p) return nil;
    for (; *p; ++p) {
        unsigned digit;
        if (*p >= '0' && *p <= '9') digit = *p - '0';
        else if (*p >= 'a' && *p <= 'f') digit = *p - 'a' + 10;
        else if (*p >= 'A' && *p <= 'F') digit = *p - 'A' + 10;
        else return nil;
        value = (value << 4) | digit;
    }
    return value ? @(value) : nil;
}

static NSURL *mediaURL(NSString *location) {
    if (!location.length) return nil;
    if (location.isAbsolutePath) return [NSURL fileURLWithPath:location];
    NSURL *url = [NSURL URLWithString:location];
    NSString *scheme = url.scheme.lowercaseString;
    if (url.isFileURL || [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) return url;
    return nil;
}

static BOOL localFile(NSURL *url) {
    return url.isFileURL && (!url.host.length || [url.host.lowercaseString isEqualToString:@"localhost"]);
}

static ITLibMediaItemMediaKind mediaKind(NSDictionary *row, NSURL *url) {
    if (flag(row, @"Podcast")) return ITLibMediaItemMediaKindPodcast;
    if (flag(row, @"Audiobook")) return ITLibMediaItemMediaKindAudiobook;
    if (flag(row, @"Music Video")) return ITLibMediaItemMediaKindMusicVideo;
    if (flag(row, @"TV Show") || string(row, @"Show").length) return ITLibMediaItemMediaKindTVShow;
    if (flag(row, @"Home Video")) return ITLibMediaItemMediaKindHomeVideo;
    if (flag(row, @"Movie") || flag(row, @"Has Video")) return ITLibMediaItemMediaKindMovie;
    if (flag(row, @"Voice Memo")) return ITLibMediaItemMediaKindVoiceMemo;
    if (flag(row, @"iTunes U")) return ITLibMediaItemMediaKindiTunesU;
    if (flag(row, @"Ringtone")) return ITLibMediaItemMediaKindRingtone;
    NSString *extension = url.pathExtension.lowercaseString;
    if (extension && [@[@"mov", @"mp4", @"m4v", @"mkv", @"avi"] containsObject:extension]) return ITLibMediaItemMediaKindMovie;
    if (extension && [@[@"mp3", @"m4a", @"aac", @"wav", @"aif", @"aiff", @"flac", @"alac", @"ogg", @"opus"] containsObject:extension])
        return ITLibMediaItemMediaKindSong;
    if ([string(row, @"Kind").lowercaseString hasSuffix:@"audio file"]) return ITLibMediaItemMediaKindSong;
    return ITLibMediaItemMediaKindUnknown;
}

@interface ITLibMediaEntity (Private)
- (instancetype)initWithPersistentID:(NSNumber *)persistentID;
@end
@implementation ITLibMediaEntity
- (instancetype)initWithPersistentID:(NSNumber *)persistentID {
    if ((self = [super init])) _persistentID = [persistentID retain];
    return self;
}
- (void)dealloc { [_persistentID release]; [super dealloc]; }
@end

@interface ITLibArtist (Private)
- (instancetype)initWithName:(NSString *)name sortName:(NSString *)sortName persistentID:(NSNumber *)persistentID;
@end
@implementation ITLibArtist
- (instancetype)initWithName:(NSString *)name sortName:(NSString *)sortName persistentID:(NSNumber *)persistentID {
    if ((self = [super init])) {
        _name = [name copy];
        _sortName = [sortName copy];
        _persistentID = [persistentID retain];
    }
    return self;
}
- (void)dealloc { [_name release]; [_sortName release]; [_persistentID release]; [super dealloc]; }
@end

@interface ITLibAlbum (Private)
- (instancetype)initWithTrack:(NSDictionary *)track artist:(ITLibArtist *)artist;
@end
@implementation ITLibAlbum
- (instancetype)initWithTrack:(NSDictionary *)track artist:(ITLibArtist *)artist {
    if ((self = [super init])) {
        _title = [string(track, @"Album") copy];
        _sortTitle = [string(track, @"Sort Album") copy];
        _albumArtist = [string(track, @"Album Artist") copy];
        _artist = [artist retain];
        if (_albumArtist.length && ![_albumArtist isEqualToString:artist.name]) {
            [_artist release];
            _artist = [[ITLibArtist alloc] initWithName:_albumArtist sortName:string(track, @"Sort Album Artist") persistentID:nil];
        }
        _persistentID = [identifier(string(track, @"Album Persistent ID")) retain];
        _compilation = flag(track, @"Compilation");
        _trackCount = nonnegative(track, @"Track Count");
        _discCount = nonnegative(track, @"Disc Count");
        _discNumber = nonnegative(track, @"Disc Number");
    }
    return self;
}
- (void)dealloc {
    [_title release]; [_sortTitle release]; [_albumArtist release]; [_artist release]; [_persistentID release];
    [super dealloc];
}
@end

@interface ITLibMediaItem (Private)
- (instancetype)initWithTrack:(NSDictionary *)track persistentID:(NSNumber *)persistentID;
@end
@implementation ITLibMediaItem
- (instancetype)initWithTrack:(NSDictionary *)track persistentID:(NSNumber *)persistentID {
    if ((self = [super initWithPersistentID:persistentID])) {
        _title = [(string(track, @"Name") ?: @"") copy];
        _sortTitle = [string(track, @"Sort Name") copy];
        _genre = [string(track, @"Genre") copy];
        _kind = [string(track, @"Kind") copy];
        _composer = [string(track, @"Composer") copy];
        NSString *artistName = string(track, @"Artist");
        if (artistName.length) _artist = [[ITLibArtist alloc] initWithName:artistName sortName:string(track, @"Sort Artist")
                                                            persistentID:identifier(string(track, @"Artist Persistent ID"))];
        _album = [[ITLibAlbum alloc] initWithTrack:track artist:_artist];
        _location = [mediaURL(string(track, @"Location")) copy];
        if (localFile(_location)) _locationType = ITLibMediaItemLocationTypeFile;
        else if (_location.isFileURL) _locationType = ITLibMediaItemLocationTypeRemote;
        else if (_location) _locationType = ITLibMediaItemLocationTypeURL;
        else if (flag(track, @"Purchased") || flag(track, @"Apple Music")) _locationType = ITLibMediaItemLocationTypeRemote;
        _mediaKind = mediaKind(track, _location);
        _video = flag(track, @"Has Video") || _mediaKind == ITLibMediaItemMediaKindMovie ||
                 _mediaKind == ITLibMediaItemMediaKindMusicVideo || _mediaKind == ITLibMediaItemMediaKindTVShow ||
                 _mediaKind == ITLibMediaItemMediaKindHomeVideo;
        _drmProtected = flag(track, @"Protected") || [_kind hasPrefix:@"Protected "];
        _totalTime = nonnegative(track, @"Total Time");
        _startTime = nonnegative(track, @"Start Time");
        _stopTime = nonnegative(track, @"Stop Time");
        _trackNumber = nonnegative(track, @"Track Number");
        _year = nonnegative(track, @"Year");
        _fileSize = nonnegative(track, @"Size");
    }
    return self;
}
- (void)dealloc {
    [_title release]; [_sortTitle release]; [_genre release]; [_kind release]; [_composer release];
    [_artist release]; [_album release]; [_location release]; [super dealloc];
}
@end

static ITLibDistinguishedPlaylistKind distinguishedKind(NSDictionary *row) {
    if (flag(row, @"Music")) return ITLibDistinguishedPlaylistKindMusic;
    if (flag(row, @"Movies")) return ITLibDistinguishedPlaylistKindMovies;
    if (flag(row, @"TV Shows")) return ITLibDistinguishedPlaylistKindTVShows;
    if (flag(row, @"Podcasts")) return ITLibDistinguishedPlaylistKindPodcasts;
    if (flag(row, @"Audiobooks")) return ITLibDistinguishedPlaylistKindAudiobooks;
    if (flag(row, @"Purchased Music")) return ITLibDistinguishedPlaylistKindPurchases;
    return nonnegative(row, @"Distinguished Kind");
}

@interface ITLibPlaylist (Private)
- (instancetype)initWithPlaylist:(NSDictionary *)row persistentID:(NSNumber *)persistentID items:(NSArray *)items;
@end
@implementation ITLibPlaylist
- (instancetype)initWithPlaylist:(NSDictionary *)row persistentID:(NSNumber *)persistentID items:(NSArray *)items {
    if ((self = [super initWithPersistentID:persistentID])) {
        _name = [(string(row, @"Name") ?: @"") copy];
        _items = [items copy];
        _parentID = [identifier(string(row, @"Parent Persistent ID")) retain];
        _primary = flag(row, @"Master");
        NSNumber *visible = number(row, @"Visible");
        _visible = !visible || visible.boolValue;
        _distinguishedKind = distinguishedKind(row);
        if (flag(row, @"Folder")) _kind = ITLibPlaylistKindFolder;
        else if (flag(row, @"Genius Mix")) _kind = ITLibPlaylistKindGeniusMix;
        else if (flag(row, @"Genius")) _kind = ITLibPlaylistKindGenius;
        else if (row[@"Smart Info"] || row[@"Smart Criteria"]) _kind = ITLibPlaylistKindSmart;
    }
    return self;
}
- (BOOL)isMaster { return _primary; }
- (void)dealloc { [_name release]; [_items release]; [_parentID release]; [super dealloc]; }
@end

static BOOL libraryError(NSError **error, NSInteger code, NSString *path, NSString *description, NSError *underlying) {
    if (error) {
        NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:description forKey:NSLocalizedDescriptionKey];
        if (path) info[NSFilePathErrorKey] = path;
        if (underlying) info[NSUnderlyingErrorKey] = underlying;
        *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:info];
    }
    return NO;
}

static NSString *configuredPath(const char *name, NSError **error) {
    const char *value = getenv(name);
    if (!value || !*value) return nil;
    NSString *path = [[NSString stringWithUTF8String:value] stringByExpandingTildeInPath];
    if (!path.isAbsolutePath) {
        libraryError(error, EINVAL, path, @"Music library settings must name an absolute local path", nil);
        return nil;
    }
    return path.stringByStandardizingPath;
}

static NSString *findExport(NSError **error) {
    NSError *configuration = nil;
    NSString *explicit = configuredPath("MINE_ITUNES_LIBRARY_XML", &configuration);
    if (configuration) { if (error) *error = configuration; return nil; }
    if (explicit) return explicit;
    NSString *directory = configuredPath("MINE_ITUNES_LIBRARY_DIR", &configuration);
    if (configuration) { if (error) *error = configuration; return nil; }
    NSArray *locations;
    if (directory) locations = @[directory];
    else {
        NSString *home = NSHomeDirectory();
        if (!home.isAbsolutePath) {
            libraryError(error, ENOENT, nil, @"The user home directory is unavailable", nil);
            return nil;
        }
        NSString *music = [home stringByAppendingPathComponent:@"Music"];
        locations = @[[music stringByAppendingPathComponent:@"Music"],
                      [music stringByAppendingPathComponent:@"iTunes"], music];
    }
    NSArray *exportNames = @[@"Library.xml", @"Music Library.xml", @"iTunes Music Library.xml", @"iTunes Library.xml"];
    for (NSString *folder in locations) {
        for (NSString *name in exportNames) {
            NSString *path = [folder stringByAppendingPathComponent:name];
            if ([NSFileManager.defaultManager fileExistsAtPath:path]) return path;
        }
    }
    libraryError(error, ENOENT, directory, @"No Music or iTunes library XML export was found", nil);
    return nil;
}

@interface MineMusicLibrarySnapshot : NSObject {
@public
    NSArray *tracks;
    NSArray *playlists;
    NSString *applicationVersion;
    NSURL *mediaFolder;
    BOOL showContentRatings;
}
@end
@implementation MineMusicLibrarySnapshot
- (void)dealloc { [tracks release]; [playlists release]; [applicationVersion release]; [mediaFolder release]; [super dealloc]; }
@end

static BOOL validPlaylistTree(NSDictionary<NSNumber *, ITLibPlaylist *> *playlists) {
    NSMutableDictionary<NSNumber *, NSNumber *> *state = [NSMutableDictionary dictionaryWithCapacity:playlists.count];
    for (NSNumber *root in playlists) {
        if (state[root]) continue;
        NSMutableArray *path = [NSMutableArray array];
        NSNumber *current = root;
        while (current && playlists[current]) {
            unsigned status = [state[current] unsignedIntValue];
            if (status == 1) return NO;
            if (status == 2) break;
            state[current] = @1;
            [path addObject:current];
            current = playlists[current].parentID;
        }
        for (NSNumber *visited in path) state[visited] = @2;
    }
    return YES;
}

static MineMusicLibrarySnapshot *readExport(NSString *path, NSError **error) {
    NSError *underlying = nil;
    NSString *resolved = [NSURL fileURLWithPath:path].URLByResolvingSymlinksInPath.path;
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:resolved ?: path error:&underlying];
    if (!attributes) {
        if (error) *error = underlying;
        if (!underlying) libraryError(error, ENOENT, path, @"The Music library XML export does not exist", nil);
        return nil;
    }
    if (![attributes.fileType isEqualToString:NSFileTypeRegular]) {
        libraryError(error, EINVAL, path, @"The Music library XML export must be a regular file", nil);
        return nil;
    }
    const NSUInteger maxBytes = 128UL * 1024 * 1024;
    if (attributes.fileSize > maxBytes) {
        libraryError(error, EFBIG, path, @"The Music library XML export exceeds the supported size", nil);
        return nil;
    }
    NSData *data = [NSData dataWithContentsOfFile:resolved ?: path options:0 error:&underlying];
    if (!data || data.length > maxBytes) {
        libraryError(error, data ? EFBIG : EIO, path, @"Could not read the Music library XML export", underlying);
        return nil;
    }
    NSPropertyListFormat format = 0;
    id plist = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:&format error:&underlying];
    NSDictionary *root = [plist isKindOfClass:NSDictionary.class] ? plist : nil;
    NSDictionary *rawTracks = root[@"Tracks"];
    NSArray *rawPlaylists = root[@"Playlists"];
    if (format != NSPropertyListXMLFormat_v1_0 || ![rawTracks isKindOfClass:NSDictionary.class] ||
        ![rawPlaylists isKindOfClass:NSArray.class]) {
        libraryError(error, EINVAL, path, @"Expected a Music library XML property list with Tracks and Playlists", underlying);
        return nil;
    }
    NSMutableDictionary<NSNumber *, ITLibMediaItem *> *itemsByID = [NSMutableDictionary dictionaryWithCapacity:rawTracks.count];
    NSMutableSet<NSNumber *> *itemPersistentIDs = [NSMutableSet setWithCapacity:rawTracks.count];
    for (id key in rawTracks) {
        id entry = rawTracks[key];
        NSDictionary *row = [entry isKindOfClass:NSDictionary.class] ? entry : nil;
        NSNumber *trackID = number(row, @"Track ID");
        NSNumber *persistentID = identifier(string(row, @"Persistent ID"));
        if (trackID.longLongValue <= 0 || !persistentID || itemsByID[trackID] || [itemPersistentIDs containsObject:persistentID]) {
            libraryError(error, EINVAL, path, @"The Music library XML export has an invalid or duplicate track ID", nil);
            return nil;
        }
        ITLibMediaItem *item = [[[ITLibMediaItem alloc] initWithTrack:row persistentID:persistentID] autorelease];
        itemsByID[trackID] = item;
        [itemPersistentIDs addObject:persistentID];
    }
    NSMutableArray *tracks = [NSMutableArray arrayWithCapacity:itemsByID.count];
    for (NSNumber *trackID in [[itemsByID allKeys] sortedArrayUsingSelector:@selector(compare:)]) [tracks addObject:itemsByID[trackID]];
    NSMutableArray *playlists = [NSMutableArray arrayWithCapacity:rawPlaylists.count];
    NSMutableDictionary *playlistsByID = [NSMutableDictionary dictionaryWithCapacity:rawPlaylists.count];
    for (id entry in rawPlaylists) {
        NSDictionary *row = [entry isKindOfClass:NSDictionary.class] ? entry : nil;
        NSNumber *persistentID = identifier(string(row, @"Playlist Persistent ID"));
        id references = row[@"Playlist Items"];
        if (!persistentID || playlistsByID[persistentID] || (references && ![references isKindOfClass:NSArray.class])) {
            libraryError(error, EINVAL, path, @"The Music library XML export has an invalid playlist", nil);
            return nil;
        }
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:[references count]];
        for (id ref in references) {
            if (![ref isKindOfClass:NSDictionary.class] || number(ref, @"Track ID").longLongValue <= 0) {
                libraryError(error, EINVAL, path, @"The Music library XML export has an invalid playlist item", nil);
                return nil;
            }
            ITLibMediaItem *item = itemsByID[number(ref, @"Track ID")];
            if (item) [items addObject:item];
        }
        ITLibPlaylist *playlist = [[[ITLibPlaylist alloc] initWithPlaylist:row persistentID:persistentID items:items] autorelease];
        playlistsByID[persistentID] = playlist;
        [playlists addObject:playlist];
    }
    if (!validPlaylistTree(playlistsByID)) {
        libraryError(error, EINVAL, path, @"The Music library XML export has a cycle in the playlist tree", nil);
        return nil;
    }
    MineMusicLibrarySnapshot *snapshot = [[[MineMusicLibrarySnapshot alloc] init] autorelease];
    snapshot->tracks = [tracks copy];
    snapshot->playlists = [playlists copy];
    snapshot->applicationVersion = [string(root, @"Application Version") copy];
    NSURL *folder = mediaURL(string(root, @"Music Folder"));
    if (localFile(folder)) snapshot->mediaFolder = [folder copy];
    snapshot->showContentRatings = flag(root, @"Show Content Ratings");
    return snapshot;
}

@implementation ITLibrary {
    NSString *_path;
    MineMusicLibrarySnapshot *_snapshot;
}
+ (instancetype)libraryWithAPIVersion:(NSString *)version error:(NSError **)error {
    return [self libraryWithAPIVersion:version options:ITLibInitOptionNone error:error];
}
+ (instancetype)libraryWithAPIVersion:(NSString *)version options:(ITLibInitOptions)options error:(NSError **)error {
    return [[[self alloc] initWithAPIVersion:version options:options error:error] autorelease];
}
- (instancetype)initWithAPIVersion:(NSString *)version error:(NSError **)error {
    return [self initWithAPIVersion:version options:ITLibInitOptionNone error:error];
}
- (instancetype)initWithAPIVersion:(NSString *)version options:(ITLibInitOptions)options error:(NSError **)error {
    if (error) *error = nil;
    if (![version isKindOfClass:NSString.class] || ![version isEqualToString:@"1.0"] || options != ITLibInitOptionNone) {
        libraryError(error, ENOTSUP, nil, @"Music library API version 1.0 with eager data loading is supported", nil);
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _path = [findExport(error) copy];
        if (_path) _snapshot = [readExport(_path, error) retain];
        if (!_snapshot) { [self release]; return nil; }
    }
    return self;
}
- (instancetype)init { [self release]; return nil; }
- (NSUInteger)apiMajorVersion { return 1; }
- (NSUInteger)apiMinorVersion { return 0; }
- (NSString *)applicationVersion {
    @synchronized (self) { return _snapshot ? [[_snapshot->applicationVersion retain] autorelease] : nil; }
}
- (NSURL *)mediaFolderLocation {
    @synchronized (self) { return _snapshot ? [[_snapshot->mediaFolder retain] autorelease] : nil; }
}
- (NSURL *)musicFolderLocation { return self.mediaFolderLocation; }
- (BOOL)shouldShowContentRating {
    @synchronized (self) { return _snapshot && _snapshot->showContentRatings; }
}
- (NSArray *)allMediaItems {
    @synchronized (self) { return _snapshot ? [[_snapshot->tracks retain] autorelease] : @[]; }
}
- (NSArray *)allPlaylists {
    @synchronized (self) { return _snapshot ? [[_snapshot->playlists retain] autorelease] : @[]; }
}
- (BOOL)reloadData {
    @synchronized (self) {
        MineMusicLibrarySnapshot *replacement = readExport(_path, NULL);
        if (!replacement) return NO;
        [_snapshot release];
        _snapshot = [replacement retain];
        return YES;
    }
}
- (void)unloadData {
    @synchronized (self) { [_snapshot release]; _snapshot = nil; }
}
- (void)dealloc { [_snapshot release]; [_path release]; [super dealloc]; }
@end
