// SPDX-License-Identifier: MIT -- included inside Lower.
// Explicit AIR denorms_disable permits this boundary behavior. Integer bit
// selection works even when a device advertises neither f32 preserve nor FTZ
// execution modes; it never changes half conversions or memory transport.
bool flushingOperands=false;
std::set<uint32_t> flushedResults;
std::map<const Value*,uint32_t> flushedOperands;
bool fp32Arithmetic(const Instruction &i){
    if(!fp32Flush)return false;
    switch(i.getOpcode()){
    case Instruction::FAdd:case Instruction::FSub:case Instruction::FMul:
    case Instruction::FDiv:case Instruction::FRem:case Instruction::FNeg:
    case Instruction::FCmp:case Instruction::SIToFP:case Instruction::UIToFP:
    case Instruction::FPToSI:case Instruction::FPToUI:return true;
    default:break;
    }
    auto *call=dyn_cast<CallInst>(&i);
    if(!call||!call->getCalledFunction())return false;
    auto name=call->getCalledFunction()->getName();
    // Sampling and format conversion have their separate fixed-function
    // contract. In particular float -> half must preserve generated half
    // subnormals, regardless of denorms_disable on arithmetic.
    if(name.contains("texture")||(name.starts_with("air.convert.f.")&&
       call->arg_size()==1&&call->getArgOperand(0)->getType()->getScalarType()->isHalfTy()))return false;
    bool usesF32=i.getType()->getScalarType()->isFloatTy();
    for(Value *operand:call->args())usesF32|=operand->getType()->getScalarType()->isFloatTy();
    return usesF32;
}
uint32_t flushFloat32(Type *shape,uint32_t input,uint32_t destination=0){
    if(!destination&&flushedResults.contains(input))return input;
    // Bitcast and mask all lanes in the original shape. Vector OpIEqual and
    // OpSelect operate independently per lane, preserving each zero's sign.
    auto *vector = dyn_cast<FixedVectorType>(shape);
    auto *word = Type::getInt32Ty(shape->getContext());
    auto vectorize = [&](Type *element) -> Type * {
        return vector ? FixedVectorType::get(element, vector->getNumElements()) : element;
    };
    auto mask = [&](uint32_t value) {
        if (!vector)
            return constant(tU32, value);
        return rawValue(ConstantVector::getSplat(vector->getElementCount(),
                                                 ConstantInt::get(word, value)));
    };
    uint32_t wordType = type(vectorize(word));
    uint32_t predicateType = type(vectorize(Type::getInt1Ty(shape->getContext())));
    uint32_t bits = w.id(), exponent = w.id(), zero = w.id(), sign = w.id(), selected = w.id();
    uint32_t result = destination ? destination : w.id();
    Words::op(w.functions, spv::Op::OpBitcast, {wordType, bits, input});
    Words::op(w.functions, spv::Op::OpBitwiseAnd, {wordType, exponent, bits, mask(0x7f800000)});
    Words::op(w.functions, spv::Op::OpIEqual, {predicateType, zero, exponent, mask(0)});
    Words::op(w.functions, spv::Op::OpBitwiseAnd, {wordType, sign, bits, mask(0x80000000)});
    Words::op(w.functions, spv::Op::OpSelect, {wordType, selected, zero, sign, bits});
    Words::op(w.functions, spv::Op::OpBitcast, {type(shape), result, selected});
    flushedResults.insert(result);return result;
}
uint32_t value(const Value *operand){
    uint32_t raw=rawValue(operand);
    if(!flushingOperands||!operand->getType()->getScalarType()->isFloatTy())return raw;
    if(auto cached=flushedOperands.find(operand);cached!=flushedOperands.end())return cached->second;
    return flushedOperands.emplace(operand,flushFloat32(operand->getType(),raw)).first->second;
}
void emitInstruction(Instruction &i){
    flushingOperands=fp32Arithmetic(i);flushedOperands.clear();
    uint32_t output=0;
    if(flushingOperands&&i.getType()->getScalarType()->isFloatTy()){
        output=values.at(&i);values[&i]=w.id();
    }
    instruction(i);
    if(output){flushFloat32(i.getType(),values.at(&i),output);values[&i]=output;}
    flushingOperands=false;
}
