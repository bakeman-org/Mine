// SPDX-License-Identifier: MIT -- own phase benchmark, no GPU work in these clocks.
#include "../include/mine_air.h"
#include <chrono>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <sys/resource.h>
#include <vector>
using Clock=std::chrono::steady_clock;
static uint64_t ns(Clock::time_point t){return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-t).count();}
static char diagnostic[4096];
static void ok(int code){if(code)throw std::runtime_error(diagnostic);}
int main(int argc,char **argv) {
    try {
        if(argc!=2)return 2;
        std::ifstream f(argv[1],std::ios::binary);std::string source{std::istreambuf_iterator<char>(f),{}};
        mine_air_library *reused{};mine_air_module *anchor{};
        ok(mine_air_parse_library(source.data(),source.size(),0,&reused,diagnostic,sizeof diagnostic));
        ok(mine_air_compile_kernel(reused,"own_compute",nullptr,&anchor,diagnostic,sizeof diagnostic));
        size_t anchor_bytes=0;auto reference=mine_air_module_words(anchor,&anchor_bytes);
        std::cout<<"{\"fixture\":\"self-authored own_compute\",\"samples\":[";
        for(int round=0;round<100;round++) {
            uint64_t total[3]{};mine_air_metrics metrics[3]{};
            for(int part=0;part<3;part++) {
                int mode=(round+part)%3;
                mine_air_library *fresh{};mine_air_module *module{};
                mine_air_options options{sizeof(options),MINE_AIR_DISABLE_CACHE,{8,1,1}};
                auto start=Clock::now();
                if(mode==0) {
                    ok(mine_air_parse_library(source.data(),source.size(),0,&fresh,diagnostic,sizeof diagnostic));
                    ok(mine_air_compile_kernel(fresh,"own_compute",nullptr,&module,diagnostic,sizeof diagnostic));
                } else {
                    ok(mine_air_compile_kernel(reused,"own_compute",mode==1?&options:nullptr,&module,diagnostic,sizeof diagnostic));
                }
                total[mode]=ns(start);metrics[mode]=mine_air_module_metrics(module);
                size_t bytes=0;auto words=mine_air_module_words(module,&bytes);
                if(bytes!=anchor_bytes||memcmp(words,reference,bytes))throw std::runtime_error("benchmark changed emitted code");
                if(mode==2&&(!metrics[mode].cache_hit||words!=reference))throw std::runtime_error("cache did not reuse validated storage");
                if(mode==1&&metrics[mode].cache_hit)throw std::runtime_error("no-cache comparison hit cache");
                mine_air_module_destroy(module);mine_air_library_destroy(fresh);
            }
            if(round)std::cout<<",";
            std::cout<<"{\"fresh_library_total_ns\":"<<total[0]<<",\"reuse_ir_no_cache_ns\":"<<total[1]
                <<",\"cache_call_ns\":"<<total[2]<<",\"fresh_validate_ns\":"<<metrics[0].validate_ns
                <<",\"reuse_validate_ns\":"<<metrics[1].validate_ns<<"}";
        }
        rusage use{};getrusage(RUSAGE_SELF,&use);
        std::cout<<"],\"code_bytes\":"<<anchor_bytes<<",\"identical_code_checks\":300,\"cache_storage_identity_checks\":100,\"peak_rss_kib\":"<<use.ru_maxrss<<"}\n";
        mine_air_module_destroy(anchor);mine_air_library_destroy(reused);return 0;
    }catch(const std::exception &e){std::cerr<<e.what()<<"\n";return 1;}
}
