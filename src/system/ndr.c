/* SPDX-License-Identifier: MIT -- public NDR representation data for Mine's guests. */
#include <mach/ndr.h>
#if __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error "Mine's NDR data requires a little-endian guest ABI"
#endif
_Static_assert(sizeof(NDR_record_t)==8,"MIG NDR record is eight octets");
NDR_record_t NDR_record={.mig_encoding=NDR_PROTOCOL_2_0,.int_rep=NDR_INT_LITTLE_ENDIAN,
 .char_rep=NDR_CHAR_ASCII,.float_rep=NDR_FLOAT_IEEE};
