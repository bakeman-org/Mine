// The private directory makes the name safe to open, rename or unlink from
// the accessor. The open source descriptor is shared with the native copier.
@interface MineUploadSnapshot : NSObject {
    NSString *_directory;
    NSURL *_URL;
}
@property(readonly) NSURL *URL;
- (instancetype)initWithPath:(NSString *)path treeLocked:(BOOL)treeLocked
                  cancelled:(const uint64_t *)cancel generation:(uint64_t)generation error:(NSError **)error;
- (void)discard;
@end

@implementation MineUploadSnapshot
- (NSURL *)URL { return _URL; }
- (instancetype)initWithPath:(NSString *)path treeLocked:(BOOL)treeLocked
                  cancelled:(const uint64_t *)cancel generation:(uint64_t)generation error:(NSError **)error {
    if (!(self = [super init])) return nil;
    int input = -1, output = -1, staging = -1;
    BOOL ready = NO;
    @try {
        input = open(path.fileSystemRepresentation, O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
        struct stat status;
        if (input < 0 || fstat(input, &status)) {
            *error = coordError(errno, path, nil);
            return nil;
        }
        BOOL directory = S_ISDIR(status.st_mode);
        if (!directory && !S_ISREG(status.st_mode)) {
            *error = coordError(ENOTSUP, path, @"Upload snapshots require a regular file or directory");
            return nil;
        }
        if (directory && !treeLocked) {
            *error = coordError(EAGAIN, path, @"The item became a directory while coordinating its snapshot");
            return nil;
        }
        NSString *temporary = [NSTemporaryDirectory() stringByAppendingPathComponent:@"mine-upload-XXXXXX"];
        char *name = strdup(temporary.fileSystemRepresentation);
        if (!name) { *error = coordError(ENOMEM, path, nil); return nil; }
        if (mkdtemp(name)) _directory = [[NSString alloc] initWithUTF8String:name];
        int failure = errno;
        free(name);
        if (!_directory) { *error = coordError(failure, temporary, nil); return nil; }

        NSString *leaf = path.lastPathComponent;
        if (!leaf.length || [leaf isEqual:@"/"]) leaf = @"Snapshot";
        if (directory) leaf = [leaf stringByAppendingPathExtension:@"zip"];
        _URL = [[NSURL fileURLWithPath:[_directory stringByAppendingPathComponent:leaf] isDirectory:NO] retain];
        staging = open(_directory.fileSystemRepresentation, O_RDONLY|O_CLOEXEC|O_DIRECTORY|O_NOFOLLOW);
        if (staging >= 0)
            output = openat(staging, leaf.fileSystemRepresentation, O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC, 0600);
        if (output < 0 || mine_file_upload_snapshot(input, output, staging, cancel, generation)) {
            *error = errno == ECANCELED ? cancelError() : coordError(errno, path, nil);
            return nil;
        }
        // Surface delayed write errors before publishing the snapshot URL.
        int closed = close(output);
        output = -1;
        if (closed) { *error = coordError(errno, path, nil); return nil; }
        ready = YES;
        return self;
    } @finally {
        if (output >= 0) close(output);
        if (staging >= 0) close(staging);
        if (input >= 0) close(input);
        if (!ready) [self release];
    }
}
- (void)discard {
    if (_URL) { unlink(_URL.fileSystemRepresentation); [_URL release]; _URL = nil; }
    if (_directory) { rmdir(_directory.fileSystemRepresentation); [_directory release]; _directory = nil; }
}
- (void)dealloc { [self discard]; [super dealloc]; }
@end
