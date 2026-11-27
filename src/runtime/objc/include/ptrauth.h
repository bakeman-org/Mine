/* SPDX-License-Identifier: MIT */
#ifndef MINE_OBJC_PORT_PTRAUTH_H
#define MINE_OBJC_PORT_PTRAUTH_H
#include_next <ptrauth.h>
/* Some Clang releases omit these qualifiers for ordinary pointers. */
#if !__has_feature(ptrauth_calls)
#ifndef __ptrauth_objc_method_list_imp
#define __ptrauth_objc_method_list_imp
#endif
#ifndef __ptrauth_cxx_vtable_pointer
#define __ptrauth_cxx_vtable_pointer
#endif
#endif
#endif
