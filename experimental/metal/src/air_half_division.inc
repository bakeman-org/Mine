// SPDX-License-Identifier: MIT -- included inside Lower.
// Exact binary16 division in integer significand/exponent space. All values
// remain 16-bit floating SSA at the boundary; no f32/f64 arithmetic surrogate.
uint32_t halfDivisionFunction = 0;
std::vector<uint32_t> halfDivisionBody;
uint32_t strictHalfDivisionFunction() {
    if (halfDivisionFunction) return halfDivisionFunction;
    const uint32_t function = halfDivisionFunction = w.id(), signature = w.id();
    Words::op(w.types, spv::Op::OpTypeFunction, {signature,tU32,tU32,tU32});
    auto name = Words::string("mine.strict_half_divide_rte");name.insert(name.begin(),function);
    Words::op(w.debug,spv::Op::OpName,name);
    auto &body = halfDivisionBody;
    auto emit = [&](spv::Op opcode,uint32_t resultType,std::initializer_list<uint32_t> operands) {
        uint32_t id=w.id();std::vector<uint32_t> args{resultType,id};args.insert(args.end(),operands);Words::op(body,opcode,args);return id;
    };
    auto c = [&](uint32_t x){return constant(tU32,x);};
    auto u = [&](spv::Op op,uint32_t a,uint32_t b){return emit(op,tU32,{a,b});};
    auto test = [&](spv::Op op,uint32_t a,uint32_t b){return emit(op,tBool,{a,b});};
    auto choose = [&](uint32_t cond,uint32_t a,uint32_t b){return emit(spv::Op::OpSelect,tU32,{cond,a,b});};
    auto add=[&](uint32_t a,uint32_t b){return u(spv::Op::OpIAdd,a,b);};
    auto sub=[&](uint32_t a,uint32_t b){return u(spv::Op::OpISub,a,b);};
    auto shl=[&](uint32_t a,uint32_t b){return u(spv::Op::OpShiftLeftLogical,a,b);};
    auto shr=[&](uint32_t a,uint32_t b){return u(spv::Op::OpShiftRightLogical,a,b);};
    auto band=[&](uint32_t a,uint32_t b){return u(spv::Op::OpBitwiseAnd,a,b);};
    auto bor=[&](uint32_t a,uint32_t b){return u(spv::Op::OpBitwiseOr,a,b);};
    auto eq=[&](uint32_t a,uint32_t b){return test(spv::Op::OpIEqual,a,b);};
    auto lt=[&](uint32_t a,uint32_t b){return test(spv::Op::OpULessThan,a,b);};
    auto slt=[&](uint32_t a,uint32_t b){return test(spv::Op::OpSLessThan,a,b);};
    auto land=[&](uint32_t a,uint32_t b){return emit(spv::Op::OpLogicalAnd,tBool,{a,b});};
    auto lor=[&](uint32_t a,uint32_t b){return emit(spv::Op::OpLogicalOr,tBool,{a,b});};
    auto roundRatio = [&](uint32_t numerator,uint32_t denominator) {
        // Denominator is always nonzero. Every intermediate is <= 2^28.
        uint32_t q=u(spv::Op::OpUDiv,numerator,denominator);
        uint32_t remainder=sub(numerator,u(spv::Op::OpIMul,q,denominator));
        uint32_t twice=shl(remainder,c(1));
        uint32_t up=lor(test(spv::Op::OpUGreaterThan,twice,denominator),land(eq(twice,denominator),eq(band(q,c(1)),c(1))));
        return add(q,choose(up,c(1),c(0)));
    };
    Words::op(body,spv::Op::OpFunction,{tU32,function,0,signature});
    uint32_t a=w.id(),b=w.id();Words::op(body,spv::Op::OpFunctionParameter,{tU32,a});Words::op(body,spv::Op::OpFunctionParameter,{tU32,b});
    Words::op(body,spv::Op::OpLabel,{w.id()});
    uint32_t sign=band(u(spv::Op::OpBitwiseXor,a,b),c(0x8000));
    uint32_t amag=band(a,c(0x7fff)),bmag=band(b,c(0x7fff));
    auto normalize=[&](uint32_t bits) {
        uint32_t raw=band(shr(bits,c(10)),c(31));
        uint32_t mantissa=bor(band(bits,c(1023)),choose(eq(raw,c(0)),c(0),c(1024)));
        // Zero uses a safe artificial significand only inside the integer
        // calculation; the final IEEE special-case selection returns zero/NaN.
        mantissa=choose(eq(mantissa,c(0)),c(1),mantissa);
        uint32_t exponent=choose(eq(raw,c(0)),c(uint32_t(-14)),sub(raw,c(15)));
        for(unsigned shift:{8u,4u,2u,1u}) {
            uint32_t move=lt(mantissa,c(1u<<(11-shift)));
            mantissa=choose(move,shl(mantissa,c(shift)),mantissa);
            exponent=sub(exponent,choose(move,c(shift),c(0)));
        }
        return std::pair{mantissa,exponent};
    };
    auto [ma,ea]=normalize(a);auto [mb,eb]=normalize(b);uint32_t difference=sub(ea,eb);
    const uint32_t fast=w.id(),general=w.id(),merge=w.id();
    const uint32_t powerOfTwo=eq(mb,c(1024));
    Words::op(body,spv::Op::OpSelectionMerge,{merge,0});
    Words::op(body,spv::Op::OpBranchConditional,{powerOfTwo,fast,general});
    Words::op(body,spv::Op::OpLabel,{fast});
    // Any positive/negative power-of-two divisor, including subnormal ones,
    // needs only exponent adjustment and one integer RTE right shift.
    uint32_t shift=sub(c(uint32_t(-14)),difference);
    shift=choose(slt(shift,c(1)),c(1),shift);shift=choose(slt(c(25),shift),c(25),shift);
    uint32_t q=shr(ma,shift),rem=band(ma,sub(shl(c(1),shift),c(1))),tie=shl(c(1),sub(shift,c(1)));
    uint32_t increment=lor(test(spv::Op::OpUGreaterThan,rem,tie),land(eq(rem,tie),eq(band(q,c(1)),c(1))));
    uint32_t subnormal=add(q,choose(increment,c(1),c(0)));
    uint32_t normal=add(shl(add(difference,c(15)),c(10)),sub(ma,c(1024)));
    uint32_t powerResult=choose(slt(difference,c(uint32_t(-14))),subnormal,normal);
    powerResult=choose(slt(c(15),difference),c(0x7c00),powerResult);
    Words::op(body,spv::Op::OpBranch,{merge});
    Words::op(body,spv::Op::OpLabel,{general});
    uint32_t below=choose(lt(ma,mb),c(1),c(0)),exponent=sub(difference,below);
    uint32_t quotient=roundRatio(shl(ma,add(c(10),below)),mb);
    uint32_t normalResult=add(shl(add(exponent,c(15)),c(10)),sub(quotient,c(1024)));
    uint32_t k=add(difference,c(24));k=choose(slt(k,c(uint32_t(-15))),c(uint32_t(-15)),k);k=choose(slt(c(10),k),c(10),k);
    uint32_t negative=slt(k,c(0)),left=choose(negative,c(0),k),right=choose(negative,sub(c(0),k),c(0));
    uint32_t tinyResult=roundRatio(shl(ma,left),shl(mb,right));
    uint32_t genericResult=choose(slt(exponent,c(uint32_t(-14))),tinyResult,normalResult);
    genericResult=choose(slt(c(15),exponent),c(0x7c00),genericResult);
    Words::op(body,spv::Op::OpBranch,{merge});
    Words::op(body,spv::Op::OpLabel,{merge});
    uint32_t magnitude=emit(spv::Op::OpPhi,tU32,{powerResult,fast,genericResult,general});
    uint32_t result=bor(sign,magnitude),az=eq(amag,c(0)),bz=eq(bmag,c(0)),ai=eq(amag,c(0x7c00)),bi=eq(bmag,c(0x7c00));
    result=choose(lor(az,bi),sign,result);
    result=choose(lor(bz,ai),bor(sign,c(0x7c00)),result);
    result=choose(lor(land(az,bz),land(ai,bi)),c(0x7e00),result);
    result=choose(test(spv::Op::OpUGreaterThan,bmag,c(0x7c00)),bor(b,c(0x200)),result);
    result=choose(test(spv::Op::OpUGreaterThan,amag,c(0x7c00)),bor(a,c(0x200)),result);
    Words::op(body,spv::Op::OpReturnValue,{result});Words::op(body,spv::Op::OpFunctionEnd,{});
    return function;
}
void strictHalfDivision(BinaryOperator &instruction,uint32_t result) {
    uint32_t function=strictHalfDivisionFunction();
    auto *scalar=instruction.getType()->getScalarType();
    uint32_t packedType=type(FixedVectorType::get(scalar,2)),h=halfType();
    auto pack=[&](uint32_t input) {
        uint32_t pair=w.id(),bits=w.id();
        Words::op(w.functions,spv::Op::OpCompositeConstruct,{packedType,pair,input,constant(h,0)});
        Words::op(w.functions,spv::Op::OpBitcast,{tU32,bits,pair});return bits;
    };
    std::vector<uint32_t> values;
    for(unsigned lane=0;lane<lanes(instruction.getType());++lane) {
        uint32_t a=value(instruction.getOperand(0)),b=value(instruction.getOperand(1));
        if(instruction.getType()->isVectorTy()) {
            uint32_t aa=w.id(),bb=w.id();Words::op(w.functions,spv::Op::OpCompositeExtract,{h,aa,a,lane});Words::op(w.functions,spv::Op::OpCompositeExtract,{h,bb,b,lane});a=aa;b=bb;
        }
        uint32_t quotient=w.id(),pair=w.id(),out=instruction.getType()->isVectorTy()?w.id():result;
        Words::op(w.functions,spv::Op::OpFunctionCall,{tU32,quotient,function,pack(a),pack(b)});
        Words::op(w.functions,spv::Op::OpBitcast,{packedType,pair,quotient});
        Words::op(w.functions,spv::Op::OpCompositeExtract,{h,out,pair,0});values.push_back(out);
    }
    if(instruction.getType()->isVectorTy()) {values.insert(values.begin(),{type(instruction.getType()),result});Words::op(w.functions,spv::Op::OpCompositeConstruct,values);}
}
