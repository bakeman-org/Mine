/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineURLTransfer.h"
#import <Foundation/Foundation.h>
#import <Foundation/NSURLDownload.h>
#include <Block.h>
#include <dispatch/dispatch.h>
#include <mine/http_abi.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
static NSError *downloadError(NSInteger code,NSURL *url,NSString *message) {
    return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:@{
        NSURLErrorFailingURLErrorKey:url ?: (id)NSNull.null,
        NSLocalizedDescriptionKey:message ?: @"Download failed"}];
}
@interface NSURLDownload () <MineURLTransferClient>
@end
@implementation NSURLDownload {
    NSURLRequest *_request;
    id<NSURLDownloadDelegate> _delegate;
    NSThread *_thread;
    NSString *_destination,*_created;
    NSError *_writeError;
    uintptr_t _transport;
    int _fd;
    BOOL _overwrite,_cancelled,_finished;
}
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id<NSURLDownloadDelegate>)delegate {
    if(!request){[self release];return nil;}
    if((self=[super init])){
        _request=[request copy];_delegate=[delegate retain];_thread=[NSThread.currentThread retain];
        _deletesFileUponFailure=YES;_fd=-1;
        [NSRunLoop.currentRunLoop performInModes:@[NSDefaultRunLoopMode] block:^{[self mineBegin];}];
    }
    return self;
}
- (NSURLRequest *)request { return _request; }
+ (BOOL)canResumeDownloadDecodedWithEncodingMIMEType:(NSString *)type { return NO; }
- (NSData *)resumeData { return nil; }
- (void)setDestination:(NSString *)path allowOverwrite:(BOOL)overwrite {
    if(!path.length)mineRaise(NSInvalidArgumentException,@"Download destination is empty");
    if(_destination || _finished || _cancelled)return;
    _destination=[path copy];_overwrite=overwrite;
}
- (BOOL)mineCancelled { @synchronized(self){return _cancelled;} }
- (void)mineInvoke:(void (^)(void))block {
    id held=[_delegate retain];
    @try { block(); } @finally { [held release]; }
}
- (void)mineOnOwner:(void (^)(void))block {
    if(NSThread.currentThread==_thread){[self mineInvoke:block];return;}
    id work=Block_copy(block);
    @try { [self performSelector:@selector(mineInvoke:) onThread:_thread withObject:work waitUntilDone:YES modes:@[NSDefaultRunLoopMode]]; }
    @finally { Block_release(work); }
}
- (void)mineBegin {
    if([self mineCancelled]){_finished=YES;return;}
    [self mineInvoke:^{if([_delegate respondsToSelector:@selector(downloadDidBegin:)])[_delegate downloadDidBegin:self];}];
    if([self mineCancelled]){_finished=YES;return;}
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
        @autoreleasepool { [self mineExecute]; }
    });
}
- (NSURLRequest *)mineWillSendRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)response {
    __block NSURLRequest *chosen=nil;
    [self mineOnOwner:^{
        if([self mineCancelled])return;
        chosen=[([_delegate respondsToSelector:@selector(download:willSendRequest:redirectResponse:)]
            ? [_delegate download:self willSendRequest:request redirectResponse:response] : request) copy];
        if(!chosen)[self cancel];
    }];
    return [chosen autorelease];
}
- (BOOL)mineReceiveResponse:(NSURLResponse *)response {
    [self mineOnOwner:^{
        if([self mineCancelled])return;
        if([_delegate respondsToSelector:@selector(download:didReceiveResponse:)])[_delegate download:self didReceiveResponse:response];
        if([self mineCancelled])return;
        if(!_destination && [_delegate respondsToSelector:@selector(download:decideDestinationWithSuggestedFilename:)])
            [_delegate download:self decideDestinationWithSuggestedFilename:response.suggestedFilename];
        if([self mineCancelled])return;
        if(!_destination){_writeError=[downloadError(NSURLErrorCannotCreateFile,_request.URL,@"No destination was selected") retain];return;}
        NSString *path=_destination;
        for(NSUInteger n=0;;++n){
            if(n){
                NSString *stem=_destination.stringByDeletingPathExtension,*extension=_destination.pathExtension;
                path=[stem stringByAppendingFormat:@"-%lu",n];if(extension.length)path=[path stringByAppendingPathExtension:extension];
            }
            _fd=open(path.fileSystemRepresentation,O_WRONLY|O_CREAT|O_CLOEXEC|(_overwrite ? O_TRUNC : O_EXCL),0666);
            if(_fd>=0 || _overwrite || errno!=EEXIST)break;
        }
        if(_fd<0){_writeError=[downloadError(NSURLErrorCannotCreateFile,_request.URL,@"Could not create the destination file") retain];return;}
        _created=[path copy];
        if([_delegate respondsToSelector:@selector(download:didCreateDestination:)])[_delegate download:self didCreateDestination:_created];
    }];
    return ![self mineCancelled] && !_writeError;
}
- (BOOL)mineReceiveBytes:(const void *)bytes length:(NSUInteger)length {
    if([self mineCancelled] || _fd<0)return NO;
    NSUInteger done=0;
    while(done<length){
        ssize_t n=write(_fd,(const char *)bytes+done,length-done);
        if(n<0 && errno==EINTR)continue;
        if(n<=0){_writeError=[downloadError(NSURLErrorCannotWriteToFile,_request.URL,@"Could not write downloaded data") retain];return NO;}
        done+=n;
    }
    [self mineOnOwner:^{
        if(![self mineCancelled] && [_delegate respondsToSelector:@selector(download:didReceiveDataOfLength:)])
            [_delegate download:self didReceiveDataOfLength:length];
    }];
    return ![self mineCancelled];
}
- (void)mineExecute {
    NSError *error=nil;NSURLResponse *response=nil;
    uintptr_t handle=mine_http_create();
    @synchronized(self){_transport=handle;if(_cancelled)mine_http_cancel(handle);}
    @try {
        if(![self mineCancelled])mineURLTransfer(_request,NSURLSessionConfiguration.defaultSessionConfiguration,handle,self,&response,&error);
    } @catch(NSException *exception) {
        error=downloadError(NSURLErrorUnknown,_request.URL,exception.reason);
    } @finally {
        if(_fd>=0 && close(_fd) && !error)error=downloadError(NSURLErrorCannotWriteToFile,_request.URL,@"Could not close the download file");
        _fd=-1;@synchronized(self){_transport=0;}mine_http_destroy(handle);
    }
    if(_writeError)error=_writeError;
    [self mineOnOwner:^{
        _finished=YES;
        @try {
            if([self mineCancelled])return;
            if(error){
                if(_deletesFileUponFailure && _created)unlink(_created.fileSystemRepresentation);
                if([_delegate respondsToSelector:@selector(download:didFailWithError:)])[_delegate download:self didFailWithError:error];
            } else if([_delegate respondsToSelector:@selector(downloadDidFinish:)])[_delegate downloadDidFinish:self];
        } @finally { [_delegate release];_delegate=nil; }
    }];
}
- (void)cancel {
    @synchronized(self){if(_finished || _cancelled)return;_cancelled=YES;mine_http_cancel(_transport);}
    if(_deletesFileUponFailure && _created)unlink(_created.fileSystemRepresentation);
    [_delegate release];_delegate=nil;
}
- (void)dealloc {
    [_request release];[_delegate release];[_thread release];[_destination release];[_created release];[_writeError release];[super dealloc];
}
@end
