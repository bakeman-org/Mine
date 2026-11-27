/* SPDX-License-Identifier: MIT */
#import <QuartzCore/CAEDRMetadata.h>
#include <math.h>

typedef enum MineEDRKind : NSInteger { MineEDRHDR10=1, MineEDRHLG=2 } MineEDRKind;

static BOOL metadataPacket(NSData *data,NSUInteger length) {
    return !data || ([data isKindOfClass:NSData.class] && data.length==length);
}

@implementation CAEDRMetadata {
    MineEDRKind _kind;
    NSData *_displayData,*_contentData,*_ambientData;
    float _minLuminance,_maxLuminance,_opticalScale;
}

/* The current Wayland presentation path has no metadata-aware display tone mapper. */
+ (BOOL)isAvailable { return NO; }
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)mineInitWithKind:(MineEDRKind)kind minLuminance:(float)minimum maxLuminance:(float)maximum
                           scale:(float)scale display:(NSData *)display content:(NSData *)content ambient:(NSData *)ambient {
    BOOL validPackets=metadataPacket(display,24) && metadataPacket(content,4) && metadataPacket(ambient,8);
    BOOL validRange=isfinite(minimum) && isfinite(maximum) && minimum>=0 && maximum>=minimum;
    if (!validPackets || !validRange || !isfinite(scale) || scale<=0 ||
        (kind==MineEDRHDR10 ? ambient!=nil : kind!=MineEDRHLG || display || content)) {
        [self release]; return nil;
    }
    if ((self=[super init])) {
        _kind=kind;
        _minLuminance=minimum;
        _maxLuminance=maximum;
        _opticalScale=scale;
        _displayData=[display copy];
        _contentData=[content copy];
        _ambientData=[ambient copy];
    }
    return self;
}
+ (instancetype)HLGMetadata {
    return [[[self alloc] mineInitWithKind:MineEDRHLG minLuminance:0 maxLuminance:0 scale:1
                                   display:nil content:nil ambient:nil] autorelease];
}
+ (instancetype)HLGMetadataWithAmbientViewingEnvironment:(NSData *)data {
    if (!data) return nil;
    return [[[self alloc] mineInitWithKind:MineEDRHLG minLuminance:0 maxLuminance:0 scale:1
                                   display:nil content:nil ambient:data] autorelease];
}
+ (instancetype)HDR10MetadataWithDisplayInfo:(NSData *)display contentInfo:(NSData *)content opticalOutputScale:(float)scale {
    return [[[self alloc] mineInitWithKind:MineEDRHDR10 minLuminance:0 maxLuminance:0 scale:scale
                                   display:display content:content ambient:nil] autorelease];
}
+ (instancetype)HDR10MetadataWithMinLuminance:(float)minimum maxLuminance:(float)maximum opticalOutputScale:(float)scale {
    if (maximum<=0) return nil;
    return [[[self alloc] mineInitWithKind:MineEDRHDR10 minLuminance:minimum maxLuminance:maximum scale:scale
                                   display:nil content:nil ambient:nil] autorelease];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) { [self release]; return nil; }
    return [self mineInitWithKind:[coder decodeIntegerForKey:@"kind"]
        minLuminance:[coder decodeFloatForKey:@"minimum"] maxLuminance:[coder decodeFloatForKey:@"maximum"]
        scale:[coder decodeFloatForKey:@"opticalOutputScale"] display:[coder decodeObjectOfClass:NSData.class forKey:@"display"]
        content:[coder decodeObjectOfClass:NSData.class forKey:@"content"] ambient:[coder decodeObjectOfClass:NSData.class forKey:@"ambient"]];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeInteger:_kind forKey:@"kind"];
    [coder encodeFloat:_minLuminance forKey:@"minimum"];
    [coder encodeFloat:_maxLuminance forKey:@"maximum"];
    [coder encodeFloat:_opticalScale forKey:@"opticalOutputScale"];
    [coder encodeObject:_displayData forKey:@"display"];
    [coder encodeObject:_contentData forKey:@"content"];
    [coder encodeObject:_ambientData forKey:@"ambient"];
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (BOOL)isEqual:(id)value {
    if (self==value) return YES;
    if (![value isKindOfClass:CAEDRMetadata.class]) return NO;
    CAEDRMetadata *other=value;
    return _kind==other->_kind && _minLuminance==other->_minLuminance && _maxLuminance==other->_maxLuminance &&
        _opticalScale==other->_opticalScale && (_displayData==other->_displayData || [_displayData isEqual:other->_displayData]) &&
        (_contentData==other->_contentData || [_contentData isEqual:other->_contentData]) &&
        (_ambientData==other->_ambientData || [_ambientData isEqual:other->_ambientData]);
}
- (NSUInteger)hash { return (NSUInteger)_kind ^ _displayData.hash ^ _contentData.hash ^ _ambientData.hash; }
- (void)dealloc {
    [_displayData release]; [_contentData release]; [_ambientData release];
    [super dealloc];
}
@end
