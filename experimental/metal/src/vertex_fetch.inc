// SPDX-License-Identifier: MIT -- vertex-stage loads for streams outside Vulkan's fixed-function limits.
struct ShaderFetchAttribute {
    uint32_t location, stream, stride, offset, lanes;
    bool perInstance;
};

void lowerVertexFetch(std::vector<uint32_t> &words,const std::vector<ShaderFetchAttribute> &attributes) {
    using spv::Op;
    constexpr uint32_t input=uint32_t(spv::StorageClass::Input), uniform=uint32_t(spv::StorageClass::Uniform);
    constexpr uint32_t location=uint32_t(spv::Decoration::Location), builtin=uint32_t(spv::Decoration::BuiltIn);
    std::map<uint32_t,ShaderFetchAttribute> locations;
    for (const auto &attribute:attributes) locations.emplace(attribute.location,attribute);

    std::map<uint32_t,ShaderFetchAttribute> lowered;
    std::map<uint32_t,uint32_t> pointers,inputTypes,streams,constants;
    std::array<uint32_t,2> indices{};
    uint32_t floatType=0,intType=0,uintType=0,boolType=0;
    for (size_t i=5;i<words.size();i+=words[i]>>16) {
        auto *op=words.data()+i;
        uint32_t count=op[0]>>16;
        switch (Op(op[0]&65535)) {
        case Op::OpDecorate:
            need(count>=3,"short vertex shader decoration");
            if (op[2]==location || op[2]==builtin) need(count==4,"invalid vertex shader location or built-in");
            if (op[2]==location && locations.contains(op[3])) lowered.emplace(op[1],locations.at(op[3]));
            if (op[2]==builtin) {
                if (op[3]==uint32_t(spv::BuiltIn::VertexIndex)) indices[0]=op[1];
                if (op[3]==uint32_t(spv::BuiltIn::InstanceIndex)) indices[1]=op[1];
            }
            break;
        case Op::OpTypeFloat:
            need(count>=3,"short vertex shader floating type");
            if (op[2]==32) floatType=op[1];
            break;
        case Op::OpTypeInt:
            need(count==4,"invalid vertex shader integer type");
            if (op[2]==32) (op[3]?intType:uintType)=op[1];
            break;
        case Op::OpTypeBool:
            need(count==2,"invalid vertex shader boolean type");
            boolType=op[1];
            break;
        case Op::OpTypePointer:
            need(count==4,"invalid vertex shader pointer type");
            if (op[2]==input) pointers.emplace(op[1],op[3]);
            break;
        case Op::OpVariable:
            need(count>=4,"short vertex shader variable");
            if (op[3]==input && pointers.contains(op[1])) inputTypes.emplace(op[2],pointers.at(op[1]));
            break;
        default: break;
        }
    }
    std::erase_if(lowered,[&](const auto &entry){return !inputTypes.contains(entry.first);});
    need(floatType && lowered.size()==attributes.size(),"shader vertex fetch could not locate all vertex inputs");

    std::vector<uint32_t> decorations,globals,extraInputs;
    auto emit=[](std::vector<uint32_t> &into,Op op,std::initializer_list<uint32_t> operands) {
        into.push_back(uint32_t((operands.size()+1)<<16)|uint32_t(op));
        into.insert(into.end(),operands.begin(),operands.end());
    };
    uint32_t next=words[3];
    auto id=[&] {
        need(next<UINT32_MAX,"vertex shader ID range exhausted");
        return next++;
    };
    auto decorate=[&](uint32_t object,spv::Decoration kind,uint32_t operand) {
        emit(decorations,Op::OpDecorate,{object,uint32_t(kind),operand});
    };
    if (!intType) {
        intType=id();
        emit(globals,Op::OpTypeInt,{intType,32,1});
    }
    if (!uintType) {
        uintType=id();
        emit(globals,Op::OpTypeInt,{uintType,32,0});
    }
    uint32_t array=id(),block=id(),blockPointer=id(),floatPointer=id();
    emit(globals,Op::OpTypeRuntimeArray,{array,floatType});
    emit(globals,Op::OpTypeStruct,{block,array});
    emit(globals,Op::OpTypePointer,{blockPointer,uniform,block});
    emit(globals,Op::OpTypePointer,{floatPointer,uniform,floatType});
    // BufferBlock uses the SPIR-V 1.0 representation of an SSBO and also
    // remains valid in the 1.3 AIR modules.
    emit(decorations,Op::OpDecorate,{block,uint32_t(spv::Decoration::BufferBlock)});
    decorate(array,spv::Decoration::ArrayStride,4);
    emit(decorations,Op::OpMemberDecorate,{block,0,uint32_t(spv::Decoration::Offset),0});
    emit(decorations,Op::OpMemberDecorate,{block,0,uint32_t(spv::Decoration::NonWritable)});
    uint32_t indexPointer=0;
    for (const auto &attribute:attributes) {
        unsigned step=attribute.perInstance;
        if (!indices[step]) {
            if (!indexPointer) {
                for (const auto &[pointer,type]:pointers)
                    if (type==intType) indexPointer=pointer;
                if (!indexPointer) {
                    indexPointer=id();
                    emit(globals,Op::OpTypePointer,{indexPointer,input,intType});
                }
            }
            indices[step]=id();
            extraInputs.push_back(indices[step]);
            emit(globals,Op::OpVariable,{indexPointer,indices[step],input});
            decorate(indices[step],spv::Decoration::BuiltIn,
                     uint32_t(step?spv::BuiltIn::InstanceIndex:spv::BuiltIn::VertexIndex));
        }
        if (!streams.contains(attribute.stream)) {
            uint32_t stream=id();
            streams.emplace(attribute.stream,stream);
            emit(globals,Op::OpVariable,{blockPointer,stream,uniform});
            decorate(stream,spv::Decoration::DescriptorSet,0);
            decorate(stream,spv::Decoration::Binding,MINE_GFX_VERTEX_FETCH_BINDING_BASE+attribute.stream);
        }
    }
    auto constant=[&](uint32_t value) {
        auto [it,added]=constants.try_emplace(value,0);
        if (added) {
            it->second=id();
            emit(globals,Op::OpConstant,{uintType,it->second,value});
        }
        return it->second;
    };
    uint32_t zero=constant(0);
    if (!boolType) {
        boolType=id();
        emit(globals,Op::OpTypeBool,{boolType});
    }
    uint32_t invalidIndex=constant(UINT32_MAX);
    for (const auto &attribute:attributes) {
        constant(attribute.stride);
        constant((UINT32_MAX-attribute.offset-attribute.lanes)/attribute.stride);
        for (uint32_t lane=0;lane<attribute.lanes;++lane) constant(attribute.offset+lane);
    }

    std::vector<uint32_t> result(words.begin(),words.begin()+5);
    bool injectedDecorations=false,injectedGlobals=false;
    for (size_t i=5;i<words.size();) {
        auto *op=words.data()+i;
        uint32_t count=op[0]>>16;
        auto code=Op(op[0]&65535);
        i+=count;
        if (!injectedDecorations && code>=Op::OpTypeVoid && code<=Op::OpTypeForwardPointer) {
            result.insert(result.end(),decorations.begin(),decorations.end());
            injectedDecorations=true;
        }
        if (!injectedGlobals && code==Op::OpFunction) {
            result.insert(result.end(),globals.begin(),globals.end());
            injectedGlobals=true;
        }
        if (code==Op::OpEntryPoint) {
            uint32_t firstInterface=3+(strlen(reinterpret_cast<const char *>(op+3))+4)/4;
            size_t start=result.size();
            result.insert(result.end(),op,op+firstInterface);
            for (uint32_t j=firstInterface;j<count;++j)
                if (!lowered.contains(op[j])) result.push_back(op[j]);
            result.insert(result.end(),extraInputs.begin(),extraInputs.end());
            result[start]=uint32_t((result.size()-start)<<16)|uint32_t(code);
        } else if (((code==Op::OpDecorate || code==Op::OpName) && count>=2 && lowered.contains(op[1])) ||
                   (code==Op::OpVariable && lowered.contains(op[2]))) {
            continue;
        } else if (code==Op::OpLoad && count>=4 && lowered.contains(op[3])) {
            const auto &attribute=lowered.at(op[3]);
            uint32_t index=id(),unsignedIndex=id(),start=id(),valid=id();
            emit(result,Op::OpLoad,{intType,index,indices[attribute.perInstance]});
            emit(result,Op::OpBitcast,{uintType,unsignedIndex,index});
            emit(result,Op::OpIMul,{uintType,start,unsignedIndex,constants.at(attribute.stride)});
            uint32_t maxIndex=constants.at((UINT32_MAX-attribute.offset-attribute.lanes)/attribute.stride);
            emit(result,Op::OpULessThanEqual,{boolType,valid,unsignedIndex,maxIndex});
            std::array<uint32_t,4> parts{};
            for (uint32_t lane=0;lane<attribute.lanes;++lane) {
                uint32_t at=start;
                if (attribute.offset+lane) {
                    at=id();
                    emit(result,Op::OpIAdd,{uintType,at,start,constants.at(attribute.offset+lane)});
                }
                uint32_t checked=id();
                emit(result,Op::OpSelect,{uintType,checked,valid,at,invalidIndex});
                uint32_t address=id();
                emit(result,Op::OpAccessChain,{floatPointer,address,streams.at(attribute.stream),zero,checked});
                parts[lane]=attribute.lanes==1?op[2]:id();
                emit(result,Op::OpLoad,{floatType,parts[lane],address});
            }
            if (attribute.lanes>1) {
                result.push_back(((3+attribute.lanes)<<16)|uint32_t(Op::OpCompositeConstruct));
                result.insert(result.end(),{op[1],op[2]});
                result.insert(result.end(),parts.begin(),parts.begin()+attribute.lanes);
            }
        } else {
            result.insert(result.end(),op,op+count);
        }
    }
    need(injectedDecorations&&injectedGlobals,"shader vertex fetch requires a complete module");
    result[3]=next;
    words=std::move(result);
}
