/* SPDX-License-Identifier: MIT */
#include <iconv.h>
extern iconv_t mine_host_arm64_iconv_open(const char *,const char *);
extern size_t mine_host_arm64_iconv(iconv_t,char **,size_t *,char **,size_t *);
extern int mine_host_arm64_iconv_close(iconv_t);
iconv_t iconv_open(const char *to,const char *from) { return mine_host_arm64_iconv_open(to,from); }
size_t iconv(iconv_t descriptor,char **input,size_t *left,char **output,size_t *space) {
    return mine_host_arm64_iconv(descriptor,input,left,output,space);
}
int iconv_close(iconv_t descriptor) { return mine_host_arm64_iconv_close(descriptor); }
