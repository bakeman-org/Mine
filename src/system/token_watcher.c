/* SPDX-License-Identifier: MIT */
#include <mine/token_watcher.h>
extern int mine_host_token_snapshot(char *,uint32_t);
int mine_token_snapshot(char *out,uint32_t capacity) {return mine_host_token_snapshot(out,capacity);}
