// SPDX-License-Identifier: MIT -- equal-work phase/cache measurement, no GPU clocks.
#include "../include/mine_msl.h"
#include <chrono>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <sys/resource.h>
#include <vector>
using Clock = std::chrono::steady_clock;
static uint64_t ns(Clock::time_point t) {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - t).count();
}
static char diagnostic[4096];
static void ok(int code) { if (code) throw std::runtime_error(diagnostic); }
static mine_msl_module *compile(mine_msl_library *lib, const char *name, unsigned stage) {
    mine_msl_module *m{};mine_msl_options options{sizeof(options),stage,0,0};
    ok(mine_msl_compile_stage(lib,name,&options,&m,diagnostic,sizeof diagnostic));return m;
}
struct Pair {
    mine_msl_module *module[2]{};
    uint64_t wall{}, parse{}, lower{}, validate{};
    unsigned hits{};
};
static Pair request(mine_msl_library *&lib,const std::string &source,bool fresh) {
    Pair p;auto start=Clock::now();
    if (fresh) ok(mine_msl_parse_library(source.data(),source.size(),&lib,diagnostic,sizeof diagnostic));
    p.module[0]=compile(lib,"placeShape",MINE_MSL_VERTEX);
    p.module[1]=compile(lib,"paintShape",MINE_MSL_FRAGMENT);p.wall=ns(start);
    p.parse=fresh?mine_msl_library_metrics(lib).parse_ns:0;
    for (auto *m:p.module) {auto t=mine_msl_module_metrics(m);p.lower+=t.lower_emit_ns;p.validate+=t.validate_ns;p.hits+=t.cache_hit;}
    return p;
}
static void close(Pair &p) {for (auto *m:p.module)mine_msl_module_destroy(m);}
static void print(const Pair &p) {
    std::cout<<"{\"wall_ns\":"<<p.wall<<",\"parse_charge_ns\":"<<p.parse
             <<",\"lower_emit_ns\":"<<p.lower<<",\"validate_ns\":"<<p.validate<<",\"cache_hits\":"<<p.hits<<"}";
}
int main(int argc,char **argv) {
    try {
        if (argc!=2)return 2;
        std::ifstream f(argv[1]);std::string source{std::istreambuf_iterator<char>(f),{}};
        if(source.empty())throw std::runtime_error("missing authored fixture");
        mine_msl_library *reused{};Pair first=request(reused,source,true);
        std::vector<uint32_t> reference[2];const uint32_t *anchor[2];size_t words[2];
        for(unsigned i=0;i<2;i++){anchor[i]=mine_msl_module_words(first.module[i],&words[i]);reference[i].assign(anchor[i],anchor[i]+words[i]);}
        std::cout<<"{\"scope\":\"same authored VS+FS pair; compiler API clocks only, no GPU/application latency\",\"first_request_in_process\":";print(first);
        std::cout<<",\"samples\":[";
        for(unsigned round=0;round<32;round++) {
            Pair result[2];mine_msl_library *fresh{};
            for(unsigned part=0;part<2;part++) {
                unsigned mode=(part+round)%2;
                result[mode]=request(mode==0?fresh:reused,source,mode==0);
                auto &p=result[mode];
                if(mode==1&&p.hits!=2u)throw std::runtime_error("wrong cache hit status");
                if(mode==0&&p.hits!=0u&&p.hits!=2u)throw std::runtime_error("wrong cache hit status");
                if(mode==1&&(p.parse||p.lower||p.validate))throw std::runtime_error("cached call repeated compiler phases");
                for(unsigned i=0;i<2;i++) {
                    size_t count;auto *code=mine_msl_module_words(p.module[i],&count);
                    if(count!=words[i]||memcmp(code,reference[i].data(),count*4))throw std::runtime_error("same work changed SPIR-V");
                    if(mode==1&&code!=anchor[i])throw std::runtime_error("cache did not share immutable storage");
                }
            }
            if(round)std::cout<<",";
            std::cout<<"{\"fresh_library\":";print(result[0]);std::cout<<",\"cached_library\":";print(result[1]);std::cout<<"}";
            close(result[0]);close(result[1]);mine_msl_library_destroy(fresh);
        }
        rusage use{};getrusage(RUSAGE_SELF,&use);
        std::cout<<"],\"stage_pair_requests_per_mode\":32,\"byte_identity_checks\":128,\"shared_storage_checks\":64,\"peak_rss_kib\":"<<use.ru_maxrss<<"}\n";
        close(first);mine_msl_library_destroy(reused);return 0;
    } catch(const std::exception &e){std::cerr<<e.what()<<"\n";return 1;}
}
