/* SPDX-License-Identifier: MIT */
#ifndef MINE_OSCACHECONTROL_H
#define MINE_OSCACHECONTROL_H
#include <stddef.h>
#include <sys/cdefs.h>
__BEGIN_DECLS
void sys_icache_invalidate(void *, size_t);
void sys_dcache_flush(void *, size_t);
__END_DECLS
#endif
