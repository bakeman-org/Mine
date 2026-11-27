// SPDX-License-Identifier: MIT -- LLVM AIR visible functions to portable vector SSA.
#include "../include/mine_air.h"
#include "../../../sdk/include/mine/color_program.h"
#include <llvm/Bitcode/BitcodeReader.h>
#include <llvm/IR/Constants.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Module.h>
#include <llvm/IR/Verifier.h>
#include <llvm/Support/Error.h>
#include <llvm/Support/MemoryBuffer.h>
#include <algorithm>
#include <cstring>
#include <stdexcept>
#include <unordered_map>
using namespace llvm;
namespace {
struct Unsupported : std::runtime_error { using std::runtime_error::runtime_error; };
unsigned lanes(Type *type) {
    if (type->isFloatTy() || type->isHalfTy()) return 1;
    auto *vector=dyn_cast<FixedVectorType>(type);
    if (!vector || !(vector->getElementType()->isFloatTy() || vector->getElementType()->isHalfTy()) ||
        vector->getNumElements()>4) throw Unsupported("expected a float/half scalar or vector of up to four lanes");
    return vector->getNumElements();
}
class Lower {
    mine_color_program &program;
    std::unordered_map<const Value *,uint16_t> values;
    uint16_t emit(const Value *value,mine_color_instruction op) {
        op.lanes=lanes(value->getType());
        op.half=value->getType()->getScalarType()->isHalfTy();
        if (program.count==MINE_COLOR_LIMIT) throw Unsupported("color function exceeds the SSA limit");
        auto id=uint16_t(program.count++);
        program.code[id]=op;
        values.emplace(value,id);
        return id;
    }
    uint16_t value(const Value *operand) {
        if (auto it=values.find(operand);it!=values.end()) return it->second;
        auto *constant=dyn_cast<Constant>(operand);
        if (!constant) throw Unsupported("unavailable color SSA operand");
        mine_color_instruction op{};op.op=MINE_COLOR_LITERAL;
        for (unsigned i=0,n=lanes(constant->getType());i<n;++i) {
            auto *lane=constant->getType()->isVectorTy()?constant->getAggregateElement(i):constant;
            if (!lane) throw Unsupported("unsupported vector constant");
            if (isa<UndefValue>(lane) || isa<PoisonValue>(lane) || lane->isNullValue()) continue;
            auto *number=dyn_cast<ConstantFP>(lane);
            if (!number) throw Unsupported("unsupported floating-point constant");
            op.literal[i]=float(number->getValueAPF().convertToDouble());
        }
        return emit(operand,op);
    }
    unsigned component(const Value *index,Type *type) {
        auto *constant=dyn_cast<ConstantInt>(index);
        if (!constant || constant->getValue().getLimitedValue()>=lanes(type))
            throw Unsupported("dynamic or invalid color vector index");
        return unsigned(constant->getZExtValue());
    }
    mine_color_instruction call(const CallInst &invocation) {
        auto *callee=invocation.getCalledFunction();
        if (!callee) throw Unsupported("indirect color call");
        auto name=callee->getName();
        if (!name.consume_front("air.") && !name.consume_front("llvm.")) throw Unsupported("unknown color function call");
        name.consume_front("fast_");
        auto operation=name.split('.').first;
        struct Intrinsic { StringLiteral name; uint8_t op,arity; };
        static constexpr Intrinsic ops[]{
            {"dot",MINE_COLOR_DOT,2},{"sin",MINE_COLOR_SIN,1},{"cos",MINE_COLOR_COS,1},
            {"fract",MINE_COLOR_FRACT,1},{"floor",MINE_COLOR_FLOOR,1},{"ceil",MINE_COLOR_CEIL,1},
            {"fabs",MINE_COLOR_ABS,1},{"sqrt",MINE_COLOR_SQRT,1},{"fmin",MINE_COLOR_MIN,2},
            {"fmax",MINE_COLOR_MAX,2},{"minnum",MINE_COLOR_MIN,2},{"maxnum",MINE_COLOR_MAX,2},
            {"clamp",MINE_COLOR_CLAMP,3},{"mix",MINE_COLOR_MIX,3},{"pow",MINE_COLOR_POW,2},
            {"exp",MINE_COLOR_EXP,1},{"log",MINE_COLOR_LOG,1},{"fma",MINE_COLOR_FMA,3}
        };
        for (const auto &item:ops) if (item.name==operation && item.arity==invocation.arg_size()) {
            mine_color_instruction op{};op.op=item.op;
            op.a=value(invocation.getArgOperand(0));
            if (item.arity>1) op.b=value(invocation.getArgOperand(1));
            if (item.arity>2) op.c=value(invocation.getArgOperand(2));
            unsigned width=program.code[op.a].lanes;
            if (lanes(invocation.getType())!=(item.op==MINE_COLOR_DOT?1:width) ||
                (item.arity>1 && program.code[op.b].lanes!=width) ||
                (item.arity>2 && program.code[op.c].lanes!=width)) throw Unsupported("incompatible AIR intrinsic signature");
            return op;
        }
        throw Unsupported("unsupported AIR color intrinsic "+name.str());
    }
public:
    explicit Lower(mine_color_program &output):program(output) {}
    void run(const Function &fn) {
        if (fn.size()!=1 || fn.arg_size()<2 || fn.arg_size()>2+MINE_COLOR_UNIFORMS ||
            lanes(fn.getReturnType())!=4 || lanes(fn.getArg(0)->getType())!=2 ||
            !fn.getArg(0)->getType()->getScalarType()->isFloatTy() || lanes(fn.getArg(1)->getType())!=4)
            throw Unsupported("color function needs position, input RGBA and one return block");
        program.uniform_count=fn.arg_size()-2;
        for (auto &argument:fn.args()) {
            unsigned n=argument.getArgNo();
            mine_color_instruction op{};
            op.op=n==0?MINE_COLOR_POSITION:n==1?MINE_COLOR_INPUT:MINE_COLOR_UNIFORM;
            if (n>=2) { op.index=n-2;program.uniform_lanes[n-2]=lanes(argument.getType()); }
            emit(&argument,op);
        }
        for (const auto &i:fn.front()) {
            if (auto *ret=dyn_cast<ReturnInst>(&i)) {program.result=value(ret->getReturnValue());break;}
            mine_color_instruction op{};
            if (auto *binary=dyn_cast<BinaryOperator>(&i)) {
                switch (binary->getOpcode()) {
                case Instruction::FAdd: op.op=MINE_COLOR_ADD;break;
                case Instruction::FSub: op.op=MINE_COLOR_SUB;break;
                case Instruction::FMul: op.op=MINE_COLOR_MUL;break;
                case Instruction::FDiv: op.op=MINE_COLOR_DIV;break;
                default: throw Unsupported("unsupported binary color instruction");
                }
                op.a=value(i.getOperand(0));op.b=value(i.getOperand(1));
            } else if (isa<FPTruncInst>(i) || isa<FPExtInst>(i) || i.getOpcode()==Instruction::FNeg) {
                op.op=i.getOpcode()==Instruction::FNeg?MINE_COLOR_NEG:MINE_COLOR_CONVERT;op.a=value(i.getOperand(0));
            } else if (auto *insert=dyn_cast<InsertElementInst>(&i)) {
                op.op=MINE_COLOR_INSERT;op.a=value(insert->getOperand(0));op.b=value(insert->getOperand(1));
                op.index=component(insert->getOperand(2),insert->getType());
            } else if (auto *extract=dyn_cast<ExtractElementInst>(&i)) {
                op.op=MINE_COLOR_EXTRACT;op.a=value(extract->getVectorOperand());
                op.index=component(extract->getIndexOperand(),extract->getVectorOperandType());
            } else if (auto *shuffle=dyn_cast<ShuffleVectorInst>(&i)) {
                op.op=MINE_COLOR_SHUFFLE;op.a=value(i.getOperand(0));op.b=value(i.getOperand(1));
                unsigned width=lanes(i.getOperand(0)->getType());
                for (unsigned lane=0;lane<lanes(i.getType());++lane) {
                    int index=shuffle->getMaskValue(lane);
                    op.swizzle[lane]=index<0?0:uint8_t(index<static_cast<int>(width)?index:4+index-width);
                }
            } else if (auto *intrinsic=dyn_cast<CallInst>(&i)) op=call(*intrinsic);
            else throw Unsupported(std::string("unsupported AIR color instruction ")+i.getOpcodeName());
            emit(&i,op);
        }
        if (!isa<ReturnInst>(fn.front().getTerminator())) throw Unsupported("missing color result");
    }
};
}
extern "C" int mine_air_color_function(const void *bytes,size_t length,const char *name,mine_color_program *out,
                                       char *message,size_t capacity) {
    auto fail=[&](int status,const std::string &reason) {
        if (message && capacity) {size_t n=std::min(capacity-1,reason.size());std::memcpy(message,reason.data(),n);message[n]=0;}
        return status;
    };
    try {
        if (!bytes || !length || !name || !out) return fail(MINE_AIR_INVALID,"invalid AIR color input");
        LLVMContext context;
        auto mod=parseBitcodeFile(MemoryBufferRef(StringRef(static_cast<const char *>(bytes),length),"color AIR"),context);
        if (!mod) return fail(MINE_AIR_INVALID,toString(mod.takeError()));
        auto *fn=(*mod)->getFunction(name);
        auto *list=(*mod)->getNamedMetadata("air.visible");
        if (!fn || !list) return fail(MINE_AIR_NOT_FOUND,"no matching visible function");
        bool found=false;
        for (const auto *record:list->operands()) {
            auto *value=record->getNumOperands()?dyn_cast<ValueAsMetadata>(record->getOperand(0)):nullptr;
            if (value && value->getValue()==fn) {found=true;break;}
        }
        if (!found || verifyFunction(*fn)) return fail(MINE_AIR_INVALID,"invalid visible function");
        *out={};
        Lower(*out).run(*fn);
        return 0;
    } catch (const Unsupported &e) {return fail(MINE_AIR_UNSUPPORTED,e.what());}
      catch (const std::exception &e) {return fail(MINE_AIR_INTERNAL,e.what());}
}
