/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <string.h>
#include <unistd.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1) {
            NSPasteboard *b = NSPasteboard.generalPasteboard;
            if (!strcmp(argv[1], "write")) {
                CHECK([b clearContents] >= 0);
                CHECK(([b writeObjects:@[ @"first", @"第二行" ]]));
                CHECK([b setPropertyList:@[ @"/tmp/Mine clip.mov" ] forType:NSFilenamesPboardType]);
                puts("ready");
                fflush(stdout);
                char c;
                (void)read(0, &c, 1);
            } else if (!strcmp(argv[1], "read")) {
                CHECK([[b stringForType:NSPasteboardTypeString] isEqual:@"external\n粘贴"]);
            } else if (!strcmp(argv[1], "files")) {
                CHECK(([[b propertyListForType:NSFilenamesPboardType]
                    isEqual:@[ @"/tmp/Mine clip.mov" ]]));
            }
            return 0;
        }
        NSPasteboard *b = NSPasteboard.pasteboardWithUniqueName;
        NSInteger version = [b declareTypes:@[ NSPasteboardTypeString, @"org.mine.private" ]
                                      owner:nil];
        CHECK(b == [NSPasteboard pasteboardWithName:b.name] && version == b.changeCount);
        CHECK([b setString:@"普通文本" forType:NSPasteboardTypeString]);
        CHECK([b setPropertyList:@{@"one" : @1} forType:@"org.mine.private"]);
        CHECK([[b stringForType:NSPasteboardTypeString] isEqual:@"普通文本"] &&
              [[[b propertyListForType:@"org.mine.private"] objectForKey:@"one"] integerValue] ==
                  1);
        CHECK([b clearContents] > version && b.types.count == 0);
        [b releaseGlobally];
    }
    puts("pasteboard:declared types data and ownership");
    return 0;
}
