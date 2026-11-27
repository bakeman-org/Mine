/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static void require(BOOL condition, const char *reason) {
    if (condition) return;
    fprintf(stderr, "%s\n", reason);
    exit(1);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        const unsigned windowCount = argc > 1 ? (unsigned)strtoul(argv[1], NULL, 10) : 24;
        const unsigned iterations = argc > 2 ? (unsigned)strtoul(argv[2], NULL, 10) : 500;
        require(windowCount >= 4 && windowCount <= 4096 && iterations, "invalid lookup workload");
        NSMutableArray<NSWindow *> *windows = [NSMutableArray arrayWithCapacity:windowCount];
        for (unsigned index = 0; index < windowCount; ++index) {
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 25, 25)
                styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
            [windows addObject:window];
            [window release];
        }
        NSWindow *first = windows[0], *middle = windows[windowCount/2], *last = windows.lastObject;
        NSArray *snapshot = app.windows;
        require(snapshot.count == windowCount &&
                [snapshot indexOfObjectIdenticalTo:first] < [snapshot indexOfObjectIdenticalTo:last],
                "window registration order changed");
        require(app.orderedWindows.count == 0, "deferred windows were unexpectedly visible");
        last.releasedWhenClosed = NO;
        [last close];
        require([app windowWithWindowNumber:last.windowNumber] == last,
                "a retained closed window cannot be looked up for reopening");
        const NSInteger numbers[] = {first.windowNumber, middle.windowNumber, last.windowNumber, -1};
        NSWindow *expected[] = {first, middle, last, nil};
        NSInteger stale;
        @autoreleasepool {
            NSWindow *retired = [[NSWindow alloc] init];
            stale = retired.windowNumber;
            require([app windowWithWindowNumber:stale] == retired, "new window was not indexed");
            [retired release];
        }
        require(![app windowWithWindowNumber:stale] && app.windows.count == windowCount,
                "window registry retained a retired window");

        const uint64_t started = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID);
        for (unsigned iteration = 0; iteration < iterations; ++iteration) {
            @autoreleasepool {
                for (unsigned key = 0; key < 4; ++key)
                    require([app windowWithWindowNumber:numbers[key]] == expected[key], "incorrect lookup");
            }
        }
        const uint64_t elapsed = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - started;
        printf("window lookup: %u windows %u calls %llu cpu_ns\n",
               windowCount, iterations*4, (unsigned long long)elapsed);
    }
    return 0;
}
