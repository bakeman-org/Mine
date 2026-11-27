/* SPDX-License-Identifier: MIT -- image import from mounted removable camera media. */
#import <ImageCaptureCore/ImageCaptureCore.h>
#import <AppKit/NSWorkspace.h>
#import <CoreServices/UTType.h>
#import <objc/message.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

NSString *const ICDeviceCanEjectOrDisconnect = @"ICDeviceCanEjectOrDisconnect";
NSString *const ICTransportTypeMassStorage = @"ICTransportTypeMassStorage";

NSString *const ICDownloadsDirectoryURL=@"ICDownloadsDirectoryURL", *const ICSaveAsFilename=@"ICSaveAsFilename";
NSString *const ICOverwrite=@"ICOverwrite", *const ICSavedFilename=@"ICSavedFilename";

static NSError *deviceError(int status) {
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:status userInfo:nil];
}
static void onMain(void (^callback)(void)) {
    [NSRunLoop.mainRunLoop performInModes:@[NSRunLoopCommonModes] block:callback];
}

@interface ICCameraFile ()
- (instancetype)initWithCamera:(ICCameraDevice *)camera relativePath:(NSString *)path
                          type:(NSString *)type stat:(const struct stat *)info;
- (NSString *)relativePath;
@end
@interface ICCameraDevice ()
- (instancetype)initWithMountPoint:(NSString *)path;
- (void)mountDidDisappear;
@end

@implementation ICCameraItem {
@protected
    __weak ICCameraDevice *_camera;
    NSString *_relativePath, *_path, *_type;
    NSDate *_creation, *_modification;
}
- (void)dealloc {
    [_relativePath release];
    [_path release];
    [_type release];
    [_creation release];
    [_modification release];
    [super dealloc];
}
- (NSString *)name { return _path.lastPathComponent; }
- (NSString *)UTI { return _type; }
- (NSString *)uti { return _type; }
- (NSString *)fileSystemPath { return _path; }
- (ICCameraDevice *)device { return _camera; }
- (NSDate *)creationDate { return _creation; }
- (NSDate *)modificationDate { return _modification; }
@end

@implementation ICCameraFile {
    off_t _fileSize;
}
- (instancetype)initWithCamera:(ICCameraDevice *)camera relativePath:(NSString *)path
                          type:(NSString *)type stat:(const struct stat *)info {
    if (!(self = [super init])) return nil;
    _camera = camera;
    _relativePath = [path copy];
    _path = [[camera.mountPoint stringByAppendingPathComponent:path] copy];
    _type = [type copy];
    _fileSize = info->st_size;
    _modification = [[NSDate alloc] initWithTimeIntervalSince1970:info->st_mtime];
    if (info->st_birthtime) _creation = [[NSDate alloc] initWithTimeIntervalSince1970:info->st_birthtime];
    return self;
}
- (off_t)fileSize { return _fileSize; }
- (NSString *)relativePath { return _relativePath; }
- (NSString *)originalFilename { return self.name; }
@end

@implementation ICDevice {
    __weak id<ICDeviceDelegate> _delegate;
}
- (id<ICDeviceDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<ICDeviceDelegate>)delegate { _delegate = delegate; }
- (NSString *)name { return nil; }
- (NSString *)UUIDString { return nil; }
- (NSString *)transportType { return nil; }
- (NSArray *)capabilities { return @[]; }
- (ICDeviceType)type { return 0; }
- (BOOL)hasOpenSession { return NO; }
- (void)requestOpenSession {
    if ([_delegate respondsToSelector:@selector(device:didOpenSessionWithError:)])
        [_delegate device:self didOpenSessionWithError:deviceError(ENOTSUP)];
}
- (void)requestCloseSession {
    if ([_delegate respondsToSelector:@selector(device:didCloseSessionWithError:)])
        [_delegate device:self didCloseSessionWithError:deviceError(ENOTCONN)];
}
- (void)requestEject {
    onMain(^{
        id<ICDeviceDelegate> delegate = self.delegate;
        if ([delegate respondsToSelector:@selector(device:didEjectWithError:)])
            [delegate device:self didEjectWithError:deviceError(ENOTSUP)];
    });
}
@end

static NSArray *scanCatalog(ICCameraDevice *camera, NSError **error) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSString *dcim = [camera.mountPoint stringByAppendingPathComponent:@"DCIM"];
    struct stat root;
    if (lstat(dcim.fileSystemRepresentation, &root)) {
        *error = deviceError(errno);
        return nil;
    }
    if (!S_ISDIR(root.st_mode)) {
        *error = deviceError(ENOTDIR);
        return nil;
    }
    NSMutableArray *directories = [NSMutableArray arrayWithObject:@"DCIM"];
    NSMutableArray *items = [NSMutableArray array];
    NSError *catalogError = nil;
    while (directories.count) {
        @autoreleasepool {
            NSString *relative = [[directories.lastObject retain] autorelease];
            [directories removeLastObject];
            NSString *path = [camera.mountPoint stringByAppendingPathComponent:relative];
            NSError *readError = nil;
            NSArray *entries = [manager contentsOfDirectoryAtPath:path error:&readError];
            if (!entries) {
                catalogError = [readError retain];
                break;
            }
            for (NSString *name in entries) {
                NSString *file = [path stringByAppendingPathComponent:name];
                NSString *child = [relative stringByAppendingPathComponent:name];
                struct stat info;
                if (lstat(file.fileSystemRepresentation, &info) || info.st_dev != root.st_dev) continue;
                if (S_ISDIR(info.st_mode)) {
                    [directories addObject:child];
                    continue;
                }
                if (!S_ISREG(info.st_mode) || !name.pathExtension.length) continue;
                CFStringRef type = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension,
                    (CFStringRef)name.pathExtension, NULL);
                if (type && (UTTypeConformsTo(type, kUTTypeImage) ||
                             UTTypeConformsTo(type, kUTTypeMovie) || UTTypeConformsTo(type, kUTTypeAudio))) {
                    ICCameraFile *item = [[ICCameraFile alloc] initWithCamera:camera relativePath:child
                                                                        type:(NSString *)type stat:&info];
                    if (item) [items addObject:item];
                    [item release];
                }
                if (type) CFRelease(type);
            }
        }
    }
    if (catalogError) {
        *error = [catalogError autorelease];
        return nil;
    }
    return [NSArray arrayWithArray:items];
}

static int openCameraFile(NSString *root, NSString *relative) {
    int fd = open(root.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) return -1;
    NSArray *parts = [relative componentsSeparatedByString:@"/"];
    for (NSUInteger i = 0; i < parts.count; ++i) {
        NSString *component = parts[i];
        int flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW;
        if (i + 1 < parts.count) flags |= O_DIRECTORY;
        else flags |= O_NONBLOCK;
        int next = openat(fd, component.fileSystemRepresentation, flags);
        int status = errno;
        close(fd);
        if (next < 0) { errno = status; return -1; }
        fd = next;
    }
    return fd;
}

static NSData *readCameraFile(NSString *root, NSString *path, off_t offset, off_t length, int *status) {
    if (offset < 0 || length < 0) { *status = EINVAL; return nil; }
    int fd = openCameraFile(root, path);
    if (fd < 0) { *status = errno; return nil; }
    struct stat info;
    NSData *result = nil;
    if (fstat(fd, &info)) *status = errno;
    else if (!S_ISREG(info.st_mode)) *status = EINVAL;
    else {
        off_t available = offset < info.st_size ? info.st_size - offset : 0;
        NSUInteger count = (NSUInteger)(length < available ? length : available);
        NSMutableData *buffer = [NSMutableData dataWithLength:count];
        if (!buffer) *status = ENOMEM;
        else {
            NSUInteger got = 0;
            while (got < count) {
                ssize_t n = pread(fd, (char *)buffer.mutableBytes + got, count - got, offset + (off_t)got);
                if (n < 0 && errno == EINTR) continue;
                if (n < 0) { *status = errno; break; }
                if (!n) break;
                got += (NSUInteger)n;
            }
            if (!*status) {
                [buffer setLength:got];
                result = buffer;
            }
        }
    }
    close(fd);
    return result;
}

@implementation ICCameraDevice {
    NSString *_mount, *_uuid;
    NSArray *_items;
    NSOperationQueue *_queue;
    NSUInteger _epoch;
    BOOL _open, _opening, _removed;
}
- (instancetype)initWithMountPoint:(NSString *)path {
    if (!(self = [super init])) return nil;
    _mount = [path copy];
    _uuid = [[[NSUUID UUID] UUIDString] copy];
    _queue = [NSOperationQueue new];
    _queue.maxConcurrentOperationCount = 1;
    return self;
}
- (void)dealloc {
    [_mount release]; [_uuid release]; [_items release]; [_queue release];
    [super dealloc];
}
- (NSString *)mountPoint { return _mount; }
- (NSString *)name { return _mount.lastPathComponent; }
- (NSString *)UUIDString { return _uuid; }
- (NSString *)transportType { return ICTransportTypeMassStorage; }
- (ICDeviceType)type { return ICDeviceTypeCamera | ICDeviceLocationTypeLocal; }
- (BOOL)hasOpenSession { return _open; }
- (BOOL)isEjectable { return NO; }
- (BOOL)isAccessRestrictedAppleDevice { return NO; }
- (NSArray *)mediaFiles { return _items; }
- (NSArray *)contents { return _items; }
- (NSInteger)contentCatalogPercentCompleted { return _open ? 100 : 0; }

- (void)requestOpenSession {
    onMain(^{ [self openSessionOnMain]; });
}

- (void)openSessionOnMain {
    if (_open || _opening) return;
    if (!_mount || _removed) {
        id<ICDeviceDelegate> delegate = self.delegate;
        if ([delegate respondsToSelector:@selector(device:didOpenSessionWithError:)])
            [delegate device:self didOpenSessionWithError:deviceError(ENODEV)];
        return;
    }
    _opening = YES;
    NSNumber *token = @(++_epoch);
    [_queue addOperationWithBlock:^{
        NSError *error = nil;
        NSArray *items = scanCatalog(self, &error);
        NSDictionary *result = @{@"epoch":token, @"items":items ?: @[], @"error":error ?: [NSNull null]};
        [self performSelectorOnMainThread:@selector(finishOpen:) withObject:result waitUntilDone:NO];
    }];
}

- (void)finishOpen:(NSDictionary *)result {
    if (!_opening || [result[@"epoch"] unsignedIntegerValue] != _epoch) return;
    _opening = NO;
    NSError *error = result[@"error"] == [NSNull null] ? nil : result[@"error"];
    if (!error) {
        _items = [result[@"items"] copy];
        _open = YES;
    }
    id<ICCameraDeviceDelegate> delegate = (id)self.delegate;
    if ([delegate respondsToSelector:@selector(device:didOpenSessionWithError:)])
        [delegate device:self didOpenSessionWithError:error];
    if (!_open) return;
    if (_items.count && [delegate respondsToSelector:@selector(cameraDevice:didAddItems:)])
        [delegate cameraDevice:self didAddItems:_items];
    if (_open && [delegate respondsToSelector:@selector(deviceDidBecomeReadyWithCompleteContentCatalog:)])
        [delegate deviceDidBecomeReadyWithCompleteContentCatalog:self];
}

- (void)requestCloseSession {
    onMain(^{ [self closeSessionOnMain]; });
}

- (void)closeSessionOnMain {
    BOOL wasOpen = _open || _opening;
    ++_epoch;
    _open = _opening = NO;
    [_items release];
    _items = nil;
    id<ICDeviceDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(device:didCloseSessionWithError:)])
        [delegate device:self didCloseSessionWithError:wasOpen ? nil : deviceError(ENOTCONN)];
}

- (void)mountDidDisappear {
    _removed = YES;
    if (_open || _opening) [self closeSessionOnMain];
    id<ICDeviceDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(didRemoveDevice:)]) [delegate didRemoveDevice:self];
}

- (void)requestDownloadFile:(ICCameraFile *)file options:(NSDictionary *)options downloadDelegate:(id)delegate
        didDownloadSelector:(SEL)selector contextInfo:(void *)context {
    if(!delegate || !selector || ![delegate respondsToSelector:selector])return;
    NSDictionary *requested=[[[NSDictionary alloc] initWithDictionary:options ?: @{}] autorelease];
    onMain(^{
        NSUInteger generation=_epoch;
        int validation=!_open?ENOTCONN:(file.device!=self || ![_items containsObject:file])?EINVAL:0;
        [_queue addOperationWithBlock:^{
            NSString *name=requested[ICSaveAsFilename] ?: file.name;
            NSURL *directory=requested[ICDownloadsDirectoryURL];
            if(!directory) directory=[NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"] isDirectory:YES];
            int status=validation;
            if(![directory isKindOfClass:NSURL.class] || !directory.isFileURL ||
               ![name isKindOfClass:NSString.class] || !name.length || ![name isEqual:name.lastPathComponent] ||
               [name isEqual:@"."] || [name isEqual:@".."])status=EINVAL;
            int input=-1,output=-1;
            char *stage=NULL;
            if(!status && (input=openCameraFile(_mount,file.relativePath))<0)status=errno;
            if(!status) {
                stage=strdup([[directory.path stringByAppendingPathComponent:@".imagecapture-XXXXXX"] fileSystemRepresentation]);
                if(!stage)status=ENOMEM;
                else if((output=mkstemp(stage))<0)status=errno;
            }
            if(!status) {
                unsigned char buffer[65536];
                for(;;) {
                    ssize_t n=read(input,buffer,sizeof(buffer));if(n<0 && errno==EINTR)continue;
                    if(n<=0){if(n<0)status=errno;break;}
                    for(ssize_t at=0;at<n;) {
                        ssize_t sent=write(output,buffer+at,n-at);if(sent<0 && errno==EINTR)continue;
                        if(sent<=0){status=sent<0?errno:EIO;break;}at+=sent;
                    }
                    if(status)break;
                }
            }
            if(input>=0)close(input);
            if(output>=0 && close(output) && !status)status=errno;
            NSString *saved=name;
            if(!status) {
                NSString *path=[directory.path stringByAppendingPathComponent:name];
                if([requested[ICOverwrite] boolValue]) {
                    if(rename(stage,path.fileSystemRepresentation)<0)status=errno;
                } else {
                    NSUInteger suffix=1;
                    while(link(stage,path.fileSystemRepresentation)<0){
                        if(errno!=EEXIST){status=errno;break;}
                        NSString *stem=[name stringByDeletingPathExtension],*ext=name.pathExtension;
                        saved=[stem stringByAppendingFormat:@" %lu",(unsigned long)++suffix];
                        if(ext.length)saved=[saved stringByAppendingPathExtension:ext];
                        path=[directory.path stringByAppendingPathComponent:saved];
                    }
                }
            }
            if(stage && output>=0)unlink(stage);
            free(stage);
            NSMutableDictionary *result=[NSMutableDictionary dictionaryWithDictionary:requested];
            if(!status){result[ICDownloadsDirectoryURL]=directory;result[ICSavedFilename]=saved;}
            onMain(^{
                int completion=generation==_epoch?status:ECANCELED;
                ((void (*)(id,SEL,id,id,id,void *))objc_msgSend)(delegate,selector,file,completion?deviceError(completion):nil,result,context);
            });
        }];
    });
}
- (void)requestReadDataFromFile:(ICCameraFile *)file atOffset:(off_t)offset length:(off_t)length
                   readDelegate:(id)delegate didReadDataSelector:(SEL)selector contextInfo:(void *)context {
    if (!delegate || !selector || ![delegate respondsToSelector:selector]) return;
    onMain(^{
        int validation = !_open ? ENOTCONN : (file.device != self || ![_items containsObject:file]) ? EINVAL : 0;
        NSUInteger generation = _epoch;
        [_queue addOperationWithBlock:^{
            int status = validation;
            NSData *data = status ? nil : readCameraFile(_mount, file.relativePath, offset, length, &status);
            onMain(^{
                int result = generation == _epoch ? status : ECANCELED;
                ((void (*)(id,SEL,id,id,id,void *))objc_msgSend)(delegate, selector,
                    result ? nil : data, file, result ? deviceError(result) : nil, context);
            });
        }];
    });
}
@end

@implementation ICDeviceBrowser {
    __weak id<ICDeviceBrowserDelegate> _delegate;
    NSArray *_devices;
    NSNotificationCenter *_notifications;
    ICDeviceTypeMask _browsedDeviceTypeMask;
    NSUInteger _generation;
    BOOL _browsing;
}
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _devices = [@[] retain];
    _browsedDeviceTypeMask = ICDeviceTypeMaskCamera | ICDeviceTypeMaskScanner | ICDeviceLocationTypeMaskLocal;
    return self;
}
- (void)dealloc {
    [_notifications removeObserver:self];
    [_notifications release];
    [_devices release];
    [super dealloc];
}
- (id<ICDeviceBrowserDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<ICDeviceBrowserDelegate>)delegate { _delegate = delegate; }
- (BOOL)isBrowsing { return _browsing; }
- (NSArray *)devices { return _devices; }
- (ICDeviceTypeMask)browsedDeviceTypeMask { return _browsedDeviceTypeMask; }
- (void)setBrowsedDeviceTypeMask:(ICDeviceTypeMask)mask {
    _browsedDeviceTypeMask = mask;
    if (_browsing) [self volumesChanged:nil];
}

- (void)start {
    if (_browsing) return;
    _browsing = YES;
    _notifications = [NSWorkspace.sharedWorkspace.notificationCenter retain];
    [_notifications addObserver:self selector:@selector(volumesChanged:) name:NSWorkspaceDidMountNotification object:nil];
    [_notifications addObserver:self selector:@selector(volumesChanged:) name:NSWorkspaceDidUnmountNotification object:nil];
    [self performSelectorOnMainThread:@selector(initialScan:) withObject:@(++_generation) waitUntilDone:NO];
}

- (void)stop {
    if (!_browsing) return;
    ++_generation;
    _browsing = NO;
    [_notifications removeObserver:self];
    [_notifications release]; _notifications = nil;
    [_devices release]; _devices = [@[] retain];
}

- (void)initialScan:(NSNumber *)token {
    if (!_browsing || token.unsignedIntegerValue != _generation) return;
    [self volumesChanged:nil];
    id<ICDeviceBrowserDelegate> delegate = self.delegate;
    if (_browsing && [delegate respondsToSelector:@selector(deviceBrowserDidEnumerateLocalDevices:)])
        [delegate deviceBrowserDidEnumerateLocalDevices:self];
}

- (void)volumesChanged:(NSNotification *)note {
    (void)note;
    if (!_browsing) return;
    const NSUInteger localCamera = ICDeviceTypeMaskCamera | ICDeviceLocationTypeMaskLocal;
    NSMutableDictionary *previous = [NSMutableDictionary dictionary];
    for (ICCameraDevice *camera in _devices) previous[camera.mountPoint] = camera;
    NSMutableArray *next = [NSMutableArray array], *added = [NSMutableArray array];
    if ((_browsedDeviceTypeMask & localCamera) == localCamera) {
        for (NSString *mount in NSWorkspace.sharedWorkspace.mountedRemovableMedia) {
            NSString *dcim = [mount stringByAppendingPathComponent:@"DCIM"];
            struct stat info;
            if (lstat(dcim.fileSystemRepresentation, &info) || !S_ISDIR(info.st_mode)) continue;
            ICCameraDevice *camera = previous[mount];
            if (camera) [next addObject:camera];
            else {
                camera = [[[ICCameraDevice alloc] initWithMountPoint:mount] autorelease];
                if (!camera) continue;
                [added addObject:camera];
                [next addObject:camera];
            }
            [previous removeObjectForKey:mount];
        }
    }
    [_devices release];
    _devices = [next copy];
    NSArray *removed = previous.allValues;
    for (NSUInteger i = 0; _browsing && i < removed.count; ++i) {
        ICCameraDevice *camera = removed[i];
        [camera mountDidDisappear];
        id<ICDeviceBrowserDelegate> delegate = self.delegate;
        if ([delegate respondsToSelector:@selector(deviceBrowser:didRemoveDevice:moreGoing:)])
            [delegate deviceBrowser:self didRemoveDevice:camera moreGoing:i + 1 < removed.count];
    }
    for (NSUInteger i = 0; _browsing && i < added.count; ++i) {
        id<ICDeviceBrowserDelegate> delegate = self.delegate;
        if ([delegate respondsToSelector:@selector(deviceBrowser:didAddDevice:moreComing:)])
            [delegate deviceBrowser:self didAddDevice:added[i] moreComing:i + 1 < added.count];
    }
}
@end
