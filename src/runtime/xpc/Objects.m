/* SPDX-License-Identifier: MIT */
#import "ObjectsInternal.h"
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

struct _xpc_type_s { const char *name; };
#define XPC_TYPE_DESCRIPTOR(name) const struct _xpc_type_s _xpc_type_##name = {#name}
XPC_TYPE_DESCRIPTOR(activity);
XPC_TYPE_DESCRIPTOR(array);
XPC_TYPE_DESCRIPTOR(bool);
XPC_TYPE_DESCRIPTOR(connection);
XPC_TYPE_DESCRIPTOR(data);
XPC_TYPE_DESCRIPTOR(date);
XPC_TYPE_DESCRIPTOR(dictionary);
XPC_TYPE_DESCRIPTOR(double);
XPC_TYPE_DESCRIPTOR(endpoint);
XPC_TYPE_DESCRIPTOR(error);
XPC_TYPE_DESCRIPTOR(fd);
XPC_TYPE_DESCRIPTOR(int64);
XPC_TYPE_DESCRIPTOR(null);
XPC_TYPE_DESCRIPTOR(shmem);
XPC_TYPE_DESCRIPTOR(string);
XPC_TYPE_DESCRIPTOR(uint64);
XPC_TYPE_DESCRIPTOR(uuid);
#undef XPC_TYPE_DESCRIPTOR

const char *const _xpc_error_key_description = "XPCErrorDescription";
const char *const _xpc_event_key_name = "XPCEventName";

@interface MineXPCConstant : OS_xpc_object @end
@implementation MineXPCConstant
- (instancetype)retain { return self; }
- (oneway void)release {}
- (instancetype)autorelease { return self; }
- (NSUInteger)retainCount { return (NSUInteger)-1; }
@end
@implementation OS_xpc_object
- (void)dealloc {
    if (kind == XPC_TYPE_STRING || kind == XPC_TYPE_DATA)
        free(payload.data.bytes);
    if (kind == XPC_TYPE_FD && payload.fd >= 0)
        close(payload.fd);
    if (kind == XPC_TYPE_ARRAY || kind == XPC_TYPE_DICTIONARY) {
        Collection *c = &payload.collection;
        for (size_t i = 0; i < c->count; ++i) {
            free(c->entries[i].key);
            xpc_release(c->entries[i].object);
        }
        free(c->entries);
    }
    [super dealloc];
}
- (BOOL)isEqual:(id)other { return [other isKindOfClass:[OS_xpc_object class]] && xpc_equal(self, other); }
- (NSUInteger)hash { return xpc_hash(self); }
@end

// Swift imports these data symbols by address and uses objc_retain on them.
extern char constantClass __asm__("_OBJC_CLASS_$_MineXPCConstant");
#define CONSTANT_FIELDS void *isa; xpc_type_t kind; Storage payload
struct _xpc_bool_s { CONSTANT_FIELDS; };
struct _xpc_dictionary_s { CONSTANT_FIELDS; };
typedef struct { CONSTANT_FIELDS; } Constant;
const struct _xpc_bool_s _xpc_bool_true  = {&constantClass, XPC_TYPE_BOOL, {.number = 1}};
const struct _xpc_bool_s _xpc_bool_false = {&constantClass, XPC_TYPE_BOOL, {.number = 0}};
static const Constant nullValue = {&constantClass, XPC_TYPE_NULL, {.number = 0}};
#define ERROR_OBJECT(symbol, text) \
    static const Constant symbol##Message = {&constantClass, XPC_TYPE_STRING, {.data = {(void *)text, sizeof(text)-1}}}; \
    const struct _xpc_dictionary_s _xpc_error_##symbol = {&constantClass, XPC_TYPE_ERROR, {.message = (xpc_object_t)&symbol##Message}}
ERROR_OBJECT(connection_interrupted, "Connection interrupted");
ERROR_OBJECT(connection_invalid, "Connection invalid");
ERROR_OBJECT(termination_imminent, "Termination imminent");
#undef ERROR_OBJECT
#undef CONSTANT_FIELDS

static OS_xpc_object *box(xpc_object_t object) { return (OS_xpc_object *)object; }
static OS_xpc_object *allocate(xpc_type_t kind) {
    OS_xpc_object *v = [OS_xpc_object new];
    if (v) v->kind = kind;
    return v;
}
xpc_type_t xpc_get_type(xpc_object_t object) { return object ? box(object)->kind : NULL; }
const char *xpc_type_get_name(xpc_type_t type) { return type ? type->name : NULL; }
xpc_object_t xpc_retain(xpc_object_t value) { return [value retain]; }
void xpc_release(xpc_object_t value) { [value release]; }
xpc_object_t xpc_null_create(void) { return (xpc_object_t)&nullValue; }
xpc_object_t xpc_bool_create(bool value) { return value ? XPC_BOOL_TRUE : XPC_BOOL_FALSE; }
bool xpc_bool_get_value(xpc_object_t value) { return value == XPC_BOOL_TRUE; }

static xpc_object_t integer(xpc_type_t type, uint64_t number) {
    OS_xpc_object *v = allocate(type);
    if (v) v->payload.number = number;
    return v;
}
xpc_object_t xpc_int64_create(int64_t value) { return integer(XPC_TYPE_INT64, (uint64_t)value); }
xpc_object_t xpc_uint64_create(uint64_t value) { return integer(XPC_TYPE_UINT64, value); }
xpc_object_t xpc_date_create(int64_t value) { return integer(XPC_TYPE_DATE, (uint64_t)value); }
int64_t xpc_int64_get_value(xpc_object_t v) { return xpc_get_type(v)==XPC_TYPE_INT64 ? (int64_t)box(v)->payload.number : 0; }
uint64_t xpc_uint64_get_value(xpc_object_t v) { return xpc_get_type(v)==XPC_TYPE_UINT64 ? box(v)->payload.number : 0; }
int64_t xpc_date_get_value(xpc_object_t v) { return xpc_get_type(v)==XPC_TYPE_DATE ? (int64_t)box(v)->payload.number : 0; }
xpc_object_t xpc_date_create_from_current(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_REALTIME, &ts)) return nil;
    return xpc_date_create((int64_t)ts.tv_sec * 1000000000 + ts.tv_nsec);
}
xpc_object_t xpc_double_create(double number) {
    OS_xpc_object *v = allocate(XPC_TYPE_DOUBLE);
    if (v) v->payload.real = number;
    return v;
}
double xpc_double_get_value(xpc_object_t v) { return xpc_get_type(v)==XPC_TYPE_DOUBLE ? box(v)->payload.real : 0; }

static xpc_object_t bytesObject(xpc_type_t type, const void *bytes, size_t length) {
    size_t storage = length + (type == XPC_TYPE_STRING);
    if (storage < length || (length && !bytes)) return nil;
    OS_xpc_object *v = allocate(type);
    if (!v) return nil;
    void *copy = malloc(storage ? storage : 1);
    if (!copy) { [v release]; return nil; }
    if (length) memcpy(copy, bytes, length);
    if (type == XPC_TYPE_STRING) ((char *)copy)[length] = 0;
    v->payload.data = (Bytes){copy, length};
    return v;
}
xpc_object_t xpc_string_create(const char *s) { return s ? bytesObject(XPC_TYPE_STRING,s,strlen(s)) : nil; }
size_t xpc_string_get_length(xpc_object_t v) { return xpc_get_type(v)==XPC_TYPE_STRING ? box(v)->payload.data.length : 0; }
const char *xpc_string_get_string_ptr(xpc_object_t v) { return xpc_get_type(v)==XPC_TYPE_STRING ? box(v)->payload.data.bytes : NULL; }
xpc_object_t xpc_data_create(const void *bytes, size_t length) { return bytesObject(XPC_TYPE_DATA,bytes,length); }
size_t xpc_data_get_length(xpc_object_t v) { return xpc_get_type(v)==XPC_TYPE_DATA ? box(v)->payload.data.length : 0; }
const void *xpc_data_get_bytes_ptr(xpc_object_t v) { return xpc_get_type(v)==XPC_TYPE_DATA ? box(v)->payload.data.bytes : NULL; }
size_t xpc_data_get_bytes(xpc_object_t v, void *dest, size_t offset, size_t length) {
    size_t size = xpc_data_get_length(v);
    if (!dest || offset >= size) return 0;
    if (length > size - offset) length = size - offset;
    memcpy(dest, (const char *)xpc_data_get_bytes_ptr(v) + offset, length);
    return length;
}
xpc_object_t xpc_uuid_create(const uuid_t value) {
    if (!value) return nil;
    OS_xpc_object *v = allocate(XPC_TYPE_UUID);
    if (v) memcpy(v->payload.uuid, value, sizeof(uuid_t));
    return v;
}
const unsigned char *xpc_uuid_get_bytes(xpc_object_t v) { return xpc_get_type(v)==XPC_TYPE_UUID ? box(v)->payload.uuid : NULL; }
xpc_object_t xpc_fd_create(int fd) {
    int owned = fcntl(fd, F_DUPFD_CLOEXEC, 0);
    if (owned < 0) return nil;
    OS_xpc_object *v = allocate(XPC_TYPE_FD);
    if (!v) { close(owned); return nil; }
    v->payload.fd = owned;
    return v;
}
int xpc_fd_dup(xpc_object_t v) {
    return xpc_get_type(v)==XPC_TYPE_FD ? fcntl(box(v)->payload.fd, F_DUPFD_CLOEXEC, 0) : -1;
}

static Collection *collection(xpc_object_t v, xpc_type_t type) {
    return xpc_get_type(v) == type ? &box(v)->payload.collection : NULL;
}
static size_t keyIndex(const Collection *c, const char *key) {
    for (size_t i = 0; i < c->count; ++i)
        if (!strcmp(c->entries[i].key,key)) return i;
    return c->count;
}
static bool grow(Collection *c) {
    if (c->count < c->capacity) return true;
    if (c->capacity > SIZE_MAX / sizeof(Entry) / 2) return false;
    size_t capacity = c->capacity ? c->capacity * 2 : 4;
    Entry *entries = realloc(c->entries, capacity * sizeof(*entries));
    if (!entries) return false;
    c->entries = entries; c->capacity = capacity;
    return true;
}
// A valid XPC message is an acyclic tree of values; shared subtrees are permitted.
static bool contains(xpc_object_t root, xpc_object_t target) {
    if (root == target) return true;
    xpc_type_t type = xpc_get_type(root);
    if (type != XPC_TYPE_ARRAY && type != XPC_TYPE_DICTIONARY) return false;
    Collection *c = &box(root)->payload.collection;
    for (size_t i = 0; i < c->count; ++i)
        if (contains(c->entries[i].object, target)) return true;
    return false;
}
static bool setArray(xpc_object_t object, size_t index, xpc_object_t value) {
    Collection *c = collection(object,XPC_TYPE_ARRAY);
    if (!c || !value || contains(value,object)) return false;
    if (index == XPC_ARRAY_APPEND) {
        if (!grow(c)) return false;
        c->entries[c->count++] = (Entry){NULL,xpc_retain(value)};
        return true;
    }
    if (index >= c->count) return false;
    xpc_object_t old = c->entries[index].object;
    c->entries[index].object = xpc_retain(value);
    xpc_release(old);
    return true;
}
static bool setDictionary(xpc_object_t object, const char *key, xpc_object_t value) {
    Collection *c = collection(object,XPC_TYPE_DICTIONARY);
    if (!c || !key || (value && contains(value,object))) return false;
    size_t i = keyIndex(c,key);
    if (i == c->count) {
        if (!value) return true;
        if (!grow(c)) return false;
        char *copy = strdup(key);
        if (!copy) return false;
        c->entries[c->count++] = (Entry){copy,xpc_retain(value)};
        return true;
    }
    xpc_object_t old = c->entries[i].object;
    if (value) c->entries[i].object = xpc_retain(value);
    else {
        free(c->entries[i].key);
        --c->count;
        if (i < c->count) memmove(c->entries+i,c->entries+i+1,(c->count-i)*sizeof(Entry));
    }
    xpc_release(old);
    return true;
}
bool mine_xpc_append_value(xpc_object_t array, xpc_object_t value) {
    return setArray(array, XPC_ARRAY_APPEND, value);
}
bool mine_xpc_set_value(xpc_object_t dictionary, const char *key, xpc_object_t value) {
    return setDictionary(dictionary, key, value);
}
xpc_object_t xpc_array_create(const xpc_object_t *values, size_t count) {
    if (count && !values) return nil;
    xpc_object_t a = allocate(XPC_TYPE_ARRAY);
    for (size_t i = 0; i < count; ++i)
        if (!setArray(a,XPC_ARRAY_APPEND,values[i])) { xpc_release(a); return nil; }
    return a;
}
xpc_object_t xpc_array_create_empty(void) { return xpc_array_create(NULL,0); }
size_t xpc_array_get_count(xpc_object_t v) { Collection *c=collection(v,XPC_TYPE_ARRAY); return c ? c->count : 0; }
xpc_object_t xpc_array_get_value(xpc_object_t v, size_t i) {
    Collection *c = collection(v,XPC_TYPE_ARRAY);
    return c && i < c->count ? c->entries[i].object : nil;
}
void xpc_array_set_value(xpc_object_t v, size_t i, xpc_object_t value) { setArray(v,i,value); }
void xpc_array_append_value(xpc_object_t v, xpc_object_t value) { setArray(v,XPC_ARRAY_APPEND,value); }
bool xpc_array_apply(xpc_object_t v, xpc_array_applier_t visit) {
    Collection *c = collection(v,XPC_TYPE_ARRAY);
    if (!c || !visit) return false;
    for (size_t i=0; i<c->count; ++i) if (!visit(i,c->entries[i].object)) return false;
    return true;
}
xpc_object_t xpc_dictionary_create(const char *const *keys, const xpc_object_t *values, size_t count) {
    if (count && (!keys || !values)) return nil;
    xpc_object_t d = allocate(XPC_TYPE_DICTIONARY);
    for (size_t i=0; i<count; ++i)
        if (!values[i] || !setDictionary(d,keys[i],values[i])) { xpc_release(d); return nil; }
    return d;
}
xpc_object_t xpc_dictionary_create_empty(void) { return xpc_dictionary_create(NULL,NULL,0); }
size_t xpc_dictionary_get_count(xpc_object_t v) {
    if (xpc_get_type(v)==XPC_TYPE_ERROR) return 1;
    Collection *c=collection(v,XPC_TYPE_DICTIONARY);
    return c ? c->count : 0;
}
xpc_object_t xpc_dictionary_get_value(xpc_object_t v, const char *key) {
    if (!key) return nil;
    if (xpc_get_type(v)==XPC_TYPE_ERROR)
        return !strcmp(key,XPC_ERROR_KEY_DESCRIPTION) ? box(v)->payload.message : nil;
    Collection *c = collection(v,XPC_TYPE_DICTIONARY);
    if (!c) return nil;
    size_t i = keyIndex(c,key);
    return i < c->count ? c->entries[i].object : nil;
}
void xpc_dictionary_set_value(xpc_object_t v,const char *key,xpc_object_t value) { setDictionary(v,key,value); }
bool xpc_dictionary_apply(xpc_object_t v,xpc_dictionary_applier_t visit) {
    if (!visit) return false;
    if (xpc_get_type(v)==XPC_TYPE_ERROR) return visit(XPC_ERROR_KEY_DESCRIPTION,box(v)->payload.message);
    Collection *c=collection(v,XPC_TYPE_DICTIONARY);
    if (!c) return false;
    for (size_t i=0; i<c->count; ++i)
        if (!visit(c->entries[i].key,c->entries[i].object)) return false;
    return true;
}
xpc_object_t xpc_copy(xpc_object_t v) {
    xpc_type_t type=xpc_get_type(v);
    if (type!=XPC_TYPE_ARRAY && type!=XPC_TYPE_DICTIONARY) return xpc_retain(v);
    xpc_object_t copy=allocate(type);
    Collection *c=&box(v)->payload.collection;
    for (size_t i=0; i<c->count; ++i) {
        xpc_object_t child=xpc_copy(c->entries[i].object);
        bool ok=child && (type==XPC_TYPE_ARRAY ? setArray(copy,XPC_ARRAY_APPEND,child)
                                               : setDictionary(copy,c->entries[i].key,child));
        xpc_release(child);
        if (!ok) { xpc_release(copy); return nil; }
    }
    return copy;
}
bool xpc_equal(xpc_object_t a, xpc_object_t b) {
    if (a==b) return true;
    xpc_type_t type=xpc_get_type(a);
    if (!type || type!=xpc_get_type(b)) return false;
    Storage *x=&box(a)->payload, *y=&box(b)->payload;
    if (type==XPC_TYPE_STRING || type==XPC_TYPE_DATA)
        return x->data.length==y->data.length && !memcmp(x->data.bytes,y->data.bytes,x->data.length);
    if (type==XPC_TYPE_UUID) return !memcmp(x->uuid,y->uuid,16);
    if (type==XPC_TYPE_DOUBLE) return x->real==y->real;
    if (type==XPC_TYPE_UINT64 || type==XPC_TYPE_INT64 || type==XPC_TYPE_DATE) return x->number==y->number;
    if (type!=XPC_TYPE_ARRAY && type!=XPC_TYPE_DICTIONARY) return false;
    if (x->collection.count!=y->collection.count) return false;
    for (size_t i=0; i<x->collection.count; ++i) {
        Entry entry=x->collection.entries[i];
        xpc_object_t other = type==XPC_TYPE_ARRAY ? y->collection.entries[i].object
                                                   : xpc_dictionary_get_value(b,entry.key);
        if (!xpc_equal(entry.object,other)) return false;
    }
    return true;
}
static size_t hashBytes(const void *bytes, size_t length, size_t hash) {
    const unsigned char *p=bytes;
    for (size_t i=0; i<length; ++i) hash=(hash^p[i])*UINT64_C(1099511628211);
    return hash;
}
size_t xpc_hash(xpc_object_t v) {
    xpc_type_t type=xpc_get_type(v);
    if (!type) return 0;
    Storage *p=&box(v)->payload;
    size_t h=hashBytes(type->name,strlen(type->name),UINT64_C(14695981039346656037));
    if (type==XPC_TYPE_STRING || type==XPC_TYPE_DATA) return hashBytes(p->data.bytes,p->data.length,h);
    if (type==XPC_TYPE_UUID) return hashBytes(p->uuid,16,h);
    if (type==XPC_TYPE_DOUBLE) {
        double normalized=p->real==0 ? 0 : p->real;
        return hashBytes(&normalized,sizeof(normalized),h);
    }
    if (type==XPC_TYPE_UINT64 || type==XPC_TYPE_INT64 || type==XPC_TYPE_DATE || type==XPC_TYPE_BOOL)
        return hashBytes(&p->number,sizeof(p->number),h);
    if (type!=XPC_TYPE_ARRAY && type!=XPC_TYPE_DICTIONARY) return h^(uintptr_t)v;
    for (size_t i=0; i<p->collection.count; ++i) {
        Entry entry=p->collection.entries[i];
        size_t child=xpc_hash(entry.object);
        if (type==XPC_TYPE_DICTIONARY) h ^= hashBytes(entry.key,strlen(entry.key),child);
        else h = hashBytes(&child,sizeof(child),h);
    }
    return h;
}

#define SCALAR_ACCESSORS(container, keytype, suffix, ctype, getter, create) \
ctype xpc_##container##_get_##suffix(xpc_object_t v, keytype key) { \
    return getter(xpc_##container##_get_value(v,key)); \
} \
void xpc_##container##_set_##suffix(xpc_object_t v, keytype key, ctype data) { \
    xpc_object_t object=create(data); \
    if (object) { xpc_##container##_set_value(v,key,object); xpc_release(object); } \
}
#define COLLECTION_ACCESSORS(container,keytype) \
SCALAR_ACCESSORS(container,keytype,bool,bool,xpc_bool_get_value,xpc_bool_create) \
SCALAR_ACCESSORS(container,keytype,int64,int64_t,xpc_int64_get_value,xpc_int64_create) \
SCALAR_ACCESSORS(container,keytype,uint64,uint64_t,xpc_uint64_get_value,xpc_uint64_create) \
SCALAR_ACCESSORS(container,keytype,date,int64_t,xpc_date_get_value,xpc_date_create) \
SCALAR_ACCESSORS(container,keytype,double,double,xpc_double_get_value,xpc_double_create) \
SCALAR_ACCESSORS(container,keytype,string,const char *,xpc_string_get_string_ptr,xpc_string_create) \
SCALAR_ACCESSORS(container,keytype,uuid,const unsigned char *,xpc_uuid_get_bytes,xpc_uuid_create) \
const void *xpc_##container##_get_data(xpc_object_t v, keytype key, size_t *len) { \
    xpc_object_t value=xpc_##container##_get_value(v,key); \
    if (len) *len=xpc_data_get_length(value); \
    return xpc_data_get_bytes_ptr(value); \
} \
void xpc_##container##_set_data(xpc_object_t v, keytype key, const void *data, size_t len) { \
    xpc_object_t value=xpc_data_create(data,len); \
    if (value) { xpc_##container##_set_value(v,key,value); xpc_release(value); } \
} \
int xpc_##container##_dup_fd(xpc_object_t v, keytype key) { \
    return xpc_fd_dup(xpc_##container##_get_value(v,key)); \
} \
void xpc_##container##_set_fd(xpc_object_t v, keytype key, int fd) { \
    xpc_object_t value=xpc_fd_create(fd); \
    if (value) { xpc_##container##_set_value(v,key,value); xpc_release(value); } \
} \
xpc_object_t xpc_##container##_get_array(xpc_object_t v, keytype key) { \
    xpc_object_t child=xpc_##container##_get_value(v,key);return xpc_get_type(child)==XPC_TYPE_ARRAY ? child : nil; \
} \
xpc_object_t xpc_##container##_get_dictionary(xpc_object_t v, keytype key) { \
    xpc_object_t child=xpc_##container##_get_value(v,key);return xpc_get_type(child)==XPC_TYPE_DICTIONARY ? child : nil; \
}
COLLECTION_ACCESSORS(array,size_t)
COLLECTION_ACCESSORS(dictionary,const char *)
