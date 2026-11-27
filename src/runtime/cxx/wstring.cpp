// SPDX-License-Identifier: MIT
#include <__config>

// Upstream string.cpp omits wchar_t instantiations when wide streams and
// formatting are disabled. The basic_string ABI only needs the wchar_t memory
// primitives already provided by libSystem; publish it independently.
#if !_LIBCPP_HAS_WIDE_CHARACTERS
#undef _LIBCPP_HAS_WIDE_CHARACTERS
#define _LIBCPP_HAS_WIDE_CHARACTERS 1
#include <string>
#include <__string/extern_template_lists.h>

_LIBCPP_BEGIN_NAMESPACE_STD
#define MINE_DEFINE_WSTRING(...) template __VA_ARGS__;
#ifdef _LIBCPP_ABI_STRING_OPTIMIZED_EXTERNAL_INSTANTIATION
_LIBCPP_STRING_UNSTABLE_EXTERN_TEMPLATE_LIST(MINE_DEFINE_WSTRING, wchar_t)
#else
_LIBCPP_STRING_V1_EXTERN_TEMPLATE_LIST(MINE_DEFINE_WSTRING, wchar_t)
#endif
#undef MINE_DEFINE_WSTRING
_LIBCPP_END_NAMESPACE_STD
#endif
