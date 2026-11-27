/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACHO_LDSYMS_H
#define MINE_MACHO_LDSYMS_H
#include <mach-o/loader.h>
#include <sys/cdefs.h>
__BEGIN_DECLS
extern const struct mach_header_64 _mh_execute_header, _mh_dylib_header, _mh_bundle_header;
__END_DECLS
#endif
