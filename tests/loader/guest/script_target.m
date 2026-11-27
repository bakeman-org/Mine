/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <ScriptingBridge/ScriptingBridge.h>
#include <string.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1 && !strcmp(argv[1], "hold")) {
            puts("ready");
            fflush(stdout);
            getchar();
            return 0;
        }
        CHECK(![SBApplication applicationWithBundleIdentifier:@"org.mine.no-such-target"]);
        if (argc > 1) {
            SBApplication *target =
                [SBApplication applicationWithBundleIdentifier:@"org.mine.script-target"];
            CHECK(target &&
                  target ==
                      [SBApplication applicationWithBundleIdentifier:@"org.mine.script-target"]);
            CHECK(target.isRunning == (!strcmp(argv[1], "running")));
        }
    }
    puts("scripting:lookup and process state");
    return 0;
}
