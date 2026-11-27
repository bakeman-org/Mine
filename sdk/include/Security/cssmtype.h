/* SPDX-License-Identifier: MIT -- independent public LP64 CSSM ABI declarations. */
#pragma once
#include <stddef.h>
#include <stdint.h>
typedef intptr_t CSSM_HANDLE;
typedef CSSM_HANDLE CSSM_CL_HANDLE;
typedef CSSM_HANDLE CSSM_DL_HANDLE, CSSM_DB_HANDLE;
typedef struct { CSSM_DL_HANDLE DLHandle; CSSM_DB_HANDLE DBHandle; } CSSM_DL_DB_HANDLE;
typedef int32_t CSSM_RETURN;
typedef size_t CSSM_SIZE;
typedef struct cssm_data {size_t Length;uint8_t *Data;} CSSM_DATA;
typedef CSSM_DATA CSSM_OID;
typedef CSSM_DATA *CSSM_DATA_PTR;
#define CSSM_OK ((CSSM_RETURN)0)
#define CSSM_INVALID_HANDLE ((CSSM_HANDLE)0)

typedef uint32_t CSSM_CERT_TYPE, CSSM_CERT_ENCODING;
#define CSSM_CERT_X_509v1 1
#define CSSM_CERT_X_509v2 2
#define CSSM_CERT_X_509v3 3
#define CSSM_CERT_ENCODING_BER 2
#define CSSM_CERT_ENCODING_DER 3

typedef uint32_t CSSM_TP_ACTION;
#define CSSM_TP_ACTION_DEFAULT 0
