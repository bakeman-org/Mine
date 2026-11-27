/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>

static NSString *const probeMode = @"MinePublishProbe";

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "%s\n", message);
        exit(1);
    }
}

@interface PublishObserver : NSObject <NSNetServiceDelegate> {
@public
    unsigned willPublish, published, stopped;
    NSInteger error;
}
@end

@implementation PublishObserver
- (void)netServiceWillPublish:(NSNetService *)service {
    check(NSThread.isMainThread && !willPublish && !published && !error, "unexpected will-publish callback");
    ++willPublish;
}
- (void)netServiceDidPublish:(NSNetService *)service {
    check(NSThread.isMainThread && willPublish == 1 && !published && !error, "unexpected did-publish callback");
    ++published;
}
- (void)netService:(NSNetService *)service didNotPublish:(NSDictionary *)details {
    check(NSThread.isMainThread && !error, "unexpected publication error callback");
    error = [details[NSNetServicesErrorCode] integerValue];
}
- (void)netServiceDidStop:(NSNetService *)service {
    check(NSThread.isMainThread && !stopped, "unexpected stop callback");
    ++stopped;
}
@end

static NSNetService *newService(NSString *name, NSInteger port, PublishObserver *delegate) {
    NSNetService *service = [[NSNetService alloc] initWithDomain:@""
                                                           type:@"_minepub._tcp."
                                                           name:name port:port];
    service.delegate = delegate;
    [service removeFromRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
    [service scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:probeMode];
    return service;
}

static void waitFor(int (^predicate)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:8];
    while (!predicate() && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:probeMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    check(predicate(), "timed out waiting for Bonjour callback");
}

static NSData *record(const char *value, NSUInteger length) {
    NSData *bytes = [NSData dataWithBytes:value length:length];
    return [NSNetService dataFromTXTRecordDictionary:@{@"state":bytes}];
}

static void announce(const char *message) {
    puts(message);
    fflush(stdout);
}

@interface DomainObserver : NSObject <NSNetServiceBrowserDelegate> {
@public
    NSNetServiceBrowser *browse, *registration;
    NSMutableSet *browsable, *registrable;
    NSUInteger started, stopped, removed, busy;
}
@end

@implementation DomainObserver
- (instancetype)init {
    if ((self = [super init])) {
        browsable = [NSMutableSet new];
        registrable = [NSMutableSet new];
    }
    return self;
}
- (void)netServiceBrowserWillSearch:(NSNetServiceBrowser *)browser {
    check(NSThread.isMainThread, "domain readiness was not delivered on the scheduled loop");
    ++started;
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didFindDomain:(NSString *)domain moreComing:(BOOL)more {
    check(NSThread.isMainThread && started && [domain hasSuffix:@"."], "invalid domain callback");
    NSMutableSet *results = browser == browse ? browsable : registrable;
    check(![results containsObject:domain], "duplicate domain callback");
    check(![domain isEqual:browser == browse ? @"register-live.local." : @"browse-live.local."],
          "browsing and registration domains were mixed");
    [results addObject:domain];
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didRemoveDomain:(NSString *)domain moreComing:(BOOL)more {
    check(NSThread.isMainThread && [domain isEqual:browser == browse ? @"browse-live.local." : @"register-live.local."],
          "unexpected domain removal");
    NSMutableSet *results = browser == browse ? browsable : registrable;
    check([results containsObject:domain], "domain removed twice");
    [results removeObject:domain];
    ++removed;
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didNotSearch:(NSDictionary *)error {
    check(NSThread.isMainThread && [error[NSNetServicesErrorCode] integerValue] == NSNetServicesActivityInProgress,
          "unexpected domain search failure");
    ++busy;
}
- (void)netServiceBrowserDidStopSearch:(NSNetServiceBrowser *)browser {
    check(NSThread.isMainThread, "domain stop was not delivered on the scheduled loop");
    ++stopped;
}
- (void)dealloc {
    [browsable release];
    [registrable release];
    [super dealloc];
}
@end

static void checkDomains(void) {
    DomainObserver *observer = [DomainObserver new];
    observer->browse = [NSNetServiceBrowser new];
    observer->registration = [NSNetServiceBrowser new];
    for (NSNetServiceBrowser *browser in @[observer->browse, observer->registration]) {
        browser.delegate = observer;
        [browser removeFromRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
        [browser scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:probeMode];
    }
    [observer->browse searchForBrowsableDomains];
    [observer->browse searchForRegistrationDomains];
    [observer->registration searchForRegistrationDomains];
    waitFor(^{
        return observer->busy == 1 && observer->started == 2 &&
            [observer->browsable containsObject:@"local."] &&
            [observer->browsable containsObject:@"configured.test."] &&
            [observer->registrable containsObject:@"local."];
    });
    check(![observer->registrable containsObject:@"configured.test."], "browse configuration leaked into registration");
    announce("DOMAINS_READY");
    waitFor(^{
        return [observer->browsable containsObject:@"browse-live.local."] &&
            [observer->registrable containsObject:@"register-live.local."];
    });
    announce("DOMAINS_FOUND");
    waitFor(^{ return observer->removed == 2; });
    [observer->browse stop];
    [observer->registration stop];
    waitFor(^{ return observer->stopped == 2; });
    [observer->browse release];
    [observer->registration release];
    [observer release];
    announce("DOMAINS_REMOVED");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        check(argc == 2, "expected service name");
        checkDomains();
        NSString *name = [NSString stringWithUTF8String:argv[1]];
        PublishObserver *first = [PublishObserver new];
        NSNetService *primary = newService(name, 18231, first);
        NSData *initial = record("initial", 7);
        check([primary setTXTRecordData:initial], "could not set initial TXT");
        const unsigned char malformed[] = {3, 'a'};
        check(![primary setTXTRecordData:[NSData dataWithBytes:malformed length:sizeof(malformed)]] &&
              [primary.TXTRecordData isEqual:initial], "malformed TXT replaced the current record");
        [primary publish];
        waitFor(^{ return first->published || first->error; });
        check(first->published && [primary.name isEqual:name] &&
              [primary.domain isEqual:@"local."] && primary.port == 18231, "initial publication failed");

        PublishObserver *strictObserver = [PublishObserver new];
        NSNetService *strict = newService(name, 18232, strictObserver);
        [strict publishWithOptions:NSNetServiceNoAutoRename];
        waitFor(^{ return strictObserver->published || strictObserver->error; });
        check(strictObserver->error == NSNetServicesCollisionError, "exact name collision was not reported");

        PublishObserver *renameObserver = [PublishObserver new];
        NSNetService *rename = newService(name, 18233, renameObserver);
        [rename publish];
        waitFor(^{ return renameObserver->published || renameObserver->error; });
        check(renameObserver->published && ![rename.name isEqual:name], "service name was not changed on collision");
        announce("READY");

        check(getchar() == 'u', "expected update request");
        NSData *updated = record("updated", 7);
        check([primary setTXTRecordData:updated] && [primary.TXTRecordData isEqual:updated], "could not update live TXT");
        announce("UPDATED");

        check(getchar() == 's', "expected stop request");
        [primary stop];
        [rename stop];
        waitFor(^{ return first->stopped && renameObserver->stopped; });
        check(!first->error && !renameObserver->error, "publication failed asynchronously");
        announce("STOPPED");

        check(getchar() == 'q', "expected exit request");
        [rename release];
        [renameObserver release];
        [strict release];
        [strictObserver release];
        [primary release];
        [first release];
    }
    return 0;
}
