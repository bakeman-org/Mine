/* SPDX-License-Identifier: MIT -- original Mine typed features and providers. */
#import "MineCoreML.h"

NSString *const MLModelErrorDomain=@"MLModelErrorDomain";
NSString *const MLModelDescriptionKey=@"MLModelDescriptionKey";
NSString *const MLModelVersionStringKey=@"MLModelVersionStringKey";
NSString *const MLModelAuthorKey=@"MLModelAuthorKey";
NSString *const MLModelLicenseKey=@"MLModelLicenseKey";
NSString *const MLModelCreatorDefinedKey=@"MLModelCreatorDefinedKey";

static BOOL validType(MLFeatureType type){return type>=MLFeatureTypeInt64&&type<=MLFeatureTypeDictionary;}
static NSSet *valueClasses(void){return [NSSet setWithObjects:[NSDictionary class],[NSArray class],
    [NSNumber class],[NSString class],[NSData class],[MLFeatureValue class],[MLMultiArray class],nil];}
static size_t imageRow(CVPixelBufferRef buffer,size_t plane){
    size_t w=CVPixelBufferIsPlanar(buffer)?CVPixelBufferGetWidthOfPlane(buffer,plane):CVPixelBufferGetWidth(buffer);
    switch(CVPixelBufferGetPixelFormatType(buffer)){
    case kCVPixelFormatType_32BGRA:return w*4;
    case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
    case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:return w*(plane?2:1);
    case kCVPixelFormatType_420YpCbCr8Planar:return w;
    default:return 0;}
}
static NSDictionary *encodeImage(CVPixelBufferRef buffer){
    if(!imageRow(buffer,0)||CVPixelBufferLockBaseAddress(buffer,kCVPixelBufferLock_ReadOnly))
        mineMLInvalid(@"Cannot encode this Core ML image buffer layout");
    BOOL planar=CVPixelBufferIsPlanar(buffer);size_t count=planar?CVPixelBufferGetPlaneCount(buffer):1;
    NSMutableArray *planes=[NSMutableArray arrayWithCapacity:count];
    for(size_t i=0;i<count;i++){
        size_t row=imageRow(buffer,i),height=planar?CVPixelBufferGetHeightOfPlane(buffer,i):CVPixelBufferGetHeight(buffer);
        size_t stride=planar?CVPixelBufferGetBytesPerRowOfPlane(buffer,i):CVPixelBufferGetBytesPerRow(buffer);
        const char *base=planar?CVPixelBufferGetBaseAddressOfPlane(buffer,i):CVPixelBufferGetBaseAddress(buffer);
        if(!base||row>stride||height>SIZE_MAX/row){CVPixelBufferUnlockBaseAddress(buffer,kCVPixelBufferLock_ReadOnly);mineMLInvalid(@"Invalid Core ML image storage");}
        NSMutableData *data=[NSMutableData dataWithLength:row*height];
        for(size_t y=0;y<height;y++)memcpy((char *)data.mutableBytes+y*row,base+y*stride,row);
        [planes addObject:data];
    }
    CVPixelBufferUnlockBaseAddress(buffer,kCVPixelBufferLock_ReadOnly);
    return @{ @"width":@(CVPixelBufferGetWidth(buffer)),@"height":@(CVPixelBufferGetHeight(buffer)),
              @"format":@(CVPixelBufferGetPixelFormatType(buffer)),@"planes":planes };
}
static CVPixelBufferRef decodeImage(NSDictionary *archive){
    if(![archive isKindOfClass:[NSDictionary class]])return NULL;
    int64_t width,height,format;
    if(!mineMLInteger(archive[@"width"],&width)||!mineMLInteger(archive[@"height"],&height)||
       !mineMLInteger(archive[@"format"],&format)||width<=0||height<=0||format<0||format>UINT32_MAX)return NULL;
    CVPixelBufferRef buffer=NULL;
    if(CVPixelBufferCreate(NULL,(size_t)width,(size_t)height,(OSType)format,NULL,&buffer))return NULL;
    BOOL valid=imageRow(buffer,0)!=0,planar=CVPixelBufferIsPlanar(buffer);
    size_t count=planar?CVPixelBufferGetPlaneCount(buffer):1;
    NSArray *planes=archive[@"planes"];
    valid=valid&&[planes isKindOfClass:[NSArray class]]&&planes.count==count;
    if(!valid||CVPixelBufferLockBaseAddress(buffer,0)){CVPixelBufferRelease(buffer);return NULL;}
    for(size_t i=0;valid&&i<count;i++){
        size_t row=imageRow(buffer,i),h=planar?CVPixelBufferGetHeightOfPlane(buffer,i):CVPixelBufferGetHeight(buffer);
        size_t stride=planar?CVPixelBufferGetBytesPerRowOfPlane(buffer,i):CVPixelBufferGetBytesPerRow(buffer);
        char *base=planar?CVPixelBufferGetBaseAddressOfPlane(buffer,i):CVPixelBufferGetBaseAddress(buffer);
        NSData *data=planes[i];valid=base&&row<=stride&&h<=SIZE_MAX/row&&[data isKindOfClass:[NSData class]]&&data.length==row*h;
        if(valid)for(size_t y=0;y<h;y++)memcpy(base+y*stride,(const char *)data.bytes+y*row,row);
    }
    CVPixelBufferUnlockBaseAddress(buffer,0);
    if(!valid){CVPixelBufferRelease(buffer);return NULL;}return buffer;
}

@interface MLFeatureValue ()
- (instancetype)mineType:(MLFeatureType)type value:(id)value undefined:(BOOL)undefined image:(CVPixelBufferRef)image;
@end
@implementation MLFeatureValue {MLFeatureType _type;BOOL _undefined;id _value;CVPixelBufferRef _image;}
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)init{[self release];return nil;}
- (instancetype)mineType:(MLFeatureType)type value:(id)value undefined:(BOOL)undefined image:(CVPixelBufferRef)image {
    if((self=[super init])){_type=type;_undefined=undefined;_value=[value retain];_image=image?CVPixelBufferRetain(image):NULL;}return self;
}
+ (instancetype)featureValueWithInt64:(int64_t)value{return [[[self alloc]mineType:MLFeatureTypeInt64 value:@(value)undefined:NO image:NULL]autorelease];}
+ (instancetype)featureValueWithDouble:(double)value{return [[[self alloc]mineType:MLFeatureTypeDouble value:@(value)undefined:NO image:NULL]autorelease];}
+ (instancetype)featureValueWithString:(NSString *)value {
    if(![value isKindOfClass:[NSString class]])mineMLInvalid(@"String feature needs a string");
    return [[[self alloc]mineType:MLFeatureTypeString value:[[value copy]autorelease]undefined:NO image:NULL]autorelease];
}
+ (instancetype)featureValueWithMultiArray:(MLMultiArray *)value {
    if(![value isKindOfClass:[MLMultiArray class]])mineMLInvalid(@"Array feature needs a multi-array");
    return [[[self alloc]mineType:MLFeatureTypeMultiArray value:value undefined:NO image:NULL]autorelease];
}
+ (instancetype)featureValueWithPixelBuffer:(CVPixelBufferRef)value {
    if(!value)mineMLInvalid(@"Image feature needs a pixel buffer");
    return [[[self alloc]mineType:MLFeatureTypeImage value:nil undefined:NO image:value]autorelease];
}
+ (instancetype)featureValueWithDictionary:(NSDictionary *)value error:(NSError **)error {
    if(error)*error=nil;
    if(![value isKindOfClass:[NSDictionary class]]){if(error)*error=mineMLError(MLModelErrorFeatureType,@"Dictionary feature needs a dictionary");return nil;}
    BOOL stringKeys=NO,integerKeys=NO;
    for(id key in value){
        int64_t integer;BOOL isString=[key isKindOfClass:[NSString class]],isInteger=mineMLInteger(key,&integer);
        if((!isString&&!isInteger)||![value[key]isKindOfClass:[NSNumber class]]){
            if(error)*error=mineMLError(MLModelErrorFeatureType,@"Dictionary feature keys must be strings or int64, with numeric values");return nil;
        }
        stringKeys|=isString;integerKeys|=isInteger;
    }
    if(stringKeys&&integerKeys){if(error)*error=mineMLError(MLModelErrorFeatureType,@"Dictionary feature key types must agree");return nil;}
    return [[[self alloc]mineType:MLFeatureTypeDictionary value:[[value copy]autorelease]undefined:NO image:NULL]autorelease];
}
+ (instancetype)undefinedFeatureValueWithType:(MLFeatureType)type {
    if(!validType(type))mineMLInvalid(@"Unsupported undefined feature type");
    return [[[self alloc]mineType:type value:nil undefined:YES image:NULL]autorelease];
}
- (MLFeatureType)type{return _type;}
- (BOOL)isUndefined{return _undefined;}
- (int64_t)int64Value{return !_undefined&&_type==MLFeatureTypeInt64?[_value longLongValue]:0;}
- (double)doubleValue{return !_undefined&&_type==MLFeatureTypeDouble?[_value doubleValue]:0;}
- (NSString *)stringValue{return _type==MLFeatureTypeString?_value:nil;}
- (MLMultiArray *)multiArrayValue{return _type==MLFeatureTypeMultiArray?_value:nil;}
- (NSDictionary *)dictionaryValue{return _type==MLFeatureTypeDictionary?_value:nil;}
- (CVPixelBufferRef)imageBufferValue{return _type==MLFeatureTypeImage?_image:NULL;}
- (BOOL)isEqualToFeatureValue:(MLFeatureValue *)other {
    if(self==other)return YES;if(![other isKindOfClass:[MLFeatureValue class]]||_type!=other.type||_undefined!=other.undefined)return NO;
    if(_undefined)return YES;
    switch(_type){case MLFeatureTypeInt64:return self.int64Value==other.int64Value;
    case MLFeatureTypeDouble:return self.doubleValue==other.doubleValue;
    case MLFeatureTypeString:return [self.stringValue isEqual:other.stringValue];
    case MLFeatureTypeDictionary:return [self.dictionaryValue isEqual:other.dictionaryValue];
    case MLFeatureTypeImage:return _image==other.imageBufferValue;
    case MLFeatureTypeMultiArray:{MLMultiArray *a=self.multiArrayValue,*b=other.multiArrayValue;
        if(a.dataType!=b.dataType||![a.shape isEqual:b.shape])return NO;
        for(NSInteger i=0;i<a.count;i++)if(![a[i]isEqual:b[i]])return NO;return YES;}
    default:return NO;}
}
- (id)copyWithZone:(NSZone *)zone{(void)zone;return [self retain];}
- (void)dealloc{[_value release];if(_image)CVPixelBufferRelease(_image);[super dealloc];}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeInteger:_type forKey:@"MineMLType"];[coder encodeBool:_undefined forKey:@"MineMLUndefined"];
    if(!_undefined)[coder encodeObject:_type==MLFeatureTypeImage?encodeImage(_image):_value forKey:@"MineMLValue"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    MLFeatureType type=[coder decodeIntegerForKey:@"MineMLType"];BOOL undefined=[coder decodeBoolForKey:@"MineMLUndefined"];
    if(!validType(type)){[self release];return nil;}
    id value=undefined?nil:[coder decodeObjectOfClasses:valueClasses()forKey:@"MineMLValue"];CVPixelBufferRef image=NULL;
    BOOL valid=undefined;
    switch(type){case MLFeatureTypeInt64:case MLFeatureTypeDouble:valid|=[value isKindOfClass:[NSNumber class]];break;
    case MLFeatureTypeString:valid|=[value isKindOfClass:[NSString class]];break;
    case MLFeatureTypeMultiArray:valid|=[value isKindOfClass:[MLMultiArray class]];break;
    case MLFeatureTypeDictionary:if(!undefined)valid=[MLFeatureValue featureValueWithDictionary:value error:NULL]!=nil;break;
    case MLFeatureTypeImage:if(!undefined){image=decodeImage(value);valid=image!=NULL;value=nil;}break;
    default:break;}
    if(!valid){[self release];return nil;}
    self=[self mineType:type value:value undefined:undefined image:image];if(image)CVPixelBufferRelease(image);return self;
}
@end

static MLFeatureValue *asFeature(id value,NSError **error){
    if([value isKindOfClass:[MLFeatureValue class]])return value;
    if([value isKindOfClass:[MLMultiArray class]])return [MLFeatureValue featureValueWithMultiArray:value];
    if([value isKindOfClass:[NSString class]])return [MLFeatureValue featureValueWithString:value];
    if([value isKindOfClass:[NSNumber class]]){
        const char *type=[value objCType];
        if(type&&strchr("fd",*type))return [MLFeatureValue featureValueWithDouble:[value doubleValue]];
        int64_t i;if(mineMLInteger(value,&i))return [MLFeatureValue featureValueWithInt64:i];
    }
    if([value isKindOfClass:[NSDictionary class]])return [MLFeatureValue featureValueWithDictionary:value error:error];
    if(error)*error=mineMLError(MLModelErrorFeatureType,@"Cannot convert the object to a supported feature value");return nil;
}
@implementation MLDictionaryFeatureProvider {NSDictionary *_dictionary;NSSet *_names;}
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)init{[self release];return nil;}
- (instancetype)initWithDictionary:(NSDictionary *)dictionary error:(NSError **)error {
    if(error)*error=nil;if(!(self=[super init]))return nil;
    if(![dictionary isKindOfClass:[NSDictionary class]]){if(error)*error=mineMLError(MLModelErrorFeatureType,@"Feature provider needs a dictionary");[self release];return nil;}
    NSMutableDictionary *values=[NSMutableDictionary dictionary];
    for(id key in dictionary){
        if(![key isKindOfClass:[NSString class]]){if(error)*error=mineMLError(MLModelErrorFeatureType,@"Feature names must be strings");[self release];return nil;}
        MLFeatureValue *value=asFeature(dictionary[key],error);if(!value){[self release];return nil;}values[key]=value;
    }
    _dictionary=[values copy];_names=[[NSSet setWithArray:values.allKeys]copy];return self;
}
- (NSDictionary *)dictionary{return _dictionary;}
- (NSSet *)featureNames{return _names;}
- (MLFeatureValue *)featureValueForName:(NSString *)name{return [name isKindOfClass:[NSString class]]?_dictionary[name]:nil;}
- (MLFeatureValue *)objectForKeyedSubscript:(NSString *)name{return [self featureValueForName:name];}
- (void)encodeWithCoder:(NSCoder *)coder{[coder encodeObject:_dictionary forKey:@"MineMLFeatures"];}
- (instancetype)initWithCoder:(NSCoder *)coder{return [self initWithDictionary:[coder decodeObjectOfClasses:valueClasses()forKey:@"MineMLFeatures"]error:NULL];}
- (void)dealloc{[_dictionary release];[_names release];[super dealloc];}
@end

@implementation MLArrayBatchProvider {NSArray *_array;}
- (instancetype)init{[self release];return nil;}
- (instancetype)initWithFeatureProviderArray:(NSArray *)array {
    if(!(self=[super init]))return nil;
    if(![array isKindOfClass:[NSArray class]]){[self release];mineMLInvalid(@"Batch provider needs an array");return nil;}
    for(id value in array)if(![value respondsToSelector:@selector(featureNames)]||![value respondsToSelector:@selector(featureValueForName:)]){
        [self release];mineMLInvalid(@"Every batch row must provide named features");return nil;
    }
    _array=[array copy];return self;
}
- (instancetype)initWithDictionary:(NSDictionary *)dictionary error:(NSError **)error {
    if(error)*error=nil;
    if(![dictionary isKindOfClass:[NSDictionary class]]){if(error)*error=mineMLError(MLModelErrorFeatureType,@"Batch provider needs a dictionary of arrays");[self release];return nil;}
    NSUInteger count=0;BOOL first=YES;
    for(id key in dictionary){id column=dictionary[key];
        if(![key isKindOfClass:[NSString class]]||![column isKindOfClass:[NSArray class]]||(!first&&[column count]!=count)){
            if(error)*error=mineMLError(MLModelErrorFeatureType,@"Batch columns must have string names and equal array lengths");[self release];return nil;
        }
        count=[column count];first=NO;
    }
    NSMutableArray *rows=[NSMutableArray arrayWithCapacity:count];
    for(NSUInteger i=0;i<count;i++){
        NSMutableDictionary *row=[NSMutableDictionary dictionary];for(id key in dictionary)row[key]=dictionary[key][i];
        MLDictionaryFeatureProvider *provider=[[[MLDictionaryFeatureProvider alloc]initWithDictionary:row error:error]autorelease];
        if(!provider){[self release];return nil;}[rows addObject:provider];
    }
    return [self initWithFeatureProviderArray:rows];
}
- (NSArray *)array{return _array;}
- (NSInteger)count{return (NSInteger)_array.count;}
- (id<MLFeatureProvider>)featuresAtIndex:(NSInteger)index{if(index<0||(NSUInteger)index>=_array.count)mineMLBounds();return _array[(NSUInteger)index];}
- (void)dealloc{[_array release];[super dealloc];}
@end

@implementation MLModelConfiguration {MLComputeUnits _units;BOOL _lowPrecision;id<MTLDevice> _device;}
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)init{if((self=[super init]))_units=MLComputeUnitsAll;return self;}
- (MLComputeUnits)computeUnits{return _units;}
- (void)setComputeUnits:(MLComputeUnits)value{if(value<0||value>MLComputeUnitsCPUAndNeuralEngine)mineMLInvalid(@"Invalid compute unit selection");_units=value;}
- (BOOL)allowLowPrecisionAccumulationOnGPU{return _lowPrecision;}
- (void)setAllowLowPrecisionAccumulationOnGPU:(BOOL)value{_lowPrecision=value;}
- (id<MTLDevice>)preferredMetalDevice{return _device;}
- (void)setPreferredMetalDevice:(id<MTLDevice>)device{_device=device;}
- (id)copyWithZone:(NSZone *)zone{(void)zone;MLModelConfiguration *copy=[[[self class]alloc]init];copy.computeUnits=_units;copy.allowLowPrecisionAccumulationOnGPU=_lowPrecision;copy.preferredMetalDevice=_device;return copy;}
- (void)encodeWithCoder:(NSCoder *)coder {
    if(_device)mineMLInvalid(@"Archiving a Metal device preference is not implemented");
    [coder encodeInteger:_units forKey:@"MineMLComputeUnits"];[coder encodeBool:_lowPrecision forKey:@"MineMLLowPrecision"];
}
- (instancetype)initWithCoder:(NSCoder *)coder{if((self=[self init])){self.computeUnits=[coder decodeIntegerForKey:@"MineMLComputeUnits"];_lowPrecision=[coder decodeBoolForKey:@"MineMLLowPrecision"];}return self;}
@end
@implementation MLPredictionOptions {BOOL _cpu;NSDictionary *_backings;}
- (BOOL)usesCPUOnly{return _cpu;}
- (void)setUsesCPUOnly:(BOOL)value{_cpu=value;}
- (NSDictionary *)outputBackings{return _backings;}
- (void)setOutputBackings:(NSDictionary *)value {
    if(value&&![value isKindOfClass:[NSDictionary class]])mineMLInvalid(@"Output backings must be a dictionary");
    if(value!=_backings){id copy=[value copy];[_backings release];_backings=copy;}
}
- (void)dealloc{[_backings release];[super dealloc];}
@end
