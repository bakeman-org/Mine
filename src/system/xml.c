/* SPDX-License-Identifier: MIT */
#include <mine/xml_abi.h>
extern uintptr_t mine_host_xml_parse(const void *,size_t,uint64_t,struct mine_xml_error *);
extern void mine_host_xml_destroy(uintptr_t);
extern uintptr_t mine_host_xml_root(uintptr_t);
extern uintptr_t mine_host_xml_create_document(uintptr_t);
extern uintptr_t mine_host_xml_dtd(uintptr_t);
extern uintptr_t mine_host_xml_create_dtd(const void *,size_t,uint64_t,struct mine_xml_error *);
extern int mine_host_xml_set_dtd(uintptr_t,uintptr_t,uintptr_t *);
extern void mine_host_xml_destroy_dtd(uintptr_t);
extern int mine_host_xml_set_text(uintptr_t,int32_t,const char *);
extern int mine_host_xml_validate(uintptr_t,struct mine_xml_error *);
extern size_t mine_host_xml_serialize(uintptr_t,int32_t,char *,size_t);
extern int mine_host_xml_serialize_data(uintptr_t,int32_t,void **,size_t *);
extern void mine_host_xml_info(uintptr_t,struct mine_xml_info *);
extern size_t mine_host_xml_text(uintptr_t,int32_t,char *,size_t);
extern intptr_t mine_host_xml_nodes(uintptr_t,uintptr_t,int32_t,const char *,uintptr_t *,size_t,struct mine_xml_error *);
uintptr_t mine_xml_parse(const void *p,size_t n,uint64_t o,struct mine_xml_error *e) { return mine_host_xml_parse(p,n,o,e); }
void mine_xml_destroy(uintptr_t p) { mine_host_xml_destroy(p); }
uintptr_t mine_xml_root(uintptr_t p) { return mine_host_xml_root(p); }
uintptr_t mine_xml_create_document(uintptr_t root) { return mine_host_xml_create_document(root); }
uintptr_t mine_xml_dtd(uintptr_t doc) { return mine_host_xml_dtd(doc); }
uintptr_t mine_xml_create_dtd(const void *data,size_t size,uint64_t options,struct mine_xml_error *error) {
    return mine_host_xml_create_dtd(data,size,options,error);
}
int mine_xml_set_dtd(uintptr_t doc,uintptr_t dtd,uintptr_t *detached) { return mine_host_xml_set_dtd(doc,dtd,detached); }
void mine_xml_destroy_dtd(uintptr_t dtd) { mine_host_xml_destroy_dtd(dtd); }
int mine_xml_set_text(uintptr_t node,int32_t field,const char *text) { return mine_host_xml_set_text(node,field,text); }
int mine_xml_validate(uintptr_t doc,struct mine_xml_error *error) { return mine_host_xml_validate(doc,error); }
size_t mine_xml_serialize(uintptr_t node,int32_t options,char *text,size_t capacity) {
    return mine_host_xml_serialize(node,options,text,capacity);
}
int mine_xml_serialize_data(uintptr_t node,int32_t options,void **bytes,size_t *length) {
    return mine_host_xml_serialize_data(node,options,bytes,length);
}
void mine_xml_info(uintptr_t p,struct mine_xml_info *i) { mine_host_xml_info(p,i); }
size_t mine_xml_text(uintptr_t p,int32_t f,char *b,size_t n) { return mine_host_xml_text(p,f,b,n); }
intptr_t mine_xml_nodes(uintptr_t d,uintptr_t p,int32_t q,const char *s,uintptr_t *v,size_t n,struct mine_xml_error *e) {
    return mine_host_xml_nodes(d,p,q,s,v,n,e);
}
