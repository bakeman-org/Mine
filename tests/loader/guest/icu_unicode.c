/* SPDX-License-Identifier: MIT */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unicode/ualoc.h>
#include <unicode/ubrk.h>
#include <unicode/uchar.h>
#include <unicode/uclean.h>
#include <unicode/ucnv.h>
#include <unicode/ucol.h>
#include <unicode/unorm2.h>
#include <unicode/uregex.h>
#include <unicode/ustring.h>
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "icu-unicode:%d: %s\n", __LINE__, #x);                                 \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
int main(void) {
    UErrorCode error = U_ZERO_ERROR;
    u_init(&error);
    REQUIRE(U_SUCCESS(error));
    UVersionInfo version;
    u_getVersion(version);
    REQUIRE(version[0] == 53 && version[1] == 1);
    const char *utf8 = "A\xc3\xa9\xe4\xb8\xad\xf0\x9d\x84\x9e";
    UChar expected[] = {0x41, 0xe9, 0x4e2d, 0xd834, 0xdd1e}, text[64];
    int32_t length = -1;
    u_strFromUTF8(NULL, 0, &length, utf8, -1, &error);
    REQUIRE(error == U_BUFFER_OVERFLOW_ERROR && length == 5);
    error = U_ZERO_ERROR;
    u_strFromUTF8(text, 64, &length, utf8, -1, &error);
    REQUIRE(U_SUCCESS(error) && length == 5 && !memcmp(text, expected, sizeof(expected)));
    char bytes[64];
    u_strToUTF8(bytes, sizeof(bytes), &length, text, 5, &error);
    REQUIRE(U_SUCCESS(error) && length == 10 && !strcmp(bytes, utf8));
    u_strFromUTF8(text, 64, &length, "\xf0\x9d", 2, &error);
    REQUIRE(U_FAILURE(error));
    error = U_ZERO_ERROR;
    const UNormalizer2 *nfc = unorm2_getNFCInstance(&error);
    UChar decomposed[] = {'e', 0x301};
    length = unorm2_normalize(nfc, decomposed, 2, text, 64, &error);
    REQUIRE(U_SUCCESS(error) && length == 1 && text[0] == 0xe9 &&
            u_getCombiningClass(0x301) == 230);
    UChar german[] = {'S', 't', 'r', 'a', 0xdf, 'e'}, upper[] = {'S', 'T', 'R', 'A', 'S', 'S', 'E'};
    length = u_strToUpper(text, 64, german, 6, "de", &error);
    REQUIRE(U_SUCCESS(error) && length == 7 && !memcmp(text, upper, sizeof(upper)));
    UChar capital_i = 'I';
    REQUIRE(u_strToLower(text, 64, &capital_i, 1, "tr", &error) == 1 && text[0] == 0x131);
    UConverter *converter = ucnv_open("Shift_JIS", &error);
    REQUIRE(converter && U_SUCCESS(error));
    length = ucnv_toUChars(converter, text, 64, "\x93\xfa\x96\x7b", 4, &error);
    REQUIRE(U_SUCCESS(error) && length == 2 && text[0] == 0x65e5 && text[1] == 0x672c);
    ucnv_close(converter);
    UCollator *collator = ucol_open("de@collation=phonebook", &error);
    REQUIRE(collator && U_SUCCESS(error));
    ucol_setStrength(collator, UCOL_PRIMARY);
    UChar umlaut = 0xe4, ae[] = {'a', 'e'};
    REQUIRE(ucol_strcoll(collator, &umlaut, 1, ae, 2) == UCOL_EQUAL);
    ucol_close(collator);
    UChar thai[] = {0xe20, 0xe32, 0xe29, 0xe32, 0xe44, 0xe17, 0xe22};
    UBreakIterator *words = ubrk_open(UBRK_WORD, "th", thai, 7, &error);
    REQUIRE(words && U_SUCCESS(error) && ubrk_first(words) == 0);
    REQUIRE(ubrk_next(words) == 4 && ubrk_next(words) == 7 && ubrk_next(words) == UBRK_DONE);
    ubrk_close(words);
    UChar pattern[64], input[64];
    u_uastrcpy(pattern, "(cat|dog)s?");
    u_uastrcpy(input, "cats dogs");
    URegularExpression *regex = uregex_open(pattern, -1, 0, NULL, &error);
    REQUIRE(regex && U_SUCCESS(error));
    uregex_setText(regex, input, -1, &error);
    REQUIRE(uregex_findNext(regex, &error) && uregex_start(regex, 0, &error) == 0 &&
            uregex_end(regex, 0, &error) == 4);
    REQUIRE(uregex_findNext(regex, &error) && uregex_start(regex, 0, &error) == 5 &&
            uregex_end(regex, 0, &error) == 9);
    REQUIRE(!uregex_findNext(regex, &error) && U_SUCCESS(error));
    uregex_close(regex);
    UALanguageEntry languages[4];
    int32_t count = ualoc_getLanguagesForRegion("CN", .5, languages, 4, &error);
    REQUIRE(U_SUCCESS(error) && count > 0 && !strncmp(languages[0].languageCode, "zh", 2));
    puts("icu:embedded-data utf16 normalization casing converters collation thai-break regex "
         "apple-locale");
    u_cleanup();
    return 0;
}
