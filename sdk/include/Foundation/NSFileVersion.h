/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSCoder.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSDate.h>

@class NSPersonNameComponents;
typedef enum __attribute__((flag_enum, enum_extensibility(open))) NSFileVersionAddingOptions : NSUInteger {
    NSFileVersionAddingByMoving = 1
} NSFileVersionAddingOptions;
typedef enum __attribute__((flag_enum, enum_extensibility(open))) NSFileVersionReplacingOptions : NSUInteger {
    NSFileVersionReplacingByMoving = 1
} NSFileVersionReplacingOptions;

@interface NSFileVersion : NSObject
+ (NSFileVersion *)currentVersionOfItemAtURL:(NSURL *)url;
+ (NSArray<NSFileVersion *> *)otherVersionsOfItemAtURL:(NSURL *)url;
+ (NSArray<NSFileVersion *> *)unresolvedConflictVersionsOfItemAtURL:(NSURL *)url;
+ (NSFileVersion *)versionOfItemAtURL:(NSURL *)url forPersistentIdentifier:(id)identifier;
+ (NSFileVersion *)addVersionOfItemAtURL:(NSURL *)url withContentsOfURL:(NSURL *)contents
                                options:(NSFileVersionAddingOptions)options error:(NSError **)error;
+ (NSURL *)temporaryDirectoryURLForNewVersionOfItemAtURL:(NSURL *)url;
+ (BOOL)removeOtherVersionsOfItemAtURL:(NSURL *)url error:(NSError **)error;
#if __has_feature(blocks)
+ (void)getNonlocalVersionsOfItemAtURL:(NSURL *)url
                    completionHandler:(void (^)(NSArray<NSFileVersion *> *, NSError *))completion;
#endif
@property(readonly, copy) NSURL *URL;
@property(readonly, copy) NSString *localizedName, *localizedNameOfSavingComputer;
@property(readonly, retain) NSPersonNameComponents *originatorNameComponents;
@property(readonly, copy) NSDate *modificationDate;
@property(readonly, retain) id<NSCoding> persistentIdentifier;
@property(readonly, getter=isConflict) BOOL conflict;
@property(getter=isResolved) BOOL resolved;
@property(getter=isDiscardable) BOOL discardable;
@property(readonly) BOOL hasLocalContents, hasThumbnail;
- (NSURL *)replaceItemAtURL:(NSURL *)url options:(NSFileVersionReplacingOptions)options error:(NSError **)error;
- (BOOL)removeAndReturnError:(NSError **)error;
@end
