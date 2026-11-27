/* SPDX-License-Identifier: MIT */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unicode/ucal.h>
#include <unicode/uclean.h>
#include <unicode/udat.h>
#include <unicode/unum.h>
#include <unicode/ustring.h>
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "icu-format:%d: %s\n", __LINE__, #x);                                  \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
static int equals(const UChar *text, int32_t length, const char *expected) {
    UChar reference[128];
    u_uastrcpy(reference, expected);
    return length == (int32_t)strlen(expected) && !memcmp(text, reference, length * sizeof(UChar));
}
int main(void) {
    UErrorCode error = U_ZERO_ERROR;
    u_init(&error);
    REQUIRE(U_SUCCESS(error));
    UNumberFormat *number = unum_open(UNUM_DECIMAL, NULL, 0, "de_DE", NULL, &error);
    REQUIRE(number && U_SUCCESS(error));
    UChar text[128];
    int32_t length = unum_formatDouble(number, 1234.5, text, 128, NULL, &error), position = 0;
    REQUIRE(U_SUCCESS(error) && equals(text, length, "1.234,5"));
    REQUIRE(unum_parseDouble(number, text, length, &position, &error) == 1234.5 &&
            position == length && U_SUCCESS(error));
    unum_close(number);
    number = unum_open(UNUM_CURRENCY, NULL, 0, "en_US", NULL, &error);
    REQUIRE(number && U_SUCCESS(error));
    length = unum_formatDouble(number, 12.5, text, 128, NULL, &error);
    REQUIRE(U_SUCCESS(error) && equals(text, length, "$12.50"));
    unum_close(number);
    UChar zone[64], pattern[64];
    u_uastrcpy(zone, "America/Los_Angeles");
    u_uastrcpy(pattern, "yyyy-MM-dd HH:mm");
    UDateFormat *date =
        udat_open(UDAT_PATTERN, UDAT_PATTERN, "en_US", zone, -1, pattern, -1, &error);
    REQUIRE(date && U_SUCCESS(error));
    length = udat_format(date, 1404172800000.0, text, 128, NULL, &error);
    REQUIRE(U_SUCCESS(error) && equals(text, length, "2014-06-30 17:00"));
    position = 0;
    REQUIRE(udat_parse(date, text, length, &position, &error) == 1404172800000.0 &&
            position == length && U_SUCCESS(error));
    udat_close(date);
    UCalendar *calendar = ucal_open(zone, -1, "en_US", UCAL_GREGORIAN, &error);
    REQUIRE(calendar && U_SUCCESS(error));
    ucal_clear(calendar);
    ucal_setDateTime(calendar, 2014, UCAL_JULY, 1, 0, 0, 0, &error);
    REQUIRE(ucal_getMillis(calendar, &error) == 1404198000000.0 && U_SUCCESS(error));
    REQUIRE(ucal_get(calendar, UCAL_ZONE_OFFSET, &error) == -28800000);
    REQUIRE(ucal_get(calendar, UCAL_DST_OFFSET, &error) == 3600000);
    ucal_close(calendar);
    puts("icu-format:decimal currency localized-parse timezone calendar historical-dst");
    u_cleanup();
    return 0;
}
