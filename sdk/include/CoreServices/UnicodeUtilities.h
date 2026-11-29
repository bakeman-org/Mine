/* SPDX-License-Identifier: MIT -- independently declared public Unicode Utilities ABI. */
#pragma once
#include <stdint.h>
#include <stddef.h>
typedef int32_t OSStatus;
typedef uint32_t OptionBits;
typedef unsigned long UniCharCount;
typedef uint16_t UniChar;
typedef uint16_t UCKeyOutput;
typedef struct OpaqueLocaleRef *LocaleRef;
typedef struct OpaqueCollatorRef *CollatorRef;
typedef uint32_t LocaleOperationVariant;
typedef uint32_t UCCollateOptions;
typedef uint32_t UCCollationValue;
typedef uint32_t TextEncoding;
typedef uint32_t TextEncodingVariant;
typedef uint32_t TextEncodingFormat;
typedef uint8_t *TextPtr;
typedef const uint8_t *ConstTextPtr;
typedef struct OpaqueTECObjectRef *TECObjectRef;
enum {
    kTextEncodingUnicodeDefault = 0,
    kTextEncodingDefaultVariant = 0,
    kUnicodeUTF16Format = 0,
    kUnicodeHFSPlusCompVariant = 1,
    kUnicodeHFSPlusDecompVariant = 2
};
TextEncoding CreateTextEncoding(TextEncoding base, TextEncodingVariant variant, TextEncodingFormat format);
OSStatus TECCreateConverter(TECObjectRef *converter, TextEncoding inputEncoding, TextEncoding outputEncoding);
OSStatus TECConvertText(TECObjectRef converter, ConstTextPtr input, unsigned long inputLength,
    unsigned long *actualInputLength, TextPtr output, unsigned long outputLength, unsigned long *actualOutputLength);
enum {
    kUCCollateComposeInsensitiveMask = 1u << 1,
    kUCCollateWidthInsensitiveMask = 1u << 2,
    kUCCollateCaseInsensitiveMask = 1u << 3,
    kUCCollateDiacriticInsensitiveMask = 1u << 4,
    kUCCollatePunctuationSignificantMask = 1u << 15,
    kUCCollateDigitsOverrideMask = 1u << 16,
    kUCCollateDigitsAsNumberMask = 1u << 17,
    kUCCollateStandardOptions = kUCCollateComposeInsensitiveMask | kUCCollateWidthInsensitiveMask,
};
enum { kUCKeyLayoutHeaderFormat=0x1002,kUCKeyModifiersToTableNumFormat=0x3001,
 kUCKeyToCharTableIndexFormat=0x4001,kUCKeySequenceDataIndexFormat=0x7001,
 kUCKeyStateRecordsIndexFormat=0x5001,kUCKeyStateTerminatorsFormat=0x6001,
 kUCKeyStateEntryTerminalFormat=1,kUCKeyStateEntryRangeFormat=2,
 kUCKeyActionDown=0,kUCKeyActionUp=1,kUCKeyActionAutoKey=2,kUCKeyActionDisplay=3,
 kUCKeyTranslateNoDeadKeysBit=0,kUCKeyTranslateNoDeadKeysMask=1,kUCOutputBufferTooSmall=-25340 };
#pragma pack(push,2)
typedef struct UCKeyboardTypeHeader {uint32_t keyboardTypeFirst,keyboardTypeLast,keyModifiersToTableNumOffset,keyToCharTableIndexOffset,keyStateRecordsIndexOffset,keyStateTerminatorsOffset,keySequenceDataIndexOffset;}UCKeyboardTypeHeader;
typedef struct UCKeyboardLayout {uint16_t keyLayoutHeaderFormat,keyLayoutDataVersion;uint32_t keyLayoutFeatureInfoOffset,keyboardTypeCount;UCKeyboardTypeHeader keyboardTypeList[1];}UCKeyboardLayout;
typedef struct UCKeyModifiersToTableNum {uint16_t keyModifiersToTableNumFormat,defaultTableNum;uint32_t modifiersCount;uint8_t tableNum[1];}UCKeyModifiersToTableNum;
typedef struct UCKeyToCharTableIndex {uint16_t keyToCharTableIndexFormat,keyToCharTableSize;uint32_t keyToCharTableCount,keyToCharTableOffsets[1];}UCKeyToCharTableIndex;
typedef struct UCKeySequenceDataIndex {uint16_t keySequenceDataIndexFormat,charSequenceCount,charSequenceOffsets[1];}UCKeySequenceDataIndex;
typedef struct UCKeyStateRecordsIndex {
    uint16_t keyStateRecordsIndexFormat, keyStateRecordCount;
    uint32_t keyStateRecordOffsets[1];
} UCKeyStateRecordsIndex;
typedef struct UCKeyStateTerminators {
    uint16_t keyStateTerminatorsFormat, keyStateTerminatorCount, keyStateTerminators[1];
} UCKeyStateTerminators;
typedef struct UCKeyStateRecord {
    uint16_t stateZeroCharData, stateZeroNextState, stateEntryCount, stateEntryFormat;
    uint32_t stateEntryData[1];
} UCKeyStateRecord;
typedef struct UCKeyStateEntryTerminal { uint16_t curState, charData; } UCKeyStateEntryTerminal;
typedef struct UCKeyStateEntryRange {
    uint16_t curStateStart;
    uint8_t curStateRange, deltaMultiplier;
    uint16_t charData, nextState;
} UCKeyStateEntryRange;
#pragma pack(pop)
#ifdef __cplusplus
extern "C" {
#endif
OSStatus UCKeyTranslate(const UCKeyboardLayout*,uint16_t virtualKeyCode,uint16_t keyAction,uint32_t modifierKeyState,uint32_t keyboardType,OptionBits options,uint32_t *deadKeyState,UniCharCount maxStringLength,UniCharCount *actualStringLength,UniChar *unicodeString);
OSStatus LocaleRefFromLocaleString(const char *, LocaleRef *);
OSStatus UCCreateCollator(LocaleRef, LocaleOperationVariant, UCCollateOptions, CollatorRef *);
OSStatus UCDisposeCollator(CollatorRef *);
OSStatus UCCompareText(CollatorRef, const UniChar *, UniCharCount, const UniChar *, UniCharCount, uint8_t *, int32_t *);
OSStatus UCGetCollationKey(CollatorRef, const UniChar *, UniCharCount, UniCharCount, UniCharCount *, UCCollationValue *);
OSStatus UCCompareCollationKeys(const UCCollationValue *, UniCharCount, const UCCollationValue *, UniCharCount, uint8_t *, int32_t *);
#ifdef __cplusplus
}
#endif
