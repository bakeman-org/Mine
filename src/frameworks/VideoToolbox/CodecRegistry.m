/* SPDX-License-Identifier: MIT */
#import "CodecRegistry.h"
#import <mine/encode_abi.h>
#import <mine/prores_abi.h>
#include <string.h>

#define VTKEY(name, value) CFStringRef const name = (CFStringRef)@value
VTKEY(kVTVideoEncoderList_CodecType, "CodecType");
VTKEY(kVTVideoEncoderList_CodecName, "CodecName");
VTKEY(kVTVideoEncoderList_EncoderID, "EncoderID");
VTKEY(kVTVideoEncoderList_EncoderName, "EncoderName");
VTKEY(kVTVideoEncoderList_DisplayName, "DisplayName");
VTKEY(kVTVideoEncoderList_IsHardwareAccelerated, "IsHardwareAccelerated");
VTKEY(kVTVideoEncoderSpecification_EncoderID, "EncoderID");

@implementation MineVTCodec {
    CMVideoCodecType _codec;
    NSDictionary *_info;
    MineCMMediaPlugin *_plugin;
    VTVideoCodecFactory _factory;
}
@synthesize codec = _codec, info = _info;
- (instancetype)initWithCodec:(CMVideoCodecType)codec info:(NSDictionary *)info
                       plugin:(MineCMMediaPlugin *)plugin factory:(VTVideoCodecFactory)factory {
    if ((self = [super init])) {
        _codec = codec; _info = [info copy]; _plugin = [plugin retain]; _factory = factory;
    }
    return self;
}
- (void)dealloc { [_plugin release]; [_info release]; [super dealloc]; }
- (NSString *)identity { return _info[@"CMClassImplementationID"]; }
- (NSInteger)rating {
    id value = _info[@"VTRating"] ?: _info[@"CMMatchingInfo"][@"VTRating"];
    return [value isKindOfClass:[NSNumber class]] ? [value integerValue] : 0;
}
- (VTVideoCodecFactory)factory {
    return _factory ?: (VTVideoCodecFactory)[_plugin factory];
}
@end

static uint32_t codecFromValue(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return [value unsignedIntValue];
    if (![value isKindOfClass:[NSString class]]) return 0;
    const unsigned char *p = (const unsigned char *)[value UTF8String];
    if (!p || strlen((const char *)p) != 4) return 0;
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}
static NSArray *codecKey(CMVideoCodecType codec, NSString *identity) {
    return @[@(codec), identity];
}
static NSMutableDictionary *directCodecs;
static NSMutableDictionary<NSArray *, MineVTCodec *> *supplementalDecoders;
static OSStatus registerCodec(NSString *classID, CMVideoCodecType codec, NSDictionary *info,
                              VTVideoCodecFactory factory) {
    if (!codec || !factory || ![info isKindOfClass:[NSDictionary class]]) return kVTParameterErr;
    NSString *identity = info[@"CMClassImplementationID"];
    if (![identity isKindOfClass:[NSString class]] || !identity.length) return kVTParameterErr;
    MineVTCodec *entry = [[MineVTCodec alloc] initWithCodec:codec info:info plugin:nil factory:factory];
    if (!entry) return kVTAllocationFailedErr;
    @synchronized([MineVTCodec class]) {
        if (!directCodecs) directCodecs = [NSMutableDictionary new];
        NSMutableDictionary *byID = directCodecs[classID];
        if (!byID) directCodecs[classID] = byID = [NSMutableDictionary dictionary];
        byID[codecKey(codec, identity)] = entry;
    }
    [entry release];
    return 0;
}
OSStatus VTRegisterVideoDecoderWithInfo(CMVideoCodecType c, CFDictionaryRef info, VTVideoCodecFactory f) {
    return registerCodec(MineCMVideoDecoderClass, c, (NSDictionary *)info, f);
}
OSStatus VTRegisterVideoEncoderWithInfo(CMVideoCodecType c, CFDictionaryRef info, VTVideoCodecFactory f) {
    return registerCodec(MineCMVideoEncoderClass, c, (NSDictionary *)info, f);
}
void VTRegisterVideoDecoderBundleDirectory(CFURLRef url) {
    MineCMRegisterMediaPluginDirectory(MineCMVideoDecoderClass, (NSURL *)url);
}
void VTRegisterVideoEncoderBundleDirectory(CFURLRef url) {
    MineCMRegisterMediaPluginDirectory(MineCMVideoEncoderClass, (NSURL *)url);
}
void VTRegisterProfessionalVideoWorkflowVideoDecoders(void) {
    MineCMRegisterProfessionalMediaPlugins(MineCMVideoDecoderClass, @"Codecs");
}
void VTRegisterProfessionalVideoWorkflowVideoEncoders(void) {
    (void)mine_encode_register();
    MineCMRegisterProfessionalMediaPlugins(MineCMVideoEncoderClass, @"Codecs");
}

static void collectPluginCodecs(NSMutableDictionary *found, NSArray<MineCMMediaPlugin *> *plugins,
                                CMVideoCodecType requested) {
    for (MineCMMediaPlugin *plugin in plugins) {
        NSDictionary *info = plugin.declaration;
        id matches = info[@"CMMatchingInfo"][@"VTCodecType"];
        if (!matches) continue;
        NSArray *values = [matches isKindOfClass:[NSArray class]] ? matches : @[matches];
        for (id value in values) {
            uint32_t codec = codecFromValue(value);
            if (!codec || (requested && requested != codec)) continue;
            MineVTCodec *entry = [[MineVTCodec alloc] initWithCodec:codec info:info plugin:plugin factory:NULL];
            NSArray *key = codecKey(codec, entry.identity);
            if (!found[key] || entry.rating > [found[key] rating]) found[key] = entry;
            [entry release];
        }
    }
}

void VTRegisterSupplementalVideoDecoderIfAvailable(CMVideoCodecType codec) {
    if (!codec) return;
    @autoreleasepool {
        NSMutableDictionary *found = [NSMutableDictionary dictionary];
        collectPluginCodecs(found, MineCMFindProfessionalMediaPlugins(MineCMVideoDecoderClass, @"Codecs"), codec);
        if (!found.count) return;
        @synchronized([MineVTCodec class]) {
            if (!supplementalDecoders) supplementalDecoders = [NSMutableDictionary new];
            [supplementalDecoders addEntriesFromDictionary:found];
        }
    }
}

NSArray *MineVTCodecs(NSString *classID, CMVideoCodecType requested) {
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    collectPluginCodecs(found, MineCMRegisteredMediaPlugins(classID), requested);
    @synchronized([MineVTCodec class]) {
        if ([classID isEqual:MineCMVideoDecoderClass]) {
            for (NSArray *key in supplementalDecoders) {
                MineVTCodec *entry = supplementalDecoders[key];
                if ((!requested || requested == entry.codec) &&
                    (!found[key] || entry.rating > [found[key] rating]))
                    found[key] = entry;
            }
        }
        for (MineVTCodec *entry in [directCodecs[classID] allValues]) {
            if (!requested || requested == entry.codec) found[codecKey(entry.codec, entry.identity)] = entry;
        }
    }
    return [[found allValues] sortedArrayUsingComparator:^NSComparisonResult(MineVTCodec *a, MineVTCodec *b) {
        if (a.rating != b.rating) return a.rating > b.rating ? NSOrderedAscending : NSOrderedDescending;
        NSComparisonResult idOrder = [a.identity compare:b.identity];
        if (idOrder != NSOrderedSame || a.codec == b.codec) return idOrder;
        return a.codec < b.codec ? NSOrderedAscending : NSOrderedDescending;
    }];
}

static NSDictionary *encoderEntry(uint32_t codec, NSString *identity, NSString *name,
                                  NSString *codecName, id hardware) {
    NSMutableDictionary *item = [NSMutableDictionary dictionaryWithDictionary:@{
        @"CodecType": @(codec), @"EncoderID": identity, @"EncoderName": name, @"CodecName": codecName
    }];
    if (hardware) item[@"IsHardwareAccelerated"] = hardware;
    return item;
}
OSStatus VTCopyVideoEncoderList(CFDictionaryRef options, CFArrayRef *out) {
    if (!out) return kVTParameterErr;
    *out = NULL;
    if (options && ![(id)options isKindOfClass:[NSDictionary class]]) return kVTParameterErr;
    NSMutableArray *items = [NSMutableArray array];
    uint32_t mask = mine_encode_register();
    if (mask & MINE_ENCODE_BACKEND_VAAPI)
        [items addObject:encoderEntry('avc1', @"org.mine.h264.vaapi", @"H.264 VA-API", @"H.264", (id)kCFBooleanTrue)];
    if (mask & MINE_ENCODE_BACKEND_NVENC)
        [items addObject:encoderEntry('avc1', @"org.mine.h264.nvenc", @"H.264 NVENC", @"H.264", (id)kCFBooleanTrue)];
    if (mask & MINE_ENCODE_HEVC_VAAPI)
        [items addObject:encoderEntry('hvc1', @"org.mine.hevc.vaapi", @"HEVC VA-API", @"HEVC", (id)kCFBooleanTrue)];
    if (mask & MINE_ENCODE_HEVC_NVENC)
        [items addObject:encoderEntry('hvc1', @"org.mine.hevc.nvenc", @"HEVC NVENC", @"HEVC", (id)kCFBooleanTrue)];
    if (mask & MINE_ENCODE_PRORES_SOFTWARE) {
        const CMVideoCodecType codecs[]={MINE_PRORES_PROXY,MINE_PRORES_LT,MINE_PRORES_422,
            MINE_PRORES_HQ,MINE_PRORES_4444,MINE_PRORES_XQ};
        NSArray *names=@[@"Apple ProRes 422 Proxy",@"Apple ProRes 422 LT",@"Apple ProRes 422",
            @"Apple ProRes 422 HQ",@"Apple ProRes 4444",@"Apple ProRes 4444 XQ"];
        for (NSUInteger i=0;i<names.count;++i)
            [items addObject:encoderEntry(codecs[i],MineVTProResEncoderID(codecs[i]),
                [names[i] stringByAppendingString:@" (software)"],names[i],(id)kCFBooleanFalse)];
    }
    for (MineVTCodec *entry in MineVTCodecs(MineCMVideoEncoderClass, 0)) {
        NSDictionary *info = entry.info;
        NSString *name = info[@"VTEncoderName"] ?: info[@"CMClassImplementationName"] ?: entry.identity;
        NSString *codecName = info[@"VTCodecName"] ?: name;
        [items addObject:encoderEntry(entry.codec, entry.identity, name, codecName, info[@"IsHardwareAccelerated"])];
    }
    NSMutableDictionary *counts = [NSMutableDictionary dictionary];
    for (NSDictionary *item in items) {
        id codec = item[@"CodecType"];
        counts[codec] = @([counts[codec] unsignedIntegerValue] + 1);
    }
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:items.count];
    for (NSMutableDictionary *item in items) {
        item[@"DisplayName"] = [counts[item[@"CodecType"]] unsignedIntegerValue] > 1 ?
            item[@"EncoderName"] : item[@"CodecName"];
        [result addObject:[[item copy] autorelease]];
    }
    *out = (CFArrayRef)[result copy];
    return 0;
}

static const char encoderClassID, decoderClassID;
CMBaseClassID VTVideoDecoderGetClassID(void) { return &decoderClassID; }
CMBaseClassID VTVideoEncoderGetClassID(void) { return &encoderClassID; }
CMBaseObjectRef VTVideoDecoderGetCMBaseObject(CMBaseObjectRef value) {
    return MineCMBaseObjectClassID(value) == &decoderClassID ? value : NULL;
}
CMBaseObjectRef VTVideoEncoderGetCMBaseObject(CMBaseObjectRef value) {
    return MineCMBaseObjectClassID(value) == &encoderClassID ? value : NULL;
}
