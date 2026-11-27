/* SPDX-License-Identifier: MIT */
#include <mine/iokit_abi.h>
extern int mine_host_iokit_query(const char *,const char *,uint32_t *);
extern int mine_host_iokit_match(const char *, const char *, const char *, const uint64_t *, uint32_t *);
extern int mine_host_iokit_get_pci(uint32_t, struct mine_iokit_pci_info *);
extern int mine_host_iokit_get_platform(uint32_t, struct mine_iokit_platform_info *);
extern uint32_t mine_host_iokit_next(uint32_t);
extern int mine_host_iokit_info(uint32_t,struct mine_iokit_info *);
extern int mine_host_iokit_conforms(uint32_t,const char *);
extern int mine_host_iokit_main(uint32_t *);
extern int mine_host_iokit_valid_main(uint32_t);
extern int mine_host_iokit_parent(uint32_t, const char *, uint32_t *);
extern int mine_host_iokit_display_service(uint32_t, uint32_t *);
extern int mine_host_iokit_get_display(uint32_t, struct mine_iokit_display_info *);
int mine_iokit_main(uint32_t *port) { return mine_host_iokit_main(port); }
int mine_iokit_valid_main(uint32_t port) { return mine_host_iokit_valid_main(port); }
int mine_iokit_parent(uint32_t port, const char *plane, uint32_t *parent) {
    return mine_host_iokit_parent(port, plane, parent);
}
int mine_iokit_query(const char *p,const char *b,uint32_t *out) { return mine_host_iokit_query(p,b,out); }
int mine_iokit_match(const char *p, const char *b, const char *name, const uint64_t *id, uint32_t *out) {
    return mine_host_iokit_match(p, b, name, id, out);
}
int mine_iokit_get_pci(uint32_t service, struct mine_iokit_pci_info *out) {
    return mine_host_iokit_get_pci(service, out);
}
int mine_iokit_get_platform(uint32_t service, struct mine_iokit_platform_info *out) {
    return mine_host_iokit_get_platform(service, out);
}
uint32_t mine_iokit_next(uint32_t p) { return mine_host_iokit_next(p); }
int mine_iokit_info(uint32_t p,struct mine_iokit_info *out) { return mine_host_iokit_info(p,out); }
int mine_iokit_conforms(uint32_t p,const char *n) { return mine_host_iokit_conforms(p,n); }
int mine_iokit_display_service(uint32_t display, uint32_t *service) {
    return mine_host_iokit_display_service(display, service);
}
int mine_iokit_get_display(uint32_t service, struct mine_iokit_display_info *out) {
    return mine_host_iokit_get_display(service, out);
}
