// SPDX-License-Identifier: MIT -- included inside Lower.
// Integer-to-binary16 RTE is encoded with integer operations. Some Vulkan
// backends incorrectly fold i32 -> half -> float into i32 -> float even under
// RTE16 execution modes; making the binary16 representation explicit preserves
// the actual half rounding boundary without an f32 arithmetic surrogate.
uint32_t integerHalfFunction=0;
std::vector<uint32_t> integerHalfBody;
uint32_t strictIntegerHalfFunction() {
    if(integerHalfFunction)return integerHalfFunction;
    uint32_t function=integerHalfFunction=w.id(),signature=w.id();
    Words::op(w.types,spv::Op::OpTypeFunction,{signature,tU32,tU32,tBool});
    auto name=Words::string("mine.integer_to_half_rte");name.insert(name.begin(),function);
    Words::op(w.debug,spv::Op::OpName,name);
    auto &body=integerHalfBody;
    auto emit=[&](spv::Op opcode,uint32_t resultType,std::initializer_list<uint32_t> args) {
        uint32_t id=w.id();std::vector<uint32_t> operands{resultType,id};operands.insert(operands.end(),args);Words::op(body,opcode,operands);return id;
    };
    auto c=[&](uint32_t v){return constant(tU32,v);};
    auto op=[&](spv::Op code,uint32_t a,uint32_t b){return emit(code,tU32,{a,b});};
    auto test=[&](spv::Op code,uint32_t a,uint32_t b){return emit(code,tBool,{a,b});};
    auto choose=[&](uint32_t condition,uint32_t a,uint32_t b){return emit(spv::Op::OpSelect,tU32,{condition,a,b});};
    auto band=[&](uint32_t a,uint32_t b){return op(spv::Op::OpBitwiseAnd,a,b);};
    auto add=[&](uint32_t a,uint32_t b){return op(spv::Op::OpIAdd,a,b);};
    auto sub=[&](uint32_t a,uint32_t b){return op(spv::Op::OpISub,a,b);};
    auto shl=[&](uint32_t a,uint32_t b){return op(spv::Op::OpShiftLeftLogical,a,b);};
    auto shr=[&](uint32_t a,uint32_t b){return op(spv::Op::OpShiftRightLogical,a,b);};
    Words::op(body,spv::Op::OpFunction,{tU32,function,0,signature});
    uint32_t input=w.id(),isSigned=w.id();
    Words::op(body,spv::Op::OpFunctionParameter,{tU32,input});
    Words::op(body,spv::Op::OpFunctionParameter,{tBool,isSigned});
    Words::op(body,spv::Op::OpLabel,{w.id()});
    uint32_t negative=emit(spv::Op::OpLogicalAnd,tBool,{isSigned,test(spv::Op::OpINotEqual,band(input,c(0x80000000)),c(0))});
    uint32_t magnitude=choose(negative,sub(c(0),input),input);
    uint32_t zero=test(spv::Op::OpIEqual,magnitude,c(0));
    uint32_t nonzero=choose(zero,c(1),magnitude);
    uint32_t msb=emit(spv::Op::OpExtInst,tS32,{glslImport(),75u,nonzero}); // FindUMsb
    uint32_t exponent=emit(spv::Op::OpBitcast,tU32,{msb});
    uint32_t rightward=test(spv::Op::OpUGreaterThan,exponent,c(10));
    // Both shift counts are selected into their valid ranges before use:
    // left 0..10, right 0..21. No unselected out-of-range shift is evaluated.
    uint32_t right=choose(rightward,sub(exponent,c(10)),c(0));
    uint32_t left=choose(rightward,c(0),sub(c(10),exponent));
    uint32_t mantissa=shr(shl(nonzero,left),right);
    uint32_t remainder=band(nonzero,sub(shl(c(1),right),c(1)));
    uint32_t halfway=shl(c(1),choose(rightward,sub(right,c(1)),c(0)));
    uint32_t tie=emit(spv::Op::OpLogicalAnd,tBool,{test(spv::Op::OpIEqual,remainder,halfway),test(spv::Op::OpINotEqual,band(mantissa,c(1)),c(0))});
    uint32_t round=emit(spv::Op::OpLogicalOr,tBool,{test(spv::Op::OpUGreaterThan,remainder,halfway),tie});
    mantissa=add(mantissa,choose(round,c(1),c(0)));
    // An 11-bit significand carry naturally increments the encoded exponent.
    uint32_t bits=add(shl(add(exponent,c(15)),c(10)),sub(mantissa,c(1024)));
    bits=choose(test(spv::Op::OpUGreaterThan,bits,c(0x7bff)),c(0x7c00),bits);
    bits=choose(zero,c(0),bits);
    bits=op(spv::Op::OpBitwiseOr,bits,choose(negative,c(0x8000),c(0)));
    Words::op(body,spv::Op::OpReturnValue,{bits});
    Words::op(body,spv::Op::OpFunctionEnd,{});
    return function;
}
void strictIntegerToHalf(Instruction &instruction,Value *operand,bool isSigned) {
    auto *half=instruction.getType()->getScalarType();uint32_t h=halfType();
    uint32_t packedType=type(FixedVectorType::get(half,2));
    uint32_t function=strictIntegerHalfFunction();std::vector<uint32_t> components;
    for(unsigned lane=0;lane<lanes(instruction.getType());lane++) {
        uint32_t input=value(operand);
        if(operand->getType()->isVectorTy()){uint32_t scalar=w.id();Words::op(w.functions,spv::Op::OpCompositeExtract,{tU32,scalar,input,lane});input=scalar;}
        uint32_t bits=w.id(),pair=w.id(),result=instruction.getType()->isVectorTy()?w.id():values.at(&instruction);
        Words::op(w.functions,spv::Op::OpFunctionCall,{tU32,bits,function,input,constant(tBool,isSigned)});
        Words::op(w.functions,spv::Op::OpBitcast,{packedType,pair,bits});
        Words::op(w.functions,spv::Op::OpCompositeExtract,{h,result,pair,0});components.push_back(result);
    }
    if(instruction.getType()->isVectorTy()) {components.insert(components.begin(),{type(instruction.getType()),values.at(&instruction)});Words::op(w.functions,spv::Op::OpCompositeConstruct,components);}
}

uint32_t halfIntegerFunction=0;
uint32_t strictHalfIntegerFunction() {
    if(halfIntegerFunction)return halfIntegerFunction;
    uint32_t function=halfIntegerFunction=w.id(),signature=w.id();
    Words::op(w.types,spv::Op::OpTypeFunction,{signature,tU32,tU32});
    auto name=Words::string("mine.half_to_integer_rtz");name.insert(name.begin(),function);
    Words::op(w.debug,spv::Op::OpName,name);
    auto &body=integerHalfBody;
    auto emit=[&](spv::Op opcode,uint32_t resultType,std::initializer_list<uint32_t> args) {
        uint32_t id=w.id();std::vector<uint32_t> operands{resultType,id};operands.insert(operands.end(),args);Words::op(body,opcode,operands);return id;
    };
    auto c=[&](uint32_t v){return constant(tU32,v);};
    auto op=[&](spv::Op code,uint32_t a,uint32_t b){return emit(code,tU32,{a,b});};
    auto test=[&](spv::Op code,uint32_t a,uint32_t b){return emit(code,tBool,{a,b});};
    auto choose=[&](uint32_t condition,uint32_t a,uint32_t b){return emit(spv::Op::OpSelect,tU32,{condition,a,b});};
    Words::op(body,spv::Op::OpFunction,{tU32,function,0,signature});
    uint32_t input=w.id();Words::op(body,spv::Op::OpFunctionParameter,{tU32,input});
    Words::op(body,spv::Op::OpLabel,{w.id()});
    uint32_t exponent=op(spv::Op::OpBitwiseAnd,op(spv::Op::OpShiftRightLogical,input,c(10)),c(31));
    uint32_t significand=op(spv::Op::OpBitwiseOr,op(spv::Op::OpBitwiseAnd,input,c(1023)),c(1024));
    uint32_t leftward=test(spv::Op::OpUGreaterThan,exponent,c(25));
    uint32_t left=choose(leftward,op(spv::Op::OpISub,exponent,c(25)),c(0));
    uint32_t right=choose(leftward,c(0),op(spv::Op::OpISub,c(25),exponent));
    uint32_t magnitude=op(spv::Op::OpShiftRightLogical,op(spv::Op::OpShiftLeftLogical,significand,left),right);
    magnitude=choose(test(spv::Op::OpULessThan,exponent,c(15)),c(0),magnitude);
    uint32_t negative=test(spv::Op::OpINotEqual,op(spv::Op::OpBitwiseAnd,input,c(0x8000)),c(0));
    uint32_t result=choose(negative,op(spv::Op::OpISub,c(0),magnitude),magnitude);
    // All finite half values fit signed i32. Unsigned conversion has the
    // same bits on its defined nonnegative domain; nonrepresentable and
    // non-finite inputs retain the source conversion's undefined boundary.
    Words::op(body,spv::Op::OpReturnValue,{result});Words::op(body,spv::Op::OpFunctionEnd,{});
    return function;
}
void strictHalfToInteger(Instruction &instruction,Value *operand) {
    auto *half=operand->getType()->getScalarType();uint32_t h=halfType();
    uint32_t packedType=type(FixedVectorType::get(half,2)),function=strictHalfIntegerFunction();
    std::vector<uint32_t> components;
    for(unsigned lane=0;lane<lanes(instruction.getType());lane++) {
        uint32_t input=value(operand);
        if(operand->getType()->isVectorTy()){uint32_t scalar=w.id();Words::op(w.functions,spv::Op::OpCompositeExtract,{h,scalar,input,lane});input=scalar;}
        uint32_t pair=w.id(),bits=w.id(),result=instruction.getType()->isVectorTy()?w.id():values.at(&instruction);
        Words::op(w.functions,spv::Op::OpCompositeConstruct,{packedType,pair,input,constant(h,0)});
        Words::op(w.functions,spv::Op::OpBitcast,{tU32,bits,pair});
        Words::op(w.functions,spv::Op::OpFunctionCall,{tU32,result,function,bits});components.push_back(result);
    }
    if(instruction.getType()->isVectorTy()){components.insert(components.begin(),{type(instruction.getType()),values.at(&instruction)});Words::op(w.functions,spv::Op::OpCompositeConstruct,components);}
}
