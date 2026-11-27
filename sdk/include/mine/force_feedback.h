/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
struct mine_ff_parameters {
    int32_t slot,type,magnitude,end_magnitude,offset;
    uint32_t duration,delay,period,phase,direction,attack_time,attack_level,fade_time,fade_level;
};
#ifdef __cplusplus
extern "C" {
#endif
int mine_ff_open(unsigned service,unsigned *caps,unsigned *slots);
int mine_ff_upload(int fd,struct mine_ff_parameters *);
int mine_ff_command(int fd,int slot,int count);
#ifdef __cplusplus
}
#endif
