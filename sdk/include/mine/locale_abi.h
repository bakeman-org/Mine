/* SPDX-License-Identifier: MIT -- Mine's private bridge state slots. */
#ifndef MINE_LOCALE_ABI_H
#define MINE_LOCALE_ABI_H
enum mine_conversion_slot {
    MINE_MBRTOWC,
    MINE_MBRLEN,
    MINE_WCRTOMB,
    MINE_MBSNRTOWCS,
    MINE_WCSNRTOMBS,
    MINE_MBTOWC,
    MINE_MBLEN,
    MINE_WCTOMB,
    MINE_MBSRTOWCS,
    MINE_WCSRTOMBS
};
#endif
