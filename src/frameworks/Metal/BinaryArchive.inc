/* SPDX-License-Identifier: MIT -- Metal binary archives backed by the device's Vulkan cache. */
@class MineMTLBinaryArchive;
@interface MineMTLDevice (MineArchivePipelineCreation)
- (MTLRenderPipelineState *)mineNewRenderPipelineWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
    capture:(MineMTLBinaryArchive *)capture options:(MTLPipelineOption)options error:(NSError **)error;
- (id<MTLComputePipelineState>)mineNewComputePipelineWithDescriptor:(MTLComputePipelineDescriptor *)descriptor
    capture:(MineMTLBinaryArchive *)capture options:(MTLPipelineOption)options
    reflection:(MTLAutoreleasedComputePipelineReflection *)reflection error:(NSError **)error;
@end

static void archiveError(NSError **error,MTLBinaryArchiveError code,NSString *reason) {
    if (error) *error=[NSError errorWithDomain:MTLBinaryArchiveDomain code:code
        userInfo:@{NSLocalizedDescriptionKey:reason ?: @"Metal binary archive operation failed."}];
}

static void pipelineArchiveStatus(NSError **error,int status,const char *message) {
    if (status==MINE_METAL_ARCHIVE_MISS)
        archiveError(error,MTLBinaryArchiveErrorUnexpectedElement,[NSString stringWithUTF8String:message]);
    else
        libraryError(error,status,message);
}

@interface MineMTLBinaryArchive : NSObject <MTLBinaryArchive> {
@public
    mine_metal_handle _handle;
    MineMTLDevice *_device;
    NSString *_label;
}
- (instancetype)initWithDevice:(MineMTLDevice *)device handle:(mine_metal_handle)handle;
@end

@implementation MineMTLBinaryArchive
@synthesize label=_label;
- (id<MTLDevice>)device { return _device; }
- (instancetype)initWithDevice:(MineMTLDevice *)device handle:(mine_metal_handle)handle {
    if ((self=[super init])) {
        _device=[device retain];
        _handle=handle;
    } else {
        releaseHandle(handle);
    }
    return self;
}
- (BOOL)addComputePipelineFunctionsWithDescriptor:(MTLComputePipelineDescriptor *)descriptor error:(NSError **)error {
    if (error) *error=nil;
    NSError *failure=nil;
    id<MTLComputePipelineState> pipeline=[_device mineNewComputePipelineWithDescriptor:descriptor
        capture:self options:MTLPipelineOptionNone reflection:NULL error:&failure];
    if (!pipeline) {
        archiveError(error,MTLBinaryArchiveErrorCompilationFailure,failure.localizedDescription);
        return NO;
    }
    [pipeline release];
    return YES;
}
- (BOOL)addRenderPipelineFunctionsWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error {
    if (error) *error=nil;
    NSError *failure=nil;
    MTLRenderPipelineState *pipeline=[_device mineNewRenderPipelineWithDescriptor:descriptor
        capture:self options:MTLPipelineOptionNone error:&failure];
    if (!pipeline) {
        archiveError(error,MTLBinaryArchiveErrorCompilationFailure,failure.localizedDescription);
        return NO;
    }
    [pipeline release];
    return YES;
}
- (BOOL)serializeToURL:(NSURL *)url error:(NSError **)error {
    if (error) *error=nil;
    if (![url isKindOfClass:NSURL.class] || !url.isFileURL) {
        archiveError(error,MTLBinaryArchiveErrorInvalidFile,@"Metal binary archive URL must be a file URL.");
        return NO;
    }
    char message[512]={0};
    size_t size=0;
    int status=mine_host_metal_archive_data(_handle,NULL,0,&size,message,sizeof(message));
    NSMutableData *data=[NSMutableData data];
    while (!status) {
        [data setLength:size];
        status=mine_host_metal_archive_data(_handle,data.mutableBytes,data.length,&size,message,sizeof(message));
        if (status || size<=data.length) break;
    }
    if (status) {
        archiveError(error,MTLBinaryArchiveErrorInternalError,[NSString stringWithUTF8String:message]);
        return NO;
    }
    [data setLength:size];
    NSError *failure=nil;
    if (![data writeToURL:url options:NSDataWritingAtomic error:&failure]) {
        archiveError(error,MTLBinaryArchiveErrorInvalidFile,failure.localizedDescription);
        return NO;
    }
    return YES;
}
- (void)dealloc {
    releaseHandle(_handle);
    [_device release];
    [_label release];
    [super dealloc];
}
@end

@implementation MineMTLDevice (MineBinaryArchive)
- (id<MTLBinaryArchive>)newBinaryArchiveWithDescriptor:(MTLBinaryArchiveDescriptor *)descriptor error:(NSError **)error {
    if (error) *error=nil;
    if (descriptor && ![descriptor isKindOfClass:MTLBinaryArchiveDescriptor.class]) {
        archiveError(error,MTLBinaryArchiveErrorInvalidFile,@"Invalid Metal binary archive descriptor.");
        return nil;
    }
    NSData *data=nil;
    NSURL *url=descriptor.url;
    if (url) {
        if (![url isKindOfClass:NSURL.class] || !url.isFileURL) {
            archiveError(error,MTLBinaryArchiveErrorInvalidFile,@"Metal binary archive URL must be a file URL.");
            return nil;
        }
        NSError *failure=nil;
        data=[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:&failure];
        if (!data.length) {
            archiveError(error,MTLBinaryArchiveErrorInvalidFile,failure.localizedDescription ?: @"Empty Metal binary archive file.");
            return nil;
        }
        // Old Mine archives stored names only. Accept them as empty archives so
        // callers can repopulate them with binaries from their own descriptors.
        if (data.length>=8 && !memcmp(data.bytes,"bplist00",8)) {
            id plist=[NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
            if ([plist isKindOfClass:NSDictionary.class] && [plist[@"magic"] isEqual:@"MineMTLBinaryArchive1"] &&
                [plist[@"entries"] isKindOfClass:NSArray.class]) data=nil;
        }
    }
    mine_metal_handle handle=0;
    char message[512]={0};
    int status=mine_host_metal_archive_create(_handle,data.bytes,data.length,&handle,message,sizeof(message));
    if (status) {
        archiveError(error,status==MINE_METAL_INVALID ? MTLBinaryArchiveErrorInvalidFile : MTLBinaryArchiveErrorInternalError,
            [NSString stringWithUTF8String:message]);
        return nil;
    }
    return [[MineMTLBinaryArchive alloc] initWithDevice:self handle:handle];
}
@end

static BOOL prepareArchiveRequest(MineMTLDevice *device,NSArray *archives,MineMTLBinaryArchive *capture,
    MTLPipelineOption options,mine_metal_archive_request *out,NSError **error) {
    const BOOL strict=(options&MTLPipelineOptionFailOnBinaryArchiveMiss)!=0;
    if (capture) archives=@[capture];
    if ((archives && ![archives isKindOfClass:NSArray.class]) || archives.count>MINE_METAL_ARCHIVE_MAX_SOURCES) {
        archiveError(error,MTLBinaryArchiveErrorUnexpectedElement,@"Invalid pipeline binary archive array.");
        return NO;
    }
    out->flags=capture ? MINE_METAL_ARCHIVE_CAPTURE : strict ? MINE_METAL_ARCHIVE_STRICT : 0;
    out->count=(uint32_t)archives.count;
    if (!out->count) return YES;
    NSMutableData *data=[NSMutableData dataWithLength:out->count*sizeof(mine_metal_handle)];
    mine_metal_handle *handles=data.mutableBytes;
    NSUInteger index=0;
    for (MineMTLBinaryArchive *archive in archives) {
        if (![archive isKindOfClass:MineMTLBinaryArchive.class] || archive->_device!=device) {
            archiveError(error,MTLBinaryArchiveErrorUnexpectedElement,@"All pipeline binary archives must belong to this Metal device.");
            return NO;
        }
        handles[index++]=archive->_handle;
    }
    out->archives=handles;
    return YES;
}
