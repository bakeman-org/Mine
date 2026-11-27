/* SPDX-License-Identifier: MIT -- private shared CF conversion, no fake store. */
#pragma once
#include <Security/SecItem.h>
#include <CoreFoundation/CFData.h>
#include <mine/secret_abi.h>
OSStatus mineSecEncodeRequest(uint32_t,CFDictionaryRef,CFDictionaryRef,CFDataRef *,uint32_t *);
OSStatus mineSecDecodeResult(CFDataRef,uint32_t,CFTypeRef *);
OSStatus mineSecHostStatus(int32_t);
