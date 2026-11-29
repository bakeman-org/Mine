/* SPDX-License-Identifier: MIT */
#include <ApplicationServices/Processes.h>
#include <mine/app_discovery.h>
#include <limits.h>
#include <string.h>
#include <unistd.h>

enum { invalidParameter=-50, processNotFound=-600 };

static uint32_t generation(uint64_t start) {
    uint32_t value=(uint32_t)start ^ (uint32_t)(start>>32);
    return value ? value : UINT32_MAX;
}

int32_t GetProcessForPID(pid_t pid,ProcessSerialNumber *process) {
    if (!process)return invalidParameter;
    uint64_t start=pid>0 ? mine_app_start_ticks(pid) : 0;
    if (!start) {
        *process=(ProcessSerialNumber){0,kNoProcess};
        return processNotFound;
    }
    *process=(ProcessSerialNumber){generation(start),(uint32_t)pid};
    return 0;
}

int32_t GetProcessPID(const ProcessSerialNumber *process,pid_t *pid) {
    if (!process || !pid)return invalidParameter;
    *pid=0;
    if (!process->highLongOfPSN && process->lowLongOfPSN==kCurrentProcess) {
        *pid=getpid();
        return 0;
    }
    if (!process->highLongOfPSN || process->lowLongOfPSN>INT_MAX)return processNotFound;
    pid_t target=(pid_t)process->lowLongOfPSN;
    uint64_t start=mine_app_start_ticks(target);
    if (!start || generation(start)!=process->highLongOfPSN)return processNotFound;
    *pid=target;
    return 0;
}

int16_t GetCurrentProcess(ProcessSerialNumber *process) {
    return (int16_t)GetProcessForPID(getpid(),process);
}

int32_t GetProcessInformation(const ProcessSerialNumber *process,ProcessInfoRec *info) {
    if (!info)return invalidParameter;
    ProcessSerialNumber current;
    if (process)current=*process;
    else if (GetCurrentProcess(&current))return processNotFound;
    if (info->processInfoLength>=sizeof(*info)) {
        info->processNumber=current;
        info->processType=0;
        info->processMode=0;
        if (info->processName&&info->processInfoLength>=sizeof(*info)+32) {
            info->processName[0]=5;
            memcpy(info->processName+1,"guest",5);
        }
    }
    return 0;
}

int16_t SameProcess(const ProcessSerialNumber *left,const ProcessSerialNumber *right,uint8_t *same) {
    if (!same)return invalidParameter;
    *same=0;
    pid_t a,b;
    int32_t status=GetProcessPID(left,&a);
    if (!status)status=GetProcessPID(right,&b);
    if (!status)*same=a==b;
    return (int16_t)status;
}
