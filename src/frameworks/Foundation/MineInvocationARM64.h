/* SPDX-License-Identifier: MIT -- Apple AArch64 argument and result layout. */
#pragma once

typedef struct {
    unsigned width, count;
} MineABIHomogeneous;

typedef struct {
    NSUInteger size, alignment;
    MineABIHomogeneous floating;
    BOOL memory, integerRecord;
} MineABIShape;

static inline MineABIHomogeneous mineABIHomogeneousType(const char *type) {
    MineABIHomogeneous none = {0};
    const char *field = mineABIUnqualified(type);
    switch (*field++) {
    case 'f': return (MineABIHomogeneous){sizeof(float), 1};
    case 'd': case 'D': return (MineABIHomogeneous){sizeof(double), 1};
    case 'j': {
        MineABIHomogeneous scalar = mineABIHomogeneousType(field);
        scalar.count *= 2;
        return scalar;
    }
    case '[': {
        unsigned count = 0;
        while (*field >= '0' && *field <= '9') {
            count = count * 10 + (*field++ - '0');
            if (count > 4) return none;
        }
        MineABIHomogeneous element = mineABIHomogeneousType(field);
        element.count *= count;
        return element.count <= 4 ? element : none;
    }
    case '{': case '(': {
        BOOL isUnion = field[-1] == '(';
        char end = isUnion ? ')' : '}';
        while (*field && *field != '=' && *field != end) ++field;
        if (*field != '=') return none;
        MineABIHomogeneous aggregate = {0};
        while (*++field != end) {
            if (*field == '"') {
                ++field;
                while (*field != '"') ++field;
                ++field;
            }
            NSUInteger bytes;
            const char *next = NSGetSizeAndAlignment(field, &bytes, NULL);
            if (bytes) {
                MineABIHomogeneous member = mineABIHomogeneousType(field);
                if (!member.count || (aggregate.width && aggregate.width != member.width))
                    return none;
                aggregate.width = member.width;
                aggregate.count = isUnion ? (aggregate.count > member.count ? aggregate.count : member.count)
                                          : aggregate.count + member.count;
                if (aggregate.count > 4) return none;
            }
            field = next - 1;
        }
        return aggregate;
    }
    default: return none;
    }
}

static inline MineABIShape mineABIClassify(const char *type) {
    MineABIShape shape = {0};
    NSGetSizeAndAlignment(type, &shape.size, &shape.alignment);
    shape.floating = mineABIHomogeneousType(type);
    if (shape.floating.count * shape.floating.width != shape.size)
        shape.floating = (MineABIHomogeneous){0};
    shape.memory = !shape.floating.count && shape.size > 16;
    shape.integerRecord = !shape.floating.count && strchr("{([", *mineABIUnqualified(type)) != NULL;
    return shape;
}

static inline MineABIShape mineABIArgument(MineABIShape shape) {
    return shape.memory ? (MineABIShape){.size = sizeof(void *), .alignment = _Alignof(void *)} : shape;
}

static inline BOOL mineABIInRegisters(MineABIShape shape, MineABICursor *cursor) {
    if (shape.floating.count) {
        if (cursor->vectors + shape.floating.count <= 8) return YES;
        cursor->vectors = 8;
    } else {
        if (cursor->integers + (shape.size + 7) / 8 <= MINE_INVOKE_INTEGER_COUNT) return YES;
        cursor->integers = MINE_INVOKE_INTEGER_COUNT;
    }
    return NO;
}

static inline NSUInteger mineABIStackOffset(MineABIShape shape, MineABICursor *cursor) {
    // Darwin packs fixed scalar and homogeneous values at their natural
    // alignment. Integer records first become the compiler's GPR-sized words.
    NSUInteger alignment = shape.integerRecord && shape.alignment < 8 ? 8 : shape.alignment;
    NSUInteger size = shape.integerRecord ? mineABIAlign(shape.size, 8) : shape.size;
    NSUInteger offset = mineABIAlign(cursor->stackBytes, alignment);
    if (size > SIZE_MAX - offset)
        mineRaise(NSMallocException, @"Invocation frame exceeds address space");
    cursor->stackBytes = offset + size;
    return offset;
}

static inline void mineABIPackWords(MineABIShape shape, const void *bytes, uint64_t *integers,
                                   unsigned char vectors[][16], MineABICursor *cursor) {
    if (!shape.size) return;
    if (shape.floating.count) {
        unsigned width = shape.floating.width;
        for (unsigned i = 0; i < shape.floating.count; ++i)
            memcpy(vectors[cursor->vectors++], (const char *)bytes + i * width, width);
    } else {
        memcpy(integers + cursor->integers, bytes, shape.size);
        cursor->integers += (shape.size + 7) / 8;
    }
}

static inline void mineABIUnpackWords(MineABIShape shape, void *bytes, const uint64_t *integers,
                                     const unsigned char vectors[][16], MineABICursor *cursor) {
    if (!shape.size) return;
    if (shape.floating.count) {
        unsigned width = shape.floating.width;
        for (unsigned i = 0; i < shape.floating.count; ++i)
            memcpy((char *)bytes + i * width, vectors[cursor->vectors++], width);
    } else {
        memcpy(bytes, integers + cursor->integers, shape.size);
        cursor->integers += (shape.size + 7) / 8;
    }
}
