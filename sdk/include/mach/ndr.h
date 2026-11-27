/* SPDX-License-Identifier: MIT -- own declaration of the public eight-octet MIG NDR ABI. */
#pragma once
#include <stdint.h>
typedef struct {
    uint8_t mig_vers,if_vers,reserved1,mig_encoding;
    uint8_t int_rep,char_rep,float_rep,reserved2;
} NDR_record_t;
enum {NDR_PROTOCOL_2_0=0,NDR_INT_BIG_ENDIAN=0,NDR_INT_LITTLE_ENDIAN=1,
 NDR_FLOAT_IEEE=0,NDR_FLOAT_VAX=1,NDR_FLOAT_CRAY=2,NDR_FLOAT_IBM=3,
 NDR_CHAR_ASCII=0,NDR_CHAR_EBCDIC=1};
#ifdef __cplusplus
extern "C" {
#endif
extern NDR_record_t NDR_record;
#ifdef __cplusplus
}
#endif
