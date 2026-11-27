/* SPDX-License-Identifier: MIT -- public Darwin dispatch API, no backend defines. */
#include <Block.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            dprintf(2, "dispatch:%d: %s\n", __LINE__, #x);                                         \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static dispatch_time_t deadline(void) {
    return dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC);
}
static void wait_for(dispatch_semaphore_t semaphore) {
    CHECK(!dispatch_semaphore_wait(semaphore, deadline()));
}
static void finalized(void *context) {
    dispatch_semaphore_signal(context);
}
static int specific_key;
static void queues(void) {
    dispatch_queue_t serial = dispatch_queue_create("mine.serial", DISPATCH_QUEUE_SERIAL);
    CHECK(serial && !strcmp(dispatch_queue_get_label(serial), "mine.serial"));
    dispatch_group_t group = dispatch_group_create();
    __block int next = 0;
    for (int i = 0; i < 100; i++)
        dispatch_group_async(group, serial, ^{
          CHECK(next++ == i && !strcmp(dispatch_queue_get_label(NULL), "mine.serial"));
          CHECK(pthread_self() && !pthread_main_np());
          dispatch_assert_queue(serial);
        });
    CHECK(!dispatch_group_wait(group, deadline()) && next == 100);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_group_enter(group);
    CHECK(dispatch_group_wait(group, DISPATCH_TIME_NOW) != 0);
    dispatch_group_notify(group, serial, ^{
      dispatch_semaphore_signal(done);
    });
    dispatch_group_leave(group);
    wait_for(done);
    dispatch_queue_set_specific(serial, &specific_key, done, finalized);
    dispatch_queue_t child =
        dispatch_queue_create_with_target("mine.child", DISPATCH_QUEUE_SERIAL, serial);
    dispatch_suspend(child);
    dispatch_async(child, ^{
      CHECK(dispatch_get_specific(&specific_key) == done);
      CHECK(!strcmp(dispatch_queue_get_label(NULL), "mine.child"));
      dispatch_semaphore_signal(done);
    });
    CHECK(dispatch_semaphore_wait(done, DISPATCH_TIME_NOW) != 0);
    dispatch_resume(child);
    wait_for(done);
    dispatch_release(child);
    dispatch_queue_t concurrent =
        dispatch_queue_create("mine.concurrent", DISPATCH_QUEUE_CONCURRENT);
    dispatch_semaphore_t started = dispatch_semaphore_create(0),
                         gate = dispatch_semaphore_create(0);
    for (int i = 0; i < 2; i++)
        dispatch_group_async(group, concurrent, ^{
          dispatch_semaphore_signal(started);
          wait_for(gate);
        });
    wait_for(started);
    wait_for(started);
    dispatch_semaphore_signal(gate);
    dispatch_semaphore_signal(gate);
    CHECK(!dispatch_group_wait(group, deadline()));
    __block int active = 0, before = 0, after = 0, barrier = 0;
    for (int i = 0; i < 32; i++)
        dispatch_async(concurrent, ^{
          __atomic_fetch_add(&active, 1, __ATOMIC_SEQ_CST);
          CHECK(!__atomic_load_n(&barrier, __ATOMIC_SEQ_CST));
          __atomic_fetch_add(&before, 1, __ATOMIC_SEQ_CST);
          __atomic_fetch_sub(&active, 1, __ATOMIC_SEQ_CST);
        });
    dispatch_barrier_async(concurrent, ^{
      CHECK(active == 0 && before == 32);
      __atomic_store_n(&barrier, 1, __ATOMIC_SEQ_CST);
      dispatch_assert_queue_barrier(concurrent);
    });
    for (int i = 0; i < 32; i++)
        dispatch_async(concurrent, ^{
          CHECK(__atomic_load_n(&barrier, __ATOMIC_SEQ_CST));
          __atomic_fetch_add(&after, 1, __ATOMIC_SEQ_CST);
        });
    dispatch_barrier_sync(concurrent, ^{
      CHECK(after == 32);
    });
    __block dispatch_once_t once = 0;
    __block int initializations = 0, applications = 0;
    dispatch_apply(128, concurrent, ^(size_t index) {
      CHECK(index < 128);
      dispatch_once(&once, ^{
        initializations++;
      });
      __atomic_fetch_add(&applications, 1, __ATOMIC_SEQ_CST);
    });
    CHECK(initializations == 1 && applications == 128);
    __block int canceled_ran = 0;
    dispatch_block_t canceled = dispatch_block_create(0, ^{
      canceled_ran++;
    });
    dispatch_suspend(serial);
    dispatch_async(serial, canceled);
    dispatch_block_cancel(canceled);
    CHECK(dispatch_block_testcancel(canceled));
    dispatch_resume(serial);
    CHECK(!dispatch_block_wait(canceled, deadline()) && !canceled_ran);
    Block_release(canceled);
    dispatch_release(concurrent);
    dispatch_release(started);
    dispatch_release(gate);
    dispatch_release(group);
    dispatch_release(serial);
    wait_for(done); // Queue-specific destructor is asynchronous and runs exactly once.
    CHECK(dispatch_semaphore_wait(done, DISPATCH_TIME_NOW) != 0);
    dispatch_release(done);
    puts(
        "dispatch:serial concurrent barriers groups targets specifics once block-cancel ownership");
}
static void events(void) {
    dispatch_queue_t queue = dispatch_queue_create("mine.events", 0);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block int ticks = 0;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    dispatch_source_set_timer(timer, dispatch_time(0, 10 * NSEC_PER_MSEC), 10 * NSEC_PER_MSEC,
                              NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
      CHECK(dispatch_source_get_data(timer) > 0);
      if (++ticks == 3)
          dispatch_source_cancel(timer);
    });
    dispatch_source_set_cancel_handler(timer, ^{
      dispatch_semaphore_signal(done);
    });
    dispatch_resume(timer);
    wait_for(done);
    CHECK(ticks == 3 && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start >= 20 * NSEC_PER_MSEC);
    dispatch_release(timer);
    start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    dispatch_after(dispatch_walltime(NULL, 20 * NSEC_PER_MSEC), queue, ^{
      dispatch_semaphore_signal(done);
    });
    wait_for(done);
    CHECK(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start >= 15 * NSEC_PER_MSEC);
    int fds[2];
    CHECK(!pipe(fds));
    const int readfd = fds[0];
    dispatch_source_t reader = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, readfd, 0, queue);
    dispatch_source_set_event_handler(reader, ^{
      char bytes[4];
      CHECK(dispatch_source_get_data(reader) >= 4);
      CHECK(read(readfd, bytes, 4) == 4 && !memcmp(bytes, "Mine", 4));
      dispatch_source_cancel(reader);
    });
    dispatch_source_set_cancel_handler(reader, ^{
      CHECK(!close(readfd));
      dispatch_semaphore_signal(done);
    });
    dispatch_resume(reader);
    CHECK(write(fds[1], "Mine", 4) == 4);
    wait_for(done);
    close(fds[1]);
    dispatch_release(reader);
    dispatch_source_t custom = dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_ADD, 0, 0, queue);
    __block unsigned long merged = 0;
    dispatch_source_set_event_handler(custom, ^{
      merged += dispatch_source_get_data(custom);
      if (merged == 9)
          dispatch_source_cancel(custom);
    });
    dispatch_source_set_cancel_handler(custom, ^{
      dispatch_semaphore_signal(done);
    });
    dispatch_source_merge_data(custom, 4);
    dispatch_source_merge_data(custom, 5);
    dispatch_activate(custom);
    wait_for(done);
    CHECK(merged == 9);
    dispatch_release(custom);
    dispatch_source_t signal =
        dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR1, 0, queue);
    dispatch_source_set_registration_handler(signal, ^{
      CHECK(!kill(getpid(), SIGUSR1));
    });
    dispatch_source_set_event_handler(signal, ^{
      CHECK(dispatch_source_get_data(signal) > 0);
      dispatch_source_cancel(signal);
    });
    dispatch_source_set_cancel_handler(signal, ^{
      dispatch_semaphore_signal(done);
    });
    dispatch_resume(signal);
    wait_for(done);
    dispatch_release(signal);
    dispatch_release(done);
    dispatch_release(queue);
    puts("dispatch:uptime wall-timer after pipe-read custom-data signal cancellation");
}
static void data_io(void) {
    dispatch_queue_t queue = dispatch_queue_create("mine.io", 0);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    char *memory = malloc(4);
    memcpy(memory, "Mine", 4);
    dispatch_data_t owned = dispatch_data_create(memory, 4, queue, ^{
      free(memory);
      dispatch_semaphore_signal(done);
    });
    dispatch_data_t tail =
        dispatch_data_create(" dispatch", 9, queue, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    dispatch_data_t combined = dispatch_data_create_concat(owned, tail);
    dispatch_data_t sub = dispatch_data_create_subrange(combined, 2, 6);
    const void *buffer = NULL;
    size_t size = 0;
    dispatch_data_t mapped = dispatch_data_create_map(sub, &buffer, &size);
    CHECK(size == 6 && !memcmp(buffer, "ne dis", 6));
    dispatch_release(mapped);
    dispatch_release(sub);
    dispatch_release(owned);
    dispatch_release(tail);
    CHECK(dispatch_semaphore_wait(done, DISPATCH_TIME_NOW) != 0);
    char path[] = "/tmp/mine-dispatch-XXXXXX";
    int fd = mkstemp(path);
    CHECK(fd >= 0);
    unlink(path);
    dispatch_io_t channel = dispatch_io_create(DISPATCH_IO_RANDOM, fd, queue, ^(int error) {
      CHECK(!error);
      dispatch_semaphore_signal(done);
    });
    CHECK(channel);
    dispatch_io_set_low_water(channel, 1);
    dispatch_io_write(channel, 0x100000010LL, combined, queue,
                      ^(bool finished, dispatch_data_t data, int error) {
                        CHECK(!error);
                        if (finished) {
                            CHECK(!data || dispatch_data_get_size(data) == 0);
                            dispatch_semaphore_signal(done);
                        }
                      });
    wait_for(done);
    CHECK(lseek(fd, 0, SEEK_CUR) == 0);
    dispatch_release(combined);
    wait_for(done);
    __block size_t received = 0;
    dispatch_io_read(channel, 0x100000010LL, 13, queue,
                     ^(bool finished, dispatch_data_t data, int error) {
                       CHECK(!error);
                       if (data)
                           dispatch_data_apply(data, ^bool(dispatch_data_t region, size_t offset,
                                                           const void *bytes, size_t count) {
                             (void)region;
                             (void)offset;
                             CHECK(!memcmp(bytes, &"Mine dispatch"[received], count));
                             received += count;
                             return true;
                           });
                       if (finished)
                           dispatch_semaphore_signal(done);
                     });
    wait_for(done);
    CHECK(received == 13);
    dispatch_io_close(channel, 0);
    dispatch_release(channel);
    wait_for(done);
    close(fd);
    dispatch_release(done);
    dispatch_release(queue);
    puts("dispatch:data slices map shared-destructor async-io sparse64 offsets cleanup");
}
int main(int argc, char **argv) {
    const char *mode = argc > 1 ? argv[1] : "queues";
    if (!strcmp(mode, "queues"))
        queues();
    else if (!strcmp(mode, "events"))
        events();
    else if (!strcmp(mode, "data-io"))
        data_io();
    else if (!strcmp(mode, "main")) {
        CHECK(pthread_main_np());
        dispatch_async(dispatch_get_main_queue(), ^{
          dispatch_assert_queue(dispatch_get_main_queue());
          CHECK(!strcmp(dispatch_queue_get_label(NULL), "com.apple.main-thread"));
          puts("dispatch:main-queue pthread-exit lifecycle");
          exit(0);
        });
        dispatch_main();
    } else if (!strcmp(mode, "misuse")) {
        dispatch_queue_t q = dispatch_queue_create("mine.deadlock", 0);
        dispatch_sync(q, ^{
          dispatch_sync(q, ^{
            abort();
          });
        });
        return 90;
    } else
        return 91;
    return 0;
}
