// SPDX-License-Identifier: MIT
#include <CoreFoundation/CFRunLoop.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <unistd.h>

enum Scenario { CALLBACK_STOP, HANDLE_ONE, WORKER_STOP };

struct Trial {
    enum Scenario scenario;
    CFRunLoopRef loop;
    CFRunLoopSourceRef source;
    pthread_t owner;
    atomic_int sleep_entries;
    atomic_int callbacks;
    atomic_int wrong_thread;
    atomic_int worker_ok;
};

static void before_wait(CFRunLoopObserverRef observer, CFRunLoopActivity activity, void *info) {
    (void)observer;
    (void)activity;
    struct Trial *t = info;
    atomic_fetch_add(&t->sleep_entries, 1);
}

static void perform(void *info) {
    struct Trial *t = info;
    int on_owner = pthread_equal(pthread_self(), t->owner) && CFRunLoopGetCurrent() == t->loop;
    if (!on_owner)
        atomic_store(&t->wrong_thread, 1);
    int n = atomic_fetch_add(&t->callbacks, 1) + 1;
    printf("callback count=%d owner=%d\n", n, on_owner);
    if (t->scenario == CALLBACK_STOP) {
        puts("callback stop");
        CFRunLoopStop(t->loop);
    }
}

static int wait_for_sleep(struct Trial *t, int min_entries) {
    for (unsigned i = 0; i < 3000; i++) {
        if (atomic_load(&t->sleep_entries) >= min_entries && CFRunLoopIsWaiting(t->loop))
            return 1;
        usleep(1000);
    }
    return 0;
}

static void *worker(void *info) {
    struct Trial *t = info;
    if (pthread_equal(pthread_self(), t->owner) || !wait_for_sleep(t, 1))
        return NULL;
    int next = atomic_load(&t->sleep_entries) + 1;
    puts("worker wake only");
    CFRunLoopWakeUp(t->loop);
    if (!wait_for_sleep(t, next) || atomic_load(&t->callbacks) != 0)
        return NULL;
    puts("worker observed loop waiting again; callbacks=0");
    if (t->scenario == WORKER_STOP) {
        puts("worker stop");
        CFRunLoopStop(t->loop);
    } else {
        puts("worker signal source");
        CFRunLoopSourceSignal(t->source);
        puts("worker wake signalled source");
        CFRunLoopWakeUp(t->loop);
    }
    atomic_store(&t->worker_ok, 1);
    return NULL;
}

static int run_trial(enum Scenario scenario, CFStringRef mode) {
    struct Trial t = {.scenario = scenario, .loop = CFRunLoopGetCurrent(), .owner = pthread_self()};
    CFRunLoopSourceContext sc = {.version = 0, .info = &t, .perform = perform};
    CFRunLoopObserverContext oc = {.version = 0, .info = &t};
    t.source = CFRunLoopSourceCreate(NULL, 0, &sc);
    CFRunLoopObserverRef observer = CFRunLoopObserverCreate(NULL, kCFRunLoopBeforeWaiting, 1, 0,
                                                          before_wait, &oc);
    if (!t.source || !observer)
        return 0;
    CFRunLoopAddSource(t.loop, t.source, mode);
    CFRunLoopAddObserver(t.loop, observer, mode);
    pthread_t sender;
    int ok = 0;
    if (pthread_create(&sender, NULL, worker, &t) == 0) {
        SInt32 result = CFRunLoopRunInMode(mode, 10.0, scenario == HANDLE_ONE);
        printf("run returned=%d\n", (int)result);
        if (pthread_join(sender, NULL) != 0)
            _exit(2);
        int expected = scenario == HANDLE_ONE ? kCFRunLoopRunHandledSource : kCFRunLoopRunStopped;
        ok = result == expected && atomic_load(&t.worker_ok) && !atomic_load(&t.wrong_thread) &&
             atomic_load(&t.callbacks) == (scenario == WORKER_STOP ? 0 : 1);
    }
    CFRunLoopRemoveObserver(t.loop, observer, mode);
    CFRunLoopRemoveSource(t.loop, t.source, mode);
    CFRelease(observer);
    CFRelease(t.source);
    return ok;
}

int main(void) {
    const char *names[] = {"callback-stop", "handle-one", "worker-stop"};
    CFStringRef mode = CFStringCreateWithCString(NULL, "org.mine.cfprobe", kCFStringEncodingUTF8);
    if (!mode)
        return 2;
    int passed = 0;
    for (int i = CALLBACK_STOP; i <= WORKER_STOP; ++i) {
        printf("trial=%s\n", names[i]);
        passed += run_trial((enum Scenario)i, mode);
    }
    CFRelease(mode);
    printf("passed=%d/3\n", passed);
    return passed == 3 ? 0 : 1;
}
