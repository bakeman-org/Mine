/* SPDX-License-Identifier: MIT */
#ifndef MINE_UNWIND_ABI_H
#define MINE_UNWIND_ABI_H
struct dyld_unwind_sections {
    const void *mh;
    const void *dwarf_section;
    unsigned long dwarf_section_length;
    const void *compact_unwind_section;
    unsigned long compact_unwind_section_length;
};
#ifdef __cplusplus
extern "C" bool _dyld_find_unwind_sections(void *, struct dyld_unwind_sections *);
#else
_Bool _dyld_find_unwind_sections(void *, struct dyld_unwind_sections *);
#endif
#endif
