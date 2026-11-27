/* SPDX-License-Identifier: MIT */
#ifndef MINE_LINKER_SET_H
#define MINE_LINKER_SET_H
#include <crt_externs.h>
#include <mach-o/getsect.h>
/* getsectiondata supplies a slid pointer; the old getsectdatafromheader API
 * used by Apple's macro requires the caller to add the slide separately. */
static inline void *mine_linker_set_bound(const char *name, int end) {
    unsigned long size = 0;
    const struct mach_header_64 *header = (const struct mach_header_64 *)_NSGetMachExecuteHeader();
    uint8_t *start = getsectiondata(header, "__DATA", name, &size);
    return start && end ? start + size : start;
}
#define LINKER_SET_FOREACH(variable, type, section)                                                \
    for (variable = (type)mine_linker_set_bound(section, 0);                                       \
         variable && variable < (type)mine_linker_set_bound(section, 1); ++variable)
#endif
