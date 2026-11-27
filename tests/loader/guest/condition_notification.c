/* SPDX-License-Identifier: MIT -- retain notifications during mutex reacquisition. */
#include <pthread.h>
#include <semaphore.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#define CHECK(expression)                                                                          \
    do {                                                                                           \
        if (!(expression)) {                                                                       \
            dprintf(2, "condition_notification:%d: %s\n", __LINE__, #expression);                    \
            abort();                                                                               \
        }                                                                                          \
    } while (0)

struct State {
    pthread_mutex_t mutex;
    pthread_cond_t condition;
    sem_t ready, finished;
    int predicate, mode;
};

static struct timespec deadline(void) {
    struct timespec value;
    CHECK(!clock_gettime(CLOCK_REALTIME, &value));
    value.tv_sec += 3;
    return value;
}

static void *waiter(void *argument) {
    struct State *state = argument;
    struct timespec absolute = deadline(), relative = {3, 0};
    CHECK(!pthread_mutex_lock(&state->mutex));
    CHECK(!sem_post(&state->ready));
    while (!state->predicate) {
        int result = state->mode == 0
                         ? pthread_cond_wait(&state->condition, &state->mutex)
                     : state->mode == 1
                         ? pthread_cond_timedwait(&state->condition, &state->mutex, &absolute)
                         : pthread_cond_timedwait_relative_np(&state->condition, &state->mutex,
                                                             &relative);
        CHECK(!result);
    }
    CHECK(!pthread_mutex_unlock(&state->mutex));
    CHECK(!sem_post(&state->finished));
    return NULL;
}

int main(void) {
    for (int mode = 0; mode < 3; ++mode) {
        for (int broadcast = 0; broadcast < 2; ++broadcast) {
            struct State state = {.mode = mode};
            CHECK(!pthread_mutex_init(&state.mutex, NULL));
            CHECK(!pthread_cond_init(&state.condition, NULL));
            CHECK(!sem_init(&state.ready, 0, 0));
            CHECK(!sem_init(&state.finished, 0, 0));
            pthread_t thread;
            CHECK(!pthread_create(&thread, NULL, waiter, &state));
            CHECK(!sem_wait(&state.ready));
            // Acquiring this mutex proves the waiter released it atomically
            // while registering on the condition. Keep it long enough for an
            // internal cancellation-poll timeout to expire. The waiter cannot
            // reacquire it until after the only predicate update and signal.
            CHECK(!pthread_mutex_lock(&state.mutex));
            struct timespec hold = {0, 80000000};
            CHECK(!nanosleep(&hold, NULL));
            state.predicate = 1;
            CHECK(!(broadcast ? pthread_cond_broadcast(&state.condition)
                              : pthread_cond_signal(&state.condition)));
            CHECK(!pthread_mutex_unlock(&state.mutex));
            struct timespec until = deadline();
            CHECK(!sem_timedwait(&state.finished, &until));
            CHECK(!pthread_join(thread, NULL));
            CHECK(!sem_destroy(&state.ready));
            CHECK(!sem_destroy(&state.finished));
            CHECK(!pthread_cond_destroy(&state.condition));
            CHECK(!pthread_mutex_destroy(&state.mutex));
        }
    }
    puts("condition-notification-ok");
    return 0;
}
