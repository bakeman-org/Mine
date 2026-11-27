/* SPDX-License-Identifier: MIT */
#import <MediaAccessibility/MediaAccessibility.h>
#import <Foundation/Foundation.h>
#include <math.h>
#include <float.h>
const CFStringRef kMACaptionAppearanceSettingsChangedNotification=(CFStringRef)@"com.apple.mediaaccessibility.captionappearance.settingschanged";
static id preference(NSInteger domain,NSString *key) {
    if (domain!=kMACaptionAppearanceDomainUser) return nil;
    return [(id)CFPreferencesCopyAppValue((CFStringRef)key,(CFStringRef)@"com.apple.mediaaccessibility") autorelease];
}
static void changed(NSString *key,id value) {
    CFPreferencesSetAppValue((CFStringRef)key,(CFPropertyListRef)value,(CFStringRef)@"com.apple.mediaaccessibility");
    CFPreferencesAppSynchronize((CFStringRef)@"com.apple.mediaaccessibility");
    CFNotificationCenterPostNotification(CFNotificationCenterGetLocalCenter(),kMACaptionAppearanceSettingsChangedNotification,NULL,NULL,true);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDistributedCenter(),kMACaptionAppearanceSettingsChangedNotification,NULL,NULL,true);
}
static CGFloat numeric(NSInteger domain,NSInteger *behavior,NSString *key,CGFloat fallback,CGFloat minimum,CGFloat maximum) {
    NSNumber *choice=preference(domain,key);
    BOOL selected=[choice isKindOfClass:NSNumber.class] && isfinite(choice.doubleValue) &&
        choice.doubleValue>=minimum && choice.doubleValue<=maximum;
    if (behavior) *behavior=selected ? kMACaptionAppearanceBehaviorUseValue : kMACaptionAppearanceBehaviorUseContentIfAvailable;
    return selected ? choice.doubleValue : fallback;
}
CGFloat MACaptionAppearanceGetForegroundOpacity(NSInteger d,NSInteger *b) {return numeric(d,b,@"ForegroundOpacity",1,0,1);}
CGFloat MACaptionAppearanceGetBackgroundOpacity(NSInteger d,NSInteger *b) {return numeric(d,b,@"BackgroundOpacity",.75,0,1);}
CGFloat MACaptionAppearanceGetWindowOpacity(NSInteger d,NSInteger *b) {return numeric(d,b,@"WindowOpacity",0,0,1);}
CGFloat MACaptionAppearanceGetWindowRoundedCornerRadius(NSInteger d,NSInteger *b) {return numeric(d,b,@"WindowRoundedCornerRadius",0,0,DBL_MAX);}
CGFloat MACaptionAppearanceGetRelativeCharacterSize(NSInteger d,NSInteger *b) {return numeric(d,b,@"RelativeCharacterSize",1,.01,DBL_MAX);}
NSInteger MACaptionAppearanceGetTextEdgeStyle(NSInteger d,NSInteger *b) {return (NSInteger)numeric(d,b,@"TextEdgeStyle",0,0,5);}
static CGColorRef color(NSInteger d,NSInteger *behavior,NSString *name,CGFloat gray) {
    NSArray *components=preference(d,name);
    BOOL valid=[components isKindOfClass:NSArray.class] && components.count==3;
    if (valid) for (id n in components)
        if (![n isKindOfClass:NSNumber.class] || !isfinite([n doubleValue]) || [n doubleValue]<0 || [n doubleValue]>1) {valid=NO;break;}
    if (behavior) *behavior=valid?kMACaptionAppearanceBehaviorUseValue:kMACaptionAppearanceBehaviorUseContentIfAvailable;
    return valid ? CGColorCreateGenericRGB([components[0] doubleValue],[components[1] doubleValue],[components[2] doubleValue],1) :
                   CGColorCreateGenericRGB(gray,gray,gray,1);
}
CGColorRef MACaptionAppearanceCopyForegroundColor(NSInteger d,NSInteger *b) {return color(d,b,@"ForegroundColor",1);}
CGColorRef MACaptionAppearanceCopyBackgroundColor(NSInteger d,NSInteger *b) {return color(d,b,@"BackgroundColor",0);}
CGColorRef MACaptionAppearanceCopyWindowColor(NSInteger d,NSInteger *b) {return color(d,b,@"WindowColor",0);}
CTFontDescriptorRef MACaptionAppearanceCopyFontDescriptorForStyle(NSInteger d,NSInteger *b,NSInteger style) {
    NSArray *defaults=@[@"sans-serif",@"monospace",@"serif",@"monospace",@"sans-serif",@"sans-serif",@"cursive",@"serif"];
    if (style<0 || (NSUInteger)style>=defaults.count) return NULL;
    NSString *choice=preference(d,[NSString stringWithFormat:@"FontStyle%ld",(long)style]);
    BOOL selected=[choice isKindOfClass:NSString.class] && choice.length;
    if (b) *b=selected?kMACaptionAppearanceBehaviorUseValue:kMACaptionAppearanceBehaviorUseContentIfAvailable;
    return CTFontDescriptorCreateWithNameAndSize((CFStringRef)(selected?choice:defaults[style]),0);
}
NSInteger MACaptionAppearanceGetDisplayType(NSInteger d) {return (NSInteger)numeric(d,NULL,@"DisplayType",1,0,2);}
void MACaptionAppearanceSetDisplayType(NSInteger d,NSInteger type) {
    if (d==kMACaptionAppearanceDomainUser && type>=0 && type<=2) changed(@"DisplayType",@(type));
}
CFArrayRef MACaptionAppearanceCopySelectedLanguages(NSInteger d) {
    NSArray *chosen=preference(d,@"SelectedLanguages");
    return (CFArrayRef)[([chosen isKindOfClass:NSArray.class] ? chosen : NSLocale.preferredLanguages) copy];
}
bool MACaptionAppearanceAddSelectedLanguage(NSInteger d,CFStringRef language) {
    if (d!=kMACaptionAppearanceDomainUser || ![(id)language isKindOfClass:NSString.class] || ![(id)language length]) return false;
    @synchronized(NSLocale.class) {
        NSArray *current=[(id)MACaptionAppearanceCopySelectedLanguages(d) autorelease];NSMutableArray *values=[NSMutableArray arrayWithObject:(id)language];
        for (NSString *entry in current) if ([entry caseInsensitiveCompare:(id)language]!=NSOrderedSame) [values addObject:entry];
        changed(@"SelectedLanguages",values);
    }
    return true;
}
