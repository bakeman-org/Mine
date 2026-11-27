/* SPDX-License-Identifier: MIT -- HTTP transport across the guest/host boundary. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
struct mine_http_header {
    const char *name, *value;
};
struct mine_http_response;
struct mine_http_client {
    void *context;
    int (*receive_headers)(void *context, const struct mine_http_response *response);
    int (*receive_data)(void *context, const void *bytes, size_t length);
};
enum mine_http_proxy_kind {
    MINE_HTTP_PROXY_SYSTEM,
    MINE_HTTP_PROXY_DIRECT,
    MINE_HTTP_PROXY_HTTP,
    MINE_HTTP_PROXY_SOCKS5,
};
struct mine_http_request {
    const char *url, *method;
    const struct mine_http_header *headers;
    size_t header_count;
    const void *body;
    size_t length;
    int32_t has_body, output_fd;
    double timeout;
    const char *ca_file;
    const char *proxy_host;
    int32_t proxy_port;
    enum mine_http_proxy_kind proxy_kind;
};
struct mine_http_response {
    int32_t status;
    int64_t expected_length;
    const void *data;
    size_t length;
    const char *headers;
    size_t header_length;
    const char *diagnostic;
};
uintptr_t mine_http_create(void);
void mine_http_destroy(uintptr_t handle);
void mine_http_cancel(uintptr_t handle);
int mine_http_perform(uintptr_t handle, const struct mine_http_request *,
                      struct mine_http_response *);
int mine_http_perform_stream(uintptr_t handle, const struct mine_http_request *,
                             struct mine_http_response *, const struct mine_http_client *);
#ifdef __cplusplus
}
#endif
