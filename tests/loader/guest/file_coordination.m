/* SPDX-License-Identifier: MIT -- actual file/presenter/concurrency behavior. */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <Foundation/NSFileCoordinator.h>
#import <Foundation/NSFileAccessIntent.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/stat.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <time.h>
static unsigned long long nanoseconds(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC,&t); return (unsigned long long)t.tv_sec*1000000000ULL+t.tv_nsec; }
static void writeFile(NSURL *url,const char *bytes) { int fd=open(url.fileSystemRepresentation,O_WRONLY|O_CREAT|O_TRUNC,0600);CHECK(fd>=0);CHECK(write(fd,bytes,strlen(bytes))==(ssize_t)strlen(bytes));CHECK(!close(fd)); }
static void event(const char *name) { puts(name); fflush(stdout); }
static int runUpload(int argc, char **argv) {
    NSURL *source=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
    NSURL *exported=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[3]]];
    NSString *mode=[NSString stringWithUTF8String:argv[4]];
    NSFileCoordinator *coordinator=[[[NSFileCoordinator alloc]initWithFilePresenter:nil]autorelease];
    if ([mode isEqual:@"cancel"]) {
        NSFileAccessIntent *intent=[NSFileAccessIntent readingIntentWithURL:source options:NSFileCoordinatorReadingForUploading];
        NSOperationQueue *queue=[[[NSOperationQueue alloc]init]autorelease];
        __block BOOL cancelled=NO;
        [coordinator coordinateAccessWithIntents:@[intent] queue:queue byAccessor:^(NSError *failure) {
            cancelled=[failure.domain isEqual:NSCocoaErrorDomain]&&failure.code==3072;
        }];
        event("upload pending");
        char resume;CHECK(read(STDIN_FILENO,&resume,1)==1);
        [coordinator cancel];
        event("cancel requested");
        [queue waitUntilAllOperationsAreFinished];
        CHECK(cancelled&&[intent.URL.path isEqual:source.path]);
        event("upload cancelled");return 0;
    }
    __block NSURL *snapshot=nil;
    __block int fd=-1;
    void (^capture)(NSURL *)=^(NSURL *url) {
        CHECK(url.isFileURL&&![url.path isEqual:source.path]);
        snapshot=[url retain];
        fd=open(url.fileSystemRepresentation,O_RDONLY);
        CHECK(fd>=0);
        printf("snapshot %s\n",url.fileSystemRepresentation);fflush(stdout);
        char resume;CHECK(read(STDIN_FILENO,&resume,1)==1);
        if ([mode isEqual:@"relocate"]) CHECK(!rename(url.fileSystemRepresentation,exported.fileSystemRepresentation));
    };
    NSError *error=nil;
    if ([mode isEqual:@"async"]) {
        NSFileAccessIntent *intent=[NSFileAccessIntent readingIntentWithURL:source options:NSFileCoordinatorReadingForUploading];
        NSOperationQueue *queue=[[[NSOperationQueue alloc]init]autorelease];
        [coordinator coordinateAccessWithIntents:@[intent] queue:queue byAccessor:^(NSError *failure) {
            CHECK(!failure);capture(intent.URL);
        }];
        [queue waitUntilAllOperationsAreFinished];
        CHECK([intent.URL.path isEqual:source.path]);
    } else if ([mode isEqual:@"pair"]) {
        CHECK(argc==6);
        NSURL *writeURL=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[5]]];
        [coordinator coordinateReadingItemAtURL:source options:NSFileCoordinatorReadingForUploading writingItemAtURL:writeURL
                                       options:0 error:&error byAccessor:^(NSURL *read,NSURL *write) {
            capture(read);writeFile(write,"paired write");
        }];
    } else {
        NSUInteger options=NSFileCoordinatorReadingForUploading;
        if ([mode isEqual:@"resolve"]) options|=NSFileCoordinatorReadingResolvesSymbolicLink;
        [coordinator coordinateReadingItemAtURL:source options:options error:&error byAccessor:capture];
    }
    if ([mode isEqual:@"error"]) {
        CHECK(fd<0&&error.code==ENOTSUP);
        event("snapshot rejected");return 0;
    }
    CHECK(!error&&fd>=0&&snapshot);
    CHECK(access(snapshot.fileSystemRepresentation,F_OK)<0&&errno==ENOENT);
    CHECK(access(snapshot.path.stringByDeletingLastPathComponent.fileSystemRepresentation,F_OK)<0&&errno==ENOENT);
    if (![mode isEqual:@"relocate"]) {
        int output=open(exported.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL,0600);
        CHECK(output>=0);
        char bytes[8192];ssize_t count;
        while ((count=read(fd,bytes,sizeof(bytes)))>0) CHECK(write(output,bytes,count)==count);
        CHECK(count==0&&!close(output));
    }
    CHECK(!close(fd));[snapshot release];
    event("upload complete");return 0;
}
@interface Presenter : NSObject<NSFilePresenter>
@property(copy) NSURL *presentedItemURL;
@property(retain) NSOperationQueue *presentedItemOperationQueue;
@property NSUInteger saves,readers,writers,reacquired,changed,deleted,moved;
@property BOOL failSave,queueMatched;
@property(copy) NSString *remoteMode;
@end
@implementation Presenter
- (instancetype)init { if((self=[super init])){_presentedItemOperationQueue=[NSOperationQueue new];_presentedItemOperationQueue.maxConcurrentOperationCount=1;_queueMatched=YES;}return self; }
- (void)savePresentedItemChangesWithCompletionHandler:(void (^)(NSError *))completion {
    ++_saves;_queueMatched&=NSOperationQueue.currentQueue==_presentedItemOperationQueue;
    if (_remoteMode) { CHECK(_queueMatched); event("save"); }
    /* The completion deliberately happens after this presenter method returns. */
    [_presentedItemOperationQueue addOperationWithBlock:^{
        NSError *error=nil;
        if ([_remoteMode isEqual:@"reject"]) error=[NSError errorWithDomain:@"Mine.FilePresenter.Fixture" code:421 userInfo:nil];
        else if (_remoteMode) {
            NSFileCoordinator *owned=[[[NSFileCoordinator alloc]initWithFilePresenter:self]autorelease];
            [owned coordinateWritingItemAtURL:self.presentedItemURL options:0 error:&error byAccessor:^(NSURL *url) {
                writeFile(url,"presenter saved");
            }];
        } else if (_failSave) error=[NSError errorWithDomain:NSPOSIXErrorDomain code:EIO userInfo:nil];
        completion(error);
    }];
}
- (void)reacquire { ++_reacquired; if (_remoteMode) event("reacquired"); }
- (void)relinquishPresentedItemToReader:(void (^)(void (^)(void)))reader {
    ++_readers;_queueMatched&=NSOperationQueue.currentQueue==_presentedItemOperationQueue;
    if (_remoteMode) { CHECK(_queueMatched); event("reader"); }
    if ([_remoteMode isEqual:@"delay"])
        [_presentedItemOperationQueue addOperationWithBlock:^{
            NSString *gate=[self.presentedItemURL.path stringByAppendingPathExtension:@"grant"];
            while (access(gate.fileSystemRepresentation,F_OK)<0) usleep(5000);
            reader(^{[self reacquire];});
        }];
    else reader(^{[self reacquire];});
}
- (void)relinquishPresentedItemToWriter:(void (^)(void (^)(void)))writer {
    ++_writers;_queueMatched&=NSOperationQueue.currentQueue==_presentedItemOperationQueue;
    if (_remoteMode) { CHECK(_queueMatched); event("writer"); }
    writer(^{[self reacquire];});
}
- (void)presentedItemDidChange {
    ++_changed;_queueMatched&=NSOperationQueue.currentQueue==_presentedItemOperationQueue;
    if (_remoteMode) { CHECK(_queueMatched); event("changed"); }
}
- (void)accommodatePresentedItemDeletionWithCompletionHandler:(void (^)(NSError *))completion {
    ++_deleted;if (_remoteMode) event("delete");completion(nil);
}
- (void)presentedItemDidMoveToURL:(NSURL *)url {
    ++_moved;self.presentedItemURL=url;
    if (_remoteMode) [_presentedItemOperationQueue addOperationWithBlock:^{event("moved");}];
}
- (void)dealloc {[_presentedItemURL release];[_presentedItemOperationQueue release];[_remoteMode release];[super dealloc];}
@end
int main(int argc,char **argv) {@autoreleasepool {@try {
    if(argc>=5&&!strcmp(argv[1],"--upload")) return runUpload(argc,argv);
    if(argc>=4&&!strcmp(argv[1],"--hold")) {
        NSURL *url=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
        NSFileCoordinator *coordinator=[[[NSFileCoordinator alloc]initWithFilePresenter:nil]autorelease];
        NSError *error=nil;unsigned duration=argc>4?(unsigned)strtoul(argv[4],NULL,10):0;
        void (^access)(NSURL *)=^(NSURL *actual){CHECK([actual.path isEqual:url.path]);printf("begin %llu\n",nanoseconds());fflush(stdout);usleep(duration*1000);printf("end %llu\n",nanoseconds());fflush(stdout);};
        if(!strcmp(argv[3],"read")) [coordinator coordinateReadingItemAtURL:url options:NSFileCoordinatorReadingWithoutChanges error:&error byAccessor:access];
        else [coordinator coordinateWritingItemAtURL:url options:!strcmp(argv[3],"delete")?NSFileCoordinatorWritingForDeleting:0 error:&error byAccessor:access];
        CHECK(!error);return 0;
    }
    if(argc>=3&&!strcmp(argv[1],"--cancel")) {
        NSURL *url=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
        NSFileCoordinator *coordinator=[NSFileCoordinator new];NSOperationQueue *queue=[NSOperationQueue new];queue.maxConcurrentOperationCount=1;
        __block BOOL cancelled=NO,accessed=NO;
        [coordinator coordinateAccessWithIntents:@[[NSFileAccessIntent readingIntentWithURL:url options:0]] queue:queue byAccessor:^(NSError *error){cancelled=[error.domain isEqual:NSCocoaErrorDomain]&&error.code==3072;accessed=!error;}];
        [coordinator cancel];[queue waitUntilAllOperationsAreFinished];CHECK(cancelled&&!accessed);[queue release];[coordinator release];puts("cancellation: observed");return 0;
    }
    if(argc==4&&!strcmp(argv[1],"--present")) {
        Presenter *presenter=[Presenter new];
        presenter.presentedItemURL=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
        presenter.remoteMode=[NSString stringWithUTF8String:argv[3]];
        [NSFileCoordinator addFilePresenter:presenter];
        event("registered");
        char stop; read(STDIN_FILENO,&stop,1);
        [presenter.presentedItemOperationQueue waitUntilAllOperationsAreFinished];
        [NSFileCoordinator removeFilePresenter:presenter];[presenter release];return 0;
    }
    if(argc>=4&&!strcmp(argv[1],"--remote")) {
        NSURL *url=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
        NSFileCoordinator *coordinator=[[[NSFileCoordinator alloc]initWithFilePresenter:nil]autorelease];
        NSString *mode=[NSString stringWithUTF8String:argv[3]];
        __block BOOL ran=NO;NSError *error=nil;
        if ([mode isEqual:@"cancel"]) {
            NSOperationQueue *queue=[[[NSOperationQueue alloc]init]autorelease];
            __block BOOL cancelled=NO;
            [coordinator coordinateAccessWithIntents:@[[NSFileAccessIntent readingIntentWithURL:url options:NSFileCoordinatorReadingWithoutChanges]]
                                              queue:queue byAccessor:^(NSError *failure) {
                cancelled=[failure.domain isEqual:NSCocoaErrorDomain]&&failure.code==3072;
                ran=!failure;
            }];
            char trigger; CHECK(read(STDIN_FILENO,&trigger,1)==1);
            [coordinator cancel];[queue waitUntilAllOperationsAreFinished];
            CHECK(cancelled&&!ran);
        } else if ([mode isEqual:@"write"]||[mode isEqual:@"delete"]) {
            BOOL deleting=[mode isEqual:@"delete"];
            [coordinator coordinateWritingItemAtURL:url options:deleting?NSFileCoordinatorWritingForDeleting:0 error:&error byAccessor:^(NSURL *actual) {
                if (deleting) CHECK(!unlink(actual.fileSystemRepresentation));
                else writeFile(actual,"client wrote");
                ran=YES;
            }];
            CHECK(!error&&ran);
        } else if ([mode isEqual:@"move"]) {
            CHECK(argc==5);
            NSURL *destination=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[4]]];
            [coordinator coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForMoving
                                   writingItemAtURL:destination options:0 error:&error byAccessor:^(NSURL *source,NSURL *target) {
                [coordinator itemAtURL:source willMoveToURL:target];
                CHECK(!rename(source.fileSystemRepresentation,target.fileSystemRepresentation));
                [coordinator itemAtURL:source didMoveToURL:target];
                ran=YES;
            }];
            CHECK(!error&&ran);
        } else {
            [coordinator coordinateReadingItemAtURL:url options:0 error:&error byAccessor:^(NSURL *actual) {
                CHECK([actual.path isEqual:url.path]);
                if ([mode isEqual:@"read"]) {
                    NSData *bytes=[NSData dataWithContentsOfURL:actual];
                    CHECK([bytes isEqual:[@"presenter saved" dataUsingEncoding:NSUTF8StringEncoding]]);
                }
                ran=YES;
            }];
            if ([mode isEqual:@"reject"]) CHECK(!ran&&[error.domain isEqual:@"Mine.FilePresenter.Fixture"]&&error.code==421);
            else CHECK(!error&&ran);
        }
        event("client complete");return 0;
    }
    char folder[]="/tmp/mine-coordination-XXXXXX";CHECK(mkdtemp(folder));NSString *root=[NSString stringWithUTF8String:folder];
    NSURL *url=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"file"]];NSURL *other=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"second"]];writeFile(url,"old");writeFile(other,"other");
    Presenter *presenter=[Presenter new];presenter.presentedItemURL=url;[NSFileCoordinator addFilePresenter:presenter];CHECK([NSFileCoordinator.filePresenters containsObject:presenter]);
    NSFileCoordinator *coordinator=[NSFileCoordinator new];NSError *error=nil;__block NSUInteger accesses=0;
    [coordinator coordinateReadingItemAtURL:url options:0 error:&error byAccessor:^(NSURL *actual){CHECK(presenter.saves==1&&presenter.readers==1&&presenter.reacquired==0);CHECK([actual.path isEqual:url.path]);++accesses;}];
    CHECK(!error&&accesses==1&&presenter.reacquired==1);
    [coordinator coordinateReadingItemAtURL:url options:NSFileCoordinatorReadingWithoutChanges error:&error byAccessor:^(NSURL *actual){(void)actual;++accesses;}];CHECK(!error&&presenter.saves==1&&presenter.readers==2&&presenter.reacquired==2);
    presenter.failSave=YES;[coordinator coordinateReadingItemAtURL:url options:0 error:&error byAccessor:^(NSURL *actual){(void)actual;++accesses;}];CHECK(error.code==EIO&&accesses==2&&presenter.readers==2);presenter.failSave=NO;
    [coordinator coordinateWritingItemAtURL:url options:0 error:&error byAccessor:^(NSURL *actual){CHECK(presenter.writers==1);writeFile(actual,"changed");++accesses;}];[presenter.presentedItemOperationQueue waitUntilAllOperationsAreFinished];CHECK(!error&&accesses==3&&presenter.changed==1&&presenter.reacquired==3&&presenter.queueMatched);
    NSFileCoordinator *owned=[[NSFileCoordinator alloc]initWithFilePresenter:presenter];[owned coordinateReadingItemAtURL:url options:0 error:&error byAccessor:^(NSURL *actual){(void)actual;++accesses;}];CHECK(!error&&presenter.saves==2&&presenter.readers==2);[owned release];
    [coordinator coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForReplacing error:&error byAccessor:^(NSURL *actual){writeFile(actual,"replaced");++accesses;}];CHECK(!error&&presenter.deleted==1);
    [presenter.presentedItemOperationQueue waitUntilAllOperationsAreFinished];
    [NSFileCoordinator removeFilePresenter:presenter];CHECK(![NSFileCoordinator.filePresenters containsObject:presenter]);
    /* Prepared exact-file batches allow nested operations from another thread/queue. */
    NSOperationQueue *worker=[NSOperationQueue new];worker.maxConcurrentOperationCount=1;__block BOOL nested=NO;
    [coordinator prepareForReadingItemsAtURLs:@[url] options:0 writingItemsAtURLs:@[other] options:0 error:&error byAccessor:^(void (^completion)(void)){
        [worker addOperationWithBlock:^{NSError *failure=nil;[coordinator coordinateReadingItemAtURL:url options:NSFileCoordinatorReadingWithoutChanges error:&failure byAccessor:^(NSURL *actual){(void)actual;nested=YES;}];CHECK(!failure);[coordinator coordinateWritingItemAtURL:other options:0 error:&failure byAccessor:^(NSURL *actual){writeFile(actual,"batch");}];CHECK(!failure);completion();}];
    }];CHECK(!error&&nested);[worker waitUntilAllOperationsAreFinished];
    NSFileAccessIntent *read=[NSFileAccessIntent readingIntentWithURL:url options:NSFileCoordinatorReadingWithoutChanges];NSFileAccessIntent *write=[NSFileAccessIntent writingIntentWithURL:other options:0];__block BOOL asynchronous=NO;
    [coordinator coordinateAccessWithIntents:@[write,read] queue:worker byAccessor:^(NSError *failure){CHECK(!failure&&NSOperationQueue.currentQueue==worker);writeFile(write.URL,"async");asynchronous=YES;}];[worker waitUntilAllOperationsAreFinished];CHECK(asynchronous);
    /* Resolving a symlink changes the actual URL supplied to the accessor. */
    NSURL *link=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"link"]];CHECK(!symlink("file",link.fileSystemRepresentation));__block BOOL resolved=NO;
    [coordinator coordinateReadingItemAtURL:link options:NSFileCoordinatorReadingWithoutChanges|NSFileCoordinatorReadingResolvesSymbolicLink error:&error byAccessor:^(NSURL *actual){resolved=[actual.path isEqual:url.path];}];CHECK(!error&&resolved);
    __block NSURL *discarded=nil;
    @try {
        [coordinator coordinateReadingItemAtURL:url options:NSFileCoordinatorReadingForUploading error:&error byAccessor:^(NSURL *actual){
            discarded=[actual retain];CHECK(![actual.path isEqual:url.path]&&!access(actual.fileSystemRepresentation,F_OK));
            [[NSException exceptionWithName:@"UploadAccessor" reason:@"discard snapshot" userInfo:nil]raise];
        }];
    } @catch(NSException *exception) { CHECK([exception.name isEqual:@"UploadAccessor"]); }
    CHECK(discarded&&access(discarded.fileSystemRepresentation,F_OK)<0&&errno==ENOENT);
    [discarded release];
    BOOL badBlock=NO;@try{[coordinator coordinateReadingItemAtURL:url options:0 error:&error byAccessor:nil];}@catch(NSException *exception){badBlock=[exception.name isEqual:NSInvalidArgumentException];}CHECK(badBlock);
    /* An accessor exception still releases the file lock. */
    @try{[coordinator coordinateWritingItemAtURL:other options:0 error:&error byAccessor:^(NSURL *actual){(void)actual;[[NSException exceptionWithName:@"Accessor" reason:@"release lock" userInfo:nil]raise]; }];}@catch(NSException *exception){CHECK([exception.name isEqual:@"Accessor"]);}
    [coordinator coordinateWritingItemAtURL:other options:0 error:&error byAccessor:^(NSURL *actual){writeFile(actual,"after");}];CHECK(!error);
    NSURL *moved=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"renamed"]];[NSFileCoordinator addFilePresenter:presenter];
    [coordinator coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForMoving writingItemAtURL:moved options:0 error:&error byAccessor:^(NSURL *source,NSURL *destination){[coordinator itemAtURL:source willMoveToURL:destination];CHECK(!rename(source.fileSystemRepresentation,destination.fileSystemRepresentation));[coordinator itemAtURL:source didMoveToURL:destination];}];[presenter.presentedItemOperationQueue waitUntilAllOperationsAreFinished];CHECK(!error&&presenter.moved==1&&[presenter.presentedItemURL.path isEqual:moved.path]);
    [NSFileCoordinator removeFilePresenter:presenter];[presenter release];[worker release];[coordinator release];
    CHECK(!unlink(link.fileSystemRepresentation));CHECK(!unlink(moved.fileSystemRepresentation));CHECK(!unlink(other.fileSystemRepresentation));CHECK(!rmdir(folder));
    puts("file-coordination: callbacks, locks, batch, intent, cancellation boundaries ok");
} @catch(NSException *exception){fprintf(stderr,"exception: %s: %s\n",exception.name.UTF8String,exception.reason.UTF8String);return 2;}return 0;}}
