/* SPDX-License-Identifier: MIT -- explicit resolver configuration value ABI. */
#pragma once
#include <stdint.h>
struct mine_resolver_config {
    int32_t retrans,retry,count,ndots,sort_count;
    uint32_t reserved;
    uint64_t options;
    uint16_t id,reserved16;
    uint32_t reserved32;
    uint8_t servers[3][128];
    char domain[256],search[6][256];
    struct { uint32_t address,mask; } sort[10];
};
#ifdef __cplusplus
extern "C" {
#endif
int mine_resolver_snapshot(struct mine_resolver_config *);
/* Guest-local configuration generation. The DNS packet ID is excluded. A
 * failed snapshot still publishes a generation for the unavailable state. */
int mine_resolver_snapshot_version(struct mine_resolver_config *, uint64_t *);
#ifdef __cplusplus
}
#endif
