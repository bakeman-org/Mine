/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <iconv.h>
#include <stdlib.h>
#include <string.h>
#include <unicode/ucnv.h>
#include <unicode/ucnv_err.h>
#include <unicode/utf16.h>

typedef struct {
    UConverter *icu;
    int stateful;
    size_t bom_size;
    int needs_bom;
} Encoding;

typedef struct {
    Encoding from, to;
} Descriptor;

static int icu_errno(UErrorCode status) {
    if (status == U_MEMORY_ALLOCATION_ERROR)
        return ENOMEM;
    if (status == U_TRUNCATED_CHAR_FOUND)
        return EINVAL;
    return EILSEQ;
}

static int open_encoding(Encoding *enc, const char *name, int output) {
    if (!name || strpbrk(name, "/,"))
        return EINVAL;
    if (!*name)
        name = "UTF-8";
    // Darwin iconv accepts these UCS-4 names; ICU calls the same encodings UTF-32.
    if (!ucnv_compareNames(name, "UCS-4LE")) name = "UTF-32LE";
    else if (!ucnv_compareNames(name, "UCS-4BE")) name = "UTF-32BE";
    UErrorCode status = U_ZERO_ERROR;
    enc->icu = ucnv_open(name, &status);
    if (U_FAILURE(status))
        return status == U_MEMORY_ALLOCATION_ERROR ? ENOMEM : EINVAL;
    UConverterType type = ucnv_getType(enc->icu);
    if (output && (type == UCNV_UTF16 || type == UCNV_UTF32)) {
        // Generic Darwin encoders start with a big-endian BOM on Intel too.
        ucnv_close(enc->icu);
        enc->bom_size = type == UCNV_UTF16 ? 2 : 4;
        enc->needs_bom = 1;
        enc->icu = ucnv_open(type == UCNV_UTF16 ? "UTF-16BE" : "UTF-32BE", &status);
        if (U_FAILURE(status))
            return icu_errno(status);
        type = ucnv_getType(enc->icu);
    }
    switch (type) {
    case UCNV_UTF8:
    case UCNV_US_ASCII:
    case UCNV_LATIN_1:
    case UCNV_SBCS:
    case UCNV_UTF16_LittleEndian:
    case UCNV_UTF16_BigEndian:
    case UCNV_UTF32_LittleEndian:
    case UCNV_UTF32_BigEndian:
        break;
    case UCNV_DBCS:
    case UCNV_MBCS:
    case UCNV_ISO_2022:
    case UCNV_UTF16:
    case UCNV_UTF32:
        enc->stateful = 1;
        break;
    default:
        return EINVAL;
    }
    return 0;
}

iconv_t iconv_open(const char *to, const char *from) {
    Descriptor *d = calloc(1, sizeof(*d));
    if (!d) {
        errno = ENOMEM;
        return (iconv_t)-1;
    }
    int error = open_encoding(&d->from, from, 0);
    if (!error)
        error = open_encoding(&d->to, to, 1);
    if (!error) {
        UErrorCode status = U_ZERO_ERROR;
        ucnv_setToUCallBack(d->from.icu, UCNV_TO_U_CALLBACK_STOP, NULL, NULL, NULL, &status);
        ucnv_setFromUCallBack(d->to.icu, UCNV_FROM_U_CALLBACK_STOP, NULL, NULL, NULL, &status);
        if (U_SUCCESS(status))
            return d;
        error = icu_errno(status);
    }
    ucnv_close(d->from.icu);
    ucnv_close(d->to.icu);
    free(d);
    errno = error;
    return (iconv_t)-1;
}

/* A failed conversion must leave both the source character and any shift
 * state available for retry. Fixed encodings can simply reset on failure. */
static UConverter *trial(const Encoding *enc, UErrorCode *status) {
    return enc->stateful ? ucnv_safeClone(enc->icu, NULL, NULL, status) : enc->icu;
}
static void finish(Encoding *enc, UConverter *attempt, int success) {
    if (enc->stateful) {
        if (success) {
            ucnv_close(enc->icu);
            enc->icu = attempt;
        } else {
            ucnv_close(attempt);
        }
    } else if (!success) {
        ucnv_reset(enc->icu);
    }
}

/* Leave input at the end of a complete character or a complete input-only
 * shift sequence. Feeding one byte at a time here exposes shift boundaries
 * that would be lost by converting a whole chunk into ICU's pivot buffer. */
enum { UNIT_CAPACITY = 32 };
static int decode(const Encoding *enc, UConverter *attempt, const char **cursor, const char *end,
                  UChar *unit, int *length) {
    UErrorCode status = U_ZERO_ERROR;
    if (!enc->stateful) {
        UChar32 c = ucnv_getNextUChar(attempt, cursor, end, &status);
        if (U_FAILURE(status))
            return icu_errno(status);
        U16_APPEND_UNSAFE(unit, *length, c);
        return 0;
    }
    UChar *out = unit;
    while (*cursor < end) {
        const char *limit = *cursor + 1;
        ucnv_toUnicode(attempt, &out, unit + UNIT_CAPACITY, cursor, limit, NULL, 0, &status);
        if (U_FAILURE(status))
            return icu_errno(status);
        if (out != unit || !ucnv_toUCountPending(attempt, &status)) {
            *length = (int)(out - unit);
            return 0;
        }
    }
    return EINVAL;
}

/* Stage the encoded bytes as well as converter state. ICU may write a
 * partial character or escape sequence before reporting a short buffer. */
static int emit(Encoding *enc, const UChar *unit, int count, int flush, char **out, size_t *space) {
    UErrorCode status = U_ZERO_ERROR;
    UConverter *attempt = trial(enc, &status);
    if (U_FAILURE(status))
        return icu_errno(status);
    char bytes[UCNV_GET_MAX_BYTES_FOR_STRING(UNIT_CAPACITY, 16)];
    char *next = bytes;
    if (enc->needs_bom && count) {
        static const unsigned char bom[] = {0, 0, 0xfe, 0xff};
        memcpy(next, bom + sizeof(bom) - enc->bom_size, enc->bom_size);
        next += enc->bom_size;
    }
    const UChar *in = unit;
    ucnv_fromUnicode(attempt, &next, bytes + sizeof(bytes), &in, unit + count, NULL, flush,
                     &status);
    size_t n = (size_t)(next - bytes);
    int error = U_FAILURE(status) ? icu_errno(status) : n > *space ? E2BIG : 0;
    if (!error) {
        if (count)
            enc->needs_bom = 0;
        memcpy(*out, bytes, n);
        *out += n;
        *space -= n;
    }
    finish(enc, attempt, !error);
    return error;
}

size_t iconv(iconv_t cd, char **input, size_t *left, char **output, size_t *space) {
    Descriptor *d = cd;
    int error = 0;
    if (!d || cd == (iconv_t)-1) {
        error = EBADF;
    } else if (!input || !*input) {
        if (output && *output && space) {
            const UChar empty = 0;
            error = emit(&d->to, &empty, 0, 1, output, space);
        }
        if (!error) {
            ucnv_reset(d->from.icu);
            ucnv_reset(d->to.icu);
            /* Reset shift state; the stream signature is emitted only once per open. */
        }
    } else if (!left || !output || !*output || !space) {
        error = EINVAL;
    } else {
        const char *end = *input + *left;
        while (*left) {
            UErrorCode status = U_ZERO_ERROR;
            UConverter *attempt = trial(&d->from, &status);
            if (U_FAILURE(status)) {
                error = icu_errno(status);
                break;
            }
            const char *next = *input;
            UChar unit[UNIT_CAPACITY];
            int count = 0;
            error = decode(&d->from, attempt, &next, end, unit, &count);
            if (!error && count)
                error = emit(&d->to, unit, count, 0, output, space);
            finish(&d->from, attempt, !error);
            if (error)
                break;
            *left -= (size_t)(next - *input);
            *input = (char *)next;
        }
    }
    if (error) {
        errno = error;
        return (size_t)-1;
    }
    return 0;
}

int iconv_close(iconv_t cd) {
    if (!cd || cd == (iconv_t)-1) {
        errno = EBADF;
        return -1;
    }
    Descriptor *d = cd;
    ucnv_close(d->from.icu);
    ucnv_close(d->to.icu);
    free(d);
    return 0;
}
