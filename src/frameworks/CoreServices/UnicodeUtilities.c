/* SPDX-License-Identifier: MIT */
#include <CoreServices/UnicodeUtilities.h>
#include <limits.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unicode/ucol.h>
#include <unicode/uloc.h>
static const void *at(const void *p,uint32_t n){return (const uint8_t*)p+n;}
static OSStatus keyText(const UCKeySequenceDataIndex *sequences, uint16_t value,
                        UniChar *destination, UniCharCount capacity, UniCharCount *count) {
    if (value >= 0xfffe) return 0;
    const UniChar *text = &value;
    UniCharCount size = 1;
    uint32_t index = value & 0x3fff;
    if ((value & 0xc000) == 0x8000 && sequences && index < sequences->charSequenceCount) {
        uint16_t first = sequences->charSequenceOffsets[index], last = sequences->charSequenceOffsets[index + 1];
        if (first > last || (last - first) % sizeof(UniChar)) return -50;
        size = (last - first) / sizeof(UniChar);
        text = at(sequences, first);
    }
    if (destination && *count <= capacity && size <= capacity - *count)
        memcpy(destination + *count, text, size * sizeof(UniChar));
    *count += size;
    return 0;
}

static int stateEntry(const UCKeyStateRecord *record, uint32_t state, uint16_t *value, uint32_t *next) {
    if (!record->stateEntryCount) return 0;
    if (record->stateEntryFormat == kUCKeyStateEntryTerminalFormat) {
        const UCKeyStateEntryTerminal *entries = (const void *)record->stateEntryData;
        for (uint32_t i = 0; i < record->stateEntryCount; ++i) {
            if (entries[i].curState != state) continue;
            *value = entries[i].charData;
            *next = 0;
            return 1;
        }
    } else if (record->stateEntryFormat == kUCKeyStateEntryRangeFormat) {
        const UCKeyStateEntryRange *entries = (const void *)record->stateEntryData;
        for (uint32_t i = 0; i < record->stateEntryCount; ++i) {
            UCKeyStateEntryRange entry = entries[i];
            if (state < entry.curStateStart || state - entry.curStateStart > entry.curStateRange) continue;
            uint32_t delta = (state - entry.curStateStart) * entry.deltaMultiplier;
            *value = entry.charData >= 0xfffe ? entry.charData : (uint16_t)(entry.charData + delta);
            *next = entry.nextState ? (uint16_t)(entry.nextState + delta) : 0;
            return 1;
        }
    } else return -1;
    return 0;
}

OSStatus UCKeyTranslate(const UCKeyboardLayout *layout, uint16_t key, uint16_t action, uint32_t modifiers,
                        uint32_t keyboardType, OptionBits options, uint32_t *state, UniCharCount capacity,
                        UniCharCount *length, UniChar *out) {
    if (length) *length = 0;
    if (!layout || !state || !length || !out || action > kUCKeyActionDisplay ||
        (options & ~(OptionBits)kUCKeyTranslateNoDeadKeysMask) ||
        layout->keyLayoutHeaderFormat != kUCKeyLayoutHeaderFormat ||
        !layout->keyboardTypeCount || layout->keyboardTypeCount > 256) return -50;
    const UCKeyboardTypeHeader *type = layout->keyboardTypeList;
    for (uint32_t i = 0; i < layout->keyboardTypeCount; ++i) {
        const UCKeyboardTypeHeader *entry = layout->keyboardTypeList + i;
        if (keyboardType < entry->keyboardTypeFirst || keyboardType > entry->keyboardTypeLast) continue;
        type = entry;
        break;
    }
    if (!type->keyModifiersToTableNumOffset || !type->keyToCharTableIndexOffset) return -50;
    const UCKeyModifiersToTableNum *mods = at(layout, type->keyModifiersToTableNumOffset);
    const UCKeyToCharTableIndex *index = at(layout, type->keyToCharTableIndexOffset);
    if (mods->keyModifiersToTableNumFormat != kUCKeyModifiersToTableNumFormat ||
        index->keyToCharTableIndexFormat != kUCKeyToCharTableIndexFormat ||
        key >= index->keyToCharTableSize || index->keyToCharTableCount > 256) return -50;
    uint32_t table = modifiers < mods->modifiersCount ? mods->tableNum[modifiers] : mods->defaultTableNum;
    if (table >= index->keyToCharTableCount) return -50;
    const uint16_t *chars = at(layout, index->keyToCharTableOffsets[table]);
    uint16_t value = chars[key];
    const UCKeySequenceDataIndex *sequences = type->keySequenceDataIndexOffset
        ? at(layout, type->keySequenceDataIndexOffset) : NULL;
    if (sequences && sequences->keySequenceDataIndexFormat != kUCKeySequenceDataIndexFormat) return -50;
    const UCKeyStateTerminators *terminators = type->keyStateTerminatorsOffset
        ? at(layout, type->keyStateTerminatorsOffset) : NULL;
    if (terminators && terminators->keyStateTerminatorsFormat != kUCKeyStateTerminatorsFormat) return -50;
    uint32_t current = *state, next = 0;
    int match = 0;
    if ((value & 0xc000) == 0x4000) {
        const UCKeyStateRecordsIndex *records = type->keyStateRecordsIndexOffset
            ? at(layout, type->keyStateRecordsIndexOffset) : NULL;
        uint32_t i = value & 0x3fff;
        if (!records || records->keyStateRecordsIndexFormat != kUCKeyStateRecordsIndexFormat ||
            i >= records->keyStateRecordCount || !records->keyStateRecordOffsets[i]) return -50;
        const UCKeyStateRecord *record = at(layout, records->keyStateRecordOffsets[i]);
        value = record->stateZeroCharData;
        next = record->stateZeroNextState;
        if (current) match = stateEntry(record, current, &value, &next);
        if (match < 0) return -50;
    }
    uint16_t terminator = !match && current && terminators && current <= terminators->keyStateTerminatorCount
        ? terminators->keyStateTerminators[current - 1] : 0xffff;
    uint16_t standalone = 0xffff;
    if ((options & kUCKeyTranslateNoDeadKeysMask) || action == kUCKeyActionDisplay) {
        if (value >= 0xfffe && next && terminators && next <= terminators->keyStateTerminatorCount)
            standalone = terminators->keyStateTerminators[next - 1];
        next = 0;
    }
    UniCharCount size = 0;
    OSStatus result = keyText(sequences, terminator, NULL, 0, &size);
    if (!result) result = keyText(sequences, value, NULL, 0, &size);
    if (!result) result = keyText(sequences, standalone, NULL, 0, &size);
    if (result) return result;
    *length = size;
    if (size > capacity) return kUCOutputBufferTooSmall;
    size = 0;
    keyText(sequences, terminator, out, capacity, &size);
    keyText(sequences, value, out, capacity, &size);
    keyText(sequences, standalone, out, capacity, &size);
    *state = next;
    return 0;
}

struct OpaqueLocaleRef {
    LocaleRef next;
    char identifier[];
};
static LocaleRef locales;
static pthread_mutex_t localesLock = PTHREAD_MUTEX_INITIALIZER;

OSStatus LocaleRefFromLocaleString(const char *name, LocaleRef *out) {
    if (!out) return -50;
    *out = NULL;
    if (!name || !*name) return -50;
    char canonical[ULOC_FULLNAME_CAPACITY];
    UErrorCode error = U_ZERO_ERROR;
    int32_t parsed = 0, length = uloc_forLanguageTag(name, canonical, sizeof(canonical), &parsed, &error);
    if (U_FAILURE(error) || (size_t)parsed != strlen(name)) {
        error = U_ZERO_ERROR;
        length = uloc_canonicalize(name, canonical, sizeof(canonical), &error);
    }
    if (U_FAILURE(error) || length < 0 || length >= sizeof(canonical)) return -50;
    pthread_mutex_lock(&localesLock);
    for (LocaleRef entry = locales; entry; entry = entry->next) {
        if (!strcmp(entry->identifier, canonical)) {
            *out = entry;
            pthread_mutex_unlock(&localesLock);
            return 0;
        }
    }
    LocaleRef entry = malloc(sizeof(*entry) + length + 1);
    if (entry) {
        memcpy(entry->identifier, canonical, length + 1);
        entry->next = locales;
        locales = *out = entry;
    }
    pthread_mutex_unlock(&localesLock);
    return entry ? 0 : -108;
}

OSStatus UCCreateCollator(LocaleRef locale, LocaleOperationVariant variant, UCCollateOptions options,
                          CollatorRef *out) {
    if (!out) return -50;
    *out = NULL;
    const UCCollateOptions supported = kUCCollateStandardOptions | kUCCollateCaseInsensitiveMask |
        kUCCollateDiacriticInsensitiveMask | kUCCollatePunctuationSignificantMask |
        kUCCollateDigitsOverrideMask | kUCCollateDigitsAsNumberMask;
    if (variant || (options & ~supported)) return -50;
    UErrorCode error = U_ZERO_ERROR;
    UCollator *collator = ucol_open(locale ? locale->identifier : NULL, &error);
    if (!collator || U_FAILURE(error)) return error == U_MEMORY_ALLOCATION_ERROR ? -108 : -50;
    int caseInsensitive = options & kUCCollateCaseInsensitiveMask;
    int diacriticInsensitive = options & kUCCollateDiacriticInsensitiveMask;
    if (diacriticInsensitive) {
        ucol_setStrength(collator, UCOL_PRIMARY);
        if (!caseInsensitive) ucol_setAttribute(collator, UCOL_CASE_LEVEL, UCOL_ON, &error);
    } else if (caseInsensitive)
        ucol_setStrength(collator, UCOL_SECONDARY);
    ucol_setAttribute(collator, UCOL_NORMALIZATION_MODE,
        options & kUCCollateComposeInsensitiveMask ? UCOL_ON : UCOL_OFF, &error);
    ucol_setAttribute(collator, UCOL_ALTERNATE_HANDLING,
        options & kUCCollatePunctuationSignificantMask ? UCOL_NON_IGNORABLE : UCOL_SHIFTED, &error);
    if (options & kUCCollateDigitsOverrideMask)
        ucol_setAttribute(collator, UCOL_NUMERIC_COLLATION,
            options & kUCCollateDigitsAsNumberMask ? UCOL_ON : UCOL_OFF, &error);
    if (U_FAILURE(error)) {
        ucol_close(collator);
        return error == U_MEMORY_ALLOCATION_ERROR ? -108 : -50;
    }
    *out = (CollatorRef)collator;
    return 0;
}

OSStatus UCDisposeCollator(CollatorRef *collator) {
    if (!collator || !*collator) return -50;
    ucol_close((UCollator *)*collator);
    *collator = NULL;
    return 0;
}

static OSStatus comparison(int32_t order, uint8_t *equal, int32_t *result) {
    if (equal) *equal = order == 0;
    if (result) *result = order;
    return 0;
}

OSStatus UCCompareText(CollatorRef collator, const UniChar *a, UniCharCount na, const UniChar *b,
                      UniCharCount nb, uint8_t *equal, int32_t *result) {
    if (!collator || (!a && na) || (!b && nb) || na > INT32_MAX || nb > INT32_MAX) return -50;
    static const UniChar empty = 0;
    return comparison(ucol_strcoll((UCollator *)collator, a ? a : &empty, (int32_t)na,
                                   b ? b : &empty, (int32_t)nb), equal, result);
}

OSStatus UCGetCollationKey(CollatorRef collator, const UniChar *text, UniCharCount length,
                          UniCharCount capacity, UniCharCount *actual, UCCollationValue *out) {
    if (!collator || (!text && length) || length > INT32_MAX || !actual || (!out && capacity)) return -50;
    static const UniChar empty = 0;
    if (!text) text = &empty;
    int32_t needed = ucol_getSortKey((UCollator *)collator, text, (int32_t)length, NULL, 0);
    if (needed <= 0) return -50;
    *actual = (UniCharCount)needed;
    if (capacity < (UniCharCount)needed) return kUCOutputBufferTooSmall;
    // ICU writes a byte key. Widen backwards so the caller supplies all storage.
    uint8_t *bytes = (uint8_t *)out;
    if (ucol_getSortKey((UCollator *)collator, text, (int32_t)length, bytes, needed) != needed)
        return -50;
    for (int32_t i = needed; i-- > 0;) out[i] = bytes[i];
    return 0;
}

OSStatus UCCompareCollationKeys(const UCCollationValue *a, UniCharCount na, const UCCollationValue *b,
                               UniCharCount nb, uint8_t *equal, int32_t *result) {
    if ((!a && na) || (!b && nb)) return -50;
    for (UniCharCount i = 0; i < na && i < nb; ++i)
        if (a[i] != b[i]) return comparison(a[i] < b[i] ? -1 : 1, equal, result);
    return comparison(na < nb ? -1 : na > nb, equal, result);
}
