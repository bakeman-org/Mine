/* SPDX-License-Identifier: MIT -- public RFC 4122 octet storage type. */
#pragma once
#ifdef __cplusplus
extern "C" {
#endif
typedef unsigned char uuid_t[16];
void uuid_clear(uuid_t);
void uuid_copy(uuid_t, const uuid_t);
int uuid_compare(const uuid_t, const uuid_t);
int uuid_is_null(const uuid_t);
void uuid_generate(uuid_t);
void uuid_generate_random(uuid_t);
void uuid_generate_time(uuid_t);
int uuid_parse(const char *, uuid_t);
void uuid_unparse(const uuid_t, char *);
void uuid_unparse_lower(const uuid_t, char *);
void uuid_unparse_upper(const uuid_t, char *);
#ifdef __cplusplus
}
#endif
