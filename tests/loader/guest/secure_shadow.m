/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <string.h>
@interface NSGraphicsContext (Probe)
+ (instancetype)mineContextWithPixels:(uint32_t *)p width:(NSUInteger)w height:(NSUInteger)h;
@end
static void render(NSView *v, uint32_t *out) {
    uint32_t *p = calloc(160 * 28, 4);
    NSGraphicsContext *ctx = [NSGraphicsContext mineContextWithPixels:p width:160 height:28];
    [NSGraphicsContext setCurrentContext:ctx];
    [v drawRect:v.bounds];
    memcpy(out, p, 160 * 28 * 4);
    [NSGraphicsContext setCurrentContext:nil];
}
int main(void) {
    @autoreleasepool {
        NSSecureTextField *field =
            [[[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 160, 28)] autorelease];
        NSWindow *window = [[[NSWindow alloc] init] autorelease];
        [window.contentView addSubview:field];
        uint32_t a[160 * 28], b[160 * 28], empty[160 * 28];
        field.stringValue = @"";
        render(field, empty);
        field.stringValue = @"Wi";
        render(field, a);
        field.stringValue = @"ii";
        render(field, b);
        CHECK(!memcmp(a, b, sizeof(a)) && memcmp(a, empty, sizeof(a)));
        CHECK([window makeFirstResponder:field]);
        NSTextView *editor = (NSTextView *)field.currentEditor;
        CHECK(editor && editor != [window fieldEditor:YES forObject:nil]);
        editor.string = @"Wi";
        render(editor, a);
        editor.string = @"ii";
        render(editor, b);
        CHECK(!memcmp(a, b, sizeof(a)));
        CHECK(![editor attributedSubstringForProposedRange:NSMakeRange(0, 2) actualRange:NULL]);
        [window endEditingFor:field];
        CHECK([field.stringValue isEqual:@"ii"] && !editor.string.length);
        uint32_t *p = calloc(40 * 32, 4);
        NSGraphicsContext *ctx = [NSGraphicsContext mineContextWithPixels:p width:40 height:32];
        [NSGraphicsContext setCurrentContext:ctx];
        NSShadow *shadow = [[[NSShadow alloc] init] autorelease];
        shadow.shadowColor = NSColor.blueColor;
        shadow.shadowOffset = NSMakeSize(8, 2);
        [ctx saveGraphicsState];
        [shadow set];
        shadow.shadowColor = NSColor.greenColor;
        [NSColor.redColor setFill];
        NSRectFill(NSMakeRect(2, 20, 4, 4));
        CHECK(p[(31 - 21) * 40 + 3] == 0xffff0000 && p[(31 - 19) * 40 + 11] == 0xff0000ff);
        [ctx restoreGraphicsState];
        shadow.shadowBlurRadius = 3;
        [shadow set];
        [NSColor.redColor setFill];
        [[NSBezierPath bezierPathWithRect:NSMakeRect(2, 6, 4, 4)] fill];
        uint32_t edge = p[(31 - 5) * 40 + 9];
        CHECK((edge >> 24) > 0 && (edge >> 24) < 255 && (edge & 0xff00) > 0);
        [NSGraphicsContext setCurrentContext:nil];
    }
    puts("drawing:masked password editor and clipped shadow state");
    return 0;
}
