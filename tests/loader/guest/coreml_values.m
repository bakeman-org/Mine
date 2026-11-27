/* SPDX-License-Identifier: MIT -- public tensor, ownership and feature contracts. */
#import <CoreML/CoreML.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <stdint.h>

static unsigned checks;
#define CHECK(...) do {checks++;if(!(__VA_ARGS__)){fprintf(stderr,"coreml-values:%d %s\n",__LINE__,#__VA_ARGS__);abort();}}while(0)
static id roundtrip(id object,Class cls){
    NSError *error=nil;
    NSData *data=[NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:YES error:&error];
    CHECK(data&&data.length&&!error);
    id result=[NSKeyedUnarchiver unarchivedObjectOfClass:cls fromData:data error:&error];
    CHECK(result&&!error);return result;
}
int main(void){@autoreleasepool{
    NSError *error=nil;
    NSMutableArray *shape=[NSMutableArray arrayWithArray:@[@2,@3]];
    MLMultiArray *array=[[[MLMultiArray alloc]initWithShape:shape dataType:MLMultiArrayDataTypeFloat32 error:&error]autorelease];
    CHECK(array&&!error&&array.count==6&&array.dataType==MLMultiArrayDataTypeFloat32);
    CHECK([array.strides isEqual:@[@3,@1]]);
    shape[0]=@7;CHECK([array.shape isEqual:@[@2,@3]]);
    for(NSInteger i=0;i<6;i++)array[i]=@((double)i+.25);
    CHECK(array[@[@1,@2]].doubleValue==5.25);
    array[@[@0,@1]]=@(-3.5);CHECK(((float *)array.dataPointer)[1]==-3.5f);
    BOOL caught=NO;@try{(void)array[6];}@catch(NSException *e){caught=[e.name isEqual:NSRangeException];}CHECK(caught);
    caught=NO;@try{(void)array[@[@0]];}@catch(NSException *e){caught=[e.name isEqual:NSInvalidArgumentException];}CHECK(caught);
    for(NSArray *bad in @[@[@0],@[@(-1)],@[@1.5],@[@(INT64_MAX),@2]]){
        error=nil;CHECK(![[[MLMultiArray alloc]initWithShape:bad dataType:MLMultiArrayDataTypeDouble error:&error]autorelease]);
        CHECK(error&&[error.domain isEqual:MLModelErrorDomain]&&error.code==MLModelErrorFeatureType);
    }
    MLMultiArray *decoded=roundtrip(array,[MLMultiArray class]);
    CHECK([decoded.shape isEqual:array.shape]&&decoded.dataType==array.dataType);
    for(NSInteger i=0;i<array.count;i++)CHECK(decoded[i].doubleValue==array[i].doubleValue);

    double numbers[]={0.0,-0.0,1,2,-2,0x1p-13,0x1p-14,0x1p-24,0x1p-25,
        0x1.0000000000001p-25,1+0x1p-11,1+0x3p-11,65504,65520,INFINITY,-INFINITY,NAN};
    uint16_t expected[]={0,0x8000,0x3c00,0x4000,0xc000,0x0800,0x0400,1,0,1,0x3c00,0x3c02,0x7bff,0x7c00,0x7c00,0xfc00,0x7e00};
    MLMultiArray *half=[[[MLMultiArray alloc]initWithShape:@[@(sizeof numbers/sizeof *numbers)]dataType:MLMultiArrayDataTypeFloat16 error:&error]autorelease];
    CHECK(half&&half.count==17);
    for(NSInteger i=0;i<half.count;i++){half[i]=@(numbers[i]);CHECK(((uint16_t *)half.dataPointer)[i]==expected[i]);}
    CHECK(half[5].doubleValue==0x1p-13&&half[7].doubleValue==0x1p-24&&signbit(half[1].doubleValue)&&isnan(half[16].doubleValue));
    MLMultiArray *halfCopy=roundtrip(half,[MLMultiArray class]);CHECK(!memcmp(halfCopy.dataPointer,half.dataPointer,34));
    for(NSNumber *type in @[@(MLMultiArrayDataTypeDouble),@(MLMultiArrayDataTypeInt32),@(MLMultiArrayDataTypeInt8)]){
        MLMultiArray *a=[[[MLMultiArray alloc]initWithShape:@[@2]dataType:(MLMultiArrayDataType)type.integerValue error:&error]autorelease];
        CHECK(a);a[0]=@(-2);a[1]=@7;CHECK(a[0].doubleValue==-2&&a[1].doubleValue==7);
    }

    __block int released=0;
    @autoreleasepool{
        float *storage=malloc(9*sizeof(float));for(int i=0;i<9;i++)storage[i]=i;
        MLMultiArray *external=[[MLMultiArray alloc]initWithDataPointer:storage+4 shape:@[@2,@3]
            dataType:MLMultiArrayDataTypeFloat32 strides:@[@(-4),@1]
            deallocator:^(void *p){CHECK(p==storage+4);released++;free(storage);}error:&error];
        CHECK(external&&!error&&external[0].doubleValue==4&&external[5].doubleValue==2);
        external[@[@1,@1]]=@21;CHECK(storage[1]==21);
        MLFeatureValue *feature=[[MLFeatureValue featureValueWithMultiArray:external]retain];
        [external release];CHECK(feature.multiArrayValue[4].doubleValue==21&&released==0);
        MLFeatureValue *archived=roundtrip(feature,[MLFeatureValue class]);CHECK([archived isEqualToFeatureValue:feature]);
        [feature release];CHECK(released==0);
    }
    CHECK(released==1);

    MLFeatureValue *integer=[MLFeatureValue featureValueWithInt64:INT64_MIN];
    CHECK(integer.type==MLFeatureTypeInt64&&integer.int64Value==INT64_MIN&&!integer.undefined);
    CHECK([roundtrip(integer,[MLFeatureValue class])isEqualToFeatureValue:integer]);
    MLFeatureValue *undefined=[MLFeatureValue undefinedFeatureValueWithType:MLFeatureTypeDouble];
    CHECK(undefined.undefined&&undefined.type==MLFeatureTypeDouble&&undefined.doubleValue==0);
    CHECK([roundtrip(undefined,[MLFeatureValue class])isEqualToFeatureValue:undefined]);
    NSMutableString *text=[NSMutableString stringWithString:@"输入/音频"];
    MLFeatureValue *string=[MLFeatureValue featureValueWithString:text];[text appendString:@" changed"];
    CHECK([string.stringValue isEqual:@"输入/音频"]);
    MLDictionaryFeatureProvider *provider=[[[MLDictionaryFeatureProvider alloc]initWithDictionary:
        @{ @"array":array,@"integer":@(INT64_MAX),@"double":@2.5,@"text":@"输入/音频",@"missing":undefined }error:&error]autorelease];
    CHECK(provider&&!error&&provider.featureNames.count==5);
    CHECK(provider[@"integer"].int64Value==INT64_MAX&&provider[@"double"].doubleValue==2.5);
    CHECK([provider[@"text"].stringValue isEqual:@"输入/音频"]&&[provider featureValueForName:@"absent"]==nil);
    MLDictionaryFeatureProvider *providerCopy=roundtrip(provider,[MLDictionaryFeatureProvider class]);
    CHECK([providerCopy.featureNames isEqual:provider.featureNames]&&[providerCopy[@"array"]isEqualToFeatureValue:provider[@"array"]]);
    CHECK(![MLFeatureValue featureValueWithDictionary:@{@"a":@1,@2:@3}error:&error]&&error.code==MLModelErrorFeatureType);
    MLArrayBatchProvider *batch=[[[MLArrayBatchProvider alloc]initWithDictionary:@{@"x":@[@1,@2],@"label":@[@"a",@"b"]}error:&error]autorelease];
    CHECK(batch&&!error&&batch.count==2&&[[batch featuresAtIndex:1]featureValueForName:@"x"].int64Value==2);
    CHECK([[[batch featuresAtIndex:0]featureValueForName:@"label"].stringValue isEqual:@"a"]);
    CHECK(![[[MLArrayBatchProvider alloc]initWithDictionary:@{@"x":@[@1],@"y":@[@1,@2]}error:&error]autorelease]&&error);

    CVPixelBufferRef image=NULL;CHECK(CVPixelBufferCreate(NULL,4,3,kCVPixelFormatType_32BGRA,NULL,&image)==0);
    CHECK(CVPixelBufferLockBaseAddress(image,0)==0);
    for(size_t y=0;y<3;y++)for(size_t x=0;x<16;x++)((uint8_t *)CVPixelBufferGetBaseAddress(image))[y*CVPixelBufferGetBytesPerRow(image)+x]=(uint8_t)(y*16+x);
    CVPixelBufferUnlockBaseAddress(image,0);
    MLFeatureValue *imageValue=[MLFeatureValue featureValueWithPixelBuffer:image];CVPixelBufferRelease(image);
    MLFeatureValue *imageCopy=roundtrip(imageValue,[MLFeatureValue class]);
    CHECK(CVPixelBufferGetWidth(imageCopy.imageBufferValue)==4&&CVPixelBufferGetHeight(imageCopy.imageBufferValue)==3);
    CHECK(CVPixelBufferLockBaseAddress(imageCopy.imageBufferValue,kCVPixelBufferLock_ReadOnly)==0);
    for(size_t y=0;y<3;y++)for(size_t x=0;x<16;x++)CHECK(((uint8_t *)CVPixelBufferGetBaseAddress(imageCopy.imageBufferValue))[y*CVPixelBufferGetBytesPerRow(imageCopy.imageBufferValue)+x]==y*16+x);
    CVPixelBufferUnlockBaseAddress(imageCopy.imageBufferValue,kCVPixelBufferLock_ReadOnly);
    MLModelConfiguration *configuration=[[[MLModelConfiguration alloc]init]autorelease];CHECK(configuration.computeUnits==MLComputeUnitsAll);
    configuration.computeUnits=MLComputeUnitsCPUOnly;configuration.allowLowPrecisionAccumulationOnGPU=YES;
    MLModelConfiguration *configCopy=[[configuration copy]autorelease];configuration.computeUnits=MLComputeUnitsAll;
    CHECK(configCopy.computeUnits==MLComputeUnitsCPUOnly&&configCopy.allowLowPrecisionAccumulationOnGPU);
    configCopy=roundtrip(configCopy,[MLModelConfiguration class]);CHECK(configCopy.computeUnits==MLComputeUnitsCPUOnly);
    printf("coreml-values pass checks=%u\n",checks);
}return 0;}
