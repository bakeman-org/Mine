// SPDX-License-Identifier: MIT -- retain the original allocation for Metal buffer subranges.
using ComputeSubranges=std::vector<std::pair<uint32_t,uint32_t>>; // binding, leading bytes

struct SubrangePipeline {
    VkDevice device{};
    VkPipeline pipeline{};
    ~SubrangePipeline(){if(pipeline)vkDestroyPipeline(device,pipeline,nullptr);}
};

static std::vector<uint32_t> relocateComputeBlocks(const std::vector<uint32_t> &words,
                                                    const ComputeSubranges &ranges) {
    using Op=spv::Op;
    using Decoration=spv::Decoration;
    constexpr auto storage=uint32_t(spv::StorageClass::StorageBuffer);
    auto supported=[](bool condition,const char *message) {
        if (!condition) throw Error(MINE_GFX_UNSUPPORTED,message);
    };
    supported(words.size()>=5 && words[0]==spv::MagicNumber,
              "compute subrange relocation requires AIR storage-buffer SPIR-V");
    struct Attributes {
        uint32_t set=UINT32_MAX,binding=UINT32_MAX,offset=UINT32_MAX;
        bool block=false,other=false;
    };
    std::map<uint32_t,Attributes> attrs;
    std::map<uint32_t,size_t> types;
    std::map<uint32_t,size_t> variables;
    size_t annotations=0;
    for(size_t i=5;i<words.size();) {
        const auto *p=words.data()+i;
        auto op=Op(p[0]&0xffff);
        uint32_t n=p[0]>>16;
        supported(n && n<=words.size()-i,"malformed AIR compute instruction");
        if(op==Op::OpTypeVoid && !annotations) annotations=i;
        if(op==Op::OpDecorate && n>=3) {
            auto &a=attrs[p[1]];
            const auto kind=Decoration(p[2]);
            if(kind==Decoration::Block && n==3) a.block=true;
            else if(kind==Decoration::Binding && n==4) a.binding=p[3];
            else if(kind==Decoration::DescriptorSet && n==4) a.set=p[3];
            else a.other=true;
        } else if(op==Op::OpMemberDecorate && n>=4) {
            auto &a=attrs[p[1]];
            if(n==5 && !p[2] && Decoration(p[3])==Decoration::Offset) a.offset=p[4];
            else a.other=true;
        } else if((op==Op::OpTypePointer || op==Op::OpTypeStruct || op==Op::OpTypeRuntimeArray) && n>=2)
            types.emplace(p[1],i);
        else if(op==Op::OpVariable && n==4 && p[3]==storage) {
            auto &a=attrs[p[2]];
            if(a.set==0) variables.emplace(a.binding,i);
        }
        i+=n;
    }
    supported(annotations,"AIR compute annotation section unavailable");
    auto type=[&](uint32_t id,Op expected,uint32_t length) {
        auto it=types.find(id);
        supported(it!=types.end() && words[it->second]==((length<<16)|uint32_t(expected)),
                  "unsupported AIR storage block shape for Metal subrange");
        return words.data()+it->second;
    };
    std::map<size_t,std::vector<uint32_t>> insertions;
    auto &decorations=insertions[annotations];
    std::map<size_t,uint32_t> offsets;
    std::map<std::pair<uint32_t,uint32_t>,uint32_t> pointers;
    auto output=words;
    for(const auto &[binding,delta]:ranges) {
        auto found=variables.find(binding);
        supported(found!=variables.end(),"AIR storage block binding unavailable for Metal subrange");
        offsets.emplace(found->second,delta);
    }
    for(const auto &[var,delta]:offsets) {
        const auto *pointer=type(words[var+1],Op::OpTypePointer,4);
        const auto *block=type(pointer[3],Op::OpTypeStruct,3);
        type(block[2],Op::OpTypeRuntimeArray,3);
        const auto &a=attrs[block[1]];
        supported(pointer[2]==storage && a.block && !a.other && !a.offset,
                  "Metal subrange requires an AIR block with one runtime array at byte zero");
        auto [it,inserted]=pointers.try_emplace({block[1],delta});
        if(inserted) {
            const uint32_t id=output[3]++,ptr=output[3]++;
            it->second=ptr;
            insertions[var]={3u<<16|uint32_t(Op::OpTypeStruct),id,block[2],
                               4u<<16|uint32_t(Op::OpTypePointer),ptr,storage,id};
            decorations.insert(decorations.end(),{3u<<16|uint32_t(Op::OpDecorate),id,uint32_t(Decoration::Block),
                5u<<16|uint32_t(Op::OpMemberDecorate),id,0,uint32_t(Decoration::Offset),delta});
        }
        output[var+1]=it->second;
    }
    // Emit in one pass even when a kernel uses many differently offset buffers.
    std::vector<uint32_t> relocated;
    relocated.reserve(output.size()+pointers.size()*15);
    size_t previous=0;
    for(const auto &[pos,instructions]:insertions) {
        relocated.insert(relocated.end(),output.begin()+previous,output.begin()+pos);
        relocated.insert(relocated.end(),instructions.begin(),instructions.end());
        previous=pos;
    }
    relocated.insert(relocated.end(),output.begin()+previous,output.end());

    // A 4-byte displacement is valid for uint/packed_float3, but not for an array
    // of float4. The validator checks the complete std430 member/array type tree.
    spvtools::SpirvTools validator(SPV_ENV_VULKAN_1_1);
    std::string diagnostic;
    validator.SetMessageConsumer([&](spv_message_level_t,const char *,const spv_position_t &,const char *s){diagnostic=s;});
    if(!validator.Validate(relocated))
        throw Error(MINE_GFX_UNSUPPORTED,"Metal buffer offset violates AIR storage layout: "+diagnostic);
    return relocated;
}
