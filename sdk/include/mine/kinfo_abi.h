/* SPDX-License-Identifier: MIT -- Darwin LP64 KERN_PROC record layout. */
#pragma once
#include <stdint.h>
struct mine_kinfo_timeval {
    int64_t seconds;
    int32_t microseconds, padding;
};
struct extern_proc {
    struct mine_kinfo_timeval p_starttime;
    uint64_t reserved0[2];
    int32_t p_flag;
    int8_t p_stat;
    int32_t p_pid, p_oppid, p_dupfd;
    unsigned char reserved1[100];
    struct mine_kinfo_timeval p_rtime;
    unsigned char reserved2[74];
    int8_t p_nice;
    char p_comm[17];
    unsigned char reserved3[36];
};
struct eproc {
    unsigned char reserved0[96];
    uint32_t real_uid, saved_uid, real_gid, saved_gid;
    unsigned char reserved1[12];
    uint32_t effective_uid;
    int16_t group_count;
    uint32_t groups[16];
    unsigned char reserved2[68];
    int32_t e_ppid, e_pgid;
    unsigned char reserved3[80];
};
struct kinfo_proc {
    struct extern_proc kp_proc;
    struct eproc kp_eproc;
};
