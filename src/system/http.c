/* SPDX-License-Identifier: MIT */
#include <mine/http_abi.h>
extern uintptr_t mine_host_http_create(void);
extern void mine_host_http_destroy(uintptr_t);
extern void mine_host_http_cancel(uintptr_t);
extern int mine_host_http_perform(uintptr_t, const struct mine_http_request *,
                                  struct mine_http_response *);
extern int mine_host_http_perform_stream(uintptr_t,const struct mine_http_request *,
    struct mine_http_response *,const struct mine_http_client *);
uintptr_t mine_http_create(void) {
    return mine_host_http_create();
}
void mine_http_destroy(uintptr_t h) {
    mine_host_http_destroy(h);
}
void mine_http_cancel(uintptr_t h) {
    mine_host_http_cancel(h);
}
int mine_http_perform(uintptr_t h, const struct mine_http_request *r,
                      struct mine_http_response *out) {
    return mine_host_http_perform(h, r, out);
}
int mine_http_perform_stream(uintptr_t h,const struct mine_http_request *r,
    struct mine_http_response *out,const struct mine_http_client *client) {
    return mine_host_http_perform_stream(h,r,out,client);
}
