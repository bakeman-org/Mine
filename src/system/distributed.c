/* SPDX-License-Identifier: MIT */
#include <mine/distributed_abi.h>
extern uintptr_t mine_host_distributed_open(void);
extern int mine_host_distributed_fd(uintptr_t);
extern int mine_host_distributed_send(uintptr_t, const void *, size_t);
extern int mine_host_distributed_receive(uintptr_t, void *, size_t);
extern void mine_host_distributed_close(uintptr_t);
uintptr_t mine_distributed_open(void) {
    return mine_host_distributed_open();
}
int mine_distributed_fd(uintptr_t e) {
    return mine_host_distributed_fd(e);
}
int mine_distributed_send(uintptr_t e, const void *b, size_t n) {
    return mine_host_distributed_send(e, b, n);
}
int mine_distributed_receive(uintptr_t e, void *b, size_t n) {
    return mine_host_distributed_receive(e, b, n);
}
void mine_distributed_close(uintptr_t e) {
    mine_host_distributed_close(e);
}
