// SPDX-License-Identifier: MIT -- included inside Lower, after air_integer_half.inc.
// Sampling uses a Vulkan f32 image. Make the AIR binary16 RTE boundary visible
// in integer bits: some drivers incorrectly fold sample -> f16 -> f32 into a
// direct f32 sample, even with the strict Float16 execution modes present.
uint32_t sampleHalfFunction=0;
uint32_t strictSampleHalfFunction(){
    if(sampleHalfFunction)return sampleHalfFunction;
    uint32_t function=sampleHalfFunction=w.id(),signature=w.id();
    Words::op(w.types,spv::Op::OpTypeFunction,{signature,tU32,tU32});
    auto name=Words::string("mine.sample_to_half_rte");name.insert(name.begin(),function);Words::op(w.debug,spv::Op::OpName,name);
    auto &body=integerHalfBody;
    auto emit=[&](spv::Op opcode,uint32_t resultType,std::initializer_list<uint32_t> args){
        uint32_t id=w.id();std::vector<uint32_t> operands{resultType,id};operands.insert(operands.end(),args);Words::op(body,opcode,operands);return id;
    };
    auto c=[&](uint32_t value){return constant(tU32,value);};
    auto op=[&](spv::Op code,uint32_t a,uint32_t b){return emit(code,tU32,{a,b});};
    auto test=[&](spv::Op code,uint32_t a,uint32_t b){return emit(code,tBool,{a,b});};
    auto choose=[&](uint32_t condition,uint32_t a,uint32_t b){return emit(spv::Op::OpSelect,tU32,{condition,a,b});};
    auto band=[&](uint32_t a,uint32_t b){return op(spv::Op::OpBitwiseAnd,a,b);};
    auto bor=[&](uint32_t a,uint32_t b){return op(spv::Op::OpBitwiseOr,a,b);};
    auto shr=[&](uint32_t a,uint32_t b){return op(spv::Op::OpShiftRightLogical,a,b);};
    auto shl=[&](uint32_t a,uint32_t b){return op(spv::Op::OpShiftLeftLogical,a,b);};
    auto add=[&](uint32_t a,uint32_t b){return op(spv::Op::OpIAdd,a,b);};
    auto sub=[&](uint32_t a,uint32_t b){return op(spv::Op::OpISub,a,b);};
    auto round=[&](uint32_t truncated,uint32_t remainder,uint32_t halfway){
        uint32_t tie=emit(spv::Op::OpLogicalAnd,tBool,{test(spv::Op::OpIEqual,remainder,halfway),test(spv::Op::OpINotEqual,band(truncated,c(1)),c(0))});
        uint32_t up=emit(spv::Op::OpLogicalOr,tBool,{test(spv::Op::OpUGreaterThan,remainder,halfway),tie});
        return add(truncated,choose(up,c(1),c(0)));
    };
    Words::op(body,spv::Op::OpFunction,{tU32,function,0,signature});
    uint32_t input=w.id();Words::op(body,spv::Op::OpFunctionParameter,{tU32,input});Words::op(body,spv::Op::OpLabel,{w.id()});
    uint32_t sign=band(shr(input,c(16)),c(0x8000));
    uint32_t exponent=band(shr(input,c(23)),c(255)),mantissa=band(input,c(0x7fffff));
    uint32_t normal=round(bor(shl(sub(exponent,c(112)),c(10)),shr(mantissa,c(13))),band(mantissa,c(0x1fff)),c(0x1000));
    uint32_t inSubnormal=emit(spv::Op::OpLogicalAnd,tBool,{test(spv::Op::OpUGreaterThanEqual,exponent,c(102)),test(spv::Op::OpULessThanEqual,exponent,c(112))});
    // Both branches may execute: select a valid shift (14..24) before use.
    uint32_t shift=choose(inSubnormal,sub(c(126),exponent),c(14));
    uint32_t significand=bor(mantissa,c(0x800000));
    uint32_t tiny=round(shr(significand,shift),band(significand,sub(shl(c(1),shift),c(1))),shl(c(1),sub(shift,c(1))));
    uint32_t result=choose(test(spv::Op::OpULessThan,exponent,c(113)),tiny,normal);
    result=choose(test(spv::Op::OpULessThan,exponent,c(102)),c(0),result);
    result=choose(test(spv::Op::OpUGreaterThan,exponent,c(142)),c(0x7c00),result);
    uint32_t nan=bor(c(0x7e00),shr(mantissa,c(13)));
    uint32_t nonfinite=choose(test(spv::Op::OpIEqual,mantissa,c(0)),c(0x7c00),nan);
    result=choose(test(spv::Op::OpIEqual,exponent,c(255)),nonfinite,result);
    result=bor(sign,result);Words::op(body,spv::Op::OpReturnValue,{result});Words::op(body,spv::Op::OpFunctionEnd,{});
    return function;
}
void strictSampleToHalf(Type *resultType,uint32_t source,uint32_t destination){
    uint32_t function=strictSampleHalfFunction(),half=halfType();
    auto *halfScalar=resultType->getScalarType();uint32_t packedType=type(FixedVectorType::get(halfScalar,2));
    std::vector<uint32_t> components;
    for(unsigned lane=0;lane<4;lane++){
        uint32_t scalar=w.id(),bits=w.id(),encoded=w.id(),pair=w.id(),value=w.id();
        Words::op(w.functions,spv::Op::OpCompositeExtract,{tF32,scalar,source,lane});
        Words::op(w.functions,spv::Op::OpBitcast,{tU32,bits,scalar});
        Words::op(w.functions,spv::Op::OpFunctionCall,{tU32,encoded,function,bits});
        Words::op(w.functions,spv::Op::OpBitcast,{packedType,pair,encoded});
        Words::op(w.functions,spv::Op::OpCompositeExtract,{half,value,pair,0});components.push_back(value);
    }
    components.insert(components.begin(),{type(resultType),destination});Words::op(w.functions,spv::Op::OpCompositeConstruct,components);
}
