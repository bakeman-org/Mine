/* SPDX-License-Identifier: MIT -- real local promise transfer and coordinated read.
 * The Native clipboard has no remote destination-directory RPC yet. A Mine
 * token is therefore local to its process and never asserts Apple wire support.
 * File data is requested only after a receiver accepts a destination.
 */
#import <AppKit/AppKit.h>
#import <AppKit/NSFilePromiseProvider.h>
#import <AppKit/NSFilePromiseReceiver.h>
#import <Foundation/NSFileCoordinator.h>
#import <CoreServices/UTType.h>
#import <objc/runtime.h>
#include <errno.h>
static NSString *const localType=@"org.mine.pasteboard.file-promise";
static NSMapTable *providers;
static char boardProvidersKey;
static NSError *promiseError(int code,NSString *reason) {
    return[NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:reason}];
}
static void invalidPromise(NSString *reason) {@throw[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];}
static BOOL validDelegate(id delegate) {
    return[delegate respondsToSelector:@selector(filePromiseProvider:fileNameForType:)]&&
        [delegate respondsToSelector:@selector(filePromiseProvider:writePromiseToURL:completionHandler:)];
}
@implementation NSFilePromiseProvider {
    NSString *_fileType,*_token;
    __weak id<NSFilePromiseProviderDelegate> _delegate;
    NSOperationQueue *_queue;
}
@synthesize fileType=_fileType,delegate=_delegate;
- (instancetype)init {if((self=[super init])){_token=[NSUUID.UUID.UUIDString copy];_queue=[NSOperationQueue new];_queue.maxConcurrentOperationCount=1;}return self;}
- (instancetype)initWithFileType:(NSString *)type delegate:(id<NSFilePromiseProviderDelegate>)delegate {
    if((self=[self init])){self.fileType=type;self.delegate=delegate;}return self;
}
- (void)setFileType:(NSString *)type {
    if(![type isKindOfClass:NSString.class]||!type.length||
       (!UTTypeConformsTo((CFStringRef)type,kUTTypeData)&&!UTTypeConformsTo((CFStringRef)type,kUTTypeDirectory)))
        invalidPromise(@"A promised file type must conform to data or directory");
    NSString *copy=[type copy];[_fileType release];_fileType=copy;
}
- (NSArray *)writableTypesForPasteboard:(NSPasteboard *)board {
    if(!_fileType||!validDelegate(self.delegate))return @[];
    if(board) {
        @synchronized(NSFilePromiseProvider.class) {
            NSMutableSet *owners=objc_getAssociatedObject(board,&boardProvidersKey);
            if(!owners){owners=[NSMutableSet set];objc_setAssociatedObject(board,&boardProvidersKey,owners,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
            [owners addObject:self];
        }
    }
    return @[localType];
}
- (id)pasteboardPropertyListForType:(NSString *)type {
    if(![type isEqual:localType]||!_fileType||!validDelegate(self.delegate))return nil;
    @synchronized(NSFilePromiseProvider.class) {
        if(!providers)providers=[[NSMapTable strongToWeakObjectsMapTable]retain];
        [providers setObject:self forKey:_token];
    }
    return @{ @"token":_token,@"type":_fileType };
}
- (NSPasteboardWritingOptions)writingOptionsForType:(NSString *)type pasteboard:(NSPasteboard *)board {
    (void)type;(void)board;return 0; // The local descriptor is immediate; file bytes remain promised.
}
- (NSOperationQueue *)minePromiseQueue {
    id delegate=self.delegate;
    return[delegate respondsToSelector:@selector(operationQueueForFilePromiseProvider:)]?
        [delegate operationQueueForFilePromiseProvider:self]:_queue;
}
- (void)dealloc {
    @synchronized(NSFilePromiseProvider.class){[providers removeObjectForKey:_token];}
    [_fileType release];[_token release];[_queue release];[_userInfo release];[super dealloc];
}
@end
// Called when the board releases its items, so a declared local promise keeps
// its source alive exactly as long as the stored item or its receiver needs it.
void minePasteboardReleaseFilePromises(NSPasteboard *board) {
    @synchronized(NSFilePromiseProvider.class){objc_setAssociatedObject(board,&boardProvidersKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
}
@implementation NSFilePromiseReceiver {
    NSFilePromiseProvider *_provider;
    NSArray *_fileTypes,*_fileNames;
    BOOL _received;
}
@synthesize fileNames=_fileNames,fileTypes=_fileTypes;
+ (NSArray *)readableDraggedTypes{return @[localType];}
+ (NSArray *)readableTypesForPasteboard:(NSPasteboard *)board{(void)board;return self.readableDraggedTypes;}
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSString *)type pasteboard:(NSPasteboard *)board{(void)type;(void)board;return NSPasteboardReadingAsPropertyList;}
- (instancetype)initWithPasteboardPropertyList:(id)value ofType:(NSString *)type {
    if((self=[super init])) {
        if(![type isEqual:localType]||![value isKindOfClass:NSDictionary.class]){[self release];return nil;}
        @synchronized(NSFilePromiseProvider.class){_provider=[[providers objectForKey:value[@"token"]]retain];}
        if(!_provider||![_provider.fileType isEqual:value[@"type"]]){[self release];return nil;}
        _fileTypes=[@[_provider.fileType]copy];_fileNames=[NSArray new];
    }return self;
}
- (void)receivePromisedFilesAtDestination:(NSURL *)destination options:(NSDictionary *)options
                         operationQueue:(NSOperationQueue *)queue reader:(void (^)(NSURL *,NSError *))reader {
    (void)options;
    if(!queue||!reader)invalidPromise(@"A file-promise receiver needs a callback and operation queue");
    @synchronized(self){if(_received)invalidPromise(@"A file promise has already been accepted");_received=YES;}
    id<NSFilePromiseProviderDelegate> delegate=_provider.delegate;
    if(!validDelegate(delegate)||!destination.isFileURL) {
        [queue addOperationWithBlock:^{reader(nil,promiseError(EINVAL,@"The promise has no source or local destination"));}];return;
    }
    NSString *name=[delegate filePromiseProvider:_provider fileNameForType:_provider.fileType];
    if(![name isKindOfClass:NSString.class]||!name.length||[name rangeOfString:@"/"].location!=NSNotFound||[name isEqual:@"."]||[name isEqual:@".."]) {
        [queue addOperationWithBlock:^{reader(nil,promiseError(EINVAL,@"The source returned an invalid file name"));}];return;
    }
    [_fileNames release];_fileNames=[@[name]copy];NSURL *url=[destination URLByAppendingPathComponent:name];
    NSOperationQueue *writer=[_provider minePromiseQueue];
    if(!writer){[queue addOperationWithBlock:^{reader(url,promiseError(EINVAL,@"The source has no write operation queue"));}];return;}
    [writer addOperationWithBlock:^{
        BOOL directory=NO;NSFileManager *manager=NSFileManager.defaultManager;
        if(![manager fileExistsAtPath:destination.path isDirectory:&directory]||!directory||[manager fileExistsAtPath:url.path]) {
            [queue addOperationWithBlock:^{reader(url,promiseError(directory?EEXIST:ENOENT,@"The destination directory is absent or the promised name exists"));}];return;
        }
        NSLock *completionLock=[[[NSLock alloc]init]autorelease];__block BOOL finished=NO;
        [delegate filePromiseProvider:_provider writePromiseToURL:url completionHandler:^(NSError *error) {
            [completionLock lock];BOOL duplicate=finished;finished=YES;[completionLock unlock];if(duplicate)return;
            [queue addOperationWithBlock:^{
                if(error){reader(url,error);return;}
                if(![NSFileManager.defaultManager fileExistsAtPath:url.path]){reader(url,promiseError(ENOENT,@"The source completed without creating its promised file"));return;}
                NSFileCoordinator *coordinator=[[[NSFileCoordinator alloc]initWithFilePresenter:nil]autorelease];NSError *coordination=nil;
                [coordinator coordinateReadingItemAtURL:url options:NSFileCoordinatorReadingWithoutChanges error:&coordination byAccessor:^(NSURL *actual){reader(actual,nil);}];
                if(coordination)reader(url,coordination);
            }];
        }];
    }];
}
- (void)dealloc{[_provider release];[_fileNames release];[_fileTypes release];[super dealloc];}
@end
