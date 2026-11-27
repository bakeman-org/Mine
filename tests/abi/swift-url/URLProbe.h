/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
NSURL *URLProbeNew(const char *) __attribute__((ns_returns_retained));
NSURL *URLProbeFromCF(const char *) __attribute__((ns_returns_retained));
unsigned URLProbeDeallocations(void);
void URLProbeReset(void);
void *URLProbePoolPush(void);
void URLProbePoolPop(void *);
const char *URLProbeRoot(void);
int URLProbeIsCFURL(NSURL *);
void URLProbeFail(void);
