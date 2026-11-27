/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct cache_s cache_t;
typedef size_t cache_cost_t;
typedef uintptr_t (*cache_key_hash_cb_t)(void *, void *);
typedef bool (*cache_key_is_equal_cb_t)(void *, void *, void *);
typedef void (*cache_key_retain_cb_t)(void *, void **, void *);
typedef void (*cache_release_cb_t)(void *, void *);
typedef void (*cache_value_retain_cb_t)(void *, void *);
typedef bool (*cache_value_make_nonpurgeable_cb_t)(void *, void *);
typedef void (*cache_value_make_purgeable_cb_t)(void *, void *);

#define CACHE_ATTRIBUTES_VERSION_1 1
#define CACHE_ATTRIBUTES_VERSION_2 2
typedef struct cache_attributes_s {
    uint32_t version;
    cache_key_hash_cb_t key_hash_cb;
    cache_key_is_equal_cb_t key_is_equal_cb;
    cache_key_retain_cb_t key_retain_cb;
    cache_release_cb_t key_release_cb;
    cache_release_cb_t value_release_cb;
    cache_value_make_nonpurgeable_cb_t value_make_nonpurgeable_cb;
    cache_value_make_purgeable_cb_t value_make_purgeable_cb;
    void *user_data;
    cache_value_retain_cb_t value_retain_cb;
} cache_attributes_t;

#ifdef __cplusplus
extern "C" {
#endif
int cache_create(const char *, const cache_attributes_t *, cache_t **);
int cache_set_and_retain(cache_t *, void *, void *, cache_cost_t);
int cache_get_and_retain(cache_t *, void *, void **);
int cache_release_value(cache_t *, void *);
int cache_remove(cache_t *, void *);
int cache_remove_all(cache_t *);
int cache_destroy(cache_t *);
#ifdef __cplusplus
}
#endif
