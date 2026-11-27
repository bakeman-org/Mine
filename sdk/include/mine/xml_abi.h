/* SPDX-License-Identifier: MIT -- opaque DOM transport shared with Foundation. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#define MINE_XML_INPUT_UTF8 (UINT64_C(1) << 63)
struct mine_xml_error { int32_t code,line,column; char message[512]; };
struct mine_xml_info { int32_t kind; int64_t line; uintptr_t parent,next,previous; };
enum { MINE_XML_NAME, MINE_XML_LOCAL_NAME, MINE_XML_URI, MINE_XML_PREFIX, MINE_XML_VALUE, MINE_XML_MARKUP,
       MINE_XML_VERSION,MINE_XML_ENCODING,MINE_XML_PUBLIC_ID,MINE_XML_SYSTEM_ID };
enum { MINE_XML_CHILDREN, MINE_XML_ATTRIBUTES, MINE_XML_ELEMENTS, MINE_XML_XPATH };
uintptr_t mine_xml_parse(const void *,size_t,uint64_t,struct mine_xml_error *);
void mine_xml_destroy(uintptr_t);
uintptr_t mine_xml_root(uintptr_t);
uintptr_t mine_xml_create_document(uintptr_t root);
uintptr_t mine_xml_dtd(uintptr_t);
uintptr_t mine_xml_create_dtd(const void *,size_t,uint64_t,struct mine_xml_error *);
int mine_xml_set_dtd(uintptr_t,uintptr_t,uintptr_t *detached);
void mine_xml_destroy_dtd(uintptr_t);
int mine_xml_set_text(uintptr_t,int32_t,const char *);
int mine_xml_validate(uintptr_t,struct mine_xml_error *);
size_t mine_xml_serialize(uintptr_t,int32_t,char *,size_t);
int mine_xml_serialize_data(uintptr_t,int32_t,void **,size_t *);
void mine_xml_info(uintptr_t,struct mine_xml_info *);
size_t mine_xml_text(uintptr_t,int32_t,char *,size_t);
intptr_t mine_xml_nodes(uintptr_t,uintptr_t,int32_t,const char *,uintptr_t *,size_t,struct mine_xml_error *);
#ifdef __cplusplus
}
#endif
