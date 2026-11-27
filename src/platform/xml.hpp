// SPDX-License-Identifier: MIT
#pragma once
#include "../../sdk/include/mine/xml_abi.h"
namespace mine::xml_bridge {
uintptr_t parse(const void *, size_t, uint64_t, mine_xml_error *);
void destroy(uintptr_t);
uintptr_t root(uintptr_t);
uintptr_t create_document(uintptr_t);
uintptr_t dtd(uintptr_t);
uintptr_t create_dtd(const void *, size_t, uint64_t, mine_xml_error *);
int set_dtd(uintptr_t, uintptr_t, uintptr_t *);
void destroy_dtd(uintptr_t);
int set_text(uintptr_t, int32_t, const char *);
int validate(uintptr_t, mine_xml_error *);
size_t serialize(uintptr_t, int32_t, char *, size_t);
int serialize_data(uintptr_t, int32_t, void **, size_t *);
void info(uintptr_t, struct mine_xml_info *);
size_t text(uintptr_t, int32_t, char *, size_t);
intptr_t nodes(uintptr_t, uintptr_t, int32_t, const char *, uintptr_t *, size_t, mine_xml_error *);
}
