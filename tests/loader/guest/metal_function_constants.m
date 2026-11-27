/* SPDX-License-Identifier: MIT -- public constant snapshots, resources, and GPU pixels.
 * Input is Mine's authored graphics_optional.ll fixture packed into a metallib. */
#import <Metal/Metal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static unsigned checks;
#define CHECK(x) do {++checks;if(!(x)){fprintf(stderr,"metal_function_constants:%d %s\n",__LINE__,#x);abort();}}while(0)
static id<MTLFunction> function(id<MTLLibrary> library,MTLFunctionConstantValues *values) {
    NSError *error=nil;
    id<MTLFunction> result=[library newFunctionWithName:@"fixture_fragment" constantValues:values error:&error];
    if(error)fprintf(stderr,"function: %s\n",error.description.UTF8String);
    CHECK(result&&!error);return result;
}
static void pixel(const uint8_t *bytes,unsigned x,unsigned y,const uint8_t expected[4]) {
    for(unsigned c=0;c<4;c++) {int delta=(int)bytes[(y*64+x)*4+c]-expected[c];CHECK(delta>=-1&&delta<=1);}
}
static void draw(id<MTLDevice> device,id<MTLLibrary> library,id<MTLFunction> fragment,BOOL enabled,BOOL bufferConstants) {
    NSError *error=nil;id<MTLFunction> vertex=[library newFunctionWithName:@"fixture_vertex"];CHECK(vertex);
    MTLRenderPipelineDescriptor *descriptor=[MTLRenderPipelineDescriptor new];descriptor.vertexFunction=vertex;descriptor.fragmentFunction=fragment;descriptor.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm;
    MTLRenderPipelineState *pipeline=[device newRenderPipelineStateWithDescriptor:descriptor error:&error];
    if(error)fprintf(stderr,"pipeline: %s\n",error.description.UTF8String);CHECK(pipeline&&!error);
    [vertex release];[descriptor release];
    MTLTextureDescriptor *targetDescriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:64 height:48 mipmapped:NO];targetDescriptor.storageMode=MTLStorageModePrivate;targetDescriptor.usage=MTLTextureUsageRenderTarget;
    MTLTexture *target=[device newTextureWithDescriptor:targetDescriptor];CHECK(target);
    MTLTextureDescriptor *sourceDescriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1 height:1 mipmapped:NO];sourceDescriptor.usage=MTLTextureUsageShaderRead;
    MTLTexture *source=[device newTextureWithDescriptor:sourceDescriptor];CHECK(source);uint8_t sample[]={51,102,153,204};[source replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:sample bytesPerRow:4];
    MTLSamplerDescriptor *samplerDescriptor=[MTLSamplerDescriptor new];id<MTLSamplerState> sampler=[device newSamplerStateWithDescriptor:samplerDescriptor];CHECK(sampler);[samplerDescriptor release];
    typedef struct {float p[2],uv[2];} Vertex;
    Vertex vertices[]={{{10,10},{.5f,.5f}},{{-1.5f,1.5f},{.5f,.5f}},{{1.5f,1.5f},{.5f,.5f}},{{-1.5f,-1.5f},{.5f,.5f}}};
    MTLBuffer *buffer=[device newBufferWithLength:256+sizeof(vertices) options:0];CHECK(buffer&&buffer.contents);memcpy((uint8_t *)buffer.contents+256,vertices,sizeof(vertices));
    uint32_t extent[]={2,2};float custom[]={.75f,.25f,.5f,1};MTLBuffer *extentBuffer=nil,*customBuffer=nil;
    if(bufferConstants) {extentBuffer=[device newBufferWithLength:264 options:0];CHECK(extentBuffer&&extentBuffer.contents);memcpy((uint8_t *)extentBuffer.contents+256,extent,sizeof(extent));if(enabled){customBuffer=[device newBufferWithLength:272 options:0];CHECK(customBuffer&&customBuffer.contents);memcpy((uint8_t *)customBuffer.contents+256,custom,sizeof(custom));}}
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];pass.colorAttachments[0].texture=target;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;pass.colorAttachments[0].clearColor=MTLClearColorMake(8./255,16./255,24./255,32./255);
    id<MTLCommandQueue> queue=[device newCommandQueue];MTLCommandBuffer *command=[queue commandBuffer];MTLRenderCommandEncoder *encoder=[command renderCommandEncoderWithDescriptor:pass];CHECK(encoder);
    [encoder setRenderPipelineState:pipeline];[encoder setVertexBuffer:buffer offset:256 atIndex:0];
    if(bufferConstants)[encoder setVertexBuffer:extentBuffer offset:256 atIndex:1];else[encoder setVertexBytes:extent length:sizeof(extent) atIndex:1];
    if(enabled){if(bufferConstants)[encoder setFragmentBuffer:customBuffer offset:256 atIndex:3];else[encoder setFragmentBytes:custom length:sizeof(custom) atIndex:3];}
    [encoder setFragmentTexture:source atIndex:0];[encoder setFragmentSamplerState:sampler atIndex:2];[encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:1 vertexCount:3];[encoder endEncoding];[command commit];[command waitUntilCompleted];if(command.error)fprintf(stderr,"command: %s\n",command.error.description.UTF8String);CHECK(!command.error&&command.status==MTLCommandBufferStatusCompleted);
    uint8_t pixels[64*48*4];CHECK([command mineReadbackRGBA8:pixels length:sizeof(pixels)]);uint8_t customPixel[]={191,64,128,255},clear[]={8,16,24,32};pixel(pixels,16,16,enabled?customPixel:sample);pixel(pixels,62,46,clear);
    [queue release];[buffer release];[extentBuffer release];[customBuffer release];[sampler release];[pipeline release];[target release];[source release];
}
int main(int argc,char **argv) {
    CHECK(argc==2);
    @autoreleasepool {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);printf("device %s\n",device.name.UTF8String);
        NSData *bytes=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];CHECK(bytes);dispatch_data_t input=dispatch_data_create(bytes.bytes,bytes.length,NULL,DISPATCH_DATA_DESTRUCTOR_DEFAULT);CHECK(input);NSError *error=nil;id<MTLLibrary> library=[device newLibraryWithData:input error:&error];CHECK(library&&!error);dispatch_release(input);
        MTLFunctionConstantValues *values=[MTLFunctionConstantValues new];CHECK(values.mineConstantCount==0);BOOL yes=YES,no=NO;
        [values setConstantValue:&yes type:MTLDataTypeBool atIndex:0];CHECK(values.mineConstantCount==1);id<MTLFunction> on=function(library,values);
        [values setConstantValue:&no type:MTLDataTypeBool atIndex:0];CHECK(values.mineConstantCount==1);id<MTLFunction> off=function(library,values);
        [values setConstantValue:&yes type:MTLDataTypeBool withName:@"optional_value"];CHECK(values.mineConstantCount==2);id<MTLFunction> indexedWins=function(library,values);
        BOOL range[]={NO,YES};[values setConstantValues:range type:MTLDataTypeBool withRange:NSMakeRange(4,2)];CHECK(values.mineConstantCount==4);MTLFunctionConstantValues *copied=[values copy];[values reset];CHECK(values.mineConstantCount==0&&copied.mineConstantCount==4);id<MTLFunction> copiedOff=function(library,copied);
        [copied reset];[copied setConstantValue:&yes type:MTLDataTypeBool withName:@"optional_value"];MTLFunctionDescriptor *descriptor=[MTLFunctionDescriptor functionDescriptor];descriptor.name=@"fixture_fragment";descriptor.constantValues=copied;[copied reset];id<MTLFunction> named=[library newFunctionWithDescriptor:descriptor error:&error];CHECK(named&&!error);
        int wrong=1;[values setConstantValue:&wrong type:MTLDataTypeInt atIndex:0];id<MTLFunction> rejected=[library newFunctionWithName:@"fixture_fragment" constantValues:values error:&error];CHECK(!rejected&&[error.domain isEqual:MTLLibraryErrorDomain]&&error.code==MTLLibraryErrorCompileFailure);[values reset];[values setConstantValue:&wrong type:MTLDataTypeInt atIndex:777];id<MTLFunction> unrelated=function(library,values);
        draw(device,library,on,YES,NO);draw(device,library,off,NO,YES);draw(device,library,on,YES,YES);draw(device,library,indexedWins,NO,NO);draw(device,library,copiedOff,NO,NO);draw(device,library,named,YES,NO);draw(device,library,unrelated,NO,NO);
        [on release];[off release];[indexedWins release];[copiedOff release];[named release];[unrelated release];[copied release];[values release];[library release];[device release];
    }
    printf("metal_function_constants checks %u pass\n",checks);return 0;
}
