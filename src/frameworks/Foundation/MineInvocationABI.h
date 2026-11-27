/* SPDX-License-Identifier: MIT -- Darwin scalar and record argument classification. */
#pragma once
#import "FoundationPrivate.h"
#import <Foundation/NSValue.h>
#include "MineInvocationFrame.h"
#include <stdint.h>
#include <string.h>
typedef struct {NSUInteger integers,vectors,stackBytes;} MineABICursor;
static inline const char *mineABIUnqualified(const char *type){while(*type&&strchr("rnNoORV",*type))++type;return type;}
static inline NSUInteger mineABIAlign(NSUInteger value,NSUInteger alignment){if(value>SIZE_MAX-(alignment-1))mineRaise(NSMallocException,@"Invocation frame exceeds address space");return(value+alignment-1)&~(alignment-1);}
static inline BOOL mineABIIntegerScalar(char kind) { return kind && strchr("cCsSiIlLqQB", kind); }
static inline uint64_t mineABIExtendInteger(char kind, const void *bytes, NSUInteger length) {
    uint64_t value = 0;
    memcpy(&value, bytes, length);
    switch (kind) {
    case 'c': return (int8_t)value;
    case 's': return (int16_t)value;
    case 'i': case 'l': return (int32_t)value;
    default: return value;
    }
}

#if defined(__arm64__)
#include "MineInvocationARM64.h"
#else
enum {MineABINone=0,MineABIInteger=1,MineABISSE=2};
typedef struct {NSUInteger size,alignment;unsigned classes[2];BOOL memory,x87;} MineABIShape;
static inline void mineABIMerge(MineABIShape *shape,NSUInteger offset,NSUInteger size,unsigned kind){if(!size)return;for(NSUInteger i=offset/8;i<=(offset+size-1)/8;++i){if(i>=2){shape->memory=YES;return;}if(shape->classes[i]==MineABINone)shape->classes[i]=kind;else if(shape->classes[i]!=kind)shape->classes[i]=MineABIInteger;}}
static inline void mineABIFields(const char *type,NSUInteger offset,MineABIShape *shape){NSUInteger size=0,alignment=1;const char *end=NSGetSizeAndAlignment(type,&size,&alignment),*p=mineABIUnqualified(type);if(offset%alignment){shape->memory=YES;return;}if(!size)return;char kind=*p++;
 if(kind=='D'){shape->x87=YES;shape->memory=YES;return;}
 if(kind=='f'||kind=='d'){mineABIMerge(shape,offset,size,MineABISSE);return;}
 if(kind=='j'){if(*p=='D'){shape->x87=YES;shape->memory=YES;return;}mineABIMerge(shape,offset,size,MineABISSE);return;}
 if(kind=='['){NSUInteger count=0;while(*p>='0'&&*p<='9')count=count*10+(*p++-'0');NSUInteger stride=0;NSGetSizeAndAlignment(p,&stride,NULL);if(stride)for(NSUInteger i=0;i<count;++i)mineABIFields(p,offset+i*stride,shape);return;}
 if(kind=='{'||kind=='('){char close=kind=='{'?'}':')';while(p<end&&*p!='='&&*p!=close)++p;if(*p!='=')mineRaise(NSInvalidArgumentException,@"Opaque by-value invocation record");++p;NSUInteger cursor=0;while(p<end&&*p!=close){if(*p=='\"'){++p;while(p<end&&*p!='\"')++p;if(p<end)++p;}NSUInteger bytes=0,align=1;const char *next=NSGetSizeAndAlignment(p,&bytes,&align);if(kind=='{')cursor=mineABIAlign(cursor,align);mineABIFields(p,offset+(kind=='{'?cursor:0),shape);if(kind=='{')cursor+=bytes;p=next;}return;}
 mineABIMerge(shape,offset,size,MineABIInteger);
}
static inline MineABIShape mineABIClassify(const char *type){MineABIShape shape={0};NSGetSizeAndAlignment(type,&shape.size,&shape.alignment);const char *kind=mineABIUnqualified(type);if(*kind=='D'||(*kind=='j'&&kind[1]=='D')){shape.memory=YES;shape.x87=YES;return shape;}if(shape.size>16){shape.memory=YES;return shape;}mineABIFields(type,0,&shape);return shape;}
static inline BOOL mineABIInRegisters(MineABIShape shape,MineABICursor *cursor){if(shape.memory)return NO;NSUInteger integers=0,vectors=0;for(unsigned i=0;i<2;++i){integers+=shape.classes[i]==MineABIInteger;vectors+=shape.classes[i]==MineABISSE;}return cursor->integers+integers<=MINE_INVOKE_INTEGER_COUNT&&cursor->vectors+vectors<=8;}
static inline NSUInteger mineABIStackOffset(MineABIShape shape,MineABICursor *cursor){NSUInteger alignment=shape.alignment>8?shape.alignment:8;if(alignment>16)mineRaise(NSInvalidArgumentException,@"Invocation stack alignment exceeds supported C ABI");NSUInteger offset=mineABIAlign(cursor->stackBytes,alignment);NSUInteger bytes=mineABIAlign(shape.size,8);if(bytes>SIZE_MAX-offset)mineRaise(NSMallocException,@"Invocation frame exceeds address space");cursor->stackBytes=offset+bytes;return offset;}
static inline void mineABIPackWords(MineABIShape shape,const void *bytes,uint64_t *integers,unsigned char vectors[][16],MineABICursor *cursor){for(NSUInteger word=0;word<2&&word*8<shape.size;++word){NSUInteger n=shape.size-word*8;if(n>8)n=8;if(shape.classes[word]==MineABIInteger)memcpy(integers+cursor->integers++,(const char *)bytes+word*8,n);else if(shape.classes[word]==MineABISSE)memcpy(vectors[cursor->vectors++],(const char *)bytes+word*8,n);}}
static inline void mineABIUnpackWords(MineABIShape shape,void *bytes,const uint64_t *integers,const unsigned char vectors[][16],MineABICursor *cursor){for(NSUInteger word=0;word<2&&word*8<shape.size;++word){NSUInteger n=shape.size-word*8;if(n>8)n=8;if(shape.classes[word]==MineABIInteger)memcpy((char *)bytes+word*8,integers+cursor->integers++,n);else if(shape.classes[word]==MineABISSE)memcpy((char *)bytes+word*8,vectors[cursor->vectors++],n);}}
#endif
