/* SPDX-License-Identifier: MIT -- Darwin BSD process information ABI. */
#pragma once
#include <stdint.h>

#define PROC_ALL_PIDS 1

#define PROC_PIDTBSDINFO 3
#define PROC_PIDTBSDINFO_SIZE (sizeof(struct proc_bsdinfo))
#define PROC_PIDT_SHORTBSDINFO 13
#define PROC_PIDT_SHORTBSDINFO_SIZE (sizeof(struct proc_bsdshortinfo))

#define PROC_FLAG_SYSTEM   0x0001
#define PROC_FLAG_TRACED   0x0002
#define PROC_FLAG_INEXIT   0x0004
#define PROC_FLAG_LP64     0x0010
#define PROC_FLAG_SLEADER  0x0020
#define PROC_FLAG_CTTY     0x0040
#define PROC_FLAG_CONTROLT 0x0080
#define PROC_FLAG_PSUGID   0x2000
#define PROC_FLAG_EXEC     0x4000

struct proc_bsdinfo {
    uint32_t pbi_flags, pbi_status, pbi_xstatus, pbi_pid, pbi_ppid;
    uint32_t pbi_uid, pbi_gid, pbi_ruid, pbi_rgid, pbi_svuid, pbi_svgid;
    uint32_t rfu_1;
    char pbi_comm[16];
    char pbi_name[32];
    uint32_t pbi_nfiles, pbi_pgid, pbi_pjobc, e_tdev, e_tpgid;
    int32_t pbi_nice;
    uint64_t pbi_start_tvsec, pbi_start_tvusec;
};

struct proc_bsdshortinfo {
    uint32_t pbsi_pid, pbsi_ppid, pbsi_pgid, pbsi_status;
    char pbsi_comm[16];
    uint32_t pbsi_flags, pbsi_uid, pbsi_gid, pbsi_ruid, pbsi_rgid, pbsi_svuid, pbsi_svgid, pbsi_rfu;
};
