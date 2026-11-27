/* SPDX-License-Identifier: MIT -- original Mine owned and strided tensors. */
#import "MineCoreML.h"
#include <stdlib.h>
#include <stddef.h>

@implementation MLMultiArray {
    void *_pointer;NSArray *_shape,*_strides;MLMultiArrayDataType _type;
    NSInteger _count;BOOL _owned;void (^_deallocator)(void *);
}
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)init{[self release];return nil;}
- (BOOL)mineShape:(NSArray *)shape type:(MLMultiArrayDataType)type strides:(NSArray *)strides error:(NSError **)error {
    if(![shape isKindOfClass:[NSArray class]]||!mineMLWidth(type)||
       (strides&&(![strides isKindOfClass:[NSArray class]]||strides.count!=shape.count))){
        if(error)*error=mineMLError(MLModelErrorFeatureType,@"Invalid multi-array shape, strides or element type");return NO;
    }
    uint64_t count=1;int64_t lower=0,upper=0;
    for(NSUInteger i=0;i<shape.count;i++){
        int64_t n,s=0;
        if(!mineMLInteger(shape[i],&n)||n<=0||count>(uint64_t)INT64_MAX/(uint64_t)n||
           (strides&&!mineMLInteger(strides[i],&s))){
            if(error)*error=mineMLError(MLModelErrorFeatureType,@"Multi-array dimensions must be positive integers within addressable storage");return NO;
        }
        count*=n;
        if(strides){
            int64_t delta;
            if(__builtin_mul_overflow(n-1,s,&delta)||
               (delta<0?__builtin_add_overflow(lower,delta,&lower):__builtin_add_overflow(upper,delta,&upper))){
                if(error)*error=mineMLError(MLModelErrorFeatureType,@"Multi-array stride span overflows");return NO;
            }
        }
    }
    size_t width=mineMLWidth(type);
    if(count>SIZE_MAX/width||lower<INT64_MIN/(int64_t)width||upper>INT64_MAX/(int64_t)width){
        if(error)*error=mineMLError(MLModelErrorFeatureType,@"Multi-array byte size overflows");return NO;
    }
    _shape=[shape copy];_type=type;_count=(NSInteger)count;
    if(strides)_strides=[strides copy];
    else{
        NSMutableArray *canonical=[NSMutableArray arrayWithCapacity:shape.count];
        for(NSUInteger i=0;i<shape.count;i++)[canonical addObject:@0];
        int64_t stride=1;
        for(NSUInteger i=shape.count;i>0;i--){canonical[i-1]=@(stride);stride*=[shape[i-1]longLongValue];}
        _strides=[canonical copy];
    }
    return YES;
}
- (instancetype)initWithShape:(NSArray *)shape dataType:(MLMultiArrayDataType)type error:(NSError **)error {
    if(error)*error=nil;if(!(self=[super init]))return nil;
    if(![self mineShape:shape type:type strides:nil error:error]){[self release];return nil;}
    _pointer=calloc((size_t)_count,mineMLWidth(type));_owned=YES;
    if(!_pointer){if(error)*error=mineMLError(MLModelErrorGeneric,@"Unable to allocate multi-array storage");[self release];return nil;}
    return self;
}
- (instancetype)initWithDataPointer:(void *)pointer shape:(NSArray *)shape dataType:(MLMultiArrayDataType)type
                           strides:(NSArray *)strides deallocator:(void (^)(void *))deallocator error:(NSError **)error {
    if(error)*error=nil;if(!(self=[super init]))return nil;
    if(!pointer||!strides||![self mineShape:shape type:type strides:strides error:error]){
        if(error&&!*error)*error=mineMLError(MLModelErrorFeatureType,@"External multi-array needs storage and strides");[self release];return nil;
    }
    _pointer=pointer;_deallocator=[deallocator copy];return self;
}
- (void)dealloc {if(_owned)free(_pointer);else if(_deallocator)_deallocator(_pointer);
    [_deallocator release];[_shape release];[_strides release];[super dealloc];}
- (void *)dataPointer{return _pointer;}
- (MLMultiArrayDataType)dataType{return _type;}
- (NSArray *)shape{return _shape;}
- (NSArray *)strides{return _strides;}
- (NSInteger)count{return _count;}
- (ptrdiff_t)mineOffset:(NSInteger)index {
    if(index<0||index>=_count)mineMLBounds();ptrdiff_t offset=0;
    for(NSUInteger i=_shape.count;i>0;i--){NSInteger n=[_shape[i-1]longLongValue];offset+=(index%n)*[_strides[i-1]longLongValue];index/=n;}
    return offset*(ptrdiff_t)mineMLWidth(_type);
}
- (ptrdiff_t)mineOffsetForIndices:(NSArray *)indices {
    if(![indices isKindOfClass:[NSArray class]]||indices.count!=_shape.count)mineMLInvalid(@"Multi-array index rank differs from its shape");
    ptrdiff_t offset=0;
    for(NSUInteger i=0;i<indices.count;i++){int64_t x;if(!mineMLInteger(indices[i],&x)||x<0||x>=[_shape[i]longLongValue])mineMLBounds();offset+=x*[_strides[i]longLongValue];}
    return offset*(ptrdiff_t)mineMLWidth(_type);
}
- (NSNumber *)mineRead:(ptrdiff_t)offset {
    const char *p=(char *)_pointer+offset;
    switch(_type){case MLMultiArrayDataTypeDouble:{double x;memcpy(&x,p,8);return @(x);}
    case MLMultiArrayDataTypeFloat32:{float x;memcpy(&x,p,4);return @(x);}
    case MLMultiArrayDataTypeFloat16:{uint16_t x;memcpy(&x,p,2);return @(mineMLUnhalf(x));}
    case MLMultiArrayDataTypeInt32:{int32_t x;memcpy(&x,p,4);return @(x);}
    default:{int8_t x;memcpy(&x,p,1);return @(x);}}
}
- (void)mineWrite:(NSNumber *)value offset:(ptrdiff_t)offset {
    if(![value isKindOfClass:[NSNumber class]])mineMLInvalid(@"Multi-array values must be numbers");char *p=(char *)_pointer+offset;
    switch(_type){case MLMultiArrayDataTypeDouble:{double x=value.doubleValue;memcpy(p,&x,8);break;}
    case MLMultiArrayDataTypeFloat32:{float x=value.floatValue;memcpy(p,&x,4);break;}
    case MLMultiArrayDataTypeFloat16:{uint16_t x=mineMLHalf(value.doubleValue);memcpy(p,&x,2);break;}
    case MLMultiArrayDataTypeInt32:{int32_t x=value.intValue;memcpy(p,&x,4);break;}
    default:{int8_t x=value.charValue;memcpy(p,&x,1);break;}}
}
- (NSNumber *)objectAtIndexedSubscript:(NSInteger)i{return [self mineRead:[self mineOffset:i]];}
- (void)setObject:(NSNumber *)value atIndexedSubscript:(NSInteger)i{[self mineWrite:value offset:[self mineOffset:i]];}
- (NSNumber *)objectForKeyedSubscript:(NSArray *)indices{return [self mineRead:[self mineOffsetForIndices:indices]];}
- (void)setObject:(NSNumber *)value forKeyedSubscript:(NSArray *)indices{[self mineWrite:value offset:[self mineOffsetForIndices:indices]];}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_shape forKey:@"MineMLShape"];[coder encodeInteger:_type forKey:@"MineMLType"];
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)_count*mineMLWidth(_type)];
    for(NSInteger i=0;i<_count;i++)memcpy((char *)data.mutableBytes+i*mineMLWidth(_type),(char *)_pointer+[self mineOffset:i],mineMLWidth(_type));
    [coder encodeObject:data forKey:@"MineMLData"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSArray *shape=[coder decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class],[NSNumber class],nil]forKey:@"MineMLShape"];
    NSData *data=[coder decodeObjectOfClass:[NSData class]forKey:@"MineMLData"];
    if(!(self=[self initWithShape:shape dataType:[coder decodeIntegerForKey:@"MineMLType"]error:NULL]))return nil;
    if(data.length!=(NSUInteger)_count*mineMLWidth(_type)){[self release];return nil;}
    memcpy(_pointer,data.bytes,data.length);return self;
}
@end
