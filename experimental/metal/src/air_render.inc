// SPDX-License-Identifier: MIT -- AIR graphics metadata and SSA on the common SPIR-V writer.
struct RenderCode {
    std::vector<uint32_t> words;
    std::vector<mine_msl_resource> resources;
    std::vector<mine_shader_argument> arguments;
    std::vector<std::vector<mine_shader_member>> argumentMembers;
    std::string entry;
};
namespace {
enum class UniformKind { None, Integer, Integer2, Integer3, Integer4, Float, Float2, Float3, Float4, Matrix2x4, Matrix3, Matrix4 };
struct RenderIO {
    Type *type{};
    unsigned kind{},location{},size{};
    unsigned deviceAccess=0;
    UniformKind uniform=UniformKind::None;
    StructType *record{}; /* structured constant-buffer pointee */
    Type *vertexElement{};
    std::string semantic;
    mine_shader_argument argument{};
    std::vector<mine_shader_member> argumentMembers;
    bool usesByteOffsets() const { return record || kind==MINE_MSL_DEVICE_STORAGE_BUFFER; }
};
enum { RenderVertexId=100,RenderVertexBuffer=101,RenderUnused=102,RenderFragmentPosition=103,RenderPointCoord=104 };
struct RenderLayout {
    std::unique_ptr<LLVMContext> context=std::make_unique<LLVMContext>();
    std::unique_ptr<MemoryBuffer> input;
    std::unique_ptr<Module> module;
    Function *fn{};
    std::vector<RenderIO> inputs,outputs;
    std::string name;
    bool vertex{};
    bool denormsDisabled{};
    Argument *vertexId{};
    std::unordered_map<const GlobalVariable *,Constant *> initializedGlobals;
};

void renderRequire(bool condition,const char *message) {
    if (!condition) reject(message);
}
unsigned floatLanes(Type *type) {
    if (type->isFloatTy()) return 1;
    auto *vector=dyn_cast<FixedVectorType>(type);
    renderRequire(vector && vector->getElementType()->isFloatTy() &&
                  vector->getNumElements()>=2 && vector->getNumElements()<=4,
                  "AIR graphics admits float scalar and float2/3/4 values");
    return vector->getNumElements();
}
unsigned renderLanes(Type *type) {
    if (type->isIntegerTy(32) || type->isFloatTy() || type->isHalfTy()) return 1;
    auto *vector=dyn_cast<FixedVectorType>(type);
    renderRequire(vector && (vector->getElementType()->isIntegerTy(32) ||
                  vector->getElementType()->isFloatTy() || vector->getElementType()->isHalfTy()) &&
                  vector->getNumElements()>=2 && vector->getNumElements()<=4,
                  "AIR graphics requires float, half or i32 scalar/vector values");
    return vector->getNumElements();
}
unsigned outputLanes(Type *type) {
    if (type->isFloatTy() || type->isHalfTy()) return 1;
    auto *vector=dyn_cast<FixedVectorType>(type);
    renderRequire(vector && (vector->getElementType()->isFloatTy() ||
                  vector->getElementType()->isHalfTy()) &&
                  vector->getNumElements()>=2 && vector->getNumElements()<=4,
                  "AIR graphics admits float and half scalar/vector outputs");
    return vector->getNumElements();
}
uint32_t renderOutputType(Type *type) {
    auto lanes=outputLanes(type);
    return type->getScalarType()->isHalfTy()?15u+lanes:lanes; /* MTLDataType half..half4 */
}
MDNode *node(Metadata *m) {
    auto *value=dyn_cast_or_null<MDNode>(m);
    if (!value) throw Failure(MINE_AIR_INVALID,"invalid AIR graphics metadata node");
    return value;
}
std::optional<unsigned> renderProperty(const MDNode &md,const char *key) {
    for (unsigned i=0;i+1<md.getNumOperands();i++)
        if (mdstr(md.getOperand(i))==key) return number(md.getOperand(i+1),key);
    return {};
}
bool renderTag(const MDNode &md,const char *key) {
    for (const auto &value:md.operands()) if (mdstr(value)==key) return true;
    return false;
}
UniformKind renderUniformKind(const MDNode &md) {
    auto size=renderProperty(md,"air.arg_type_size");
    if (!size) return UniformKind::None;
    for (auto [bytes,name,kind]:{
            std::tuple{64u,"float4x4",UniformKind::Matrix4},
            std::tuple{48u,"float3x3",UniformKind::Matrix3},
            std::tuple{32u,"float2x4",UniformKind::Matrix2x4},
            std::tuple{16u,"float4",UniformKind::Float4},
            std::tuple{16u,"float3",UniformKind::Float3},
            std::tuple{8u,"float2",UniformKind::Float2},
            std::tuple{4u,"float",UniformKind::Float},
            std::tuple{16u,"int4",UniformKind::Integer4},
            std::tuple{16u,"uint4",UniformKind::Integer4},
            std::tuple{16u,"int3",UniformKind::Integer3},
            std::tuple{16u,"uint3",UniformKind::Integer3},
            std::tuple{8u,"int2",UniformKind::Integer2},
            std::tuple{8u,"uint2",UniformKind::Integer2},
            std::tuple{4u,"int",UniformKind::Integer},
            std::tuple{4u,"uint",UniformKind::Integer}})
        if (*size==bytes && renderTag(md,name)) return kind;
    return UniformKind::None;
}
unsigned renderSlot(const MDNode &md,unsigned limit) {
    for (unsigned i=0;i+2<md.getNumOperands();i++)
        if (mdstr(md.getOperand(i))=="air.location_index") {
            auto index=number(md.getOperand(i+1),"graphics binding");
            renderRequire(index<limit && number(md.getOperand(i+2),"graphics binding count")==1,
                          "invalid AIR graphics resource slot or array binding");
            return index;
        }
    reject("AIR graphics resource has no binding");
    std::abort();
}
const MDNode *airStageEntry(const Module &module,const Function &fn,StringRef stage) {
    if (auto *list=module.getNamedMetadata(stage)) {
        for (const auto *record:list->operands()) {
            if (record->getNumOperands()!=3) continue;
            auto *value=dyn_cast_or_null<ValueAsMetadata>(record->getOperand(0));
            if (value && value->getValue()==&fn) return record;
        }
    }
    return nullptr;
}
const MDNode &renderEntry(const Module &module,const Function &fn,bool vertex) {
    if (auto *record=airStageEntry(module,fn,vertex?"air.vertex":"air.fragment")) return *record;
    reject("AIR graphics function has no matching stage metadata");
    std::abort();
}

std::string renderStringProperty(const MDNode &md,const char *key) {
    for (unsigned i=0;i+1<md.getNumOperands();i++)
        if (mdstr(md.getOperand(i))==key) return mdstr(md.getOperand(i+1));
    return {};
}

uint32_t renderDataType(StringRef name) {
    for (auto [prefix,base]:{std::pair{StringRef("float"),7u},std::pair{StringRef("half"),20u}}) {
        if (name.starts_with(prefix)) {
            auto suffix=name.drop_front(prefix.size());
            if (suffix.size()==3 && suffix[1]=='x' && suffix[0]>='2' && suffix[0]<='4' &&
                suffix[2]>='2' && suffix[2]<='4')
                return base+(suffix[0]-'2')*3+(suffix[2]-'2');
        }
    }
    uint32_t lanes=1;
    if (!name.empty() && name.back()>='2' && name.back()<='4') {
        lanes=name.back()-'0';
        name=name.drop_back();
    }
    static constexpr std::pair<StringLiteral,uint32_t> types[]{
        {"float",3},{"half",16},{"int",29},{"uint",33},{"short",37},
        {"ushort",41},{"char",45},{"uchar",49},{"bool",53}
    };
    for (auto [spelling, scalar]:types)
        if (name==spelling) return scalar+lanes-1;
    return 0;
}

void renderReflectionName(char (&out)[256],StringRef name) {
    renderRequire(name.size()<sizeof(out) && !name.contains('\0'),"invalid AIR reflection name");
    if (!name.empty()) memcpy(out,name.data(),name.size());
}

std::vector<mine_shader_member> renderStructMembers(const MDNode &md,unsigned bufferSize) {
    for (unsigned i=0;i+1<md.getNumOperands();i++) {
        if (mdstr(md.getOperand(i))!="air.struct_type_info") continue;
        const auto *fields=node(md.getOperand(i+1));
        renderRequire(fields->getNumOperands()%5==0,"invalid AIR struct reflection record");
        std::vector<mine_shader_member> result;
        for (unsigned field=0;field<fields->getNumOperands();field+=5) {
            mine_shader_member member{};
            member.offset=number(fields->getOperand(field),"struct member offset");
            auto elementBytes=number(fields->getOperand(field+1),"struct member size");
            member.array_length=number(fields->getOperand(field+2),"struct member array length");
            member.data_type=renderDataType(mdstr(fields->getOperand(field+3)));
            auto name=mdstr(fields->getOperand(field+4));
            renderRequire(member.offset<=bufferSize && elementBytes<=bufferSize-member.offset &&
                          (!member.array_length || (elementBytes && member.array_length<=(bufferSize-member.offset)/elementBytes)) &&
                          !name.empty(),"invalid AIR reflected buffer member range");
            renderReflectionName(member.name,name);
            if (member.array_length) member.array_stride=elementBytes;
            result.push_back(member);
        }
        return result;
    }
    return {};
}

void reflectRenderArgument(RenderIO &io,const MDNode &md,const Argument &arg) {
    const bool buffer=io.kind==MINE_MSL_BUFFER || io.kind==RenderVertexBuffer || io.kind==MINE_MSL_DEVICE_STORAGE_BUFFER;
    if (!buffer && io.kind!=MINE_MSL_SAMPLED_IMAGE_2D &&
        io.kind!=MINE_MSL_SAMPLER) return;
    auto &info=io.argument;
    info.kind=buffer?MINE_MSL_BUFFER:io.kind;
    info.index=io.location;
    info.active=!arg.use_empty();
    auto name=renderStringProperty(md,"air.arg_name");
    renderReflectionName(info.name,name.empty()?arg.getName():StringRef(name));
    if (info.kind==MINE_MSL_SAMPLED_IMAGE_2D) info.data_type=3;
    if (info.kind!=MINE_MSL_BUFFER) return;
    info.byte_size=renderProperty(md,"air.arg_type_size").value_or(io.size);
    info.alignment=renderProperty(md,"air.arg_type_align_size").value_or(0);
    info.data_type=renderDataType(renderStringProperty(md,"air.arg_type_name"));
    io.argumentMembers=renderStructMembers(md,info.byte_size);
    if (!io.argumentMembers.empty()) info.data_type=1;
    info.member_count=io.argumentMembers.size();
}

// This entry point has no explicit function-constant values. AIR represents an
// optional constant's presence with a small static initializer, rather than
// always marking its dependent resource unused. Evaluate that initializer
// conservatively before resource reflection, so an absent optional buffer is
// neither required from the encoder nor read by the resulting shader.
void initializeRenderConstants(RenderLayout &layout,const std::set<const GlobalVariable *> *defined=nullptr,
        const MDNode *stageEntry=nullptr) {
    auto *metadata=layout.module->getNamedMetadata("air.function_constants");
    if (!metadata || !metadata->getNumOperands()) return;
    bool needed=false;
    for (auto &block:*layout.fn) for (auto &instruction:block)
        if (auto *load=dyn_cast<LoadInst>(&instruction))
            needed|=isa<GlobalVariable>(load->getPointerOperand()->stripPointerCasts());
    const auto &entry=stageEntry?*stageEntry:renderEntry(*layout.module,*layout.fn,layout.vertex);
    for (const auto &argument:node(entry.getOperand(2))->operands())
        needed|=renderTag(*node(argument),"air.function_constant");
    if (!needed) return;
    std::set<const GlobalVariable *> constants;
    for (auto *record:metadata->operands()) {
        renderRequire(record->getNumOperands()>=1,"invalid AIR function constant metadata");
        auto *value=dyn_cast<ValueAsMetadata>(record->getOperand(0));
        auto *global=value?dyn_cast<GlobalVariable>(value->getValue()):nullptr;
        renderRequire(global && global->getAddressSpace()==2 && global->hasInitializer(),
                      "invalid AIR function constant global");
        constants.insert(global);
        layout.initializedGlobals[global]=global->getInitializer();
    }
    auto constantValue=[&](Value *value,const std::unordered_map<const Value *,Constant *> &locals)->Constant * {
        if (auto found=locals.find(value);found!=locals.end()) return found->second;
        return dyn_cast<Constant>(value);
    };
    std::vector<std::pair<uint64_t,Function *>> initializers;
    auto *ctors=layout.module->getGlobalVariable("llvm.global_ctors");
    auto *table=ctors && ctors->hasInitializer()?ctors->getInitializer():nullptr;
    for (unsigned index=0;table && index<table->getNumOperands();++index) {
        auto *record=dyn_cast<ConstantStruct>(table->getOperand(index));
        auto *priority=record && record->getNumOperands()==3?dyn_cast<ConstantInt>(record->getOperand(0)):nullptr;
        auto *function=priority?dyn_cast<Function>(record->getOperand(1)->stripPointerCasts()):nullptr;
        renderRequire(priority && function && function->getSection()=="air.static_init" &&
                      record->getOperand(2)->isNullValue(),"unsupported AIR function constant initializer registration");
        initializers.emplace_back(priority->getZExtValue(),function);
    }
    std::stable_sort(initializers.begin(),initializers.end(),[](const auto &a,const auto &b){return a.first<b.first;});
    for (auto [priority,initializer]:initializers) {
        (void)priority;
        auto &function=*initializer;
        renderRequire(function.size()==1 && function.arg_empty() && function.getReturnType()->isVoidTy(),
                      "unsupported AIR function constant initializer control flow");
        std::unordered_map<const Value *,Constant *> locals;
        for (auto &instruction:function.front()) {
            if (auto *load=dyn_cast<LoadInst>(&instruction)) {
                auto *global=dyn_cast<GlobalVariable>(load->getPointerOperand()->stripPointerCasts());
                renderRequire(global && global->getAddressSpace()==2 && global->hasInitializer() &&
                              !load->isAtomic() && !load->isVolatile(),
                              "unsupported AIR constant initializer load");
                auto found=layout.initializedGlobals.find(global);
                locals[load]=found==layout.initializedGlobals.end()?global->getInitializer():found->second;
            } else if (auto *store=dyn_cast<StoreInst>(&instruction)) {
                auto *global=dyn_cast<GlobalVariable>(store->getPointerOperand()->stripPointerCasts());
                auto *value=constantValue(store->getValueOperand(),locals);
                renderRequire(global && global->hasLocalLinkage() && !global->isConstant() && global->getAddressSpace()==2 && value &&
                              value->getType()==global->getValueType() && !store->isAtomic() && !store->isVolatile(),
                              "unsupported AIR constant initializer store");
                layout.initializedGlobals[global]=value;
            } else if (auto *call=dyn_cast<CallInst>(&instruction)) {
                auto *callee=call->getCalledFunction();
                renderRequire(callee && callee->isDeclaration() && call->arg_size()==1,
                              "unsupported AIR constant initializer call");
                if (callee->getName()=="air.is_function_constant_defined") {
                    auto *global=dyn_cast<GlobalVariable>(call->getArgOperand(0)->stripPointerCasts());
                    renderRequire(constants.contains(global) && call->getType()->isIntegerTy(1),
                                  "AIR function constant presence query does not match metadata");
                    locals[call]=ConstantInt::get(Type::getInt1Ty(*layout.context),defined && defined->contains(global));
                } else if (callee->getName()=="air.normalize_function_constant_predicate.i8") {
                    auto *value=dyn_cast_or_null<ConstantInt>(constantValue(call->getArgOperand(0),locals));
                    renderRequire(value && value->getType()->isIntegerTy(8) &&
                                  (value->isZero() || value->isOne()) && call->getType()->isIntegerTy(8),
                                  "unsupported AIR function constant predicate normalization");
                    locals[call]=value;
                } else reject("unsupported AIR function constant initializer intrinsic");
            } else if (auto *cast=dyn_cast<CastInst>(&instruction)) {
                auto *value=constantValue(cast->getOperand(0),locals);
                renderRequire(value && isa<ZExtInst>(cast),"unsupported AIR constant initializer cast");
                auto *folded=ConstantFoldCastOperand(cast->getOpcode(),value,cast->getType(),layout.module->getDataLayout());
                renderRequire(folded,"AIR function constant initializer cast is unresolved");
                locals[cast]=folded;
            } else renderRequire(isa<ReturnInst>(instruction),"unsupported AIR constant initializer instruction");
        }
    }
    for (auto &block:*layout.fn) for (auto it=block.begin();it!=block.end();) {
        auto *load=dyn_cast<LoadInst>(&*it++);
        if (!load || load->isAtomic() || load->isVolatile()) continue;
        auto *global=dyn_cast<GlobalVariable>(load->getPointerOperand()->stripPointerCasts());
        auto found=layout.initializedGlobals.find(global);
        if (found==layout.initializedGlobals.end() || isa<UndefValue>(found->second)) continue;
        renderRequire(load->getType()==found->second->getType(),"AIR initialized global load type mismatch");
        load->replaceAllUsesWith(found->second);
        load->eraseFromParent();
    }
    bool changed;
    do {
        changed=false;
        for (auto &block:*layout.fn) {
            for (auto it=block.begin();it!=block.end();) {
                auto &instruction=*it++;
                if (isInstructionTriviallyDead(&instruction)) {
                    instruction.eraseFromParent();
                    changed=true;
                    continue;
                }
                if (instruction.getType()->isVoidTy()) continue;
                SimplifyQuery query(layout.module->getDataLayout(),&instruction);
                query.CanUseUndef=false;
                if (auto *value=simplifyInstruction(&instruction,query)) {
                    instruction.replaceAllUsesWith(value);
                    instruction.eraseFromParent();
                    changed=true;
                }
            }
            changed|=ConstantFoldTerminator(&block,true);
        }
        changed|=removeUnreachableBlocks(*layout.fn);
    } while (changed);
    for (auto &block:*layout.fn) for (auto &instruction:block) {
        auto *load=dyn_cast<LoadInst>(&instruction);
        auto *global=load?dyn_cast<GlobalVariable>(load->getPointerOperand()->stripPointerCasts()):nullptr;
        auto found=layout.initializedGlobals.find(global);
        if (found!=layout.initializedGlobals.end() && isa<UndefValue>(found->second))
            throw Failure(MINE_AIR_INVALID,"required AIR function constant has no value");
    }
}

void readRenderModule(RenderLayout &layout,const mine_air_render_input &input) {
    layout.name=input.entry;
    SMDiagnostic error;
    layout.input=MemoryBuffer::getMemBufferCopy(StringRef(static_cast<const char *>(input.bytes),input.byte_count),"own-air-render");
    layout.module=parseIR(layout.input->getMemBufferRef(),error,*layout.context);
    if (!layout.module) {
        std::string text;
        raw_string_ostream stream(text);
        error.print("AIR graphics",stream);
        throw Failure(MINE_AIR_INVALID,stream.str());
    }
    layout.fn=layout.module->getFunction(layout.name);
    renderRequire(layout.fn && !layout.fn->isDeclaration(),"AIR graphics requires a defined entry");
    if (auto *options=layout.module->getNamedMetadata("air.compile_options"))
        for (auto *option:options->operands())
            layout.denormsDisabled|=renderTag(*option,"air.compile.denorms_disable");
}

void inlineRenderHelpers(Function &entry) {
    auto definedCallee = [](const CallBase *call) -> Function * {
        auto *function = call->getCalledFunction();
        return function && !function->isDeclaration() ? function : nullptr;
    };
    SmallVector<CallBase *, 8> pending;
    for (auto &block : entry)
        for (auto &instruction : block)
            if (auto *call = dyn_cast<CallInst>(&instruction); call && definedCallee(call))
                pending.push_back(call);

    // Expand direct helpers before buffer reflection so LLVM exposes the same
    // typed pointers whether the frontend inlines a helper or leaves a call.
    constexpr unsigned inlineBudget = 16384;
    unsigned budget = inlineBudget;
    while (!pending.empty()) {
        auto *call = pending.pop_back_val();
        auto *callee = definedCallee(call);
        renderRequire(callee != &entry && callee->hasLocalLinkage() && !call->isMustTailCall(),
                      "AIR graphics requires direct, local, non-tail-recursive helpers");
        const auto cost = callee->getInstructionCount();
        renderRequire(cost && cost <= budget, "AIR graphics helper expansion exceeds its instruction budget");
        budget -= cost;
        InlineFunctionInfo info;
        auto inlined = InlineFunction(*call, info, false, nullptr, false);
        if (!inlined.isSuccess())
            reject("cannot inline AIR graphics helper " + callee->getName().str() + ": " + inlined.getFailureReason());
        for (auto *nested : info.InlinedCallSites)
            if (isa<CallInst>(nested) && definedCallee(nested))
                pending.push_back(nested);
    }
    if (budget < inlineBudget) {
        // The AIR ABI can return a record with unused fields. Resolve
        // projections of inlined records before scalar SPIR-V lowering.
        for (auto &block : entry)
            for (auto &instruction : make_early_inc_range(block)) {
                auto *extract=dyn_cast<ExtractValueInst>(&instruction);
                if (!extract) continue;
                auto *field=FindInsertedValue(extract->getAggregateOperand(),extract->getIndices());
                if (!field) continue;
                if (isa<PoisonValue>(field)) field=UndefValue::get(extract->getType());
                extract->replaceAllUsesWith(field);
                extract->eraseFromParent();
            }
        // Unused chains of insertvalue from the inlined call ABI may have
        // no native shader type. Discard them after their uses were projected.
        SmallVector<WeakTrackingVH,16> dead;
        for (auto &block:entry) for (auto &instruction:block)
            if (isInstructionTriviallyDead(&instruction)) dead.emplace_back(&instruction);
        RecursivelyDeleteTriviallyDeadInstructions(dead);
    }
}

bool vertexElementAccess(const User *user, const Argument *buffer, const Argument *vertexId) {
    const auto *gep = dyn_cast<GetElementPtrInst>(user);
    if (!vertexId || !gep || gep->getPointerOperand() != buffer || !gep->getNumIndices()) return false;
    auto *index = gep->getOperand(1);
    if (auto *extension = dyn_cast<ZExtInst>(index))
        return extension->getType()->isIntegerTy(64) && extension->getOperand(0) == vertexId;
    return index == vertexId;
}

void readVertexStorage(const RenderLayout &layout, const Argument &arg, RenderIO &io) {
    for (const auto *user : arg.users()) {
        renderRequire(vertexElementAccess(user, &arg, layout.vertexId),
                      "AIR vertex buffer escapes its vertex_id access");
        const auto *gep = cast<GetElementPtrInst>(user);
        auto *element = gep->getSourceElementType();
        renderRequire(gep->isInBounds() && (!io.vertexElement || io.vertexElement == element),
                      "AIR vertex buffer requires one in-bounds element layout");
        io.vertexElement = element;
        if (auto *record = dyn_cast<StructType>(element)) {
            renderRequire(!record->isOpaque() && record->getNumElements() && record->getNumElements() <= 16 &&
                          gep->getNumIndices() == 2,
                          "AIR vertex buffer requires one flat record field");
            const auto *field = dyn_cast<ConstantInt>(gep->getOperand(2));
            renderRequire(field && field->getValue().ult(record->getNumElements()),
                          "AIR vertex record field index is invalid");
        } else {
            renderRequire(gep->getNumIndices() == 1, "AIR vertex array requires an element load");
        }
    }
    const auto &data = layout.module->getDataLayout();
    auto *element = io.vertexElement;
    auto alignment = [](Type *type) {
        const unsigned lanes = floatLanes(type);
        return lanes >= 3 ? 16u : lanes * 4;
    };
    const auto stride = data.getTypeAllocSize(element);
    renderRequire(!stride.isScalable() && stride.getFixedValue() == io.size && io.size <= 2048,
                  "AIR vertex metadata and LLVM element strides differ");
    if (auto *record = dyn_cast<StructType>(element)) {
        const auto *fields = data.getStructLayout(record);
        for (unsigned i = 0; i < record->getNumElements(); ++i) {
            auto *member = record->getElementType(i);
            const unsigned align = alignment(member);
            renderRequire(fields->getElementOffset(i) % align == 0 && io.size % align == 0 &&
                          fields->getElementOffset(i) + 4 * floatLanes(member) <= io.size,
                          "AIR vertex record field cannot use Vulkan storage layout");
        }
    } else {
        renderRequire(io.size % alignment(element) == 0,
                      "AIR vertex array stride violates Vulkan storage alignment");
    }
}

/* A structured constant buffer exposes its field record through the typed
 * GEPs that read it. Optimized AIR folds member access into single GEPs from
 * the argument; chains rooted at this argument share the same record. */
StructType *renderUniformRecord(const Argument &arg, unsigned size) {
    StructType *record=nullptr;
    const auto &data=arg.getParent()->getDataLayout();
    for (const User *user:arg.users()) {
        auto *gep=dyn_cast<GetElementPtrInst>(user);
        if (!gep || gep->getPointerOperand()->stripPointerCasts()!=&arg) continue;
        auto *source=dyn_cast<StructType>(gep->getSourceElementType());
        if (source && data.getTypeAllocSize(source) == size) record=source;
    }
    return record;
}

RenderLayout parseRender(const mine_air_render_input &input,bool vertex) {
    RenderLayout layout;
    layout.vertex=vertex;
    readRenderModule(layout,input);
    std::string verify;
    raw_string_ostream stream(verify);
    if (verifyModule(*layout.module,&stream)) throw Failure(MINE_AIR_INVALID,"LLVM verifier: "+stream.str());
    renderRequire(layout.module->getDataLayout().isLittleEndian(),"AIR graphics requires little-endian data layout");
    inlineRenderHelpers(*layout.fn);
    initializeRenderConstants(layout);
    const auto &entry=renderEntry(*layout.module,*layout.fn,vertex);
    const auto *result=node(entry.getOperand(1)),*args=node(entry.getOperand(2));
    renderRequire(args->getNumOperands()==layout.fn->arg_size(),"AIR graphics argument metadata count differs from LLVM");
    layout.inputs.resize(layout.fn->arg_size());
    std::set<unsigned> visited,attributeLocations;
    std::set<std::pair<unsigned,unsigned>> bindings;
    // Resolve vertex_id before interpreting buffers because argument metadata
    // may list a buffer first.
    if (vertex) for (const auto &value : args->operands()) {
        const auto &md = *node(value);
        if (md.getNumOperands() < 2 || mdstr(md.getOperand(1)) != "air.vertex_id") continue;
        const auto index = number(md.getOperand(0), "vertex_id argument");
        renderRequire(!layout.vertexId && index < layout.fn->arg_size() &&
                      layout.fn->getArg(index)->getType()->isIntegerTy(32) && renderTag(md, "uint"),
                      "unsupported AIR vertex_id type");
        layout.vertexId = layout.fn->getArg(index);
    }
    for (const auto &value:args->operands()) {
        const auto &md=*node(value);
        renderRequire(md.getNumOperands()>=2,"short AIR graphics argument metadata");
        auto index=number(md.getOperand(0),"graphics argument");
        renderRequire(index<layout.inputs.size() && visited.insert(index).second,"invalid or duplicate AIR graphics argument index");
        auto *arg=layout.fn->getArg(index);
        auto type=arg->getType();
        auto kind=mdstr(md.getOperand(1));
        auto &io=layout.inputs[index];
        io.type=type;
        bool absent=false;
        if (kind=="air.function_constant") {
            renderRequire(md.getNumOperands()>=4,"short AIR conditional argument metadata");
            auto *predicate=node(md.getOperand(2));
            auto *value=predicate->getNumOperands()?dyn_cast<ValueAsMetadata>(predicate->getOperand(0)):nullptr;
            auto *global=value?dyn_cast<GlobalVariable>(value->getValue()):nullptr;
            auto found=layout.initializedGlobals.find(global);
            auto *state=found==layout.initializedGlobals.end()?nullptr:dyn_cast<ConstantInt>(found->second);
            renderRequire(state && (state->isZero() || state->isOne()),"AIR conditional resource predicate is unresolved");
            absent=state->isZero();
            kind=mdstr(md.getOperand(3));
        }
        if (absent || renderTag(md,"air.arg_unused")) {
            renderRequire(arg->use_empty(),"AIR unused graphics argument has an LLVM use");
            io.kind=RenderUnused;
        } else if (kind=="air.vertex_id" && vertex) {
            io.kind=RenderVertexId;
        } else if (kind=="air.vertex_input" && vertex) {
            io.kind=MINE_MSL_INPUT;
            io.location=renderSlot(md,31);
            floatLanes(type);
            renderRequire(attributeLocations.insert(io.location).second,"duplicate AIR vertex attribute");
        } else if (kind=="air.position" && !vertex) {
            renderRequire(floatLanes(type)==4,"AIR fragment position requires float4");
            io.kind=RenderFragmentPosition;
        } else if (kind=="air.point_coord" && !vertex) {
            renderRequire(floatLanes(type)==2,"AIR fragment point coordinate requires float2");
            io.kind=RenderPointCoord;
        } else if (kind=="air.buffer") {
            const auto size=renderProperty(md,"air.buffer_size");
            const auto declared=renderProperty(md,"air.arg_type_size");
            const auto metadataSpace=renderProperty(md,"air.address_space");
            const auto space=type->isPointerTy()?type->getPointerAddressSpace():0;
            const bool readWrite=renderTag(md,"air.read_write");
            const bool read=readWrite || renderTag(md,"air.read");
            const bool write=readWrite || renderTag(md,"air.write");
            renderRequire((space==1 || space==2) && (!metadataSpace || *metadataSpace==space) &&
                          (read || write) && declared && *declared,
                          "AIR graphics buffer address space, access or size is invalid");
            io.location=renderSlot(md,31);
            io.size=*declared;
            renderRequire(bindings.emplace(MINE_MSL_BUFFER,io.location).second,
                          "duplicate AIR graphics buffer binding");
            if (space==1) {
                io.kind=MINE_MSL_DEVICE_STORAGE_BUFFER;
                io.size=std::max(*declared,size.value_or(0));
                io.deviceAccess=(read?MINE_AIR_READ:0) | (write?MINE_AIR_WRITE:0);
                reflectRenderArgument(io,md,*arg);
                continue;
            }
            // AIR declares constant-buffer access. LLVM's readonly parameter
            // attribute is optional, for example when passing a matrix to a helper.
            renderRequire(read && !write && !arg->hasAttribute(Attribute::WriteOnly) && (!size || size==declared),
                          "AIR graphics constant buffer metadata mismatch");
            const bool pulling = vertex && llvm::any_of(arg->users(), [&](const User *user) {
                return vertexElementAccess(user, arg, layout.vertexId);
            });
            if (pulling) {
                io.kind=RenderVertexBuffer;
                readVertexStorage(layout, *arg, io);
            } else {
                io.uniform=renderUniformKind(md);
                if (io.uniform==UniformKind::None) {
                    io.record=renderUniformRecord(*arg,io.size);
                    renderRequire(io.record && io.size && io.size<=65536,
                                  "AIR graphics structured uniform differs from its declared record");
                }
                io.kind=MINE_MSL_BUFFER;
            }
        } else if (kind=="air.texture") {
            renderRequire(type->isPointerTy() && type->getPointerAddressSpace()==1 &&
                          renderTag(md,"air.sample") &&
                          (renderTag(md,"texture2d<float, sample>")||renderTag(md,"texture2d<float,sample>") ||
                           renderTag(md,"texture2d<half, sample>")||renderTag(md,"texture2d<half,sample>")),
                          "AIR graphics texture requires sampled float/half2D");
            io.kind=MINE_MSL_SAMPLED_IMAGE_2D;
            io.location=renderSlot(md,128);
            renderRequire(bindings.emplace(io.kind,io.location).second,"duplicate AIR texture binding");
        } else if (kind=="air.sampler") {
            renderRequire(type->isPointerTy() && type->getPointerAddressSpace()==2 &&
                          renderTag(md,"sampler"),"AIR graphics sampler requires AS2 sampler");
            io.kind=MINE_MSL_SAMPLER;
            io.location=renderSlot(md,16);
            renderRequire(bindings.emplace(io.kind,io.location).second,"duplicate AIR sampler binding");
        } else if (kind=="air.fragment_input" && !vertex) {
            renderRequire(md.getNumOperands()>=3 && renderTag(md,"air.center") && renderTag(md,"air.perspective"),
                          "AIR graphics currently supports perspective center interpolation");
            io.semantic=mdstr(md.getOperand(2));
            renderRequire(!io.semantic.empty(),"AIR varying has no semantic key");
            floatLanes(type);
            io.kind=MINE_MSL_INPUT;
        } else {
            reject("unsupported AIR graphics argument: "+kind);
        }
        reflectRenderArgument(io,md,*arg);
    }
    auto *ret=layout.fn->getReturnType();
    auto *retStruct=dyn_cast<StructType>(ret);
    renderRequire(result->getNumOperands()==(retStruct?retStruct->getNumElements():1),"AIR graphics result metadata count differs from LLVM");
    unsigned pos=0,varying=0,pointSize=0;
    std::set<std::string> semantics;
    for (const auto &value:result->operands()) {
        const auto &md=*node(value);
        renderRequire(md.getNumOperands(),"empty AIR graphics result metadata");
        auto kind=mdstr(md.getOperand(0));
        RenderIO out;
        out.type=retStruct?retStruct->getElementType(layout.outputs.size()):ret;
        unsigned lanes=outputLanes(out.type);
        if (kind=="air.position" && vertex) {
            renderRequire(!pos++ && lanes==4,"AIR vertex requires one float4 clip position");
            out.kind=MINE_MSL_POSITION;
        } else if (kind=="air.vertex_output" && vertex) {
            renderRequire(md.getNumOperands()>=2,"AIR vertex varying has no semantic key");
            out.semantic=mdstr(md.getOperand(1));
            renderRequire(!out.semantic.empty() && semantics.insert(out.semantic).second && varying<16,"invalid or duplicate AIR varying semantic");
            out.kind=MINE_MSL_OUTPUT;
            out.location=varying++;
        } else if (kind=="air.point_size" && vertex) {
            renderRequire(!pointSize++ && out.type->isFloatTy(),"AIR vertex point size requires one float output");
            out.kind=MINE_MSL_POINT_SIZE;
        } else if (kind=="air.render_target" && !vertex) {
            renderRequire(md.getNumOperands()>=3 && number(md.getOperand(1),"color index")==0 &&
                          number(md.getOperand(2),"color source")==0 && lanes==4 && layout.outputs.empty(),
                          "AIR graphics admits one float4 color target at index 0");
            out.kind=MINE_MSL_OUTPUT;
        } else reject("unsupported AIR graphics result: "+kind);
        layout.outputs.push_back(std::move(out));
    }
    if (vertex) renderRequire(pos==1,"AIR vertex requires clip position");
    else renderRequire(layout.outputs.size()==1,"AIR fragment has no color output");
    return layout;
}

struct FakeMerge {
    uint32_t label{},target{};
    std::map<const PHINode *,std::vector<std::pair<uint32_t,uint32_t>>> incoming; /* per join phi */
    std::vector<std::vector<uint32_t>> phis; /* threaded OpPhi operand lists */
};

class RenderLower {
    struct BufferAddress {
        int64_t constant=0;
        uint32_t dynamic=0; // Word units if every stride is word-aligned, bytes otherwise.
        uint32_t varyingBits=0; // Union of dynamic strides, for known low address bits.
    };
    struct ByteBuffer {
        uint32_t id,space,wordBias=0;
    };
    const RenderLayout &layout;
    Words w;
    RenderCode result;
    std::map<std::pair<uint32_t,uint32_t>,uint32_t> pointers,constants;
    std::map<unsigned,uint32_t> vectors,boolVectors,integerVectors,signedVectors,halfVectors;
    std::unordered_map<const Value *,uint32_t> values;
    std::unordered_map<const BasicBlock *,uint32_t> labels,merges,loopMerges;
    std::map<const BasicBlock *,const BasicBlock *> naturalMerges; /* selection header -> postdominating join */
    std::map<const BasicBlock *,std::vector<const BasicBlock *>> mergeClaimants; /* join -> headers, outer first */
    std::vector<const BasicBlock *> processedHeaders;
    std::deque<FakeMerge> fakeMerges; /* synthetic joins chaining nested selections outward */
    std::map<uint32_t,FakeMerge *> fakeByLabel;
    DominatorTree *dominators{};
    std::map<UniformKind,uint32_t> uniformBlocks;
    std::map<uint32_t,uint32_t> wordBlocks;
    std::array<uint32_t,2> deviceWordBlocks{};
    uint32_t deviceOffsetsVar{};
    std::map<Type *,uint32_t> vertexElementTypes;
    std::map<Type *,uint32_t> localTypes;
    std::unordered_map<const Value *,Type *> localPointees;
    std::map<uint64_t,std::pair<uint32_t,bool>> constexprSamplers;
    std::map<uint32_t,uint32_t> undefValues;
    std::unordered_map<const Argument *,uint32_t> bufferVars;
    std::unordered_map<const Argument *,uint32_t> deviceOffsets;
    std::unordered_map<const Argument *,size_t> deviceResources;
    std::map<unsigned,uint32_t> maskedStoreFunctions;
    std::unordered_map<const AtomicCmpXchgInst *,std::pair<uint32_t,uint32_t>> compareExchangeResults;
    std::unordered_map<const Value *,BufferAddress> bufferAddresses;
    std::unordered_map<const Argument *,uint32_t> vertexStores;
    std::vector<uint32_t> interfaces,outputVars;
    uint32_t tVoid=w.id(),tFloat=w.id(),tInt=w.id(),tUint=w.id(),tFunction=w.id(),fn=w.id();
    uint32_t tBool{},tHalf{},tImage{},tSampler{},tSampled{},glsl{};
    // Share the existing bit-exact AIR sample-to-half boundary with compute.
    const uint32_t tF32=tFloat,tU32=tUint;
    std::vector<uint32_t> integerHalfBody;
    uint32_t vertexBuiltin{},defaultPointSize{},helperInvocation{};
    bool variablePointSize=false;
    bool usesImageQuery=false;
    static constexpr uint32_t storage=uint32_t(spv::StorageClass::StorageBuffer);
    static constexpr uint32_t uniform=uint32_t(spv::StorageClass::Uniform);
    static constexpr uint32_t opaque=uint32_t(spv::StorageClass::UniformConstant);
    static constexpr uint32_t local=uint32_t(spv::StorageClass::Function);

    uint32_t halfType() {
        if (tHalf) return tHalf;
        tHalf=w.id();
        Words::op(w.types,spv::Op::OpTypeFloat,{tHalf,16});
        for (auto capability:{spv::Capability::Float16,spv::Capability::DenormPreserve,
                              spv::Capability::SignedZeroInfNanPreserve,spv::Capability::RoundingModeRTE})
            Words::op(w.cap,spv::Op::OpCapability,{uint32_t(capability)});
        Words::op(w.extensions,spv::Op::OpExtension,Words::string("SPV_KHR_float_controls"));
        for (uint32_t width:{16u,32u})
            for (auto mode:{spv::ExecutionMode::DenormPreserve,spv::ExecutionMode::SignedZeroInfNanPreserve,
                            spv::ExecutionMode::RoundingModeRTE}) {
                if (width==32 && mode==spv::ExecutionMode::DenormPreserve && layout.denormsDisabled) continue;
                Words::op(w.entry,spv::Op::OpExecutionMode,{fn,uint32_t(mode),width});
            }
        type(Type::getInt1Ty(*layout.context));
        return tHalf;
    }
    uint32_t type(Type *llvm) {
        if (llvm->isIntegerTy(1)) {
            if (!tBool) {
                tBool=w.id();
                Words::op(w.types,spv::Op::OpTypeBool,{tBool});
            }
            return tBool;
        }
        if (llvm->isIntegerTy(8) || llvm->isIntegerTy(16) || llvm->isIntegerTy(32)) return tUint;
        if (llvm->getScalarType()->isHalfTy()) {
            auto scalar=halfType(),lanes=renderLanes(llvm);
            if (lanes==1) return scalar;
            auto &id=halfVectors[lanes];
            if (!id) {
                id=w.id();
                Words::op(w.types,spv::Op::OpTypeVector,{id,scalar,lanes});
            }
            return id;
        }
        if (auto *vector=dyn_cast<FixedVectorType>(llvm);vector && vector->getElementType()->isIntegerTy(32)) {
            auto lanes=renderLanes(llvm);
            auto &id=integerVectors[lanes];
            if (!id) {
                id=w.id();
                Words::op(w.types,spv::Op::OpTypeVector,{id,tUint,lanes});
            }
            return id;
        }
        auto n=floatLanes(llvm);
        if (n==1) return tFloat;
        if (auto it=vectors.find(n);it!=vectors.end()) return it->second;
        uint32_t id=w.id();
        Words::op(w.types,spv::Op::OpTypeVector,{id,tFloat,n});
        return vectors.emplace(n,id).first->second;
    }
    uint32_t pointer(uint32_t space,uint32_t element) {
        auto key=std::make_pair(space,element);
        if (auto it=pointers.find(key);it!=pointers.end()) return it->second;
        uint32_t id=w.id();
        Words::op(w.types,spv::Op::OpTypePointer,{id,space,element});
        return pointers.emplace(key,id).first->second;
    }
    uint32_t localType(Type *llvm) {
        if(auto found=localTypes.find(llvm);found!=localTypes.end())return found->second;
        uint32_t id;
        if(auto *array=dyn_cast<ArrayType>(llvm)) {
            renderRequire(array->getNumElements()&&array->getNumElements()<=128,
                "AIR graphics local array length is unsupported");
            id=w.id();
            Words::op(w.types,spv::Op::OpTypeArray,{id,localType(array->getElementType()),
                literal(tUint,uint32_t(array->getNumElements()))});
        } else if(auto *record=dyn_cast<StructType>(llvm)) {
            renderRequire(!record->isOpaque()&&record->getNumElements()&&record->getNumElements()<=16,
                "AIR graphics local structure is unsupported");
            id=w.id();
            std::vector<uint32_t> fields{id};
            for(auto *field:record->elements())fields.push_back(localType(field));
            Words::op(w.types,spv::Op::OpTypeStruct,fields);
        } else return type(llvm);
        return localTypes.emplace(llvm,id).first->second;
    }
    uint32_t literal(uint32_t element,uint32_t bits) {
        auto key=std::make_pair(element,bits);
        if (auto it=constants.find(key);it!=constants.end()) return it->second;
        uint32_t id=w.id();
        if (element==tBool)
            Words::op(w.types,bits?spv::Op::OpConstantTrue:spv::Op::OpConstantFalse,{element,id});
        else
            Words::op(w.types,spv::Op::OpConstant,{element,id,bits});
        return constants.emplace(key,id).first->second;
    }
    uint32_t constant(uint32_t element,uint32_t bits) { return literal(element,bits); }
    #include "air_sample_half.inc"
    uint32_t variable(uint32_t space,uint32_t element,bool interface) {
        uint32_t id=w.id();
        Words::op(w.globals,spv::Op::OpVariable,{pointer(space,element),id,space});
        if (interface) interfaces.push_back(id);
        return id;
    }
    void decorate(uint32_t id,spv::Decoration key,uint32_t value) {
        Words::op(w.annotations,spv::Op::OpDecorate,{id,uint32_t(key),value});
    }
    uint32_t value(const Value *llvm) {
        if (auto it=values.find(llvm);it!=values.end()) return it->second;
        if (isa<UndefValue>(llvm) && !isa<PoisonValue>(llvm)) {
            auto element=type(llvm->getType());
            auto &id=undefValues[element];
            if (!id) {
                id=w.id();
                Words::op(w.types,spv::Op::OpUndef,{element,id});
            }
            return id;
        }
        if (auto *integer=dyn_cast<ConstantInt>(llvm)) {
            renderRequire(integer->getBitWidth()==1 || integer->getBitWidth()==8 ||
                          integer->getBitWidth()==16 || integer->getBitWidth()==32,
                          "invalid graphics integer constant");
            return literal(type(integer->getType()),uint32_t(integer->getZExtValue()));
        }
        if (auto *c=dyn_cast<Constant>(llvm);c && c->getType()->isVectorTy()) {
            unsigned width=renderLanes(c->getType());
            uint32_t id=w.id();
            SmallVector<uint32_t,6> operands{type(c->getType()),id};
            for (unsigned lane=0;lane<width;lane++) {
                auto *element=c->getAggregateElement(lane);
                renderRequire(element,"invalid graphics vector constant");
                if (isa<UndefValue>(element)) {
                    std::set<std::pair<const Value *,unsigned>> seen;
                    renderRequire(!observedLane(c,lane,seen),"observable AIR graphics poison constant lane");
                    element=Constant::getNullValue(element->getType());
                }
                operands.push_back(value(element));
            }
            Words::op(w.types,spv::Op::OpConstantComposite,
                      std::span<const uint32_t>(operands.data(),operands.size()));
            values.emplace(c,id);
            return id;
        }
        if (auto *floating=dyn_cast<ConstantFP>(llvm)) {
            renderRequire(llvm->getType()->isFloatTy() || llvm->getType()->isHalfTy(),"unsupported AIR graphics floating constant");
            return literal(type(llvm->getType()),static_cast<uint32_t>(floating->getValueAPF().bitcastToAPInt().getZExtValue()));
        }
        reject("unsupported AIR graphics SSA value");
        return 0;
    }
    static unsigned columns(UniformKind kind) {
        return kind==UniformKind::Matrix2x4?2:kind==UniformKind::Matrix3?3:kind==UniformKind::Matrix4?4:0;
    }
    Type *uniformElement(const Argument *arg,UniformKind kind) {
        auto &context=arg->getContext();
        bool integer=kind>=UniformKind::Integer && kind<=UniformKind::Integer4;
        auto *scalar=integer?Type::getInt32Ty(context):Type::getFloatTy(context);
        if (kind==UniformKind::Integer || kind==UniformKind::Float) return scalar;
        auto lanes=kind==UniformKind::Integer2 || kind==UniformKind::Float2?2:
                   kind==UniformKind::Integer3 || kind==UniformKind::Float3?3:4;
        return FixedVectorType::get(scalar,lanes);
    }
    uint32_t vertexElementType(Type *llvm) {
        if (auto *record=dyn_cast<StructType>(llvm)) {
            auto &id=vertexElementTypes[record];
            if (id) return id;
            id=w.id();
            const auto *fields=layout.module->getDataLayout().getStructLayout(record);
            std::vector<uint32_t> members{id};
            for (unsigned field=0;field<record->getNumElements();++field) {
                members.push_back(type(record->getElementType(field)));
                auto offset=fields->getElementOffset(field).getFixedValue();
                Words::op(w.annotations,spv::Op::OpMemberDecorate,
                          {id,field,uint32_t(spv::Decoration::Offset),uint32_t(offset)});
            }
            Words::op(w.types,spv::Op::OpTypeStruct,members);
            return id;
        }
        return type(llvm);
    }
    void bindBuffer(const Argument *arg,const RenderIO &io) {
        const bool device=io.kind==MINE_MSL_DEVICE_STORAGE_BUFFER;
        const uint32_t set=layout.vertex?0:1;
        uint32_t block;
        if (device) {
            const bool writable=(io.deviceAccess&MINE_AIR_WRITE)!=0;
            auto &cached=deviceWordBlocks[writable];
            if (!cached) {
                auto array=w.id();
                Words::op(w.types,spv::Op::OpTypeRuntimeArray,{array,tUint});
                decorate(array,spv::Decoration::ArrayStride,4);
                cached=bufferBlock(array,!writable);
            }
            block=cached;
        } else if (io.record) {
            // Bind the original Metal bytes as std140 uvec4 groups. Each GEP
            // supplies byte offsets, so packed fields and padding need no repack.
            const uint32_t groups=(io.size+15)/16;
            auto &cached=wordBlocks[groups];
            if (!cached) {
                const auto words=type(FixedVectorType::get(Type::getInt32Ty(arg->getContext()),4));
                auto array=w.id();
                Words::op(w.types,spv::Op::OpTypeArray,{array,words,literal(tUint,groups)});
                decorate(array,spv::Decoration::ArrayStride,16);
                cached=bufferBlock(array);
            }
            block=cached;
        } else {
            auto &cached=uniformBlocks[io.uniform];
            if (!cached) {
                auto element=type(uniformElement(arg,io.uniform));
                if (auto count=columns(io.uniform)) {
                    auto array=w.id();
                    Words::op(w.types,spv::Op::OpTypeArray,{array,element,literal(tUint,count)});
                    decorate(array,spv::Decoration::ArrayStride,16);
                    element=array;
                }
                cached=bufferBlock(element);
            }
            block=cached;
        }
        auto var=variable(device?storage:uniform,block,false);
        decorate(var,spv::Decoration::DescriptorSet,set);
        decorate(var,spv::Decoration::Binding,io.location);
        bufferVars.emplace(arg,var);
        if (device) {
            deviceOffsets.emplace(arg,deviceBindingOffset(io));
            deviceResources.emplace(arg,result.resources.size());
        }
        uint32_t flags=0;
        if (device) {
            if (io.argument.alignment>=4) flags|=MINE_MSL_DEVICE_WORD_ALIGNED;
        } else if (io.record && (io.size%4)) flags|=MINE_MSL_BUFFER_WORD_RANGE;
        result.resources.push_back({io.kind,io.location,0,0,0,io.size,set,flags});
    }
    uint32_t bufferBlock(uint32_t element,bool nonWritable=false,uint32_t offset=0) {
        const auto block=w.id();
        Words::op(w.types,spv::Op::OpTypeStruct,{block,element});
        Words::op(w.annotations,spv::Op::OpDecorate,{block,uint32_t(spv::Decoration::Block)});
        Words::op(w.annotations,spv::Op::OpMemberDecorate,{block,0,uint32_t(spv::Decoration::Offset),offset});
        if (nonWritable)
            Words::op(w.annotations,spv::Op::OpMemberDecorate,{block,0,uint32_t(spv::Decoration::NonWritable)});
        return block;
    }
    uint32_t deviceBindingOffset(const RenderIO &io) {
        constexpr auto push=uint32_t(spv::StorageClass::PushConstant);
        if (!deviceOffsetsVar) {
            auto array=w.id();
            Words::op(w.types,spv::Op::OpTypeArray,{array,tUint,literal(tUint,MINE_MSL_DEVICE_OFFSET_WORDS)});
            decorate(array,spv::Decoration::ArrayStride,4);
            const uint32_t begin=layout.vertex?0:4*MINE_MSL_DEVICE_OFFSET_WORDS;
            deviceOffsetsVar=variable(push,bufferBlock(array,false,begin),false);
        }
        const auto ptr=emitValue(spv::Op::OpAccessChain,pointer(push,tUint),
            {deviceOffsetsVar,literal(tUint,0),literal(tUint,io.location/4)});
        const auto packed=emitValue(spv::Op::OpLoad,tUint,{ptr});
        const auto skip=io.argument.alignment>=4 ? 2u : 0u;
        return emitValue(spv::Op::OpBitFieldUExtract,tUint,
            {packed,literal(tUint,(io.location%4)*8+skip),literal(tUint,8-skip)});
    }
    void bindSampled(const Argument *arg,const RenderIO &io) {
        bool sampler=io.kind==MINE_MSL_SAMPLER;
        uint32_t &element=sampler?tSampler:tImage;
        if (!element) {
            element=w.id();
            if (sampler) Words::op(w.types,spv::Op::OpTypeSampler,{element});
            else Words::op(w.types,spv::Op::OpTypeImage,
                           {element,tFloat,uint32_t(spv::Dim::Dim2D),0,0,0,1,uint32_t(spv::ImageFormat::Unknown)});
        }
        auto var=variable(opaque,element,false);
        const uint32_t set = layout.vertex ? 0 : 1;
        const uint32_t binding = sampler
            ? (layout.vertex ? MINE_MSL_VERTEX_SAMPLER_BASE : MINE_MSL_FRAGMENT_SAMPLER_BASE)
            : (layout.vertex ? MINE_MSL_VERTEX_TEXTURE_BASE : MINE_MSL_FRAGMENT_TEXTURE_BASE);
        decorate(var,spv::Decoration::DescriptorSet,set);
        decorate(var,spv::Decoration::Binding,binding+io.location);
        auto id=w.id();
        Words::op(w.functions,spv::Op::OpLoad,{element,id,var});
        values.emplace(arg,id);
        result.resources.push_back({io.kind,io.location,0,0,0,0,set,0});
    }
    uint32_t constexprSampler(const Value *source,bool &pixelCoordinates) {
        auto state=samplerState(*layout.fn,source);
        renderRequire(state.has_value(),"AIR graphics constexpr sampler state is unavailable");
        auto entry=constexprSamplers.find(*state);
        if(entry==constexprSamplers.end()) {
            auto slot=uint32_t(constexprSamplers.size());
            const uint32_t set = layout.vertex ? 0 : 1;
            const uint32_t base = layout.vertex ? MINE_MSL_VERTEX_CONSTEXPR_SAMPLER_BASE
                                                : MINE_MSL_FRAGMENT_CONSTEXPR_SAMPLER_BASE;
            auto info=decodeSampler(*state,set,base+slot);
            renderRequire(info&&slot<16,"AIR graphics constexpr sampler options are unsupported");
            if(!tSampler){tSampler=w.id();Words::op(w.types,spv::Op::OpTypeSampler,{tSampler});}
            auto variableId=variable(opaque,tSampler,false);
            decorate(variableId,spv::Decoration::DescriptorSet,info->descriptor_set);
            decorate(variableId,spv::Decoration::Binding,info->binding);
            result.resources.push_back({MINE_MSL_CONSTEXPR_SAMPLER,slot,info->mag_filter,info->min_filter,
                info->address_s|(info->address_t<<8)|(info->address_r<<16),info->pixel_coordinates,set,0});
            entry=constexprSamplers.emplace(*state,std::pair{variableId,bool(info->pixel_coordinates)}).first;
        }
        auto loaded=w.id();
        pixelCoordinates=entry->second.second;
        Words::op(w.functions,spv::Op::OpLoad,{tSampler,loaded,entry->second.first});
        return loaded;
    }
    void accessBuffer(GetElementPtrInst &gep,const Argument *arg) {
        auto &io=layout.inputs[arg->getArgNo()];
        if (!io.usesByteOffsets()) {
            auto *record=dyn_cast<StructType>(gep.getSourceElementType());
            auto *array=record && record->getNumElements()==1 ? dyn_cast<ArrayType>(record->getElementType(0)) : nullptr;
            auto *column=array ? dyn_cast<FixedVectorType>(array->getElementType()) : nullptr;
            unsigned count=columns(io.uniform);
            renderRequire(count && gep.getNumIndices()==3 && gep.isInBounds() &&
                          column && column->getNumElements()==(io.uniform==UniformKind::Matrix3?3u:4u) &&
                          column->getElementType()->isFloatTy() &&
                          array->getNumElements()==count && gep.getResultElementType()==column &&
                          layout.module->getDataLayout().getTypeAllocSize(record).getFixedValue()==io.size,
                          "AIR graphics matrix layout does not match its declared constant buffer");
            auto *outer=dyn_cast<ConstantInt>(gep.getOperand(1));
            auto *field=dyn_cast<ConstantInt>(gep.getOperand(2));
            auto *index=dyn_cast<ConstantInt>(gep.getOperand(3));
            renderRequire(outer && outer->isZero() && field && field->isZero() &&
                          index && index->getValue().ult(count),"AIR graphics requires a fixed matrix column");
            auto id=w.id();
            Words::op(w.functions,spv::Op::OpAccessChain,{pointer(uniform,type(uniformElement(arg,io.uniform))),id,
                      bufferVars.at(arg),literal(tUint,0),literal(tUint,uint32_t(index->getZExtValue()))});
            values[&gep]=id;
            return;
        }
        renderRequire(gep.isInBounds(),"AIR graphics byte-addressed buffer requires an in-bounds GEP");
        const auto &data=layout.module->getDataLayout();
        const auto width=data.getIndexSizeInBits(gep.getPointerAddressSpace());
        SmallMapVector<Value *, APInt, 4> terms;
        APInt offset(width, 0);
        renderRequire(gep.collectOffset(data,width,terms,offset) && offset.isSignedIntN(32),
                      "AIR graphics buffer pointer offset is unsupported");
        auto address=bufferAddress(gep.getPointerOperand(),arg);
        address.constant+=offset.getSExtValue();
        auto strides=address.varyingBits;
        for (const auto &term:terms) {
            renderRequire(term.second.isSignedIntN(32),"AIR graphics buffer index stride is unsupported");
            strides|=uint32_t(term.second.getSExtValue());
        }
        const bool wordIndices=(strides&3)==0;
        if (address.dynamic && !(address.varyingBits&3) && !wordIndices)
            address.dynamic=unsignedOp(spv::Op::OpShiftLeftLogical,address.dynamic,literal(tUint,2));
        address.varyingBits=strides;
        for (const auto &[term,multiplier]:terms) {
            const auto *index=extendedBufferIndex(term);
            if (!index) index=term;
            renderRequire(index->getType()->isIntegerTy(32),"AIR graphics buffer index requires i32");
            const auto bytes=multiplier.getSExtValue();
            const auto stride=uint32_t(wordIndices ? bytes/4 : bytes);
            if (!stride) continue;
            auto scaled=value(index);
            if (stride!=1) scaled=unsignedOp(spv::Op::OpIMul,scaled,literal(tUint,stride));
            address.dynamic=address.dynamic ? unsignedOp(spv::Op::OpIAdd,address.dynamic,scaled) : scaled;
        }
        bufferAddresses.emplace(&gep,address);
    }
    BufferAddress bufferAddress(const Value *source,const Argument *arg) const {
        // Opaque pointers and all-zero GEP simplification can expose the same
        // address with several LLVM pointee types; preserve the byte address.
        while (auto *cast=dyn_cast<BitCastOperator>(source)) source=cast->getOperand(0);
        if (source==arg) return {};
        auto found=bufferAddresses.find(source);
        renderRequire(found!=bufferAddresses.end(),"AIR graphics byte-addressed buffer base is unavailable");
        return found->second;
    }
    uint32_t emitValue(spv::Op op,uint32_t resultType,std::initializer_list<uint32_t> input) {
        auto id=w.id();
        SmallVector<uint32_t, 7> operands{resultType,id};
        operands.append(input.begin(),input.end());
        Words::op(w.functions,op,std::span(operands.data(),operands.size()));
        return id;
    }
    uint32_t unsignedOp(spv::Op op,uint32_t left,uint32_t right) {
        return emitValue(op,tUint,{left,right});
    }
    static unsigned narrowWidth(Type *type) {
        return type->isIntegerTy(8) ? 8 : type->isIntegerTy(16) ? 16 : 0;
    }
    uint32_t signExtend(uint32_t bits,unsigned width) {
        return emitValue(spv::Op::OpBitFieldSExtract,tUint,{bits,literal(tUint,0),literal(tUint,width)});
    }
    uint32_t maskNarrow(uint32_t bits,unsigned width) {
        return unsignedOp(spv::Op::OpBitwiseAnd,bits,literal(tUint,(1u<<width)-1));
    }
    uint32_t unalignedByteOffset(const BufferAddress &address) {
        return address.constant ? unsignedOp(spv::Op::OpIAdd,address.dynamic,literal(tUint,uint32_t(address.constant)))
                                : address.dynamic;
    }
    uint32_t wordOffset(const BufferAddress &address) {
        const auto constant=uint32_t(address.constant>>2);
        if (!address.dynamic) return constant;
        if (address.varyingBits&3)
            return unsignedOp(spv::Op::OpShiftRightLogical,unalignedByteOffset(address),literal(tUint,2));
        return constant ? unsignedOp(spv::Op::OpIAdd,address.dynamic,literal(tUint,constant)) : address.dynamic;
    }
    uint32_t deviceWordIndex(ByteBuffer buffer,uint32_t index,bool fixed) {
        const auto relative=fixed ? literal(tUint,index) : index;
        return buffer.wordBias ? unsignedOp(spv::Op::OpIAdd,relative,buffer.wordBias) : relative;
    }
    uint32_t wordPointer(ByteBuffer buffer,uint32_t index,bool fixed) {
        const auto zero=literal(tUint,0);
        if (buffer.space==storage)
            return emitValue(spv::Op::OpAccessChain,pointer(storage,tUint),
                             {buffer.id,zero,deviceWordIndex(buffer,index,fixed)});
        const auto group=fixed?literal(tUint,index/4)
            : unsignedOp(spv::Op::OpShiftRightLogical,index,literal(tUint,2));
        const auto lane=fixed?literal(tUint,index%4)
            : unsignedOp(spv::Op::OpBitwiseAnd,index,literal(tUint,3));
        return emitValue(spv::Op::OpAccessChain,pointer(uniform,tUint),{buffer.id,zero,group,lane});
    }
    uint32_t loadBufferWord(ByteBuffer buffer,uint32_t index,bool fixed,bool atomic) {
        const auto ptr=wordPointer(buffer,index,fixed);
        if (atomic) return emitValue(spv::Op::OpAtomicLoad,tUint,{ptr,deviceScope(),relaxedSemantics()});
        return emitValue(spv::Op::OpLoad,tUint,{ptr});
    }
    uint32_t bufferBits(ByteBuffer buffer,const BufferAddress &address,unsigned width) {
        const unsigned shift=(uint32_t(address.constant)&3)*8;
        const bool fixedShift=(address.varyingBits&3)==0;
        const auto wordIndex=wordOffset(address);
        // Packed stores update shared words atomically. Reading neighboring
        // bytes via the same word must remain safe while those stores run.
        const bool atomic=buffer.space==storage && !(fixedShift && !shift && width==32);
        const auto source=loadBufferWord(buffer,wordIndex,!address.dynamic,atomic);
        if (fixedShift && !shift && width==32) return source;
        if (fixedShift && shift+width<=32)
            return emitValue(spv::Op::OpBitFieldUExtract,tUint,{source,literal(tUint,shift),literal(tUint,width)});
        uint32_t bitOffset=fixedShift ? literal(tUint,shift)
            : unsignedOp(spv::Op::OpShiftLeftLogical,
                unsignedOp(spv::Op::OpBitwiseAnd,unalignedByteOffset(address),literal(tUint,3)),literal(tUint,3));
        if (width==8)
            return emitValue(spv::Op::OpBitFieldUExtract,tUint,{source,bitOffset,literal(tUint,width)});
        uint32_t upper;
        if (!address.dynamic) {
            upper=loadBufferWord(buffer,wordIndex+1,true,atomic);
        } else {
            auto next=unsignedOp(spv::Op::OpIAdd,wordIndex,literal(tUint,1));
            if (!fixedShift) {
                // Read the high word only when a scalar actually crosses the
                // boundary. This also keeps the final word of a buffer valid.
                auto crosses=emitValue(spv::Op::OpUGreaterThan,type(Type::getInt1Ty(*layout.context)),
                                       {bitOffset,literal(tUint,32-width)});
                next=emitValue(spv::Op::OpSelect,tUint,{crosses,next,wordIndex});
            }
            upper=loadBufferWord(buffer,next,false,atomic);
        }
        auto highShift=fixedShift ? literal(tUint,32-shift)
            : unsignedOp(spv::Op::OpBitwiseAnd,
                unsignedOp(spv::Op::OpISub,literal(tUint,0),bitOffset),literal(tUint,31));
        auto bits=unsignedOp(spv::Op::OpBitwiseOr,
            unsignedOp(spv::Op::OpShiftRightLogical,source,bitOffset),
            unsignedOp(spv::Op::OpShiftLeftLogical,upper,highShift));
        return width==32 ? bits : maskNarrow(bits,width);
    }
    ByteBuffer byteBufferView(const Argument *arg,BufferAddress &address) {
        ByteBuffer view{bufferVars.at(arg),uniform};
        const auto &io=layout.inputs[arg->getArgNo()];
        if (io.kind!=MINE_MSL_DEVICE_STORAGE_BUFFER) return view;
        view.space=storage;
        const auto bindingOffset=deviceOffsets.at(arg);
        if (io.argument.alignment>=4) view.wordBias=bindingOffset;
        else {
            if (address.dynamic && !(address.varyingBits&3))
                address.dynamic=unsignedOp(spv::Op::OpShiftLeftLogical,address.dynamic,literal(tUint,2));
            address.dynamic=address.dynamic ? unsignedOp(spv::Op::OpIAdd,address.dynamic,bindingOffset) : bindingOffset;
            address.varyingBits|=1;
        }
        return view;
    }
    uint32_t loadByteBuffer(const LoadInst &load,const Argument *arg) {
        auto *shape=load.getType();
        renderRequire(!shape->isAggregateType(),"AIR graphics load disagrees with its field type");
        const auto narrow=narrowWidth(shape);
        const bool half=shape->getScalarType()->isHalfTy();
        const auto width=narrow ? narrow : half ? 16u : 32u;
        const auto lanes=narrow ? 1u : renderLanes(shape);
        const auto &io=layout.inputs[arg->getArgNo()];
        const bool device=io.kind==MINE_MSL_DEVICE_STORAGE_BUFFER;
        renderRequire(!device || (io.deviceAccess&MINE_AIR_READ),"AIR graphics reads a write-only device buffer");
        const auto laneBytes=width/8;
        const auto bytes=laneBytes*lanes;
        auto address=bufferAddress(load.getPointerOperand(),arg);
        const uint64_t extent=device ? (uint64_t(1)<<32) : io.size;
        renderRequire(bytes<=extent && (address.dynamic ||
            (address.constant>=0 && uint64_t(address.constant)<=extent-bytes)),
            device?"AIR graphics static storage read exceeds the addressable range":
                   "AIR graphics structured uniform pointer arithmetic is unsupported");
        const auto view=byteBufferView(arg,address);
        const unsigned withinGroup=uint32_t(address.constant)&15;
        uint32_t bits;
        if (!device && !half && lanes>1 && !(address.varyingBits&15) && !(withinGroup&3) && withinGroup+bytes<=16 &&
            (io.size%16==0 || (!address.dynamic && uint64_t(address.constant)-withinGroup+16<=io.size))) {
            const auto words=type(FixedVectorType::get(Type::getInt32Ty(*layout.context),4));
            const auto index=address.dynamic
                ? unsignedOp(spv::Op::OpShiftRightLogical,wordOffset(address),literal(tUint,2))
                : literal(tUint,uint32_t(address.constant)/16);
            const auto ptr=emitValue(spv::Op::OpAccessChain,pointer(uniform,words),{view.id,literal(tUint,0),index});
            bits=emitValue(spv::Op::OpLoad,words,{ptr});
            if (lanes<4) {
                auto id=w.id();
                SmallVector<uint32_t, 8> shuffle{type(FixedVectorType::get(Type::getInt32Ty(*layout.context),lanes)),
                    id,bits,bits};
                for (unsigned i=0;i<lanes;++i) shuffle.push_back(withinGroup/4+i);
                Words::op(w.functions,spv::Op::OpVectorShuffle,std::span(shuffle.data(),shuffle.size()));
                bits=id;
            }
        } else if (half) {
            auto *scalar=shape->getScalarType();
            const auto pair=type(FixedVectorType::get(scalar,2));
            SmallVector<uint32_t, 4> components;
            for (unsigned lane=0;lane<lanes;++lane,address.constant+=laneBytes) {
                auto word=bufferBits(view,address,width);
                auto halves=emitValue(spv::Op::OpBitcast,pair,{word});
                components.push_back(emitValue(spv::Op::OpCompositeExtract,type(scalar),{halves,0}));
            }
            if (lanes==1) return components.front();
            auto result=w.id();
            components.insert(components.begin(),{type(shape),result});
            Words::op(w.functions,spv::Op::OpCompositeConstruct,std::span(components.data(),components.size()));
            return result;
        } else if (lanes>1) {
            bits=w.id();
            SmallVector<uint32_t, 6> components{
                type(FixedVectorType::get(Type::getInt32Ty(*layout.context),lanes)),bits};
            for (unsigned i=0;i<lanes;++i,address.constant+=laneBytes) components.push_back(bufferBits(view,address,width));
            Words::op(w.functions,spv::Op::OpCompositeConstruct,std::span(components.data(),components.size()));
        } else bits=bufferBits(view,address,width);
        return shape->getScalarType()->isFloatTy() ? emitValue(spv::Op::OpBitcast,type(shape),{bits}) : bits;
    }
    const Argument *deviceBufferArgument(const Value *source) const {
        auto *arg=dyn_cast<Argument>(getUnderlyingObject(source,0));
        return arg && deviceResources.contains(arg) ? arg : nullptr;
    }
    const Argument *requireDeviceAccess(const Value *source,unsigned access) const {
        auto *arg=deviceBufferArgument(source);
        renderRequire(arg && (layout.inputs[arg->getArgNo()].deviceAccess&access)==access,
                      "AIR graphics device buffer access disagrees with its declaration");
        return arg;
    }
    ByteBuffer alignedDeviceView(const Argument *arg) {
        result.resources[deviceResources.at(arg)].reserved|=MINE_MSL_DEVICE_WORD_ALIGNED;
        auto offset=deviceOffsets.at(arg);
        if (layout.inputs[arg->getArgNo()].argument.alignment<4)
            offset=unsignedOp(spv::Op::OpShiftRightLogical,offset,literal(tUint,2));
        return {bufferVars.at(arg),storage,offset};
    }
    uint32_t atomicDevicePointer(const Value *source,unsigned access) {
        auto *arg=requireDeviceAccess(source,access);
        if (access&MINE_AIR_WRITE) markDeviceWrite(arg);
        const auto address=bufferAddress(source,arg);
        renderRequire(!(address.constant&3) && !(address.varyingBits&3) &&
                      (address.dynamic || (address.constant>=0 && uint64_t(address.constant)<=UINT32_MAX-3)),
                      "AIR graphics atomic access requires an aligned 32-bit word");
        return wordPointer(alignedDeviceView(arg),wordOffset(address),!address.dynamic);
    }
    uint32_t deviceScope() { return literal(tUint,uint32_t(spv::Scope::Device)); }
    uint32_t relaxedSemantics() { return literal(tUint,uint32_t(spv::MemorySemanticsMask::MaskNone)); }
    void markDeviceWrite(const Argument *arg) {
        result.resources[deviceResources.at(arg)].reserved|=MINE_MSL_DEVICE_WRITABLE;
    }
    void emitDeviceAtomic(DeviceAtomic operation,uint32_t id,uint32_t ptr,uint32_t operand=0) {
        const auto scope=deviceScope(),relaxed=relaxedSemantics();
        const auto op=deviceAtomicOpcode(operation);
        if (operation==DeviceAtomic::Store) Words::op(w.functions,op,{ptr,scope,relaxed,operand});
        else if (operation==DeviceAtomic::Load) Words::op(w.functions,op,{tUint,id,ptr,scope,relaxed});
        else Words::op(w.functions,op,{tUint,id,ptr,scope,relaxed,operand});
    }
    static bool relaxedLLVMAtomic(AtomicOrdering order,SyncScope::ID scope) {
        return scope==SyncScope::System &&
            (order==AtomicOrdering::Monotonic || order==AtomicOrdering::Unordered);
    }
    static DeviceAtomic llvmDeviceAtomic(AtomicRMWInst::BinOp op) {
        switch (op) {
        case AtomicRMWInst::Xchg: return DeviceAtomic::Exch;
        case AtomicRMWInst::Add: return DeviceAtomic::Add;
        case AtomicRMWInst::Sub: return DeviceAtomic::Sub;
        case AtomicRMWInst::And: return DeviceAtomic::And;
        case AtomicRMWInst::Or: return DeviceAtomic::Or;
        case AtomicRMWInst::Xor: return DeviceAtomic::Xor;
        case AtomicRMWInst::Min: return DeviceAtomic::MinS;
        case AtomicRMWInst::Max: return DeviceAtomic::MaxS;
        case AtomicRMWInst::UMin: return DeviceAtomic::MinU;
        case AtomicRMWInst::UMax: return DeviceAtomic::MaxU;
        default: return DeviceAtomic::None;
        }
    }
    void storeMaskedWord(const Argument *arg,uint32_t index,uint32_t bits,uint32_t mask) {
        auto &helper=maskedStoreFunctions[arg->getArgNo()];
        if (!helper) helper=w.id();
        Words::op(w.functions,spv::Op::OpFunctionCall,{tVoid,w.id(),helper,index,bits,mask});
    }
    void emitMaskedStoreFunctions() {
        if (maskedStoreFunctions.empty()) return;
        const auto functionType=w.id();
        Words::op(w.types,spv::Op::OpTypeFunction,{functionType,tVoid,tUint,tUint,tUint});
        const auto zero=literal(tUint,0),boolType=type(Type::getInt1Ty(*layout.context));
        for (const auto &[arg,helper]:maskedStoreFunctions) {
            const auto index=w.id(),bits=w.id(),mask=w.id();
            const auto entry=w.id(),initial=w.id(),loop=w.id(),retry=w.id(),done=w.id(),exit=w.id();
            Words::op(w.functions,spv::Op::OpFunction,{tVoid,helper,0,functionType});
            for (auto param:{index,bits,mask}) Words::op(w.functions,spv::Op::OpFunctionParameter,{tUint,param});
            Words::op(w.functions,spv::Op::OpLabel,{entry});
            const auto buffer=bufferVars.at(layout.fn->getArg(arg));
            const auto nonempty=emitValue(spv::Op::OpINotEqual,boolType,{mask,zero});
            const auto length=emitValue(spv::Op::OpArrayLength,tUint,{buffer,0});
            const auto inRange=emitValue(spv::Op::OpULessThan,boolType,{index,length});
            auto writable=emitValue(spv::Op::OpLogicalAnd,boolType,{nonempty,inRange});
            if (helperInvocation) {
                // Fragment helpers cannot write memory. Their atomic results
                // cannot be used as the exit condition of a retry loop.
                const auto helperLane=emitValue(spv::Op::OpLoad,boolType,{helperInvocation});
                const auto covered=emitValue(spv::Op::OpLogicalNot,boolType,{helperLane});
                writable=emitValue(spv::Op::OpLogicalAnd,boolType,{writable,covered});
            }
            Words::op(w.functions,spv::Op::OpSelectionMerge,{exit,0});
            Words::op(w.functions,spv::Op::OpBranchConditional,{writable,initial,exit});
            Words::op(w.functions,spv::Op::OpLabel,{initial});
            const auto ptr=wordPointer({buffer,storage},index,false);
            const auto scope=deviceScope(),relaxed=relaxedSemantics();
            const auto first=emitValue(spv::Op::OpAtomicLoad,tUint,{ptr,scope,relaxed});
            const auto keep=emitValue(spv::Op::OpNot,tUint,{mask});
            const auto write=unsignedOp(spv::Op::OpBitwiseAnd,bits,mask);
            Words::op(w.functions,spv::Op::OpBranch,{loop});
            Words::op(w.functions,spv::Op::OpLabel,{loop});
            const auto old=w.id(),observed=w.id();
            Words::op(w.functions,spv::Op::OpPhi,{tUint,old,first,initial,observed,retry});
            const auto merged=unsignedOp(spv::Op::OpBitwiseOr,unsignedOp(spv::Op::OpBitwiseAnd,old,keep),write);
            Words::op(w.functions,spv::Op::OpAtomicCompareExchange,{tUint,observed,ptr,scope,relaxed,relaxed,merged,old});
            const auto exchanged=emitValue(spv::Op::OpIEqual,boolType,{observed,old});
            Words::op(w.functions,spv::Op::OpLoopMerge,{done,retry,0});
            Words::op(w.functions,spv::Op::OpBranchConditional,{exchanged,done,retry});
            Words::op(w.functions,spv::Op::OpLabel,{retry});
            Words::op(w.functions,spv::Op::OpBranch,{loop});
            Words::op(w.functions,spv::Op::OpLabel,{done});
            Words::op(w.functions,spv::Op::OpBranch,{exit});
            Words::op(w.functions,spv::Op::OpLabel,{exit});
            Words::op(w.functions,spv::Op::OpReturn,{});
            Words::op(w.functions,spv::Op::OpFunctionEnd,{});
        }
    }
    void storePackedBits(const Argument *arg,ByteBuffer view,const BufferAddress &address,uint32_t bits,unsigned width) {
        const bool fixed=(address.varyingBits&3)==0;
        const unsigned shift=(uint32_t(address.constant)&3)*8;
        const auto shiftId=fixed ? literal(tUint,shift) :
            unsignedOp(spv::Op::OpShiftLeftLogical,
                unsignedOp(spv::Op::OpBitwiseAnd,unalignedByteOffset(address),literal(tUint,3)),literal(tUint,3));
        const uint32_t rawMask=width==32 ? UINT32_MAX : (1u<<width)-1;
        const auto mask=literal(tUint,rawMask);
        const auto index=deviceWordIndex(view,wordOffset(address),!address.dynamic);
        storeMaskedWord(arg,index,
            unsignedOp(spv::Op::OpShiftLeftLogical,bits,shiftId),
            fixed?literal(tUint,rawMask<<shift):unsignedOp(spv::Op::OpShiftLeftLogical,mask,shiftId));
        if (width==8 || (fixed && shift+width<=32)) return;
        const auto remaining=fixed ? literal(tUint,32-shift) :
            unsignedOp(spv::Op::OpBitwiseAnd,unsignedOp(spv::Op::OpISub,literal(tUint,0),shiftId),literal(tUint,31));
        auto upperMask=unsignedOp(spv::Op::OpShiftRightLogical,mask,remaining);
        if (!fixed) {
            const auto crosses=emitValue(spv::Op::OpUGreaterThan,type(Type::getInt1Ty(*layout.context)),
                                         {shiftId,literal(tUint,32-width)});
            upperMask=emitValue(spv::Op::OpSelect,tUint,{crosses,upperMask,literal(tUint,0)});
        }
        storeMaskedWord(arg,unsignedOp(spv::Op::OpIAdd,index,literal(tUint,1)),
            unsignedOp(spv::Op::OpShiftRightLogical,bits,remaining),upperMask);
    }
    void storeDeviceBuffer(const StoreInst &store,const Argument *arg) {
        renderRequire(layout.inputs[arg->getArgNo()].deviceAccess&MINE_AIR_WRITE,
                      "AIR graphics writes a read-only device buffer");
        auto *input=store.getValueOperand(),*destination=store.getPointerOperand();
        auto *shape=input->getType(),*scalar=shape->getScalarType();
        if (store.isAtomic()) {
            renderRequire(shape->isIntegerTy(32) && store.getAlign().value()>=4 &&
                          relaxedLLVMAtomic(store.getOrdering(),store.getSyncScopeID()),
                          "AIR graphics atomic store requires device scope and relaxed i32");
            emitDeviceAtomic(DeviceAtomic::Store,0,atomicDevicePointer(destination,MINE_AIR_WRITE),value(input));
            return;
        }
        const auto narrow=narrowWidth(shape);
        const bool half=scalar->isHalfTy();
        const auto width=narrow ? narrow : half ? 16u : 32u;
        const auto lanes=narrow ? 1u : renderLanes(shape);
        const auto laneBytes=width/8;
        auto address=bufferAddress(destination,arg);
        const auto bytes=uint64_t(lanes)*laneBytes;
        renderRequire(address.dynamic || (address.constant>=0 && uint64_t(address.constant)<=(uint64_t(1)<<32)-bytes),
                      "AIR graphics static storage store exceeds the addressable range");
        const auto view=byteBufferView(arg,address);
        markDeviceWrite(arg);
        const auto source=value(input);
        for (unsigned lane=0;lane<lanes;++lane,address.constant+=laneBytes) {
            auto bits=lanes==1 ? source : emitValue(spv::Op::OpCompositeExtract,type(scalar),{source,lane});
            if (scalar->isFloatTy()) bits=emitValue(spv::Op::OpBitcast,tUint,{bits});
            if (half) {
                const auto pair=type(FixedVectorType::get(scalar,2));
                const auto halves=emitValue(spv::Op::OpCompositeConstruct,pair,{bits,literal(type(scalar),0)});
                bits=emitValue(spv::Op::OpBitcast,tUint,{halves});
            }
            if (width==32 && (store.getAlign().value()>=4 || (!(address.constant&3) && !(address.varyingBits&3))))
                Words::op(w.functions,spv::Op::OpStore,{wordPointer(view,wordOffset(address),!address.dynamic),bits});
            else storePackedBits(arg,view,address,bits,width);
        }
    }
    void accessLocal(GetElementPtrInst &gep) {
        renderRequire(gep.isInBounds()&&gep.getNumIndices()>=2,"AIR graphics requires in-bounds local aggregate indexing");
        auto *outer=dyn_cast<ConstantInt>(gep.getOperand(1));
        renderRequire(outer&&outer->isZero(),"AIR graphics local pointer arithmetic is unsupported");
        Type *element=gep.getSourceElementType();
        const Value *base=localPointer(gep.getPointerOperand());
        renderRequire(base&&localPointees.at(base)==element,
            "AIR graphics local GEP pointer type differs from its allocation");
        std::vector<uint32_t> indices;
        for(unsigned index=2;index<gep.getNumOperands();++index) {
            auto *operand=gep.getOperand(index);
            auto *constant=dyn_cast<ConstantInt>(operand);
            if(auto *record=dyn_cast<StructType>(element)) {
                renderRequire(constant&&constant->getValue().ult(record->getNumElements()),"AIR local structure index is invalid");
                auto field=uint32_t(constant->getZExtValue());
                element=record->getElementType(field);
                indices.push_back(literal(tUint,field));
            } else if(auto *array=dyn_cast<ArrayType>(element)) {
                if(constant) {
                    renderRequire(constant->getValue().ult(array->getNumElements()),"AIR local array index is invalid");
                    indices.push_back(literal(tUint,uint32_t(constant->getZExtValue())));
                } else {
                    renderRequire(operand->getType()->isIntegerTy(32)||(isa<SExtInst>(operand)||isa<ZExtInst>(operand)),
                        "AIR graphics local array index is not 32-bit");
                    if(operand->getType()->isIntegerTy(64)&&isa<CastInst>(operand))
                        operand=cast<CastInst>(operand)->getOperand(0);
                    renderRequire(operand->getType()->isIntegerTy(32),"AIR local array index extends an unsupported type");
                    indices.push_back(value(operand));
                }
                element=array->getElementType();
            } else reject("AIR graphics GEP does not index a local array or structure");
        }
        renderRequire(element==gep.getResultElementType(),"AIR local pointer element differs from LLVM");
        auto id=w.id();
        std::vector<uint32_t> access{pointer(local,localType(element)),id,value(base)};
        access.insert(access.end(),indices.begin(),indices.end());
        Words::op(w.functions,spv::Op::OpAccessChain,access);
        values[&gep]=id;
        localPointees[&gep]=element;
    }
    const Value *localPointer(const Value *address) {
        while(address) {
            if(localPointees.contains(address))return address;
            if(auto *cast=dyn_cast<BitCastOperator>(address))address=cast->getOperand(0);
            else break;
        }
        return nullptr;
    }
    void storageBuffer(const Argument *arg, const RenderIO &io) {
        const auto element = vertexElementType(io.vertexElement);
        uint32_t array = w.id();
        Words::op(w.types,spv::Op::OpTypeRuntimeArray,{array,element});
        decorate(array,spv::Decoration::ArrayStride,io.size);
        const auto vertexStore = variable(storage,bufferBlock(array,true),false);
        decorate(vertexStore,spv::Decoration::DescriptorSet,0);
        decorate(vertexStore,spv::Decoration::Binding,io.location);
        vertexStores.emplace(arg, vertexStore);
        result.resources.push_back({MINE_MSL_VERTEX_STORAGE_BUFFER,io.location,0,0,0,io.size,0,0});
    }
    /* Nested or sibling selections share one postdominating join, which SPIR-V
     * cannot express: every SelectionMerge target must be unique. Each later
     * header gets a synthetic merge block chaining to the merge of the
     * innermost construct enclosing it, and edges into the shared join from
     * that construct's region are retargeted through the synthetic block. */
    bool inside(const BasicBlock *header,const BasicBlock *block) const {
        return dominators->dominates(header,block) &&
               !dominators->dominates(naturalMerges.at(header),block);
    }
    uint32_t edgeTarget(const BasicBlock *from,const BasicBlock *to) {
        auto found=mergeClaimants.find(to);
        if (found==mergeClaimants.end()) return labels.at(to);
        const BasicBlock *innermost=nullptr;
        for (auto *header:found->second)
            if (dominators->dominates(header,from)) innermost=header;
        return innermost?merges.at(innermost):labels.at(to);
    }
    void writeReturn(ReturnInst &ret) {
        auto *returned=ret.getReturnValue();
        std::vector<const Value *> fields(layout.outputs.size());
        bool undefAggregate = false;
        if (isa<StructType>(returned->getType())) {
            const Value *current=returned;
            while (auto *insert=dyn_cast<InsertValueInst>(current)) {
                auto indices=insert->getIndices();
                renderRequire(indices.size()==1 && indices[0]<fields.size(),"unsupported AIR graphics aggregate output");
                if (!fields[indices[0]]) fields[indices[0]]=insert->getInsertedValueOperand();
                current=insert->getAggregateOperand();
            }
            undefAggregate = isa<UndefValue>(current) && !isa<PoisonValue>(current);
        } else fields[0]=returned;
        for (unsigned i=0;i<fields.size();i++) {
            if (layout.outputs[i].kind==MINE_MSL_POINT_SIZE) {
                auto *size=fields[i];
                if (!size || isa<UndefValue>(size)) {
                    Words::op(w.functions,spv::Op::OpStore,{outputVars[i],literal(tFloat,0x3f800000)});
                    continue;
                }
                auto *constant=dyn_cast<ConstantFP>(size);
                variablePointSize|=!constant || !constant->isExactlyValue(1.0);
            }
            if (!fields[i] && undefAggregate && layout.outputs[i].kind != MINE_MSL_POSITION)
                fields[i] = UndefValue::get(layout.outputs[i].type);
            renderRequire(fields[i],"AIR graphics return leaves an undefined output field");
            uint32_t id=value(fields[i]);
            if (auto *attachment = attachmentType(layout.outputs[i]); attachment != layout.outputs[i].type) {
                // Keep the AIR result rounded to half. Vulkan converts the
                // widened value to the attachment's selected pixel format.
                const auto widened = w.id();
                Words::op(w.functions, spv::Op::OpFConvert,
                          {type(attachment), widened, id});
                id = widened;
            }
            if (layout.outputs[i].kind==MINE_MSL_POSITION) {
                uint32_t y=w.id(),flipped=w.id(),position=w.id();
                Words::op(w.functions,spv::Op::OpCompositeExtract,{tFloat,y,id,1});
                Words::op(w.functions,spv::Op::OpFNegate,{tFloat,flipped,y});
                Words::op(w.functions,spv::Op::OpCompositeInsert,{type(layout.outputs[i].type),position,flipped,id,1});
                id=position;
            }
            Words::op(w.functions,spv::Op::OpStore,{outputVars[i],id});
        }
        if (defaultPointSize)
            Words::op(w.functions,spv::Op::OpStore,{defaultPointSize,literal(tFloat,0x3f800000)});
        Words::op(w.functions,spv::Op::OpReturn,{});
    }
    Type *attachmentType(const RenderIO &io) const {
        if (layout.vertex || io.kind != MINE_MSL_OUTPUT || !io.type->getScalarType()->isHalfTy())
            return io.type;
        auto *scalar = Type::getFloatTy(*layout.context);
        const auto lanes = outputLanes(io.type);
        return lanes == 1 ? scalar : FixedVectorType::get(scalar, lanes);
    }
    bool emitCall(CallInst &call,uint32_t id) {
        auto *function=call.getCalledFunction();
        if (!function || !function->isDeclaration()) return false;
        auto name=function->getName();
        if (const auto atomic=airAtomic(call);atomic!=DeviceAtomic::None) {
            auto access=checkAirAtomic(call,atomic);
            auto ptr=atomicDevicePointer(call.getArgOperand(0),access);
            emitDeviceAtomic(atomic,id,ptr,atomicHasValue(atomic)?value(call.getArgOperand(1)):0);
            return true;
        }
        auto lanes=renderLanes(call.getType()->isStructTy()?Type::getFloatTy(call.getContext()):call.getType());
        auto suffix=lanes==1?"f32":"v"+std::to_string(lanes)+"f32";
        auto integerSuffix=lanes==1?"i32":"v"+std::to_string(lanes)+"i32";
        auto halfSuffix=lanes==1?"f16":"v"+std::to_string(lanes)+"f16";
        if (name == "air.convert.f.f32.u.i1") {
            renderRequire(call.arg_size() == 1 && call.getType()->isFloatTy() &&
                          call.getArgOperand(0)->getType()->isIntegerTy(1),
                          "AIR graphics boolean conversion type mismatch");
            Words::op(w.functions, spv::Op::OpSelect,
                      {tFloat, id, value(call.getArgOperand(0)), literal(tFloat, 0x3f800000), literal(tFloat, 0)});
            return true;
        }
        if (name=="air.convert.f."+suffix+".f."+halfSuffix) {
            renderRequire(call.arg_size()==1 && call.getType()->getScalarType()->isFloatTy() &&
                          call.getArgOperand(0)->getType()->getScalarType()->isHalfTy() &&
                          renderLanes(call.getArgOperand(0)->getType())==lanes,
                          "AIR graphics half-to-float conversion type mismatch");
            Words::op(w.functions,spv::Op::OpFConvert,{type(call.getType()),id,value(call.getArgOperand(0))});
            return true;
        }
        if (name=="air.convert.f."+suffix+".u."+integerSuffix ||
            name=="air.convert.f."+suffix+".s."+integerSuffix) {
            bool signedInput=name=="air.convert.f."+suffix+".s."+integerSuffix;
            renderRequire(call.arg_size()==1 && call.getType()->getScalarType()->isFloatTy() &&
                          call.getArgOperand(0)->getType()->getScalarType()->isIntegerTy(32) &&
                          renderLanes(call.getArgOperand(0)->getType())==lanes,
                          "AIR graphics integer conversion type mismatch");
            auto source=value(call.getArgOperand(0));
            if (signedInput) {
                uint32_t signedType=tInt;
                if (lanes>1) {
                    auto &cached=signedVectors[lanes];
                    if (!cached) {
                        cached=w.id();
                        Words::op(w.types,spv::Op::OpTypeVector,{cached,tInt,lanes});
                    }
                    signedType=cached;
                }
                auto cast=w.id();
                Words::op(w.functions,spv::Op::OpBitcast,{signedType,cast,source});
                source=cast;
            }
            Words::op(w.functions,signedInput?spv::Op::OpConvertSToF:spv::Op::OpConvertUToF,
                      {type(call.getType()),id,source});
            return true;
        }
        if (name=="air.convert.s."+integerSuffix+".f."+suffix ||
            name=="air.convert.u."+integerSuffix+".f."+suffix) {
            bool signedResult=name=="air.convert.s."+integerSuffix+".f."+suffix;
            renderRequire(call.arg_size()==1 && call.getType()->getScalarType()->isIntegerTy(32) &&
                          call.getArgOperand(0)->getType()->getScalarType()->isFloatTy() &&
                          renderLanes(call.getArgOperand(0)->getType())==lanes,
                          "AIR graphics integer conversion type mismatch");
            // The result keeps the LLVM-visible unsigned id type; SPIR-V
            // signedness is an interpretation, not a bit change.
            Words::op(w.functions,signedResult?spv::Op::OpConvertFToS:spv::Op::OpConvertFToU,
                      {type(call.getType()),id,value(call.getArgOperand(0))});
            return true;
        }
        if (name=="air.fast_fmod."+suffix || name=="air.fmod."+suffix) {
            renderRequire(call.arg_size()==2 && call.getType()->getScalarType()->isFloatTy() &&
                          call.getArgOperand(0)->getType()==call.getType() &&
                          call.getArgOperand(1)->getType()==call.getType(),
                          "AIR graphics fmod intrinsic type mismatch");
            // Remainder keeps the dividend's sign like Metal fmod; OpFMod
            // would instead follow the divisor's sign.
            Words::op(w.functions,spv::Op::OpFRem,{type(call.getType()),id,
                      value(call.getArgOperand(0)),value(call.getArgOperand(1))});
            return true;
        }
        if (name=="air.get_width_texture_2d" || name=="air.get_height_texture_2d") {
            renderRequire(call.arg_size()==2 && call.getType()->isIntegerTy(32) &&
                          call.getArgOperand(1)->getType()->isIntegerTy(32),
                          "invalid AIR graphics 2D size query signature");
            auto *image=dyn_cast<Argument>(call.getArgOperand(0));
            renderRequire(image && layout.inputs[image->getArgNo()].kind==MINE_MSL_SAMPLED_IMAGE_2D,
                          "AIR graphics size query requires a sampled 2D texture");
            if (!usesImageQuery) {
                Words::op(w.cap,spv::Op::OpCapability,{uint32_t(spv::Capability::ImageQuery)});
                usesImageQuery=true;
            }
            auto extent=w.id();
            auto extentType=type(FixedVectorType::get(call.getType(),2));
            Words::op(w.functions,spv::Op::OpImageQuerySizeLod,
                      {extentType,extent,value(image),value(call.getArgOperand(1))});
            Words::op(w.functions,spv::Op::OpCompositeExtract,
                      {tUint,id,extent,name=="air.get_height_texture_2d"?1u:0u});
            return true;
        }
        if (name=="air.sample_texture_2d.v4f32" || name=="air.sample_texture_2d.v4f16") {
            bool half=name=="air.sample_texture_2d.v4f16";
            Type *color=call.getType();
            if (auto *record=dyn_cast<StructType>(color)) {
                renderRequire(record->getNumElements()==2 && record->getElementType(1)->isIntegerTy(8),
                              "AIR graphics sample requires a color/status result");
                color=record->getElementType(0);
                for (auto *use:call.users()) {
                    auto *extract=dyn_cast<ExtractValueInst>(use);
                    renderRequire(extract && extract->getNumIndices()==1 && *extract->idx_begin()==0,
                                  "AIR graphics sparse sample status is unsupported");
                }
            }
            auto flag=[&](unsigned index,bool expected) {
                auto *constant=dyn_cast<ConstantInt>(call.getArgOperand(index));
                return constant && constant->getType()->isIntegerTy(1) && constant->equalsInt(expected);
            };
            const bool hasMinimumLod=call.arg_size()==9;
            renderRequire((call.arg_size()==7 || call.arg_size()==8 || hasMinimumLod) &&
                          renderLanes(color)==4 && (half?color->getScalarType()->isHalfTy():
                                                        color->getScalarType()->isFloatTy()),
                          "AIR graphics sample has an unsupported 2D signature");
            auto *image=dyn_cast<Argument>(call.getArgOperand(0));
            auto *sampler=dyn_cast<Argument>(call.getArgOperand(1));
            auto *offsets=dyn_cast<Constant>(call.getArgOperand(4));
            auto *offsetType=offsets?dyn_cast<FixedVectorType>(offsets->getType()):nullptr;
            auto *bias=dyn_cast<ConstantFP>(call.getArgOperand(6));
            auto *minimumLod=hasMinimumLod?dyn_cast<ConstantFP>(call.getArgOperand(7)):nullptr;
            auto *access=call.arg_size()>=8?dyn_cast<ConstantInt>(call.getArgOperand(call.arg_size()-1)):nullptr;
            renderRequire(image &&
                          layout.inputs[image->getArgNo()].kind==MINE_MSL_SAMPLED_IMAGE_2D &&
                          (!sampler||layout.inputs[sampler->getArgNo()].kind==MINE_MSL_SAMPLER) &&
                          floatLanes(call.getArgOperand(2)->getType())==2 && flag(3,flag(3,true)) &&
                          offsetType && offsetType->getNumElements()==2 &&
                          offsetType->getElementType()->isIntegerTy(32) && offsets && offsets->isNullValue() &&
                          flag(5,false) && bias && bias->getType()->isFloatTy() && bias->isZero() &&
                          (!hasMinimumLod || (minimumLod && minimumLod->getType()->isFloatTy() && minimumLod->isZero())) &&
                          (call.arg_size()==7 || (access && access->getBitWidth()==32 && access->isZero())),
                          "unsupported AIR graphics sampling offset/bias/flags or resource");
            if (!tSampled) {
                tSampled=w.id();
                Words::op(w.types,spv::Op::OpTypeSampledImage,{tSampled,tImage});
            }
            bool pixelCoordinates=false;
            auto samplerValue=sampler?value(sampler):constexprSampler(call.getArgOperand(1),pixelCoordinates);
            auto sampled=w.id();
            Words::op(w.functions,spv::Op::OpSampledImage,{tSampled,sampled,value(image),samplerValue});
            auto sampledType=type(FixedVectorType::get(Type::getFloatTy(call.getContext()),4));
            auto sampledColor=half?w.id():id;
            // Vertex stages do not have screen-space derivatives.
            if (layout.vertex || pixelCoordinates)
                Words::op(w.functions,spv::Op::OpImageSampleExplicitLod,
                    {sampledType,sampledColor,sampled,value(call.getArgOperand(2)),
                        uint32_t(spv::ImageOperandsMask::Lod),literal(tFloat,0)});
            else
                Words::op(w.functions,spv::Op::OpImageSampleImplicitLod,
                    {sampledType,sampledColor,sampled,value(call.getArgOperand(2))});
            if (half) {
                halfType();
                strictSampleToHalf(color,sampledColor,id);
            }
            return true;
        }
        const bool halfMath = call.getType()->getScalarType()->isHalfTy();
        if (!halfMath && !call.getType()->getScalarType()->isFloatTy())
            return false;
        unsigned operation=0,count=0;
        const auto &mathSuffix = halfMath ? halfSuffix : suffix;
        auto named=[&](const char *fast,const char *strict){
            return name==std::string(fast)+mathSuffix || name==std::string(strict)+mathSuffix;
        };
        const auto trig=airTrigInstruction(name,mathSuffix);
        if (trig.first && call.arg_size()==trig.second) {
            operation=trig.first;
            count=trig.second;
        }
        else if (named("air.fast_fabs.","air.fabs.") && call.arg_size()==1 &&
            call.getArgOperand(0)->getType()==call.getType()) { operation=4;count=1; }
        else if (named("air.fast_sqrt.","air.sqrt.") && call.arg_size()==1) { operation=31;count=1; }
        else if (named("air.fast_rsqrt.","air.rsqrt.") && call.arg_size()==1) { operation=32;count=1; }
        else if (named("air.fast_ceil.","air.ceil.") && call.arg_size()==1) { operation=9;count=1; }
        else if (named("air.fast_floor.","air.floor.") && call.arg_size()==1) { operation=8;count=1; }
        else if (named("air.fast_fract.","air.fract.") && call.arg_size()==1) { operation=10;count=1; }
        else if (named("air.fast_exp.","air.exp.") && call.arg_size()==1) { operation=27;count=1; }
        else if (named("air.fast_exp2.","air.exp2.") && call.arg_size()==1) { operation=29;count=1; }
        else if (named("air.fast_log.","air.log.") && call.arg_size()==1) { operation=28;count=1; }
        else if (named("air.fast_log2.","air.log2.") && call.arg_size()==1) { operation=30;count=1; }
        else if (named("air.fast_tanh.","air.tanh.") && call.arg_size()==1) { operation=21;count=1; }
        else if (named("air.fast_normalize.","air.normalize.") && call.arg_size()==1 && lanes>=2) { operation=69;count=1; }
        else if ((named("air.fast_clamp.","air.clamp.")) && call.arg_size()==3) { operation=43;count=3; }
        else if (named("air.fast_pow.","air.pow.") && call.arg_size()==2) { operation=26;count=2; }
        else if (named("air.fast_mix.","air.mix.") && call.arg_size()==3) { operation=46;count=3; }
        else if (named("air.fast_fmin.","air.fmin.") && call.arg_size()==2) { operation=79;count=2; }
        else if (named("air.fast_fmax.","air.fmax.") && call.arg_size()==2) { operation=80;count=2; }
        else if (named("air.fast_fma.","air.fma.") && call.arg_size()==3) { operation=50;count=3; }
        else if (name.starts_with("air.dot.") && call.arg_size()==2) {
            auto *vector=dyn_cast<FixedVectorType>(call.getArgOperand(0)->getType());
            if (!vector || vector->getElementType()!=call.getType() || call.getArgOperand(1)->getType()!=vector)
                return false;
            Words::op(w.functions,spv::Op::OpDot,{type(call.getType()),id,value(call.getArgOperand(0)),value(call.getArgOperand(1))});
            return true;
        } else if (!halfMath && call.arg_size()>=1) {
            auto *vector=dyn_cast<FixedVectorType>(call.getArgOperand(0)->getType());
            if (vector) {
                std::string operand=vector->getNumElements()==1?"f32":"v"+std::to_string(vector->getNumElements())+"f32";
                auto geom=[&](const char *fast,const char *strict){
                    return name==std::string(fast)+operand || name==std::string(strict)+operand;
                };
                if (geom("air.fast_length.","air.length.") && call.arg_size()==1 && call.getType()==vector->getElementType()) {
                    operation=66;count=1;
                } else if (geom("air.fast_distance.","air.distance.") && call.arg_size()==2 &&
                           call.getArgOperand(1)->getType()==vector && call.getType()==vector->getElementType()) {
                    operation=67;count=2;
                } else if (geom("air.fast_cross.","air.cross.") && call.arg_size()==2 && vector->getNumElements()==3 &&
                           call.getArgOperand(1)->getType()==vector && call.getType()==vector) {
                    operation=68;count=2;
                } else if (geom("air.fast_reflect.","air.reflect.") && call.arg_size()==2 &&
                           call.getArgOperand(1)->getType()==vector && call.getType()==vector) {
                    operation=71;count=2;
                } else return false;
            } else return false;
        } else return false;
        if (!count) return false;
        if (!glsl) {
            glsl=w.id();
            auto operands=Words::string("GLSL.std.450");
            operands.insert(operands.begin(),glsl);
            Words::op(w.imports,spv::Op::OpExtInstImport,operands);
        }
        SmallVector<uint32_t,7> operands{type(call.getType()),id,glsl,operation};
        for (auto &arg:call.args()) {
            // Length and distance return a scalar from vector operands.
            const bool valid = operation == 66 || operation == 67
                ? arg->getType()->getScalarType() == call.getType()
                : arg->getType() == call.getType();
            renderRequire(valid, "AIR graphics intrinsic argument type mismatch");
            operands.push_back(value(arg));
        }
        Words::op(w.functions,spv::Op::OpExtInst,
                  std::span<const uint32_t>(operands.data(),operands.size()));
        return true;
    }
    void writeSwitch(const SwitchInst &selection) {
        auto *selector=selection.getCondition();
        auto *shape=selector->getType();
        renderRequire(shape->isIntegerTy(1) || narrowWidth(shape) || shape->isIntegerTy(32),
                      "AIR graphics switch selector requires a scalar integer of at most 32 bits");
        auto selected=value(selector);
        if (shape->isIntegerTy(1)) selected=emitValue(spv::Op::OpSelect,tUint,
            {selected,literal(tUint,1),literal(tUint,0)});
        const auto *header=selection.getParent();
        const auto *fallback=selection.getDefaultDest();
        SmallMapVector<const BasicBlock *,SmallVector<uint32_t,2>,8> cases;
        for (const auto &entry:selection.cases())
            cases[entry.getCaseSuccessor()].push_back(uint32_t(entry.getCaseValue()->getZExtValue()));
        cases[fallback]; // The default may be a fallthrough source or destination.

        // SPIR-V requires consecutive literals for each destination and
        // consecutive destinations for fallthrough chains.
        SmallDenseMap<const BasicBlock *,const BasicBlock *,8> next,previous;
        for (const auto &[target,literals]:cases) {
            if (target==naturalMerges.at(header)) continue;
            for (const auto *pred:predecessors(target)) {
                auto *dom=dominators->getNode(pred);
                while (dom && dom->getBlock()!=header && !cases.contains(dom->getBlock())) dom=dom->getIDom();
                if (!dom || !cases.contains(dom->getBlock()) || dom->getBlock()==target) continue;
                const auto *source=dom->getBlock();
                renderRequire((!next.contains(source) || next.lookup(source)==target) &&
                              (!previous.contains(target) || previous.lookup(target)==source),
                              "AIR graphics switch cases require linear fallthrough");
                next[source]=target;
                previous[target]=source;
            }
        }
        SmallVector<uint32_t,20> operands{selected,edgeTarget(header,fallback)};
        for (const auto &[target,literals]:cases) {
            if (previous.contains(target)) continue;
            for (auto *block=target;block;block=next.lookup(block)) {
                const auto targetId=edgeTarget(header,block);
                for (auto constant:cases.find(block)->second) {
                    operands.push_back(constant);
                    operands.push_back(targetId);
                }
            }
        }
        renderRequire(operands.size()==2+2*selection.getNumCases(),"AIR graphics switch fallthrough is cyclic");
        Words::op(w.functions,spv::Op::OpSelectionMerge,{merges.at(header),0});
        Words::op(w.functions,spv::Op::OpSwitch,std::span(operands.data(),operands.size()));
    }
    void instruction(Instruction &i) {
        if (auto *ret=dyn_cast<ReturnInst>(&i)) { writeReturn(*ret); return; }
        if (isa<AllocaInst>(i)) return; // SPIR-V function variables are emitted first.
        if (isa<InsertValueInst>(i)) return; // Result aggregates are unpacked at return.
        if (auto *selection=dyn_cast<SwitchInst>(&i)) {
            writeSwitch(*selection);
            return;
        }
        if (auto *branch=dyn_cast<BranchInst>(&i)) {
            if (branch->isConditional()) {
                if (auto loop=loopMerges.find(i.getParent());loop!=loopMerges.end()) {
                    /* Loops keep their exit edge: their merge is the exit itself. */
                    Words::op(w.functions,spv::Op::OpLoopMerge,{loop->second,labels.at(i.getParent()),0});
                    Words::op(w.functions,spv::Op::OpBranchConditional,
                              {value(branch->getCondition()),labels.at(branch->getSuccessor(0)),
                               labels.at(branch->getSuccessor(1))});
                } else {
                    Words::op(w.functions,spv::Op::OpSelectionMerge,{merges.at(i.getParent()),0});
                    Words::op(w.functions,spv::Op::OpBranchConditional,
                              {value(branch->getCondition()),
                               edgeTarget(i.getParent(),branch->getSuccessor(0)),
                               edgeTarget(i.getParent(),branch->getSuccessor(1))});
                }
            } else Words::op(w.functions,spv::Op::OpBranch,
                             {edgeTarget(i.getParent(),branch->getSuccessor(0))});
            return;
        }
        if (auto *extension=dyn_cast<ZExtInst>(&i)) {
            if (extension->getSrcTy()->isIntegerTy(32) && i.getType()->isIntegerTy(64) &&
                llvm::all_of(i.users(),[](const User *use){return isa<GetElementPtrInst>(use);})) return;
            if (narrowWidth(extension->getSrcTy()) && (narrowWidth(i.getType()) || i.getType()->isIntegerTy(32))) {
                values[&i]=value(extension->getOperand(0));
                return;
            }
            renderRequire(extension->getSrcTy()->isIntegerTy(1) &&
                          (narrowWidth(i.getType()) || i.getType()->isIntegerTy(32)),
                          "AIR graphics unsupported integer zext");
            auto widened=type(i.getType());
            uint32_t result=w.id();
            Words::op(w.functions,spv::Op::OpSelect,
                      {widened,result,value(extension->getOperand(0)),literal(widened,1),literal(widened,0)});
            values[&i]=result;
            return;
        }
        if (auto *extension=dyn_cast<SExtInst>(&i)) {
            if(extension->getSrcTy()->isIntegerTy(32)&&i.getType()->isIntegerTy(64)&&
               llvm::all_of(i.users(),[](const User *use){return isa<GetElementPtrInst>(use);}))return;
            const auto width=narrowWidth(i.getType());
            renderRequire(width || i.getType()->isIntegerTy(32),"AIR graphics unsupported integer sext");
            auto operand=value(extension->getOperand(0));
            uint32_t result;
            if (extension->getSrcTy()->isIntegerTy(1)) {
                result=emitValue(spv::Op::OpSelect,tUint,
                    {operand,literal(tUint,width ? (1u<<width)-1 : UINT32_MAX),literal(tUint,0)});
            } else {
                auto sourceWidth=narrowWidth(extension->getSrcTy());
                renderRequire(sourceWidth,"AIR graphics unsupported integer sext source");
                result=signExtend(operand,sourceWidth);
                if (width) result=maskNarrow(result,width);
            }
            values[&i]=result;
            return;
        }
        if (auto *trunc=dyn_cast<TruncInst>(&i)) {
            auto width=narrowWidth(i.getType());
            auto boolean=i.getType()->isIntegerTy(1);
            renderRequire((narrowWidth(trunc->getSrcTy()) || trunc->getSrcTy()->isIntegerTy(32)) &&
                          (width || boolean),"AIR graphics unsupported integer truncation");
            auto result=maskNarrow(value(trunc->getOperand(0)),boolean ? 1 : width);
            if (boolean) result=emitValue(spv::Op::OpINotEqual,type(i.getType()),{result,literal(tUint,0)});
            values[&i]=result;
            return;
        }
        if (isa<FPTruncInst>(i) || isa<FPExtInst>(i)) {
            auto *input = i.getOperand(0)->getType();
            auto *output = i.getType();
            auto *wide = isa<FPTruncInst>(i) ? input : output;
            auto *narrow = isa<FPTruncInst>(i) ? output : input;
            renderRequire(wide->getScalarType()->isFloatTy() && narrow->getScalarType()->isHalfTy() &&
                          renderLanes(wide) == renderLanes(narrow),
                          "AIR graphics floating cast requires matching float and half shapes");
            const auto result = w.id();
            Words::op(w.functions, spv::Op::OpFConvert,
                      {type(output), result, value(i.getOperand(0))});
            values[&i] = result;
            return;
        }
        if (i.getOpcode()==Instruction::FNeg) {
            uint32_t result=w.id();
            Words::op(w.functions,spv::Op::OpFNegate,{type(i.getType()),result,value(i.getOperand(0))});
            values[&i]=result;
            return;
        }
        if (auto *cast=dyn_cast<BitCastInst>(&i);cast && cast->getType()->isPointerTy() &&
            cast->getOperand(0)->getType()==cast->getType()) return;
        if (auto *gep=dyn_cast<GetElementPtrInst>(&i)) {
            if(isa<AllocaInst>(getUnderlyingObject(gep->getPointerOperand()))) {
                accessLocal(*gep);
                return;
            }
            auto *arg=dyn_cast<Argument>(gep->getPointerOperand()->stripPointerCasts());
            if (!arg)
                if (auto *root=dyn_cast<Argument>(getUnderlyingObject(gep->getPointerOperand(),0)))
                    if (bufferVars.contains(root)) arg=root;
            if (arg && bufferVars.contains(arg)) {
                accessBuffer(*gep,arg);
                return;
            }
            renderRequire(arg && vertexStores.contains(arg) && vertexElementAccess(gep, arg, layout.vertexId),
                          "AIR graphics requires a bounded vertex storage access");
            const auto element = type(gep->getResultElementType());
            const auto id = w.id();
            SmallVector<uint32_t, 6> indices{pointer(storage, element), id, vertexStores.at(arg),
                                             literal(tUint, 0), value(layout.vertexId)};
            if (gep->getNumIndices() == 2)
                indices.push_back(literal(tUint, uint32_t(cast<ConstantInt>(gep->getOperand(2))->getZExtValue())));
            Words::op(w.functions,spv::Op::OpAccessChain,indices);
            values[gep]=id;
            return;
        }
        if (auto *load=dyn_cast<LoadInst>(&i)) {
            auto *source=load->getPointerOperand()->stripPointerCasts();
            renderRequire(!load->isVolatile(),"AIR graphics volatile loads are unsupported");
            if (load->isAtomic()) {
                renderRequire(load->getType()->isIntegerTy(32) && load->getAlign().value()>=4 &&
                              relaxedLLVMAtomic(load->getOrdering(),load->getSyncScopeID()),
                              "AIR graphics atomic load requires device scope and relaxed i32");
                auto id=w.id();
                emitDeviceAtomic(DeviceAtomic::Load,id,atomicDevicePointer(load->getPointerOperand(),MINE_AIR_READ));
                values[load]=id;
                return;
            }
            if (auto *arg=dyn_cast<Argument>(getUnderlyingObject(load->getPointerOperand(),0));
                arg && bufferVars.contains(arg) && layout.inputs[arg->getArgNo()].usesByteOffsets()) {
                values[load]=loadByteBuffer(*load,arg);
                return;
            }
            /* A record's first field is addressed by an all-zero GEP, which
             * stripPointerCasts would look through; keep the access itself. */
            auto *gep=dyn_cast<GetElementPtrInst>(load->getPointerOperand());
            if (!gep) gep=dyn_cast<GetElementPtrInst>(source);
            auto *base=dyn_cast<Argument>(gep?gep->getPointerOperand()->stripPointerCasts():source);
            uint32_t address;
            auto *physical=i.getType();
            if(auto *localSource=localPointer(load->getPointerOperand())) {
                renderRequire(i.getType()==localPointees.at(localSource),
                    "AIR graphics local load disagrees with its allocation");
                address=value(localSource);
            } else if (base && bufferVars.contains(base) &&
                       !layout.inputs[base->getArgNo()].usesByteOffsets()) {
                auto kind=layout.inputs[base->getArgNo()].uniform;
                physical=uniformElement(base,kind);
                // AIR float3 matrix columns occupy 16 bytes. Optimized AIR may read
                // the complete word vector and discard padding with a shuffle.
                bool narrow=kind==UniformKind::Matrix3 &&
                    i.getType()==FixedVectorType::get(Type::getFloatTy(i.getContext()),3);
                auto lanes=renderLanes(physical);
                auto alignment=lanes>=3?16u:lanes*4;
                renderRequire((i.getType()==physical || narrow) && load->getAlign().value()>=alignment,
                              "AIR graphics uniform load type or alignment mismatch");
                if (gep) address=value(gep);
                else {
                    address=w.id();
                    std::vector<uint32_t> access{pointer(uniform,type(physical)),address,bufferVars.at(base),literal(tUint,0)};
                    if (columns(kind)) access.push_back(literal(tUint,0));
                    Words::op(w.functions,spv::Op::OpAccessChain,access);
                }
            } else {
                renderRequire(gep && i.getType()==gep->getResultElementType(),"AIR graphics load disagrees with its field type");
                address=value(gep);
            }
            auto id=w.id();
            Words::op(w.functions,spv::Op::OpLoad,{type(physical),id,address});
            if (physical!=i.getType()) {
                auto narrow=w.id();
                Words::op(w.functions,spv::Op::OpVectorShuffle,{type(i.getType()),narrow,id,id,0,1,2});
                id=narrow;
            }
            values[load]=id;
            return;
        }
        if(auto *store=dyn_cast<StoreInst>(&i)) {
            if (auto *arg=deviceBufferArgument(store->getPointerOperand())) {
                renderRequire(!store->isVolatile(),"AIR graphics volatile device stores are unsupported");
                storeDeviceBuffer(*store,arg);
                return;
            }
            auto *destination=localPointer(store->getPointerOperand());
            renderRequire(destination&&!store->isVolatile()&&!store->isAtomic()&&
                store->getValueOperand()->getType()==localPointees.at(destination),
                "AIR graphics store requires a matching local allocation");
            Words::op(w.functions,spv::Op::OpStore,{value(destination),value(store->getValueOperand())});
            return;
        }
        if (auto *atomic=dyn_cast<AtomicRMWInst>(&i)) {
            const auto operation=llvmDeviceAtomic(atomic->getOperation());
            renderRequire(operation!=DeviceAtomic::None && atomic->getType()->isIntegerTy(32) && !atomic->isVolatile() &&
                          atomic->getAlign().value()>=4 && relaxedLLVMAtomic(atomic->getOrdering(),atomic->getSyncScopeID()),
                          "AIR graphics atomic RMW requires a supported device-scope relaxed i32 operation");
            const auto ptr=atomicDevicePointer(atomic->getPointerOperand(),MINE_AIR_READ|MINE_AIR_WRITE);
            const auto id=w.id();
            emitDeviceAtomic(operation,id,ptr,value(atomic->getValOperand()));
            values[atomic]=id;
            return;
        }
        if (auto *atomic=dyn_cast<AtomicCmpXchgInst>(&i)) {
            const auto scope=atomic->getSyncScopeID();
            renderRequire(atomic->getCompareOperand()->getType()->isIntegerTy(32) && !atomic->isVolatile() &&
                          atomic->getAlign().value()>=4 &&
                          relaxedLLVMAtomic(atomic->getSuccessOrdering(),scope) &&
                          relaxedLLVMAtomic(atomic->getFailureOrdering(),scope),
                          "AIR graphics compare-exchange requires device scope and relaxed i32");
            const auto ptr=atomicDevicePointer(atomic->getPointerOperand(),MINE_AIR_READ|MINE_AIR_WRITE);
            const auto expected=value(atomic->getCompareOperand());
            const auto relaxed=relaxedSemantics();
            const auto old=emitValue(spv::Op::OpAtomicCompareExchange,tUint,
                {ptr,deviceScope(),relaxed,relaxed,value(atomic->getNewValOperand()),expected});
            const auto ok=emitValue(spv::Op::OpIEqual,type(Type::getInt1Ty(i.getContext())),{old,expected});
            compareExchangeResults.emplace(atomic,std::pair{old,ok});
            return;
        }
        if (auto *call=dyn_cast<CallInst>(&i)) {
            auto name=call->getCalledFunction()?call->getCalledFunction()->getName():StringRef();
            if (name.starts_with("llvm.lifetime.") || name == "llvm.assume" ||
                name.starts_with("llvm.experimental.noalias.scope.decl") || name == "llvm.donothing")
                return;
        }
        uint32_t id=w.id();
        if (auto *call=dyn_cast<CallInst>(&i)) {
            if (!emitCall(*call,id)) {
                const auto *callee=call->getCalledFunction();
                reject("unsupported AIR graphics call in "+layout.fn->getName().str()+": "+
                       (callee?callee->getName().str():"indirect call"));
            }
            values[&i]=id;
            return;
        }
        if (auto *phi=dyn_cast<PHINode>(&i)) {
            std::vector<uint32_t> operands{type(i.getType()),id};
            /* Edges retargeted through a shared join's synthetic merges carry
             * their values with threaded phis along the whole chain, so the
             * join keeps exactly one entry per direct predecessor. */
            SmallPtrSet<const BasicBlock *,8> predecessors;
            for (unsigned n=0;n<phi->getNumIncomingValues();n++) {
                auto *block=phi->getIncomingBlock(n);
                // LLVM lists identical values for parallel switch edges. A
                // SPIR-V phi has one incoming pair per predecessor block.
                if (!predecessors.insert(block).second) continue;
                auto destination=edgeTarget(block,phi->getParent());
                if (destination==labels.at(phi->getParent())) {
                    operands.push_back(value(phi->getIncomingValue(n)));
                    operands.push_back(labels.at(block));
                } else fakeByLabel.at(destination)->incoming[phi].push_back(
                            {value(phi->getIncomingValue(n)),labels.at(block)});
            }
            for (auto it=fakeMerges.rbegin();it!=fakeMerges.rend();++it) {
                auto found=it->incoming.find(phi);
                if (found==it->incoming.end()) continue;
                std::vector<uint32_t> threaded{type(i.getType()),w.id()};
                for (auto &[v,from]:found->second) { threaded.push_back(v); threaded.push_back(from); }
                it->incoming.erase(found);
                it->phis.push_back(std::move(threaded));
                if (it->target==labels.at(phi->getParent())) {
                    operands.push_back(it->phis.back()[1]);
                    operands.push_back(it->label);
                } else fakeByLabel.at(it->target)->incoming[phi].push_back(
                            {it->phis.back()[1],it->label});
            }
            Words::op(w.functions,spv::Op::OpPhi,operands);
            values[&i]=id;
            return;
        }
        if (auto *shuffle=dyn_cast<ShuffleVectorInst>(&i)) {
            auto *left=shuffle->getOperand(0),*right=shuffle->getOperand(1);
            unsigned width=renderLanes(left->getType());
            if (isa<UndefValue>(left) && llvm::none_of(shuffle->getShuffleMask(),
                [&](int lane){return lane>=0 && unsigned(lane)<width;})) left=right;
            if (isa<UndefValue>(right) && llvm::none_of(shuffle->getShuffleMask(),
                [&](int lane){return lane>=int(width);})) right=left;
            std::vector<uint32_t> operands{type(i.getType()),id,value(left),value(right)};
            for (int lane:shuffle->getShuffleMask()) {
                if (lane<0) {
                    std::set<std::pair<const Value *,unsigned>> seen;
                    renderRequire(!observedLane(shuffle,unsigned(operands.size()-4),seen),
                                  "observable AIR graphics poison shuffle lane");
                    operands.push_back(UINT32_MAX);
                } else operands.push_back(uint32_t(lane));
            }
            Words::op(w.functions,spv::Op::OpVectorShuffle,operands);
            values[&i]=id;
            return;
        }
        if (auto *insert=dyn_cast<InsertElementInst>(&i)) {
            auto *component=dyn_cast<ConstantInt>(insert->getOperand(2));
            renderRequire(component && component->getValue().ult(renderLanes(i.getType())),
                          "AIR graphics vector insertion requires a fixed in-range component");
            Words::op(w.functions,spv::Op::OpCompositeInsert,{type(i.getType()),id,value(insert->getOperand(1)),
                      value(insert->getOperand(0)),uint32_t(component->getZExtValue())});
            values[&i]=id;
            return;
        }
        if (auto *extract=dyn_cast<ExtractElementInst>(&i)) {
            auto *component=dyn_cast<ConstantInt>(extract->getIndexOperand());
            if (component) {
                renderRequire(component->getValue().ult(renderLanes(extract->getVectorOperand()->getType())),
                              "AIR graphics extraction requires an in-range component");
                Words::op(w.functions,spv::Op::OpCompositeExtract,
                          {type(i.getType()),id,value(extract->getVectorOperand()),uint32_t(component->getZExtValue())});
            } else {
                renderRequire(extract->getIndexOperand()->getType()->isIntegerTy(32),
                              "AIR graphics dynamic vector index requires i32");
                Words::op(w.functions,spv::Op::OpVectorExtractDynamic,
                          {type(i.getType()),id,value(extract->getVectorOperand()),value(extract->getIndexOperand())});
            }
            values[&i]=id;
            return;
        }
        if (auto *extract=dyn_cast<ExtractValueInst>(&i)) {
            if (auto *atomic=dyn_cast<AtomicCmpXchgInst>(extract->getAggregateOperand())) {
                const auto [old,ok]=compareExchangeResults.at(atomic);
                values[extract]=*extract->idx_begin()==0?old:ok;
                return;
            }
            auto *sample=dyn_cast<CallInst>(extract->getAggregateOperand());
            renderRequire(sample && sample->getCalledFunction() &&
                          (sample->getCalledFunction()->getName()=="air.sample_texture_2d.v4f16" ||
                           sample->getCalledFunction()->getName()=="air.sample_texture_2d.v4f32") &&
                          extract->getNumIndices()==1 && *extract->idx_begin()==0,
                          "AIR graphics aggregate extraction requires the sample color");
            values[extract]=value(sample);
            return;
        }
        if (auto *compare=dyn_cast<CmpInst>(&i)) {
            spv::Op operation;
            auto *operand=compare->getOperand(0)->getType();
            bool integer=(operand->isIntegerTy(8) || operand->isIntegerTy(16) ||
                          operand->isIntegerTy(32)),
                 floating=operand->isFloatTy() || operand->isHalfTy();
            renderRequire(integer||floating,"AIR graphics comparison requires scalar i8/i16/i32, f32 or f16");
            switch (compare->getPredicate()) {
            case CmpInst::ICMP_EQ: operation=spv::Op::OpIEqual; break;
            case CmpInst::ICMP_NE: operation=spv::Op::OpINotEqual; break;
            case CmpInst::ICMP_ULT: operation=spv::Op::OpULessThan; break;
            case CmpInst::ICMP_ULE: operation=spv::Op::OpULessThanEqual; break;
            case CmpInst::ICMP_UGT: operation=spv::Op::OpUGreaterThan; break;
            case CmpInst::ICMP_UGE: operation=spv::Op::OpUGreaterThanEqual; break;
            case CmpInst::ICMP_SLT: operation=spv::Op::OpSLessThan; break;
            case CmpInst::ICMP_SLE: operation=spv::Op::OpSLessThanEqual; break;
            case CmpInst::ICMP_SGT: operation=spv::Op::OpSGreaterThan; break;
            case CmpInst::ICMP_SGE: operation=spv::Op::OpSGreaterThanEqual; break;
            case CmpInst::FCMP_OEQ: operation=spv::Op::OpFOrdEqual; break;
            case CmpInst::FCMP_OGT: operation=spv::Op::OpFOrdGreaterThan; break;
            case CmpInst::FCMP_OGE: operation=spv::Op::OpFOrdGreaterThanEqual; break;
            case CmpInst::FCMP_OLT: operation=spv::Op::OpFOrdLessThan; break;
            case CmpInst::FCMP_OLE: operation=spv::Op::OpFOrdLessThanEqual; break;
            case CmpInst::FCMP_ONE: operation=spv::Op::OpFOrdNotEqual; break;
            case CmpInst::FCMP_UEQ: operation=spv::Op::OpFUnordEqual; break;
            case CmpInst::FCMP_UGT: operation=spv::Op::OpFUnordGreaterThan; break;
            case CmpInst::FCMP_UGE: operation=spv::Op::OpFUnordGreaterThanEqual; break;
            case CmpInst::FCMP_ULT: operation=spv::Op::OpFUnordLessThan; break;
            case CmpInst::FCMP_ULE: operation=spv::Op::OpFUnordLessThanEqual; break;
            case CmpInst::FCMP_UNE: operation=spv::Op::OpFUnordNotEqual; break;
            default: reject("unsupported AIR graphics comparison"); return;
            }
            if (integer) renderRequire(compare->isIntPredicate(),"AIR graphics integer compare predicate mismatch");
            else renderRequire(compare->isFPPredicate(),"AIR graphics floating compare predicate mismatch");
            auto lhs=value(compare->getOperand(0)),rhs=value(compare->getOperand(1));
            if (auto width=narrowWidth(operand);width && compare->isSigned()) {
                lhs=signExtend(lhs,width);
                rhs=signExtend(rhs,width);
            }
            Words::op(w.functions,operation,{type(i.getType()),id,lhs,rhs});
            values[&i]=id;
            return;
        }
        if (auto *select=dyn_cast<SelectInst>(&i)) {
            renderRequire(select->getCondition()->getType()->isIntegerTy(1),"AIR graphics select requires a scalar boolean");
            auto condition=value(select->getCondition());
            if (auto *vector=dyn_cast<FixedVectorType>(i.getType())) {
                auto width=vector->getNumElements();
                auto &boolType=boolVectors[width];
                if (!boolType) {
                    boolType=w.id();
                    Words::op(w.types,spv::Op::OpTypeVector,{boolType,type(select->getCondition()->getType()),width});
                }
                auto splat=w.id();
                std::vector<uint32_t> operands{boolType,splat};
                operands.insert(operands.end(),width,condition);
                Words::op(w.functions,spv::Op::OpCompositeConstruct,operands);
                condition=splat;
            }
            Words::op(w.functions,spv::Op::OpSelect,
                      {type(i.getType()),id,condition,value(select->getTrueValue()),value(select->getFalseValue())});
            values[&i]=id;
            return;
        }
        if (auto *binary=dyn_cast<BinaryOperator>(&i)) {
            const auto width=narrowWidth(i.getType());
            spv::Op operation;
            switch (i.getOpcode()) {
            case Instruction::FAdd: operation=spv::Op::OpFAdd; break;
            case Instruction::FSub: operation=spv::Op::OpFSub; break;
            case Instruction::FMul: operation=spv::Op::OpFMul; break;
            case Instruction::FDiv: operation=spv::Op::OpFDiv; break;
            case Instruction::FRem: operation=spv::Op::OpFRem; break;
            case Instruction::Add: operation=spv::Op::OpIAdd; break;
            case Instruction::Sub: operation=spv::Op::OpISub; break;
            case Instruction::Mul: operation=spv::Op::OpIMul; break;
            case Instruction::SDiv: operation=spv::Op::OpSDiv; break;
            case Instruction::SRem: operation=spv::Op::OpSRem; break;
            case Instruction::URem: operation=spv::Op::OpUMod; break;
            case Instruction::Shl: operation=spv::Op::OpShiftLeftLogical; break;
            case Instruction::LShr: operation=spv::Op::OpShiftRightLogical; break;
            case Instruction::AShr: operation=spv::Op::OpShiftRightArithmetic; break;
            case Instruction::Xor:
                renderRequire(width || i.getType()->getScalarType()->isIntegerTy(1) || i.getType()->getScalarType()->isIntegerTy(32),
                              "AIR graphics unsupported integer xor width");
                operation=i.getType()->getScalarType()->isIntegerTy(1)?spv::Op::OpLogicalNotEqual:spv::Op::OpBitwiseXor;
                break;
            case Instruction::And: case Instruction::Or:
                if (i.getType()->isIntegerTy(1))
                    operation=i.getOpcode()==Instruction::And?spv::Op::OpLogicalAnd:spv::Op::OpLogicalOr;
                else {
                    renderRequire(width || i.getType()->getScalarType()->isIntegerTy(32),
                                  "AIR graphics unsupported bitwise operation width");
                    operation=i.getOpcode()==Instruction::And?spv::Op::OpBitwiseAnd:spv::Op::OpBitwiseOr;
                }
                break;
            default: reject("unsupported AIR graphics arithmetic"); return;
            }
            auto lhs=value(binary->getOperand(0)),rhs=value(binary->getOperand(1));
            if (width && (operation==spv::Op::OpSDiv || operation==spv::Op::OpSRem || operation==spv::Op::OpShiftRightArithmetic)) {
                lhs=signExtend(lhs,width);
                if (operation!=spv::Op::OpShiftRightArithmetic) rhs=signExtend(rhs,width);
            }
            Words::op(w.functions,operation,{type(i.getType()),id,lhs,rhs});
            values[binary]=width ? maskNarrow(id,width) : id;
            return;
        }
        reject(std::string("unsupported AIR graphics LLVM opcode: ")+i.getOpcodeName());
    }
    static bool crossesSelection(const Function &fn,const DominatorTree &dom,const PostDominatorTree &postdom) {
        for (const auto &from:fn) {
            for (const auto *to:successors(&from)) {
                for (auto *node=dom.getNode(&from);node && !dom.dominates(node->getBlock(),to);node=node->getIDom()) {
                    const auto *header=node->getBlock();
                    if (!isa<CondBrInst>(header->getTerminator())) continue;
                    const auto *end=postdom.getNode(header)->getIDom();
                    const auto *join=end?end->getBlock():nullptr;
                    if (join && join!=to && !dom.dominates(join,&from)) return true;
                }
            }
        }
        return false;
    }
public:
    explicit RenderLower(const RenderLayout &source):layout(source) {}
    RenderCode emit() {
        PostDominatorTree postdom(*layout.fn);
        DominatorTree dt(*layout.fn);
        LoopInfo loops(dt);
        // Short-circuit paths may enter a sibling branch before their shared
        // join. A different label order cannot make that SPIR-V exit legal.
        if (loops.empty() && llvm::all_of(*layout.fn,[](const BasicBlock &block) {
                return isa<BranchInst,ReturnInst>(block.getTerminator());
            }) && crossesSelection(*layout.fn,dt,postdom)) {
            structurizeSelections(*layout.fn);
            dt.recalculate(*layout.fn);
            postdom.recalculate(*layout.fn);
        }
        ReversePostOrderTraversal<Function *> order(layout.fn);
        renderRequire(size_t(std::distance(order.begin(),order.end()))==layout.fn->size(),
                      "unreachable AIR graphics block");
        std::set<const BasicBlock *> seen;
        dominators=&dt;
        std::map<BasicBlock *, BasicBlock *> loopExits;
        for (auto *loop : loops) {
            auto *header=loop->getHeader();
            auto *exit=loop->getUniqueExitBlock();
            renderRequire(loop->getNumBlocks()==1 && loop->getLoopLatch()==header &&
                          loop->getSubLoops().empty() && exit,
                          "AIR graphics loops require a single-block natural loop with one exit");
            auto *branch=dyn_cast<BranchInst>(header->getTerminator());
            renderRequire(branch && branch->isConditional() &&
                          ((branch->getSuccessor(0)==header)+(branch->getSuccessor(1)==header))==1,
                          "AIR graphics natural loop requires a conditional exit");
            loopExits.emplace(header,exit);
        }
        for (auto *block:order) labels.emplace(block,w.id());
        for (auto &[header,exit] : loopExits)
            loopMerges.emplace(header,labels.at(exit));
        for (auto *block:order) {
            seen.insert(block);
            for (auto *successor:successors(block))
                renderRequire(!seen.contains(successor) || successor==block,"AIR graphics irreducible CFG unsupported");
            auto *terminator=block->getTerminator();
            if ((isa<CondBrInst>(terminator) || isa<SwitchInst>(terminator)) && !loopMerges.count(block)) {
                auto *node=postdom.getNode(block);
                auto *dom=node && node->getIDom()?node->getIDom()->getBlock():nullptr;
                renderRequire(dom,"AIR graphics condition requires a postdominating merge");
                naturalMerges.emplace(block,dom);
                auto &claimants=mergeClaimants[dom];
                if (claimants.empty()) merges.emplace(block,labels.at(dom));
                else {
                    const BasicBlock *enclosing=nullptr;
                    for (auto *header:processedHeaders)
                        if (inside(header,block)) enclosing=header;
                    renderRequire(enclosing,"AIR graphics shared join has no enclosing selection");
                    merges.emplace(block,w.id());
                    fakeMerges.push_back({merges.at(block),merges.at(enclosing),{},{}});
                    fakeByLabel.emplace(merges.at(block),&fakeMerges.back());
                }
                claimants.push_back(block);
                processedHeaders.push_back(block);
            } else renderRequire(isa<BranchInst>(terminator) || isa<ReturnInst>(terminator),
                                 "AIR graphics terminator unsupported");
        }
        uint32_t input=uint32_t(spv::StorageClass::Input),output=uint32_t(spv::StorageClass::Output);
        Words::op(w.cap,spv::Op::OpCapability,{uint32_t(spv::Capability::Shader)});
        Words::op(w.memory,spv::Op::OpMemoryModel,{uint32_t(spv::AddressingModel::Logical),uint32_t(spv::MemoryModel::GLSL450)});
        Words::op(w.types,spv::Op::OpTypeVoid,{tVoid});
        Words::op(w.types,spv::Op::OpTypeFloat,{tFloat,32});
        Words::op(w.types,spv::Op::OpTypeInt,{tInt,32,1});
        Words::op(w.types,spv::Op::OpTypeInt,{tUint,32,0});
        Words::op(w.types,spv::Op::OpTypeFunction,{tFunction,tVoid});
        if (layout.vertexId) {
            vertexBuiltin=variable(input,tInt,true);
            decorate(vertexBuiltin,spv::Decoration::BuiltIn,uint32_t(spv::BuiltIn::VertexIndex));
        }
        if (!layout.vertex && llvm::any_of(layout.inputs,[](const RenderIO &arg){return arg.deviceAccess&MINE_AIR_WRITE;})) {
            helperInvocation=variable(input,type(Type::getInt1Ty(*layout.context)),true);
            decorate(helperInvocation,spv::Decoration::BuiltIn,uint32_t(spv::BuiltIn::HelperInvocation));
        }
        Words::op(w.functions,spv::Op::OpFunction,{tVoid,fn,0,tFunction});
        Words::op(w.functions,spv::Op::OpLabel,{labels.at(&layout.fn->getEntryBlock())});
        for(auto *block:order)for(auto &instruction:*block)if(auto *allocation=dyn_cast<AllocaInst>(&instruction)){
            renderRequire(block==&layout.fn->getEntryBlock()&&!allocation->isArrayAllocation()&&
                layout.module->getDataLayout().getTypeAllocSize(allocation->getAllocatedType()).getKnownMinValue()<=4096,
                "AIR graphics local allocations require bounded static entry storage");
            auto element=localType(allocation->getAllocatedType()),id=w.id();
            Words::op(w.functions,spv::Op::OpVariable,{pointer(local,element),id,local});
            values[allocation]=id;
            localPointees[allocation]=allocation->getAllocatedType();
        }
        if (layout.vertexId) {
            uint32_t signedId=w.id(),unsignedId=w.id();
            Words::op(w.functions,spv::Op::OpLoad,{tInt,signedId,vertexBuiltin});
            Words::op(w.functions,spv::Op::OpBitcast,{tUint,unsignedId,signedId});
            values[layout.vertexId]=unsignedId;
        }
        for (unsigned i=0;i<layout.inputs.size();i++) {
            auto &io=layout.inputs[i];
            auto *arg=layout.fn->getArg(i);
            if (io.argument.kind) {
                result.arguments.push_back(io.argument);
                result.argumentMembers.push_back(io.argumentMembers);
            }
            if (io.kind==MINE_MSL_BUFFER || io.kind==MINE_MSL_DEVICE_STORAGE_BUFFER) bindBuffer(arg,io);
            if (io.kind==RenderVertexBuffer) storageBuffer(arg,io);
            if (io.kind==MINE_MSL_SAMPLED_IMAGE_2D || io.kind==MINE_MSL_SAMPLER) bindSampled(arg,io);
            if (io.kind!=MINE_MSL_INPUT && io.kind!=RenderFragmentPosition && io.kind!=RenderPointCoord) continue;
            auto element=type(io.type),var=variable(input,element,true),id=w.id();
            if(io.kind==RenderFragmentPosition)decorate(var,spv::Decoration::BuiltIn,uint32_t(spv::BuiltIn::FragCoord));
            else if(io.kind==RenderPointCoord)decorate(var,spv::Decoration::BuiltIn,uint32_t(spv::BuiltIn::PointCoord));
            else decorate(var,spv::Decoration::Location,io.location);
            Words::op(w.functions,spv::Op::OpLoad,{element,id,var});
            values[arg]=id;
            if(io.kind==MINE_MSL_INPUT)result.resources.push_back({io.kind,io.location,0,floatLanes(io.type),0,0,0,0});
        }
        for (auto &io:layout.outputs) {
            auto var=variable(output,type(attachmentType(io)),true);
            if (io.kind==MINE_MSL_POSITION) decorate(var,spv::Decoration::BuiltIn,uint32_t(spv::BuiltIn::Position));
            else if (io.kind==MINE_MSL_POINT_SIZE) decorate(var,spv::Decoration::BuiltIn,uint32_t(spv::BuiltIn::PointSize));
            else decorate(var,spv::Decoration::Location,io.location);
            outputVars.push_back(var);
            result.resources.push_back({io.kind,io.location,0,renderOutputType(io.type),0,0,0,0});
        }
        if (layout.vertex && llvm::none_of(layout.outputs,[](const auto &out){return out.kind==MINE_MSL_POINT_SIZE;})) {
            defaultPointSize=variable(output,tFloat,true);
            decorate(defaultPointSize,spv::Decoration::BuiltIn,uint32_t(spv::BuiltIn::PointSize));
            result.resources.push_back({MINE_MSL_POINT_SIZE,0,0,MINE_MSL_F32,0,0,0,0});
        }
        auto stage=layout.vertex?spv::ExecutionModel::Vertex:spv::ExecutionModel::Fragment;
        std::vector<uint32_t> entry{uint32_t(stage),fn};
        auto name=Words::string(layout.name);
        entry.insert(entry.end(),name.begin(),name.end());
        entry.insert(entry.end(),interfaces.begin(),interfaces.end());
        Words::op(w.entry,spv::Op::OpEntryPoint,entry);
        if (!layout.vertex) Words::op(w.entry,spv::Op::OpExecutionMode,{fn,uint32_t(spv::ExecutionMode::OriginUpperLeft)});
        for (auto *block:order) {
            if (block!=&layout.fn->getEntryBlock())
                Words::op(w.functions,spv::Op::OpLabel,{labels.at(block)});
            for (auto &i:*block) instruction(i);
        }
        for (auto &fake:fakeMerges) {
            Words::op(w.functions,spv::Op::OpLabel,{fake.label});
            for (const auto &phi:fake.phis) Words::op(w.functions,spv::Op::OpPhi,phi);
            Words::op(w.functions,spv::Op::OpBranch,{fake.target});
        }
        if (layout.vertex && !variablePointSize)
            for (auto &resource:result.resources)
                if (resource.kind==MINE_MSL_POINT_SIZE) resource.reserved=MINE_MSL_POINT_SIZE_DEFAULT;
        Words::op(w.functions,spv::Op::OpFunctionEnd,{});
        emitMaskedStoreFunctions();
        for (auto [arg,index]:deviceResources)
            if ((layout.inputs[arg->getArgNo()].deviceAccess&MINE_AIR_WRITE) &&
                !(result.resources[index].reserved&MINE_MSL_DEVICE_WRITABLE))
                Words::op(w.annotations,spv::Op::OpDecorate,
                          {bufferVars.at(arg),uint32_t(spv::Decoration::NonWritable)});
        w.functions.insert(w.functions.end(),integerHalfBody.begin(),integerHalfBody.end());
        result.words=w.finish();
        result.entry=layout.name;
        std::string message;
        auto status=validateSpirv(result.words.data(),result.words.size(),&message);
        if (status!=SPV_SUCCESS) {
            if (auto *path=getenv("MINE_AIR_RENDER_DUMP"))
                if (auto *file=fopen(path,"wb")) {
                    fwrite(result.words.data(),4,result.words.size(),file);
                    fclose(file);
                }
            throw Failure(MINE_AIR_SPIRV_INVALID,"AIR graphics SPIR-V: "+message);
        }
        return std::move(result);
    }
};
}

struct RenderPairData {
    std::shared_ptr<const RenderCode> vertex, fragment;

    const RenderCode *stage(uint32_t kind) const {
        if (kind == MINE_MSL_VERTEX) return vertex.get();
        if (kind == MINE_MSL_FRAGMENT) return fragment.get();
        return nullptr;
    }
};
struct mine_air_render_pair { std::shared_ptr<const RenderPairData> data; };
struct RenderPairKey {
    Fingerprint vertex, fragment;
    std::string vEntry, fEntry;
    bool operator==(const RenderPairKey &o) const {
        return vertex == o.vertex && fragment == o.fragment && vEntry == o.vEntry && fEntry == o.fEntry;
    }
};
struct RenderPairKeyHash {
    size_t operator()(const RenderPairKey &k) const {
        size_t h = size_t(k.vertex.a ^ k.fragment.a ^ k.vertex.b ^ k.fragment.b ^ k.vertex.size ^ k.fragment.size);
        h ^= std::hash<std::string>{}(k.vEntry);
        h ^= std::hash<std::string>{}(k.fEntry) * 0x9e3779b97f4a7c15ull;
        return h;
    }
};
struct CachedRender {
    std::shared_ptr<const RenderPairData> data;
    uint64_t lastUse = 0;
};
struct VertexStageKey {
    Fingerprint fp;
    std::string entry;
    bool operator==(const VertexStageKey &o) const { return fp == o.fp && entry == o.entry; }
};
struct VertexStageKeyHash {
    size_t operator()(const VertexStageKey &k) const {
        return size_t(k.fp.a ^ k.fp.b ^ k.fp.size) ^ std::hash<std::string>{}(k.entry);
    }
};
struct VertexVarying {
    std::string semantic;
    unsigned lanes = 0, location = 0;
    bool operator==(const VertexVarying &) const = default;
};
struct VertexStage {
    RenderCode code;
    std::vector<VertexVarying> varyings;
};
struct CachedVertexStage {
    std::shared_ptr<const VertexStage> stage;
    uint64_t lastUse = 0;
};
struct FragmentStageKey {
    Fingerprint fp;
    std::string entry;
    std::vector<VertexVarying> inputs;
    bool operator==(const FragmentStageKey &) const = default;
};
struct FragmentStageKeyHash {
    size_t operator()(const FragmentStageKey &k) const {
        size_t hash = size_t(k.fp.a ^ k.fp.b ^ k.fp.size) ^ std::hash<std::string>{}(k.entry);
        for (const auto &input : k.inputs) {
            hash = hash * 0x9e3779b97f4a7c15ull ^ std::hash<std::string>{}(input.semantic);
            hash = hash * 0x9e3779b97f4a7c15ull ^ (input.location * 31 + input.lanes);
        }
        return hash;
    }
};
struct CachedFragmentStage {
    std::shared_ptr<const RenderCode> code;
    uint64_t lastUse = 0;
};
constexpr size_t maxRenderTemplates = 512;
static std::mutex renderTemplatesMutex;
static std::unordered_map<RenderPairKey, CachedRender, RenderPairKeyHash> renderTemplates;
static std::unordered_map<VertexStageKey, CachedVertexStage, VertexStageKeyHash> vertexStages;
static std::unordered_map<FragmentStageKey, CachedFragmentStage, FragmentStageKeyHash> fragmentStages;
static uint64_t renderTemplateClock = 0;
static Fingerprint renderIdentity(const mine_air_render_input *input) {
    // HASH tags in metallib containers need not match the actual AIR bytes.
    const auto hash = llvm::xxh3_128bits(static_cast<const uint8_t *>(input->bytes), input->byte_count);
    return {hash.low64, hash.high64, input->byte_count};
}
extern "C" int mine_air_render_input_attributes(const mine_air_render_input *input,uint32_t stage,
        mine_shader_input_attribute *attributes,size_t capacity,size_t *count,char *message,size_t messageCapacity) {
    if (count) *count=0;
    diag(message,messageCapacity,"");
    try {
        if (!input||!input->bytes||!input->byte_count||!input->entry||!*input->entry||
            !attributes||!count||(stage!=MINE_MSL_VERTEX&&stage!=MINE_MSL_FRAGMENT))
            throw Failure(MINE_AIR_INVALID,"invalid AIR stage input query");
        RenderLayout layout;
        readRenderModule(layout,*input);
        bool vertex=stage==MINE_MSL_VERTEX;
        const auto &entry=renderEntry(*layout.module,*layout.fn,vertex);
        const auto *args=node(entry.getOperand(2));
        std::vector<mine_shader_input_attribute> result;
        std::set<unsigned> seen;
        for (const auto &value:args->operands()) {
            const auto &md=*node(value);
            renderRequire(md.getNumOperands()>=2,"short AIR graphics argument metadata");
            if (mdstr(md.getOperand(1))!=(vertex?"air.vertex_input":"air.fragment_input")) continue;
            unsigned arg=number(md.getOperand(0),"stage input argument");
            renderRequire(arg<layout.fn->arg_size(),"invalid AIR stage input argument");
            mine_shader_input_attribute attribute{};
            // Fragment varyings normally name a semantic rather than a fixed
            // index. Assign those inputs their declared stage order.
            if (vertex || renderProperty(md,"air.location_index"))
                attribute.index=renderSlot(md,31);
            else
                attribute.index=result.size();
            renderRequire(seen.insert(attribute.index).second,"duplicate AIR stage input");
            attribute.data_type=renderDataType(renderStringProperty(md,"air.arg_type_name"));
            attribute.active=!renderTag(md,"air.arg_unused") && !layout.fn->getArg(arg)->use_empty();
            auto name=renderStringProperty(md,"air.arg_name");
            renderRequire(!name.empty() && name.size()<sizeof(attribute.name) && name.find('\0')==std::string::npos,
                          "invalid AIR stage input name");
            memcpy(attribute.name,name.data(),name.size());
            result.push_back(attribute);
        }
        if (result.size()>capacity)
            throw Failure(MINE_AIR_INVALID,"stage input output capacity is too small");
        std::copy(result.begin(),result.end(),attributes);
        *count=result.size();
        return MINE_AIR_OK;
    } catch (const Failure &e) {
        diag(message,messageCapacity,e.what());
        return e.code;
    } catch (const std::exception &e) {
        diag(message,messageCapacity,e.what());
        return MINE_AIR_INTERNAL;
    }
}
extern "C" int mine_air_render_compile_pair(const mine_air_render_input *vertex,const mine_air_render_input *fragment,
                                             mine_air_render_pair **out,char *message,size_t capacity) {
    if (out) *out=nullptr;
    diag(message,capacity,"");
    try {
        auto valid=[](const mine_air_render_input *i){return i&&i->bytes&&i->byte_count&&i->entry&&*i->entry;};
        if (!out||!valid(vertex)||(fragment&&!valid(fragment))) throw Failure(MINE_AIR_INVALID,"invalid AIR graphics pair arguments");
        RenderPairKey key{renderIdentity(vertex), fragment?renderIdentity(fragment):Fingerprint{}, vertex->entry, fragment?fragment->entry:""};
        VertexStageKey vertexKey{key.vertex, key.vEntry};
        {
            std::lock_guard lock(renderTemplatesMutex);
            auto hit = renderTemplates.find(key);
            if (hit != renderTemplates.end()) {
                hit->second.lastUse = ++renderTemplateClock;
                *out = new mine_air_render_pair{hit->second.data};
                return MINE_AIR_OK;
            }
        }
        std::shared_ptr<const VertexStage> vertexStage;
        {
            std::lock_guard lock(renderTemplatesMutex);
            auto hit = vertexStages.find(vertexKey);
            if (hit != vertexStages.end()) {
                hit->second.lastUse = ++renderTemplateClock;
                vertexStage = hit->second.stage;
            }
        }
        if (!vertexStage) {
            auto parsed = parseRender(*vertex, true);
            auto built = std::make_shared<VertexStage>();
            for (const auto &output : parsed.outputs)
                if (output.kind == MINE_MSL_OUTPUT)
                    built->varyings.push_back({output.semantic, floatLanes(output.type), output.location});
            built->code = RenderLower(parsed).emit();
            std::lock_guard lock(renderTemplatesMutex);
            auto hit = vertexStages.find(vertexKey);
            if (hit == vertexStages.end()) {
                evictOldest(vertexStages, maxRenderTemplates);
                hit = vertexStages.emplace(std::move(vertexKey), CachedVertexStage{built, 0}).first;
            }
            hit->second.lastUse = ++renderTemplateClock;
            vertexStage = hit->second.stage;
        }
        auto payload = std::make_shared<RenderPairData>();
        payload->vertex = std::shared_ptr<const RenderCode>(vertexStage, &vertexStage->code);
        if (fragment) {
            // AIR fragment location assignments depend on the vertex outputs.
            // Compatible vertex stages can use one validated fragment module.
            const auto &varyings = vertexStage->varyings;
            FragmentStageKey fragmentKey{key.fragment, key.fEntry, varyings};
            {
                std::lock_guard lock(renderTemplatesMutex);
                auto hit = fragmentStages.find(fragmentKey);
                if (hit != fragmentStages.end()) {
                    hit->second.lastUse = ++renderTemplateClock;
                    payload->fragment = hit->second.code;
                }
            }
            if (!payload->fragment) {
                auto parsed = parseRender(*fragment, false);
                std::set<std::string> seen;
                for (auto &input : parsed.inputs) {
                    if (input.kind != MINE_MSL_INPUT) continue;
                    renderRequire(seen.insert(input.semantic).second, "duplicate AIR fragment varying semantic");
                    auto found = std::ranges::find(varyings, input.semantic, &VertexVarying::semantic);
                    renderRequire(found != varyings.end() && found->lanes == floatLanes(input.type),
                                  "AIR vertex and fragment varying semantics or types differ");
                    input.location = found->location;
                }
                auto built = std::make_shared<RenderCode>(RenderLower(parsed).emit());
                std::lock_guard lock(renderTemplatesMutex);
                auto hit = fragmentStages.find(fragmentKey);
                if (hit == fragmentStages.end()) {
                    evictOldest(fragmentStages, maxRenderTemplates);
                    hit = fragmentStages.emplace(std::move(fragmentKey), CachedFragmentStage{built, 0}).first;
                }
                hit->second.lastUse = ++renderTemplateClock;
                payload->fragment = hit->second.code;
            }
        }
        {
            std::lock_guard lock(renderTemplatesMutex);
            auto hit = renderTemplates.find(key);
            if (hit != renderTemplates.end()) {
                hit->second.lastUse = ++renderTemplateClock;
                *out = new mine_air_render_pair{hit->second.data};
                return MINE_AIR_OK;
            } else {
                evictOldest(renderTemplates, maxRenderTemplates);
                renderTemplates.emplace(std::move(key), CachedRender{payload, ++renderTemplateClock});
            }
        }
        *out=new mine_air_render_pair{std::move(payload)};
        return MINE_AIR_OK;
    } catch (const Failure &e) {
        diag(message,capacity,e.what());
        return e.code;
    } catch (const std::exception &e) {
        diag(message,capacity,e.what());
        return MINE_AIR_INTERNAL;
    }
}
extern "C" int mine_air_render_pair_stage(const mine_air_render_pair *pair,uint32_t stage,mine_air_render_stage *out) {
    if (!pair||!pair->data||!out||(stage!=MINE_MSL_VERTEX&&stage!=MINE_MSL_FRAGMENT)) return MINE_AIR_INVALID;
    const auto *code = pair->data->stage(stage);
    *out = code ? mine_air_render_stage{code->words.data(), code->words.size(), code->resources.data(),
                                        code->resources.size(), code->entry.c_str()}
                : mine_air_render_stage{nullptr, 0, nullptr, 0, ""};
    return MINE_AIR_OK;
}
extern "C" const mine_shader_argument *mine_air_render_pair_arguments(const mine_air_render_pair *pair,uint32_t stage,size_t *n) {
    const RenderCode *code = pair ? pair->data->stage(stage) : nullptr;
    if (n) *n=code?code->arguments.size():0;
    return code?code->arguments.data():nullptr;
}
extern "C" const mine_shader_member *mine_air_render_pair_argument_members(const mine_air_render_pair *pair,uint32_t stage,size_t index,size_t *n) {
    const RenderCode *code = pair ? pair->data->stage(stage) : nullptr;
    const auto *members=code&&index<code->argumentMembers.size()?&code->argumentMembers[index]:nullptr;
    if (n) *n=members?members->size():0;
    return members?members->data():nullptr;
}
extern "C" void mine_air_render_pair_destroy(mine_air_render_pair *pair) { delete pair; }

struct RenderSpecializationData {
    std::vector<char> bytes;
    std::string entry;
};
struct mine_air_render_specialization {
    std::shared_ptr<const RenderSpecializationData> data;
};
namespace {
struct SpecializationKey {
    VertexStageKey shader;
    std::string constants;
    bool operator==(const SpecializationKey &) const = default;
};
struct CachedSpecialization {
    SpecializationKey key;
    std::shared_ptr<const RenderSpecializationData> data;
    size_t bytes;
};
constexpr size_t maxSpecializations = 128;
constexpr size_t maxSpecializationBytes = 16 * 1024 * 1024;
std::mutex specializationMutex;
std::list<CachedSpecialization> specializationCache;
size_t specializationCacheBytes = 0;

// Accessed with specializationMutex held. A returned handle still owns its
// bitcode after the compiler evicts this entry.
std::shared_ptr<const RenderSpecializationData> findSpecialization(const SpecializationKey &key) {
    const auto found = std::ranges::find(specializationCache, key, &CachedSpecialization::key);
    if (found == specializationCache.end()) return {};
    specializationCache.splice(specializationCache.begin(), specializationCache, found);
    return found->data;
}

void validateRenderConstant(const mine_shader_constant &value) {
    auto bytes=mine_shader_constant_type_size(value.data_type);
    if (value.struct_size!=sizeof(value) || value.abi_version!=MINE_SHADER_CONSTANT_ABI ||
        (value.flags&~MINE_SHADER_CONSTANT_NAMED) || value.reserved[0] || value.reserved[1] ||
        !bytes || value.byte_count!=bytes || !std::memchr(value.name,0,sizeof(value.name)) ||
        ((value.flags&MINE_SHADER_CONSTANT_NAMED)?!value.name[0]:value.index>65535))
        throw Failure(MINE_AIR_INVALID,"invalid typed AIR function constant record");
}
Constant *renderConstantValue(Type *type,const uint8_t *bytes,bool boolean) {
    if (auto *vector=dyn_cast<FixedVectorType>(type)) {
        auto *scalar=vector->getElementType();
        auto stride=(scalar->getPrimitiveSizeInBits().getFixedValue()+7)/8;
        SmallVector<Constant *,4> values;
        for (unsigned lane=0;lane<vector->getNumElements();++lane)
            values.push_back(renderConstantValue(scalar,bytes+lane*stride,boolean));
        return ConstantVector::get(values);
    }
    auto width=type->getPrimitiveSizeInBits().getFixedValue();
    renderRequire(width && width<=64,"unsupported AIR function constant scalar type");
    uint64_t bits=0;
    for (unsigned byte=0;byte<(width+7)/8;++byte) bits|=uint64_t(bytes[byte])<<(byte*8);
    if (type->isIntegerTy()) return ConstantInt::get(type,boolean?uint64_t(bits!=0):bits);
    if (type->isFloatTy()) return ConstantFP::get(type->getContext(),APFloat(APFloat::IEEEsingle(),APInt(32,bits)));
    if (type->isHalfTy()) return ConstantFP::get(type->getContext(),APFloat(APFloat::IEEEhalf(),APInt(16,bits)));
    reject("unsupported AIR function constant scalar type");
    return nullptr;
}
void resolveRenderConditionalArguments(RenderLayout &layout,StringRef stage,const MDNode &entry) {
    auto *list=layout.module->getNamedMetadata(stage);
    auto *arguments=node(entry.getOperand(2));
    SmallVector<Metadata *,16> resolved;
    for (const auto &operand:arguments->operands()) {
        auto *argument=node(operand);
        if (!renderTag(*argument,"air.function_constant")) {
            resolved.push_back(argument);
            continue;
        }
        renderRequire(argument->getNumOperands()>=4 && mdstr(argument->getOperand(1))=="air.function_constant",
                      "unsupported AIR conditional argument metadata");
        auto index=number(argument->getOperand(0),"conditional graphics argument");
        auto *predicate=node(argument->getOperand(2));
        auto *value=predicate->getNumOperands()?dyn_cast<ValueAsMetadata>(predicate->getOperand(0)):nullptr;
        auto *global=value?dyn_cast<GlobalVariable>(value->getValue()):nullptr;
        auto found=layout.initializedGlobals.find(global);
        auto *state=found==layout.initializedGlobals.end()?nullptr:dyn_cast<ConstantInt>(found->second);
        renderRequire(index<layout.fn->arg_size() && state && (state->isZero() || state->isOne()),
                      "AIR conditional resource predicate is unresolved");
        auto *arg=layout.fn->getArg(index);
        renderRequire(!state->isZero() || arg->use_empty(),"absent AIR conditional resource still has an LLVM use");
        SmallVector<Metadata *,32> fields{argument->getOperand(0)};
        for (unsigned field=3;field<argument->getNumOperands();++field) fields.push_back(argument->getOperand(field));
        if (arg->use_empty()) fields.push_back(MDString::get(*layout.context,"air.arg_unused"));
        resolved.push_back(MDNode::get(*layout.context,fields));
    }
    auto *updated=MDNode::get(*layout.context,{entry.getOperand(0),entry.getOperand(1),MDNode::get(*layout.context,resolved)});
    for (unsigned index=0;index<list->getNumOperands();++index)
        if (list->getOperand(index)==&entry) { list->setOperand(index,updated); return; }
    reject("AIR specialization lost its graphics entry metadata");
}
}
static std::shared_ptr<RenderSpecializationData> serializeRenderStage(const Module &module, StringRef entry) {
    auto result=std::make_shared<RenderSpecializationData>();
    SmallVector<char,0> bytes;
    raw_svector_ostream output(bytes);
    WriteBitcodeToFile(module,output);
    result->bytes.assign(bytes.begin(),bytes.end());
    result->entry=entry.str();
    return result;
}

static bool compatibleAirTarget(const Module &stage,const Module &provider) {
    const auto &a=stage.getTargetTriple(), &b=provider.getTargetTriple();
    auto air64=[](StringRef name) {
        if (name=="air64") return true;
        return name.consume_front("air64_v") && !name.empty() &&
            llvm::all_of(name,[](char c){return c>='0' && c<='9';});
    };
    return stage.getDataLayout()==provider.getDataLayout() &&
        (a==b || (air64(a.getArchName()) && air64(b.getArchName()) &&
                  a.getVendor()==b.getVendor() && a.getOS()==b.getOS() &&
                  a.getEnvironment()==b.getEnvironment()));
}

// Identified structs receive distinct LLVM names when parsed into the same
// context. Compare their actual fields; opaque pointers retain their address space.
static bool matchingAirLinkType(Type *a,Type *b) {
    if (a==b) return true;
    if (a->getTypeID()!=b->getTypeID() || a->getNumContainedTypes()!=b->getNumContainedTypes()) return false;
    if (auto *record=dyn_cast<StructType>(a)) {
        auto *other=cast<StructType>(b);
        if (record->isOpaque() || other->isOpaque() || record->isPacked()!=other->isPacked()) return false;
    } else if (auto *array=dyn_cast<ArrayType>(a)) {
        if (array->getNumElements()!=cast<ArrayType>(b)->getNumElements()) return false;
    } else if (auto *vector=dyn_cast<VectorType>(a)) {
        if (vector->getElementCount()!=cast<VectorType>(b)->getElementCount()) return false;
    } else if (auto *fn=dyn_cast<FunctionType>(a)) {
        if (fn->isVarArg()!=cast<FunctionType>(b)->isVarArg()) return false;
    } else return false;
    for (unsigned i=0;i<a->getNumContainedTypes();++i)
        if (!matchingAirLinkType(a->getContainedType(i),b->getContainedType(i))) return false;
    return true;
}

extern "C" int mine_air_render_link(const mine_air_render_input *stage,const mine_air_link_input *providers,
        size_t count,mine_air_render_specialization **out,char *message,size_t capacity) {
    if (out) *out=nullptr;
    diag(message,capacity,"");
    try {
        if (!out || !stage || !stage->entry || !*stage->entry || !stage->bytes || !stage->byte_count ||
            (count && !providers) || count>SIZE_MAX/sizeof(*providers))
            throw Failure(MINE_AIR_INVALID,"invalid AIR graphics link arguments");
        std::string diagnostics;
        RenderLayout layout;
        readRenderModule(layout,*stage);
        layout.context->setDiagnosticHandlerCallBack([](const DiagnosticInfo *error,void *opaque) {
            if (error->getSeverity()!=DS_Error) return;
            raw_string_ostream stream(*static_cast<std::string *>(opaque));
            DiagnosticPrinterRawOStream printer(stream);
            error->print(printer);
        },&diagnostics);
        auto &dest=*layout.module;
        std::set<std::string> originalDefinitions;
        for (auto &fn:llvm::make_early_inc_range(dest)) {
            if (!fn.isDeclaration()) originalDefinitions.insert(fn.getName().str());
            else if (fn.use_empty() && !fn.isUsedByMetadata()) fn.eraseFromParent();
        }

        std::vector<std::unique_ptr<Module>> modules;
        StringMap<size_t> exports;
        for (size_t i=0;i<count;++i) {
            const auto &provider=providers[i];
            if (!provider.bytes || !provider.byte_count)
                throw Failure(MINE_AIR_INVALID,"empty AIR graphics provider "+std::to_string(i));
            SMDiagnostic error;
            auto bytes=MemoryBuffer::getMemBufferCopy(StringRef(static_cast<const char *>(provider.bytes),
                                                                provider.byte_count),"AIR provider "+std::to_string(i));
            auto module=parseIR(bytes->getMemBufferRef(),error,*layout.context);
            if (!module) {
                raw_string_ostream stream(diagnostics);
                error.print("AIR graphics linker",stream);
                throw Failure(MINE_AIR_INVALID,stream.str());
            }
            raw_string_ostream validation(diagnostics);
            if (verifyModule(*module,&validation))
                throw Failure(MINE_AIR_INVALID,"invalid AIR provider "+std::to_string(i)+": "+validation.str());
            if (!compatibleAirTarget(dest,*module))
                reject("incompatible AIR provider target or data layout: "+module->getTargetTriple().str());
            module->setTargetTriple(dest.getTargetTriple());
            // Entry points, language version and compile options belong to the
            // consuming stage. Keep provider constant and sampler metadata.
            for (auto &md:llvm::make_early_inc_range(module->named_metadata())) {
                auto name=md.getName();
                if (name.starts_with("air.") && name!="air.sampler_states" && name!="air.function_constants")
                    module->eraseNamedMetadata(&md);
            }
            for (auto &value:module->global_values())
                if (!value.isDeclaration() && !value.hasLocalLinkage())
                    exports.try_emplace(value.getName(),i);
            modules.push_back(std::move(module));
        }

        Linker linker(dest);
        for (;;) {
            size_t next=count;
            std::string symbol;
            for (auto &value:dest.global_values()) {
                if (!value.isDeclaration() || value.use_empty()) continue;
                auto source=exports.find(value.getName());
                if (source!=exports.end() && source->second<next) {
                    next=source->second;
                    symbol=value.getName().str();
                }
            }
            if (next==count) break;
            for (auto &decl:dest.global_values()) {
                if (!decl.isDeclaration() || decl.use_empty()) continue;
                auto *def=modules[next]->getNamedValue(decl.getName());
                if (!def || def->isDeclaration() || def->hasLocalLinkage()) continue;
                if (decl.getValueID()!=def->getValueID() || decl.getAddressSpace()!=def->getAddressSpace() ||
                    !matchingAirLinkType(decl.getValueType(),def->getValueType()))
                    reject("AIR graphics symbol signature mismatch: "+decl.getName().str());
            }
            if (linker.linkInModule(CloneModule(*modules[next]),Linker::LinkOnlyNeeded))
                throw Failure(MINE_AIR_INVALID,"AIR graphics provider "+std::to_string(next)+": "+diagnostics);
            auto *resolved=dest.getNamedValue(symbol);
            if (!resolved || resolved->isDeclaration()) reject("AIR graphics provider did not define "+symbol);
        }
        for (auto &fn:dest) {
            if (fn.isDeclaration()) {
                if (!fn.use_empty() && !fn.getName().starts_with("air.") && !fn.getName().starts_with("llvm."))
                    reject("unresolved AIR graphics function "+fn.getName().str()+" in "+stage->entry);
                continue;
            }
            for (auto &block:fn) for (auto &instruction:block) {
                auto *call=dyn_cast<CallBase>(&instruction);
                if (!call) continue;
                auto *callee=dyn_cast<Function>(call->getCalledOperand()->stripPointerCasts());
                if (callee && (callee->getFunctionType()!=call->getFunctionType() ||
                               callee->getCallingConv()!=call->getCallingConv()))
                    reject("AIR graphics function signature mismatch: "+callee->getName().str());
            }
            if (!originalDefinitions.contains(fn.getName().str())) fn.setLinkage(GlobalValue::InternalLinkage);
        }
        // Compute lowering takes a single entry body. Expand its imported
        // definitions before handing the linked bitcode to that compiler.
        if (auto *kernels=dest.getNamedMetadata("air.kernel")) {
            for (auto *record:kernels->operands()) {
                auto *value=record->getNumOperands()?dyn_cast<ValueAsMetadata>(record->getOperand(0)):nullptr;
                if (value && value->getValue()==layout.fn) {
                    inlineRenderHelpers(*layout.fn);
                    break;
                }
            }
        }
        raw_string_ostream verification(diagnostics);
        if (verifyModule(dest,&verification)) throw Failure(MINE_AIR_INVALID,"linked AIR graphics: "+verification.str());
        *out=new mine_air_render_specialization{serializeRenderStage(dest,stage->entry)};
        return MINE_AIR_OK;
    } catch (const Failure &error) {
        diag(message,capacity,error.what());return error.code;
    } catch (const std::exception &error) {
        diag(message,capacity,error.what());return MINE_AIR_INTERNAL;
    }
}
extern "C" int mine_air_render_specialize(const mine_air_render_input *input,const mine_shader_constant *values,
        size_t count,mine_air_render_specialization **out,char *message,size_t capacity) {
    if (out) *out=nullptr;
    diag(message,capacity,"");
    try {
        if (!input || !input->bytes || !input->byte_count || !input->entry || !*input->entry || !out ||
            (!values && count) || count>SIZE_MAX/sizeof(*values))
            throw Failure(MINE_AIR_INVALID,"invalid AIR render specialization arguments");
        std::map<uint32_t,const mine_shader_constant *> indexed;
        std::map<std::string,const mine_shader_constant *> named;
        for (size_t index=0;index<count;++index) {
            validateRenderConstant(values[index]);
            if (values[index].flags&MINE_SHADER_CONSTANT_NAMED) named[values[index].name]=&values[index];
            else indexed[values[index].index]=&values[index];
        }
        std::optional<SpecializationKey> cacheKey;
        if (indexed.size() + named.size() <= 32) {
            cacheKey.emplace(SpecializationKey{{renderIdentity(input), input->entry}, {}});
            std::string &key = cacheKey->constants;
            const auto appendWord = [&](uint32_t word) {
                key.append(reinterpret_cast<const char *>(&word), sizeof(word));
            };
            const auto appendConstant = [&](const mine_shader_constant *value) {
                appendWord(value->data_type);
                key.append(reinterpret_cast<const char *>(value->value), value->byte_count);
            };
            // The resolved maps are sorted and honor last assignment for
            // duplicate indexes/names. Ignore padding in the caller's records.
            appendWord(uint32_t(indexed.size()));
            for (const auto &[index, value] : indexed) {
                appendWord(index);
                appendConstant(value);
            }
            for (const auto &[name, value] : named) {
                key.append(name);
                key.push_back('\0');
                appendConstant(value);
            }
            std::lock_guard lock(specializationMutex);
            if (auto hit = findSpecialization(*cacheKey)) {
                *out = new mine_air_render_specialization{std::move(hit)};
                return MINE_AIR_OK;
            }
        }
        RenderLayout layout;
        readRenderModule(layout,*input);
        std::string verify;
        raw_string_ostream stream(verify);
        if (verifyModule(*layout.module,&stream)) throw Failure(MINE_AIR_INVALID,"LLVM verifier: "+stream.str());
        layout.vertex=false;
        if (auto *vertices=layout.module->getNamedMetadata("air.vertex"))
            for (auto *entry:vertices->operands()) {
                auto *function=entry->getNumOperands()?dyn_cast<ValueAsMetadata>(entry->getOperand(0)):nullptr;
                if (function && function->getValue()==layout.fn) layout.vertex=true;
            }
        std::set<const GlobalVariable *> defined;
        if (auto *constants=layout.module->getNamedMetadata("air.function_constants")) {
            for (auto *record:constants->operands()) {
                renderRequire(record->getNumOperands()>=4,"short AIR function constant metadata");
                auto *value=dyn_cast<ValueAsMetadata>(record->getOperand(0));
                auto *global=value?dyn_cast<GlobalVariable>(value->getValue()):nullptr;
                auto type=renderDataType(mdstr(record->getOperand(1)));
                auto name=mdstr(record->getOperand(2));
                auto index=number(record->getOperand(3),"function constant index");
                renderRequire(global && global->hasInitializer() && global->getAddressSpace()==2 &&
                              type && index<=65535,"invalid AIR function constant metadata");
                const mine_shader_constant *supplied=nullptr;
                if (auto found=indexed.find(index);found!=indexed.end()) supplied=found->second;
                else if (auto found=named.find(name);found!=named.end()) supplied=found->second;
                if (!supplied) continue;
                if (supplied->data_type!=type || supplied->byte_count!=
                    layout.module->getDataLayout().getTypeAllocSize(global->getValueType()).getFixedValue())
                    throw Failure(MINE_AIR_INVALID,"AIR function constant type or size does not match its declaration");
                global->setInitializer(renderConstantValue(global->getValueType(),supplied->value,type>=53 && type<=56));
                defined.insert(global);
            }
            StringRef stage=layout.vertex?"air.vertex":"air.fragment";
            auto *entry=airStageEntry(*layout.module,*layout.fn,stage);
            if (!entry) {
                stage="air.kernel";
                entry=airStageEntry(*layout.module,*layout.fn,stage);
            }
            renderRequire(entry,"AIR specialization requires pipeline stage metadata");
            initializeRenderConstants(layout,&defined,entry);
            resolveRenderConditionalArguments(layout,stage,*entry);
            layout.module->eraseNamedMetadata(constants);
        }
        auto result = serializeRenderStage(*layout.module,input->entry);
        std::shared_ptr<const RenderSpecializationData> payload = result;
        if (cacheKey) {
            const size_t weight = result->bytes.size() + result->entry.size() +
                                  cacheKey->shader.entry.size() + cacheKey->constants.size();
            if (weight <= maxSpecializationBytes) {
                std::lock_guard lock(specializationMutex);
                if (auto hit = findSpecialization(*cacheKey)) {
                    payload = std::move(hit);
                } else {
                    while (specializationCache.size() >= maxSpecializations ||
                           specializationCacheBytes > maxSpecializationBytes - weight) {
                        specializationCacheBytes -= specializationCache.back().bytes;
                        specializationCache.pop_back();
                    }
                    specializationCache.push_front({std::move(*cacheKey), payload, weight});
                    specializationCacheBytes += weight;
                }
            }
        }
        *out = new mine_air_render_specialization{std::move(payload)};
        return MINE_AIR_OK;
    } catch (const Failure &error) {
        diag(message,capacity,error.what());return error.code;
    } catch (const std::exception &error) {
        diag(message,capacity,error.what());return MINE_AIR_INTERNAL;
    }
}
extern "C" int mine_air_render_specialization_input(const mine_air_render_specialization *value,mine_air_render_input *out) {
    if (!value || !out) return MINE_AIR_INVALID;
    const auto &data = *value->data;
    *out={data.bytes.data(),data.bytes.size(),data.entry.c_str(),nullptr};
    return MINE_AIR_OK;
}
extern "C" void mine_air_render_specialization_destroy(mine_air_render_specialization *value) { delete value; }

