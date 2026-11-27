/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <CoreServices/LaunchServices.h>
#include <CoreServices/Metadata.h>
#include <CoreServices/UTType.h>
#include <mine/asset_reader_abi.h>
#include <mine/file_abi.h>
#include <fcntl.h>
#include <math.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define MINE_MD_ATTRIBUTE(name, type, display) CFStringRef const kMDItem##name = CFSTR("kMDItem" #name);
#include <CoreServices/MetadataAttributes.def>
#undef MINE_MD_ATTRIBUTE

#define MD_KEY(name) CFStringRef const name = CFSTR(#name)
MD_KEY(kMDAttributeType);
MD_KEY(kMDAttributeMultiValued);
MD_KEY(kMDAttributeAllValues);
MD_KEY(kMDAttributeDisplayValues);
MD_KEY(kMDAttributeReadOnlyValues);
MD_KEY(kMDExporterAvaliable);
#undef MD_KEY

typedef enum { String, Number, Date, BooleanValue, Strings } AttributeType;
typedef struct {
    const CFStringRef *name;
    AttributeType type;
    NSString *display;
} Attribute;

#define Boolean BooleanValue
#define MINE_MD_ATTRIBUTE(name, type, display) {&kMDItem##name, type, @display},
static const Attribute schema[] = {
#include <CoreServices/MetadataAttributes.def>
};
#undef MINE_MD_ATTRIBUTE
#undef Boolean

static const Attribute *definition(NSString *key) {
    for (NSUInteger i = 0; i < sizeof(schema) / sizeof(schema[0]); ++i)
        if ([key isEqual:(NSString *)*schema[i].name]) return &schema[i];
    return NULL;
}

static CFTypeID valueType(AttributeType type) {
    switch (type) {
    case String: case Strings: return CFStringGetTypeID();
    case Number: return CFNumberGetTypeID();
    case Date: return CFDateGetTypeID();
    case BooleanValue: return CFBooleanGetTypeID();
    }
    return 0;
}

static BOOL knownValue(NSString *key, id value) {
    if (!value) return NO;
    const Attribute *attribute = definition(key);
    if (!attribute) return YES;
    if (attribute->type == Strings) {
        if (![value isKindOfClass:NSArray.class]) return NO;
        for (id part in value) if (![part isKindOfClass:NSString.class]) return NO;
        return YES;
    }
    return CFGetTypeID((CFTypeRef)value) == valueType(attribute->type);
}

static NSArray *copyTypeTree(NSString *type) {
    if (!type) return nil;
    NSMutableArray *types = [NSMutableArray arrayWithObject:type];
    NSMutableSet *seen = [NSMutableSet setWithObject:type];
    for (NSUInteger i = 0; i < types.count; ++i) {
        NSDictionary *entry = [(NSDictionary *)UTTypeCopyDeclaration((CFStringRef)types[i]) autorelease];
        for (NSString *parent in entry[@"UTTypeConformsTo"]) {
            if ([seen containsObject:parent]) continue;
            [seen addObject:parent];
            [types addObject:parent];
        }
    }
    return [types copy];
}

static NSDate *dateForTime(struct timespec time) {
    return [NSDate dateWithTimeIntervalSince1970:(double)time.tv_sec + 1e-9 * time.tv_nsec];
}

static id metadataAttribute(NSURL *url, NSString *key) {
    NSString *name = [@"com.apple.metadata:" stringByAppendingString:key];
    const char *path = url.fileSystemRepresentation;
    long size = mine_file_read_attribute(path, name.UTF8String, NULL, 0, 1);
    if (size <= 0) return nil;
    NSMutableData *bytes = [NSMutableData dataWithLength:(NSUInteger)size];
    if (mine_file_read_attribute(path, name.UTF8String, bytes.mutableBytes, bytes.length, 1) != size) return nil;
    return [NSPropertyListSerialization propertyListWithData:bytes options:NSPropertyListImmutable format:NULL error:NULL];
}

static NSDictionary *tagsFromBytes(const void *bytes, uint64_t length) {
    NSMutableDictionary *tags = [NSMutableDictionary dictionary];
    if (!bytes || length > SIZE_MAX) return tags;
    const char *cursor = bytes, *end = cursor + length;
    while (cursor < end) {
        const char *separator = memchr(cursor, 0, end - cursor);
        if (!separator || separator + 1 == end) break;
        const char *finish = memchr(separator + 1, 0, end - separator - 1);
        if (!finish) break;
        NSString *name = [[NSString stringWithUTF8String:cursor] lowercaseString];
        NSString *value = [NSString stringWithUTF8String:separator + 1];
        if (name.length && value.length) tags[name] = value;
        cursor = finish + 1;
    }
    return tags;
}

static void addMediaTags(NSMutableDictionary *values, NSDictionary *tags) {
    const struct { NSString *tag, *attribute; } strings[] = {
        {@"title", @"kMDItemTitle"}, {@"album", @"kMDItemAlbum"}, {@"composer", @"kMDItemComposer"},
        {@"genre", @"kMDItemGenre"}, {@"lyricist", @"kMDItemLyricist"}, {@"copyright", @"kMDItemCopyright"},
        {@"encoder", @"kMDItemAudioEncodingApplication"}, {@"comment", @"kMDItemInformation"},
        {@"make", @"kMDItemAcquisitionMake"}, {@"model", @"kMDItemAcquisitionModel"}
    };
    for (NSUInteger i = 0; i < sizeof(strings) / sizeof(strings[0]); ++i) {
        NSString *value = tags[strings[i].tag];
        if (value) values[strings[i].attribute] = value;
    }
    NSString *artist = tags[@"artist"];
    if (artist) values[(NSString *)kMDItemAuthors] = @[artist];
    NSInteger track = [tags[@"track"] integerValue];
    if (track > 0) values[(NSString *)kMDItemAudioTrackNumber] = @(track);
    NSString *date = tags[@"date"];
    if (date.length >= 4) {
        NSInteger year = [[date substringToIndex:4] integerValue];
        if (year > 0) values[(NSString *)kMDItemRecordingYear] = @(year);
    }
}

static NSDictionary *copyMediaMetadata(NSURL *url, BOOL image) {
    int fd = open(url.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) return nil;
    mine_reader_metadata_track *tracks = NULL;
    void *tagBytes = NULL;
    uint32_t count = 0;
    uint64_t tagLength = 0;
    int status = mine_host_asset_reader_metadata(fd, &tracks, &count, &tagBytes, &tagLength);
    close(fd);
    if (status) return nil;

    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    NSMutableArray *codecs = [NSMutableArray array], *types = [NSMutableArray array];
    double duration = 0, audioRate = 0, videoRate = 0;
    uint32_t width = 0, height = 0, sampleRate = 0, channels = 0, sampleBits = 0;
    for (uint32_t i = 0; i < count; ++i) {
        const mine_reader_track *track = &tracks[i].track;
        NSString *type = nil;
        if (track->media_type == 0x76696465) {
            type = image ? @"Image" : @"Video";
            videoRate += track->bit_rate;
            if ((uint64_t)track->width * track->height > (uint64_t)width * height) {
                width = track->width;
                height = track->height;
                if (image) sampleBits = tracks[i].bits_per_sample;
            }
        } else if (track->media_type == 0x736f756e) {
            type = @"Sound";
            audioRate += track->bit_rate;
            if (!sampleRate && track->audio_format) {
                sampleRate = track->audio_format >> 8;
                channels = track->audio_format & 255;
                sampleBits = tracks[i].bits_per_sample;
            }
        } else if (track->media_type == 0x7362746c) type = @"Subtitle";
        if (!type) continue;
        if (![types containsObject:type]) [types addObject:type];
        NSString *codec = [NSString stringWithUTF8String:tracks[i].codec];
        if (codec.length && ![codecs containsObject:codec]) [codecs addObject:codec];
        if (track->duration.valid && track->duration.scale > 0)
            duration = fmax(duration, (double)track->duration.value / track->duration.scale);
    }
    free(tracks);
    if (width && height) {
        values[(NSString *)kMDItemPixelWidth] = @(width);
        values[(NSString *)kMDItemPixelHeight] = @(height);
        values[(NSString *)kMDItemPixelCount] = @((uint64_t)width * height);
    }
    if (channels) values[(NSString *)kMDItemAudioChannelCount] = @(channels);
    if (sampleRate) values[(NSString *)kMDItemAudioSampleRate] = @(sampleRate);
    if (sampleBits) values[(NSString *)kMDItemBitsPerSample] = @(sampleBits);
    if (!image) {
        if (duration > 0) values[(NSString *)kMDItemDurationSeconds] = @(duration);
        if (audioRate > 0) values[(NSString *)kMDItemAudioBitRate] = @(audioRate);
        if (videoRate > 0) values[(NSString *)kMDItemVideoBitRate] = @(videoRate);
        if (audioRate + videoRate > 0) values[(NSString *)kMDItemTotalBitRate] = @(audioRate + videoRate);
        if (codecs.count) values[(NSString *)kMDItemCodecs] = [[codecs copy] autorelease];
        if (types.count) values[(NSString *)kMDItemMediaTypes] = [[types copy] autorelease];
    }
    addMediaTags(values, tagsFromBytes(tagBytes, tagLength));
    free(tagBytes);
    return [values copy];
}

@interface MineMetadataItem : NSObject {
    NSURL *_url;
    struct stat _file;
    NSArray *_typeTree;
    NSDictionary *_media;
    BOOL _readType, _readMedia;
}
- (instancetype)initWithURL:(NSURL *)url;
- (id)attribute:(NSString *)key;
- (dev_t)mineDevice;
- (void)mineCopyFileStatus:(struct stat *)status;
@end

@implementation MineMetadataItem
- (instancetype)initWithURL:(NSURL *)url {
    if ((self = [super init])) {
        if (!url.isFileURL || !url.fileSystemRepresentation || lstat(url.fileSystemRepresentation, &_file)) {
            [self release];
            return nil;
        }
        _url = [url.absoluteURL copy];
    }
    return self;
}

- (void)dealloc {
    [_url release];
    [_typeTree release];
    [_media release];
    [super dealloc];
}

- (dev_t)mineDevice { return _file.st_dev; }
- (void)mineCopyFileStatus:(struct stat *)status { *status = _file; }
- (NSUInteger)hash { return _url.hash; }
- (BOOL)isEqual:(id)value {
    return [value isKindOfClass:MineMetadataItem.class] && [_url isEqual:((MineMetadataItem *)value)->_url];
}

- (id)resource:(NSURLResourceKey)key {
    id value = nil;
    [_url getResourceValue:&value forKey:key error:NULL];
    return value;
}

- (NSArray *)typeTree {
    @synchronized(self) {
        if (!_readType) {
            _typeTree = copyTypeTree([self resource:NSURLTypeIdentifierKey]);
            _readType = YES;
        }
        return _typeTree;
    }
}

- (id)mediaAttribute:(NSString *)key {
    @synchronized(self) {
        if (!_readMedia) {
            NSArray *types = [self typeTree];
            BOOL image = [types containsObject:(NSString *)kUTTypeImage];
            BOOL media = [types containsObject:@"public.audiovisual-content"];
            if (S_ISREG(_file.st_mode) && (image || media)) _media = copyMediaMetadata(_url, image);
            _readMedia = YES;
        }
        return _media[key];
    }
}

- (id)attribute:(NSString *)key {
    if ([key isEqual:(NSString *)kMDItemTextContent]) return nil;
    if ([key isEqual:(NSString *)kMDItemPath]) return _url.path;
    if ([key isEqual:NSMetadataItemURLKey]) return _url;
    if ([key isEqual:NSMetadataItemIsUbiquitousKey]) return [self resource:NSURLIsUbiquitousItemKey] ?: @NO;
    if ([key hasPrefix:@"NSMetadataUbiquitousItem"]) return nil;
    if ([key isEqual:(NSString *)kMDItemFSName]) return _url.lastPathComponent;
    if ([key isEqual:(NSString *)kMDItemDisplayName]) return [self resource:NSURLLocalizedNameKey];
    if ([key isEqual:(NSString *)kMDItemFSSize]) return @((uint64_t)(S_ISDIR(_file.st_mode) ? 0 : _file.st_size));
    if ([key isEqual:(NSString *)kMDItemFSOwnerUserID]) return @(_file.st_uid);
    if ([key isEqual:(NSString *)kMDItemFSOwnerGroupID]) return @(_file.st_gid);
    if ([key isEqual:(NSString *)kMDItemFSCreationDate])
        return _file.st_birthtime || _file.st_birthtimespec.tv_nsec ? dateForTime(_file.st_birthtimespec) : nil;
    if ([key isEqual:(NSString *)kMDItemFSContentChangeDate]) return dateForTime(_file.st_mtimespec);
    if ([key isEqual:(NSString *)kMDItemAttributeChangeDate]) return dateForTime(_file.st_ctimespec);
    if ([key isEqual:(NSString *)kMDItemFSInvisible]) return [self resource:NSURLIsHiddenKey] ?: @NO;
    if ([key isEqual:(NSString *)kMDItemFSIsExtensionHidden]) return [self resource:NSURLHasHiddenExtensionKey] ?: @NO;
    if ([key isEqual:(NSString *)kMDItemFSLabel]) return [self resource:NSURLLabelNumberKey] ?: @0;
    if ([key isEqual:(NSString *)kMDItemUserTags]) return [self resource:NSURLTagNamesKey];
    if ([key isEqual:(NSString *)kMDItemFSNodeCount] && S_ISDIR(_file.st_mode)) {
        NSArray *children = [NSFileManager.defaultManager contentsOfDirectoryAtPath:_url.path error:NULL];
        return children ? @(children.count) : nil;
    }
    if ([key isEqual:(NSString *)kMDItemContentType]) return [self typeTree].firstObject;
    if ([key isEqual:(NSString *)kMDItemContentTypeTree]) return [self typeTree];
    if ([key isEqual:(NSString *)kMDItemKind]) {
        CFStringRef kind = NULL;
        LSCopyKindStringForURL((CFURLRef)_url, &kind);
        return [(NSString *)kind autorelease];
    }
    if (S_ISDIR(_file.st_mode) && ([key isEqual:(NSString *)kMDItemCFBundleIdentifier] ||
                                  [key isEqual:(NSString *)kMDItemVersion])) {
        NSBundle *bundle = [NSBundle bundleWithURL:_url];
        if ([key isEqual:(NSString *)kMDItemCFBundleIdentifier]) return bundle.bundleIdentifier;
        id version = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        return [version isKindOfClass:NSString.class] ? version : nil;
    }
    id stored = metadataAttribute(_url, key);
    if (knownValue(key, stored)) return stored;
    return [self mediaAttribute:key];
}

- (id)valueForKey:(NSString *)key { return [self attribute:key]; }
@end

BOOL mine_mditem_matches_device(MDItemRef item, dev_t device) {
    return [(MineMetadataItem *)item mineDevice] == device;
}

void mine_mditem_copy_file_status(MDItemRef item, struct stat *status) {
    [(MineMetadataItem *)item mineCopyFileStatus:status];
}

CFTypeID MDItemGetTypeID(void) { return (CFTypeID)MineMetadataItem.class; }

static BOOL supportedAllocator(CFAllocatorRef allocator) {
    return !allocator || allocator == kCFAllocatorSystemDefault || allocator == kCFAllocatorMalloc ||
           allocator == kCFAllocatorMallocZone;
}

MDItemRef MDItemCreateWithURL(CFAllocatorRef allocator, CFURLRef url) {
    if (!supportedAllocator(allocator) || !url || CFGetTypeID(url) != CFURLGetTypeID()) return NULL;
    @autoreleasepool { return (MDItemRef)[[MineMetadataItem alloc] initWithURL:(NSURL *)url]; }
}

MDItemRef MDItemCreate(CFAllocatorRef allocator, CFStringRef path) {
    if (!path || CFGetTypeID(path) != CFStringGetTypeID() || ![(NSString *)path length]) return NULL;
    @autoreleasepool {
        return MDItemCreateWithURL(allocator, (CFURLRef)[NSURL fileURLWithPath:(NSString *)path]);
    }
}

CFTypeRef MDItemCopyAttribute(MDItemRef item, CFStringRef name) {
    if (CFGetTypeID(item) != MDItemGetTypeID() || CFGetTypeID(name) != CFStringGetTypeID()) return NULL;
    @autoreleasepool { return (CFTypeRef)[[(MineMetadataItem *)item attribute:(NSString *)name] retain]; }
}

CFArrayRef MDItemCopyAttributeNames(MDItemRef item) {
    if (CFGetTypeID(item) != MDItemGetTypeID()) return NULL;
    @autoreleasepool {
        NSMutableArray *names = [NSMutableArray array];
        for (NSUInteger i = 0; i < sizeof(schema) / sizeof(schema[0]); ++i) {
            NSString *name = (NSString *)*schema[i].name;
            if ([(MineMetadataItem *)item attribute:name]) [names addObject:name];
        }
        return (CFArrayRef)[names copy];
    }
}

CFDictionaryRef MDItemCopyAttributes(MDItemRef item, CFArrayRef names) {
    if (CFGetTypeID(item) != MDItemGetTypeID() || CFGetTypeID(names) != CFArrayGetTypeID()) return NULL;
    @autoreleasepool {
        NSMutableDictionary *values = [NSMutableDictionary dictionary];
        for (id name in (NSArray *)names) {
            if (![name isKindOfClass:NSString.class]) return NULL;
            id value = [(MineMetadataItem *)item attribute:name];
            if (value) values[name] = value;
        }
        return (CFDictionaryRef)[values copy];
    }
}

CFDictionaryRef MDItemCopyAttributeList(MDItemRef item, CFStringRef firstName, ...) {
    @autoreleasepool {
        NSMutableArray *names = [NSMutableArray array];
        va_list args;
        va_start(args, firstName);
        for (CFStringRef name = firstName; name; name = va_arg(args, CFStringRef))
            [names addObject:(NSString *)name];
        va_end(args);
        return MDItemCopyAttributes(item, (CFArrayRef)names);
    }
}

CFArrayRef MDSchemaCopyAllAttributes(void) {
    @autoreleasepool {
        NSMutableArray *names = [NSMutableArray arrayWithCapacity:sizeof(schema) / sizeof(schema[0])];
        for (NSUInteger i = 0; i < sizeof(schema) / sizeof(schema[0]); ++i) [names addObject:(NSString *)*schema[i].name];
        return (CFArrayRef)[names copy];
    }
}

CFDictionaryRef MDSchemaCopyAttributesForContentType(CFStringRef type) {
    if (CFGetTypeID(type) != CFStringGetTypeID() || !UTTypeIsDeclared(type)) return NULL;
    @autoreleasepool {
        NSArray *base = @[(NSString *)kMDItemPath, (NSString *)kMDItemFSName, (NSString *)kMDItemDisplayName,
                          (NSString *)kMDItemFSSize, (NSString *)kMDItemContentType, (NSString *)kMDItemKind,
                          (NSString *)kMDItemContentTypeTree, (NSString *)kMDItemFSCreationDate,
                          (NSString *)kMDItemFSContentChangeDate];
        BOOL media = UTTypeConformsTo(type, CFSTR("public.audiovisual-content"));
        BOOL image = UTTypeConformsTo(type, kUTTypeImage);
        NSMutableArray *keys = [NSMutableArray arrayWithArray:base];
        if (media || image) [keys addObjectsFromArray:@[(NSString *)kMDItemPixelWidth, (NSString *)kMDItemPixelHeight,
                                                        (NSString *)kMDItemPixelCount, (NSString *)kMDItemBitsPerSample]];
        if (media) [keys addObjectsFromArray:@[(NSString *)kMDItemDurationSeconds, (NSString *)kMDItemCodecs,
                                               (NSString *)kMDItemMediaTypes, (NSString *)kMDItemAudioChannelCount,
                                               (NSString *)kMDItemAudioSampleRate, (NSString *)kMDItemTotalBitRate]];
        NSArray *attributes = [[keys copy] autorelease];
        return (CFDictionaryRef)[@{(NSString *)kMDAttributeAllValues:attributes,
                                  (NSString *)kMDAttributeDisplayValues:attributes,
                                  (NSString *)kMDAttributeReadOnlyValues:attributes,
                                  (NSString *)kMDExporterAvaliable:@(image || media)} copy];
    }
}

CFStringRef MDSchemaCopyDisplayNameForAttribute(CFStringRef name) {
    if (CFGetTypeID(name) != CFStringGetTypeID()) return NULL;
    const Attribute *attribute = definition((NSString *)name);
    return attribute ? (CFStringRef)[attribute->display copy] : NULL;
}

CFStringRef MDSchemaCopyDisplayDescriptionForAttribute(CFStringRef name) {
    return MDSchemaCopyDisplayNameForAttribute(name);
}

CFDictionaryRef MDSchemaCopyMetaAttributesForAttribute(CFStringRef name) {
    if (CFGetTypeID(name) != CFStringGetTypeID()) return NULL;
    const Attribute *attribute = definition((NSString *)name);
    if (!attribute) return NULL;
    @autoreleasepool {
        return (CFDictionaryRef)[@{(NSString *)kMDAttributeType:@(valueType(attribute->type)),
                                  (NSString *)kMDAttributeMultiValued:@(attribute->type == Strings)} copy];
    }
}
