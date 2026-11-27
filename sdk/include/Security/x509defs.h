/* SPDX-License-Identifier: MIT -- independent public algorithm identifier layout. */
#pragma once
#include <Security/cssmtype.h>
typedef struct {CSSM_OID algorithm;CSSM_DATA parameters;} CSSM_X509_ALGORITHM_IDENTIFIER;

typedef uint8_t CSSM_BER_TAG;
typedef struct {CSSM_OID type;CSSM_BER_TAG valueType;CSSM_DATA value;} CSSM_X509_TYPE_VALUE_PAIR;
typedef struct {uint32_t numberOfPairs;CSSM_X509_TYPE_VALUE_PAIR *AttributeTypeAndValue;} CSSM_X509_RDN;
typedef struct {uint32_t numberOfRDNs;CSSM_X509_RDN *RelativeDistinguishedName;} CSSM_X509_NAME;
