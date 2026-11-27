/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <unistd.h>
int main(void) {
    @autoreleasepool {
        char tmp[] = "/tmp/mine-files-XXXXXX";
        CHECK(mkdtemp(tmp));
        NSString *root = [NSString stringWithUTF8String:tmp];
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *base = [NSURL fileURLWithPath:root isDirectory:YES];
        NSURL *sub = [base URLByAppendingPathComponent:@"d/子" isDirectory:YES];
        NSError *e = nil;
        CHECK([fm createDirectoryAtURL:sub
            withIntermediateDirectories:YES
                             attributes:@{
                                 NSFilePosixPermissions : @0700
                             }
                                  error:&e]);
        NSURL *f = [sub URLByAppendingPathComponent:@"value"];
        NSData *d = [@"abcdef" dataUsingEncoding:NSUTF8StringEncoding];
        CHECK([d writeToURL:f options:NSDataWritingWithoutOverwriting error:&e]);
        NSFileHandle *h = [NSFileHandle fileHandleForUpdatingURL:f error:&e];
        CHECK(h && [[h readDataOfLength:2] isEqual:[d subdataWithRange:NSMakeRange(0, 2)]]);
        [h seekToFileOffset:1];
        [h writeData:[@"Z" dataUsingEncoding:NSUTF8StringEncoding]];
        [h truncateFileAtOffset:3];
        [h synchronizeFile];
        CHECK([h seekToEndOfFile] == 3);
        [h closeFile];
        @try {
            [h readDataOfLength:1];
            CHECK(0);
        } @catch (NSException *ex) {
            CHECK([ex.name isEqual:NSFileHandleOperationException]);
        }
        CHECK([[NSString stringWithContentsOfURL:f encoding:NSUTF8StringEncoding
                                           error:&e] isEqual:@"aZc"]);
        id value = nil;
        CHECK([f getResourceValue:&value forKey:NSURLFileSizeKey error:&e] &&
              [value intValue] == 3);
        CHECK([fm attributesOfItemAtPath:sub.path error:&e].filePosixPermissions == 0700);
        NSString *symlink = [sub.path stringByAppendingPathComponent:@"again"];
        CHECK([fm createSymbolicLinkAtPath:symlink withDestinationPath:@".." error:&e]);
        NSURL *relativeLink=[sub URLByAppendingPathComponent:@"url-link"];
        CHECK([fm createSymbolicLinkAtURL:relativeLink withDestinationURL:[NSURL URLWithString:@"."] error:&e]);
        CHECK([[fm destinationOfSymbolicLinkAtPath:relativeLink.path error:&e] isEqual:@"."]);
        CHECK([fm removeItemAtURL:relativeLink error:&e]);
        CHECK([fm createSymbolicLinkAtURL:relativeLink withDestinationURL:[NSURL URLWithString:@"value" relativeToURL:sub] error:&e]);
        CHECK([[fm destinationOfSymbolicLinkAtPath:relativeLink.path error:&e] isEqual:f.path]);
        CHECK([fm removeItemAtURL:relativeLink error:&e]);
        CHECK(![fm createSymbolicLinkAtURL:relativeLink withDestinationURL:[NSURL URLWithString:@"https://example.invalid/value"] error:&e]);
        CHECK(![fm fileExistsAtPath:relativeLink.path]);
        CHECK([fm subpathsOfDirectoryAtPath:root error:&e].count == 4);
        NSURL *copy = [base URLByAppendingPathComponent:@"copy" isDirectory:YES];
        CHECK([fm copyItemAtURL:sub toURL:copy error:&e] && [fm contentsEqualAtPath:copy.path
                                                                            andPath:sub.path]);
        NSURL *inner = [copy URLByAppendingPathComponent:@"inner" isDirectory:YES];
        CHECK(![fm copyItemAtURL:copy toURL:inner error:&e] && ![fm fileExistsAtPath:inner.path]);
        CHECK(![fm moveItemAtURL:sub toURL:copy error:&e] && e.code == 516);
        NSURL *renamed = [base URLByAppendingPathComponent:@"renamed" isDirectory:YES];
        CHECK([fm moveItemAtURL:copy toURL:renamed error:&e] && ![fm fileExistsAtPath:copy.path]);
        NSURLRelationship relation = NSURLRelationshipOther;
        CHECK([fm getRelationship:&relation ofDirectoryAtURL:base toItemAtURL:renamed error:&e] &&
              relation == NSURLRelationshipContains);
        NSPipe *pipe = [NSPipe pipe];
        [pipe.fileHandleForWriting writeData:d];
        [pipe.fileHandleForWriting closeFile];
        CHECK([pipe.fileHandleForReading.readDataToEndOfFile isEqual:d]);
        CHECK([fm removeItemAtURL:renamed error:&e] && [fm fileExistsAtPath:sub.path]);
        CHECK([fm removeItemAtURL:base error:&e] && ![fm fileExistsAtPath:root]);
    }
    puts("foundation-files:descriptors pipe tree symlink no-overwrite move attributes");
    return 0;
}
