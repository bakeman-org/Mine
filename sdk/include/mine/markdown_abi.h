/* SPDX-License-Identifier: MIT -- UTF-8 CommonMark result wire format. */
#pragma once
#include <stddef.h>
#include <stdint.h>
enum { MINE_MARKDOWN_INLINE=1, MINE_MARKDOWN_PRESERVE_WHITESPACE=2,
       MINE_MARKDOWN_EXTENDED_ATTRIBUTES=4, MINE_MARKDOWN_PARTIAL=8 };
#ifdef __cplusplus
extern "C" {
#endif
long mine_markdown_parse(const char *,size_t,uint32_t,char *,size_t);
#ifdef __cplusplus
}
#endif
