/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Local Enchant dictionaries. List operations return the byte count including the final NUL. */
enum { MINE_SPELL_LANGUAGES, MINE_SPELL_CHECK, MINE_SPELL_SUGGEST, MINE_SPELL_HAS_DICTIONARY };
int mine_spelling(unsigned operation,const char *language,const char *word,char *out,uint32_t capacity);
#ifdef __cplusplus
}
#endif
