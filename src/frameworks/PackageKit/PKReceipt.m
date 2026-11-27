/* SPDX-License-Identifier: MIT -- volume-scoped flat package receipts. */
#import <PackageKit/PackageKit.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static const off_t maxReceiptBytes = 1024 * 1024;

static NSDictionary *readReceipt(NSString *path) {
    const char *file = path.fileSystemRepresentation;
    if (!file)
        return nil;
    int fd = open(file, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0)
        return nil;
    struct stat metadata;
    if (fstat(fd, &metadata) || !S_ISREG(metadata.st_mode) ||
        metadata.st_size <= 0 || metadata.st_size > maxReceiptBytes) {
        close(fd);
        return nil;
    }
    NSMutableData *bytes;
    @try {
        bytes = [NSMutableData dataWithLength:(NSUInteger)metadata.st_size];
        for (NSUInteger position = 0; position < bytes.length;) {
            ssize_t count = read(fd, (uint8_t *)bytes.mutableBytes + position, bytes.length - position);
            if (count < 0 && errno == EINTR)
                continue;
            if (count <= 0)
                return nil;
            position += (NSUInteger)count;
        }
    } @finally {
        close(fd);
    }
    id decoded = [NSPropertyListSerialization propertyListWithData:bytes options:NSPropertyListImmutable
                                                            format:NULL error:NULL];
    return [decoded isKindOfClass:[NSDictionary class]] ? decoded : nil;
}

static NSString *stringProperty(NSDictionary *record, NSString *key) {
    id value = record[key];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

@interface PKReceipt ()
- (instancetype)initWithRecord:(NSDictionary *)record paths:(NSArray<NSString *> *)paths;
@end

@implementation PKReceipt
- (instancetype)initWithRecord:(NSDictionary *)record paths:(NSArray<NSString *> *)paths {
    if ((self = [super init])) {
        _packageIdentifier = [stringProperty(record, @"PackageIdentifier") copy];
        _packageVersion = [stringProperty(record, @"PackageVersion") copy];
        _installPrefixPath = [stringProperty(record, @"InstallPrefixPath") copy];
        _installProcessName = [stringProperty(record, @"InstallProcessName") copy];
        id date = record[@"InstallDate"];
        _installDate = [date isKindOfClass:[NSDate class]] ? [date copy] : nil;
        _receiptStoragePaths = [paths copy];
    }
    return self;
}
+ (NSArray<PKReceipt *> *)receiptsOnVolumeAtPath:(NSString *)volumePath {
    if (![volumePath isKindOfClass:[NSString class]] || !volumePath.isAbsolutePath)
        return @[];
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *volume = volumePath.stringByStandardizingPath;
    NSString *directory = [volume stringByAppendingPathComponent:@"private/var/db/receipts"];
    NSArray *entries = [files contentsOfDirectoryAtPath:directory error:NULL];
    if (!entries) {
        directory = [volume stringByAppendingPathComponent:@"var/db/receipts"];
        entries = [files contentsOfDirectoryAtPath:directory error:NULL];
    }
    NSMutableArray *receipts = [NSMutableArray array];
    for (NSString *entry in [entries sortedArrayUsingSelector:@selector(compare:)]) {
        if (![entry.pathExtension isEqualToString:@"plist"])
            continue;
        NSString *path = [directory stringByAppendingPathComponent:entry];
        NSDictionary *record = readReceipt(path);
        if (!stringProperty(record, @"PackageIdentifier").length || !stringProperty(record, @"PackageVersion").length)
            continue;
        NSString *bom = [path.stringByDeletingPathExtension stringByAppendingPathExtension:@"bom"];
        BOOL hasBOM = [[[files attributesOfItemAtPath:bom error:NULL] fileType] isEqualToString:NSFileTypeRegular];
        PKReceipt *receipt = [[self alloc] initWithRecord:record paths:hasBOM ? @[path, bom] : @[path]];
        [receipts addObject:receipt];
        [receipt release];
    }
    return [[receipts copy] autorelease];
}
- (void)dealloc {
    [_packageIdentifier release];
    [_packageVersion release];
    [_installDate release];
    [_installProcessName release];
    [_installPrefixPath release];
    [_receiptStoragePaths release];
    [super dealloc];
}
@end
