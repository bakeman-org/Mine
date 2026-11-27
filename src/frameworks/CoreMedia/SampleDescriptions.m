/* SPDX-License-Identifier: MIT -- QuickTime and ISO sample entry readers. */
#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#include <limits.h>
#include <math.h>
#include <string.h>

#define KEY(symbol, string) const CFStringRef symbol = (CFStringRef)@string
KEY(kCMSoundDescriptionFlavor_QuickTimeMovie, "QuickTimeMovie");
KEY(kCMSoundDescriptionFlavor_QuickTimeMovieV2, "QuickTimeMovieV2");
KEY(kCMSoundDescriptionFlavor_ISOFamily, "ISOFamily");
KEY(kCMSoundDescriptionFlavor_3GPFamily, "3GPFamily");
KEY(kCMTimeCodeFormatDescriptionExtension_SourceReferenceName, "SourceReferenceName");
KEY(kCMTimeCodeFormatDescriptionKey_Value, "Value");
KEY(kCMTimeCodeFormatDescriptionKey_LangCode, "LangCode");
KEY(kCMFormatDescriptionExtensionKey_MetadataKeyTable, "MetadataKeyTable");
KEY(kCMMetadataFormatDescriptionKey_Namespace, "Namespace");
KEY(kCMMetadataFormatDescriptionKey_Value, "Value");
KEY(kCMMetadataFormatDescriptionKey_LocalID, "LocalID");
KEY(kCMMetadataFormatDescriptionKey_DataType, "DataType");
KEY(kCMMetadataFormatDescriptionKey_DataTypeNamespace, "DataTypeNamespace");
KEY(kCMMetadataFormatDescriptionKey_LanguageTag, "LanguageTag");
KEY(kCMTextFormatDescriptionColor_Alpha,"Alpha");
KEY(kCMTextFormatDescriptionColor_Blue,"Blue");
KEY(kCMTextFormatDescriptionColor_Green,"Green");
KEY(kCMTextFormatDescriptionColor_Red,"Red");
KEY(kCMTextFormatDescriptionExtension_BackgroundColor,"BackgroundColor");
KEY(kCMTextFormatDescriptionExtension_DefaultStyle,"DefaultStyle");
KEY(kCMTextFormatDescriptionExtension_DefaultTextBox,"DefaultTextBox");
KEY(kCMTextFormatDescriptionExtension_DisplayFlags,"DisplayFlags");
KEY(kCMTextFormatDescriptionExtension_FontTable,"FontTable");
KEY(kCMTextFormatDescriptionExtension_HorizontalJustification,"HorizontalJustification");
KEY(kCMTextFormatDescriptionExtension_TextJustification,"TextJustification");
KEY(kCMTextFormatDescriptionExtension_VerticalJustification,"VerticalJustification");
KEY(kCMTextFormatDescriptionRect_Bottom,"Bottom");
KEY(kCMTextFormatDescriptionRect_Left,"Left");
KEY(kCMTextFormatDescriptionRect_Right,"Right");
KEY(kCMTextFormatDescriptionRect_Top,"Top");
KEY(kCMTextFormatDescriptionStyle_Ascent,"Ascent");
KEY(kCMTextFormatDescriptionStyle_EndChar,"EndChar");
KEY(kCMTextFormatDescriptionStyle_Font,"Font");
KEY(kCMTextFormatDescriptionStyle_FontFace,"FontFace");
KEY(kCMTextFormatDescriptionStyle_FontSize,"FontSize");
KEY(kCMTextFormatDescriptionStyle_ForegroundColor,"ForegroundColor");
KEY(kCMTextFormatDescriptionStyle_Height,"Height");
KEY(kCMTextFormatDescriptionStyle_StartChar,"StartChar");

typedef struct { const uint8_t *bytes; size_t length; } Slice;
typedef struct { uint32_t type; Slice payload; } Atom;
static uint16_t be16(const uint8_t *p) { return (uint16_t)p[0] << 8 | p[1]; }
static uint32_t be32(const uint8_t *p) { return (uint32_t)be16(p) << 16 | be16(p + 2); }
static uint64_t be64(const uint8_t *p) { return (uint64_t)be32(p) << 32 | be32(p + 4); }
static NSData *dataOf(Slice s) { return [NSData dataWithBytes:s.bytes length:s.length]; }
static BOOL consume(Slice *s, size_t n) {
    if (n > s->length) return NO;
    s->bytes += n; s->length -= n;
    return YES;
}
static BOOL nextAtom(Slice *s, Atom *atom) {
    if (s->length < 8) return NO;
    uint64_t length = be32(s->bytes);
    unsigned header = 8;
    atom->type = be32(s->bytes + 4);
    if (length == 1) {
        if (s->length < 16) return NO;
        length = be64(s->bytes + 8); header = 16;
    } else if (!length) length = s->length;
    if (length < header || length > s->length) return NO;
    atom->payload = (Slice){s->bytes + header, (size_t)length - header};
    return consume(s, (size_t)length);
}
static OSStatus entry(const uint8_t *bytes, size_t size, size_t minimum, Slice *s, uint32_t *type) {
    if (!bytes) return kCMFormatDescriptionBridgeError_InvalidParameter;
    if (size < minimum || be32(bytes) < minimum || be32(bytes) > size)
        return kCMFormatDescriptionBridgeError_InvalidSerializedSampleDescription;
    *s = (Slice){bytes, be32(bytes)}; *type = be32(bytes + 4);
    return 0;
}
static NSMutableDictionary *extensions(Slice whole) {
    return [NSMutableDictionary dictionaryWithObject:dataOf(whole) forKey:(id)kCMFormatDescriptionExtension_VerbatimSampleDescription];
}
static NSString *typeName(uint32_t type) {
    uint8_t bytes[] = {(uint8_t)(type >> 24),(uint8_t)(type >> 16),(uint8_t)(type >> 8),(uint8_t)type};
    return [[[NSString alloc] initWithBytes:bytes length:4 encoding:NSISOLatin1StringEncoding] autorelease];
}
static BOOL atoms(Slice region, NSMutableDictionary *out) {
    while (region.length) {
        Atom atom;
        if (!nextAtom(&region, &atom)) return NO;
        if (atom.type) out[typeName(atom.type)] = dataOf(atom.payload);
    }
    return YES;
}
static BOOL descriptor(Slice *container, uint8_t *tag, Slice *payload) {
    if (container->length < 2) return NO;
    *tag = container->bytes[0]; consume(container, 1);
    size_t n = 0;
    for (unsigned i = 0; i < 4 && container->length; i++) {
        unsigned b = container->bytes[0]; consume(container, 1);
        n = (n << 7) | (b & 0x7f);
        if (!(b & 0x80)) {
            if (n > container->length) return NO;
            *payload = (Slice){container->bytes, n};
            return consume(container, n);
        }
    }
    return NO;
}
static BOOL elementaryStream(NSData *esds, uint8_t *objectType, NSData **cookie) {
    Slice rest = {esds.bytes, esds.length}, es = {0}, config = {0}, value;
    uint8_t tag;
    if (!consume(&rest, 4) || !descriptor(&rest, &tag, &es)) return NO;
    if (tag == 3) {
        if (es.length < 3) return NO;
        unsigned flags = es.bytes[2]; consume(&es, 3);
        if ((flags & 0x80) && !consume(&es, 2)) return NO;
        if ((flags & 0x40) && (!es.length || !consume(&es, 1 + es.bytes[0]))) return NO;
        if ((flags & 0x20) && !consume(&es, 2)) return NO;
        while (es.length) {
            if (!descriptor(&es, &tag, &value)) return NO;
            if (tag == 4) { config = value; break; }
        }
    } else if (tag == 4) config = es;
    if (config.length < 13) return NO;
    *objectType = config.bytes[0]; consume(&config, 13);
    while (config.length) {
        if (!descriptor(&config, &tag, &value)) return NO;
        if (tag == 5) *cookie = dataOf(value);
    }
    return YES;
}

typedef struct { const uint8_t *bytes; size_t bits, pos; } AudioBits;
static BOOL readBits(AudioBits *s, unsigned n, unsigned *value) {
    if (n > s->bits - s->pos) return NO;
    *value = 0;
    for (unsigned i = 0; i < n; i++, s->pos++)
        *value = (*value << 1) | ((s->bytes[s->pos / 8] >> (7 - s->pos % 8)) & 1);
    return YES;
}
static BOOL samplingRate(AudioBits *s, unsigned *rate) {
    static const unsigned rates[] = {96000,88200,64000,48000,44100,32000,24000,22050,16000,12000,11025,8000,7350};
    unsigned index;
    if (!readBits(s, 4, &index)) return NO;
    if (index == 15) return readBits(s, 24, rate) && *rate;
    if (index >= sizeof(rates) / sizeof(rates[0])) return NO;
    *rate = rates[index]; return YES;
}
static BOOL aacConfiguration(NSData *cookie, AudioStreamBasicDescription *audio) {
    AudioBits s = {cookie.bytes, cookie.length * 8, 0};
    unsigned profile, rate, channels;
    if (!readBits(&s, 5, &profile)) return NO;
    if (profile == 31) { unsigned extra; if (!readBits(&s,6,&extra)) return NO; profile = 32 + extra; }
    if (!samplingRate(&s, &rate) || !readBits(&s, 4, &channels)) return NO;
    static const unsigned channelCounts[] = {0,1,2,3,4,5,6,8};
    if (channels < sizeof(channelCounts)/sizeof(channelCounts[0]) && channels) audio->mChannelsPerFrame = channelCounts[channels];
    unsigned samples = 1024, extensionRate = 0;
    audio->mFormatID = 'aac ';
    if (profile == 5 || profile == 29) {
        audio->mFormatID = profile == 29 ? 'aacp' : 'aach';
        if (!samplingRate(&s, &extensionRate) || !readBits(&s,5,&profile)) return NO;
    }
    if (profile == 1 || profile == 2 || profile == 3 || profile == 4 || profile == 17 || profile == 23) {
        unsigned shortFrame;
        if (!readBits(&s, 1, &shortFrame)) return NO;
        samples = shortFrame ? 960 : 1024;
        if (profile == 23) { audio->mFormatID = 'aacl'; samples /= 2; }
    }
    audio->mSampleRate = extensionRate ?: rate;
    audio->mFramesPerPacket = extensionRate && extensionRate == 2 * rate ? 2 * samples : samples;
    return YES;
}
static NSData *channelLayout(NSData *atom) {
    const uint8_t *p = atom.bytes; size_t size = atom.length;
    if (size < 16 || p[0] != 0) return nil;
    uint32_t count = be32(p + 12);
    if (count > (size - 16) / 20) return nil;
    size_t length = offsetof(AudioChannelLayout, mChannelDescriptions) + (size_t)count * sizeof(AudioChannelDescription);
    NSMutableData *data = [NSMutableData dataWithLength:length];
    AudioChannelLayout *layout = data.mutableBytes;
    layout->mChannelLayoutTag = be32(p + 4); layout->mChannelBitmap = be32(p + 8);
    layout->mNumberChannelDescriptions = count; p += 16;
    for (uint32_t i = 0; i < count; i++, p += 20) {
        AudioChannelDescription *channel = &layout->mChannelDescriptions[i];
        channel->mChannelLabel = be32(p); channel->mChannelFlags = be32(p + 4);
        for (unsigned j = 0; j < 3; j++) {
            uint32_t bits = be32(p + 8 + 4 * j);
            memcpy(&channel->mCoordinates[j], &bits, sizeof(bits));
        }
    }
    return data;
}
static BOOL pcmType(uint32_t codec) {
    return codec == 'lpcm' || codec == 'sowt' || codec == 'twos' || codec == 'raw ' ||
           codec == 'in24' || codec == 'in32' || codec == 'fl32' || codec == 'fl64';
}

OSStatus CMAudioFormatDescriptionCreateFromBigEndianSoundDescriptionData(CFAllocatorRef allocator,
    const uint8_t *bytes, size_t size, CMSoundDescriptionFlavor flavor, CMAudioFormatDescriptionRef *out) {
    if (!out) return kCMFormatDescriptionBridgeError_InvalidParameter;
    *out = NULL;
    if (flavor && ![(id)flavor isEqual:(id)kCMSoundDescriptionFlavor_QuickTimeMovie] &&
        ![(id)flavor isEqual:(id)kCMSoundDescriptionFlavor_QuickTimeMovieV2] &&
        ![(id)flavor isEqual:(id)kCMSoundDescriptionFlavor_ISOFamily] &&
        ![(id)flavor isEqual:(id)kCMSoundDescriptionFlavor_3GPFamily])
        return kCMFormatDescriptionBridgeError_UnsupportedSampleDescriptionFlavor;
    Slice whole; uint32_t codec;
    OSStatus error = entry(bytes, size, 36, &whole, &codec);
    if (error) return error;
    const OSStatus invalid = kCMFormatDescriptionBridgeError_InvalidSerializedSampleDescription;
    unsigned version = be16(bytes + 16);
    size_t header = version == 0 ? 36 : version == 1 ? 52 : 72;
    if (version > 2 || header > whole.length) return invalid;
    AudioStreamBasicDescription audio = {0};
    audio.mFormatID = codec;
    audio.mChannelsPerFrame = be16(bytes + 24); audio.mSampleRate = be32(bytes + 32) / 65536.0;
    if (pcmType(codec)) audio.mBitsPerChannel = be16(bytes + 26);
    if (version == 1) {
        audio.mFramesPerPacket = be32(bytes + 36);
        audio.mBytesPerPacket = be32(bytes + 44);
    } else if (version == 2) {
        header = be32(bytes + 36);
        if (header < 72 || header > whole.length) return invalid;
        uint64_t word = be64(bytes + 40); memcpy(&audio.mSampleRate,&word,sizeof(word));
        audio.mChannelsPerFrame = be32(bytes + 48); audio.mBitsPerChannel = be32(bytes + 56);
        audio.mFormatFlags = be32(bytes + 60); audio.mBytesPerPacket = be32(bytes + 64);
        audio.mFramesPerPacket = be32(bytes + 68);
    }
    NSMutableDictionary *atomsByName = [NSMutableDictionary dictionary];
    if (!atoms((Slice){bytes + header, whole.length - header}, atomsByName)) return invalid;
    NSMutableDictionary *fields = [NSMutableDictionary dictionaryWithDictionary:atomsByName];
    NSData *wave = fields[@"wave"];
    if (wave && !atoms((Slice){wave.bytes, wave.length}, fields)) return invalid;
    NSData *layout = fields[@"chan"] ? channelLayout(fields[@"chan"]) : nil;
    if (fields[@"chan"] && !layout) return invalid;
    NSData *cookie = nil;
    if (pcmType(codec)) {
        audio.mFormatID = kAudioFormatLinearPCM;
        if (version != 2) {
            if (codec == 'in24') audio.mBitsPerChannel = 24;
            if (codec == 'in32' || codec == 'fl32') audio.mBitsPerChannel = 32;
            if (codec == 'fl64') audio.mBitsPerChannel = 64;
            if (codec == 'raw ' && !audio.mBitsPerChannel) audio.mBitsPerChannel = 8;
            audio.mFormatFlags = kAudioFormatFlagIsPacked;
            if (codec == 'fl32' || codec == 'fl64') audio.mFormatFlags |= kAudioFormatFlagIsFloat;
            else if (codec != 'raw ' || audio.mBitsPerChannel != 8) audio.mFormatFlags |= kAudioFormatFlagIsSignedInteger;
            BOOL bigEndian = codec != 'sowt' && audio.mBitsPerChannel > 8;
            NSData *endian = fields[@"enda"];
            if (endian) { if (endian.length < 2) return invalid; bigEndian = be16(endian.bytes) == 0; }
            if (bigEndian) audio.mFormatFlags |= kAudioFormatFlagIsBigEndian;
        }
        if (!audio.mFramesPerPacket) audio.mFramesPerPacket = 1;
        if (!audio.mChannelsPerFrame || !audio.mBitsPerChannel || audio.mBitsPerChannel > 64) return invalid;
        uint64_t bytesPerFrame = ((audio.mBitsPerChannel + 7) / 8) * (uint64_t)
            ((audio.mFormatFlags & kAudioFormatFlagIsNonInterleaved) ? 1 : audio.mChannelsPerFrame);
        if (audio.mBytesPerPacket) {
            if (audio.mBytesPerPacket % audio.mFramesPerPacket ||
                audio.mBytesPerPacket / audio.mFramesPerPacket < bytesPerFrame) return invalid;
            bytesPerFrame = audio.mBytesPerPacket / audio.mFramesPerPacket;
        }
        if (bytesPerFrame > UINT32_MAX / audio.mFramesPerPacket) return invalid;
        audio.mBytesPerFrame = (uint32_t)bytesPerFrame;
        audio.mBytesPerPacket = audio.mBytesPerFrame * audio.mFramesPerPacket;
    } else if (codec == 'mp4a') {
        uint8_t objectType = 0;
        if (!fields[@"esds"] || !elementaryStream(fields[@"esds"], &objectType, &cookie)) return invalid;
        if (objectType == 0x40 || (objectType >= 0x66 && objectType <= 0x68)) {
            if (!cookie || !aacConfiguration(cookie, &audio)) return invalid;
        } else if (objectType == 0x69 || objectType == 0x6b) {
            audio.mFormatID = '.mp3'; audio.mFramesPerPacket = audio.mSampleRate > 24000 ? 1152 : 576;
        } else return kCMFormatDescriptionBridgeError_IncompatibleFormatDescription;
    } else if (codec == 'alac') {
        NSData *config = fields[@"alac"];
        if (config.length < 28) return invalid;
        const uint8_t *p = (const uint8_t *)config.bytes + 4;
        audio.mFramesPerPacket = be32(p); audio.mChannelsPerFrame = p[9]; audio.mSampleRate = be32(p + 20);
        audio.mFormatFlags = p[5] == 16 ? 1 : p[5] == 20 ? 2 : p[5] == 24 ? 3 : p[5] == 32 ? 4 : 0;
        cookie = [NSData dataWithBytes:p length:24];
    } else if (codec == 'alaw' || codec == 'ulaw') {
        audio.mFramesPerPacket = 1; audio.mBytesPerPacket = audio.mBytesPerFrame = audio.mChannelsPerFrame;
        audio.mBitsPerChannel = 8;
    } else if (codec == 'ima4') {
        audio.mFramesPerPacket = 64;
        if (audio.mChannelsPerFrame > UINT32_MAX / 34) return invalid;
        audio.mBytesPerPacket = 34 * audio.mChannelsPerFrame;
    } else if (codec == 'ac-3' || codec == 'ec-3') {
        if (codec == 'ac-3') audio.mFramesPerPacket = 1536;
        cookie = fields[codec == 'ac-3' ? @"dac3" : @"dec3"];
    } else if (codec == '.mp3' || codec == 0x6d730055) {
        audio.mFormatID = '.mp3'; audio.mFramesPerPacket = audio.mSampleRate > 24000 ? 1152 : 576;
    } else {
        return kCMFormatDescriptionBridgeError_IncompatibleFormatDescription;
    }
    if (!isfinite(audio.mSampleRate) || audio.mSampleRate <= 0 || !audio.mChannelsPerFrame) return invalid;
    NSMutableDictionary *ext = extensions(whole);
    if (atomsByName.count) ext[(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms] = atomsByName;
    return CMAudioFormatDescriptionCreate(allocator, &audio, layout.length, layout.bytes, cookie.length,
                                         cookie.bytes, (CFDictionaryRef)ext, out);
}

OSStatus CMTimeCodeFormatDescriptionCreateFromBigEndianTimeCodeDescriptionData(CFAllocatorRef allocator,
    const uint8_t *bytes, size_t size, CMTimeCodeDescriptionFlavor flavor, CMTimeCodeFormatDescriptionRef *out) {
    if (!out) return kCMFormatDescriptionBridgeError_InvalidParameter;
    *out = NULL;
    if (flavor) return kCMFormatDescriptionBridgeError_UnsupportedSampleDescriptionFlavor;
    Slice whole; uint32_t type; OSStatus error = entry(bytes, size, 34, &whole, &type);
    if (error) return error;
    const OSStatus invalid = kCMFormatDescriptionBridgeError_InvalidSerializedSampleDescription;
    if (type != 'tmcd' && type != 'tc64' && type != 'cn32' && type != 'cn64')
        return kCMFormatDescriptionBridgeError_IncompatibleFormatDescription;
    uint32_t flags = be32(bytes + 20), scale = be32(bytes + 24), duration = be32(bytes + 28);
    if (!scale || scale > INT32_MAX || !duration || !bytes[32]) return invalid;
    if (flags & 8) type = type == 'tc64' || type == 'cn64' ? 'cn64' : 'cn32';
    NSMutableDictionary *ext = extensions(whole), *parts = [NSMutableDictionary dictionary];
    if (!atoms((Slice){bytes + 34, whole.length - 34}, parts)) return invalid;
    if (parts.count) ext[(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms] = parts;
    NSData *name = parts[@"name"];
    if (name) {
        const uint8_t *p = name.bytes;
        if (name.length < 4 || be16(p) > name.length - 4) return invalid;
        NSString *text = [[[NSString alloc] initWithBytes:p + 4 length:be16(p) encoding:NSUTF8StringEncoding] autorelease];
        if (text) ext[(id)kCMTimeCodeFormatDescriptionExtension_SourceReferenceName] =
            @{(id)kCMTimeCodeFormatDescriptionKey_Value:text, (id)kCMTimeCodeFormatDescriptionKey_LangCode:@(be16(p + 2))};
    }
    return CMTimeCodeFormatDescriptionCreate(allocator, type, CMTimeMake(duration, (int32_t)scale),
                                             bytes[32], flags & 7, (CFDictionaryRef)ext, out);
}

static NSArray *metadataKeys(NSData *table) {
    Slice entries = {table.bytes, table.length};
    NSMutableArray *keys = [NSMutableArray array];
    NSMutableSet *used = [NSMutableSet set];
    while (entries.length) {
        Atom entry;
        if (!nextAtom(&entries, &entry) || entry.type == UINT32_MAX) return nil;
        if (!entry.type) continue;
        NSNumber *localID = @(entry.type);
        if ([used containsObject:localID]) return nil;
        [used addObject:localID];
        NSMutableDictionary *key = [NSMutableDictionary dictionaryWithObject:localID forKey:(id)kCMMetadataFormatDescriptionKey_LocalID];
        while (entry.payload.length) {
            Atom field;
            if (!nextAtom(&entry.payload, &field)) return nil;
            if (field.type == 'keyd' || field.type == 'dtyp') {
                Slice value = field.payload;
                if (value.length < 4) return nil;
                NSNumber *ns = @(be32(value.bytes)); consume(&value, 4);
                id spaceKey = field.type == 'keyd' ? (id)kCMMetadataFormatDescriptionKey_Namespace : (id)kCMMetadataFormatDescriptionKey_DataTypeNamespace;
                id valueKey = field.type == 'keyd' ? (id)kCMMetadataFormatDescriptionKey_Value : (id)kCMMetadataFormatDescriptionKey_DataType;
                if (key[spaceKey] || (field.type == 'dtyp' && !ns.unsignedIntValue && value.length != 4)) return nil;
                key[spaceKey] = ns; key[valueKey] = dataOf(value);
            } else if (field.type == 'loca') {
                size_t n = field.payload.length;
                if (n && !field.payload.bytes[n-1]) n--;
                NSString *lang = [[[NSString alloc] initWithBytes:field.payload.bytes length:n encoding:NSUTF8StringEncoding] autorelease];
                if (!lang) return nil;
                key[(id)kCMMetadataFormatDescriptionKey_LanguageTag] = lang;
            }
        }
        if (!key[(id)kCMMetadataFormatDescriptionKey_Value]) return nil;
        [keys addObject:[[key copy] autorelease]];
    }
    return [[keys copy] autorelease];
}
OSStatus CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionData(CFAllocatorRef allocator,
    const uint8_t *bytes, size_t size, CMMetadataDescriptionFlavor flavor, CMMetadataFormatDescriptionRef *out) {
    if (!out) return kCMFormatDescriptionBridgeError_InvalidParameter;
    *out = NULL;
    if (flavor) return kCMFormatDescriptionBridgeError_UnsupportedSampleDescriptionFlavor;
    Slice whole; uint32_t type; OSStatus error = entry(bytes, size, 16, &whole, &type);
    if (error) return error;
    if (type != 'mebx' && type != 'icy ' && type != 'id3 ' && type != 'emsg')
        return kCMFormatDescriptionBridgeError_IncompatibleFormatDescription;
    NSMutableDictionary *ext = extensions(whole), *parts = [NSMutableDictionary dictionary];
    if (!atoms((Slice){bytes + 16, whole.length - 16}, parts)) return kCMFormatDescriptionBridgeError_InvalidSerializedSampleDescription;
    if (parts.count) ext[(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms] = parts;
    if (type == 'mebx') {
        NSData *table = parts[@"keys"];
        NSArray *keys = table ? metadataKeys(table) : nil;
        if (!keys) return kCMFormatDescriptionBridgeError_InvalidSerializedSampleDescription;
        ext[(id)kCMFormatDescriptionExtensionKey_MetadataKeyTable] = keys;
    }
    return CMFormatDescriptionCreate(allocator, 'meta', type, (CFDictionaryRef)ext, out);
}
CFDictionaryRef CMMetadataFormatDescriptionGetKeyWithLocalID(CMMetadataFormatDescriptionRef format, uint32_t localID) {
    if (CMFormatDescriptionGetMediaType(format) != 'meta') return NULL;
    id keys = (id)CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtensionKey_MetadataKeyTable);
    if (![keys isKindOfClass:[NSArray class]]) return NULL;
    for (NSDictionary *key in keys)
        if ([key[(id)kCMMetadataFormatDescriptionKey_LocalID] unsignedIntValue] == localID) return (CFDictionaryRef)key;
    return NULL;
}
