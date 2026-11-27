/* SPDX-License-Identifier: MIT -- own owned-weight Float32 GPU convolution slice. */
#import "TensorPrivate.h"
#include <math.h>
#include <stdint.h>
static void bad(NSString *reason){[[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil]raise];}
@interface MineMPSConvolutionStorage:NSObject {
@public MPSCNNConvolutionDescriptor *desc;NSData *coefficients;id<MPSCNNConvolutionDataSource>dataSource;BOOL hasBias;
}
@end
@implementation MineMPSConvolutionStorage
- (void)dealloc{[desc release];[coefficients release];[dataSource release];[super dealloc];}
@end
static BOOL descriptorValid(MPSCNNConvolutionDescriptor*d,id<MTLDevice>device,BOOL transpose){
 if(![d isKindOfClass:MPSCNNConvolutionDescriptor.class]||[d isKindOfClass:MPSCNNDepthWiseConvolutionDescriptor.class]||!d.kernelWidth||!d.kernelHeight||d.kernelWidth>31||d.kernelHeight>31||!d.inputFeatureChannels||!d.outputFeatureChannels||d.inputFeatureChannels>INT32_MAX-3||d.outputFeatureChannels>INT32_MAX-3||!d.groups||d.inputFeatureChannels%d.groups||d.outputFeatureChannels%d.groups||!d.strideInPixelsX||!d.strideInPixelsY||d.strideInPixelsX>INT32_MAX||d.strideInPixelsY>INT32_MAX||!d.dilationRateX||!d.dilationRateY||d.dilationRateX>31||d.dilationRateY>31)return NO;
 if(d.groups>1&&((d.inputFeatureChannels/d.groups)%4||(d.outputFeatureChannels/d.groups)%4))return NO;
 if(transpose&&(d.inputFeatureChannels!=1||d.outputFeatureChannels!=1||d.groups!=1))return NO;
 id neuron=d.neuron;if(neuron&&(![neuron isKindOfClass:MPSCNNNeuron.class]||((MPSCNNNeuron*)neuron).device!=device||(![neuron isKindOfClass:MPSCNNNeuronReLU.class]&&![neuron isKindOfClass:MPSCNNNeuronReLUN.class]&&![neuron isKindOfClass:MPSCNNNeuronSigmoid.class]&&![neuron isKindOfClass:MPSCNNNeuronTanH.class])))return NO;
 return YES;
}
static MineMPSConvolutionStorage*snapshot(id<MTLDevice>device,MPSCNNConvolutionDescriptor*d,const float*w,const float*b,BOOL transpose){
 if(!device||!w||!descriptorValid(d,device,transpose))return nil;
 uint64_t weights=(uint64_t)d.outputFeatureChannels*d.kernelHeight*d.kernelWidth*(d.inputFeatureChannels/d.groups),count=weights+(b?d.outputFeatureChannels:0);
 // One owned SSBO must fit the portable Vulkan storage-buffer minimum.
 if(count>(1u<<25))return nil;
 NSMutableData *copy=[NSMutableData dataWithLength:count*sizeof(float)];if(!copy)return nil;float*p=copy.mutableBytes;
 for(uint64_t i=0;i<weights;i++){if(!isfinite(w[i]))return nil;p[i]=w[i];}
 if(b)for(NSUInteger i=0;i<d.outputFeatureChannels;i++){if(!isfinite(b[i]))return nil;p[weights+i]=b[i];}
 MineMPSConvolutionStorage*v=[MineMPSConvolutionStorage new];v->desc=[d copy];v->desc.neuron=[[d.neuron copy]autorelease];v->coefficients=[copy copy];v->hasBias=b!=NULL;return v;
}
static MineMPSConvolutionStorage*fromSource(id<MTLDevice>device,id<MPSCNNConvolutionDataSource>source,BOOL transpose){
 if(!source||![source respondsToSelector:@selector(dataType)]||![source respondsToSelector:@selector(descriptor)]||![source respondsToSelector:@selector(weights)]||![source respondsToSelector:@selector(biasTerms)]||![source respondsToSelector:@selector(load)]||![source respondsToSelector:@selector(purge)])return nil;
 if([source dataType]!=MPSDataTypeFloat32||([source respondsToSelector:@selector(kernelWeightsDataType)]&&[source kernelWeightsDataType]!=MPSDataTypeFloat32)||([source respondsToSelector:@selector(weightsLayout)]&&[source weightsLayout]!=MPSCNNConvolutionWeightsLayoutOHWI)||([source respondsToSelector:@selector(weightsQuantizationType)]&&[source weightsQuantizationType]!=0))return nil;
 MPSCNNConvolutionDescriptor*d=[source descriptor];if(!descriptorValid(d,device,transpose)||![source load])return nil;
 MineMPSConvolutionStorage*v=nil;@try{v=snapshot(device,d,[source weights],[source biasTerms],transpose);if(v)v->dataSource=[source retain];}@finally{[source purge];}return v;
}
static BOOL sameDescriptor(MPSCNNConvolutionDescriptor*a,MPSCNNConvolutionDescriptor*b){return a.kernelWidth==b.kernelWidth&&a.kernelHeight==b.kernelHeight&&a.inputFeatureChannels==b.inputFeatureChannels&&a.outputFeatureChannels==b.outputFeatureChannels&&a.strideInPixelsX==b.strideInPixelsX&&a.strideInPixelsY==b.strideInPixelsY&&a.dilationRateX==b.dilationRateX&&a.dilationRateY==b.dilationRateY&&a.groups==b.groups;}
static void commonCopy(MPSCNNKernel*a,MPSCNNKernel*b){b.options=a.options;b.label=a.label;b.offset=a.offset;b.clipRect=a.clipRect;b.strideInPixelsX=a.strideInPixelsX;b.strideInPixelsY=a.strideInPixelsY;b.edgeMode=a.edgeMode;b.destinationFeatureChannelOffset=a.destinationFeatureChannelOffset;}
static void encode(MPSCNNKernel*kernel,MineMPSConvolutionStorage*v,MTLCommandBuffer*command,MPSImage*source,MPSImage*destination,BOOL transpose,NSInteger shiftX,NSInteger shiftY){
 if(!v)bad(@"Convolution has no owned weights");MPSCNNConvolutionDescriptor*d=v->desc;
 if(source.featureChannelFormat!=MPSImageFeatureChannelFormatFloat32||destination.featureChannelFormat!=MPSImageFeatureChannelFormatFloat32)bad(@"This MPSCNN convolution stores Float32 coefficients and requires Float32 images");
 if(source.featureChannels!=d.inputFeatureChannels||destination.featureChannels!=d.outputFeatureChannels||shiftX<INT32_MIN||shiftX>INT32_MAX||shiftY<INT32_MIN||shiftY>INT32_MAX)bad(@"Convolution channel shape or kernel offset is unsupported");
 mine_tensor_options o=MineMPSOptions(kernel,command,source,destination,transpose?MINE_TENSOR_TRANSPOSE:MINE_TENSOR_CONVOLUTION);o.kernel_width=d.kernelWidth;o.kernel_height=d.kernelHeight;o.groups=d.groups;o.dilation_x=d.dilationRateX;o.dilation_y=d.dilationRateY;o.kernel_offset_x=shiftX;o.kernel_offset_y=shiftY;o.bias_present=v->hasBias;
 MPSCNNNeuron*n=d.neuron;
 if(n){o.activation=[n isKindOfClass:MPSCNNNeuronReLU.class]?1:[n isKindOfClass:MPSCNNNeuronReLUN.class]?2:[n isKindOfClass:MPSCNNNeuronSigmoid.class]?3:4;o.parameter_a=n.a;o.parameter_b=n.b;}
 MineMPSEncode(command,source,destination,&o,v->coefficients.bytes,v->coefficients.length/sizeof(float));
}
@implementation MPSCNNConvolution {MineMPSConvolutionStorage *_storage;}
- (instancetype)initWithDevice:(id<MTLDevice>)device{[self release];return nil;}
- (instancetype)initWithDevice:(id<MTLDevice>)device convolutionDescriptor:(MPSCNNConvolutionDescriptor *)descriptor kernelWeights:(const float *)weights biasTerms:(const float *)bias flags:(MPSCNNConvolutionFlags)flags {
 if(flags){[self release];return nil;}MineMPSConvolutionStorage*s=snapshot(device,descriptor,weights,bias,NO);if(!s){[self release];return nil;}
 if((self=[super initWithDevice:device])){_storage=s;self.strideInPixelsX=s->desc.strideInPixelsX;self.strideInPixelsY=s->desc.strideInPixelsY;}else[s release];return self;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device weights:(id<MPSCNNConvolutionDataSource>)weights {
 MineMPSConvolutionStorage*s=fromSource(device,weights,NO);if(!s){[self release];return nil;}if((self=[super initWithDevice:device])){_storage=s;self.strideInPixelsX=s->desc.strideInPixelsX;self.strideInPixelsY=s->desc.strideInPixelsY;if([weights respondsToSelector:@selector(label)])self.label=[weights label];}else[s release];return self;
}
- (NSUInteger)inputFeatureChannels{return _storage->desc.inputFeatureChannels;}- (NSUInteger)outputFeatureChannels{return _storage->desc.outputFeatureChannels;}- (NSUInteger)groups{return _storage->desc.groups;}- (NSUInteger)kernelWidth{return _storage->desc.kernelWidth;}- (NSUInteger)kernelHeight{return _storage->desc.kernelHeight;}
- (id<MPSCNNConvolutionDataSource>)dataSource{return _storage->dataSource;}- (MPSCNNNeuron*)neuron{return _storage->desc.neuron;}
- (id)copyWithZone:(NSZone*)zone{uint64_t count=(uint64_t)_storage->desc.outputFeatureChannels*_storage->desc.kernelWidth*_storage->desc.kernelHeight*(_storage->desc.inputFeatureChannels/_storage->desc.groups);const float*w=_storage->coefficients.bytes;MPSCNNConvolution*c=[[[self class]allocWithZone:zone]initWithDevice:self.device convolutionDescriptor:_storage->desc kernelWeights:w biasTerms:_storage->hasBias?w+count:NULL flags:0];if(c){c->_storage->dataSource=[_storage->dataSource retain];commonCopy(self,c);}return c;}
- (void)reloadWeightsAndBiasesFromDataSource{if(!_storage->dataSource)bad(@"Raw-weight convolution has no data source to reload");MineMPSConvolutionStorage*s=fromSource(self.device,_storage->dataSource,NO);if(!s)bad(@"Convolution data source reload failed or is unsupported");if(!sameDescriptor(s->desc,_storage->desc)){[s release];bad(@"Weight reload cannot change convolution descriptor geometry");}[_storage release];_storage=s;}
- (void)encodeToCommandBuffer:(MTLCommandBuffer*)command sourceImage:(MPSImage*)source destinationImage:(MPSImage*)destination{encode(self,_storage,command,source,destination,NO,0,0);}
- (void)dealloc{[_storage release];[super dealloc];}
@end
@implementation MPSCNNConvolutionTranspose {MineMPSConvolutionStorage *_storage;NSInteger _kernelOffsetX,_kernelOffsetY;}
@synthesize kernelOffsetX=_kernelOffsetX,kernelOffsetY=_kernelOffsetY;
- (instancetype)initWithDevice:(id<MTLDevice>)device{[self release];return nil;}
- (instancetype)initWithDevice:(id<MTLDevice>)device weights:(id<MPSCNNConvolutionDataSource>)weights {
 MineMPSConvolutionStorage*s=fromSource(device,weights,YES);if(!s){[self release];return nil;}if((self=[super initWithDevice:device])){_storage=s;self.strideInPixelsX=s->desc.strideInPixelsX;self.strideInPixelsY=s->desc.strideInPixelsY;if([weights respondsToSelector:@selector(label)])self.label=[weights label];}else[s release];return self;
}
- (NSUInteger)inputFeatureChannels{return _storage->desc.inputFeatureChannels;}- (NSUInteger)outputFeatureChannels{return _storage->desc.outputFeatureChannels;}- (NSUInteger)groups{return _storage->desc.groups;}- (NSUInteger)kernelWidth{return _storage->desc.kernelWidth;}- (NSUInteger)kernelHeight{return _storage->desc.kernelHeight;}
- (id<MPSCNNConvolutionDataSource>)dataSource{return _storage->dataSource;}
- (instancetype)mineInitWithDevice:(id<MTLDevice>)device snapshot:(MineMPSConvolutionStorage*)old{if((self=[super initWithDevice:device])){_storage=[MineMPSConvolutionStorage new];_storage->desc=[old->desc copy];_storage->desc.neuron=[[old->desc.neuron copy]autorelease];_storage->coefficients=[old->coefficients copy];_storage->dataSource=[old->dataSource retain];_storage->hasBias=old->hasBias;}return self;}
- (id)copyWithZone:(NSZone*)zone{MPSCNNConvolutionTranspose*c=[[[self class]allocWithZone:zone]mineInitWithDevice:self.device snapshot:_storage];if(c){c.kernelOffsetX=_kernelOffsetX;c.kernelOffsetY=_kernelOffsetY;commonCopy(self,c);}return c;}
- (void)reloadWeightsAndBiasesFromDataSource{MineMPSConvolutionStorage*s=fromSource(self.device,_storage->dataSource,YES);if(!s)bad(@"Transpose data source reload failed or unsupported");if(!sameDescriptor(s->desc,_storage->desc)){[s release];bad(@"Weight reload cannot change transpose descriptor geometry");}[_storage release];_storage=s;}
- (void)encodeToCommandBuffer:(MTLCommandBuffer*)command sourceImage:(MPSImage*)source destinationImage:(MPSImage*)destination{encode(self,_storage,command,source,destination,YES,_kernelOffsetX,_kernelOffsetY);}
- (void)encodeToCommandBuffer:(MTLCommandBuffer*)command sourceImage:(MPSImage*)source convolutionGradientState:(id)state destinationImage:(MPSImage*)destination{if(state)bad(@"Transpose gradient-state interpretation is not supported");[self encodeToCommandBuffer:command sourceImage:source destinationImage:destination];}
- (void)dealloc{[_storage release];[super dealloc];}
@end
