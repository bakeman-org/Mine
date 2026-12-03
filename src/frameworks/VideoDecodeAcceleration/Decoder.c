/* SPDX-License-Identifier: MIT */
// Minimal VideoDecodeAcceleration stand-in. Guests only need the framework
// image to exist for dyld; hardware H.264 decoding is not implemented, so the
// factory functions report unsupported and the rest are inert stubs.
#include <stddef.h>

typedef void *VDADecoder;
typedef struct {
    int format;
    void *data;
    size_t size;
} VDADecoderInfo;

long VDADecoderCreate(VDADecoderInfo *configuration, void *destination,
                      VDADecoder *decoderOut, void *callbackContext) {
    (void)configuration;
    (void)destination;
    (void)decoderOut;
    (void)callbackContext;
    return -12462; // kVDADecoderErrNotSupportedNow
}

long VDADecoderDecode(VDADecoder decoder, int flags, void *bufferList,
                      void *timestamp) {
    (void)decoder;
    (void)flags;
    (void)bufferList;
    (void)timestamp;
    return -12472; // kVDADecoderErrInvalidArgument
}

long VDADecoderDecodeRelease(VDADecoder decoder, void *bufferList,
                             void *timestamp) {
    return VDADecoderDecode(decoder, 0, bufferList, timestamp);
}

long VDADecoderFlush(VDADecoder decoder, int flags) {
    (void)decoder;
    (void)flags;
    return 0;
}

long VDADecoderDestroy(VDADecoder decoder) {
    (void)decoder;
    return 0;
}

long VDADecoderQueueFlushedCallbackRegistration(VDADecoder decoder,
                                                void *callback, void *context) {
    (void)decoder;
    (void)callback;
    (void)context;
    return 0;
}
