/* SPDX-License-Identifier: MIT */
// Minimal FinderSync stand-in. Guests link the framework for extension
// metadata; none of the Finder-sync machinery is implemented here.
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>

@interface FIFinderSyncController : NSObject
@property (copy) NSURL *defaultDirectoryURL;
+ (FIFinderSyncController *)sharedController;
- (void)beginObservingDirectoryAtURL:(NSURL *)directoryURL;
- (void)endObservingDirectoryAtURL:(NSURL *)directoryURL;
- (void)beginObservingDirectoryWithURL:(NSURL *)directoryURL;
- (void)endObservingDirectoryWithURL:(NSURL *)directoryURL;
@end

@implementation FIFinderSyncController
+ (FIFinderSyncController *)sharedController {
    static FIFinderSyncController *controller;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        controller = [[FIFinderSyncController alloc] init];
    });
    return controller;
}
- (void)beginObservingDirectoryAtURL:(NSURL *)directoryURL { (void)directoryURL; }
- (void)endObservingDirectoryAtURL:(NSURL *)directoryURL { (void)directoryURL; }
- (void)beginObservingDirectoryWithURL:(NSURL *)directoryURL { (void)directoryURL; }
- (void)endObservingDirectoryWithURL:(NSURL *)directoryURL { (void)directoryURL; }
@end
