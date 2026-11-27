/* SPDX-License-Identifier: MIT */
#import "MineTextEditing.h"
#import <AppKit/AppKit.h>
static NSAttributedString *mask(NSString *value, NSRange r, BOOL echo, NSFont *font,
                                NSColor *color) {
    NSMutableString *bullets = [NSMutableString stringWithCapacity:r.length];
    if (echo)
        for (NSUInteger i = r.location; i < NSMaxRange(r);
             i = NSMaxRange([value rangeOfComposedCharacterSequenceAtIndex:i]))
            [bullets appendString:@"•"];
    return [[[NSAttributedString alloc]
        initWithString:bullets
            attributes:@{
                NSFontAttributeName : font ?: [NSFont systemFontOfSize:0],
                NSForegroundColorAttributeName : color ?: NSColor.blackColor
            }] autorelease];
}
@implementation NSSecureTextFieldCell
- (instancetype)init {
    if ((self = [super init]))
        _echosBullets = YES;
    return self;
}
- (NSAttributedString *)mineDisplay {
    NSString *text = self.stringValue;
    if (!text.length)
        return [super mineDisplay];
    return mask(text, NSMakeRange(0, text.length), _echosBullets, self.font,
                self.enabled ? self.textColor : NSColor.grayColor);
}
- (id)copyWithZone:(NSZone *)zone {
    NSSecureTextFieldCell *cell = [super copyWithZone:zone];
    cell.echosBullets = self.echosBullets;
    return cell;
}
@end
@implementation NSSecureTextField
+ (void)initialize {
    if (self == NSSecureTextField.class)
        [self setCellClass:NSSecureTextFieldCell.class];
}
@end
@implementation MineSecureFieldEditor
- (NSAttributedString *)mineDisplayedRange:(NSRange)range {
    NSSecureTextFieldCell *cell =
        (NSSecureTextFieldCell *)[(NSSecureTextField *)self.superview cell];
    return mask(self.string, range, cell.echosBullets, self.font, self.textColor);
}
- (NSRange)mineNewlineInRange:(NSRange)range {
    return NSMakeRange(NSNotFound, 0);
}
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)r
                                                actualRange:(NSRange *)result {
    if (result)
        *result = NSMakeRange(NSNotFound, 0);
    return nil;
}
- (BOOL)resignFirstResponder {
    if (![super resignFirstResponder])
        return NO;
    self.string = @"";
    return YES;
}
@end
