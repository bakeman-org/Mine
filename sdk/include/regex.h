/* SPDX-License-Identifier: MIT -- public Darwin regular expression ABI. */
#pragma once
#include <stddef.h>
#include <sys/types.h>
#include <sys/cdefs.h>
typedef off_t regoff_t;
typedef struct {regoff_t rm_so,rm_eo;} regmatch_t;
typedef struct {int re_magic;size_t re_nsub;const char *re_endp;struct re_guts *re_g;} regex_t;
enum {REG_BASIC=0,REG_EXTENDED=1,REG_ICASE=2,REG_NOSUB=4,REG_NEWLINE=8,REG_NOSPEC=16,REG_PEND=32};
enum {REG_NOMATCH=1,REG_BADPAT,REG_ECOLLATE,REG_ECTYPE,REG_EESCAPE,REG_ESUBREG,REG_EBRACK,REG_EPAREN,REG_EBRACE,
      REG_BADBR,REG_ERANGE,REG_ESPACE,REG_BADRPT,REG_EMPTY,REG_ASSERT,REG_INVARG};
enum {REG_NOTBOL=1,REG_NOTEOL=2,REG_STARTEND=4};
__BEGIN_DECLS
int regcomp(regex_t *,const char *,int);
int regexec(const regex_t *,const char *,size_t,regmatch_t *,int);
size_t regerror(int,const regex_t *,char *,size_t);
void regfree(regex_t *);
__END_DECLS
