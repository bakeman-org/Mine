/* SPDX-License-Identifier: MIT */
#include <mine/spelling.h>
extern int mine_host_spelling(unsigned,const char *,const char *,char *,uint32_t);
int mine_spelling(unsigned op,const char *language,const char *word,char *out,uint32_t n){return mine_host_spelling(op,language,word,out,n);}
