/* SPDX-License-Identifier: MIT -- queue delivery for the guest Combine subset. */
#pragma once
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
void *mine_combine_lock_create(void);
void mine_combine_lock(void *);
void mine_combine_unlock(void *);
void mine_combine_lock_destroy(void *);
/* queue NULL delivers on the calling thread. A bound queue delivers inline when already current. */
void mine_combine_bind_queue(void *queue);
void mine_combine_deliver(void *queue, void *context, void (*work)(void *), void (*release)(void *));
void mine_combine_note_object_will_change(void *object);
void *mine_combine_main_queue(void);
void *mine_combine_global_queue(void);
void *mine_combine_queue_create(const char *label);
void mine_combine_queue_release(void *queue);
#ifdef __cplusplus
}
#endif
