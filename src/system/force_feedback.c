/* SPDX-License-Identifier: MIT */
#include <mine/force_feedback.h>
extern int mine_host_ff_open(unsigned,unsigned *,unsigned *);
extern int mine_host_ff_upload(int,struct mine_ff_parameters *);
extern int mine_host_ff_command(int,int,int);
int mine_ff_open(unsigned service,unsigned *caps,unsigned *slots) {return mine_host_ff_open(service,caps,slots);}
int mine_ff_upload(int fd,struct mine_ff_parameters *parameters) {return mine_host_ff_upload(fd,parameters);}
int mine_ff_command(int fd,int slot,int count) {return mine_host_ff_command(fd,slot,count);}
