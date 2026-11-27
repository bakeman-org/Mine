/* SPDX-License-Identifier: MIT -- independent public C calling convention declarations. */
#pragma once
#include <Security/cssmtype.h>
#ifdef __cplusplus
extern "C" {
#endif
CSSM_RETURN CSSM_CL_CertCache(CSSM_CL_HANDLE,const CSSM_DATA *,CSSM_HANDLE *);
CSSM_RETURN CSSM_CL_CertAbortCache(CSSM_CL_HANDLE,CSSM_HANDLE);
CSSM_RETURN CSSM_CL_CertGetFirstCachedFieldValue(CSSM_CL_HANDLE,CSSM_HANDLE,const CSSM_OID *,CSSM_HANDLE *,uint32_t *,CSSM_DATA **);
CSSM_RETURN CSSM_CL_CertAbortQuery(CSSM_CL_HANDLE,CSSM_HANDLE);
CSSM_RETURN CSSM_CL_FreeFieldValue(CSSM_CL_HANDLE,const CSSM_OID *,CSSM_DATA *);
#ifdef __cplusplus
}
#endif
