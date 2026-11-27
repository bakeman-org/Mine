/* SPDX-License-Identifier: MIT -- Mach semaphore counting and waiter lifecycle. */
#include <errno.h>
#include <mach/mach.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#define CHECK(expression)                                                                          \
    do {                                                                                           \
        if (!(expression)) {                                                                       \
            dprintf(2, "mach_semaphores:%d: %s\n", __LINE__, #expression);                           \
            abort();                                                                               \
        }                                                                                          \
    } while (0)

static sem_t ready, finished;
struct Waiter {
    semaphore_t semaphore;
    int index, waits, result;
};
static int completion;

static void await(sem_t *semaphore) {
    struct timespec until;
    CHECK(!clock_gettime(CLOCK_REALTIME, &until));
    until.tv_sec += 3;
    CHECK(!sem_timedwait(semaphore, &until));
}

static void *waiter(void *argument) {
    struct Waiter *state = argument;
    for (int i = 1; i < state->waits; ++i)
        CHECK(semaphore_wait(state->semaphore) == KERN_SUCCESS);
    CHECK(!sem_post(&ready));
    state->result = semaphore_wait(state->semaphore);
    __atomic_store_n(&completion, state->index, __ATOMIC_RELEASE);
    CHECK(!sem_post(&finished));
    return NULL;
}

static void start(pthread_t *thread, struct Waiter *state) {
    CHECK(!pthread_create(thread, NULL, waiter, state));
    await(&ready);
    // Stagger arrivals and let each ready thread enter its blocking wait before
    // admitting the next one. Check completion after each individual signal,
    // since FIFO grants do not promise the order of later thread scheduling.
    struct timespec settle = {0, 30000000};
    CHECK(!nanosleep(&settle, NULL));
    CHECK(sem_trywait(&finished) == -1 && errno == EAGAIN);
}

int main(void) {
    CHECK(!sem_init(&ready, 0, 0));
    CHECK(!sem_init(&finished, 0, 0));
    semaphore_t semaphore = MACH_PORT_NULL;
    task_t task = mach_task_self();
    CHECK(semaphore_create(MACH_PORT_NULL, &semaphore, SYNC_POLICY_FIFO, 0) == KERN_INVALID_TASK);
    CHECK(semaphore_create(task, NULL, SYNC_POLICY_FIFO, 0) == KERN_INVALID_ARGUMENT);
    CHECK(semaphore_create(task, &semaphore, SYNC_POLICY_FIFO, -1) == KERN_INVALID_ARGUMENT);
    CHECK(semaphore_create(task, &semaphore, 99, 0) == KERN_NOT_SUPPORTED);
    CHECK(semaphore_wait(MACH_PORT_NULL) == KERN_INVALID_ARGUMENT);
    CHECK(semaphore_signal(MACH_PORT_DEAD) == KERN_INVALID_ARGUMENT);
    CHECK(semaphore_destroy(task, MACH_PORT_NULL) == KERN_INVALID_ARGUMENT);

    // Initial tokens and signals before any waiter must remain available.
    CHECK(semaphore_create(task, &semaphore, SYNC_POLICY_FIFO, 2) == KERN_SUCCESS);
    mach_port_type_t type = 0;
    mach_port_urefs_t refs = 0;
    CHECK(mach_port_type(task, semaphore, &type) == KERN_SUCCESS && type == MACH_PORT_TYPE_SEND);
    CHECK(mach_port_get_refs(task, semaphore, MACH_PORT_RIGHT_SEND, &refs) == KERN_SUCCESS &&
          refs == 1);
    CHECK(mach_port_insert_right(task, semaphore, semaphore, MACH_MSG_TYPE_COPY_SEND) == KERN_SUCCESS);
    CHECK(mach_port_deallocate(task, semaphore) == KERN_SUCCESS);
    CHECK(semaphore_destroy(MACH_PORT_NULL, semaphore) == KERN_INVALID_TASK);
    CHECK(semaphore_wait(semaphore) == KERN_SUCCESS);
    CHECK(semaphore_wait(semaphore) == KERN_SUCCESS);
    CHECK(semaphore_signal(semaphore) == KERN_SUCCESS);
    CHECK(semaphore_signal(semaphore) == KERN_SUCCESS);
    pthread_t thread;
    struct Waiter counted = {semaphore, 7, 3, -1};
    start(&thread, &counted);
    CHECK(semaphore_signal(semaphore) == KERN_SUCCESS);
    await(&finished);
    CHECK(!pthread_join(thread, NULL) && counted.result == KERN_SUCCESS);
    CHECK(semaphore_destroy(task, semaphore) == KERN_SUCCESS);
    CHECK(semaphore_signal(semaphore) == KERN_INVALID_ARGUMENT);
    CHECK(semaphore_wait(semaphore) == KERN_INVALID_ARGUMENT);
    CHECK(semaphore_destroy(task, semaphore) == KERN_INVALID_ARGUMENT);

    // Receive rights are in the same namespace but are not semaphore objects.
    mach_port_t inbox = MACH_PORT_NULL;
    CHECK(mach_port_allocate(task, MACH_PORT_RIGHT_RECEIVE, &inbox) == KERN_SUCCESS);
    CHECK(semaphore_signal(inbox) == KERN_INVALID_ARGUMENT);
    CHECK(semaphore_wait(inbox) == KERN_INVALID_ARGUMENT);
    CHECK(semaphore_destroy(task, inbox) == KERN_INVALID_ARGUMENT);
    CHECK(mach_port_destroy(task, inbox) == KERN_SUCCESS);

    CHECK(semaphore_create(task, &semaphore, SYNC_POLICY_FIFO, 0) == KERN_SUCCESS);
    enum { count = 4 };
    pthread_t threads[count];
    struct Waiter waiters[count];
    for (int i = 0; i < count; ++i) {
        waiters[i] = (struct Waiter){semaphore, i, 1, -1};
        start(&threads[i], &waiters[i]);
    }
    for (int i = 0; i < count; ++i) {
        CHECK(semaphore_signal(semaphore) == KERN_SUCCESS);
        await(&finished);
        CHECK(__atomic_load_n(&completion, __ATOMIC_ACQUIRE) == i);
        CHECK(!pthread_join(threads[i], NULL) && waiters[i].result == KERN_SUCCESS);
        CHECK(sem_trywait(&finished) == -1 && errno == EAGAIN);
    }
    CHECK(semaphore_destroy(task, semaphore) == KERN_SUCCESS);

    // Destroy wakes every blocked waiter without granting a token. Exercise
    // both the typed semaphore operation and shared Mach port destruction.
    for (int generic = 0; generic < 2; ++generic) {
        CHECK(semaphore_create(task, &semaphore, SYNC_POLICY_FIFO, 0) == KERN_SUCCESS);
        for (int i = 0; i < count; ++i) {
            waiters[i] = (struct Waiter){semaphore, i, 1, -1};
            start(&threads[i], &waiters[i]);
        }
        CHECK((generic ? mach_port_destroy(task, semaphore) : semaphore_destroy(task, semaphore)) ==
              KERN_SUCCESS);
        for (int i = 0; i < count; ++i) {
            await(&finished);
            CHECK(!pthread_join(threads[i], NULL) && waiters[i].result == KERN_TERMINATED);
        }
        CHECK(mach_port_type(task, semaphore, &type) == KERN_INVALID_NAME);
        CHECK(semaphore_wait(semaphore) == KERN_INVALID_ARGUMENT);
    }
    CHECK(!sem_destroy(&ready));
    CHECK(!sem_destroy(&finished));
    puts("mach-semaphores:count fifo cross-thread destroy errors");
    return 0;
}
