/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <mine_gfx.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

@interface NSObject (InlineBytesStats)
- (BOOL)mineGetGraphicsStats:(mine_gfx_stats *)stats;
@end

#define CHECK(expression) do { if (!(expression)) { \
    fprintf(stderr,"metal_inline_bytes:%d %s\n",__LINE__,#expression); return 1; \
} } while (0)

enum { Columns=32, Rows=16, Width=4*Columns, Height=4*Rows, RowBytes=Width*4, Dispatches=192 };

static double milliseconds(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC,&t);
    return t.tv_sec*1000.0+t.tv_nsec/1e6;
}

static MTLRenderPipelineState *renderPipeline(id<MTLDevice> device, BOOL blending) {
    NSString *source=@"#include <metal_stdlib>\nusing namespace metal;\n"
        "struct VIn { float4 point [[attribute(0)]]; };\n"
        "struct VOut { float4 pos [[position]]; float4 pass [[user(locn0)]]; };\n"
        "struct FIn { float4 pass [[user(locn0)]]; };\n"
        "struct FOut { float4 color [[color(0)]]; };\n"
        "vertex VOut inlineVertex(VIn a [[stage_in]]) { VOut o={}; o.pos=a.point; o.pass=float4(1); return o; }\n"
        "fragment FOut inlineFragment(FIn a [[stage_in]], constant float4 &tint [[buffer(0)]])"
        " { FOut o={}; o.color=tint; return o; }";
    NSError *error=nil;
    id<MTLLibrary> library=[[device newLibraryWithSource:source options:nil error:&error] autorelease];
    MTLRenderPipelineDescriptor *desc=[[[MTLRenderPipelineDescriptor alloc] init] autorelease];
    desc.vertexFunction=[[library newFunctionWithName:@"inlineVertex"] autorelease];
    desc.fragmentFunction=[[library newFunctionWithName:@"inlineFragment"] autorelease];
    desc.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm;
    desc.colorAttachments[0].blendingEnabled=blending;
    desc.colorAttachments[0].sourceRGBBlendFactor=MTLBlendFactorOne;
    desc.colorAttachments[0].sourceAlphaBlendFactor=MTLBlendFactorOne;
    MTLVertexDescriptor *layout=[MTLVertexDescriptor vertexDescriptor];
    layout.attributes[0].format=MTLVertexFormatFloat4;
    layout.layouts[0].stride=16;
    desc.vertexDescriptor=layout;
    MTLRenderPipelineState *result=[[device newRenderPipelineStateWithDescriptor:desc error:&error] autorelease];
    if(!result)fprintf(stderr,"inline render pipeline: %s\n",error.localizedDescription.UTF8String);
    return result;
}

static void grid(MTLRenderCommandEncoder *render,MTLBuffer *indices,unsigned seed) {
    for(unsigned row=0;row<Rows;++row) {
        for(unsigned col=0;col<Columns;++col) {
            float x=-1.0f+col*(2.0f/Columns), y=1.0f-row*(2.0f/Rows);
            float vertices[][4]={{x,y,0,1},{x+2.0f/Columns,y,0,1},{x,y-2.0f/Rows,0,1}};
            unsigned tint=(row*3+col+seed)%8;
            float color[]={!!(tint&1),!!(tint&2),!!(tint&4),1};
            [render setVertexBytes:vertices length:sizeof(vertices) atIndex:0];
            [render setFragmentBytes:color length:sizeof(color) atIndex:0];
            memset(vertices,0,sizeof(vertices));
            memset(color,0,sizeof(color));
            if(col%2)
                [render drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3 indexType:MTLIndexTypeUInt16
                                  indexBuffer:indices indexBufferOffset:0];
            else
                [render drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        }
    }
}

static void dispatches(id<MTLComputeCommandEncoder> compute,MTLBuffer *output,unsigned seed) {
    // The AIR fixture indexes float3 scratch storage starting at base.
    [compute setThreadgroupMemoryLength:(Dispatches+8)*16 atIndex:0];
    for(unsigned i=0;i<Dispatches;++i) {
        if(i%2==0) {
            unsigned data[256]={i+seed};
            [compute setBytes:data length:sizeof(data)-1 atIndex:1];
            memset(data,0,sizeof(data));
        }
        [compute setBuffer:output offset:i*16 atIndex:0];
        [compute dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(4,1,1)];
    }
}

static int checkStableRenderBindings(id<MTLDevice> device, id<MTLCommandQueue> queue,
                                     MTLRenderPipelineState *pipeline, BOOL baseline) {
    enum { DrawsPerColor = 1024, TestWidth = 12, TestHeight = 4, TestRowBytes = 256 };
    const float points[][4] = {{-1,-1,0,1}, {3,-1,0,1}, {-1,3,0,1}};
    const float colors[][4] = {{1,0,0,1}, {0,0,1,1}, {0,1,0,1}};
    MTLBuffer *vertices = [[device newBufferWithBytes:points length:sizeof(points) options:0] autorelease];
    MTLBuffer *tints = [[device newBufferWithLength:512 options:0] autorelease];
    MTLBuffer *green = [[device newBufferWithBytes:colors[2] length:sizeof(colors[2]) options:0] autorelease];
    MTLBuffer *pixels = [[device newBufferWithLength:TestHeight * TestRowBytes options:0] autorelease];
    CHECK(vertices && tints.contents && green && pixels.contents);
    memcpy(tints.contents, colors[0], sizeof(colors[0]));
    memcpy((char *)tints.contents + 256, colors[1], sizeof(colors[1]));
    MTLTextureDescriptor *texture = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:TestWidth height:TestHeight mipmapped:NO];
    texture.usage = MTLTextureUsageRenderTarget;
    texture.storageMode = MTLStorageModePrivate;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = [[device newTextureWithDescriptor:texture] autorelease];
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    MTLCommandBuffer *command = [queue commandBuffer];
    MTLRenderCommandEncoder *encoder = [command renderCommandEncoderWithDescriptor:pass];
    CHECK(pass.colorAttachments[0].texture && encoder);
    [encoder setRenderPipelineState:pipeline];
    [encoder setVertexBuffer:vertices offset:0 atIndex:0];
    mine_gfx_stats before={0}, after={0};
    CHECK([(id)device mineGetGraphicsStats:&before]);
    double start = milliseconds();
    for (unsigned color=0; color<3; ++color) {
        [encoder setScissorRect:(MTLScissorRect){color * 4, 0, 4, TestHeight}];
        [encoder setFragmentBuffer:color == 2 ? green : tints offset:color == 1 ? 256 : 0 atIndex:0];
        for (unsigned i=0; i<DrawsPerColor; ++i)
            [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
    double elapsed = milliseconds() - start;
    CHECK([(id)device mineGetGraphicsStats:&after]);
    uint64_t groups = after.group_creates - before.group_creates;
    printf("stableBindings draws=%u descriptorGroups=%llu cpuEncodeMs=%.3f\n",
        3 * DrawsPerColor, (unsigned long long)groups, elapsed);
    CHECK(baseline || groups == 3);
    [encoder endEncoding];
    id<MTLBlitCommandEncoder> copy = [command blitCommandEncoder];
    [copy copyFromTexture:pass.colorAttachments[0].texture sourceSlice:0 sourceLevel:0
        sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(TestWidth,TestHeight,1)
        toBuffer:pixels destinationOffset:0 destinationBytesPerRow:TestRowBytes
        destinationBytesPerImage:TestHeight * TestRowBytes];
    [copy endEncoding];
    [command commit];
    [command waitUntilCompleted];
    CHECK(command.status == MTLCommandBufferStatusCompleted);
    CHECK([(id)device mineGetGraphicsStats:&after] && after.validation_errors == 0);
    for (unsigned y=0; y<TestHeight; ++y)
        for (unsigned x=0; x<TestWidth; ++x) {
            const float *color = colors[x/4];
            const uint8_t expected[] = {color[0]*255, color[1]*255, color[2]*255, 255};
            CHECK(!memcmp((const char *)pixels.contents + y * TestRowBytes + x * 4, expected, 4));
        }
    return 0;
}

static int checkChangedRenderState(id<MTLDevice> device,id<MTLCommandQueue> queue,
                                   MTLRenderPipelineState *first) {
    MTLRenderPipelineState *second=renderPipeline(device,YES);
    const float vertices[][4]={{-1,-1,0,1},{3,-1,0,1},{-1,3,0,1},
                              {2,2,0,1},{3,2,0,1},{2,3,0,1}};
    const uint16_t indices[]={0,1,2,0, 0,2,1,0, 0,0,1,0,2,0};
    const float tint[]={1,0,1,1};
    const struct {
        MTLCullMode cull;
        MTLWinding winding;
        MTLIndexType indexType;
        NSUInteger indexOffset,vertexOffset;
        BOOL alternate,visible;
    } cases[]={
        {MTLCullModeNone,MTLWindingCounterClockwise,MTLIndexTypeUInt16,0,0,NO,YES},
        {MTLCullModeBack,MTLWindingCounterClockwise,MTLIndexTypeUInt16,0,0,NO,YES},
        {MTLCullModeFront,MTLWindingCounterClockwise,MTLIndexTypeUInt16,0,0,NO,NO},
        {MTLCullModeFront,MTLWindingClockwise,MTLIndexTypeUInt16,0,0,NO,YES},
        {MTLCullModeFront,MTLWindingClockwise,MTLIndexTypeUInt16,8,0,NO,NO},
        {MTLCullModeFront,MTLWindingClockwise,MTLIndexTypeUInt16,16,0,NO,NO},
        {MTLCullModeFront,MTLWindingClockwise,MTLIndexTypeUInt32,16,0,NO,YES},
        {MTLCullModeNone,MTLWindingClockwise,MTLIndexTypeUInt32,16,48,YES,NO},
        {MTLCullModeNone,MTLWindingClockwise,MTLIndexTypeUInt32,16,0,NO,YES},
    };
    enum { TestWidth=sizeof(cases)/sizeof(*cases), TestRowBytes=256 };
    MTLBuffer *positions=[[device newBufferWithBytes:vertices length:sizeof(vertices) options:0] autorelease];
    MTLBuffer *elements=[[device newBufferWithBytes:indices length:sizeof(indices) options:0] autorelease];
    MTLBuffer *pixels=[[device newBufferWithLength:TestRowBytes options:0] autorelease];
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:TestWidth height:1 mipmapped:NO];
    desc.storageMode=MTLStorageModePrivate;
    desc.usage=MTLTextureUsageRenderTarget;
    MTLTexture *target=[[device newTextureWithDescriptor:desc] autorelease];
    CHECK(second && positions && elements && pixels.contents && target);
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=target;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);
    MTLCommandBuffer *command=[queue commandBuffer];
    MTLRenderCommandEncoder *encoder=[command renderCommandEncoderWithDescriptor:pass];
    CHECK(encoder);
    [encoder setFragmentBytes:tint length:sizeof(tint) atIndex:0];
    for (unsigned x=0; x<TestWidth; ++x) {
        [encoder setRenderPipelineState:cases[x].alternate ? second : first];
        [encoder setScissorRect:(MTLScissorRect){x,0,1,1}];
        [encoder setCullMode:cases[x].cull];
        [encoder setFrontFacingWinding:cases[x].winding];
        [encoder setVertexBuffer:positions offset:cases[x].vertexOffset atIndex:0];
        for (unsigned repeat=0; repeat<4; ++repeat)
            [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3 indexType:cases[x].indexType
                indexBuffer:elements indexBufferOffset:cases[x].indexOffset];
    }
    [encoder endEncoding];
    id<MTLBlitCommandEncoder> copy=[command blitCommandEncoder];
    [copy copyFromTexture:target sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
        sourceSize:MTLSizeMake(TestWidth,1,1) toBuffer:pixels destinationOffset:0
        destinationBytesPerRow:TestRowBytes destinationBytesPerImage:TestRowBytes];
    [copy endEncoding];
    [command commit];
    [command waitUntilCompleted];
    if (command.error) fprintf(stderr,"changed render state: %s\n",command.error.localizedDescription.UTF8String);
    CHECK(command.status==MTLCommandBufferStatusCompleted);
    for (unsigned x=0; x<TestWidth; ++x) {
        uint8_t channel=cases[x].visible ? 255 : 0;
        const uint8_t expected[]={channel,0,channel,255};
        const uint8_t *actual=(const uint8_t *)pixels.contents+4*x;
        if (memcmp(actual,expected,sizeof(expected))!=0)
            fprintf(stderr,"render state case %u expected %u got %u,%u,%u,%u\n",
                x,channel,actual[0],actual[1],actual[2],actual[3]);
        CHECK(!memcmp(actual,expected,sizeof(expected)));
    }
    return 0;
}

int main(int argc,char **argv) { @autoreleasepool {
    CHECK(argc==2 || (argc==3&&!strcmp(argv[2],"baseline")));
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if(!device)return 77;
    NSError *error=nil;
    id<MTLLibrary> library=[[device newLibraryWithFile:[NSString stringWithUTF8String:argv[1]] error:&error] autorelease];
    id<MTLFunction> function=[[library newFunctionWithName:@"shared_exchange"] autorelease];
    id<MTLComputePipelineState> compute=[[device newComputePipelineStateWithFunction:function error:&error] autorelease];
    if(!compute)fprintf(stderr,"inline compute pipeline: %s\n",error.localizedDescription.UTF8String);
    MTLRenderPipelineState *render=renderPipeline(device,NO);
    id<MTLCommandQueue> queue=[[device newCommandQueue] autorelease];
    const uint16_t triangle[]={0,1,2};
    MTLBuffer *indices=[[device newBufferWithBytes:triangle length:sizeof(triangle) options:0] autorelease];
    CHECK(compute&&render&&queue&&indices);
    CHECK(!checkStableRenderBindings(device,queue,render,argc==3));
    CHECK(!checkChangedRenderState(device,queue,render));
    for(unsigned frame=0;frame<2;++frame) { @autoreleasepool {
        MTLBuffer *pixels[2],*values[2];
        MTLCommandBuffer *commands[2];
        MTLTextureDescriptor *targetDesc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
            width:Width height:Height mipmapped:NO];
        targetDesc.storageMode=MTLStorageModePrivate;
        targetDesc.usage=MTLTextureUsageRenderTarget;
        MTLTexture *targets[2];
        for(unsigned cmd=0;cmd<2;++cmd) {
            targets[cmd]=[[device newTextureWithDescriptor:targetDesc] autorelease];
            pixels[cmd]=[[device newBufferWithLength:RowBytes*Height options:0] autorelease];
            values[cmd]=[[device newBufferWithLength:Dispatches*16 options:0] autorelease];
            CHECK(targets[cmd]&&pixels[cmd].contents&&values[cmd].contents);
        }
        mine_gfx_stats before={0},after={0};
        CHECK([(id)device mineGetGraphicsStats:&before]);
        double start=milliseconds();
        for(unsigned cmd=0;cmd<2;++cmd) {
            unsigned seed=frame+cmd+1;
            MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture=targets[cmd];
            pass.colorAttachments[0].loadAction=MTLLoadActionClear;
            pass.colorAttachments[0].storeAction=MTLStoreActionStore;
            pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
            commands[cmd]=[queue commandBuffer];
            MTLRenderCommandEncoder *drawing=[commands[cmd] renderCommandEncoderWithDescriptor:pass];
            CHECK(drawing);
            [drawing setRenderPipelineState:render];
            grid(drawing,indices,seed);
            [drawing endEncoding];
            id<MTLComputeCommandEncoder> dispatch=[commands[cmd] computeCommandEncoder];
            CHECK(dispatch);
            [dispatch setComputePipelineState:compute];
            dispatches(dispatch,values[cmd],seed);
            [dispatch endEncoding];
            id<MTLBlitCommandEncoder> copy=[commands[cmd] blitCommandEncoder];
            [copy copyFromTexture:targets[cmd] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                sourceSize:MTLSizeMake(Width,Height,1) toBuffer:pixels[cmd] destinationOffset:0
                destinationBytesPerRow:RowBytes destinationBytesPerImage:RowBytes*Height];
            [copy endEncoding];
        }
        double elapsed=milliseconds()-start;
        CHECK([(id)device mineGetGraphicsStats:&after]);
        uint64_t buffers=after.buffer_creates-before.buffer_creates;
        printf("frame=%u draws=%u dispatches=%u nativeBuffers=%llu cpuEncodeMs=%.3f\n",
            frame,2*Columns*Rows,2*Dispatches,(unsigned long long)buffers,elapsed);
        // Older Vulkan devices need an isolated buffer for each indexed
        // vertex input when they lack a size-limited vertex binding.
        CHECK(argc==3 || (buffers>0&&buffers<=Columns*Rows+24));
        for(unsigned cmd=0;cmd<2;++cmd)[commands[cmd] commit];
        for(unsigned cmd=0;cmd<2;++cmd) {
            unsigned seed=frame+cmd+1;
            [commands[cmd] waitUntilCompleted];
            if(commands[cmd].error)fprintf(stderr,"inline command: %s\n",commands[cmd].error.localizedDescription.UTF8String);
            CHECK(commands[cmd].status==MTLCommandBufferStatusCompleted);
            const uint8_t *bytes=pixels[cmd].contents;
            for(unsigned row=0;row<Rows;++row) {
                for(unsigned col=0;col<Columns;++col) {
                    unsigned tint=(row*3+col+seed)%8;
                    const uint8_t expected[]={tint&1?255:0,tint&2?255:0,tint&4?255:0,255};
                    const uint8_t *p=bytes+row*4*RowBytes+col*4*4;
                    if(memcmp(p,expected,4))fprintf(stderr,"cell %u,%u got %u,%u,%u,%u expected tint %u\n",
                                                     col,row,p[0],p[1],p[2],p[3],tint);
                    CHECK(!memcmp(p,expected,4));
                }
            }
            const float *results=values[cmd].contents;
            for(unsigned i=0;i<Dispatches;++i) {
                unsigned base=(i&~1u)+seed;
                if(results[i*4]!=base+1 || results[i*4+1]!=base+1 ||
                   results[i*4+2]!=base+3 || results[i*4+3]!=base+3)
                    fprintf(stderr,"command %u dispatch %u got %.1f,%.1f,%.1f,%.1f expected %u,%u,%u,%u\n",
                            cmd,i,results[i*4],results[i*4+1],results[i*4+2],results[i*4+3],
                            base+1,base+1,base+3,base+3);
                CHECK(results[i*4]==base+1 && results[i*4+1]==base+1 &&
                      results[i*4+2]==base+3 && results[i*4+3]==base+3);
            }
        }
    } }
    puts("inline render and compute snapshots, indexed streams, page rollover, and two in-flight commands passed");
    [device release];
    return 0;
} }
