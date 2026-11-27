/* SPDX-License-Identifier: MIT */
#include <mine/markdown_abi.h>
#if defined(__arm64__)
#define mine_host_markdown_parse mine_host_arm64_markdown_parse
#endif
extern long mine_host_markdown_parse(const char *,size_t,uint32_t,char *,size_t);
long mine_markdown_parse(const char *text,size_t length,uint32_t options,char *result,size_t capacity) {
    return mine_host_markdown_parse(text,length,options,result,capacity);
}
