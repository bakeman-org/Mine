/* SPDX-License-Identifier: MIT */
#import "ObjectsInternal.h"
#import "Wire.h"
#include <mine/xpc_transport.h>
#include <stdlib.h>
#include <string.h>

// This format is byte-oriented and shared by the x86_64 and ARM64 Mine guests.
// It is independent of the guest's native ObjC object layouts.
enum WireType {
    WireNull, WireFalse, WireTrue, WireSigned, WireUnsigned, WireDate,
    WireDouble, WireString, WireData, WireUUID, WireArray, WireDictionary
};
enum { HeaderBytes = 16, DepthLimit = 64, NodeLimit = 16384 };
static const unsigned char wireMagic[4] = {'M', 'I', 'X', 1};

typedef struct {
    MineXPCPacket packet;
    size_t capacity, nodes;
} Writer;
typedef struct {
    const unsigned char *next;
    size_t left, nodes;
} Reader;

static bool writeBytes(Writer *writer, const void *bytes, size_t length) {
    MineXPCPacket *packet = &writer->packet;
    if (length > MINE_XPC_MAX_FRAME - packet->size) return false;
    size_t required = packet->size + length;
    if (required > writer->capacity) {
        size_t capacity = writer->capacity ? writer->capacity * 2 : 512;
        if (capacity < required) capacity = required;
        if (capacity > MINE_XPC_MAX_FRAME) capacity = MINE_XPC_MAX_FRAME;
        unsigned char *data = realloc(packet->data, capacity);
        if (!data) return false;
        packet->data = data;
        writer->capacity = capacity;
    }
    if (length) memcpy(packet->data + packet->size, bytes, length);
    packet->size = (uint32_t)required;
    return true;
}

static void bigEndian(unsigned char *bytes, uint64_t number, size_t width) {
    while (width) {
        bytes[--width] = (unsigned char)number;
        number >>= 8;
    }
}

static uint64_t readBigEndian(const unsigned char *bytes, size_t width) {
    uint64_t number = 0;
    for (size_t i = 0; i < width; i++) number = (number << 8) | bytes[i];
    return number;
}

static bool writeNumber(Writer *writer, uint64_t number, size_t width) {
    unsigned char bytes[8];
    bigEndian(bytes, number, width);
    return writeBytes(writer, bytes, width);
}

static bool writeVariable(Writer *writer, const void *data, size_t length) {
    return length <= UINT32_MAX && writeNumber(writer, length, 4) && writeBytes(writer, data, length);
}

static bool writeValue(Writer *writer, xpc_object_t value, unsigned depth) {
    if (!value || depth >= DepthLimit || ++writer->nodes > NodeLimit) return false;
    const OS_xpc_object *object = (OS_xpc_object *)value;
    const Storage *storage = &object->payload;
    xpc_type_t type = xpc_get_type(value);
    if (type == XPC_TYPE_NULL) return writeNumber(writer, WireNull, 1);
    if (type == XPC_TYPE_BOOL)
        return writeNumber(writer, xpc_bool_get_value(value) ? WireTrue : WireFalse, 1);
    if (type == XPC_TYPE_INT64 || type == XPC_TYPE_UINT64 || type == XPC_TYPE_DATE) {
        enum WireType tag = type == XPC_TYPE_INT64 ? WireSigned :
                            type == XPC_TYPE_UINT64 ? WireUnsigned : WireDate;
        return writeNumber(writer, tag, 1) && writeNumber(writer, storage->number, 8);
    }
    if (type == XPC_TYPE_DOUBLE) {
        uint64_t bits;
        memcpy(&bits, &storage->real, sizeof(bits));
        return writeNumber(writer, WireDouble, 1) && writeNumber(writer, bits, 8);
    }
    if (type == XPC_TYPE_DATA || type == XPC_TYPE_STRING) {
        enum WireType tag = type == XPC_TYPE_DATA ? WireData : WireString;
        return writeNumber(writer, tag, 1) &&
               writeVariable(writer, storage->data.bytes, storage->data.length);
    }
    if (type == XPC_TYPE_UUID)
        return writeNumber(writer, WireUUID, 1) && writeBytes(writer, storage->uuid, 16);

    bool dictionary = type == XPC_TYPE_DICTIONARY;
    if (!dictionary && type != XPC_TYPE_ARRAY) return false;
    const Collection *items = &storage->collection;
    if (items->count > NodeLimit - writer->nodes ||
        !writeNumber(writer, dictionary ? WireDictionary : WireArray, 1) ||
        !writeNumber(writer, items->count, 4))
        return false;
    for (size_t i = 0; i < items->count; i++) {
        const Entry *entry = &items->entries[i];
        if (dictionary && !writeVariable(writer, entry->key, strlen(entry->key))) return false;
        if (!writeValue(writer, entry->object, depth + 1)) return false;
    }
    return true;
}

MineXPCPacket mine_xpc_encode(xpc_object_t source) {
    if (xpc_get_type(source) != XPC_TYPE_DICTIONARY) return (MineXPCPacket){0};
    unsigned char header[HeaderBytes] = {0};
    memcpy(header, wireMagic, sizeof(wireMagic));
    Writer writer = {0};
    if (writeBytes(&writer, header, sizeof(header)) && writeValue(&writer, source, 0))
        return writer.packet;
    free(writer.packet.data);
    return (MineXPCPacket){0};
}

void mine_xpc_packet_route(MineXPCPacket packet, enum MineXPCPacketType type, uint64_t identifier) {
    packet.data[4] = (unsigned char)type;
    bigEndian(packet.data + 8, identifier, 8);
}

static const unsigned char *take(Reader *reader, size_t length) {
    if (length > reader->left) return NULL;
    const unsigned char *result = reader->next;
    reader->next += length;
    reader->left -= length;
    return result;
}

static const unsigned char *readVariable(Reader *reader, size_t *length) {
    const unsigned char *size = take(reader, 4);
    if (!size) return NULL;
    *length = readBigEndian(size, 4);
    return take(reader, *length);
}

static char *readString(Reader *reader) {
    size_t length;
    const unsigned char *text = readVariable(reader, &length);
    if (!text || memchr(text, 0, length)) return NULL;
    char *string = malloc(length + 1);
    if (!string) return NULL;
    memcpy(string, text, length);
    string[length] = 0;
    return string;
}

static xpc_object_t readValue(Reader *, unsigned);

static xpc_object_t readCollection(Reader *reader, unsigned depth, bool dictionary) {
    const unsigned char *size = take(reader, 4);
    if (!size) return nil;
    size_t count = readBigEndian(size, 4);
    if (count > NodeLimit - reader->nodes || count > reader->left / (dictionary ? 5 : 1))
        return nil;
    xpc_object_t collection = dictionary ? xpc_dictionary_create_empty() : xpc_array_create_empty();
    if (!collection) return nil;
    for (size_t i = 0; i < count; i++) {
        char *key = dictionary ? readString(reader) : NULL;
        if (dictionary && !key) {
            xpc_release(collection);
            return nil;
        }
        xpc_object_t child = readValue(reader, depth + 1);
        bool inserted = child && (dictionary
            ? !xpc_dictionary_get_value(collection, key) && mine_xpc_set_value(collection, key, child)
            : mine_xpc_append_value(collection, child));
        free(key);
        xpc_release(child);
        if (!inserted) {
            xpc_release(collection);
            return nil;
        }
    }
    return collection;
}

static xpc_object_t readValue(Reader *reader, unsigned depth) {
    if (depth >= DepthLimit || ++reader->nodes > NodeLimit) return nil;
    const unsigned char *tag = take(reader, 1);
    if (!tag) return nil;
    switch (*tag) {
        case WireNull: return xpc_null_create();
        case WireFalse: return xpc_bool_create(false);
        case WireTrue: return xpc_bool_create(true);
        case WireSigned: case WireUnsigned: case WireDate: case WireDouble: {
            const unsigned char *bytes = take(reader, 8);
            if (!bytes) return nil;
            uint64_t bits = readBigEndian(bytes, 8);
            if (*tag == WireUnsigned) return xpc_uint64_create(bits);
            if (*tag == WireDouble) {
                double number;
                memcpy(&number, &bits, sizeof(number));
                return xpc_double_create(number);
            }
            int64_t number;
            memcpy(&number, &bits, sizeof(number));
            return *tag == WireSigned ? xpc_int64_create(number) : xpc_date_create(number);
        }
        case WireString: {
            char *string = readString(reader);
            if (!string) return nil;
            xpc_object_t value = xpc_string_create(string);
            free(string);
            return value;
        }
        case WireData: {
            size_t length;
            const unsigned char *bytes = readVariable(reader, &length);
            return bytes ? xpc_data_create(bytes, length) : nil;
        }
        case WireUUID: {
            const unsigned char *bytes = take(reader, 16);
            return bytes ? xpc_uuid_create(bytes) : nil;
        }
        case WireArray: return readCollection(reader, depth, false);
        case WireDictionary: return readCollection(reader, depth, true);
        default: return nil;
    }
}

xpc_object_t mine_xpc_decode(const void *data, size_t size, enum MineXPCPacketType *type, uint64_t *identifier) {
    if (size <= HeaderBytes || size > MINE_XPC_MAX_FRAME || !data) return nil;
    const unsigned char *bytes = data;
    if (memcmp(bytes, wireMagic, sizeof(wireMagic)) || bytes[4] > MineXPCReply ||
        bytes[5] || bytes[6] || bytes[7] || bytes[HeaderBytes] != WireDictionary)
        return nil;
    enum MineXPCPacketType route = (enum MineXPCPacketType)bytes[4];
    uint64_t number = readBigEndian(bytes + 8, 8);
    if ((route == MineXPCEvent) != (number == 0)) return nil;
    Reader reader = {bytes + HeaderBytes, size - HeaderBytes, 0};
    xpc_object_t result = readValue(&reader, 0);
    if (reader.left || !result) { xpc_release(result); return nil; }
    *type = route;
    *identifier = number;
    return result;
}
