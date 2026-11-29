/* SPDX-License-Identifier: MIT */
#pragma once
#include <sys/types.h>
#include <stdint.h>

typedef struct ProcessSerialNumber {
    uint32_t highLongOfPSN, lowLongOfPSN;
} ProcessSerialNumber;

enum { kNoProcess=0, kSystemProcess=1, kCurrentProcess=2 };

#ifdef __cplusplus
extern "C" {
#endif
int32_t GetProcessForPID(pid_t pid,ProcessSerialNumber *process);
int32_t GetProcessPID(const ProcessSerialNumber *process,pid_t *pid);
int16_t GetCurrentProcess(ProcessSerialNumber *process);
int16_t SameProcess(const ProcessSerialNumber *left,const ProcessSerialNumber *right,uint8_t *same);
enum { kProcessTransformToForegroundApplication = 1 };
int32_t TransformProcessType(ProcessSerialNumber *process, uint32_t transform);
typedef struct ProcessInfoRec {
    uint32_t processInfoLength;
    unsigned char *processName;
    ProcessSerialNumber processNumber;
    uint32_t processType;
    uint32_t processMode;
} ProcessInfoRec;
int32_t GetProcessInformation(const ProcessSerialNumber *process, ProcessInfoRec *info);
#ifdef __cplusplus
}
#endif
