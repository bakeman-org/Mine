/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVFoundation.h>
#import "MineAVMetadataInternal.h"
#import "MineMovieBox.h"
#include <mine/asset_reader_abi.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

static NSData *boxBytes(int fd, uint64_t first, uint64_t last) {
    if (first > last || last - first > SIZE_MAX)
        return nil;
    NSUInteger n = (NSUInteger)(last - first);
    if (!n)
        return [NSData data];
    void *bytes = malloc(n);
    if (!bytes || !readAt(fd, first, bytes, n)) {
        free(bytes);
        return nil;
    }
    return [[[NSData alloc] initWithBytesNoCopy:bytes length:n freeWhenDone:YES] autorelease];
}

static NSString *fourCharacters(uint32_t value) {
    const uint8_t bytes[] = {value >> 24, value >> 16, value >> 8, value};
    return [[[NSString alloc] initWithBytes:bytes length:4 encoding:NSISOLatin1StringEncoding] autorelease];
}

static id typedValue(NSData *data, uint32_t kind, NSString **type) {
    if (kind == 1 || kind == 2) {
        *type = kind == 1 ? @"com.apple.metadata.datatype.UTF-8" : @"com.apple.metadata.datatype.UTF-16";
        return [[[NSString alloc]
            initWithData:data
                encoding:kind == 1 ? NSUTF8StringEncoding : NSUTF16BigEndianStringEncoding] autorelease];
    }
    const uint8_t *p = data.bytes;
    NSUInteger length = data.length;
    uint64_t v = 0;
    if (length && length <= sizeof(v)) {
        for (NSUInteger i = 0; i < length; i++)
            v = (v << 8) | p[i];
        if (kind == 21 || kind == 22) {
            *type = [NSString stringWithFormat:@"com.apple.metadata.datatype.%@%lu",
                                               kind == 21 ? @"int" : @"uint", (unsigned long)length * 8];
            if (kind == 22)
                return @(v);
            if ((p[0] & 128) && length < 8)
                v |= UINT64_MAX << (length * 8);
            return @((int64_t)v);
        }
        if (kind == 23 && length == 4) {
            float value;
            uint32_t bits = (uint32_t)v;
            memcpy(&value, &bits, sizeof(value));
            *type = @"com.apple.metadata.datatype.float32";
            return @(value);
        }
        if (kind == 24 && length == 8) {
            double value;
            memcpy(&value, &v, sizeof(value));
            *type = @"com.apple.metadata.datatype.float64";
            return @(value);
        }
    }
    *type = kind == 13   ? @"com.apple.metadata.datatype.JPEG"
            : kind == 14 ? @"com.apple.metadata.datatype.PNG"
                         : @"com.apple.metadata.datatype.raw-data";
    return data;
}

static NSString *packedLanguage(uint16_t language) {
    if (language < 0x400 || language > 0x7ffe)
        return nil;
    char tag[4] = {(language >> 10) & 31, (language >> 5) & 31, language & 31, 0};
    for (int i = 0; i < 3; i++) {
        if (tag[i] < 1 || tag[i] > 26)
            return nil;
        tag[i] += 'a' - 1;
    }
    return [NSString stringWithUTF8String:tag];
}

static void addItem(NSMutableArray *out, NSString *space, id key, id value, NSString *type,
                    NSString *language) {
    if (!key || !value || !space)
        return;
    AVMutableMetadataItem *item = [AVMutableMetadataItem metadataItem];
    item.keySpace = space;
    item.key = key;
    item.value = value;
    item.dataType = type;
    if (language) {
        item.extendedLanguageTag = language;
        item.locale = [NSLocale localeWithLocaleIdentifier:language];
    }
    [out addObject:[[item copy] autorelease]];
}

static NSArray *keyTable(int fd, MovieBox box) {
    uint8_t fields[8];
    if (box.end - box.begin < 8 || !readAt(fd, box.begin, fields, 8))
        return nil;
    uint32_t count = big32(fields + 4);
    uint64_t position = box.begin + 8;
    if (count > (box.end - position) / 8)
        return nil;
    NSMutableArray *keys = [NSMutableArray array];
    for (uint32_t i = 0; i < count; i++) {
        if (box.end - position < 8 || !readAt(fd, position, fields, 8))
            return nil;
        uint32_t size = big32(fields);
        if (size < 8 || size > box.end - position)
            return nil;
        NSData *bytes = boxBytes(fd, position + 8, position + size);
        NSString *key =
            bytes ? [[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding] autorelease] : nil;
        NSString *space = fourCharacters(big32(fields + 4));
        BOOL valid = key && [AVMetadataItem identifierForKey:key keySpace:space];
        [keys addObject:valid ? @[ space, key ] : (id)[NSNull null]];
        position += size;
    }
    return keys;
}

static void readItemList(int fd, MovieBox meta, NSMutableArray *out) {
    MovieBox handler, list, table;
    uint8_t header[12];
    if (meta.end - meta.begin < 4 || !readAt(fd, meta.begin, header, 4))
        return;
    if (!big32(header))
        meta.begin += 4; /* ISO FullBox or the original QuickTime atom. */
    if (!findBox(fd, meta, FOURCC('h', 'd', 'l', 'r'), &handler) || handler.end - handler.begin < 12 ||
        !readAt(fd, handler.begin, header, 12) || !findBox(fd, meta, FOURCC('i', 'l', 's', 't'), &list))
        return;
    uint32_t scheme = big32(header + 8);
    NSArray *keys = nil;
    if (scheme == FOURCC('m', 'd', 't', 'a')) {
        if (!findBox(fd, meta, FOURCC('k', 'e', 'y', 's'), &table) || !(keys = keyTable(fd, table)))
            return;
    } else if (scheme != FOURCC('m', 'd', 'i', 'r'))
        return;
    for (uint64_t position = list.begin; position < list.end;) {
        MovieBox entry;
        if (!boxAt(fd, position, list.end, &entry))
            break;
        position = entry.end;
        NSString *space = AVMetadataKeySpaceiTunes;
        id key = @(entry.kind);
        if (keys) {
            if (!entry.kind || entry.kind > keys.count)
                continue;
            id pair = keys[entry.kind - 1];
            if (pair == [NSNull null])
                continue;
            space = pair[0];
            key = pair[1];
        } else if (entry.kind == FOURCC('-', '-', '-', '-')) {
            MovieBox mean, name;
            if (!findBox(fd, entry, FOURCC('m', 'e', 'a', 'n'), &mean) ||
                !findBox(fd, entry, FOURCC('n', 'a', 'm', 'e'), &name) || mean.end - mean.begin < 4 ||
                name.end - name.begin < 4)
                continue;
            NSString *domain = [[[NSString alloc] initWithData:boxBytes(fd, mean.begin + 4, mean.end)
                                                      encoding:NSUTF8StringEncoding] autorelease];
            NSString *label = [[[NSString alloc] initWithData:boxBytes(fd, name.begin + 4, name.end)
                                                     encoding:NSUTF8StringEncoding] autorelease];
            if (!domain.length || !label.length)
                continue;
            key = [NSString stringWithFormat:@"%@.%@", domain, label];
        }
        for (uint64_t p = entry.begin; p < entry.end;) {
            MovieBox data;
            if (!boxAt(fd, p, entry.end, &data))
                break;
            p = data.end;
            if (data.kind != FOURCC('d', 'a', 't', 'a') || data.end - data.begin < 8 ||
                !readAt(fd, data.begin, header, 8))
                continue;
            NSData *bytes = boxBytes(fd, data.begin + 8, data.end);
            if (!bytes)
                continue;
            NSString *type = nil;
            id value = typedValue(bytes, big32(header), &type);
            addItem(out, space, key, value, type, packedLanguage((uint16_t)big32(header + 4)));
        }
    }
}

static void readContainer(int fd, MovieBox scope, NSMutableArray *out) {
    MovieBox meta, udta;
    if (findBox(fd, scope, FOURCC('m', 'e', 't', 'a'), &meta))
        readItemList(fd, meta, out);
    if (!findBox(fd, scope, FOURCC('u', 'd', 't', 'a'), &udta))
        return;
    for (uint64_t p = udta.begin; p < udta.end;) {
        MovieBox atom;
        if (!boxAt(fd, p, udta.end, &atom))
            break;
        p = atom.end;
        if (atom.kind == FOURCC('m', 'e', 't', 'a')) {
            readItemList(fd, atom, out);
            continue;
        }
        if ((atom.kind >> 24) != 0xa9)
            continue;
        for (uint64_t pos = atom.begin; atom.end - pos >= 4;) {
            uint8_t header[4];
            if (!readAt(fd, pos, header, 4))
                break;
            uint16_t size = (header[0] << 8) | header[1], language = (header[2] << 8) | header[3];
            pos += 4;
            if (size > atom.end - pos)
                break;
            NSData *value = boxBytes(fd, pos, pos + size);
            pos += size;
            if (!value)
                continue;
            const uint8_t *s = value.bytes;
            NSStringEncoding encoding =
                size >= 2 && s[0] == 0xfe && s[1] == 0xff ? NSUnicodeStringEncoding : NSUTF8StringEncoding;
            NSString *text = [[[NSString alloc] initWithData:value encoding:encoding] autorelease];
            addItem(out, AVMetadataKeySpaceQuickTimeUserData, @(atom.kind), text ?: value,
                    text ? @"com.apple.metadata.datatype.UTF-8" : @"com.apple.metadata.datatype.raw-data",
                    packedLanguage(language));
        }
    }
}

static BOOL selectTrack(int fd, MovieBox movie, int32_t trackID, MovieBox *track) {
    for (uint64_t p = movie.begin; p < movie.end;) {
        MovieBox box, header;
        if (!boxAt(fd, p, movie.end, &box))
            break;
        p = box.end;
        if (box.kind != FOURCC('t', 'r', 'a', 'k') ||
            !findBox(fd, box, FOURCC('t', 'k', 'h', 'd'), &header))
            continue;
        uint8_t version, id[4];
        if (header.begin == header.end || !readAt(fd, header.begin, &version, 1) || version > 1)
            continue;
        unsigned offset = version ? 20 : 12;
        if (header.end - header.begin >= offset + 4 && readAt(fd, header.begin + offset, id, 4) &&
            big32(id) == (uint32_t)trackID) {
            *track = box;
            return YES;
        }
    }
    return NO;
}

static void readCommonTags(int fd, int32_t streamIndex, NSMutableArray *out) {
    void *storage = NULL;
    uint64_t length = 0;
    if (mine_host_asset_reader_tags(fd, streamIndex, &storage, &length) || !storage)
        return;
    NSDictionary *common = @{
        @"album" : AVMetadataCommonKeyAlbumName,
        @"artist" : AVMetadataCommonKeyArtist,
        @"album_artist" : AVMetadataCommonKeyAlbumArtist,
        @"title" : AVMetadataCommonKeyTitle,
        @"author" : AVMetadataCommonKeyAuthor,
        @"copyright" : AVMetadataCommonKeyCopyrights,
        @"description" : AVMetadataCommonKeyDescription,
        @"language" : AVMetadataCommonKeyLanguage,
        @"creation_time" : AVMetadataCommonKeyCreationDate,
        @"date" : AVMetadataCommonKeyCreationDate,
        @"encoder" : AVMetadataCommonKeySoftware,
        @"publisher" : AVMetadataCommonKeyPublisher,
        @"location" : AVMetadataCommonKeyLocation
    };
    NSMutableSet *seen = [NSMutableSet set];
    for (AVMetadataItem *item in out)
        if (item.commonKey)
            [seen addObject:item.commonKey];
    @try {
        const char *p = storage, *end = p + length;
        while (p < end) {
            const char *middle = memchr(p, 0, end - p);
            if (!middle || middle + 1 == end)
                break;
            const char *next = memchr(middle + 1, 0, end - middle - 1);
            if (!next)
                break;
            NSString *raw = [NSString stringWithUTF8String:p];
            NSString *key = raw ? common[raw.lowercaseString] : nil;
            if (key && ![seen containsObject:key]) {
                NSString *text = [NSString stringWithUTF8String:middle + 1];
                addItem(out, AVMetadataKeySpaceCommon, key, text, @"com.apple.metadata.datatype.UTF-8",
                        nil);
                [seen addObject:key];
            }
            p = next + 1;
        }
    } @finally {
        free(storage);
    }
}

NSArray *mineAVReadMetadata(NSURL *url, int32_t streamIndex, CMPersistentTrackID trackID) {
    if (!url.isFileURL)
        return nil;
    int fd = open(url.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0)
        return nil;
    NSMutableArray *result = [NSMutableArray array];
    @try {
        struct stat st;
        MovieBox movie, track, media;
        if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_size >= 8 &&
            findBox(fd, (MovieBox){0, (uint64_t)st.st_size, 0}, FOURCC('m', 'o', 'o', 'v'), &movie)) {
            if (streamIndex < 0)
                readContainer(fd, movie, result);
            else if (selectTrack(fd, movie, trackID, &track)) {
                readContainer(fd, track, result);
                if (findBox(fd, track, FOURCC('m', 'd', 'i', 'a'), &media))
                    readContainer(fd, media, result);
            }
        }
        readCommonTags(fd, streamIndex, result);
        return [[result copy] autorelease];
    } @finally {
        close(fd);
    }
}

NSArray *mineAVCommonMetadata(NSArray *items) {
    NSMutableArray *result = [NSMutableArray array];
    for (AVMetadataItem *item in items) {
        if (!item.commonKey)
            continue;
        if ([item.keySpace isEqual:AVMetadataKeySpaceCommon]) {
            [result addObject:item];
            continue;
        }
        AVMutableMetadataItem *copy = [[item mutableCopy] autorelease];
        copy.key = item.commonKey;
        copy.keySpace = AVMetadataKeySpaceCommon;
        [result addObject:[[copy copy] autorelease]];
    }
    return [[result copy] autorelease];
}

static NSString *formatForSpace(NSString *space) {
    if ([space isEqual:AVMetadataKeySpaceiTunes])
        return AVMetadataFormatiTunesMetadata;
    if ([space isEqual:AVMetadataKeySpaceQuickTimeMetadata])
        return AVMetadataFormatQuickTimeMetadata;
    if ([space isEqual:AVMetadataKeySpaceQuickTimeUserData])
        return AVMetadataFormatQuickTimeUserData;
    return nil;
}
NSArray *mineAVMetadataFormats(NSArray *items) {
    NSMutableArray *formats = [NSMutableArray array];
    for (AVMetadataItem *item in items) {
        NSString *format = formatForSpace(item.keySpace);
        if (format && ![formats containsObject:format])
            [formats addObject:format];
    }
    return [[formats copy] autorelease];
}
NSArray *mineAVMetadataForFormat(NSArray *items, NSString *format) {
    NSMutableArray *results = [NSMutableArray array];
    for (AVMetadataItem *item in items)
        if ([formatForSpace(item.keySpace) isEqual:format])
            [results addObject:item];
    return [[results copy] autorelease];
}
