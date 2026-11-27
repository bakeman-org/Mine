/* SPDX-License-Identifier: MIT */
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#include <float.h>
#include <math.h>
#include <string.h>

@interface MineCTTextTab : NSObject {
@public CTTextAlignment alignment;
    double location;
    NSDictionary *options;
}
@end
@implementation MineCTTextTab
- (void)dealloc { [options release]; [super dealloc]; }
@end
CTTextTabRef CTTextTabCreate(CTTextAlignment alignment,double location,CFDictionaryRef options) {
    if (alignment>kCTTextAlignmentNatural || !isfinite(location) || location<0 ||
        (options && ![(id)options isKindOfClass:NSDictionary.class])) return NULL;
    MineCTTextTab *tab=[MineCTTextTab new];
    @try {
        if (tab) { tab->alignment=alignment; tab->location=location; tab->options=[(NSDictionary *)options copy]; }
    } @catch (id error) { [tab release]; @throw; }
    return (CTTextTabRef)tab;
}
CTTextAlignment CTTextTabGetAlignment(CTTextTabRef ref) {
    return [(id)ref isKindOfClass:MineCTTextTab.class]?((MineCTTextTab *)ref)->alignment:kCTTextAlignmentNatural;
}
double CTTextTabGetLocation(CTTextTabRef ref) {
    return [(id)ref isKindOfClass:MineCTTextTab.class]?((MineCTTextTab *)ref)->location:0;
}
CFDictionaryRef CTTextTabGetOptions(CTTextTabRef ref) {
    return [(id)ref isKindOfClass:MineCTTextTab.class]?(CFDictionaryRef)((MineCTTextTab *)ref)->options:NULL;
}
static NSArray *defaultTabs(void) {
    static NSArray *tabs;
    @synchronized (MineCTTextTab.class) {
        if (!tabs) {
            NSMutableArray *result=[NSMutableArray arrayWithCapacity:12];
            for (unsigned index=1; index<=12; ++index) {
                CTTextTabRef tab=CTTextTabCreate(kCTTextAlignmentLeft,28.0*index,NULL);
                [result addObject:(id)tab];
                CFRelease(tab);
            }
            tabs=[result copy];
        }
    }
    return tabs;
}

typedef union { CGFloat scalar; uint8_t small; int8_t direction; CFOptionFlags options; NSArray *array; } ParagraphValue;
@interface MineCTParagraph : NSObject {
@public ParagraphValue values[kCTParagraphStyleSpecifierCount];
}
@end
@implementation MineCTParagraph
- (void)dealloc { [values[kCTParagraphStyleSpecifierTabStops].array release]; [super dealloc]; }
@end
static size_t settingSize(CTParagraphStyleSpecifier spec) {
    switch (spec) {
    case kCTParagraphStyleSpecifierAlignment: return sizeof(CTTextAlignment);
    case kCTParagraphStyleSpecifierLineBreakMode: return sizeof(CTLineBreakMode);
    case kCTParagraphStyleSpecifierBaseWritingDirection: return sizeof(CTWritingDirection);
    case kCTParagraphStyleSpecifierLineBoundsOptions: return sizeof(CTLineBoundsOptions);
    case kCTParagraphStyleSpecifierTabStops: return sizeof(CFArrayRef);
    default: return sizeof(CGFloat);
    }
}
CTParagraphStyleRef CTParagraphStyleCreate(const CTParagraphStyleSetting *settings,size_t count) {
    if (count && !settings) return NULL;
    @autoreleasepool {
        MineCTParagraph *style=[MineCTParagraph new];
        if (!style) return NULL;
        @try {
            style->values[kCTParagraphStyleSpecifierAlignment].small=kCTTextAlignmentNatural;
            style->values[kCTParagraphStyleSpecifierBaseWritingDirection].direction=kCTWritingDirectionNatural;
            style->values[kCTParagraphStyleSpecifierMaximumLineSpacing].scalar=DBL_MAX;
            style->values[kCTParagraphStyleSpecifierTabStops].array=[defaultTabs() retain];
            for (size_t index=0; index<count; ++index) {
                const CTParagraphStyleSetting *setting=settings+index;
                CTParagraphStyleSpecifier spec=setting->spec;
                if (spec>=kCTParagraphStyleSpecifierCount || setting->valueSize!=settingSize(spec) || !setting->value) continue;
                ParagraphValue value={0};
                memcpy(&value,setting->value,setting->valueSize);
                if (spec==kCTParagraphStyleSpecifierTabStops) {
                    if (![value.array isKindOfClass:NSArray.class]) continue;
                    NSArray *tabs=[value.array copy];
                    [style->values[spec].array release];
                    value.array=tabs;
                } else if (spec==kCTParagraphStyleSpecifierAlignment) {
                    if (value.small>kCTTextAlignmentNatural) continue;
                } else if (spec==kCTParagraphStyleSpecifierLineBreakMode) {
                    if (value.small>kCTLineBreakByTruncatingMiddle) continue;
                } else if (spec==kCTParagraphStyleSpecifierBaseWritingDirection) {
                    if (value.direction<kCTWritingDirectionNatural || value.direction>kCTWritingDirectionRightToLeft) continue;
                } else if (spec!=kCTParagraphStyleSpecifierLineBoundsOptions && !isfinite(value.scalar)) continue;
                style->values[spec]=value;
            }
            return (CTParagraphStyleRef)style;
        } @catch (id error) { [style release]; @throw; }
    }
}
CTParagraphStyleRef CTParagraphStyleCreateCopy(CTParagraphStyleRef ref) {
    return [(id)ref isKindOfClass:MineCTParagraph.class]?(CTParagraphStyleRef)CFRetain(ref):NULL;
}
CFTypeID CTParagraphStyleGetTypeID(void) { return (CFTypeID)MineCTParagraph.class; }
bool CTParagraphStyleGetValueForSpecifier(CTParagraphStyleRef ref,CTParagraphStyleSpecifier spec,size_t length,void *value) {
    if (!value || ![(id)ref isKindOfClass:MineCTParagraph.class]) return false;
    if (spec>=kCTParagraphStyleSpecifierCount) { memset(value,0,length); return false; }
    size_t needed=settingSize(spec);
    if (length<needed) return false;
    memcpy(value,&((MineCTParagraph *)ref)->values[spec],needed);
    return true;
}
