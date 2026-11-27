/* SPDX-License-Identifier: MIT -- own Float32 array neuron, pool and pad frontend. */
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#include <mine_tensor.h>
#include <math.h>
#include <stdint.h>
static void bad(NSString *reason){[[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil]raise];}
@interface MTLCommandBuffer (MineTensor)
- (BOOL)mineEncodeTensorSource:(MTLTexture *)source destination:(MTLTexture *)destination options:(const mine_tensor_options *)options values:(const void *)values count:(NSUInteger)count;
@end
static BOOL floatingFormat(MPSImageFeatureChannelFormat format){return format==MPSImageFeatureChannelFormatFloat32||format==MPSImageFeatureChannelFormatFloat16;}
mine_tensor_options MineMPSOptions(MPSCNNKernel *kernel,MTLCommandBuffer *command,MPSImage *source,MPSImage *destination,unsigned operation){
 if(![command isKindOfClass:MTLCommandBuffer.class]||![source isKindOfClass:MPSImage.class]||![destination isKindOfClass:MPSImage.class]||command.device!=kernel.device||source.device!=kernel.device||destination.device!=kernel.device||!source.texture||!destination.texture||source.numberOfImages!=destination.numberOfImages)bad(@"Tensor kernels require live same-device images and command");
 MPSImageFeatureChannelFormat input=source.featureChannelFormat,output=destination.featureChannelFormat;
 if(!floatingFormat(input)||!floatingFormat(output)||((input!=output)!=(operation==MINE_TENSOR_CAST))||
    ((input==MPSImageFeatureChannelFormatFloat16||output==MPSImageFeatureChannelFormatFloat16)&&!mine_tensor_half_operation(operation)))bad(@"Tensor kernel image data type is unsupported");
 if([source isKindOfClass:MPSTemporaryImage.class]&&![(MPSTemporaryImage *)source readCount])bad(@"Temporary source has no remaining reads");
 MTLRegion clip=kernel.clipRect;MPSOffset offset=kernel.offset;
 if(kernel.options||kernel.destinationFeatureChannelOffset||offset.z||offset.x<INT32_MIN||offset.x>INT32_MAX||offset.y<INT32_MIN||offset.y>INT32_MAX||kernel.edgeMode>1||!kernel.strideInPixelsX||!kernel.strideInPixelsY||kernel.strideInPixelsX>INT32_MAX||kernel.strideInPixelsY>INT32_MAX||clip.origin.x||clip.origin.y||clip.origin.z||clip.size.width<destination.width||clip.size.height<destination.height||clip.size.depth<destination.numberOfImages||source.featureChannels>INT32_MAX||destination.featureChannels>INT32_MAX||source.numberOfImages>INT32_MAX)bad(@"Unsupported tensor kernel options, feature offset or clipping");
 mine_tensor_options o={0};o.struct_size=sizeof(o);o.operation=operation;o.input_channels=source.featureChannels;o.output_channels=destination.featureChannels;o.number_of_images=source.numberOfImages;o.kernel_width=o.kernel_height=1;o.stride_x=kernel.strideInPixelsX;o.stride_y=kernel.strideInPixelsY;o.offset_x=offset.x;o.offset_y=offset.y;o.edge_mode=kernel.edgeMode;return o;
}
void MineMPSEncode(MTLCommandBuffer *command,MPSImage *source,MPSImage *destination,const mine_tensor_options *options,const void *values,NSUInteger count){
 if(![command mineEncodeTensorSource:source.texture destination:destination.texture options:options values:values count:count])bad(@"GPU tensor encoding failed or shape is unsupported");
 if([source isKindOfClass:MPSTemporaryImage.class]){MPSTemporaryImage *temporary=(id)source;if(temporary.readCount!=(NSUInteger)-1)temporary.readCount=temporary.readCount-1;}
}
@implementation MPSCNNNeuron {float _a,_b;}
@synthesize a=_a,b=_b;
- (instancetype)mineInitWithDevice:(id<MTLDevice>)device a:(float)a b:(float)b {if(!isfinite(a)||!isfinite(b)){[self release];return nil;}if((self=[super initWithDevice:device])){_a=a;_b=b;}return self;}
- (id)copyWithZone:(NSZone *)zone{MPSCNNNeuron *copy=[super copyWithZone:zone];copy->_a=_a;copy->_b=_b;return copy;}
- (void)mineEncode:(unsigned)operation command:(MTLCommandBuffer *)command source:(MPSImage *)source destination:(MPSImage *)destination {mine_tensor_options o=MineMPSOptions(self,command,source,destination,operation);o.parameter_a=_a;o.parameter_b=_b;MineMPSEncode(command,source,destination,&o,NULL,0);}
@end
@implementation MPSCNNNeuronReLU
- (instancetype)initWithDevice:(id<MTLDevice>)device{return [self initWithDevice:device a:0];}
- (instancetype)initWithDevice:(id<MTLDevice>)device a:(float)a{return [self mineInitWithDevice:device a:a b:0];}
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceImage:(MPSImage *)source destinationImage:(MPSImage *)destination{[self mineEncode:MINE_TENSOR_RELU command:command source:source destination:destination];}
@end
@implementation MPSCNNNeuronReLUN
- (instancetype)initWithDevice:(id<MTLDevice>)device{return [self initWithDevice:device a:1 b:6];}
- (instancetype)initWithDevice:(id<MTLDevice>)device a:(float)a b:(float)b {if(a<0||b<0){[self release];return nil;}return [self mineInitWithDevice:device a:a b:b];}
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceImage:(MPSImage *)source destinationImage:(MPSImage *)destination{[self mineEncode:MINE_TENSOR_RELUN command:command source:source destination:destination];}
@end
@implementation MPSCNNNeuronSigmoid
- (instancetype)initWithDevice:(id<MTLDevice>)device{return [self mineInitWithDevice:device a:0 b:0];}
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceImage:(MPSImage *)source destinationImage:(MPSImage *)destination{[self mineEncode:MINE_TENSOR_SIGMOID command:command source:source destination:destination];}
@end
@implementation MPSCNNNeuronTanH
- (instancetype)initWithDevice:(id<MTLDevice>)device{return [self initWithDevice:device a:1 b:1];}
- (instancetype)initWithDevice:(id<MTLDevice>)device a:(float)a b:(float)b{return [self mineInitWithDevice:device a:a b:b];}
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceImage:(MPSImage *)source destinationImage:(MPSImage *)destination{[self mineEncode:MINE_TENSOR_TANH command:command source:source destination:destination];}
@end
@implementation MPSCNNPooling {NSUInteger _kernelWidth,_kernelHeight;}
@synthesize kernelWidth=_kernelWidth,kernelHeight=_kernelHeight;
- (instancetype)initWithDevice:(id<MTLDevice>)device{[self release];return nil;}
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)width kernelHeight:(NSUInteger)height strideInPixelsX:(NSUInteger)x strideInPixelsY:(NSUInteger)y {
 if(!width||!height||width>31||height>31||!x||!y||x>INT32_MAX||y>INT32_MAX){[self release];return nil;}if((self=[super initWithDevice:device])){_kernelWidth=width;_kernelHeight=height;self.strideInPixelsX=x;self.strideInPixelsY=y;}return self;
}
- (id)copyWithZone:(NSZone *)zone{MPSCNNPooling *copy=[[[self class]allocWithZone:zone]initWithDevice:self.device kernelWidth:_kernelWidth kernelHeight:_kernelHeight strideInPixelsX:self.strideInPixelsX strideInPixelsY:self.strideInPixelsY];copy.options=self.options;copy.label=self.label;copy.offset=self.offset;copy.clipRect=self.clipRect;copy.edgeMode=self.edgeMode;copy.destinationFeatureChannelOffset=self.destinationFeatureChannelOffset;return copy;}
- (void)mineEncode:(unsigned)operation command:(MTLCommandBuffer *)command source:(MPSImage *)source destination:(MPSImage *)destination {mine_tensor_options o=MineMPSOptions(self,command,source,destination,operation);o.kernel_width=_kernelWidth;o.kernel_height=_kernelHeight;MineMPSEncode(command,source,destination,&o,NULL,0);}
@end
@implementation MPSCNNPoolingMax
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceImage:(MPSImage *)source destinationImage:(MPSImage *)destination{[self mineEncode:MINE_TENSOR_POOL_MAX command:command source:source destination:destination];}
@end
@implementation MPSCNNPoolingAverage
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceImage:(MPSImage *)source destinationImage:(MPSImage *)destination{[self mineEncode:MINE_TENSOR_POOL_AVERAGE command:command source:source destination:destination];}
@end
@implementation MPSNNPad {MPSImageCoordinate _paddingSizeBefore,_paddingSizeAfter;float _fillValue;NSData *_fillValueArray;}
@synthesize paddingSizeBefore=_paddingSizeBefore,paddingSizeAfter=_paddingSizeAfter,fillValue=_fillValue;
- (instancetype)initWithDevice:(id<MTLDevice>)device{[self release];return nil;}
- (void)setPaddingSizeBefore:(MPSImageCoordinate)v{if(v.x<0||v.y<0||v.channel<0||v.x>INT32_MAX||v.y>INT32_MAX||v.channel>INT32_MAX)bad(@"Negative cropping and oversized pad coordinates are unsupported");_paddingSizeBefore=v;}
- (void)setPaddingSizeAfter:(MPSImageCoordinate)v{if(v.x<0||v.y<0||v.channel<0||v.x>INT32_MAX||v.y>INT32_MAX||v.channel>INT32_MAX)bad(@"Negative cropping and oversized pad coordinates are unsupported");_paddingSizeAfter=v;}
- (instancetype)initWithDevice:(id<MTLDevice>)device paddingSizeBefore:(MPSImageCoordinate)before paddingSizeAfter:(MPSImageCoordinate)after{return [self initWithDevice:device paddingSizeBefore:before paddingSizeAfter:after fillValueArray:nil];}
- (instancetype)initWithDevice:(id<MTLDevice>)device paddingSizeBefore:(MPSImageCoordinate)before paddingSizeAfter:(MPSImageCoordinate)after fillValueArray:(NSData *)values {
 if(before.x<0||before.y<0||before.channel<0||after.x<0||after.y<0||after.channel<0||before.x>INT32_MAX||before.y>INT32_MAX||before.channel>INT32_MAX||after.x>INT32_MAX||after.y>INT32_MAX||after.channel>INT32_MAX||(values&&(![values isKindOfClass:NSData.class]||values.length%sizeof(float)))){[self release];return nil;}
 if((self=[super initWithDevice:device])){_paddingSizeBefore=before;_paddingSizeAfter=after;_fillValueArray=[values copy];}return self;
}
- (id)copyWithZone:(NSZone *)zone{MPSNNPad *copy=[[[self class]allocWithZone:zone]initWithDevice:self.device paddingSizeBefore:_paddingSizeBefore paddingSizeAfter:_paddingSizeAfter fillValueArray:_fillValueArray];copy.fillValue=_fillValue;copy.options=self.options;copy.label=self.label;copy.offset=self.offset;copy.clipRect=self.clipRect;copy.strideInPixelsX=self.strideInPixelsX;copy.strideInPixelsY=self.strideInPixelsY;copy.edgeMode=self.edgeMode;copy.destinationFeatureChannelOffset=self.destinationFeatureChannelOffset;return copy;}
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceImage:(MPSImage *)source destinationImage:(MPSImage *)destination {
 mine_tensor_options o=MineMPSOptions(self,command,source,destination,MINE_TENSOR_PAD);
 if((uint64_t)source.width+_paddingSizeBefore.x+_paddingSizeAfter.x!=destination.width||(uint64_t)source.height+_paddingSizeBefore.y+_paddingSizeAfter.y!=destination.height||(uint64_t)source.featureChannels+_paddingSizeBefore.channel+_paddingSizeAfter.channel!=destination.featureChannels||!isfinite(_fillValue))bad(@"Pad destination must equal source plus declared spatial/channel padding");
 o.padding_x=_paddingSizeBefore.x;o.padding_y=_paddingSizeBefore.y;o.padding_channels=_paddingSizeBefore.channel;
 NSData *values=_fillValueArray;
 if(values&&values.length!=destination.featureChannels*sizeof(float))bad(@"Pad fillValueArray must contain one Float32 per destination feature channel");
 if(!values&&_fillValue!=0){NSMutableData *fill=[NSMutableData dataWithLength:destination.featureChannels*sizeof(float)];float *p=fill.mutableBytes;for(NSUInteger i=0;i<destination.featureChannels;i++)p[i]=_fillValue;values=fill;}
 MineMPSEncode(command,source,destination,&o,values.bytes,values.length/sizeof(float));
}
- (void)dealloc{[_fillValueArray release];[super dealloc];}
@end
