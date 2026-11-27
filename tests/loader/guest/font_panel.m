/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface FontReceiver : NSObject
@property BOOL changed;
@end
@implementation FontReceiver
- (void)changeFont:(NSFontManager *)sender {
    self.changed = [sender convertFont:sender.selectedFont].pointSize == 21;
}
@end
int main(void) {
    @autoreleasepool {
        NSFontManager *m = NSFontManager.sharedFontManager;
        NSFont *regular = [NSFont systemFontOfSize:17];
        CHECK(regular && [m.availableFontFamilies containsObject:regular.familyName]);
        NSFont *bold = [m convertFont:regular toHaveTrait:NSBoldFontMask];
        CHECK(([m traitsOfFont:bold] & NSBoldFontMask) && bold.pointSize == 17);
        NSFont *normal = [m convertFont:bold toNotHaveTrait:NSBoldFontMask];
        CHECK(!([m traitsOfFont:normal] & NSBoldFontMask) &&
              [normal.familyName isEqual:bold.familyName]);
        [m setSelectedFont:normal isMultiple:NO];
        NSFontPanel *panel = NSFontPanel.sharedFontPanel;
        CHECK(panel && NSFontPanel.sharedFontPanelExists && !panel.canBecomeMainWindow);
        NSPopUpButton *families = nil;
        for (NSView *view in panel.contentView.subviews)
            if ([view isKindOfClass:NSPopUpButton.class]) families = (NSPopUpButton *)view;
        CHECK(families && [families.itemTitles isEqual:m.availableFontFamilies]);
        CHECK([families.titleOfSelectedItem isEqual:normal.familyName]);
        FontReceiver *target = [[[FontReceiver alloc] init] autorelease];
        m.target = target;
        NSButton *apply = nil;
        for (NSView *v in panel.contentView.subviews) {
            if ([v isKindOfClass:NSTextField.class])
                [(NSTextField *)v setDoubleValue:21];
            if ([v isMemberOfClass:NSButton.class])
                apply = (NSButton *)v;
        }
        [apply performClick:nil];
        CHECK(target.changed && m.selectedFont.pointSize == 21);
    }
    puts("fonts:traits families and panel action");
    return 0;
}
