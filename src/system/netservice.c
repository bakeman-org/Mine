/* SPDX-License-Identifier: MIT */
#include <mine/netservice_abi.h>
extern uintptr_t mine_host_dnssd_open(uint32_t,const char *,const char *,const char *,int32_t,uint32_t,uint32_t);
extern uintptr_t mine_host_dnssd_publish(const char *, const char *, const char *,
                                        uint16_t, const void *, uint32_t);
extern uintptr_t mine_host_dnssd_publish_with_options(const char *, const char *, const char *,
                                                     uint16_t, const void *, uint32_t, uint32_t);
extern int mine_host_dnssd_update_txt(uintptr_t,const void *,uint32_t);
uintptr_t mine_dnssd_publish(const char *type, const char *domain, const char *name,
                            uint16_t port, const void *txt, uint32_t length) {
    return mine_host_dnssd_publish(type, domain, name, port, txt, length);
}
uintptr_t mine_dnssd_publish_with_options(const char *type, const char *domain, const char *name,
                                         uint16_t port, const void *txt, uint32_t length, uint32_t flags) {
    return mine_host_dnssd_publish_with_options(type, domain, name, port, txt, length, flags);
}
int mine_dnssd_update_txt(uintptr_t operation, const void *txt, uint32_t length) {
    return mine_host_dnssd_update_txt(operation, txt, length);
}
extern int mine_host_dnssd_next(uintptr_t,int,mine_dnssd_event *);
extern void mine_host_dnssd_cancel(uintptr_t);
extern void mine_host_dnssd_close(uintptr_t);
uintptr_t mine_dnssd_open(uint32_t a,const char *b,const char *c,const char *d,int32_t e,uint32_t f,uint32_t g) {return mine_host_dnssd_open(a,b,c,d,e,f,g);}
int mine_dnssd_next(uintptr_t a,int b,mine_dnssd_event *c) {return mine_host_dnssd_next(a,b,c);}
void mine_dnssd_cancel(uintptr_t a) {mine_host_dnssd_cancel(a);}
void mine_dnssd_close(uintptr_t a) {mine_host_dnssd_close(a);}
