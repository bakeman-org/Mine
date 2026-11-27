// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>
#import <Foundation/NSNetServices.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "Bonjour listener: %s\n", message);
        exit(1);
    }
}

@interface ListenerObserver : NSObject <NSNetServiceDelegate> {
@public
    NSUInteger ready, published, stopped, accepted;
    NSInteger error;
    NSInputStream *input;
    NSOutputStream *output;
}
@end
@implementation ListenerObserver
- (void)netServiceWillPublish:(NSNetService *)service {
    (void)service;
    check(NSThread.isMainThread, "willPublish off the scheduled run loop");
    ready++;
}
- (void)netServiceDidPublish:(NSNetService *)service {
    check(NSThread.isMainThread && service.port > 0 && ready == 1, "invalid publish callback");
    published++;
}
- (void)netServiceDidStop:(NSNetService *)service {
    (void)service;
    check(NSThread.isMainThread, "didStop off the scheduled run loop");
    stopped++;
}
- (void)netService:(NSNetService *)service didNotPublish:(NSDictionary *)details {
    (void)service;
    check(NSThread.isMainThread, "didNotPublish off the scheduled run loop");
    error = [details[NSNetServicesErrorCode] integerValue];
}
- (void)netService:(NSNetService *)service didAcceptConnectionWithInputStream:(NSInputStream *)inStream
      outputStream:(NSOutputStream *)outStream {
    (void)service;
    check(NSThread.isMainThread && published == 1 && !stopped && !input && !output, "invalid accept callback");
    check(inStream.streamStatus == NSStreamStatusNotOpen && outStream.streamStatus == NSStreamStatusNotOpen,
          "connected streams must start closed");
    input = [inStream retain];
    output = [outStream retain];
    accepted++;
}
- (void)dealloc {
    [input release];
    [output release];
    [super dealloc];
}
@end

static void waitUntil(BOOL (^predicate)(void), const char *failure) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:6];
    while (!predicate() && end.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
    check(predicate(), failure);
}

static NSNetService *service(NSString *name, NSString *type, NSInteger port, ListenerObserver *observer) {
    NSNetService *result = [[[NSNetService alloc] initWithDomain:@"" type:type name:name port:port] autorelease];
    result.delegate = observer;
    return result;
}

static void readPayload(NSInputStream *input, const char *expected) {
    uint8_t bytes[16];
    NSUInteger used = 0, length = strlen(expected);
    while (used < length) {
        waitUntil(^BOOL { return input.hasBytesAvailable; }, "socket did not become readable");
        NSInteger count = [input read:bytes + used maxLength:length - used];
        check(count > 0, "failed to read TCP bytes");
        used += (NSUInteger)count;
    }
    check(!memcmp(bytes, expected, length), "received wrong TCP bytes");
}

static void exchange(ListenerObserver *observer) {
    [observer->input open];
    [observer->output open];
    check(observer->output.hasSpaceAvailable, "accepted socket is not writable");
    readPayload(observer->input, "ping");
    const uint8_t pong[] = "pong";
    check([observer->output write:pong maxLength:sizeof(pong) - 1] == sizeof(pong) - 1, "failed to write TCP bytes");
    [observer->output close];
    check(observer->output.streamStatus == NSStreamStatusClosed, "failed to close output half");
    readPayload(observer->input, "still");
    waitUntil(^BOOL { return observer->input.hasBytesAvailable; }, "peer EOF was not readable");
    uint8_t ignored;
    check([observer->input read:&ignored maxLength:1] == 0 && observer->input.streamStatus == NSStreamStatusAtEnd,
          "peer EOF did not end input stream");
    [observer->input close];
    [observer->input release];
    observer->input = nil;
    [observer->output release];
    observer->output = nil;
}

static NSString *const streamMode = @"MineSocketStreamProbeMode";

static void waitForStream(BOOL (^condition)(void), const char *failure) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:6];
    while (!condition() && end.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:streamMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
    check(condition(), failure);
}

@interface StreamObserver : NSObject <NSStreamDelegate> {
@public
    NSInputStream *readStream;
    NSOutputStream *writeStream;
    NSUInteger readOpen, writeOpen, readable, writable, end, readErrors, writeErrors, received;
    BOOL resetExpected;
}
@end

@implementation StreamObserver
- (void)stream:(NSStream *)stream handleEvent:(NSStreamEvent)event {
    check(NSThread.isMainThread && [NSRunLoop.currentRunLoop.currentMode isEqual:streamMode],
          "stream callback off its scheduled run-loop mode");
    BOOL input = stream == readStream;
    check(input || stream == writeStream, "unknown stream in callback");
    switch (event) {
    case NSStreamEventOpenCompleted:
        check(stream.streamStatus == NSStreamStatusOpen, "open callback did not observe open status");
        if (input) readOpen++;
        else writeOpen++;
        break;
    case NSStreamEventHasSpaceAvailable:
        check(!input && writeOpen == 1 && writeStream.hasSpaceAvailable, "invalid writable callback");
        writable++;
        break;
    case NSStreamEventHasBytesAvailable: {
        check(input && readOpen == 1 && !resetExpected && readStream.hasBytesAvailable, "invalid readable callback");
        readable++;
        const char payload[] = "pingstill";
        uint8_t bytes[2];
        NSUInteger remaining = received < 4 ? 4 - received : sizeof(payload) - 1 - received;
        check(remaining > 0, "unexpected readable callback after payload");
        NSInteger count = [readStream read:bytes maxLength:remaining > sizeof(bytes) ? sizeof(bytes) : remaining];
        check(count > 0 && !memcmp(bytes, payload + received, (size_t)count), "bad partial input read");
        received += (NSUInteger)count;
        if (received == 4) {
            check(writable == 1, "output readiness repeated without writes");
            check([writeStream write:(const uint8_t *)"pong" maxLength:4] == 4, "event-driven output failed");
            [writeStream close];
        }
        break;
    }
    case NSStreamEventEndEncountered: {
        uint8_t byte;
        check(input && !resetExpected && received == 9 && stream.streamStatus == NSStreamStatusAtEnd,
              "invalid TCP EOF callback");
        check([readStream read:&byte maxLength:1] == 0 && !stream.streamError, "read after clean EOF did not return zero");
        end++;
        break;
    }
    case NSStreamEventErrorOccurred:
        check(resetExpected && stream.streamStatus == NSStreamStatusError &&
              [stream.streamError.domain isEqual:NSPOSIXErrorDomain], "missing socket error event or NSError");
        if (input) {
            check(stream.streamError.code == ECONNRESET, "TCP reset should report ECONNRESET");
            readErrors++;
        } else {
            check(stream.streamError.code == EPIPE || stream.streamError.code == ECONNRESET,
                  "write after TCP reset should report EPIPE or ECONNRESET");
            writeErrors++;
        }
        break;
    default:
        check(NO, "unknown stream event");
    }
}
@end

static void exerciseScheduledStreams(ListenerObserver *listener, BOOL resetExpected) {
    StreamObserver *observer = [[[StreamObserver alloc] init] autorelease];
    observer->readStream = listener->input;
    observer->writeStream = listener->output;
    observer->resetExpected = resetExpected;
    NSRunLoop *loop = NSRunLoop.currentRunLoop;
    for (NSStream *stream in @[listener->input, listener->output]) {
        stream.delegate = observer;
        [stream scheduleInRunLoop:loop forMode:streamMode];
        [stream scheduleInRunLoop:loop forMode:streamMode];
        [stream open];
    }
    [loop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
    check(!observer->readOpen && !observer->writeOpen, "stream callback escaped its scheduled mode");
    waitForStream(^BOOL {
        return observer->writeOpen && observer->writable && observer->readOpen;
    }, "stream did not open and arm");
    if (!resetExpected) [listener->input removeFromRunLoop:loop forMode:streamMode];
    puts(resetExpected ? "RESET_ARMED" : "MODE_ARMED");
    fflush(stdout);
    if (resetExpected) {
        waitForStream(^BOOL { return observer->readErrors == 1; }, "TCP reset did not deliver input error");
        check([listener->output write:(const uint8_t *)"x" maxLength:1] == -1, "write after reset succeeded");
        waitForStream(^BOOL { return observer->writeErrors == 1; }, "failed write did not deliver output error");
        check(!observer->end, "reset was reported as EOF");
    } else {
        waitForStream(^BOOL { return listener->input.hasBytesAvailable; }, "host did not queue input while unscheduled");
        check(observer->readOpen == 1 && !observer->readable && observer->writable == 1,
              "removed stream emitted callbacks or idle output spun");
        [listener->input scheduleInRunLoop:loop forMode:streamMode];
        waitForStream(^BOOL { return observer->end == 1; }, "missing EOF after delegate-driven transfer");
        check(observer->readOpen == 1 && observer->writeOpen == 1 && observer->readable >= 5 &&
              listener->output.streamStatus == NSStreamStatusClosed, "missing stream callback or half-close");
    }
    for (NSStream *stream in @[listener->input, listener->output]) {
        [stream removeFromRunLoop:loop forMode:streamMode];
        stream.delegate = nil;
        [stream close];
    }
    [listener->input release];
    listener->input = nil;
    [listener->output release];
    listener->output = nil;
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    @autoreleasepool {
        NSString *name = [NSString stringWithUTF8String:argv[1]];
        ListenerObserver *observer = [[[ListenerObserver alloc] init] autorelease];
        NSNetService *listener = service(name, @"_minelisten._tcp", 0, observer);
        [listener publishWithOptions:NSNetServiceListenForConnections | NSNetServiceNoAutoRename];
        waitUntil(^BOOL { return observer->published || observer->error; }, "did not publish TCP listener");
        check(observer->published == 1 && !observer->error, "TCP listener failed to publish");
        NSInteger port = listener.port;

        ListenerObserver *udp = [[[ListenerObserver alloc] init] autorelease];
        [service(@"RejectedUDP", @"_minelisten._udp.", 0, udp) publishWithOptions:NSNetServiceListenForConnections];
        waitUntil(^BOOL { return udp->error || udp->published; }, "UDP request did not finish");
        check(udp->error == NSNetServicesBadArgumentError && !udp->ready && !udp->published, "UDP listener accepted");

        ListenerObserver *occupied = [[[ListenerObserver alloc] init] autorelease];
        [service(@"RejectedOccupiedPort", @"_minelisten._tcp.", port, occupied)
            publishWithOptions:NSNetServiceListenForConnections];
        waitUntil(^BOOL { return occupied->error || occupied->published; }, "occupied port request did not finish");
        check(occupied->error && !occupied->ready && !occupied->published, "second listener acquired the same port");

        printf("LISTEN %ld\n", (long)port);
        fflush(stdout);
        for (NSUInteger expected = 1; expected <= 3; expected++) {
            waitUntil(^BOOL { return observer->accepted == expected; }, "missing connection handoff");
            if (expected == 1) exchange(observer);
            if (expected == 2) exerciseScheduledStreams(observer, NO);
            if (expected == 3) {
                [listener stop];
                exerciseScheduledStreams(observer, YES);
            }
            puts(expected == 3 ? "RESET_EVENTS" : "EXCHANGED");
            fflush(stdout);
        }
        waitUntil(^BOOL { return observer->stopped == 1; }, "listener did not stop");
        puts("STOPPED");
        fflush(stdout);
        check(getchar() == 'q', "host did not finish checking the retired port");
    }
    return 0;
}
