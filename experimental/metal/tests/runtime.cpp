// SPDX-License-Identifier: MIT -- own data, CPU oracle and paired measurements.
#include "../include/mine_vk.h"
#include "../include/mine_metallib.h"
#include <array>
#include <chrono>
#include <cstring>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <vector>
using Clock=std::chrono::steady_clock;
static uint64_t ns(Clock::time_point t){return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-t).count();}
static int checks=0;
static void expect(bool b,const char *m){if(!b)throw std::runtime_error(m);checks++;}
static char diagnostic[4096];
static void ok(int code){if(code)throw std::runtime_error(diagnostic);checks++;}
static constexpr size_t N=128,inside=97,steps=16;
static uint32_t add_constant=13;
struct Data {
    std::array<mine_vk_buffer*,5> buffers{};
    std::array<void*,5> mapped{};
    mine_vk_group *forward{},*backward{};
    std::array<uint32_t,N> a,b;
    std::array<float,N> fa,fb;
    void create(mine_vk_device *d,mine_vk_pipeline *p) {
        for(size_t i=0;i<5;i++){ok(mine_vk_buffer_create(d,i==4?4:N*4,&buffers[i],diagnostic,sizeof diagnostic));mapped[i]=mine_vk_buffer_contents(buffers[i]);}
        mine_vk_buffer_binding binding[5];
        for(size_t i=0;i<5;i++)binding[i]={uint32_t(i),buffers[i],0,i==4?4:N*4};
        ok(mine_vk_group_create(p,binding,5,&forward,diagnostic,sizeof diagnostic));
        std::swap(binding[0].buffer,binding[1].buffer);std::swap(binding[2].buffer,binding[3].buffer);
        ok(mine_vk_group_create(p,binding,5,&backward,diagnostic,sizeof diagnostic));
    }
    void reset() {
        for(size_t i=0;i<N;i++){a[i]=uint32_t(i*29+3);b[i]=0xdeadbeef;fa[i]=float(i)*0.25f;fb[i]=-123.5f;}
        memcpy(mapped[0],a.data(),N*4);memcpy(mapped[1],b.data(),N*4);
        memcpy(mapped[2],fa.data(),N*4);memcpy(mapped[3],fb.data(),N*4);
        *static_cast<uint32_t*>(mapped[4])=inside;
    }
    void oracle(size_t n) {
        for(size_t step=0;step<n;step++) {
            auto &input=step%2?b:a;auto &output=step%2?a:b;
            auto &ifloat=step%2?fb:fa;auto &ofloat=step%2?fa:fb;
            for(size_t x=0;x<inside;x++) {
                output[x]=((input[x]&1)?input[x]*7:input[x]+add_constant)+uint32_t(x);
                float half=ifloat[x]*0.5f;ofloat[x]=half+float(x);
            }
        }
        for(size_t x=0;x<N;x++) {
            expect(static_cast<uint32_t*>(mapped[0])[x]==a[x],"u32 A/guard mismatch");
            expect(static_cast<uint32_t*>(mapped[1])[x]==b[x],"u32 B/guard mismatch");
            expect(!memcmp(static_cast<float*>(mapped[2])+x,fa.data()+x,4),"f32 A/guard mismatch");
            expect(!memcmp(static_cast<float*>(mapped[3])+x,fb.data()+x,4),"f32 B/guard mismatch");
        }
        expect(*static_cast<uint32_t*>(mapped[4])==inside,"read-only limit changed");
    }
    std::array<mine_vk_dispatch,steps> commands() {
        std::array<mine_vk_dispatch,steps> c;
        for(size_t i=0;i<steps;i++)c[i]={i%2?backward:forward,{16,1,1}};
        return c;
    }
    void destroy(){mine_vk_group_destroy(forward);mine_vk_group_destroy(backward);for(auto b:buffers)mine_vk_buffer_destroy(b);}
};
int main(int argc,char **argv) {
    try {
        if(argc<2||argc>3)return 2;
        const bool performance=argc==3&&std::string(argv[2])=="--benchmark";
        std::ifstream f(argv[1],std::ios::binary);std::string source{std::istreambuf_iterator<char>(f),{}};
        mine_air_module *module{};
        const char *entry=std::getenv("MINE_METAL_TEST_ENTRY");if(!entry)entry="own_compute";
        const char *constant=std::getenv("MINE_METAL_TEST_ADD_CONSTANT");if(constant)add_constant=uint32_t(std::stoul(constant));
        if(source.size()>=4&&!memcmp(source.data(),"MTLB",4)) {
            mine_metallib_library *container{};
            ok(mine_metallib_parse_library(source.data(),source.size(),&container,diagnostic,sizeof diagnostic));
            ok(mine_metallib_compile_kernel(container,entry,nullptr,&module,diagnostic,sizeof diagnostic));
            mine_metallib_library_destroy(container);
        }else {
            mine_air_library *library{};
            ok(mine_air_parse_library(source.data(),source.size(),MINE_AIR_AUTO,&library,diagnostic,sizeof diagnostic));
            ok(mine_air_compile_kernel(library,entry,nullptr,&module,diagnostic,sizeof diagnostic));
            mine_air_library_destroy(library);
        }
        mine_vk_device *d{};auto begin=Clock::now();
        const char *selected=std::getenv("MINE_METAL_TEST_VENDOR");
        uint32_t vendor=selected?uint32_t(std::stoul(selected,nullptr,0)):0;
        ok(mine_vk_device_create(vendor,performance?0:MINE_VK_VALIDATION,&d,diagnostic,sizeof diagnostic));
        auto device_ns=ns(begin);auto info=mine_vk_device_get_info(d);
        expect(!vendor||info.vendor==vendor,"wrong vendor selected");
        mine_vk_pipeline *p{},*cached{};
        begin=Clock::now();ok(mine_vk_pipeline_create(d,module,&p,diagnostic,sizeof diagnostic));auto pipeline_ns=ns(begin);
        begin=Clock::now();ok(mine_vk_pipeline_create(d,module,&cached,diagnostic,sizeof diagnostic));auto hit_ns=ns(begin);
        mine_air_module_destroy(module);
        auto s=mine_vk_device_get_stats(d);
        expect(s.pipeline_creates==1&&s.pipeline_hits==1,"pipeline was not reused");
        Data data;data.create(d,p);data.reset();auto commands=data.commands();
        mine_vk_timing timing{};
        ok(mine_vk_execute(d,commands.data(),commands.size(),&timing,diagnostic,sizeof diagnostic));data.oracle(steps);
        s=mine_vk_device_get_stats(d);
        expect(s.queue_submits==1&&s.fence_waits==1&&s.dispatches==steps,"batch submitted/waited more than once");
        expect(s.dependency_barriers==steps-1,"dependent dispatch synchronization wrong");
        // Every command is checked before recording: invalid tail must not run a valid head.
        auto bad=commands;bad[1].groups[0]=0;auto before=s.queue_submits;
        expect(mine_vk_execute(d,bad.data(),bad.size(),&timing,diagnostic,sizeof diagnostic)==MINE_VK_INVALID,"invalid batch accepted");
        expect(mine_vk_device_get_stats(d).queue_submits==before,"part of invalid batch was submitted");
        data.oracle(0);
        mine_vk_group *invalid{};
        mine_vk_buffer_binding bad_binding[5];
        for(size_t i=0;i<5;i++)bad_binding[i]={uint32_t(i),data.buffers[i],0,i==4?4:N*4};
        bad_binding[1].binding=0;
        expect(mine_vk_group_create(p,bad_binding,5,&invalid,diagnostic,sizeof diagnostic)==MINE_VK_INVALID&&invalid==nullptr,"duplicate binding accepted");
        bad_binding[1].binding=1;bad_binding[0].offset=1;
        expect(mine_vk_group_create(p,bad_binding,5,&invalid,diagnostic,sizeof diagnostic)==MINE_VK_INVALID,"unaligned/out of bounds binding accepted");
        // Two disjoint jobs need no compute-to-compute barrier, even with read-only limit shared.
        Data independent;independent.create(d,p);data.reset();independent.reset();
        mine_vk_buffer_binding independent_binding[5];
        for(size_t i=0;i<5;i++)independent_binding[i]={uint32_t(i),i==4?data.buffers[4]:independent.buffers[i],0,i==4?4:N*4};
        mine_vk_group_destroy(independent.forward);independent.forward=nullptr;
        ok(mine_vk_group_create(p,independent_binding,5,&independent.forward,diagnostic,sizeof diagnostic));
        mine_vk_dispatch disjoint[2]={{data.forward,{16,1,1}},{independent.forward,{16,1,1}}};
        auto before_barriers=mine_vk_device_get_stats(d).dependency_barriers;
        ok(mine_vk_execute(d,disjoint,2,&timing,diagnostic,sizeof diagnostic));
        expect(mine_vk_device_get_stats(d).dependency_barriers==before_barriers,"unnecessary disjoint-job barrier");
        data.oracle(1);independent.oracle(1);independent.destroy();
        // Persistent groups retain the code and resources; no AIR or pipeline handle is needed.
        mine_vk_pipeline_destroy(cached);mine_vk_pipeline_destroy(p);
        for(auto &b:data.buffers){mine_vk_buffer_destroy(b);b=nullptr;}
        const int rounds=performance?24:2;
        std::cout<<"{\"mode\":\""<<(performance?"paired-performance":"synchronization-validation")<<"\",\"device\":\""<<info.name
            <<"\",\"vendor\":"<<info.vendor<<",\"device_id\":"<<info.device<<",\"steps\":"<<steps
            <<",\"device_create_ns\":"<<device_ns<<",\"pipeline_create_ns\":"<<pipeline_ns<<",\"pipeline_hit_ns\":"<<hit_ns
            <<",\"pairs\":[";
        for(int round=-2;round<rounds;round++) {
            uint64_t batched=0,split=0;
            for(int trial=0;trial<2;trial++) {
                bool batch=((round&1)==0)==(trial==0);data.reset();begin=Clock::now();
                if(batch)ok(mine_vk_execute(d,commands.data(),steps,&timing,diagnostic,sizeof diagnostic));
                else for(auto &c:commands)ok(mine_vk_execute(d,&c,1,&timing,diagnostic,sizeof diagnostic));
                auto duration=ns(begin);data.oracle(steps);
                if(batch)batched=duration;else split=duration;
            }
            if(round>=0){if(round)std::cout<<",";std::cout<<"{\"batch_ns\":"<<batched<<",\"split_ns\":"<<split<<"}";}
        }
        s=mine_vk_device_get_stats(d);
        expect(s.validation_errors==0,"Vulkan synchronization validation errors");
        std::cout<<"],\"checks\":"<<checks<<",\"stats\":{\"pipeline_creates\":"<<s.pipeline_creates<<",\"pipeline_hits\":"<<s.pipeline_hits
            <<",\"buffer_creates\":"<<s.buffer_creates<<",\"group_creates\":"<<s.group_creates
            <<",\"submits\":"<<s.queue_submits<<",\"dispatches\":"<<s.dispatches<<",\"waits\":"<<s.fence_waits
            <<",\"barriers\":"<<s.dependency_barriers<<",\"validation_errors\":"<<s.validation_errors<<"}}\n";
        // Device handle may be released before its last group: retained resources keep it alive.
        mine_vk_device_destroy(d);data.destroy();
        return 0;
    }catch(const std::exception &e){std::cerr<<e.what()<<"\n";return 1;}
}
