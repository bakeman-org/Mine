/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACHO_GETSECT_H
#define MINE_MACHO_GETSECT_H
#include <mach-o/loader.h>
#ifdef __cplusplus
extern "C" {
#endif
uint8_t *getsectiondata(const struct mach_header_64 *, const char *, const char *, unsigned long *);
uint8_t *getsegmentdata(const struct mach_header_64 *, const char *, unsigned long *);
const struct section_64 *getsectbynamefromheader_64(const struct mach_header_64 *,
                                                  const char *, const char *);
/* Legacy getsect API operating on the main executable (__mh_execute_header). */
char *getsectdata(const char *, const char *, unsigned long *);
const struct section_64 *getsectbyname(const char *, const char *);
char *getsectdatafromheader(const struct mach_header *, const char *, const char *,
                            unsigned long *);
char *getsectdatafromheader_64(const struct mach_header_64 *, const char *, const char *,
                               unsigned long *);
#ifdef __cplusplus
}
#endif
#endif
