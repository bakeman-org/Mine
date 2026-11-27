/* SPDX-License-Identifier: MIT -- item ownership and real destination-triggered promise I/O. */
#import <AppKit/AppKit.h>
#import <AppKit/NSTouchBar.h>
#import <AppKit/NSFilePromiseProvider.h>
#import <AppKit/NSFilePromiseReceiver.h>
#import <AppKit/NSHelpManager.h>
#include <unistd.h>
#include <stdatomic.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
static unsigned checks;
#define REQUIRE(...) do{++checks;if(!(__VA_ARGS__)){fprintf(stderr,"model:%d %s\n",__LINE__,#__VA_ARGS__);return 1;}}while(0)
@interface Fixture:NSObject<NSTouchBarDelegate,NSFilePromiseProviderDelegate>
@property NSUInteger lookups,writes;
@property(retain) NSOperationQueue *queue;
@end
@implementation Fixture
- (NSTouchBarItem *)touchBar:(NSTouchBar *)bar makeItemForIdentifier:(NSString *)identifier {
    (void)bar;++_lookups;
    return [[[NSCustomTouchBarItem alloc]initWithIdentifier:identifier]autorelease];
}
- (NSString *)filePromiseProvider:(NSFilePromiseProvider *)provider fileNameForType:(NSString *)type{(void)provider;(void)type;return @"promised.txt";}
- (NSOperationQueue *)operationQueueForFilePromiseProvider:(NSFilePromiseProvider *)provider{(void)provider;return self.queue;}
- (void)filePromiseProvider:(NSFilePromiseProvider *)provider writePromiseToURL:(NSURL *)url completionHandler:(void (^)(NSError *))done {
    (void)provider;++_writes;
    if(NSOperationQueue.currentQueue!=self.queue){done([NSError errorWithDomain:NSPOSIXErrorDomain code:EINVAL userInfo:nil]);return;}
    NSError *error=nil;BOOL ok=[@"actual Unicode 字幕" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:&error];
    done(ok?nil:error);
}
- (void)dealloc{[_queue release];[super dealloc];}
@end
int main(void){@autoreleasepool{@try{
    Fixture *fixture=[Fixture new];fixture.queue=[[[NSOperationQueue alloc]init]autorelease];fixture.queue.maxConcurrentOperationCount=1;
    NSTouchBar *bar=[NSTouchBar new];bar.delegate=fixture;
    NSCustomTouchBarItem *item=[[[NSCustomTouchBarItem alloc]initWithIdentifier:@"template"]autorelease];
    NSView *view=[[[NSView alloc]initWithFrame:NSMakeRect(0,0,40,24)]autorelease];item.view=view;
    REQUIRE(item.view==view && !item.viewController);
    NSViewController *controller=[[[NSViewController alloc]init]autorelease];controller.view=view;item.viewController=controller;
    REQUIRE(item.viewController==controller && item.view==view);item.view=view;REQUIRE(!item.viewController);
    bar.templateItems=[NSSet setWithObject:item];bar.defaultItemIdentifiers=@[@"template",@"dynamic",NSTouchBarItemIdentifierFlexibleSpace];
    REQUIRE([bar itemForIdentifier:@"template"]==item && fixture.lookups==0);
    id dynamic=[bar itemForIdentifier:@"dynamic"];REQUIRE(dynamic==[bar itemForIdentifier:@"dynamic"]&&fixture.lookups==1);
    REQUIRE(bar.itemIdentifiers.count==3 && !bar.isVisible);
    NSHelpManager *help=NSHelpManager.sharedHelpManager;
    [help setContextHelp:[[[NSAttributedString alloc]initWithString:@"Context 字幕"]autorelease]forObject:item];
    REQUIRE([[[help contextHelpForObject:item]string]isEqual:@"Context 字幕"]);[help removeContextHelpForObject:item];REQUIRE(![help contextHelpForObject:item]);
    [NSHelpManager setContextHelpModeActive:YES];REQUIRE(NSHelpManager.isContextHelpModeActive);[NSHelpManager setContextHelpModeActive:NO];
    NSPasteboard *board=[NSPasteboard pasteboardWithUniqueName];[board clearContents];
    NSURL *file=[NSURL fileURLWithPath:@"/tmp/字幕.txt"],*web=[NSURL URLWithString:@"https://example.org/path?q=1"];
    REQUIRE([board writeObjects:@[file,web,@"literal text"]]);
    REQUIRE([board readObjectsForClasses:@[NSURL.class]options:nil].count==2);
    REQUIRE([[board readObjectsForClasses:@[NSURL.class]options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}]isEqual:@[file]]);
    REQUIRE([[board readObjectsForClasses:@[NSURL.class]options:@{NSPasteboardURLReadingContentsConformToTypesKey:@[@"public.text"]}]isEqual:@[file]]);
    REQUIRE([[board readObjectsForClasses:@[NSString.class]options:nil]isEqual:@[@"literal text"]]);[board clearContents];
    NSFilePromiseProvider *provider=[[NSFilePromiseProvider alloc]initWithFileType:@"public.plain-text" delegate:fixture];
    REQUIRE([board writeObjects:@[provider]]&&fixture.writes==0);[provider release];
    NSArray *receivers=[board readObjectsForClasses:@[NSFilePromiseReceiver.class]options:nil];
    REQUIRE(receivers.count==1);NSFilePromiseReceiver *receiver=receivers[0];
    REQUIRE(receiver.fileNames.count==0 && [receiver.fileTypes isEqual:@[@"public.plain-text"]]);
    [board clearContents]; // The accepted receiver now keeps its actual writer alive.
    char folder[]="/tmp/mine-file-promise-XXXXXX";REQUIRE(mkdtemp(folder)!=NULL);
    NSURL *destination=[NSURL fileURLWithPath:[NSString stringWithUTF8String:folder]isDirectory:YES];
    NSOperationQueue *reader=[NSOperationQueue new];reader.maxConcurrentOperationCount=1;
    __block _Atomic int done=0;__block BOOL success=NO,queueCorrect=NO;
    [receiver receivePromisedFilesAtDestination:destination options:@{} operationQueue:reader reader:^(NSURL *url,NSError *error){
        NSString *text=[NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL];
        success=!error&&[text isEqual:@"actual Unicode 字幕"];queueCorrect=NSOperationQueue.currentQueue==reader;atomic_store(&done,1);
    }];
    for(unsigned i=0;i<10000&&!atomic_load(&done);++i)usleep(1000);
    REQUIRE(atomic_load(&done)&&success&&queueCorrect&&fixture.writes==1);
    REQUIRE([receiver.fileNames isEqual:@[@"promised.txt"]]);
    BOOL rejected=NO;@try{[receiver receivePromisedFilesAtDestination:destination options:nil operationQueue:reader reader:^(NSURL *url,NSError *error){(void)url;(void)error;}];}
    @catch(NSException *exception){rejected=[exception.name isEqual:NSInvalidArgumentException];}REQUIRE(rejected);
    [board clearContents];provider=[[NSFilePromiseProvider alloc]initWithFileType:@"public.plain-text" delegate:fixture];
    REQUIRE([board writeObjects:@[provider]]);[provider release];receivers=[board readObjectsForClasses:@[NSFilePromiseReceiver.class]options:nil];
    REQUIRE(receivers.count==1);atomic_store(&done,0);__block BOOL collision=NO;
    [receivers[0] receivePromisedFilesAtDestination:destination options:nil operationQueue:reader reader:^(NSURL *url,NSError *error){
        (void)url;collision=[error.domain isEqual:NSPOSIXErrorDomain]&&error.code==EEXIST;atomic_store(&done,1);
    }];
    for(unsigned i=0;i<10000&&!atomic_load(&done);++i)usleep(1000);
    REQUIRE(atomic_load(&done)&&collision&&fixture.writes==1);[board clearContents];
    REQUIRE([NSFileManager.defaultManager removeItemAtURL:destination error:NULL]);
    [fixture.queue waitUntilAllOperationsAreFinished];[reader waitUntilAllOperationsAreFinished];
    [reader release];[board releaseGlobally];[bar release];[fixture release];
    printf("appkit-editor-model:%u checks typed items/cached delegates/context-help/real queued Unicode file-promise write/read\n",checks);return 0;
}@catch(NSException *exception){fprintf(stderr,"%s: %s\n",exception.name.UTF8String,exception.reason.UTF8String);return 2;}}}
