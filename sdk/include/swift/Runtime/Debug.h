/* SPDX-License-Identifier: MIT -- actual existing Swift runtime C ABI declaration. */
#pragma once
#include <stdint.h>
#include <stdlib.h>
namespace swift { extern "C" void swift_reportError(uint32_t flags,const char *message); }
