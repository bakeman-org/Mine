/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSFileManager.h>
#import <Foundation/NSCoder.h>

typedef NSUInteger NSFileWrapperReadingOptions, NSFileWrapperWritingOptions;
enum { NSFileWrapperReadingImmediate = 1, NSFileWrapperReadingWithoutMapping = 2 };
enum { NSFileWrapperWritingAtomic = 1, NSFileWrapperWritingWithNameUpdating = 2 };

@interface NSFileWrapper : NSObject <NSSecureCoding>
- (instancetype)initWithURL:(NSURL *)url options:(NSFileWrapperReadingOptions)options error:(NSError **)error;
- (instancetype)initWithPath:(NSString *)path;
- (instancetype)initWithSerializedRepresentation:(NSData *)representation;
- (instancetype)initRegularFileWithContents:(NSData *)contents;
- (instancetype)initDirectoryWithFileWrappers:(NSDictionary<NSString *, NSFileWrapper *> *)children;
- (instancetype)initSymbolicLinkWithDestinationURL:(NSURL *)url;
- (instancetype)initSymbolicLinkWithDestination:(NSString *)path;
@property(copy) NSString *preferredFilename, *filename;
@property(copy) NSDictionary<NSFileAttributeKey, id> *fileAttributes;
@property(readonly, getter=isRegularFile) BOOL regularFile;
@property(readonly, getter=isDirectory) BOOL directory;
@property(readonly, getter=isSymbolicLink) BOOL symbolicLink;
@property(readonly, copy) NSData *regularFileContents, *serializedRepresentation;
@property(readonly, copy) NSURL *symbolicLinkDestinationURL;
@property(readonly, copy) NSString *symbolicLinkDestination;
@property(readonly, copy) NSDictionary<NSString *, NSFileWrapper *> *fileWrappers;
- (NSString *)addFileWrapper:(NSFileWrapper *)child;
- (NSString *)addRegularFileWithContents:(NSData *)contents preferredFilename:(NSString *)name;
- (NSString *)keyForFileWrapper:(NSFileWrapper *)child;
- (void)removeFileWrapper:(NSFileWrapper *)child;
- (BOOL)matchesContentsOfURL:(NSURL *)url;
- (BOOL)readFromURL:(NSURL *)url options:(NSFileWrapperReadingOptions)options error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)url options:(NSFileWrapperWritingOptions)options
 originalContentsURL:(NSURL *)originalURL error:(NSError **)error;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomic updateFilenames:(BOOL)update;
@end
