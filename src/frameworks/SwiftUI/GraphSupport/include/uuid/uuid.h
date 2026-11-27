/* SPDX-License-Identifier: MIT -- Darwin libuuid public ABI declarations. */
#pragma once
typedef unsigned char uuid_t[16];
typedef char uuid_string_t[37];
#ifdef __cplusplus
extern "C" {
#endif
void uuid_copy(uuid_t destination,const uuid_t source);
int uuid_compare(const uuid_t a,const uuid_t b);
int uuid_is_null(const uuid_t value);
void uuid_unparse(const uuid_t value,uuid_string_t output);
#ifdef __cplusplus
}
#endif
