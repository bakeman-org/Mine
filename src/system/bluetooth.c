/* SPDX-License-Identifier: MIT */
#include <mine/bluetooth.h>
extern int mine_host_bt_snapshot(char *,uint32_t);
extern int mine_host_bt_operation(int,const char *,const char *,int);
extern int mine_host_bt_open_channel(const char *,int,unsigned);
extern int mine_host_bt_channel_mtu(int,int);
extern int mine_host_bt_service_ports(const char *,const char *,unsigned *);
int mine_bt_open_channel(const char *address,int kind,unsigned port) {return mine_host_bt_open_channel(address,kind,port);}
int mine_bt_channel_mtu(int fd,int kind) {return mine_host_bt_channel_mtu(fd,kind);}
int mine_bt_service_ports(const char *address,const char *uuid,unsigned *ports) {return mine_host_bt_service_ports(address,uuid,ports);}
int mine_bt_snapshot(char *output,uint32_t capacity) { return mine_host_bt_snapshot(output,capacity); }
int mine_bt_operation(int operation,const char *path,const char *uuids,int duplicate) {
    return mine_host_bt_operation(operation,path,uuids,duplicate);
}
