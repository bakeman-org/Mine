/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSPasteboard.h>
@class NSOperationQueue;
@interface NSFilePromiseReceiver : NSObject <NSPasteboardReading>
@property(class,readonly,copy) NSArray<NSPasteboardType> *readableDraggedTypes;
@property(readonly,copy) NSArray<NSString *> *fileNames,*fileTypes;
- (void)receivePromisedFilesAtDestination:(NSURL *)destination options:(NSDictionary *)options
                         operationQueue:(NSOperationQueue *)queue
                                 reader:(void (^)(NSURL *fileURL,NSError *errorOrNil))reader;
@end
