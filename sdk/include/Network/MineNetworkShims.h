/* SPDX-License-Identifier: MIT -- private GCD monitor, no Apple implementation. */
#pragma once
#include <mine/network_state_abi.h>
#include <dispatch/dispatch.h>
#ifdef __cplusplus
extern "C" {
#endif
void *mine_network_monitor_create(void);
int mine_network_monitor_start(void *,dispatch_queue_t,void (^handler)(const struct mine_network_path *,const struct mine_network_interface *));
void mine_network_monitor_cancel(void *);
void mine_network_monitor_release(void *);
#ifdef __cplusplus
}
#endif
