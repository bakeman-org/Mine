/* SPDX-License-Identifier: MIT */
#include <mine/midi.h>
extern int mine_host_midi_endpoints(int,struct mine_midi_endpoint *,unsigned);
extern unsigned mine_host_midi_open(const char *,int,int *);
extern void mine_host_midi_close(unsigned);
extern int mine_host_midi_connect(unsigned,unsigned,int);
extern int mine_host_midi_send(unsigned,unsigned,uint64_t,const void *,unsigned);
extern int mine_host_midi_receive(unsigned,unsigned *,void *,unsigned);
int mine_midi_endpoints(int s,struct mine_midi_endpoint *p,unsigned n) {return mine_host_midi_endpoints(s,p,n);}
unsigned mine_midi_open(const char *n,int i,int *fd) {return mine_host_midi_open(n,i,fd);}
void mine_midi_close(unsigned h) {mine_host_midi_close(h);}
int mine_midi_connect(unsigned h,unsigned p,int add) {return mine_host_midi_connect(h,p,add);}
int mine_midi_send(unsigned h,unsigned p,uint64_t t,const void *d,unsigned n) {return mine_host_midi_send(h,p,t,d,n);}
int mine_midi_receive(unsigned h,unsigned *p,void *d,unsigned n) {return mine_host_midi_receive(h,p,d,n);}
