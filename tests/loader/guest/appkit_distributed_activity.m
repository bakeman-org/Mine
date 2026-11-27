/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <string.h>

@interface NSApplication (MineActivationFixture)
- (void)mineSetActive:(BOOL)active;
@end

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (0)

static void pump(void) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSDistributedNotificationCenter *center = nil;
        if (argc > 1 && !strcmp(argv[1], "center-first")) {
            center = NSDistributedNotificationCenter.defaultCenter;
            CHECK(center && !center.suspended);
        }
        NSApplication *app = NSApplication.sharedApplication;
        center = NSDistributedNotificationCenter.defaultCenter;
        CHECK(app && !app.active && center && center.suspended);
        NSMutableArray *received = [NSMutableArray array];
        id observer = [center addObserverForName:@"MineTestActivity" object:nil queue:nil
                                       usingBlock:^(NSNotification *note) {
            [received addObject:note.userInfo[@"counter"]];
        }];
        [center postNotificationName:@"MineTestActivity" object:nil userInfo:@{@"counter": @1}];
        [center postNotificationName:@"MineTestActivity" object:nil userInfo:@{@"counter": @2}];
        pump();
        CHECK(!received.count);
        [app mineSetActive:YES];
        CHECK(app.active && !center.suspended && [received isEqual:@[@2]]);
        [app mineSetActive:NO];
        CHECK(!app.active && center.suspended);
        [center postNotificationName:@"MineTestActivity" object:nil userInfo:@{@"counter": @3}
                  deliverImmediately:YES];
        pump();
        CHECK(center.suspended && ([received isEqual:@[@2, @3]]));
        [center removeObserver:observer];
        return 0;
    }
}
