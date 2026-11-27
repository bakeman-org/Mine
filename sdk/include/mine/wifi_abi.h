// SPDX-License-Identifier: MIT
#ifndef MINE_WIFI_ABI_H
#define MINE_WIFI_ABI_H

#include <stddef.h>
#include <stdint.h>

enum { MINE_WIFI_POWERED = 1u, MINE_WIFI_ASSOCIATED = 2u };
enum { MINE_WIFI_MODE_NONE, MINE_WIFI_MODE_STATION, MINE_WIFI_MODE_IBSS, MINE_WIFI_MODE_AP };
enum { MINE_WIFI_PHY_NONE, MINE_WIFI_PHY_11A, MINE_WIFI_PHY_11B, MINE_WIFI_PHY_11G,
       MINE_WIFI_PHY_11N, MINE_WIFI_PHY_11AC, MINE_WIFI_PHY_11AX, MINE_WIFI_PHY_11BE };

typedef struct {
    char name[16];
    uint32_t flags;
    uint32_t mode;
    uint32_t phy;
    uint32_t frequency_mhz;
    uint32_t transmit_100kbps;
    int32_t signal_dbm;
    int32_t noise_dbm;
} mine_wifi_interface;

#ifdef __cplusplus
extern "C" {
#endif
// With a null output, return the number available. Otherwise return the number copied.
// A null name selects all interfaces, in default-interface order.
size_t mine_host_wifi_interfaces(const char *name, mine_wifi_interface *out, size_t capacity);
#ifdef __cplusplus
}
#endif

#endif
