/* SPDX-License-Identifier: MIT */
#ifndef MINE_VARARGS_ABI_H
#define MINE_VARARGS_ABI_H
/* Both supported x86_64 SysV targets use this va_list layout. Passing its
 * fields explicitly keeps the bridge independent of a native va_list typedef. */
struct mine_va_list {
    unsigned int gp_offset, fp_offset;
    void *overflow_arg_area, *reg_save_area;
};
#endif
