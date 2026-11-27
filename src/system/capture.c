/* SPDX-License-Identifier: MIT */
#include <mine/capture_abi.h>
extern void mine_host_capture_devices(int, mine_capture_visitor, void *);
void mine_capture_devices(int kind, mine_capture_visitor visit, void *context) {
    mine_host_capture_devices(kind, visit, context);
}
