/* SPDX-License-Identifier: MIT -- complete byte operations used by Compute image traces. */
#include <uuid/uuid.h>
#include <string.h>
void uuid_copy(uuid_t destination,const uuid_t source){memcpy(destination,source,16);}
int uuid_compare(const uuid_t a,const uuid_t b){return memcmp(a,b,16);}
int uuid_is_null(const uuid_t value){unsigned char bytes=0;for(unsigned n=0;n<16;n++)bytes|=value[n];return !bytes;}
void uuid_unparse(const uuid_t value,uuid_string_t output){
 const char *hex="0123456789abcdef";unsigned p=0;
 for(unsigned n=0;n<16;n++){if(n==4||n==6||n==8||n==10)output[p++]='-';output[p++]=hex[value[n]>>4];output[p++]=hex[value[n]&15];}
 output[p]=0;
}
