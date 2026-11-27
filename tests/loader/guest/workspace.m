/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <string.h>
int main(int argc,char **argv) {
    @autoreleasepool {
        NSWorkspace *workspace=NSWorkspace.sharedWorkspace;
        CHECK(workspace==NSWorkspace.sharedWorkspace);
        CHECK(workspace.notificationCenter!=NSNotificationCenter.defaultCenter);
        CHECK(![workspace absolutePathForAppBundleWithIdentifier:@"org.mine.nonexistent.workspace"]);
        CHECK(![workspace openURL:nil] && ![workspace selectFile:@"/mine-nonexistent-72312" inFileViewerRootedAtPath:nil]);
        NSString *folder=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSFileManager *fm=NSFileManager.defaultManager;
        CHECK([fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL]);
        @try {
            NSString *file=[folder stringByAppendingPathComponent:@"readme.txt"];
            CHECK([@"Mine workspace\n" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
            BOOL removable=YES,writable=NO,unmountable=YES;NSString *description=nil,*type=nil;
            CHECK([workspace getFileSystemInfoForPath:folder isRemovable:&removable isWritable:&writable
                isUnmountable:&unmountable description:&description type:&type]);
            CHECK(writable && type.length && description.length);
            CHECK(![workspace getFileSystemInfoForPath:[folder stringByAppendingPathComponent:@"missing"]
                isRemovable:NULL isWritable:NULL isUnmountable:NULL description:NULL type:NULL]);
            CHECK([[workspace mountedLocalVolumePaths] containsObject:@"/"]);
            NSString *app=[folder stringByAppendingPathComponent:@"WorkspaceProbe.app"];
            NSString *contents=[app stringByAppendingPathComponent:@"Contents"];
            NSString *macos=[contents stringByAppendingPathComponent:@"MacOS"];
            CHECK([fm createDirectoryAtPath:macos withIntermediateDirectories:YES attributes:nil error:NULL]);
            NSDictionary *info=@{@"CFBundleIdentifier":@"org.mine.workspace-probe",@"CFBundleName":@"WorkspaceProbe",@"CFBundleExecutable":@"probe"};
            CHECK([info writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES]);
            NSString *exe=[macos stringByAppendingPathComponent:@"probe"];
            CHECK([@"#!/bin/sh\nexit 0\n" writeToFile:exe atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
            CHECK([fm setAttributes:@{NSFilePosixPermissions:@(0755)} ofItemAtPath:exe error:NULL]);
            CHECK([[workspace fullPathForApplication:app] isEqual:app]);
            if(argc>1 && !strcmp(argv[1],"desktop")){
                NSImage *icon=[workspace iconForFile:file];
                CHECK(icon.valid && NSEqualSizes(icon.size,NSMakeSize(32,32)));
                CHECK([workspace iconForFileType:@"mp3"].valid);
                __block unsigned notices=0;
                NSArray *names=@[NSWorkspaceWillSleepNotification,NSWorkspaceDidWakeNotification,NSWorkspaceWillPowerOffNotification];
                NSMutableArray *tokens=[NSMutableArray array];
                for(NSUInteger i=0;i<names.count;++i){
                    id token=[workspace.notificationCenter addObserverForName:names[i] object:workspace queue:nil usingBlock:^(NSNotification *n){
                        CHECK(NSThread.isMainThread);notices|=1u<<i;
                    }];[tokens addObject:token];
                }
                printf("ready:%s\n",[NSURL fileURLWithPath:file].absoluteString.UTF8String);fflush(stdout);
                NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:8];
                while(notices!=7 && limit.timeIntervalSinceNow>0)
                    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:limit];
                CHECK(notices==7);
                CHECK([workspace selectFile:file inFileViewerRootedAtPath:nil]);
                CHECK([workspace openURL:[NSURL URLWithString:@"mine-workspace-probe:///media"]]);
                NSString *trash=[folder stringByAppendingPathComponent:@"trash.txt"];
                CHECK([@"Trash probe\n" writeToFile:trash atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
                NSInteger tag=-1;
                CHECK([workspace performFileOperation:NSWorkspaceRecycleOperation source:folder destination:nil files:@[@"trash.txt"] tag:&tag]);
                CHECK(tag==0 && ![fm fileExistsAtPath:trash] && [fm fileExistsAtPath:file]);
                for(id token in tokens)[workspace.notificationCenter removeObserver:token];
            }
        } @finally { [fm removeItemAtPath:folder error:NULL]; }
    }
    puts("workspace:volume metadata application lookup and desktop service contracts");return 0;
}
