/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import <CoreText/CoreText.h>
#include <math.h>
@interface NSFont (MineTraits)
+ (NSFont *)mineFamily:(NSString *)family size:(CGFloat)size traits:(NSFontTraitMask)traits;
- (NSFontTraitMask)mineSyntheticTraits;
@end
@implementation NSFontManager {
    __weak id _target;
    NSFont *_selectedFont;
    BOOL _multiple;
}
@synthesize target = _target, selectedFont = _selectedFont, isMultiple = _multiple;
+ (void)setFontPanelFactory:(Class)factory { (void)factory; }
- (NSInteger)weightOfFont:(NSFont *)font { (void)font; return 5; }
- (NSFont *)convertWeight:(BOOL)up ofFont:(NSFont *)font { (void)up; return font; }
+ (NSFontManager *)sharedFontManager {
    static NSFontManager *manager;
    @synchronized(self) {
        if (!manager)
            manager = [self new];
    }
    return manager;
}
- (instancetype)init {
    if ((self = [super init]))
        _action = @selector(changeFont:);
    return self;
}
- (void)setSelectedFont:(NSFont *)font isMultiple:(BOOL)multiple {
    [font retain];
    [_selectedFont release];
    _selectedFont = font;
    _multiple = multiple;
    if (NSFontPanel.sharedFontPanelExists)
        [NSFontPanel.sharedFontPanel setPanelFont:font isMultiple:multiple];
}
- (NSArray *)availableFontFamilies {
    return [(NSArray *)CTFontManagerCopyAvailableFontFamilyNames() autorelease] ?: @[];
}
- (NSString *)localizedNameForFamily:(NSString *)family face:(NSString *)face {
    if (!family.length) return nil;
    CTFontDescriptorRef query = CTFontDescriptorCreateWithAttributes((CFDictionaryRef)@{
        (id)kCTFontFamilyNameAttribute: family
    });
    if (!query) return nil;
    CTFontRef font = NULL;
    if (!face.length) {
        font = CTFontCreateWithFontDescriptor(query, 12, NULL);
    } else {
        CTFontCollectionRef collection = CTFontCollectionCreateWithFontDescriptors((CFArrayRef)@[(id)query], NULL);
        NSArray *matches = (id)CTFontCollectionCreateMatchingFontDescriptors(collection);
        for (id match in matches) {
            NSString *style = (id)CTFontDescriptorCopyAttribute((CTFontDescriptorRef)match, kCTFontStyleNameAttribute);
            NSString *name = (id)CTFontDescriptorCopyAttribute((CTFontDescriptorRef)match, kCTFontNameAttribute);
            BOOL found = (style && [style caseInsensitiveCompare:face] == NSOrderedSame) ||
                         (name && [name caseInsensitiveCompare:face] == NSOrderedSame);
            [style release];
            [name release];
            if (found) { font = CTFontCreateWithFontDescriptor((CTFontDescriptorRef)match, 12, NULL); break; }
        }
        [matches release];
        if (collection) CFRelease(collection);
    }
    CFRelease(query);
    if (!font) return nil;
    NSString *localized = (id)CTFontCopyLocalizedName(font, face.length ? kCTFontFullNameKey : kCTFontFamilyNameKey, NULL);
    CFRelease(font);
    return [localized autorelease] ?: family;
}
- (NSFontTraitMask)traitsOfFont:(NSFont *)font {
    if (!font) return 0;
    return mine_font_traits(font.mineFace) | [font mineSyntheticTraits];
}
- (NSFont *)convertFont:(NSFont *)font toHaveTrait:(NSFontTraitMask)trait {
    NSFontTraitMask traits = [self traitsOfFont:font] | trait;
    if (trait & NSUnboldFontMask)
        traits &= ~NSBoldFontMask;
    if (trait & NSUnitalicFontMask)
        traits &= ~NSItalicFontMask;
    return [NSFont mineFamily:font.familyName size:font.pointSize traits:traits] ?: font;
}
- (NSFont *)convertFont:(NSFont *)font toNotHaveTrait:(NSFontTraitMask)trait {
    return [NSFont mineFamily:font.familyName
                         size:font.pointSize
                       traits:[self traitsOfFont:font] & ~trait]
               ?: font;
}
- (NSFont *)convertFont:(NSFont *)font {
    return NSFontPanel.sharedFontPanelExists ? [NSFontPanel.sharedFontPanel panelConvertFont:font]
                                             : font;
}
- (NSFont *)convertFont:(NSFont *)font toSize:(CGFloat)size {
    // Public API: keep the selected face and change only the point size.
    if (!font || !isfinite(size) || size <= 0) return nil;
    return [NSFont mineFamily:font.familyName size:size traits:[self traitsOfFont:font]] ?: font;
}
- (void)dealloc {
    [_selectedFont release];
    [super dealloc];
}
@end

@implementation NSPanel
@synthesize becomesKeyOnlyIfNeeded, worksWhenModal, floatingPanel;
- (void)setFloatingPanel:(BOOL)floating {
    if (floatingPanel == floating) return;
    floatingPanel = floating;
    self.level = floating ? NSFloatingWindowLevel : NSNormalWindowLevel;
}
- (BOOL)canBecomeMainWindow {
    return NO;
}
@end

static NSFontPanel *sharedPanel;
@implementation NSFontPanel {
    NSPopUpButton *_families;
    NSTextField *_size;
    NSFontTraitMask _traits;
}
+ (BOOL)sharedFontPanelExists {
    return sharedPanel != nil;
}
+ (NSFontPanel *)sharedFontPanel {
    @synchronized(self) {
        if (!sharedPanel)
            sharedPanel = [self new];
        return sharedPanel;
    }
}
- (instancetype)init {
    if ((self = [super initWithContentRect:NSMakeRect(0, 0, 390, 100)
                                 styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                           NSWindowStyleMaskUtilityWindow
                                   backing:NSBackingStoreBuffered
                                     defer:YES])) {
        self.title = @"Fonts";
        self.releasedWhenClosed = NO;
        _families = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(12, 58, 275, 28) pullsDown:NO];
        // The family enumeration is already unique and ordered. Populate its
        // menu directly, then synchronize the popup selection just once.
        NSMenu *familiesMenu = [[NSMenu alloc] initWithTitle:@""];
        for (NSString *family in NSFontManager.sharedFontManager.availableFontFamilies)
            [familiesMenu addItemWithTitle:family action:NULL keyEquivalent:@""];
        _families.menu = familiesMenu;
        [familiesMenu release];
        _size = [[NSTextField textFieldWithString:@""] retain];
        _size.frame = NSMakeRect(299, 58, 79, 28);
        NSButton *apply = [NSButton buttonWithTitle:@"Apply"
                                             target:self
                                             action:@selector(mineApply:)];
        apply.frame = NSMakeRect(299, 12, 79, 28);
        [self.contentView addSubview:_families];
        [self.contentView addSubview:_size];
        [self.contentView addSubview:apply];
        [self
            setPanelFont:NSFontManager.sharedFontManager.selectedFont ?: [NSFont systemFontOfSize:0]
              isMultiple:NO];
    }
    return self;
}
- (void)setPanelFont:(NSFont *)font isMultiple:(BOOL)multiple {
    if (!font)
        return;
    [_families selectItemWithTitle:font.familyName];
    _size.doubleValue = font.pointSize;
    _traits = [NSFontManager.sharedFontManager traitsOfFont:font];
}
- (NSFont *)panelConvertFont:(NSFont *)font {
    double size = _size.doubleValue;
    if (!isfinite(size) || size <= 0)
        return font;
    return [NSFont mineFamily:_families.titleOfSelectedItem size:size traits:_traits] ?: font;
}
- (void)mineApply:(id)sender {
    [self makeFirstResponder:nil];
    NSFontManager *manager = NSFontManager.sharedFontManager;
    NSFont *selected = [self panelConvertFont:manager.selectedFont];
    if (selected) {
        [manager setSelectedFont:selected isMultiple:NO];
        [NSApp sendAction:manager.action to:manager.target from:manager];
    }
}
- (void)dealloc {
    [_families release];
    [_size release];
    [super dealloc];
}
@end
