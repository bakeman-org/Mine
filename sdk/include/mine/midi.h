/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
struct mine_midi_endpoint { uint32_t id; char name[96],manufacturer[96]; };
#ifdef __cplusplus
extern "C" {
#endif
int mine_midi_endpoints(int source,struct mine_midi_endpoint *,unsigned);
unsigned mine_midi_open(const char *name,int input,int *fd);
void mine_midi_close(unsigned);
int mine_midi_connect(unsigned,unsigned,int);
int mine_midi_send(unsigned,unsigned,uint64_t,const void *,unsigned);
int mine_midi_receive(unsigned,unsigned *,void *,unsigned);
#ifdef __cplusplus
}
#endif
