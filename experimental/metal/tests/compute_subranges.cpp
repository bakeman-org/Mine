// SPDX-License-Identifier: MIT
#include <mine_air.h>
#include <mine_gfx.h>
#include <mine_msl.h>
#include <array>
#include <barrier>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <stdexcept>
#include <string>
#include <thread>

static char diagnostic[2048];
static void check(bool ok,const char *message) {
    if (!ok) throw std::runtime_error(message);
}

static mine_gfx_compute_pipeline *imagePipeline(mine_gfx_device *device) {
    const char source[]="#include <metal_stdlib>\nusing namespace metal;\n"
        "kernel void recolor(texture2d<float, access::read> src [[texture(0)]],"
        " texture2d<float, access::write> dst [[texture(1)]], uint2 i [[thread_position_in_grid]])"
        " { float4 c=src.read(i); dst.write(float4(c.g,c.r,c.b,c.a),i); }";
    mine_msl_library *library{};
    mine_msl_module *module{};
    mine_gfx_compute_pipeline *pipeline{};
    mine_msl_options options{sizeof(options),MINE_MSL_COMPUTE,0,0};
    check(!mine_msl_parse_library(source,sizeof(source)-1,&library,diagnostic,sizeof(diagnostic)),diagnostic);
    check(!mine_msl_compile_stage(library,"recolor",&options,&module,diagnostic,sizeof(diagnostic)),diagnostic);
    size_t length=0,count=0;
    const auto *words=mine_msl_module_words(module,&length);
    const auto *resources=mine_msl_module_compute_resources(module,&count);
    const uint32_t local[]={1,1,1};
    check(!mine_gfx_compute_source_pipeline_create(device,words,length*sizeof(*words),"recolor",resources,count,
        mine_msl_module_compute_requirements(module),local,&pipeline,diagnostic,sizeof(diagnostic)),diagnostic);
    mine_msl_module_destroy(module);
    mine_msl_library_destroy(library);
    return pipeline;
}

static void testSplitImageOutputs(mine_gfx_device *device) {
    if(!mine_gfx_compute_supports_formatless_image_writes(device))return;
    auto *pipeline=imagePipeline(device);
    mine_gfx_command *root{};
    mine_gfx_pass_fence *fence{};
    check(!mine_gfx_compute_command_create(device,&root,diagnostic,sizeof(diagnostic)),diagnostic);
    check(!mine_gfx_pass_fence_create(device,&fence,diagnostic,sizeof(diagnostic)),diagnostic);
    constexpr uint32_t width=8,height=8,grid[]={width,height,1};
    std::array<mine_gfx_target*,2> inputs{},outputs{};
    for(unsigned i=0;i<inputs.size();++i) {
        check(!mine_gfx_sampled_texture_create(device,width,height,70,&inputs[i],diagnostic,sizeof(diagnostic)),diagnostic);
        check(!mine_gfx_mip_texture_create(device,width,height,70,1,1,MINE_GFX_VIEW_2D,
            MINE_GFX_TEXTURE_SHADER_WRITE,&outputs[i],diagnostic,sizeof(diagnostic)),diagnostic);
        std::array<uint8_t,width*height*4> pixels{};
        for(size_t p=0;p<pixels.size();p+=4) {
            pixels[p]=40+i;
            pixels[p+1]=90+i;
            pixels[p+3]=255;
        }
        if(i) {
            int reuse=0;
            check(!mine_gfx_compute_encoder_begin(root,&reuse,diagnostic,sizeof(diagnostic))&&reuse,diagnostic);
        }
        mine_gfx_buffer *upload{};
        check(!mine_gfx_buffer_create(device,pixels.size(),MINE_GFX_STORAGE_BUFFER,&upload,diagnostic,sizeof(diagnostic)),diagnostic);
        std::memcpy(mine_gfx_buffer_contents(upload),pixels.data(),pixels.size());
        check(!mine_gfx_compute_copy_image(root,upload,inputs[i],1,0,0,width,height,0,width*4,pixels.size(),
                                        diagnostic,sizeof(diagnostic)),diagnostic);
        mine_gfx_buffer_destroy(upload);
        const mine_gfx_compute_image images[]={{0,MINE_AIR_READ,inputs[i]},{1,MINE_AIR_WRITE,outputs[i]}};
        check(!mine_gfx_compute_dispatch(root,pipeline,nullptr,0,images,2,grid,diagnostic,sizeof(diagnostic)),diagnostic);
    }
    check(!mine_gfx_pass_fence_encode(root,fence,MINE_GFX_FENCE_COMPUTE,1,diagnostic,sizeof(diagnostic)),diagnostic);
    for(auto *image:outputs) {
        mine_gfx_command *view{};
        check(!mine_gfx_command_output_clone(root,image,&view,diagnostic,sizeof(diagnostic))&&view,diagnostic);
        mine_gfx_command_destroy(view);
    }
    check(!mine_gfx_command_commit(root,diagnostic,sizeof(diagnostic)),diagnostic);
    check(!mine_gfx_command_finish(root,2000000000,diagnostic,sizeof(diagnostic)),diagnostic);
    for(unsigned i=0;i<outputs.size();++i) {
        mine_gfx_command *view{};
        check(!mine_gfx_command_output_clone_current(root,outputs[i],&view,diagnostic,sizeof(diagnostic))&&view,diagnostic);
        std::array<uint8_t,width*height*4> pixels{};
        check(!mine_gfx_command_readback(view,pixels.data(),pixels.size(),2000000000,diagnostic,sizeof(diagnostic)),diagnostic);
        for(size_t p=0;p<pixels.size();p+=4)
            check(pixels[p]==90+i&&pixels[p+1]==40+i&&pixels[p+2]==0&&pixels[p+3]==255,
                  "fence-separated image output points at a different dispatch");
        mine_gfx_command_destroy(view);
        mine_gfx_target_destroy(inputs[i]);
        mine_gfx_target_destroy(outputs[i]);
    }
    mine_gfx_command_destroy(root);
    mine_gfx_pass_fence_destroy(fence);
    mine_gfx_compute_pipeline_destroy(pipeline);
}

static void testConcurrentSubranges(mine_gfx_device *device,mine_gfx_compute_pipeline *pipeline) {
    constexpr unsigned workers=8;
    mine_gfx_buffer *seed{};
    std::array<mine_gfx_buffer*,workers> outputs{};
    std::array<mine_gfx_command*,workers> commands{};
    std::array<int,workers> statuses{};
    check(!mine_gfx_buffer_create(device,256,MINE_GFX_STORAGE_BUFFER,&seed,diagnostic,sizeof(diagnostic)),diagnostic);
    auto *input=static_cast<uint8_t *>(mine_gfx_buffer_contents(seed));
    input[1]=23;
    input[64]=6;
    for(unsigned i=0;i<workers;++i) {
        check(!mine_gfx_buffer_create(device,256,MINE_GFX_STORAGE_BUFFER,&outputs[i],diagnostic,sizeof(diagnostic)),diagnostic);
        check(!mine_gfx_compute_command_create(device,&commands[i],diagnostic,sizeof(diagnostic)),diagnostic);
    }
    const auto before=mine_gfx_device_stats(device);
    std::barrier start(workers);
    std::array<std::thread,workers> threads;
    for(unsigned i=0;i<workers;++i)threads[i]=std::thread([&,i] {
        char message[512];
        const uint32_t grid[]={1,1,1};
        const mine_gfx_compute_buffer bindings[]={{0,0,seed,1,1},{1,0,seed,64,1},{2,0,outputs[i],1,1}};
        start.arrive_and_wait();
        statuses[i]=mine_gfx_compute_dispatch(commands[i],pipeline,bindings,3,nullptr,0,grid,message,sizeof(message));
        if(statuses[i])std::fprintf(stderr,"%s\n",message);
    });
    for(auto &thread:threads)thread.join();
    const auto after=mine_gfx_device_stats(device);
    const auto creations=after.pipeline_creates-before.pipeline_creates;
    check(creations<=1,"concurrent users compiled duplicate subrange pipelines");
    if(creations)check(after.pipeline_hits-before.pipeline_hits==workers-1,"concurrent subrange cache lost hits");
    for(unsigned i=0;i<workers;++i) {
        check(!statuses[i],"concurrent unaligned binding failed");
        check(!mine_gfx_command_commit(commands[i],diagnostic,sizeof(diagnostic)),diagnostic);
        check(!mine_gfx_command_finish(commands[i],2000000000,diagnostic,sizeof(diagnostic)),diagnostic);
        const auto *output=static_cast<const uint8_t *>(mine_gfx_buffer_contents(outputs[i]));
        check(output[0]==0&&output[1]==29&&output[2]==0,"concurrent subrange shader wrote an invalid offset");
        mine_gfx_command_destroy(commands[i]);
        mine_gfx_buffer_destroy(outputs[i]);
    }
    mine_gfx_buffer_destroy(seed);
}

static void testConcurrentCommit(mine_gfx_device *device,bool deferred) {
    mine_gfx_event *event{};
    if(deferred) {
        const auto status=mine_gfx_event_create(device,&event,diagnostic,sizeof(diagnostic));
        if(status==MINE_GFX_UNSUPPORTED)return;
        check(!status,diagnostic);
    }
    constexpr uint32_t words=2048;
    mine_gfx_buffer *source{},*output{};
    for(auto *buffer : {&source,&output})
        check(!mine_gfx_buffer_create(device,words*4,MINE_GFX_STORAGE_BUFFER,buffer,diagnostic,sizeof(diagnostic)),diagnostic);
    std::memset(mine_gfx_buffer_contents(source),0x59,words*4);
    mine_gfx_command *blit{},*root{};
    check(!mine_gfx_compute_command_create(device,&blit,diagnostic,sizeof(diagnostic)),diagnostic);
    check(!mine_gfx_compute_copy_buffer(blit,source,output,0,0,4,diagnostic,sizeof(diagnostic)),diagnostic);
    if(deferred) {
        check(!mine_gfx_event_command(event,1,0,&root,diagnostic,sizeof(diagnostic)),diagnostic);
        check(!mine_gfx_command_chain_append(root,blit,diagnostic,sizeof(diagnostic)),diagnostic);
        int scheduled=1;
        check(!mine_gfx_command_commit_ordered(root,1,&scheduled,diagnostic,sizeof(diagnostic)),diagnostic);
        check(!scheduled,"event wait must defer the compound");
    } else {
        root=blit;
    }
    std::barrier start(2);
    uint32_t accepted=1;
    bool invalidTransition=false;
    std::thread encoder([&] {
        char text[256];
        bool closed=deferred;
        start.arrive_and_wait();
        for(uint32_t i=1;i<words;++i) {
            const auto status=mine_gfx_compute_copy_buffer(blit,source,output,4*i,4*i,4,text,sizeof(text));
            if(!status) {
                invalidTransition|=closed;
                ++accepted;
            } else {
                invalidTransition|=status!=MINE_GFX_INVALID;
                closed=true;
            }
        }
    });
    start.arrive_and_wait();
    const auto status=deferred ? mine_gfx_event_set_value(event,1,diagnostic,sizeof(diagnostic)) :
                                 mine_gfx_command_commit(root,diagnostic,sizeof(diagnostic));
    encoder.join();
    check(!status,diagnostic);
    check(!invalidTransition,"encoding reopened after a concurrent commit");
    check(!mine_gfx_command_finish(root,2000000000,diagnostic,sizeof(diagnostic)),diagnostic);
    const auto *data=static_cast<const uint32_t *>(mine_gfx_buffer_contents(output));
    for(uint32_t i=0;i<words;++i)
        check(data[i]==(i<accepted?0x59595959u:0),"submission missed an accepted copy or included a rejected copy");
    if(deferred) {
        mine_gfx_command_destroy(root);
        mine_gfx_event_destroy(event);
    }
    mine_gfx_command_destroy(blit);
    mine_gfx_buffer_destroy(source);
    mine_gfx_buffer_destroy(output);
}

static void testCopyBatches(mine_gfx_device *device) {
    constexpr uint32_t words=512;
    mine_gfx_buffer *source{},*output{};
    for(auto *buffer : {&source,&output})
        check(!mine_gfx_buffer_create(device,words*4,MINE_GFX_STORAGE_BUFFER,buffer,diagnostic,sizeof(diagnostic)),diagnostic);
    std::array<uint32_t,words> input{},expected{};
    for(uint32_t i=0;i<words;++i) {
        input[i]=i*173+17;
        expected[i]=0x87654321;
    }
    std::memcpy(mine_gfx_buffer_contents(source),input.data(),sizeof(input));
    std::memcpy(mine_gfx_buffer_contents(output),expected.data(),sizeof(expected));
    mine_gfx_command *command{};
    check(!mine_gfx_compute_command_create(device,&command,diagnostic,sizeof(diagnostic)),diagnostic);
    auto copy=[&](mine_gfx_buffer *src,uint32_t from,uint32_t to,uint32_t count) {
        check(!mine_gfx_compute_copy_buffer(command,src,output,4*from,4*to,4*count,diagnostic,sizeof(diagnostic)),diagnostic);
        const auto &values=src==source ? input : expected;
        std::memcpy(expected.data()+to,values.data()+from,4*count);
    };
    // Repeated sources and reverse-ordered, noncontiguous destinations.
    for(uint32_t i=128;i>0;--i)copy(source,i%31,(i-1)*2,1);
    // Overlapping destination ranges preserve last-writer order.
    copy(source,40,2,3);
    copy(source,55,3,2);
    // A same-buffer batch with disjoint reads and writes may be reordered.
    for(uint32_t i=0;i<64;++i)copy(output,i*2,384+(i^27),1);
    // These individually valid copies depend on earlier writes to the same buffer.
    for(uint32_t i=0;i<64;++i)copy(output,384+i,385+i,1);
    check(!mine_gfx_command_commit(command,diagnostic,sizeof(diagnostic)),diagnostic);
    check(!mine_gfx_command_finish(command,2000000000,diagnostic,sizeof(diagnostic)),diagnostic);
    check(!std::memcmp(mine_gfx_buffer_contents(output),expected.data(),sizeof(expected)),
          "copy batching changed sparse, overlapping or chained output");
    check(!mine_gfx_device_stats(device).validation_errors,"Vulkan copy batching validation error");
    mine_gfx_command_destroy(command);
    for(auto *buffer : {source,output})mine_gfx_buffer_destroy(buffer);
}

static void testMixedHazards(mine_gfx_device *device,mine_gfx_compute_pipeline *pipeline) {
    constexpr uint64_t block=256;
    mine_gfx_buffer *seed{},*work{},*result{};
    for(auto *buffer : {&seed,&work,&result})
        check(!mine_gfx_buffer_create(device,4*block,MINE_GFX_STORAGE_BUFFER,buffer,diagnostic,sizeof(diagnostic)),diagnostic);
    auto *values=static_cast<uint32_t *>(mine_gfx_buffer_contents(seed));
    values[0]=11;
    values[1]=73;
    values[block/4]=2;
    values[2*block/4]=17;
    values[3*block/4]=101;
    constexpr uint32_t grid[]={1,1,1};
    auto copy=[&](mine_gfx_command *command,mine_gfx_buffer *src,uint64_t from,
                  mine_gfx_buffer *dst,uint64_t to,uint64_t size) {
        check(!mine_gfx_compute_copy_buffer(command,src,dst,from,to,size,diagnostic,sizeof(diagnostic)),diagnostic);
    };
    auto add=[&](mine_gfx_command *command,uint64_t a,mine_gfx_buffer *right,uint64_t b,uint64_t out) {
        const mine_gfx_compute_buffer bindings[]={{0,0,work,a,16},{1,0,right,b,16},{2,0,work,out,16}};
        check(!mine_gfx_compute_dispatch(command,pipeline,bindings,3,nullptr,0,grid,diagnostic,sizeof(diagnostic)),diagnostic);
    };
    mine_gfx_command *prior{},*command{};
    check(!mine_gfx_compute_command_create(device,&prior,diagnostic,sizeof(diagnostic)),diagnostic);
    check(!mine_gfx_compute_command_create(device,&command,diagnostic,sizeof(diagnostic)),diagnostic);
    copy(prior,seed,0,work,0,8);
    check(!mine_gfx_command_commit(prior,diagnostic,sizeof(diagnostic)),diagnostic);
    add(command,0,seed,block,block);                       // RAW from an earlier submit.
    add(command,block,seed,block,3*block);                 // Shader write to shader read.
    copy(command,work,block,result,0,4);                   // Same producer to transfer read.
    copy(command,work,block,result,4,4);                   // Repeated transfer read.
    copy(command,seed,2*block,work,0,4);                   // Overwrites a previously read range.
    copy(command,seed,3*block,work,block,4);               // Both WAW and WAR on part of a descriptor.
    add(command,0,work,block,2*block);                     // Transfer writes to shader reads.
    copy(command,work,2*block,result,8,4);
    copy(command,work,3*block,result,12,4);
    check(!mine_gfx_command_commit(command,diagnostic,sizeof(diagnostic)),diagnostic);
    check(!mine_gfx_command_finish(command,2000000000,diagnostic,sizeof(diagnostic)),diagnostic);
    const uint32_t expected[]={13,13,118,15,0};
    check(!std::memcmp(mine_gfx_buffer_contents(result),expected,sizeof(expected)),"mixed blit/compute result differs");
    const auto *scratch=static_cast<const uint32_t *>(mine_gfx_buffer_contents(work));
    check(scratch[0]==17&&scratch[1]==73&&scratch[block/4]==101&&scratch[2*block/4]==118,
          "partial writes or host visibility differ");
    check(!mine_gfx_device_stats(device).validation_errors,"Vulkan mixed-hazard validation error");
    mine_gfx_command_destroy(command);
    mine_gfx_command_destroy(prior);
    for(auto *buffer : {seed,work,result})mine_gfx_buffer_destroy(buffer);
}

static void testRanges(mine_gfx_device *device,bool bytes) {
    const std::string type=bytes?"i8":"i32";
    const uint32_t size=bytes?1:4;
    std::string ir=R"(target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"
define void @sum(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out) {
  %x = load )"+type+", ptr addrspace(1) %a\n  %y = load "+type+", ptr addrspace(1) %b\n";
    ir+=bytes?"  %xx = zext i8 %x to i32\n  %yy = zext i8 %y to i32\n  %sum = add i32 %xx, %yy\n  %s = trunc i32 %sum to i8\n":"  %s = add i32 %x, %y\n";
    ir+="  store "+type+R"( %s, ptr addrspace(1) %out
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @sum, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.write"}
)";
    mine_air_library *lib{};mine_air_module *module{};mine_gfx_compute_pipeline *pipeline{};
    mine_air_options options{sizeof(options),MINE_AIR_DISPATCH_GUARD,{1,1,1}};
    check(!mine_air_parse_library(ir.data(),ir.size(),MINE_AIR_LLVM_IR,&lib,diagnostic,sizeof(diagnostic)),diagnostic);
    check(!mine_air_compile_kernel(lib,"sum",&options,&module,diagnostic,sizeof(diagnostic)),diagnostic);
    check(!mine_gfx_compute_pipeline_create(device,module,&pipeline,diagnostic,sizeof(diagnostic)),diagnostic);
    mine_air_module_destroy(module);mine_air_library_destroy(lib);

    std::array<uint8_t,96> expected{};
    for(size_t i=0;i<expected.size();++i)expected[i]=uint8_t(i*13+11);
    mine_gfx_buffer *buffer{};
    check(!mine_gfx_buffer_create(device,expected.size(),MINE_GFX_STORAGE_BUFFER,&buffer,diagnostic,sizeof(diagnostic)),diagnostic);
    auto *contents=mine_gfx_buffer_contents(buffer);
    std::memcpy(contents,expected.data(),expected.size());
    const uint32_t grid[]={1,1,1};
    uint64_t firstPipelines{};
    for(unsigned trial=0;trial<2;++trial) {
        mine_gfx_command *command{};
        check(!mine_gfx_compute_command_create(device,&command,diagnostic,sizeof(diagnostic)),diagnostic);
        const uint64_t base=16*trial;
        mine_gfx_compute_buffer bindings[]={{0,0,buffer,base+size,size},{1,0,buffer,base+16+2*size,size},{2,0,buffer,base+32+3*size,size}};
        if(!bytes && !trial) {
            auto invalid=bindings[0];bindings[0].offset=2;
            check(mine_gfx_compute_dispatch(command,pipeline,bindings,3,nullptr,0,grid,diagnostic,sizeof(diagnostic))!=0,"misaligned uint accepted");
            bindings[0]=invalid;
        }
        uint32_t left=0,right=0;
        std::memcpy(&left,expected.data()+bindings[0].offset,size);
        std::memcpy(&right,expected.data()+bindings[1].offset,size);
        uint32_t sum=left+right;
        std::memcpy(expected.data()+bindings[2].offset,&sum,size);
        check(!mine_gfx_compute_dispatch(command,pipeline,bindings,3,nullptr,0,grid,diagnostic,sizeof(diagnostic)),diagnostic);
        check(!mine_gfx_command_commit(command,diagnostic,sizeof(diagnostic)),diagnostic);
        check(!mine_gfx_command_finish(command,2000000000,diagnostic,sizeof(diagnostic)),diagnostic);
        check(!std::memcmp(expected.data(),contents,expected.size()),"incorrect addresses or overwritten guard bytes");
        mine_gfx_command_destroy(command);
        const auto stats=mine_gfx_device_stats(device);
        check(!stats.validation_errors,"Vulkan validation error");
        if(!trial)firstPipelines=stats.pipeline_creates;
        else check(stats.pipeline_creates==firstPipelines,"equivalent subrange offsets recompiled the pipeline");
    }
    if(bytes)testConcurrentSubranges(device,pipeline);
    else testMixedHazards(device,pipeline);
    mine_gfx_buffer_destroy(buffer);mine_gfx_compute_pipeline_destroy(pipeline);
}

int main() {
    try {
        const char *vendor=std::getenv("MINE_METAL_TEST_VENDOR");
        mine_gfx_device *device{};
        check(!mine_gfx_device_create(vendor?std::strtoul(vendor,nullptr,0):0,MINE_GFX_VALIDATION,&device,diagnostic,sizeof(diagnostic)),diagnostic);
        auto info=mine_gfx_device_info(device);
        testRanges(device,false);testRanges(device,true);testCopyBatches(device);
        testConcurrentCommit(device,false);testConcurrentCommit(device,true);testSplitImageOutputs(device);
        check(!mine_gfx_device_stats(device).validation_errors,"Vulkan concurrent recording validation error");
        std::printf("%s: concurrent subranges, split image outputs and ordered recording verified\n",info.name);
        mine_gfx_device_destroy(device);
        return 0;
    } catch(const std::exception &error) {
        std::fprintf(stderr,"%s\n",error.what());
        return 1;
    }
}
