/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
NSData * _Nonnull DataProbeNew(NSInteger) __attribute__((ns_returns_retained));
NSMutableData * _Nonnull DataProbeMutable(NSInteger) __attribute__((ns_returns_retained));
NSData * _Nonnull DataProbeCF(NSInteger) __attribute__((ns_returns_retained));
void * _Nullable DataProbeAlloc(NSInteger);
void DataProbeFree(void * _Nonnull, NSInteger);
void * _Nullable DataProbeMap(NSInteger);
void DataProbeUnmap(void * _Nonnull, NSInteger);
unsigned DataProbeDeallocations(void);
unsigned DataProbeFrees(void);
unsigned DataProbeUnmaps(void);
int DataProbeCFRead(NSData * _Nonnull, NSInteger);
void DataProbeReset(void);
void * _Nonnull DataProbePoolPush(void);
void DataProbePoolPop(void * _Nonnull);
const char * _Nonnull DataProbeRoot(void);
void DataProbeFail(void);
