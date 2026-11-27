/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSDate.h>
#import <Foundation/NSFileWrapper.h>
#import <Foundation/NSKeyedArchiver.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef NSUInteger MineWrapperKind;
enum { MineWrapperFile, MineWrapperDirectory, MineWrapperLink };

@interface NSFileWrapper ()
- (BOOL)mineContainsWrapper:(NSFileWrapper *)candidate;
- (instancetype)mineInitWithURL:(NSURL *)url options:(NSFileWrapperReadingOptions)options
                          depth:(NSUInteger)depth error:(NSError **)error;
@end

static BOOL wrapperError(NSError **error, NSString *path, int code) {
    if (error)
        *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:code
                                 userInfo:path ? @{NSFilePathErrorKey:path} : nil];
    return NO;
}

static BOOL childName(NSString *name) {
    if (![name isKindOfClass:NSString.class] || !name.length || [name isEqual:@"."] || [name isEqual:@".."])
        return NO;
    for (NSUInteger i = 0; i < name.length; ++i) {
        unichar c = [name characterAtIndex:i];
        if (!c || c == '/') return NO;
    }
    return YES;
}

static BOOL sameFile(NSDictionary *before, NSDictionary *after) {
    return [after.fileType isEqual:NSFileTypeRegular] &&
           [before[NSFileSystemNumber] isEqual:after[NSFileSystemNumber]] &&
           [before[NSFileSystemFileNumber] isEqual:after[NSFileSystemFileNumber]] &&
           before.fileSize == after.fileSize &&
           [before.fileModificationDate isEqual:after.fileModificationDate];
}

@implementation NSFileWrapper {
    MineWrapperKind _kind;
    NSData *_data;
    NSMutableDictionary<NSString *, NSFileWrapper *> *_children;
    NSString *_destination;
    NSURL *_source;
    NSDictionary *_sourceAttributes;
    NSFileWrapperReadingOptions _readingOptions;
}

- (instancetype)initRegularFileWithContents:(NSData *)data {
    if (![data isKindOfClass:NSData.class]) { [self release]; return nil; }
    if ((self = [super init])) _data = [data copy];
    return self;
}

- (instancetype)initDirectoryWithFileWrappers:(NSDictionary *)children {
    if (![children isKindOfClass:NSDictionary.class]) { [self release]; return nil; }
    for (id name in children) {
        id child = children[name];
        if (!childName(name) || ![child isKindOfClass:NSFileWrapper.class] || [child mineContainsWrapper:self]) {
            [self release];
            return nil;
        }
    }
    if ((self = [super init])) {
        _kind = MineWrapperDirectory;
        _children = [children mutableCopy];
    }
    return self;
}

- (instancetype)initSymbolicLinkWithDestination:(NSString *)path {
    if (![path isKindOfClass:NSString.class] || !path.length || !path.fileSystemRepresentation) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _kind = MineWrapperLink;
        _destination = [path copy];
    }
    return self;
}

- (instancetype)initSymbolicLinkWithDestinationURL:(NSURL *)url {
    return [self initSymbolicLinkWithDestination:url.isFileURL ? (url.relativePath ?: url.path) : nil];
}

- (instancetype)initWithPath:(NSString *)path {
    return [self initWithURL:path.length ? [NSURL fileURLWithPath:path] : nil options:0 error:NULL];
}

- (instancetype)initWithURL:(NSURL *)url options:(NSFileWrapperReadingOptions)options error:(NSError **)error {
    return [self mineInitWithURL:url options:options depth:0 error:error];
}

- (instancetype)mineInitWithURL:(NSURL *)url options:(NSFileWrapperReadingOptions)options
                          depth:(NSUInteger)depth error:(NSError **)error {
    if (!(self = [super init])) return nil;
    NSString *path = url.isFileURL ? url.path : nil;
    if (!path.length || depth > 1024) {
        wrapperError(error,path,depth > 1024 ? ELOOP : EINVAL);
        [self release];
        return nil;
    }
    NSFileManager *manager = NSFileManager.defaultManager;
    NSDictionary *attributes = [manager attributesOfItemAtPath:path error:error];
    if (!attributes) { [self release]; return nil; }
    NSString *type = attributes.fileType;
    _source = [url copy];
    _sourceAttributes = [attributes copy];
    _fileAttributes = [attributes copy];
    _filename = [path.lastPathComponent copy];
    _preferredFilename = [_filename copy];
    _readingOptions = options;
    if ([type isEqual:NSFileTypeRegular]) {
        if ((options & NSFileWrapperReadingImmediate) && ![self mineLoadData:error]) {
            [self release];
            return nil;
        }
    } else if ([type isEqual:NSFileTypeDirectory]) {
        _kind = MineWrapperDirectory;
        NSArray *names = [manager contentsOfDirectoryAtPath:path error:error];
        if (!names) { [self release]; return nil; }
        _children = [[NSMutableDictionary alloc] initWithCapacity:names.count];
        for (NSString *name in names) {
            NSURL *childURL = [NSURL fileURLWithPath:[path stringByAppendingPathComponent:name] isDirectory:NO];
            NSFileWrapper *child = [[NSFileWrapper alloc] mineInitWithURL:childURL options:options depth:depth+1 error:error];
            if (!child) { [self release]; return nil; }
            [_children setObject:child forKey:name];
            [child release];
        }
    } else if ([type isEqual:NSFileTypeSymbolicLink]) {
        _kind = MineWrapperLink;
        _destination = [[manager destinationOfSymbolicLinkAtPath:path error:error] copy];
        if (!_destination) { [self release]; return nil; }
    } else {
        wrapperError(error,path,ENOTSUP);
        [self release];
        return nil;
    }
    return self;
}

- (NSData *)mineLoadData:(NSError **)error {
    if (_kind != MineWrapperFile) return nil;
    @synchronized(self) {
        if (_data || !_source) return _data;
        NSFileManager *manager = NSFileManager.defaultManager;
        NSDictionary *before = [manager attributesOfItemAtPath:_source.path error:error];
        if (!before) return nil;
        if (!sameFile(_sourceAttributes,before)) {
            wrapperError(error,_source.path,ESTALE);
            return nil;
        }
        NSDataReadingOptions options = (_readingOptions & NSFileWrapperReadingWithoutMapping) ? 0 : NSDataReadingMappedIfSafe;
        NSData *data = [[NSData alloc] initWithContentsOfURL:_source options:options error:error];
        if (data && !sameFile(before,[manager attributesOfItemAtPath:_source.path error:NULL])) {
            [data release];
            wrapperError(error,_source.path,ESTALE);
            return nil;
        }
        _data = data;
        return _data;
    }
}

- (BOOL)isRegularFile { return _kind == MineWrapperFile; }
- (BOOL)isDirectory { return _kind == MineWrapperDirectory; }
- (BOOL)isSymbolicLink { return _kind == MineWrapperLink; }
- (NSData *)regularFileContents { return [self mineLoadData:NULL]; }
- (NSDictionary *)fileWrappers { return [[_children copy] autorelease]; }
- (NSString *)symbolicLinkDestination { return _destination; }
- (NSURL *)symbolicLinkDestinationURL {
    if (!_destination) return nil;
    NSURL *parent = _source ? [_source URLByDeletingLastPathComponent] : nil;
    return [NSURL fileURLWithPath:_destination isDirectory:NO relativeToURL:parent];
}

- (BOOL)mineContainsWrapper:(NSFileWrapper *)candidate {
    if (self == candidate) return YES;
    for (NSFileWrapper *child in _children.allValues)
        if ([child mineContainsWrapper:candidate]) return YES;
    return NO;
}

- (NSString *)keyForFileWrapper:(NSFileWrapper *)child {
    for (NSString *name in _children)
        if (_children[name] == child) return name;
    return nil;
}

- (NSString *)addFileWrapper:(NSFileWrapper *)child {
    if (!self.directory || ![child isKindOfClass:NSFileWrapper.class] || [child mineContainsWrapper:self])
        mineRaise(NSInvalidArgumentException,@"Invalid child for this file wrapper");
    NSString *existing = [self keyForFileWrapper:child];
    if (existing) return existing;
    NSString *preferred = child.preferredFilename ?: child.filename;
    if (!childName(preferred)) preferred = @"Untitled";
    NSString *name = preferred;
    for (NSUInteger suffix = 2; _children[name]; ++suffix)
        name = [NSString stringWithFormat:@"%lu-%@",(unsigned long)suffix,preferred];
    _children[name] = child;
    return name;
}

- (NSString *)addRegularFileWithContents:(NSData *)contents preferredFilename:(NSString *)name {
    NSFileWrapper *child = [[[NSFileWrapper alloc] initRegularFileWithContents:contents] autorelease];
    child.preferredFilename = name;
    return [self addFileWrapper:child];
}

- (void)removeFileWrapper:(NSFileWrapper *)child {
    NSString *name = [self keyForFileWrapper:child];
    if (name) [_children removeObjectForKey:name];
}

- (BOOL)readFromURL:(NSURL *)url options:(NSFileWrapperReadingOptions)options error:(NSError **)error {
    NSFileWrapper *read = [[NSFileWrapper alloc] initWithURL:url options:options error:error];
    if (!read) return NO;
    self.filename = read.filename;
    self.preferredFilename = read.preferredFilename;
    self.fileAttributes = read.fileAttributes;
    _kind = read->_kind;
    _readingOptions = read->_readingOptions;
    [_data release]; _data = [read->_data retain];
    [_children release]; _children = [read->_children retain];
    [_destination release]; _destination = [read->_destination retain];
    [_source release]; _source = [read->_source retain];
    [_sourceAttributes release]; _sourceAttributes = [read->_sourceAttributes retain];
    [read release];
    return YES;
}

- (BOOL)matchesContentsOfURL:(NSURL *)url {
    if (!url.isFileURL) return NO;
    NSFileManager *manager = NSFileManager.defaultManager;
    NSDictionary *attributes = [manager attributesOfItemAtPath:url.path error:NULL];
    if (!attributes) return NO;
    if (self.regularFile) {
        if (![attributes.fileType isEqual:NSFileTypeRegular]) return NO;
        if (_sourceAttributes && [_source.path isEqual:url.path])
            return sameFile(_sourceAttributes,attributes);
        NSData *data = self.regularFileContents;
        return data && data.length == attributes.fileSize &&
               [data isEqual:[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL]];
    }
    if (self.symbolicLink)
        return [_destination isEqual:[manager destinationOfSymbolicLinkAtPath:url.path error:NULL]];
    if (![attributes.fileType isEqual:NSFileTypeDirectory]) return NO;
    NSArray *names = [manager contentsOfDirectoryAtPath:url.path error:NULL];
    if (!names || names.count != _children.count) return NO;
    for (NSString *name in names)
        if (![_children[name] matchesContentsOfURL:[url URLByAppendingPathComponent:name]]) return NO;
    return YES;
}

- (BOOL)mineWrite:(NSString *)path original:(NSURL *)original error:(NSError **)error {
    NSFileManager *manager = NSFileManager.defaultManager;
    if (self.symbolicLink) {
        if (symlink(_destination.fileSystemRepresentation,path.fileSystemRepresentation))
            return wrapperError(error,path,errno);
        return YES;
    }
    if (self.regularFile) {
        if (_sourceAttributes && original.isFileURL && [_source.path isEqual:original.path] &&
            [_sourceAttributes[NSFilePosixPermissions] isEqual:_fileAttributes[NSFilePosixPermissions]] &&
            [_sourceAttributes[NSFileModificationDate] isEqual:_fileAttributes[NSFileModificationDate]] &&
            sameFile(_sourceAttributes,[manager attributesOfItemAtPath:original.path error:NULL]) &&
            !link(original.fileSystemRepresentation,path.fileSystemRepresentation)) return YES;
        NSData *data = [self mineLoadData:error];
        if (!data || ![data writeToFile:path options:NSDataWritingWithoutOverwriting error:error]) return NO;
    } else {
        if (mkdir(path.fileSystemRepresentation,0777)) return wrapperError(error,path,errno);
        for (NSString *name in _children) {
            NSFileWrapper *child = _children[name];
            NSString *oldName = child.filename ?: name;
            NSURL *oldChild = childName(oldName) ? [original URLByAppendingPathComponent:oldName] : nil;
            if (![child mineWrite:[path stringByAppendingPathComponent:name] original:oldChild error:error]) return NO;
        }
    }
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
    for (NSString *key in @[NSFilePosixPermissions, NSFileModificationDate])
        if (_fileAttributes[key]) attributes[key] = _fileAttributes[key];
    return !attributes.count || [manager setAttributes:attributes ofItemAtPath:path error:error];
}

- (void)mineUpdateLocations:(NSURL *)url updateNames:(BOOL)updateNames {
    if (updateNames) self.filename = url.lastPathComponent;
    [_source release]; _source = [url copy];
    [_sourceAttributes release];
    _sourceAttributes = [[NSFileManager.defaultManager attributesOfItemAtPath:url.path error:NULL] copy];
    for (NSString *child in _children)
        [_children[child] mineUpdateLocations:[url URLByAppendingPathComponent:child] updateNames:updateNames];
}

- (BOOL)writeToURL:(NSURL *)url options:(NSFileWrapperWritingOptions)options
 originalContentsURL:(NSURL *)originalURL error:(NSError **)error {
    NSString *path = url.isFileURL ? url.path : nil;
    if (!path.length || !path.fileSystemRepresentation || [path isEqual:@"/"])
        return wrapperError(error,path,EINVAL);
    // Stage the entire tree beside its final path, so replacement preserves the old
    // tree even when a lazy source read or child write fails.
    NSString *parent = path.stringByDeletingLastPathComponent;
    NSString *pattern = [parent stringByAppendingPathComponent:@".mine-wrapper-XXXXXX"];
    const char *patternBytes = pattern.fileSystemRepresentation;
    if (!patternBytes) return wrapperError(error,path,EINVAL);
    char *buffer = strdup(patternBytes);
    if (!buffer) return wrapperError(error,path,ENOMEM);
    if (!mkdtemp(buffer)) {
        int failure = errno;
        free(buffer);
        return wrapperError(error,path,failure);
    }
    NSString *stage = [NSString stringWithUTF8String:buffer];
    free(buffer);
    NSString *node = [stage stringByAppendingPathComponent:@"contents"];
    BOOL success = [self mineWrite:node original:originalURL error:error];
    if (success && renamex_np(node.fileSystemRepresentation,path.fileSystemRepresentation,RENAME_EXCL)) {
        int failure = errno;
        if (failure == EEXIST) {
            failure = renamex_np(node.fileSystemRepresentation,path.fileSystemRepresentation,RENAME_SWAP) ? errno : 0;
            if (failure == ENOSYS || failure == ENOTSUP || failure == EINVAL)
                failure = rename(node.fileSystemRepresentation,path.fileSystemRepresentation) ? errno : 0;
        }
        if (failure) success = wrapperError(error,path,failure);
    }
    [NSFileManager.defaultManager removeItemAtPath:stage error:NULL];
    if (success) [self mineUpdateLocations:url updateNames:(options & NSFileWrapperWritingWithNameUpdating) != 0];
    return success;
}

- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomic updateFilenames:(BOOL)update {
    NSFileWrapperWritingOptions options = (atomic ? NSFileWrapperWritingAtomic : 0) |
                                           (update ? NSFileWrapperWritingWithNameUpdating : 0);
    return [self writeToURL:path.length ? [NSURL fileURLWithPath:path] : nil options:options originalContentsURL:nil error:NULL];
}

+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) { [self release]; return nil; }
    switch ([coder decodeIntegerForKey:@"NSFileWrapperKind"]) {
        case MineWrapperFile:
            self = [self initRegularFileWithContents:[coder decodeObjectOfClass:NSData.class forKey:@"NSFileContents"]];
            break;
        case MineWrapperDirectory: {
            NSSet *classes = [NSSet setWithArray:@[NSDictionary.class, NSString.class, NSFileWrapper.class]];
            self = [self initDirectoryWithFileWrappers:[coder decodeObjectOfClasses:classes forKey:@"NSFileWrappers"]];
            break;
        }
        case MineWrapperLink:
            self = [self initSymbolicLinkWithDestination:[coder decodeObjectOfClass:NSString.class forKey:@"NSSymbolicLinkDestination"]];
            break;
        default:
            [self release];
            return nil;
    }
    self.filename = [coder decodeObjectOfClass:NSString.class forKey:@"NSFilename"];
    self.preferredFilename = [coder decodeObjectOfClass:NSString.class forKey:@"NSPreferredFilename"];
    NSSet *classes = [NSSet setWithArray:@[NSDictionary.class, NSString.class, NSNumber.class, NSDate.class, NSData.class]];
    self.fileAttributes = [coder decodeObjectOfClasses:classes forKey:@"NSFileAttributes"];
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) mineRaise(NSInvalidArchiveOperationException,@"File wrappers require a keyed coder");
    [coder encodeInteger:_kind forKey:@"NSFileWrapperKind"];
    [coder encodeObject:self.filename forKey:@"NSFilename"];
    [coder encodeObject:self.preferredFilename forKey:@"NSPreferredFilename"];
    [coder encodeObject:self.fileAttributes forKey:@"NSFileAttributes"];
    if (self.regularFile) {
        NSData *data = self.regularFileContents;
        if (!data) mineRaise(NSInvalidArchiveOperationException,@"Could not read wrapped file");
        [coder encodeObject:data forKey:@"NSFileContents"];
    } else if (self.directory) [coder encodeObject:_children forKey:@"NSFileWrappers"];
    else [coder encodeObject:_destination forKey:@"NSSymbolicLinkDestination"];
}

- (instancetype)initWithSerializedRepresentation:(NSData *)representation {
    NSFileWrapper *wrapper = [NSKeyedUnarchiver unarchivedObjectOfClass:NSFileWrapper.class fromData:representation error:NULL];
    [self release];
    return [wrapper retain];
}
- (NSData *)serializedRepresentation {
    return [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:YES error:NULL];
}

- (void)dealloc {
    [_data release]; [_children release]; [_destination release]; [_source release]; [_sourceAttributes release];
    [_filename release]; [_preferredFilename release]; [_fileAttributes release];
    [super dealloc];
}
@end
