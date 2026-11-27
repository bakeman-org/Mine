/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
void probe_reset(void);
void probe_enter(void);
void probe_leave(void);
unsigned probe_count(void);
unsigned probe_overlap(void);
int probe_threads(void (*callback)(unsigned));
void probe_fail(void);
void probe_phase(unsigned phase);
