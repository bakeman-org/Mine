// SPDX-License-Identifier: MIT -- explicit source denormal contract.
// Fast-math flags alone do not authorize a denormal-mode change. Preserve the
// old IEEE policy unless this AIR module explicitly disables denormals.
static bool fp32MayFlush(const Function &function){
    int modulePolicy=-1;
    if(auto *options=function.getParent()->getNamedMetadata("air.compile_options")){
        for(const auto *node:options->operands()){
            if(!node->getNumOperands())continue;
            auto name=mdstr(node->getOperand(0).get());
            if(name!="air.compile.denorms_disable"&&name!="air.compile.denorms_enable")continue;
            if(node->getNumOperands()!=1)throw Failure(MINE_AIR_INVALID,"invalid AIR denormal compile option");
            int selected=name=="air.compile.denorms_disable";
            if(modulePolicy!=-1&&modulePolicy!=selected)throw Failure(MINE_AIR_INVALID,"conflicting AIR denormal compile options");
            modulePolicy=selected;
        }
    }
    // LLVM's explicit function contract is more specific than a module option.
    // Keep an IEEE override strict; other per-input/output LLVM modes need their
    // own lowering rather than being inferred from unrelated fast-math flags.
    for(const char *name:{"denormal-fp-math-f32","denormal-fp-math"}){
        if(!function.hasFnAttribute(name))continue;
        auto value=function.getFnAttribute(name).getValueAsString();
        if(value=="ieee"||value=="ieee,ieee")return false;
        reject(std::string("unsupported explicit LLVM ")+name+" policy: "+value.str());
    }
    return modulePolicy==1;
}
