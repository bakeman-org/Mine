/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <string.h>
static void spin(int (^ready)(void)) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:4];
    while(!ready() && deadline.timeIntervalSinceNow>0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
    CHECK(ready());
}
static NSURL *url(NSString *base,NSString *path) { return [NSURL URLWithString:[base stringByAppendingString:path]]; }
static NSData *get(NSURL *location) {
    NSError *error=nil;
    NSData *data=[NSURLConnection sendSynchronousRequest:[NSURLRequest requestWithURL:location] returningResponse:NULL error:&error];
    CHECK(data && !error);return data;
}
@interface DownloadObserver : NSObject <NSURLDownloadDelegate>
@property(retain) NSThread *owner;
@property(copy) NSString *directory,*created,*suggested;
@property(retain) NSURL *ack;
@property(retain) NSError *error;
@property NSUInteger callbacks,begins,requests,redirects,responses,chunks,bytes,finishes,failures;
@property BOOL cancelOnData;
@end
@implementation DownloadObserver
- (instancetype)init { if((self=[super init]))self.owner=NSThread.currentThread;return self; }
- (void)check { CHECK(NSThread.currentThread==_owner);++_callbacks;CHECK(!_finishes && !_failures); }
- (void)downloadDidBegin:(NSURLDownload *)download { [self check];++_begins; }
- (NSURLRequest *)download:(NSURLDownload *)download willSendRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)response {
    [self check];CHECK(_begins==1);++_requests;if(response)++_redirects;return request;
}
- (void)download:(NSURLDownload *)download didReceiveResponse:(NSURLResponse *)response {
    [self check];CHECK(_requests && !_responses);++_responses;
}
- (void)download:(NSURLDownload *)download decideDestinationWithSuggestedFilename:(NSString *)filename {
    [self check];self.suggested=filename;
    [download setDestination:[_directory stringByAppendingPathComponent:filename] allowOverwrite:NO];
}
- (void)download:(NSURLDownload *)download didCreateDestination:(NSString *)path {
    [self check];CHECK(_responses==1 && !_created);self.created=path;
    CHECK([NSFileManager.defaultManager fileExistsAtPath:path]);
}
- (void)download:(NSURLDownload *)download didReceiveDataOfLength:(NSUInteger)length {
    [self check];CHECK(_created && length);++_chunks;_bytes+=length;
    if(_ack && _chunks==1)CHECK([get(_ack) isEqual:[@"ack" dataUsingEncoding:NSUTF8StringEncoding]]);
    if(_cancelOnData)[download cancel];
}
- (void)downloadDidFinish:(NSURLDownload *)download { [self check];++_finishes; }
- (void)download:(NSURLDownload *)download didFailWithError:(NSError *)error { [self check];++_failures;self.error=error; }
- (void)dealloc { [_owner release];[_directory release];[_created release];[_suggested release];[_ack release];[_error release];[super dealloc]; }
@end
static DownloadObserver *observer(NSString *directory) {
    DownloadObserver *value=[[[DownloadObserver alloc] init] autorelease];value.directory=directory;return value;
}
static NSURLDownload *start(NSURL *location,DownloadObserver *delegate) {
    return [[NSURLDownload alloc] initWithRequest:[NSURLRequest requestWithURL:location] delegate:delegate];
}
static void await(DownloadObserver *value) { spin(^{return value.finishes || value.failures;}); }
static void retired(NSURLDownload **reference) {
    __weak NSURLDownload *weak=*reference;
    [*reference release];*reference=nil;
    // Weak loads are autoreleased; bound their lifetime so the observation cannot retain the worker.
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:4];BOOL alive;
    do {
        @autoreleasepool {
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
            alive=weak!=nil;
        }
    }while(alive && deadline.timeIntervalSinceNow>0);
    CHECK(!alive);
}
static void local(NSString *root) {
    NSString *source=[root stringByAppendingPathComponent:@"source.bin"],*destination=[root stringByAppendingPathComponent:@"out.bin"];
    NSMutableData *pattern=[NSMutableData dataWithLength:131072];
    for(NSUInteger n=0;n<pattern.length;++n)((unsigned char *)pattern.mutableBytes)[n]=n%256;
    CHECK([pattern writeToFile:source atomically:YES]);
    CHECK([[@"keep" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:destination atomically:YES]);
    DownloadObserver *delegate=observer(root);
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[NSURL fileURLWithPath:source]];
    NSURLDownload *download=[[NSURLDownload alloc] initWithRequest:request delegate:delegate];
    request.URL=[NSURL fileURLWithPath:@"/nonexistent/mutated"];
    CHECK([download.request.URL.path isEqual:source] && download.deletesFileUponFailure && !download.resumeData);
    [download setDestination:destination allowOverwrite:NO];
    [download setDestination:@"/nonexistent/ignored" allowOverwrite:YES];
    await(delegate);
    CHECK(delegate.finishes==1 && !delegate.failures && delegate.bytes==pattern.length && delegate.chunks>1);
    CHECK(!delegate.suggested && ![delegate.created isEqual:destination]);
    CHECK([[NSData dataWithContentsOfFile:destination] isEqual:[@"keep" dataUsingEncoding:NSUTF8StringEncoding]]);
    CHECK([[NSData dataWithContentsOfFile:delegate.created] isEqual:pattern]);retired(&download);

    delegate=observer(root);download=start([NSURL fileURLWithPath:source],delegate);
    [download setDestination:destination allowOverwrite:YES];await(delegate);
    CHECK(delegate.finishes==1 && [delegate.created isEqual:destination] && [[NSData dataWithContentsOfFile:destination] isEqual:pattern]);
    retired(&download);

    delegate=observer(root);download=start([NSURL fileURLWithPath:source],delegate);
    [download setDestination:[root stringByAppendingPathComponent:@"missing/out"] allowOverwrite:NO];await(delegate);
    CHECK(delegate.failures==1 && delegate.error.code==NSURLErrorCannotCreateFile && !delegate.created && !delegate.chunks);retired(&download);

    delegate=observer(root);download=start([NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"missing"]],delegate);
    await(delegate);CHECK(delegate.failures==1 && delegate.error.code==NSURLErrorFileDoesNotExist);retired(&download);

    delegate=observer(root);download=start([NSURL fileURLWithPath:source],delegate);[download cancel];retired(&download);
    CHECK(!delegate.callbacks);
    for(int keep=0;keep<2;++keep){
        delegate=observer(root);delegate.cancelOnData=YES;download=start([NSURL fileURLWithPath:source],delegate);
        download.deletesFileUponFailure=!keep;
        [download setDestination:[root stringByAppendingPathComponent:keep ? @"kept.bin" : @"deleted.bin"] allowOverwrite:YES];
        spin(^{return delegate.chunks>0;});retired(&download);
        CHECK(!delegate.finishes && !delegate.failures && delegate.chunks==1);
        CHECK([NSFileManager.defaultManager fileExistsAtPath:delegate.created]==(BOOL)keep);
        if(keep)CHECK([NSData dataWithContentsOfFile:delegate.created].length==delegate.bytes);
    }
}
static void network(NSString *base,NSString *tls,NSString *ca,NSString *root) {
    DownloadObserver *delegate=observer(root);delegate.ack=url(base,@"/legacy-ack");
    NSURLDownload *download=start(url(base,@"/legacy-start"),delegate);await(delegate);
    CHECK(delegate.finishes==1 && !delegate.failures && delegate.redirects==1 && delegate.requests==2 && delegate.responses==1);
    CHECK([delegate.suggested isEqual:@"update.bin"] && delegate.bytes==131072 && delegate.chunks>1);
    NSData *data=[NSData dataWithContentsOfFile:delegate.created];CHECK(data.length==131072);
    for(NSUInteger i=0;i<data.length;++i)CHECK(((unsigned char *)data.bytes)[i]==i%256);
    retired(&download);
    for(int keep=0;keep<2;++keep){
        delegate=observer(root);download=start(url(base,@"/legacy-short"),delegate);download.deletesFileUponFailure=!keep;await(delegate);
        CHECK(delegate.failures==1 && !delegate.finishes && delegate.chunks>0 && [delegate.error.domain isEqual:NSURLErrorDomain]);
        CHECK([NSFileManager.defaultManager fileExistsAtPath:delegate.created]==(BOOL)keep);retired(&download);
    }
    CHECK(!unsetenv("SSL_CERT_FILE"));
    delegate=observer(root);download=start(url(tls,@"/secure"),delegate);await(delegate);
    CHECK(delegate.failures==1 && delegate.error.code==NSURLErrorServerCertificateUntrusted && !delegate.created);retired(&download);
    CHECK(!setenv("SSL_CERT_FILE",ca.UTF8String,1));
    delegate=observer(root);download=start(url(tls,@"/secure"),delegate);await(delegate);
    CHECK(delegate.finishes==1 && [[NSData dataWithContentsOfFile:delegate.created] isEqual:[@"authenticated" dataUsingEncoding:NSUTF8StringEncoding]]);retired(&download);

    delegate=observer(root);download=start(url(base,@"/slow"),delegate);
    spin(^{return delegate.requests>0;});
    CHECK([get(url(base,@"/seen")) isEqual:[@"yes" dataUsingEncoding:NSUTF8StringEncoding]]);
    [download cancel];retired(&download);CHECK(!delegate.finishes && !delegate.failures && !delegate.created);
}
int main(int argc,char **argv) {
    char temp[]="/tmp/mine-download-XXXXXX";CHECK(mkdtemp(temp) && !setenv("XDG_DATA_HOME",temp,1));
    @autoreleasepool {
        NSString *root=[NSString stringWithUTF8String:temp];
        @try {
            if(argc==5){
                network([NSString stringWithUTF8String:argv[1]],[NSString stringWithUTF8String:argv[2]],
                    [NSString stringWithUTF8String:argv[3]],root);
                puts("download:HTTP streaming redirect cookies TLS failure cleanup and in-flight cancellation");
            }else{local(root);puts("download:owner-thread file lifecycle destination and cancellation");}
        } @finally { [NSFileManager.defaultManager removeItemAtPath:root error:NULL]; }
    }
    return 0;
}
