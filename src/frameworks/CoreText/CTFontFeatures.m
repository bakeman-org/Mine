/* SPDX-License-Identifier: MIT */
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#import "SFNTNames.h"

static uint16_t readU16(const uint8_t *bytes) {
    return (uint16_t)((unsigned)bytes[0]<<8 | bytes[1]);
}
static uint32_t readU32(const uint8_t *bytes) {
    return (uint32_t)bytes[0]<<24 | (uint32_t)bytes[1]<<16 | (uint32_t)bytes[2]<<8 | bytes[3];
}
static NSString *fontName(CFDataRef names,uint16_t identifier) {
    if (identifier==UINT16_MAX) return nil;
    return [(NSString *)mineCopySFNTName(names,identifier,NSLocale.preferredLanguages,NULL) autorelease];
}
static NSString *featureTag(uint32_t tag) {
    unsigned char text[]={(uint8_t)(tag>>24),(uint8_t)(tag>>16),(uint8_t)(tag>>8),(uint8_t)tag};
    for (size_t index=0; index<4; ++index) if (text[index]<32 || text[index]>126) return nil;
    return [[[NSString alloc] initWithBytes:text length:4 encoding:NSASCIIStringEncoding] autorelease];
}
static NSDictionary *selector(unsigned ident,NSString *name,BOOL enabled,BOOL defaultSetting) {
    return @{
        (id)kCTFontFeatureSelectorIdentifierKey:@(ident), (id)kCTFontFeatureSelectorNameKey:name,
        (id)kCTFontFeatureSelectorDefaultKey:@(defaultSetting), (id)kCTFontFeatureSelectorSettingKey:@(enabled)
    };
}
static void enumerateAAT(CTFontRef font,NSMutableArray *features) {
    NSData *table=[(NSData *)CTFontCopyTable(font,'feat',kCTFontTableOptionNoOptions) autorelease];
    const uint8_t *bytes=table.bytes;
    if (table.length<12 || readU32(bytes)!=0x00010000) return;
    unsigned count=readU16(bytes+4);
    if (count>(table.length-12)/12) return;
    CFDataRef names=(CFDataRef)[(NSData *)CTFontCopyTable(font,'name',kCTFontTableOptionNoOptions) autorelease];
    for (unsigned index=0; index<count; ++index) {
        const uint8_t *record=bytes+12+12*index;
        unsigned type=readU16(record), settings=readU16(record+2), offset=readU32(record+4), flags=readU16(record+8);
        if (!settings || offset>table.length || settings>(table.length-offset)/4) continue;
        BOOL exclusive=(flags&0x8000)!=0;
        unsigned defaultIndex=(flags&0x4000)?flags&0xff:0;
        NSMutableArray *choices=[NSMutableArray arrayWithCapacity:settings];
        for (unsigned setting=0; setting<settings; ++setting) {
            const uint8_t *entry=bytes+offset+4*setting;
            unsigned identifier=readU16(entry);
            NSString *name=fontName(names,readU16(entry+2))?:[NSString stringWithFormat:@"%u",identifier];
            BOOL enabled=exclusive?setting==defaultIndex:(identifier&1)==0;
            [choices addObject:selector(identifier,name,enabled,enabled)];
        }
        NSString *name=fontName(names,readU16(record+10))?:[NSString stringWithFormat:@"%u",type];
        [features addObject:@{(id)kCTFontFeatureTypeIdentifierKey:@(type),(id)kCTFontFeatureTypeNameKey:name,
            (id)kCTFontFeatureTypeExclusiveKey:@(exclusive),(id)kCTFontFeatureTypeSelectorsKey:[[choices copy] autorelease]}];
    }
}

typedef struct { uint32_t tag; NSString *name; unsigned type, on, off; BOOL defaultOn; } KnownFeature;
static const KnownFeature known[]={
    {'rlig',@"Required Ligatures",1,0,1,YES}, {'liga',@"Common Ligatures",1,2,3,YES},
    {'dlig',@"Discretionary Ligatures",1,4,5,NO}, {'clig',@"Contextual Ligatures",1,18,19,YES},
    {'hlig',@"Historical Ligatures",1,20,21,NO}, {'tnum',@"Tabular Numbers",6,0,1,NO},
    {'pnum',@"Proportional Numbers",6,1,0,NO}, {'smcp',@"Small Capitals",37,1,0,NO},
    {'c2sc',@"Small Capitals From Capitals",38,1,0,NO}
};
static void enumerateOpenType(CTFontRef font,uint32_t tableTag,NSMutableArray *features,NSMutableSet *seen) {
    NSData *table=[(NSData *)CTFontCopyTable(font,tableTag,kCTFontTableOptionNoOptions) autorelease];
    const uint8_t *bytes=table.bytes;
    if (table.length<10 || readU16(bytes)!=1) return;
    unsigned offset=readU16(bytes+6);
    if (!offset || offset>table.length || table.length-offset<2) return;
    unsigned count=readU16(bytes+offset);
    if (count>(table.length-offset-2)/6) return;
    for (unsigned index=0; index<count; ++index) {
        uint32_t code=readU32(bytes+offset+2+6*index);
        NSString *tag=featureTag(code);
        if (!tag || [seen containsObject:tag]) continue;
        [seen addObject:tag];
        const KnownFeature *entry=NULL;
        for (size_t i=0; i<sizeof(known)/sizeof(*known); ++i)
            if (known[i].tag==code) { entry=&known[i]; break; }
        NSString *name=entry?entry->name:tag;
        NSMutableDictionary *feature=[NSMutableDictionary dictionaryWithDictionary:@{
            (id)kCTFontOpenTypeFeatureTag:tag, (id)kCTFontFeatureTypeNameKey:name
        }];
        if (entry) {
            feature[(id)kCTFontFeatureTypeIdentifierKey]=@(entry->type);
            feature[(id)kCTFontFeatureTypeExclusiveKey]=@(entry->type!=1);
            feature[(id)kCTFontFeatureTypeSelectorsKey]=@[
                selector(entry->on,@"On",entry->defaultOn,entry->defaultOn),
                selector(entry->off,@"Off",!entry->defaultOn,!entry->defaultOn)
            ];
        } else {
            feature[(id)kCTFontFeatureTypeSelectorsKey]=@[
                @{(id)kCTFontOpenTypeFeatureTag:tag,(id)kCTFontOpenTypeFeatureValue:@1,
                  (id)kCTFontFeatureSelectorNameKey:@"On"},
                @{(id)kCTFontOpenTypeFeatureTag:tag,(id)kCTFontOpenTypeFeatureValue:@0,
                  (id)kCTFontFeatureSelectorNameKey:@"Off"}
            ];
        }
        [features addObject:[[feature copy] autorelease]];
    }
}
CFArrayRef CTFontCopyFeatures(CTFontRef font) {
    if (!font || CFGetTypeID(font)!=CTFontGetTypeID()) return NULL;
    @autoreleasepool {
        NSMutableArray *features=[NSMutableArray array];
        enumerateAAT(font,features);
        if (!features.count) {
            NSMutableSet *seen=[NSMutableSet set];
            enumerateOpenType(font,'GSUB',features,seen);
            enumerateOpenType(font,'GPOS',features,seen);
        }
        return features.count?(CFArrayRef)[features copy]:NULL;
    }
}
