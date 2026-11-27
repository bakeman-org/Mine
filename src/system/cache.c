/* SPDX-License-Identifier: MIT */
#include <cache.h>
#include <errno.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

typedef struct CacheValue CacheValue;
typedef struct CacheKey {
    struct CacheKey *next, **back, *nextKey, **backKey;
    uintptr_t hash;
    void *key;
    CacheValue *value;
} CacheKey;

struct CacheValue {
    CacheValue *next, **back, *older, *newer;
    CacheKey *firstKey;
    void *value;
    size_t clients;
    cache_cost_t cost;
    bool idle;
};

struct cache_s {
    pthread_mutex_t lock;
    cache_attributes_t attrs;
    char *name;
    CacheKey **keys;
    CacheValue **values;
    size_t capacity, keyCount, valueCount, idleCount;
    unsigned __int128 idleCost;
    CacheValue *oldest, *newest;
};

static uintptr_t pointerHash(const void *pointer) {
    uintptr_t value = (uintptr_t)pointer;
    return (value >> 3) ^ (value >> 19);
}
static uintptr_t keyHash(cache_t *cache, void *key) {
    if (cache->attrs.key_hash_cb) return cache->attrs.key_hash_cb(key, cache->attrs.user_data);
    return cache->attrs.key_is_equal_cb ? 0 : pointerHash(key);
}
static CacheKey *findKey(cache_t *cache, void *key, uintptr_t hash) {
    for (CacheKey *item = cache->keys[hash & (cache->capacity - 1)]; item; item = item->next)
        if (item->hash == hash && (item->key == key || (cache->attrs.key_is_equal_cb &&
            cache->attrs.key_is_equal_cb(item->key, key, cache->attrs.user_data)))) return item;
    return NULL;
}
static CacheValue *findValue(cache_t *cache, void *value) {
    for (CacheValue *item = cache->values[pointerHash(value) & (cache->capacity - 1)]; item; item = item->next)
        if (item->value == value) return item;
    return NULL;
}
static void linkKey(CacheKey **slot, CacheKey *key) {
    key->next = *slot;
    if (key->next) key->next->back = &key->next;
    key->back = slot;
    *slot = key;
}
static void linkValue(CacheValue **slot, CacheValue *value) {
    value->next = *slot;
    if (value->next) value->next->back = &value->next;
    value->back = slot;
    *slot = value;
}
static bool resize(cache_t *cache, size_t capacity) {
    if (capacity > SIZE_MAX / sizeof(void *)) return false;
    CacheKey **keys = calloc(capacity, sizeof(*keys));
    CacheValue **values = calloc(capacity, sizeof(*values));
    if (!keys || !values) { free(keys); free(values); return false; }
    for (size_t i = 0; i < cache->capacity; ++i) {
        for (CacheKey *item = cache->keys[i], *next; item; item = next) {
            next = item->next;
            linkKey(&keys[item->hash & (capacity - 1)], item);
        }
        for (CacheValue *item = cache->values[i], *next; item; item = next) {
            next = item->next;
            linkValue(&values[pointerHash(item->value) & (capacity - 1)], item);
        }
    }
    free(cache->keys); free(cache->values);
    cache->keys = keys; cache->values = values; cache->capacity = capacity;
    return true;
}
static void leaveIdle(cache_t *cache, CacheValue *value) {
    if (!value->idle) return;
    if (value->older) value->older->newer = value->newer;
    else cache->oldest = value->newer;
    if (value->newer) value->newer->older = value->older;
    else cache->newest = value->older;
    value->newer = value->older = NULL;
    value->idle = false;
    cache->idleCost -= value->cost;
    --cache->idleCount;
}
static void enterIdle(cache_t *cache, CacheValue *value) {
    value->older = cache->newest;
    if (cache->newest) cache->newest->newer = value;
    else cache->oldest = value;
    cache->newest = value;
    value->idle = true;
    cache->idleCost += value->cost;
    ++cache->idleCount;
}
static void dropKey(cache_t *cache, CacheKey *key) {
    *key->back = key->next;
    if (key->next) key->next->back = key->back;
    *key->backKey = key->nextKey;
    if (key->nextKey) key->nextKey->backKey = key->backKey;
    if (cache->attrs.key_release_cb) cache->attrs.key_release_cb(key->key, cache->attrs.user_data);
    --cache->keyCount;
    free(key);
}
static void dropValue(cache_t *cache, CacheValue *value) {
    leaveIdle(cache, value);
    while (value->firstKey) dropKey(cache, value->firstKey);
    *value->back = value->next;
    if (value->next) value->next->back = value->back;
    if (value->value && cache->attrs.value_release_cb)
        cache->attrs.value_release_cb(value->value, cache->attrs.user_data);
    --cache->valueCount;
    free(value);
}
static void trimIdle(cache_t *cache) {
    // Keep warm entries bounded. Referenced values are never evicted.
    while (cache->idleCount > 4096 || cache->idleCost > 64u * 1024u * 1024u)
        dropValue(cache, cache->oldest);
}
static bool prepareValue(cache_t *cache, CacheValue *value) {
    if (!value->idle) return true;
    if (value->value && cache->attrs.value_make_nonpurgeable_cb &&
        !cache->attrs.value_make_nonpurgeable_cb(value->value, cache->attrs.user_data)) {
        dropValue(cache, value);
        return false;
    }
    leaveIdle(cache, value);
    return true;
}

int cache_create(const char *name, const cache_attributes_t *attrs, cache_t **output) {
    if (!name || !attrs || !output || (attrs->version != CACHE_ATTRIBUTES_VERSION_1 &&
        attrs->version != CACHE_ATTRIBUTES_VERSION_2)) return EINVAL;
    *output = NULL;
    cache_t *cache = calloc(1, sizeof(*cache));
    if (!cache) return ENOMEM;
    cache->name = strdup(name);
    if (!cache->name || !resize(cache, 16)) { free(cache->name); free(cache); return ENOMEM; }
    int error = pthread_mutex_init(&cache->lock, NULL);
    if (error) { free(cache->keys); free(cache->values); free(cache->name); free(cache); return error; }
    size_t size = attrs->version == CACHE_ATTRIBUTES_VERSION_1 ? offsetof(cache_attributes_t, value_retain_cb) : sizeof(*attrs);
    memcpy(&cache->attrs, attrs, size);
    *output = cache;
    return 0;
}
int cache_set_and_retain(cache_t *cache, void *key, void *data, cache_cost_t cost) {
    if (!cache || !key) return EINVAL;
    pthread_mutex_lock(&cache->lock);
    uintptr_t hash = keyHash(cache, key);
    CacheValue *value = findValue(cache, data);
    CacheKey *item = calloc(1, sizeof(*item));
    CacheValue *created = value ? NULL : calloc(1, sizeof(*created));
    int result = ENOMEM;
    if (!item || (!value && !created)) goto done;
    if ((cache->keyCount >= cache->capacity - cache->capacity / 4 ||
         cache->valueCount >= cache->capacity - cache->capacity / 4) &&
         (cache->capacity > SIZE_MAX / 2 || !resize(cache, cache->capacity * 2))) goto done;
    void *ownedKey = key;
    if (cache->attrs.key_retain_cb) {
        ownedKey = NULL;
        cache->attrs.key_retain_cb(key, &ownedKey, cache->attrs.user_data);
        if (!ownedKey) goto done;
    }
    if (value && (!prepareValue(cache, value) || value->clients == SIZE_MAX)) {
        if (cache->attrs.key_release_cb) cache->attrs.key_release_cb(ownedKey, cache->attrs.user_data);
        result = ENOENT;
        goto done;
    }
    if (!value) {
        value = created;
        created = NULL;
        value->value = data;
        if (data && cache->attrs.value_retain_cb) cache->attrs.value_retain_cb(data, cache->attrs.user_data);
        linkValue(&cache->values[pointerHash(data) & (cache->capacity - 1)], value);
        ++cache->valueCount;
    }
    CacheKey *previous = findKey(cache, key, hash);
    item->key = ownedKey;
    item->hash = hash;
    item->value = value;
    item->nextKey = value->firstKey;
    if (item->nextKey) item->nextKey->backKey = &item->nextKey;
    item->backKey = &value->firstKey;
    value->firstKey = item;
    linkKey(&cache->keys[hash & (cache->capacity - 1)], item);
    ++cache->keyCount;
    item = NULL;
    value->cost = cost;
    if (data) ++value->clients;
    else enterIdle(cache, value);
    if (previous) {
        CacheValue *old = previous->value;
        dropKey(cache, previous);
        if (!old->firstKey && !old->clients) dropValue(cache, old);
    }
    trimIdle(cache);
    result = 0;
done:
    free(item); free(created);
    pthread_mutex_unlock(&cache->lock);
    return result;
}
int cache_get_and_retain(cache_t *cache, void *key, void **output) {
    if (!cache || !key || !output) return EINVAL;
    pthread_mutex_lock(&cache->lock);
    CacheKey *item = findKey(cache, key, keyHash(cache, key));
    int result = ENOENT;
    if (item && prepareValue(cache, item->value)) {
        CacheValue *value = item->value;
        if (value->clients == SIZE_MAX) result = EOVERFLOW;
        else {
            if (value->value) ++value->clients;
            else enterIdle(cache, value);
            *output = value->value;
            result = 0;
        }
    }
    pthread_mutex_unlock(&cache->lock);
    return result;
}
int cache_release_value(cache_t *cache, void *data) {
    if (!cache || !data) return EINVAL;
    pthread_mutex_lock(&cache->lock);
    CacheValue *value = findValue(cache, data);
    if (!value || !value->clients) { pthread_mutex_unlock(&cache->lock); return ENOENT; }
    if (!--value->clients) {
        if (!value->firstKey) dropValue(cache, value);
        else {
            if (cache->attrs.value_make_purgeable_cb)
                cache->attrs.value_make_purgeable_cb(data, cache->attrs.user_data);
            enterIdle(cache, value);
            trimIdle(cache);
        }
    }
    pthread_mutex_unlock(&cache->lock);
    return 0;
}
int cache_remove(cache_t *cache, void *key) {
    if (!cache || !key) return EINVAL;
    pthread_mutex_lock(&cache->lock);
    CacheKey *item = findKey(cache, key, keyHash(cache, key));
    if (!item) { pthread_mutex_unlock(&cache->lock); return ENOENT; }
    CacheValue *value = item->value;
    dropKey(cache, item);
    if (!value->firstKey && !value->clients) dropValue(cache, value);
    pthread_mutex_unlock(&cache->lock);
    return 0;
}
static void removeAll(cache_t *cache) {
    for (size_t i = 0; i < cache->capacity; ++i) {
        while (cache->keys[i]) {
            CacheKey *item = cache->keys[i];
            CacheValue *value = item->value;
            dropKey(cache, item);
            if (!value->firstKey && !value->clients) dropValue(cache, value);
        }
    }
}
int cache_remove_all(cache_t *cache) {
    if (!cache) return EINVAL;
    pthread_mutex_lock(&cache->lock);
    removeAll(cache);
    pthread_mutex_unlock(&cache->lock);
    return 0;
}
int cache_destroy(cache_t *cache) {
    if (!cache) return EINVAL;
    pthread_mutex_lock(&cache->lock);
    removeAll(cache);
    bool inUse = cache->valueCount != 0;
    pthread_mutex_unlock(&cache->lock);
    if (inUse) return EAGAIN;
    pthread_mutex_destroy(&cache->lock);
    free(cache->keys); free(cache->values); free(cache->name); free(cache);
    return 0;
}
