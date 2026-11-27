/* SPDX-License-Identifier: MIT -- reuse upstream cryptography and verification. */
#pragma once
#include <mbedtls/mbedtls_config.h>
/* libcurl supplies its socket I/O. No duplicate socket or alarm backend. */
#undef MBEDTLS_NET_C
#undef MBEDTLS_TIMING_C
#define MBEDTLS_THREADING_C
#define MBEDTLS_THREADING_PTHREAD
