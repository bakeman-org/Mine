/* SPDX-License-Identifier: MIT */
#include <asl.h>
#include <errno.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct ASLAttribute {
    struct ASLAttribute *next;
    char *key, *value;
} ASLAttribute;

struct mine_asl_object {
    ASLAttribute *attributes;
    unsigned references;
    uint32_t type, options;
    int filter;
};

asl_object_t asl_new(uint32_t type) {
    if (type != ASL_TYPE_MSG && type != ASL_TYPE_QUERY && type != ASL_TYPE_CLIENT) { errno = EINVAL; return NULL; }
    asl_object_t object = calloc(1, sizeof(*object));
    if (object) {
        object->type = type;
        object->references = 1;
        object->filter = ASL_FILTER_MASK_UPTO(ASL_LEVEL_NOTICE);
    }
    return object;
}
asl_object_t asl_retain(asl_object_t object) {
    if (object) __atomic_add_fetch(&object->references, 1, __ATOMIC_RELAXED);
    return object;
}
void asl_release(asl_object_t object) {
    if (!object || __atomic_sub_fetch(&object->references, 1, __ATOMIC_ACQ_REL)) return;
    ASLAttribute *attribute = object->attributes;
    while (attribute) {
        ASLAttribute *next = attribute->next;
        free(attribute->key); free(attribute->value); free(attribute);
        attribute = next;
    }
    free(object);
}
void asl_free(asl_object_t object) { asl_release(object); }
uint32_t asl_get_type(asl_object_t object) { return object ? object->type : ASL_TYPE_UNDEF; }

static ASLAttribute **findAttribute(asl_object_t object, const char *key) {
    ASLAttribute **slot = &object->attributes;
    while (*slot && strcmp((*slot)->key, key)) slot = &(*slot)->next;
    return slot;
}
int asl_set(asl_object_t object, const char *key, const char *value) {
    if (!object || !key || !*key) { errno = EINVAL; return -1; }
    char *owned = value ? strdup(value) : NULL;
    if (value && !owned) return -1;
    ASLAttribute **slot = findAttribute(object, key);
    ASLAttribute *attribute = *slot;
    if (!attribute) {
        attribute = calloc(1, sizeof(*attribute));
        if (!attribute || !(attribute->key = strdup(key))) { free(owned); free(attribute); return -1; }
        *slot = attribute;
    }
    free(attribute->value);
    attribute->value = owned;
    return 0;
}
int asl_unset(asl_object_t object, const char *key) {
    if (!object || !key || !*key) { errno = EINVAL; return -1; }
    ASLAttribute **slot = findAttribute(object, key), *attribute = *slot;
    if (attribute) {
        *slot = attribute->next;
        free(attribute->key); free(attribute->value); free(attribute);
    }
    return 0;
}
const char *asl_get(asl_object_t object, const char *key) {
    ASLAttribute *attribute = object && key ? *findAttribute(object, key) : NULL;
    return attribute ? attribute->value : NULL;
}
const char *asl_key(asl_object_t object, uint32_t index) {
    ASLAttribute *attribute = object ? object->attributes : NULL;
    while (attribute && index--) attribute = attribute->next;
    return attribute ? attribute->key : NULL;
}
aslclient asl_open(const char *identity, const char *facility, uint32_t options) {
    aslclient client = asl_new(ASL_TYPE_CLIENT);
    if (!client) return NULL;
    if ((identity && asl_set(client, ASL_KEY_SENDER, identity)) ||
        (facility && asl_set(client, ASL_KEY_FACILITY, facility))) { asl_release(client); return NULL; }
    client->options = options;
    return client;
}
void asl_close(aslclient client) { asl_release(client); }
int asl_set_filter(aslclient client, int filter) {
    if (!client || client->type != ASL_TYPE_CLIENT) { errno = EINVAL; return -1; }
    return __atomic_exchange_n(&client->filter, filter, __ATOMIC_RELAXED);
}

static const char *messageAttribute(asl_object_t client, asl_object_t message, const char *key) {
    const char *attribute = asl_get(message, key);
    return attribute ? attribute : asl_get(client, key);
}
static void formatASL(char *entry, size_t capacity, asl_object_t client, asl_object_t message, int level, const char *text) {
    const char *sender = messageAttribute(client, message, ASL_KEY_SENDER);
    const char *facility = messageAttribute(client, message, ASL_KEY_FACILITY);
    int written = snprintf(entry, capacity, "[mine.asl %s/%s level=%d] %s",
                           sender ?: "app", facility ?: "user", level, text ?: "");
    if (written < 0) { entry[0] = 0; return; }
    size_t length = (size_t)written;
    for (ASLAttribute *a = message ? message->attributes : NULL; a && length < capacity - 1; a = a->next) {
        if (strcmp(a->key, ASL_KEY_MSG) && strcmp(a->key, ASL_KEY_LEVEL) && strcmp(a->key, ASL_KEY_SENDER) &&
            strcmp(a->key, ASL_KEY_FACILITY) && strcmp(a->key, ASL_KEY_READ_UID) && strcmp(a->key, ASL_KEY_READ_GID)) {
            written = snprintf(entry + length, capacity - length, " %s=%s", a->key, a->value ?: "");
            if (written < 0) break;
            length += (size_t)written;
        }
    }
}
static int sendASL(asl_object_t client, asl_object_t message, int level, const char *text) {
    if (level < 0 || level > 7 || (client && client->type != ASL_TYPE_CLIENT) ||
        (message && message->type != ASL_TYPE_MSG)) { errno = EINVAL; return -1; }
    int filter = client ? __atomic_load_n(&client->filter, __ATOMIC_RELAXED) : ASL_FILTER_MASK_UPTO(ASL_LEVEL_NOTICE);
    bool localOutput = client && (client->options & ASL_OPT_STDERR);
    bool systemOutput = (filter & ASL_FILTER_MASK(level)) && !(client && (client->options & ASL_OPT_NO_REMOTE));
    const char *readUID = asl_get(message, ASL_KEY_READ_UID), *readGID = asl_get(message, ASL_KEY_READ_GID);
    if ((readUID && strcmp(readUID, "-1")) || (readGID && strcmp(readGID, "-1"))) {
        if (systemOutput && !localOutput) { errno = ENOTSUP; return -1; }
        systemOutput = false;
    }
    if (!localOutput && !systemOutput) return 0;
    char entry[8192];
    formatASL(entry, sizeof(entry), client, message, level, text);
    if (localOutput && fprintf(stderr, "%s\n", entry) < 0) return -1;
    if (systemOutput) syslog(LOG_USER | level, "%s", entry);
    return 0;
}
int asl_send(asl_object_t client, asl_object_t message) {
    const char *priority = asl_get(message, ASL_KEY_LEVEL);
    int level = priority && priority[0] >= '0' && priority[0] <= '7' && !priority[1] ? priority[0] - '0' : ASL_LEVEL_NOTICE;
    if (!message) { errno = EINVAL; return -1; }
    return sendASL(client, message, level, asl_get(message, ASL_KEY_MSG));
}
int asl_vlog(asl_object_t client, asl_object_t message, int level, const char *format, va_list arguments) {
    if (!format) return sendASL(client, message, level, asl_get(message, ASL_KEY_MSG));
    char *text = NULL;
    if (vasprintf(&text, format, arguments) < 0) return -1;
    int result = sendASL(client, message, level, text);
    free(text);
    return result;
}
int asl_log(asl_object_t client, asl_object_t message, int level, const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    int result = asl_vlog(client, message, level, format, arguments);
    va_end(arguments);
    return result;
}
