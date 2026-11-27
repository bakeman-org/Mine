/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <string.h>
#include <unistd.h>

static void checkThreadQuality(pthread_t thread, qos_class_t expected, int relative) {
    qos_class_t quality = QOS_CLASS_UNSPECIFIED;
    int priority = 99;
    CHECK(!pthread_get_qos_class_np(thread, &quality, &priority));
    CHECK(quality == expected && priority == relative);
#ifdef MINE_QOS_KERNEL_CHECK
    /* Optional Linux observation for the private scheduling probe. */
    unsigned long long tid = 0;
    CHECK(!pthread_threadid_np(thread, &tid));
    char path[128], line[256];
    snprintf(path, sizeof(path), "/proc/self/task/%llu/sched", tid);
    FILE *file = fopen(path, "r");
    CHECK(file);
    int minimum = -1, maximum = -1;
    while (fgets(line, sizeof(line), file)) {
        if (!strncmp(line, "uclamp.min", 10)) sscanf(strchr(line, ':') + 1, "%d", &minimum);
        if (!strncmp(line, "uclamp.max", 10)) sscanf(strchr(line, ':') + 1, "%d", &maximum);
    }
    fclose(file);
    int reduction = -relative * 8;
    int wantMin = expected == QOS_CLASS_USER_INTERACTIVE ? 640 - reduction :
                  expected == QOS_CLASS_USER_INITIATED ? 384 - reduction : 0;
    int wantMax = expected == QOS_CLASS_BACKGROUND ? 512 - reduction :
                  expected == QOS_CLASS_UTILITY ? 768 - reduction : 1024 - reduction;
    if (expected == QOS_CLASS_USER_INTERACTIVE || expected == QOS_CLASS_USER_INITIATED)
        wantMax = 1024;
    CHECK(minimum == wantMin && maximum == wantMax);
#endif
}
static void awaitSignal(dispatch_semaphore_t semaphore) {
    CHECK(!dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 5000000000LL)));
}
static void *nestedOperationQuality(void *unused) {
    (void)unused;
    @autoreleasepool {
        CHECK(!pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, -3));
        NSBlockOperation *outer = [NSBlockOperation blockOperationWithBlock:^{
          checkThreadQuality(pthread_self(), QOS_CLASS_BACKGROUND, 0);
          NSBlockOperation *inner = [NSBlockOperation blockOperationWithBlock:^{
            checkThreadQuality(pthread_self(), QOS_CLASS_USER_INTERACTIVE, 0);
          }];
          inner.qualityOfService = NSQualityOfServiceUserInteractive;
          [inner start];
          checkThreadQuality(pthread_self(), QOS_CLASS_BACKGROUND, 0);
        }];
        outer.qualityOfService = NSQualityOfServiceBackground;
        outer.completionBlock = ^{
          checkThreadQuality(pthread_self(), QOS_CLASS_UTILITY, -3);
        };
        [outer start];
        checkThreadQuality(pthread_self(), QOS_CLASS_UTILITY, -3);
        NSBlockOperation *parallel = [NSBlockOperation new];
        parallel.qualityOfService = NSQualityOfServiceBackground;
        for (int i = 0; i < 8; ++i)
            [parallel addExecutionBlock:^{
              checkThreadQuality(pthread_self(), QOS_CLASS_BACKGROUND, 0);
            }];
        [parallel start];
        checkThreadQuality(pthread_self(), QOS_CLASS_UTILITY, -3);
    }
    return NULL;
}
static void operationQuality(void) {
    CHECK([NSOperation new].qualityOfService == NSQualityOfServiceDefault);
    NSOperationQueue *queue = [NSOperationQueue new];
    CHECK(queue.qualityOfService == NSQualityOfServiceDefault);
    CHECK(NSOperationQueue.mainQueue.qualityOfService == NSQualityOfServiceUserInteractive);
    NSOperationQueue.mainQueue.qualityOfService = NSQualityOfServiceBackground;
    CHECK(NSOperationQueue.mainQueue.qualityOfService == NSQualityOfServiceUserInteractive);
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    dispatch_semaphore_t proceed = dispatch_semaphore_create(0);
    dispatch_semaphore_t complete = dispatch_semaphore_create(0);
    for (NSNumber *level in @[@(NSQualityOfServiceBackground), @(NSQualityOfServiceUtility),
                              @(NSQualityOfServiceDefault), @(NSQualityOfServiceUserInitiated),
                              @(NSQualityOfServiceUserInteractive)]) {
        queue.qualityOfService = level.integerValue;
        NSBlockOperation *operation = [NSBlockOperation blockOperationWithBlock:^{
          qos_class_t expected = level.integerValue == NSQualityOfServiceDefault ?
              QOS_CLASS_DEFAULT : (qos_class_t)level.integerValue;
          checkThreadQuality(pthread_self(), expected, 0);
        }];
        CHECK(operation.qualityOfService == NSQualityOfServiceDefault);
        operation.completionBlock = ^{ dispatch_semaphore_signal(complete); };
        [queue addOperation:operation];
        awaitSignal(complete);
        [queue waitUntilAllOperationsAreFinished];
    }
    queue = [NSOperationQueue new];
    __block pthread_t running;
    NSBlockOperation *changing = [NSBlockOperation blockOperationWithBlock:^{
      running = pthread_self();
      checkThreadQuality(running, QOS_CLASS_BACKGROUND, 0);
      dispatch_semaphore_signal(ready);
      awaitSignal(proceed);
      checkThreadQuality(running, QOS_CLASS_UTILITY, 0);
    }];
    changing.qualityOfService = NSQualityOfServiceBackground;
    changing.completionBlock = ^{ dispatch_semaphore_signal(complete); };
    [queue addOperation:changing];
    awaitSignal(ready);
    changing.qualityOfService = NSQualityOfServiceUserInteractive;
    checkThreadQuality(running, QOS_CLASS_USER_INTERACTIVE, 0);
    changing.qualityOfService = NSQualityOfServiceUtility;
    checkThreadQuality(running, QOS_CLASS_UTILITY, 0);
    dispatch_semaphore_signal(proceed);
    awaitSignal(complete);
    [queue waitUntilAllOperationsAreFinished];

    queue.qualityOfService = NSQualityOfServiceBackground;
    queue.suspended = YES;
    NSBlockOperation *earlier = [NSBlockOperation blockOperationWithBlock:^{
      checkThreadQuality(pthread_self(), QOS_CLASS_USER_INTERACTIVE, 0);
    }];
    NSBlockOperation *dependency = [NSBlockOperation blockOperationWithBlock:^{
      checkThreadQuality(pthread_self(), QOS_CLASS_USER_INTERACTIVE, 0);
    }];
    dependency.qualityOfService = NSQualityOfServiceBackground;
    NSBlockOperation *dependent = [NSBlockOperation blockOperationWithBlock:^{
      CHECK(dependency.finished);
      checkThreadQuality(pthread_self(), QOS_CLASS_USER_INTERACTIVE, 0);
    }];
    dependent.qualityOfService = NSQualityOfServiceUserInteractive;
    [dependent addDependency:dependency];
    [queue addOperations:@[earlier, dependent, dependency] waitUntilFinished:NO];
    queue.qualityOfService = NSQualityOfServiceBackground;
    CHECK(queue.qualityOfService == NSQualityOfServiceBackground);
    queue.suspended = NO;
    [queue waitUntilAllOperationsAreFinished];
    CHECK(earlier.finished && dependent.finished && dependency.finished);
    NSBlockOperation *future = [NSBlockOperation blockOperationWithBlock:^{
      checkThreadQuality(pthread_self(), QOS_CLASS_BACKGROUND, 0);
    }];
    future.completionBlock = ^{ dispatch_semaphore_signal(complete); };
    [queue addOperation:future];
    awaitSignal(complete);
    [queue waitUntilAllOperationsAreFinished];

    queue = [NSOperationQueue new];
    NSBlockOperation *waited = [NSBlockOperation blockOperationWithBlock:^{
      checkThreadQuality(pthread_self(), QOS_CLASS_BACKGROUND, 0);
      dispatch_semaphore_signal(ready);
      for (int i = 0; i < 2000 && qos_class_self() != QOS_CLASS_USER_INITIATED; ++i)
          usleep(1000);
      checkThreadQuality(pthread_self(), QOS_CLASS_USER_INITIATED, 0);
    }];
    waited.qualityOfService = NSQualityOfServiceBackground;
    [queue addOperation:waited];
    awaitSignal(ready);
    [waited waitUntilFinished];
    CHECK(waited.qualityOfService == NSQualityOfServiceBackground);
    pthread_t worker;
    CHECK(!pthread_create(&worker, NULL, nestedOperationQuality, NULL));
    CHECK(!pthread_join(worker, NULL));
}

@interface Listener : NSObject
@property int count;
- (void)receive:(NSNotification *)note;
@end
@implementation Listener
- (void)receive:(NSNotification *)note {
    CHECK([note.userInfo[@"v"] isEqual:@7]);
    self.count++;
}
@end
@interface LiteralLoad : NSObject
@end
static BOOL early;
@implementation LiteralLoad
+ (void)load {
    early = (@[] != nil && @{} != nil && [@[] count] == 0 && [@{} count] == 0);
}
@end

int main(void) {
    @autoreleasepool {
        CHECK(early);
        NSOperationQueue *q = [NSOperationQueue new];
        q.suspended = YES;
        q.maxConcurrentOperationCount = 1;
        q.name = @"delivery";
        __block int stage = 0;
        __block int completed = 0;
        NSBlockOperation *first = [NSBlockOperation blockOperationWithBlock:^{
          CHECK([NSOperationQueue currentQueue] == q && !NSThread.isMainThread);
          stage = 1;
        }];
        NSBlockOperation *second = [NSBlockOperation blockOperationWithBlock:^{
          CHECK(stage == 1);
          stage = 2;
        }];
        [second addDependency:first];
        second.completionBlock = ^{
          completed++;
        };
        NSBlockOperation *skip = [NSBlockOperation blockOperationWithBlock:^{
          abort();
        }];
        [q addOperations:@[ second, skip, first ] waitUntilFinished:NO];
        [skip cancel];
        CHECK(!second.isReady && q.operationCount == 3 && !first.isFinished);
        q.suspended = NO;
        [q waitUntilAllOperationsAreFinished];
        CHECK(stage == 2 && completed == 1 && skip.isCancelled && skip.isFinished &&
              !q.operationCount);
        NSNotificationCenter *center = [NSNotificationCenter new];
        Listener *listener = [Listener new];
        NSObject *sender = [NSObject new];
        [center addObserver:listener selector:@selector(receive:) name:@"item" object:sender];
        __block int posts = 0;
        __block id secondToken;
        __weak NSNotificationCenter *weakCenter = center;
        id token = [center addObserverForName:@"item"
                                       object:nil
                                        queue:nil
                                   usingBlock:^(NSNotification *note) {
                                     posts++;
                                     if (secondToken)
                                         [weakCenter removeObserver:secondToken];
                                   }];
        secondToken = [center addObserverForName:@"item"
                                          object:nil
                                           queue:nil
                                      usingBlock:^(NSNotification *note) {
                                        abort();
                                      }];
        NSMutableDictionary *payload = [@{@"v" : @7} mutableCopy];
        [center postNotificationName:@"item" object:nil userInfo:payload];
        [center postNotificationName:@"item" object:sender userInfo:payload];
        CHECK(listener.count == 1 && posts == 2);
        [center removeObserver:listener name:@"another" object:nil];
        [center removeObserver:token];
        secondToken = nil;
        __block int queueCalls = 0;
        id other =
            [center addObserverForName:@"item"
                                object:sender
                                 queue:q
                            usingBlock:^(NSNotification *note) {
                              CHECK(NSOperationQueue.currentQueue == q && note.object == sender);
                              queueCalls++;
                            }];
        [center postNotificationName:@"item" object:sender userInfo:payload];
        CHECK(listener.count == 2 && queueCalls == 1);
        [center removeObserver:other];
        __weak Listener *weak = listener;
        listener = nil;
        CHECK(!weak);
        [center postNotificationName:@"item" object:sender userInfo:payload];
        __block BOOL fromMain = NO;
        NSBlockOperation *mainOp = [NSBlockOperation blockOperationWithBlock:^{
          fromMain =
              NSThread.isMainThread && NSOperationQueue.currentQueue == NSOperationQueue.mainQueue;
        }];
        [NSOperationQueue.mainQueue addOperation:mainOp];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1];
        while (!mainOp.isFinished && deadline.timeIntervalSinceNow > 0)
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:deadline];
        CHECK(mainOp.isFinished && fromMain);
        operationQuality();
    }
    puts("foundation-notifications:weak filters reentrant-removal queued-delivery dependencies "
         "main-queue");
    return 0;
}
