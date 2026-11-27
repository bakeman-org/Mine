/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <string.h>
@interface RecentController : NSDocumentController
@end
@implementation RecentController
- (NSUInteger)maximumRecentDocumentCount {
    return 2;
}
@end
int main(int argc, char **argv) {
    @autoreleasepool {
        RecentController *first = [[RecentController alloc] init];
        NSDocumentController *c = NSDocumentController.sharedDocumentController;
        CHECK(c == first);
        if (argc == 2) {
            NSURL *a = [NSURL fileURLWithPath:@"/movie a.mkv"],
                  *b = [NSURL URLWithString:@"https://example.test/b"],
                  *d = [NSURL fileURLWithPath:@"/third.mkv"];
            if (!strcmp(argv[1], "write")) {
                [c clearRecentDocuments:nil];
                for (NSURL *u in @[ a, b, d, b ])
                    [c noteNewRecentDocumentURL:u];
            }
            CHECK(([c.recentDocumentURLs isEqual:@[ b, d ]]));
            if (!strcmp(argv[1], "read")) {
                [c clearRecentDocuments:nil];
                CHECK(c.recentDocumentURLs.count == 0);
            }
        }
        [first release];
    }
    puts("documents:recent controller");
    return 0;
}
