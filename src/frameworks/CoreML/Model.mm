/* SPDX-License-Identifier: MIT -- own MLModel/description/constraints over a genuine CPU neural plan. */
#import "MineCoreML.h"
#include "MLNeural.hpp"
#include <dispatch/dispatch.h>
#include <memory>
#include <new>
#include <stdlib.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
using mine::ml::Feature;
using mine::ml::Plan;
using mine::ml::Tensor;
using mine::ml::Shape;
using mine::ml::Message;
using mine::ml::Error;
static NSString *mlString(const std::string&s){NSString*v=[[[NSString alloc]initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding]autorelease];if(!v)throw Error(Error::Format,"Invalid UTF8 in model description");return v;}
static NSArray *mlShape(const Shape&s){NSMutableArray*a=[NSMutableArray arrayWithCapacity:s.size()];for(auto n:s)[a addObject:@(n)];return a;}
static Shape mlDimensions(NSArray*a){mine::ml::require([a isKindOfClass:NSArray.class],"Invalid archived shape");Shape s;for(id value in a){int64_t n;mine::ml::require(mineMLInteger(value,&n)&&n>0,"Invalid archived shape dimension");s.push_back(n);}mine::ml::elements(s);return s;}
static NSError *mlExceptionError(const std::exception&e){const auto*p=dynamic_cast<const Error*>(&e);NSInteger code=dynamic_cast<const std::bad_alloc*>(&e)?MLModelErrorGeneric:p&&p->kind==Error::Input?MLModelErrorFeatureType:p&&p->kind==Error::Execution?MLModelErrorGeneric:MLModelErrorParameters;return mineMLError(code,[NSString stringWithUTF8String:e.what()]?:@"Core ML execution failed");}
static NSDictionary *mlFeatureArchive(const Feature&f){
    NSMutableArray *enumerated=[NSMutableArray array],*ranges=[NSMutableArray array];for(auto&s:f.enumerated)[enumerated addObject:mlShape(s)];for(auto&r:f.ranges)[ranges addObject:@[@(r.first),@(r.second)]];
    return @{@"name":mlString(f.name),@"type":@(f.type),@"optional":@(f.optional),@"dataType":@(f.dataType),@"shape":mlShape(f.shape),@"enumerated":enumerated,@"ranges":ranges,@"width":@(f.imageWidth),@"height":@(f.imageHeight),@"colorSpace":@(f.imageSpace),@"keyType":@(f.dictionaryKey)};
}
static Feature mlFeatureUnarchive(NSCoder*c){
    NSSet *classes=[NSSet setWithObjects:NSDictionary.class,NSArray.class,NSNumber.class,NSString.class,nil];NSDictionary*d=[c decodeObjectOfClasses:classes forKey:@"MineCoreMLFeatureV1"];
    mine::ml::require([d isKindOfClass:NSDictionary.class]&&[d[@"name"]isKindOfClass:NSString.class],"Missing archived feature");Feature f;f.name=[d[@"name"]UTF8String];f.type=[d[@"type"]intValue];f.optional=[d[@"optional"]boolValue];f.dataType=[d[@"dataType"]unsignedLongLongValue];
    mine::ml::require(f.type>=1&&f.type<=6,"Unsupported archived feature type");f.shape=mlDimensions(d[@"shape"]);
    for(id s in d[@"enumerated"])f.enumerated.push_back(mlDimensions(s));
    for(NSArray*pair in d[@"ranges"]){int64_t lo,hi;mine::ml::require([pair isKindOfClass:NSArray.class]&&pair.count==2&&mineMLInteger(pair[0],&lo)&&mineMLInteger(pair[1],&hi)&&lo>0&&(hi<0||hi>=lo),"Invalid archived shape range");f.ranges.emplace_back(lo,hi);}
    f.imageWidth=[d[@"width"]longLongValue];f.imageHeight=[d[@"height"]longLongValue];f.imageSpace=[d[@"colorSpace"]intValue];f.dictionaryKey=[d[@"keyType"]intValue];
    if(f.type==5){mine::ml::require(mineMLWidth((MLMultiArrayDataType)f.dataType)!=0,"Invalid archived array type");mine::ml::require(f.shape.empty()||f.allows(f.shape),"Invalid archived default shape");}
    return f;
}
@interface MLMultiArrayConstraint (MineModelInit)
- (instancetype)initWithMineFeature:(const Feature&)feature;
- (BOOL)mineAllowsArray:(MLMultiArray *)array;
@end
@implementation MLMultiArrayConstraint {Feature *_spec;}
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)init{[self release];return nil;}
- (instancetype)initWithMineFeature:(const Feature&)feature{if((self=[super init])){try{_spec=new Feature(feature);}catch(...){[self release];throw;}}return self;}
- (NSArray *)shape{return mlShape(_spec->shape);}
- (MLMultiArrayDataType)dataType{return(MLMultiArrayDataType)_spec->dataType;}
- (BOOL)mineAllowsArray:(MLMultiArray *)array{if(![array isKindOfClass:MLMultiArray.class]||array.dataType!=self.dataType)return NO;try{return _spec->allows(mlDimensions(array.shape));}catch(...){return NO;}}
- (void)encodeWithCoder:(NSCoder *)coder{[coder encodeObject:mlFeatureArchive(*_spec)forKey:@"MineCoreMLFeatureV1"];}
- (instancetype)initWithCoder:(NSCoder *)coder{if(!(self=[super init]))return nil;try{Feature f=mlFeatureUnarchive(coder);mine::ml::require(f.type==5,"Archived constraint is not a multi-array");_spec=new Feature(f);}catch(...){[self release];return nil;}return self;}
- (void)dealloc{delete _spec;[super dealloc];}
@end
@interface MLImageConstraint (MineModelInit)
- (instancetype)initWithMineFeature:(const Feature&)feature;
@end
@implementation MLImageConstraint {Feature *_spec;}
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)init{[self release];return nil;}
- (instancetype)initWithMineFeature:(const Feature&)feature{if((self=[super init])){try{_spec=new Feature(feature);}catch(...){[self release];throw;}}return self;}
- (NSInteger)pixelsWide{return _spec->imageWidth;}
- (NSInteger)pixelsHigh{return _spec->imageHeight;}
- (OSType)pixelFormatType{return _spec->imageSpace==10?(OSType)0x4c303038u /* public Gray8 L008 */:kCVPixelFormatType_32BGRA;}
- (void)encodeWithCoder:(NSCoder *)coder{[coder encodeObject:mlFeatureArchive(*_spec)forKey:@"MineCoreMLFeatureV1"];}
- (instancetype)initWithCoder:(NSCoder *)coder{if(!(self=[super init]))return nil;try{Feature f=mlFeatureUnarchive(coder);mine::ml::require(f.type==4&&f.imageWidth>0&&f.imageHeight>0&&(f.imageSpace==10||f.imageSpace==20||f.imageSpace==30),"Invalid archived image constraint");_spec=new Feature(f);}catch(...){[self release];return nil;}return self;}
- (void)dealloc{delete _spec;[super dealloc];}
@end
@interface MLDictionaryConstraint (MineModelInit)
- (instancetype)initWithMineFeature:(const Feature&)feature;
@end
@implementation MLDictionaryConstraint {MLFeatureType _keyType;}
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)init{[self release];return nil;}
- (instancetype)initWithMineFeature:(const Feature&)feature{if((self=[super init]))_keyType=(MLFeatureType)feature.dictionaryKey;return self;}
- (MLFeatureType)keyType{return _keyType;}
- (void)encodeWithCoder:(NSCoder *)coder{[coder encodeInteger:_keyType forKey:@"MineCoreMLKeyType"];}
- (instancetype)initWithCoder:(NSCoder *)coder{if(!(self=[super init]))return nil;_keyType=(MLFeatureType)[coder decodeIntegerForKey:@"MineCoreMLKeyType"];if(_keyType!=MLFeatureTypeInt64&&_keyType!=MLFeatureTypeString){[self release];return nil;}return self;}
@end
@interface MLFeatureDescription (MineModelInit)
- (instancetype)initWithMineFeature:(const Feature&)feature;
@end
@implementation MLFeatureDescription {Feature *_spec;NSString *_name;MLMultiArrayConstraint *_array;MLImageConstraint *_image;MLDictionaryConstraint *_dictionary;}
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)init{[self release];return nil;}
- (instancetype)initWithMineFeature:(const Feature&)feature{
    if((self=[super init])){try{_spec=new Feature(feature);_name=[mlString(feature.name)copy];
        if(feature.type==5)_array=[[MLMultiArrayConstraint alloc]initWithMineFeature:feature];
        if(feature.type==4)_image=[[MLImageConstraint alloc]initWithMineFeature:feature];
        if(feature.type==6)_dictionary=[[MLDictionaryConstraint alloc]initWithMineFeature:feature];}catch(...){[self release];throw;}}
    return self;
}
- (NSString *)name{return _name;}
- (MLFeatureType)type{return(MLFeatureType)_spec->type;}
- (BOOL)isOptional{return _spec->optional;}
- (MLMultiArrayConstraint *)multiArrayConstraint{return _array;}
- (MLImageConstraint *)imageConstraint{return _image;}
- (MLDictionaryConstraint *)dictionaryConstraint{return _dictionary;}
- (id)copyWithZone:(NSZone *)zone{(void)zone;return[self retain];}
- (BOOL)isAllowedValue:(MLFeatureValue *)value{
    if(![value isKindOfClass:MLFeatureValue.class]||value.type!=self.type)return NO;
    if(value.undefined)return self.optional;
    switch(self.type){
    case MLFeatureTypeMultiArray:return[_array mineAllowsArray:value.multiArrayValue];
    case MLFeatureTypeImage:{CVPixelBufferRef pixel=value.imageBufferValue;return pixel&&CVPixelBufferGetWidth(pixel)==(size_t)_image.pixelsWide&&CVPixelBufferGetHeight(pixel)==(size_t)_image.pixelsHigh&&CVPixelBufferGetPixelFormatType(pixel)==_image.pixelFormatType;}
    case MLFeatureTypeDictionary:for(id key in value.dictionaryValue){if(_dictionary.keyType==MLFeatureTypeString){if(![key isKindOfClass:NSString.class])return NO;}else{int64_t n;if(!mineMLInteger(key,&n))return NO;}if(![value.dictionaryValue[key]isKindOfClass:NSNumber.class])return NO;}return YES;
    case MLFeatureTypeString:return[value.stringValue isKindOfClass:NSString.class];
    case MLFeatureTypeInt64:case MLFeatureTypeDouble:return YES;
    default:return NO;
    }
}
- (void)encodeWithCoder:(NSCoder *)coder{[coder encodeObject:mlFeatureArchive(*_spec)forKey:@"MineCoreMLFeatureV1"];}
- (instancetype)initWithCoder:(NSCoder *)coder{try{Feature f=mlFeatureUnarchive(coder);return[self initWithMineFeature:f];}catch(...){[self release];return nil;}}
- (void)dealloc{delete _spec;[_name release];[_array release];[_image release];[_dictionary release];[super dealloc];}
@end
@interface MLModelDescription (MineModelInit)
- (instancetype)initWithMinePlan:(const Plan&)plan;
@end
@implementation MLModelDescription {NSDictionary *_inputs,*_outputs,*_metadata;NSString *_prediction,*_probabilities;}
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)init{[self release];return nil;}
- (instancetype)initWithMinePlan:(const Plan&)plan{
    if((self=[super init])){try{NSMutableDictionary*inputs=[NSMutableDictionary dictionary],*outputs=[NSMutableDictionary dictionary];
        for(auto&f:plan.inputs)inputs[mlString(f.name)]=[[[MLFeatureDescription alloc]initWithMineFeature:f]autorelease];
        for(auto&f:plan.outputs)outputs[mlString(f.name)]=[[[MLFeatureDescription alloc]initWithMineFeature:f]autorelease];
        _inputs=[inputs copy];_outputs=[outputs copy];auto m=plan.description.message(100);NSMutableDictionary*meta=[NSMutableDictionary dictionary],*custom=[NSMutableDictionary dictionary];
        for(auto&field:m.all(100)){mine::ml::require(field.wire==2,"Invalid metadata map");Message entry(field.bytes);custom[mlString(entry.string(1))]=mlString(entry.string(2));}
        for(auto item:{std::pair<unsigned,NSString*>(1,MLModelDescriptionKey),{2,MLModelVersionStringKey},{3,MLModelAuthorKey},{4,MLModelLicenseKey}})if(m.has(item.first))meta[item.second]=mlString(m.string(item.first));
        if(custom.count)meta[MLModelCreatorDefinedKey]=custom;_metadata=[meta copy];
        if(plan.description.has(11))_prediction=[mlString(plan.description.string(11))copy];if(plan.description.has(12))_probabilities=[mlString(plan.description.string(12))copy];
    }catch(...){[self release];throw;}}return self;
}
- (NSDictionary *)inputDescriptionsByName{return _inputs;}
- (NSDictionary *)outputDescriptionsByName{return _outputs;}
- (NSDictionary *)metadata{return _metadata;}
- (NSString *)predictedFeatureName{return _prediction;}
- (NSString *)predictedProbabilitiesName{return _probabilities;}
- (void)encodeWithCoder:(NSCoder *)coder{[coder encodeObject:_inputs forKey:@"MineMLInputs"];[coder encodeObject:_outputs forKey:@"MineMLOutputs"];[coder encodeObject:_metadata forKey:@"MineMLMetadata"];[coder encodeObject:_prediction forKey:@"MineMLPrediction"];[coder encodeObject:_probabilities forKey:@"MineMLProbabilities"];}
- (instancetype)initWithCoder:(NSCoder *)coder{
    if(!(self=[super init]))return nil;NSSet*features=[NSSet setWithObjects:NSDictionary.class,NSString.class,MLFeatureDescription.class,nil],*meta=[NSSet setWithObjects:NSDictionary.class,NSString.class,nil];
    _inputs=[[coder decodeObjectOfClasses:features forKey:@"MineMLInputs"]copy];_outputs=[[coder decodeObjectOfClasses:features forKey:@"MineMLOutputs"]copy];_metadata=[[coder decodeObjectOfClasses:meta forKey:@"MineMLMetadata"]copy];
    _prediction=[[coder decodeObjectOfClass:NSString.class forKey:@"MineMLPrediction"]copy];_probabilities=[[coder decodeObjectOfClass:NSString.class forKey:@"MineMLProbabilities"]copy];
    if(![_inputs isKindOfClass:NSDictionary.class]||![_outputs isKindOfClass:NSDictionary.class]||!_outputs.count||![_metadata isKindOfClass:NSDictionary.class]){[self release];return nil;}
    for(id key in _inputs)if(![key isKindOfClass:NSString.class]||![_inputs[key]isKindOfClass:MLFeatureDescription.class]){[self release];return nil;}
    for(id key in _outputs)if(![key isKindOfClass:NSString.class]||![_outputs[key]isKindOfClass:MLFeatureDescription.class]){[self release];return nil;}
    return self;
}
- (void)dealloc{[_inputs release];[_outputs release];[_metadata release];[_prediction release];[_probabilities release];[super dealloc];}
@end
struct MLArrayView {
    Shape shape,strides;char *data;MLMultiArrayDataType type;size_t width;
    explicit MLArrayView(MLMultiArray*a):shape(mlDimensions(a.shape)),data((char*)a.dataPointer),type(a.dataType),width(mineMLWidth(a.dataType)){
        for(NSNumber*s in a.strides)strides.push_back(s.longLongValue);
        mine::ml::require(data&&width&&strides.size()==shape.size(),"Invalid array storage/stride contract",Error::Input);
    }
    ptrdiff_t offset(size_t index)const{ptrdiff_t result=0;for(size_t i=shape.size();i>0;i--){result+=(ptrdiff_t)(index%size_t(shape[i-1]))*strides[i-1];index/=size_t(shape[i-1]);}return result*(ptrdiff_t)width;}
    bool contiguous()const{int64_t step=1;for(size_t i=shape.size();i>0;i--){if(shape[i-1]>1&&strides[i-1]!=step)return false;step*=shape[i-1];}return true;}
};
static Tensor mlTensor(MLMultiArray*a){
    MLArrayView view(a);Tensor t(view.shape);bool flat=view.contiguous();
    if(flat&&a.dataType==MLMultiArrayDataTypeFloat32){memcpy(t.ptr(),a.dataPointer,t.count()*4);return t;}
    for(size_t i=0;i<t.count();i++){const char*p=view.data+view.offset(i);switch(a.dataType){
    case MLMultiArrayDataTypeDouble:{double v;memcpy(&v,p,8);t.ptr()[i]=(float)v;break;}
    case MLMultiArrayDataTypeFloat32:{float v;memcpy(&v,p,4);t.ptr()[i]=v;break;}
    case MLMultiArrayDataTypeFloat16:{uint16_t v;memcpy(&v,p,2);t.ptr()[i]=(float)mineMLUnhalf(v);break;}
    case MLMultiArrayDataTypeInt32:{int32_t v;memcpy(&v,p,4);t.ptr()[i]=(float)v;break;}
    case MLMultiArrayDataTypeInt8:{int8_t v;memcpy(&v,p,1);t.ptr()[i]=(float)v;break;}
    default:throw Error(Error::Input,"Unsupported input array element type");}}
    return t;
}
static void mlWriteTensor(const Tensor&t,MLMultiArray*a){
    MLArrayView view(a);if(view.contiguous()&&view.type==MLMultiArrayDataTypeFloat32){float*out=(float*)view.data;for(size_t i=0;i<t.count();i++)out[i]=t.at(i);return;}
    for(size_t i=0;i<t.count();i++){char*p=view.data+view.offset(i);float value=t.at(i);switch(a.dataType){
    case MLMultiArrayDataTypeFloat32:memcpy(p,&value,4);break;
    case MLMultiArrayDataTypeDouble:{double v=value;memcpy(p,&v,8);break;}
    case MLMultiArrayDataTypeFloat16:{uint16_t v=mineMLHalf(value);memcpy(p,&v,2);break;}
    case MLMultiArrayDataTypeInt32:{mine::ml::require(std::isfinite(value)&&value>=-0x1p31f&&value<0x1p31f,"Computed integer output is out of range",Error::Execution);int32_t v=(int32_t)value;memcpy(p,&v,4);break;}
    case MLMultiArrayDataTypeInt8:{mine::ml::require(std::isfinite(value)&&value>=-128&&value<=127,"Computed integer output is out of range",Error::Execution);int8_t v=(int8_t)value;memcpy(p,&v,1);break;}
    default:throw Error(Error::Execution,"Unsupported output array type");}}
}
static bool mlReadModel(NSURL *url, std::vector<uint8_t> &bytes, NSError **error) {
    if (![url isKindOfClass:NSURL.class] || !url.isFileURL) {
        if (error) *error = mineMLError(MLModelErrorIO, @"Core ML requires a local file URL");
        return false;
    }
    const char *path = url.fileSystemRepresentation;
    int fd = path ? open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC) : -1;
    if (fd < 0) {
        if (error) *error = mineMLError(MLModelErrorIO, @"Cannot open the Core ML model file");
        return false;
    }

    bool complete = false;
    @try {
        struct stat info;
        if (fstat(fd, &info) || !S_ISREG(info.st_mode)) {
            if (error) *error = mineMLError(MLModelErrorIO, @"Core ML requires a readable regular file");
            return false;
        }
        mine::ml::require(info.st_size >= 0 && uint64_t(info.st_size) <= Plan::maxFileBytes,
                          "Core ML model file exceeds 256 MiB");
        bytes.resize(size_t(info.st_size));
        size_t offset = 0;
        while (offset < bytes.size()) {
            ssize_t count = read(fd, bytes.data() + offset, bytes.size() - offset);
            if (count < 0 && errno == EINTR) continue;
            if (count <= 0) break;
            offset += size_t(count);
        }
        if (offset == bytes.size()) {
            uint8_t extra;
            ssize_t count;
            do { count = read(fd, &extra, 1); } while (count < 0 && errno == EINTR);
            complete = count == 0;
        }
    } @finally {
        close(fd);
    }
    if (!complete && error) *error = mineMLError(MLModelErrorIO, @"Could not read the complete Core ML model");
    return complete;
}

static std::shared_ptr<Plan> mlLoadPlan(NSURL *url, NSError **error) {
    if ([url isKindOfClass:NSURL.class] && url.isFileURL) {
        const char *path = url.fileSystemRepresentation;
        struct stat status;
        if (path && !stat(path,&status) && S_ISDIR(status.st_mode)) {
            NSURL *program = [url URLByAppendingPathComponent:@"model.mil"];
            const char *programPath = program.fileSystemRepresentation;
            if (programPath && !stat(programPath,&status) && S_ISREG(status.st_mode))
                return Plan::fromMIL(programPath);
            url = [url URLByAppendingPathComponent:@"model.mineplan"];
        } else if (path && [url.pathExtension.lowercaseString isEqual:@"mil"])
            return Plan::fromMIL(path);
    }
    std::vector<uint8_t> bytes;
    if (!mlReadModel(url,bytes,error)) return nullptr;
    mine::ml::Span input{bytes.data(),bytes.size()};
    return Plan::isCompiled(input) || [url.pathExtension.lowercaseString isEqual:@"mineplan"]
        ? Plan::fromCompiled(input) : std::make_shared<Plan>(std::move(bytes));
}

static NSURL *mlWriteCompiledModel(std::vector<uint8_t> &bytes, NSError **error) {
    NSString *pattern = [NSTemporaryDirectory() stringByAppendingPathComponent:@"mine-coreml-XXXXXX"];
    const char *representation = [NSURL fileURLWithPath:pattern].fileSystemRepresentation;
    std::unique_ptr<char, decltype(&free)> directory(representation ? strdup(representation) : nullptr, free);
    if (!directory || !mkdtemp(directory.get())) {
        if (error) *error = mineMLError(MLModelErrorIO, @"Cannot create a private directory for the compiled model");
        return nil;
    }

    BOOL written = NO;
    @try {
        NSString *path = [NSString stringWithUTF8String:directory.get()];
        if (!path) {
            if (error) *error = mineMLError(MLModelErrorIO, @"Temporary directory path is not valid UTF-8");
            return nil;
        }
        NSURL *result = [NSURL fileURLWithPath:[path stringByAppendingPathComponent:@"model.mineplan"]];
        NSData *data = [[NSData alloc] initWithBytesNoCopy:bytes.data() length:bytes.size() freeWhenDone:NO];
        NSError *writeError = nil;
        @try {
            written = [data writeToURL:result options:NSDataWritingAtomic error:&writeError];
        } @finally {
            [data release];
        }
        if (written) return result;
        if (error) *error = mineMLError(MLModelErrorIO, writeError.localizedDescription ?: @"Cannot write the compiled model");
        return nil;
    } @finally {
        if (!written) rmdir(directory.get());
    }
}

@interface MLModel (MineModelInit)
- (instancetype)initWithMinePlan:(std::shared_ptr<Plan>)plan configuration:(MLModelConfiguration *)configuration;
@end
@implementation MLModel {std::shared_ptr<Plan> *_plan;MLModelDescription *_description;MLModelConfiguration *_configuration;}
- (instancetype)init{[self release];return nil;}
- (instancetype)initWithMinePlan:(std::shared_ptr<Plan>)plan configuration:(MLModelConfiguration *)configuration{
    if((self=[super init])){try{_plan=new std::shared_ptr<Plan>(std::move(plan));_description=[[MLModelDescription alloc]initWithMinePlan:**_plan];_configuration=[configuration copy];}catch(...){[self release];throw;}}return self;
}
+ (instancetype)modelWithContentsOfURL:(NSURL *)url error:(NSError **)error{return[self modelWithContentsOfURL:url configuration:[[[MLModelConfiguration alloc]init]autorelease]error:error];}
+ (instancetype)modelWithContentsOfURL:(NSURL *)url configuration:(MLModelConfiguration *)configuration error:(NSError **)error{
    if(error)*error=nil;
    if(configuration&&![configuration isKindOfClass:MLModelConfiguration.class]){if(error)*error=mineMLError(MLModelErrorParameters,@"Invalid model configuration");return nil;}
    MLModelConfiguration *config=configuration?:[[[MLModelConfiguration alloc]init]autorelease];
    if(config.computeUnits<MLComputeUnitsCPUOnly||config.computeUnits>MLComputeUnitsCPUAndNeuralEngine){if(error)*error=mineMLError(MLModelErrorParameters,@"Unknown compute-units policy");return nil;}
    // Every public compute-units policy includes CPU. This implementation always
    // executes CPU; it does not claim a GPU/NeuralEngine or Metal backend.
    try {
        auto plan = mlLoadPlan(url,error);
        if (!plan) return nil;
        const char*trace=getenv("MINE_TRACE_COREML");if(trace&&*trace&&strcmp(trace,"0"))NSLog(@"[Mine CoreML] CPU neuralNetwork backend: spec=%u layers=%lu requestedComputeUnits=%ld (GPU/NeuralEngine not used)",plan->spec,(unsigned long)plan->layers.size(),(long)config.computeUnits);
        return[[[self alloc]initWithMinePlan:std::move(plan)configuration:config]autorelease];
    }catch(const std::exception&e){if(error)*error=mlExceptionError(e);return nil;}
}
+ (void)loadContentsOfURL:(NSURL *)url configuration:(MLModelConfiguration *)configuration completionHandler:(void (^)(MLModel *,NSError *))completion{
    if(!completion)mineMLInvalid(@"Asynchronous Core ML load requires a completion handler");
    NSURL*requested=[url copy];MLModelConfiguration*config=[configuration copy];void(^handler)(MLModel*,NSError*)=[completion copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSError*error=nil;MLModel*model=[self modelWithContentsOfURL:requested configuration:config error:&error];
        @try{handler(model,error);}@finally{[handler release];[requested release];[config release];}
    }});
}
+ (NSURL *)compileModelAtURL:(NSURL *)url error:(NSError **)error{
    if (error) *error = nil;
    try {
        auto plan = mlLoadPlan(url,error);
        if (!plan) return nil;
        // Reject descriptions that the public model loader cannot represent.
        [[[MLModelDescription alloc] initWithMinePlan:*plan] release];
        auto compiled = plan->compiled();
        return mlWriteCompiledModel(compiled, error);
    } catch (const std::exception &exception) {
        if (error) *error = mlExceptionError(exception);
        return nil;
    }
}
- (MLModelDescription *)modelDescription{return _description;}
- (MLModelConfiguration *)configuration{return[[_configuration copy]autorelease];}
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input error:(NSError **)error{return[self predictionFromFeatures:input options:[[[MLPredictionOptions alloc]init]autorelease]error:error];}
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input options:(MLPredictionOptions *)options error:(NSError **)error{
    if(error)*error=nil;
    if(!input||![input respondsToSelector:@selector(featureValueForName:)]||(options&&![options isKindOfClass:MLPredictionOptions.class])){if(error)*error=mineMLError(MLModelErrorFeatureType,@"Prediction requires an input feature provider and valid options");return nil;}
    @try{try{
        std::unordered_map<std::string,Tensor>inputs;for(auto&feature:(**_plan).inputs){NSString*name=mlString(feature.name);MLFeatureValue*value=[input featureValueForName:name];MLFeatureDescription*description=_description.inputDescriptionsByName[name];
            if(feature.optional&&feature.hasDefault&&(!value||(value.undefined&&value.type==(MLFeatureType)feature.type)))continue;
            mine::ml::require([description isAllowedValue:value],"Input feature violates description: "+feature.name,Error::Input);inputs.emplace(feature.name,mlTensor(value.multiArrayValue));}
        NSDictionary*backings=options.outputBackings;
        if(backings)mine::ml::require([backings isKindOfClass:NSDictionary.class],"Output backings must be a dictionary",Error::Input);
        for(id name in backings)mine::ml::require([name isKindOfClass:NSString.class]&&_description.outputDescriptionsByName[name],"Unknown output backing name",Error::Input);
        auto result=(**_plan).predict(inputs);NSMutableDictionary*values=[NSMutableDictionary dictionary];
        for(auto&feature:(**_plan).outputs){NSString*name=mlString(feature.name);auto&t=result.at(feature.name);MLMultiArray*array=backings[name];
            if(array){mine::ml::require([_description.outputDescriptionsByName[name]isAllowedValue:[MLFeatureValue featureValueWithMultiArray:array]],"Invalid output backing type/shape",Error::Input);mine::ml::require(mlDimensions(array.shape)==t.shape,"Output backing differs from computed shape",Error::Input);}
            else{array=[[[MLMultiArray alloc]initWithShape:mlShape(t.shape)dataType:(MLMultiArrayDataType)feature.dataType error:error]autorelease];if(!array)return nil;}
            mlWriteTensor(t,array);values[name]=[MLFeatureValue featureValueWithMultiArray:array];
        }
        return[[[MLDictionaryFeatureProvider alloc]initWithDictionary:values error:error]autorelease];
    }catch(const std::exception&e){if(error)*error=mlExceptionError(e);return nil;}}
    @catch(NSException*exception){if(error)*error=mineMLError(MLModelErrorFeatureType,exception.reason?:@"Prediction feature access raised an exception");return nil;}
}
- (id<MLBatchProvider>)predictionsFromBatch:(id<MLBatchProvider>)batch error:(NSError **)error{return[self predictionsFromBatch:batch options:[[[MLPredictionOptions alloc]init]autorelease]error:error];}
- (id<MLBatchProvider>)predictionsFromBatch:(id<MLBatchProvider>)batch options:(MLPredictionOptions *)options error:(NSError **)error{
    if(error)*error=nil;if(!batch||![batch respondsToSelector:@selector(featuresAtIndex:)]||![batch respondsToSelector:@selector(count)]||batch.count<0){if(error)*error=mineMLError(MLModelErrorFeatureType,@"Invalid batch provider");return nil;}
    NSMutableArray*out=[NSMutableArray arrayWithCapacity:batch.count];for(NSInteger i=0;i<batch.count;i++){id<MLFeatureProvider>value=[self predictionFromFeatures:[batch featuresAtIndex:i]options:options error:error];if(!value)return nil;[out addObject:value];}
    return[[[MLArrayBatchProvider alloc]initWithFeatureProviderArray:out]autorelease];
}
- (void)dealloc{delete _plan;[_description release];[_configuration release];[super dealloc];}
@end
