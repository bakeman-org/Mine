/* SPDX-License-Identifier: MIT */
#pragma once
#import <xpc/xpc.h>

typedef struct { char *key; xpc_object_t object; } Entry;
typedef struct { Entry *entries; size_t count, capacity; } Collection;
typedef struct { void *bytes; size_t length; } Bytes;
typedef union {
    uint64_t number;
    double real;
    Bytes data;
    Collection collection;
    unsigned char uuid[16];
    xpc_object_t message;
    int fd;
} Storage;

@interface OS_xpc_object : NSObject <OS_xpc_object> {
@public
    xpc_type_t kind;
    Storage payload;
}
@end

__attribute__((visibility("hidden")))
bool mine_xpc_append_value(xpc_object_t, xpc_object_t);
__attribute__((visibility("hidden")))
bool mine_xpc_set_value(xpc_object_t, const char *, xpc_object_t);
