/* SPDX-License-Identifier: MIT -- map the private libc spellings used by BSD random.c. */
#pragma once
#include <stdint.h>
long mine_bsd_random(void);
void mine_bsd_srandom(unsigned);
void mine_bsd_srandomdev(void);
char *mine_bsd_initstate(unsigned,char *,size_t);
char *mine_bsd_setstate(const char *);
#define _open open
#define _close close
#define _read read
