// SPDX-License-Identifier: MIT -- Lower statically addressed AIR argument-buffer fields.
namespace {
struct IndirectFieldUse {
    const AirArgumentMember *member{};
    Type *parameterType{};
    SmallVector<LoadInst *,4> loads;
};
struct IndirectParameter {
    uint32_t index{},binding{};
    AirArgumentBuffer layout;
    std::map<uint32_t,IndirectFieldUse> fields;
    SmallVector<GetElementPtrInst *,8> projections;
};

static void collectIndirectFields(Argument &argument,IndirectParameter &parent,const DataLayout &dl) {
    SmallVector<std::pair<Value *,uint32_t>,8> pending{{&argument,0}};
    while (!pending.empty()) {
        auto [address,offset]=pending.pop_back_val();
        for (auto *user:address->users()) {
            if (auto *gep=dyn_cast<GetElementPtrInst>(user); gep && gep->getPointerOperand()==address) {
                APInt delta(dl.getIndexSizeInBits(gep->getPointerAddressSpace()),0);
                if (!gep->accumulateConstantOffset(dl,delta) || !delta.isSignedIntN(32))
                    reject("dynamic indexing of an AIR argument buffer is unsupported");
                int64_t next=int64_t(offset)+delta.getSExtValue();
                if (next<0 || uint64_t(next)>parent.layout.info.encoded_length)
                    reject("AIR argument buffer projection is outside its record");
                parent.projections.push_back(gep);
                pending.emplace_back(gep,uint32_t(next));
                continue;
            }
            auto *load=dyn_cast<LoadInst>(user);
            if (!load || load->getPointerOperand()!=address || !load->isSimple())
                reject("AIR argument buffer requires ordinary field loads");
            const auto bytes=dl.getTypeStoreSize(load->getType()).getFixedValue();
            auto it=llvm::find_if(parent.layout.members,[&](const AirArgumentMember &member) {
                const auto &m=member.layout;
                return offset>=m.offset && uint64_t(offset-m.offset)<uint64_t(m.array_length)*m.stride;
            });
            if (it==parent.layout.members.end()) reject("AIR argument buffer load addresses padding");
            const auto &m=it->layout;
            const bool inlineData=m.kind==MINE_AIR_ARGUMENT_INLINE;
            if (inlineData) {
                if (load->getType()->isPointerTy() || bytes>m.stride-(offset-m.offset)%m.stride)
                    reject("AIR inline data load crosses its declared element");
            } else {
                if (m.kind!=MINE_AIR_ARGUMENT_BUFFER && m.kind!=MINE_AIR_ARGUMENT_TEXTURE)
                    reject("AIR compute dynamic sampler binding is unsupported");
                if (!load->getType()->isPointerTy() || (offset-m.offset)%m.stride || bytes!=m.stride)
                    reject("AIR argument resource load does not match its declared field");
            }
            Type *type=inlineData?address->getType():load->getType();
            auto &field=parent.fields[offset];
            if (field.parameterType && (type!=field.parameterType ||
                    (inlineData && load->getType()!=field.loads.front()->getType())))
                reject("AIR argument buffer field has conflicting load types");
            field.member=&*it;
            field.parameterType=type;
            field.loads.push_back(load);
        }
    }
}

static void flattenAirArgumentBuffers(Module &module,std::map<std::string,std::vector<mine_metal_indirect_binding>> &mappings) {
    auto *kernels=module.getNamedMetadata("air.kernel");
    if (!kernels) return;
    auto &ctx=module.getContext();
    auto word=[&](uint32_t n)->Metadata *{return ConstantAsMetadata::get(ConstantInt::get(Type::getInt32Ty(ctx),n));};
    auto tag=[&](StringRef name)->Metadata *{return MDString::get(ctx,name);};
    for (unsigned recordIndex=0;recordIndex<kernels->getNumOperands();++recordIndex) {
        auto *record=kernels->getOperand(recordIndex);
        if (record->getNumOperands()!=3) continue; // The metadata reader diagnoses malformed kernels.
        auto *args=dyn_cast_or_null<MDNode>(record->getOperand(2));
        if (!args || llvm::none_of(args->operands(),[](const MDOperand &operand) {
            auto *md=dyn_cast_or_null<MDNode>(operand);
            return md && md->getNumOperands()>1 && mdstr(md->getOperand(1))=="air.indirect_buffer";
        })) continue;
        auto *value=dyn_cast_or_null<ValueAsMetadata>(record->getOperand(0));
        auto *fn=value?dyn_cast<Function>(value->getValue()):nullptr;
        if (!fn || fn->isDeclaration() || fn->isVarArg())
            throw Failure(MINE_AIR_INVALID,"invalid AIR indirect kernel entry");
        auto &mapping=mappings[fn->getName().str()];
        std::map<unsigned,IndirectParameter> parents;
        std::set<uint32_t> bufferSlots,textureSlots;
        for (auto &op:args->operands()) {
            auto *md=dyn_cast_or_null<MDNode>(op);
            if (!md || md->getNumOperands()<2) throw Failure(MINE_AIR_INVALID,"invalid kernel parameter metadata");
            auto role=mdstr(md->getOperand(1));
            if (role!="air.buffer" && role!="air.texture" && role!="air.indirect_buffer") continue;
            const auto argumentIndex=number(md->getOperand(0),"argument index");
            if (argumentIndex>=fn->arg_size()) throw Failure(MINE_AIR_INVALID,"invalid AIR kernel argument index");
            // Threadgroup memory has its own Metal index space.
            if (role=="air.buffer" && fn->getArg(argumentIndex)->getType()->isPointerTy() &&
                fn->getArg(argumentIndex)->getType()->getPointerAddressSpace()==3) continue;
            auto [binding,count]=argumentLocation(*md);
            if (count!=1) reject("top-level compute resource arrays are unsupported");
            auto &slots=role=="air.texture"?textureSlots:bufferSlots;
            if (!slots.insert(binding).second) throw Failure(MINE_AIR_INVALID,"duplicate Metal kernel binding");
            if (role!="air.indirect_buffer") continue;
            unsigned index=number(md->getOperand(0),"argument index");
            if (index>=fn->arg_size() || !fn->getArg(index)->getType()->isPointerTy())
                throw Failure(MINE_AIR_INVALID,"invalid AIR argument buffer parameter");
            auto &parent=parents[index];
            parent.index=index;
            parent.binding=binding;
            parent.layout=readAirArgumentBuffer(*md,module.getDataLayout());
            collectIndirectFields(*fn->getArg(index),parent,module.getDataLayout());
        }
        SmallVector<Type *,16> types(fn->getFunctionType()->params());
        for (auto &[index,parent]:parents)
            for (auto &[offset,field]:parent.fields) types.push_back(field.parameterType);
        auto *lowered=Function::Create(FunctionType::get(fn->getReturnType(),types,false),
            fn->getLinkage(),fn->getAddressSpace(),"",&module);
        lowered->takeName(fn);
        fn->setName(lowered->getName()+".original_indirect");
        ValueToValueMapTy cloned;
        for (auto &arg:fn->args()) cloned[&arg]=lowered->getArg(arg.getArgNo());
        SmallVector<ReturnInst *,4> returns;
        CloneFunctionInto(lowered,fn,cloned,CloneFunctionChangeType::LocalChangesOnly,returns);
        SmallVector<Metadata *,16> arguments;
        for (auto &operand:args->operands()) {
            auto *md=cast<MDNode>(operand);
            auto it=parents.find(number(md->getOperand(0),"argument index"));
            if (it==parents.end()) arguments.push_back(md);
            else arguments.push_back(MDNode::get(ctx,{word(it->first),tag("air.buffer"),tag("air.location_index"),
                word(it->second.binding),word(1),tag("air.read"),tag("air.arg_unused")}));
        }
        auto ordinal=fn->arg_size();
        for (auto &[index,parent]:parents) {
            for (auto &[offset,field]:parent.fields) {
                const auto &m=field.member->layout;
                const bool texture=m.kind==MINE_AIR_ARGUMENT_TEXTURE;
                auto &occupied=texture?textureSlots:bufferSlots;
                uint32_t slot=0,limit=texture?128:31;
                while (slot<limit && occupied.contains(slot)) ++slot;
                if (slot==limit) reject("expanded compute resources exceed the supported Metal slot count");
                occupied.insert(slot);
                auto *parameter=lowered->getArg(ordinal);
                if (m.kind==MINE_AIR_ARGUMENT_INLINE) {
                    auto bytes=module.getDataLayout().getTypeStoreSize(field.loads.front()->getType()).getFixedValue();
                    arguments.push_back(MDNode::get(ctx,{word(ordinal),tag("air.buffer"),tag("air.location_index"),
                        word(slot),word(1),tag("air.read"),tag("air.arg_type_size"),word(bytes)}));
                } else {
                    auto &md=*field.member->metadata;
                    SmallVector<Metadata *,16> props;
                    for (auto &op:md.operands()) props.push_back(op.get());
                    auto location=argumentTagIndex(md,"air.location_index");
                    props[0]=word(ordinal);props[location+1]=word(slot);props[location+2]=word(1);
                    arguments.push_back(MDNode::get(ctx,props));
                }
                for (auto *source:field.loads) {
                    auto *load=cast<LoadInst>(cloned.lookup(source));
                    if (m.kind==MINE_AIR_ARGUMENT_INLINE) load->setOperand(0,parameter);
                    else { load->replaceAllUsesWith(parameter);load->eraseFromParent(); }
                }
                mapping.push_back({parent.binding,offset,m.kind,slot});
                ++ordinal;
            }
            for (auto *source:llvm::reverse(parent.projections)) {
                auto *gep=cast<GetElementPtrInst>(cloned.lookup(source));
                if (gep->use_empty()) gep->eraseFromParent();
            }
            if (!lowered->getArg(index)->use_empty()) reject("unresolved use of an AIR argument buffer");
        }
        kernels->setOperand(recordIndex,MDNode::get(ctx,{ValueAsMetadata::get(lowered),
            record->getOperand(1),MDNode::get(ctx,arguments)}));
        if (fn->use_empty()) fn->eraseFromParent();
    }
}
}
