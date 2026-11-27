/* SPDX-License-Identifier: MIT */
#include <compression.h>
#include <limits.h>
#include <lzfse.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

/* zlib's window 15/memory level 8 deflater needs about 268 KiB; the
 * inflater needs its state and a 32 KiB window. Include alignment headroom. */
enum { ENCODE_SCRATCH_BYTES = 320 * 1024, DECODE_SCRATCH_BYTES = 64 * 1024 };

typedef struct {
    uint8_t *bytes;
    size_t size, used;
} Scratch;

typedef struct {
    z_stream z;
    compression_stream_operation operation;
    bool finishing, ended, failed;
} State;

static voidpf allocateScratch(voidpf opaque, uInt items, uInt size) {
    Scratch *scratch = opaque;
    size_t alignment = _Alignof(max_align_t);
    size_t offset = scratch->used;
    size_t misalignment = ((uintptr_t)scratch->bytes + offset) % alignment;
    if (misalignment) offset += alignment - misalignment;
    if (offset > scratch->size || (items && size > (scratch->size - offset) / items)) return NULL;
    size_t count = (size_t)items * size;
    void *result = scratch->bytes + offset;
    scratch->used = offset + count;
    memset(result, 0, count);
    return result;
}

static void releaseScratch(voidpf opaque, voidpf pointer) {
    // The complete region is returned to its caller at the end of this buffer call.
    (void)opaque;
    (void)pointer;
}

static int initialize(State *state, compression_stream_operation operation, Scratch *scratch) {
    state->operation = operation;
    if (scratch) {
        state->z.opaque = scratch;
        state->z.zalloc = allocateScratch;
        state->z.zfree = releaseScratch;
    }
    if (operation == COMPRESSION_STREAM_ENCODE)
        return deflateInit2(&state->z, 5, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY);
    return inflateInit2(&state->z, -15);
}

static int releaseState(State *state) {
    if (state->operation == COMPRESSION_STREAM_ENCODE) return deflateEnd(&state->z);
    return inflateEnd(&state->z);
}

static compression_status process(compression_stream *stream, State *state, int flags) {
    if ((flags & ~COMPRESSION_STREAM_FINALIZE) || (!stream->src_ptr && stream->src_size) ||
        (!stream->dst_ptr && stream->dst_size) || state->failed) return COMPRESSION_STATUS_ERROR;
    if (state->ended) return COMPRESSION_STATUS_END;
    if (flags & COMPRESSION_STREAM_FINALIZE) state->finishing = true;
    bool encode = state->operation == COMPRESSION_STREAM_ENCODE;
    if (!stream->dst_size) return COMPRESSION_STATUS_OK;
    for (;;) {
        uInt input = stream->src_size > UINT_MAX ? UINT_MAX : (uInt)stream->src_size;
        uInt output = stream->dst_size > UINT_MAX ? UINT_MAX : (uInt)stream->dst_size;
        state->z.next_in = (Bytef *)stream->src_ptr;
        state->z.avail_in = input;
        state->z.next_out = stream->dst_ptr;
        state->z.avail_out = output;
        // A zlib availability field is only 32-bit. End-of-input applies to
        // the last chunk of the caller's size_t-sized buffer.
        int flush = state->finishing && stream->src_size == input ? Z_FINISH : Z_NO_FLUSH;
        int status = encode ? deflate(&state->z, flush) : inflate(&state->z, flush);
        size_t consumed = input - state->z.avail_in;
        size_t produced = output - state->z.avail_out;
        if (consumed) {
            stream->src_ptr += consumed;
            stream->src_size -= consumed;
        }
        if (produced) {
            stream->dst_ptr += produced;
            stream->dst_size -= produced;
        }
        if (status == Z_STREAM_END) {
            state->ended = true;
            return COMPRESSION_STATUS_END;
        }
        if (status != Z_OK && status != Z_BUF_ERROR) break;
        if (!stream->dst_size || (!stream->src_size && !state->finishing)) return COMPRESSION_STATUS_OK;
        if (!consumed && !produced) {
            if (!state->finishing) return COMPRESSION_STATUS_OK;
            break; // Final input exhausted without a complete stream marker.
        }
    }
    state->failed = true;
    return COMPRESSION_STATUS_ERROR;
}

size_t compression_encode_scratch_buffer_size(compression_algorithm algorithm) {
    if (algorithm == COMPRESSION_LZFSE) return lzfse_encode_scratch_size();
    return algorithm == COMPRESSION_ZLIB ? ENCODE_SCRATCH_BYTES : 0;
}

size_t compression_decode_scratch_buffer_size(compression_algorithm algorithm) {
    if (algorithm == COMPRESSION_LZFSE) return lzfse_decode_scratch_size();
    return algorithm == COMPRESSION_ZLIB ? DECODE_SCRATCH_BYTES : 0;
}

static size_t buffer(uint8_t *dst, size_t dst_size, const uint8_t *src, size_t src_size, void *scratch,
                     compression_algorithm algorithm, compression_stream_operation operation) {
    if (algorithm != COMPRESSION_ZLIB || !dst || !dst_size || (!src && src_size)) return 0;
    bool encode = operation == COMPRESSION_STREAM_ENCODE;
    Scratch region = {scratch, encode ? ENCODE_SCRATCH_BYTES : DECODE_SCRATCH_BYTES, 0};
    State state = {0};
    if (initialize(&state, operation, scratch ? &region : NULL) != Z_OK) return 0;
    compression_stream stream = {dst, dst_size, src, src_size, &state};
    compression_status status = process(&stream, &state, COMPRESSION_STREAM_FINALIZE);
    releaseState(&state);
    if (status == COMPRESSION_STATUS_END) return dst_size - stream.dst_size;
    // Apple's buffer decoder returns the valid prefix when destination fills.
    return !encode && status == COMPRESSION_STATUS_OK && !stream.dst_size ? dst_size : 0;
}

size_t compression_encode_buffer(uint8_t *dst, size_t dst_size, const uint8_t *src, size_t src_size,
                                 void *scratch, compression_algorithm algorithm) {
    if (algorithm == COMPRESSION_LZFSE)
        return dst && dst_size && src ? lzfse_encode_buffer(dst,dst_size,src,src_size,scratch) : 0;
    return buffer(dst, dst_size, src, src_size, scratch, algorithm, COMPRESSION_STREAM_ENCODE);
}

size_t compression_decode_buffer(uint8_t *dst, size_t dst_size, const uint8_t *src, size_t src_size,
                                 void *scratch, compression_algorithm algorithm) {
    if (algorithm == COMPRESSION_LZFSE)
        return dst && dst_size && src ? lzfse_decode_buffer(dst,dst_size,src,src_size,scratch) : 0;
    return buffer(dst, dst_size, src, src_size, scratch, algorithm, COMPRESSION_STREAM_DECODE);
}

compression_status compression_stream_init(compression_stream *stream, compression_stream_operation operation,
                                           compression_algorithm algorithm) {
    if (!stream) return COMPRESSION_STATUS_ERROR;
    *stream = (compression_stream){0};
    if (algorithm != COMPRESSION_ZLIB || (operation != COMPRESSION_STREAM_ENCODE && operation != COMPRESSION_STREAM_DECODE))
        return COMPRESSION_STATUS_ERROR;
    State *state = calloc(1, sizeof(*state));
    if (!state) return COMPRESSION_STATUS_ERROR;
    if (initialize(state, operation, NULL) != Z_OK) {
        free(state);
        return COMPRESSION_STATUS_ERROR;
    }
    stream->state = state;
    return COMPRESSION_STATUS_OK;
}

compression_status compression_stream_process(compression_stream *stream, int flags) {
    if (!stream || !stream->state) return COMPRESSION_STATUS_ERROR;
    return process(stream, stream->state, flags);
}

compression_status compression_stream_destroy(compression_stream *stream) {
    if (!stream || !stream->state) return COMPRESSION_STATUS_ERROR;
    State *state = stream->state;
    int result = releaseState(state);
    free(state);
    stream->state = NULL;
    // zlib calls an unfinished encoder's destruction Z_DATA_ERROR even though
    // its state was freed. Compression supports discarding an unfinished stream.
    return result == Z_OK || result == Z_DATA_ERROR ? COMPRESSION_STATUS_OK : COMPRESSION_STATUS_ERROR;
}
