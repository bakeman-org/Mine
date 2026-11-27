/* SPDX-License-Identifier: MIT */
#include "Combine/CombineQueue.h"
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

static const void *mine_combine_queue_key = &mine_combine_queue_key;

void *mine_combine_lock_create(void) {
    pthread_mutex_t *mutex = calloc(1, sizeof(*mutex));
    if (!mutex || pthread_mutex_init(mutex, NULL) != 0) { free(mutex); return NULL; }
    return mutex;
}
void mine_combine_lock(void *mutex) { if (mutex) pthread_mutex_lock(mutex); }
void mine_combine_unlock(void *mutex) { if (mutex) pthread_mutex_unlock(mutex); }
void mine_combine_lock_destroy(void *mutex) {
    if (!mutex) return;
    pthread_mutex_destroy(mutex);
    free(mutex);
}
void mine_combine_bind_queue(void *queue) {
    if (queue) dispatch_queue_set_specific(queue, mine_combine_queue_key, queue, NULL);
}
void mine_combine_deliver(void *queue, void *context, void (*work)(void *), void (*release)(void *)) {
    if (!work) { if (release) release(context); return; }
    if (!queue || dispatch_get_specific(mine_combine_queue_key) == queue) {
        work(context);
        if (release) release(context);
        return;
    }
    dispatch_async(queue, ^{
        work(context);
        if (release) release(context);
    });
}
void mine_combine_note_object_will_change(void *object) {
    static void (*note)(void *) = NULL;
    static int looked = 0;
    if (!looked) {
        note = dlsym(RTLD_DEFAULT, "mine_hosting_note_object_will_change");
        looked = 1;
    }
    if (note && object) note(object);
}
void *mine_combine_main_queue(void) {
    void *queue = dispatch_get_main_queue();
    mine_combine_bind_queue(queue);
    return queue;
}
void *mine_combine_global_queue(void) {
    void *queue = dispatch_get_global_queue(0, 0);
    mine_combine_bind_queue(queue);
    return queue;
}
void *mine_combine_queue_create(const char *label) {
    void *queue = dispatch_queue_create(label ? label : "combine", DISPATCH_QUEUE_SERIAL);
    mine_combine_bind_queue(queue);
    return queue;
}
void mine_combine_queue_release(void *queue) { if (queue) dispatch_release(queue); }
