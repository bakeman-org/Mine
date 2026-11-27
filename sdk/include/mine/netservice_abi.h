/* SPDX-License-Identifier: MIT -- fixed host/guest DNS-SD event ABI. */
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum { MINE_DNSSD_BROWSE=1, MINE_DNSSD_RESOLVE=2, MINE_DNSSD_PUBLISH=3,
       MINE_DNSSD_BROWSE_DOMAINS=4, MINE_DNSSD_REGISTRATION_DOMAINS=5,
       MINE_DNSSD_MONITOR_TXT=6 };
enum { MINE_DNSSD_READY=1, MINE_DNSSD_ADD=2, MINE_DNSSD_REMOVE=3,
       MINE_DNSSD_BATCH=4, MINE_DNSSD_RESOLVED=5, MINE_DNSSD_ERROR=6,
       MINE_DNSSD_FINISHED=7, MINE_DNSSD_PUBLISHED=8, MINE_DNSSD_TXT_UPDATE=9 };
enum { MINE_DNSSD_TIMEOUT=-10001, MINE_DNSSD_INVALID=-10002, MINE_DNSSD_OVERFLOW=-10003,
       MINE_DNSSD_COLLISION=-10004, MINE_DNSSD_BAD_ARGUMENT=-10005 };
enum { MINE_DNSSD_NO_AUTO_RENAME=1 };
typedef struct mine_dnssd_event {
    uint32_t kind;
    int32_t error;
    int32_t interface_index;
    uint32_t protocol; /* 0 unspecified, 4 IPv4, 6 IPv6. */
    uint32_t address_family;
    uint16_t port; /* host endian; guest constructs Darwin sockaddr itself. */
    uint16_t reserved;
    uint32_t flags;
    uint32_t txt_length;
    char name[256],type[256],domain[256],host[256];
    uint8_t address[16],txt[65535];
} mine_dnssd_event;
/* All operation functions except cancel run on a single caller-owned thread.
 * No native function invokes guest callbacks or exposes Avahi/ELF objects.
 * DNS-SD dotted type/domain strings are accepted with or without final dot. */
uintptr_t mine_dnssd_open(uint32_t mode,const char *type,const char *domain,
                         const char *name,int32_t interface_index,uint32_t protocol,
                         uint32_t timeout_ms);
/* The caller owns the DNS-SD TXT wire bytes. They are copied before return. */
uintptr_t mine_dnssd_publish(const char *type, const char *domain, const char *name,
                            uint16_t port, const void *txt, uint32_t length);
uintptr_t mine_dnssd_publish_with_options(const char *type, const char *domain, const char *name,
                                         uint16_t port, const void *txt, uint32_t length, uint32_t flags);
/* Queues a replacement on the publisher thread. May run on another thread.
 * The caller must keep the handle open until this call returns. */
int mine_dnssd_update_txt(uintptr_t operation, const void *txt, uint32_t length);
/* next returns 1 for an event, 0 when none/cancelled, 2 when finished, -1 on
 * invalid arguments. Resolve timeout zero leaves the resolver active. */
int mine_dnssd_next(uintptr_t operation,int timeout_ms,mine_dnssd_event *event);
/* cancel may run on another thread; close requires that the polling thread
 * has returned/joined. Cancelled handles are not restarted. */
void mine_dnssd_cancel(uintptr_t operation);
void mine_dnssd_close(uintptr_t operation);
#ifdef __cplusplus
}
#endif
