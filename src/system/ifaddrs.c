/* SPDX-License-Identifier: MIT -- guest-owned Darwin list, no Linux struct casts. */
#include <ifaddrs.h>
#include <mine/ifaddrs_abi.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
_Static_assert(sizeof(struct ifaddrs)==56,"Darwin ifaddrs size");
_Static_assert(offsetof(struct ifaddrs,ifa_addr)==24,"Darwin ifaddrs address offset");
_Static_assert(offsetof(struct ifaddrs,ifa_netmask)==32,"Darwin ifaddrs mask offset");
_Static_assert(offsetof(struct ifaddrs,ifa_dstaddr)==40,"Darwin ifaddrs destination offset");
_Static_assert(sizeof(struct mine_ifaddrs_info)==24,"snapshot info size");
_Static_assert(sizeof(struct mine_ifaddr_record)==416,"snapshot record size");
struct Allocation {uint64_t magic;size_t bytes;};
#define MAGIC UINT64_C(0x4d494e4549464144)
int getifaddrs(struct ifaddrs **out){
 if(!out){errno=EINVAL;return -1;}*out=NULL;uint64_t handle=0;struct mine_ifaddrs_info info={sizeof(info),0,0,0};int status=mine_host_ifaddrs_create(&handle,&info);if(status){errno=status;return -1;}
 size_t count=info.count,names=info.name_bytes;void *temporary=NULL;struct Allocation *allocation=NULL;
 if(info.count>SIZE_MAX/sizeof(struct mine_ifaddr_record)||info.name_bytes>SIZE_MAX-count*sizeof(struct mine_ifaddr_record)){status=EOVERFLOW;goto done;}
 if(!count){status=0;goto done;}
 temporary=malloc(count*sizeof(struct mine_ifaddr_record)+names);if(!temporary){status=ENOMEM;goto done;}
 struct mine_ifaddr_record *records=temporary;char *strings=(char *)(records+count);
 status=mine_host_ifaddrs_copy(handle,records,count,strings,names);if(status)goto done;
 if(count>(SIZE_MAX-sizeof(struct Allocation)-7)/(sizeof(struct ifaddrs)+3*128)||names>SIZE_MAX-sizeof(struct Allocation)-7-count*(sizeof(struct ifaddrs)+3*128)){status=EOVERFLOW;goto done;}
 size_t bytes=sizeof(struct Allocation)+count*sizeof(struct ifaddrs)+names;bytes=(bytes+7)&~(size_t)7;bytes+=count*3*128;
 allocation=calloc(1,bytes);if(!allocation){status=ENOMEM;goto done;}allocation->magic=MAGIC;allocation->bytes=bytes;
 struct ifaddrs *nodes=(struct ifaddrs *)(allocation+1);char *nameBase=(char *)(nodes+count);unsigned char *addresses=(unsigned char *)(((uintptr_t)(nameBase+names)+7)&~(uintptr_t)7);memcpy(nameBase,strings,names);
 for(size_t i=0;i<count;i++){
  struct mine_ifaddr_record *r=&records[i];if(r->name_offset>=names||!memchr(strings+r->name_offset,0,names-r->name_offset)||r->addr_length>128||r->netmask_length>128||r->dst_length>128){status=EIO;goto done;}
  nodes[i].ifa_next=i+1<count?&nodes[i+1]:NULL;nodes[i].ifa_name=nameBase+r->name_offset;nodes[i].ifa_flags=r->flags;nodes[i].ifa_data=NULL;
  const unsigned char *source[3]={r->addr,r->netmask,r->dst};size_t lengths[3]={r->addr_length,r->netmask_length,r->dst_length};struct sockaddr **targets[3]={&nodes[i].ifa_addr,&nodes[i].ifa_netmask,&nodes[i].ifa_dstaddr};
  for(unsigned j=0;j<3;j++)if(lengths[j]){unsigned char *dst=addresses+(i*3+j)*128;memcpy(dst,source[j],lengths[j]);*targets[j]=(struct sockaddr *)dst;}
 }
 *out=nodes;allocation=NULL;status=0;
 done:free(temporary);free(allocation);{int released=mine_host_ifaddrs_release(handle);if(!status&&released)status=released;}if(status){if(*out){free((struct Allocation *)*out-1);*out=NULL;}errno=status;return -1;}return 0;
}
void freeifaddrs(struct ifaddrs *list){if(!list)return;struct Allocation *a=(struct Allocation *)list-1;if(a->magic!=MAGIC){errno=EINVAL;return;}a->magic=0;free(a);}
