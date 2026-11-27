/* SPDX-License-Identifier: MIT */
#include <mine/encode_abi.h>
extern int mine_host_encode_create(const mine_encode_config *,uintptr_t *);
extern uint32_t mine_host_encode_register(void);
extern int mine_host_encode_prepare(uintptr_t);
extern int mine_host_encode_send(uintptr_t,const mine_encode_input *);
extern int mine_host_encode_receive(uintptr_t,mine_encode_packet *);
extern int mine_host_encode_complete(uintptr_t);
extern int mine_host_encode_query(uintptr_t,mine_encode_state *);
extern void mine_host_encode_destroy(uintptr_t);
extern void mine_host_encode_packet_release(uintptr_t);
int mine_encode_create(const mine_encode_config *c,uintptr_t *s){return mine_host_encode_create(c,s);}
uint32_t mine_encode_register(void){return mine_host_encode_register();}
int mine_encode_prepare(uintptr_t s){return mine_host_encode_prepare(s);}
int mine_encode_send(uintptr_t s,const mine_encode_input *i){return mine_host_encode_send(s,i);}
int mine_encode_receive(uintptr_t s,mine_encode_packet *p){return mine_host_encode_receive(s,p);}
int mine_encode_complete(uintptr_t s){return mine_host_encode_complete(s);}
int mine_encode_query(uintptr_t s,mine_encode_state *q){return mine_host_encode_query(s,q);}
void mine_encode_destroy(uintptr_t s){mine_host_encode_destroy(s);}
void mine_encode_packet_release(uintptr_t p){mine_host_encode_packet_release(p);}
