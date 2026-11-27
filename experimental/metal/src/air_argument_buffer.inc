// SPDX-License-Identifier: MIT -- AIR argument-buffer reflection.
namespace {
struct AirArgumentMember {
    mine_air_argument_buffer_member layout{};
    const MDNode *metadata{};
    uint32_t field_index{};
};
struct AirArgumentBuffer {
    mine_air_argument_buffer_info info{};
    std::vector<AirArgumentMember> members;
};

static unsigned argumentTagIndex(const MDNode &md,StringRef key) {
    for (unsigned i=0;i<md.getNumOperands();++i)
        if (mdstr(md.getOperand(i))==key) return i;
    return md.getNumOperands();
}
static void requireArgumentLayout(bool condition,const char *reason) {
    if (!condition) throw Failure(MINE_AIR_INVALID,std::string("AIR argument buffer: ")+reason);
}
static std::pair<uint32_t,uint32_t> argumentLocation(const MDNode &metadata) {
    unsigned i=argumentTagIndex(metadata,"air.location_index");
    requireArgumentLayout(i<metadata.getNumOperands() && metadata.getNumOperands()-i>=3,
                          "missing Metal ID or binding count");
    auto index=number(metadata.getOperand(i+1),"Metal argument ID");
    auto count=number(metadata.getOperand(i+2),"Metal argument ID count");
    requireArgumentLayout(count && count-1<=UINT32_MAX-index,"invalid Metal ID range");
    return {index,count};
}

static AirArgumentBuffer readAirArgumentBuffer(const MDNode &argument,const DataLayout &layout) {
    AirArgumentBuffer result;
    auto &info=result.info;
    info.encoded_length=renderProperty(argument,"air.arg_type_size").value_or(0);
    info.alignment=renderProperty(argument,"air.arg_type_align_size").value_or(0);
    auto encoded=renderProperty(argument,"air.buffer_size");
    requireArgumentLayout(info.encoded_length && (!encoded || *encoded==info.encoded_length) &&
                          info.alignment && (info.alignment&(info.alignment-1))==0,
                          "invalid encoded size or alignment");
    unsigned table=argumentTagIndex(argument,"air.struct_type_info");
    requireArgumentLayout(table<argument.getNumOperands() && argument.getNumOperands()-table>=2,
                          "missing structure member table");
    auto *fields=dyn_cast_or_null<MDNode>(argument.getOperand(table+1));
    requireArgumentLayout(fields,"invalid structure member table");
    uint64_t previousEnd=0;
    std::map<uint32_t,uint64_t> ids;
    for (unsigned field=0;field<fields->getNumOperands();field+=7) {
        requireArgumentLayout(fields->getNumOperands()-field>=7,"truncated structure member");
        if (mdstr(fields->getOperand(field+5))!="air.indirect_argument")
            reject("AIR argument buffer member lacks indirect argument metadata");
        auto *metadata=dyn_cast_or_null<MDNode>(fields->getOperand(field+6));
        requireArgumentLayout(metadata && metadata->getNumOperands()>=2,"invalid indirect member metadata");
        auto [index,count]=argumentLocation(*metadata);
        AirArgumentMember reflected{{},metadata,field/7};
        auto &member=reflected.layout;
        member.index=index;
        member.offset=number(fields->getOperand(field),"argument buffer byte offset");
        member.stride=number(fields->getOperand(field+1),"argument buffer element stride");
        auto array=number(fields->getOperand(field+2),"argument buffer array length");
        member.array_length=array?array:1;
        requireArgumentLayout(count==member.array_length && member.stride,
                              "inconsistent array length or stride");
        const uint64_t end=uint64_t(member.offset)+uint64_t(member.stride)*member.array_length;
        requireArgumentLayout(member.offset>=previousEnd && end<=info.encoded_length,
                              "overlapping or out-of-bounds member");
        previousEnd=end;
        auto next=ids.lower_bound(index);
        uint64_t endId=uint64_t(index)+count;
        requireArgumentLayout((next==ids.end() || next->first>=endId) &&
                              (next==ids.begin() || std::prev(next)->second<=index),"overlapping Metal IDs");
        ids.emplace_hint(next,index,endId);

        const auto kind=mdstr(metadata->getOperand(1));
        const auto read=renderTag(*metadata,"air.read") || renderTag(*metadata,"air.sample");
        const auto write=renderTag(*metadata,"air.write");
        const auto readWrite=renderTag(*metadata,"air.read_write");
        member.access=(read||readWrite?MINE_AIR_READ:0) | (write||readWrite?MINE_AIR_WRITE:0);
        if (kind=="air.buffer") {
            member.kind=MINE_AIR_ARGUMENT_BUFFER;
            member.data_type=60; // MTLDataTypePointer
            member.pointee_size=renderProperty(*metadata,"air.arg_type_size").value_or(0);
        } else if (kind=="air.texture") {
            member.kind=MINE_AIR_ARGUMENT_TEXTURE;
            member.data_type=58; // MTLDataTypeTexture
        } else if (kind=="air.sampler") {
            member.kind=MINE_AIR_ARGUMENT_SAMPLER;
            member.data_type=59; // MTLDataTypeSampler
            member.access=MINE_AIR_READ;
        } else if (kind=="air.indirect_constant") {
            member.kind=MINE_AIR_ARGUMENT_INLINE;
            member.access=MINE_AIR_READ;
            auto spelling=mdstr(fields->getOperand(field+3));
            member.data_type=renderDataType(spelling);
            if (!member.data_type && renderTag(*metadata,"air.struct_type_info")) member.data_type=1;
            if (!member.data_type) reject("unsupported AIR inline argument type: "+spelling);
        } else reject("unsupported AIR argument buffer member kind: "+kind);
        if (member.kind!=MINE_AIR_ARGUMENT_INLINE &&
            (member.stride!=layout.getPointerSize() || member.offset%member.stride))
            reject("unsupported AIR indirect resource handle size or alignment");
        result.members.push_back(reflected);
    }
    return result;
}
}

extern "C" int mine_air_argument_buffer_layout(const void *bytes,size_t length,const char *kernel,uint32_t bufferIndex,
        mine_air_argument_buffer_info *info,mine_air_argument_buffer_member *members,size_t capacity,
        size_t *count,char *diagnostic,size_t diagnosticCapacity) {
    if (info) *info={};
    if (count) *count=0;
    diag(diagnostic,diagnosticCapacity,"");
    try {
        if (!bytes || !length || !kernel || !*kernel || !info || !count || (!members && capacity))
            throw Failure(MINE_AIR_INVALID,"invalid AIR argument buffer query");
        LLVMContext context;
        SMDiagnostic error;
        auto input=MemoryBuffer::getMemBufferCopy(StringRef(static_cast<const char *>(bytes),length));
        auto module=parseIR(input->getMemBufferRef(),error,context);
        if (!module) {
            std::string text;
            raw_string_ostream stream(text);
            error.print("AIR argument buffer",stream);
            throw Failure(MINE_AIR_INVALID,stream.str());
        }
        auto *function=module->getFunction(kernel);
        auto *kernels=module->getNamedMetadata("air.kernel");
        if (kernels && function && !function->isDeclaration()) {
            for (auto *record:kernels->operands()) {
                requireArgumentLayout(record->getNumOperands()==3,"malformed kernel entry");
                auto *entry=dyn_cast_or_null<ValueAsMetadata>(record->getOperand(0));
                if (!entry || entry->getValue()!=function) continue;
                auto *arguments=dyn_cast_or_null<MDNode>(record->getOperand(2));
                requireArgumentLayout(arguments,"missing kernel argument list");
                for (auto &item:arguments->operands()) {
                    auto *arg=dyn_cast_or_null<MDNode>(item);
                    requireArgumentLayout(arg && arg->getNumOperands()>=2,"malformed kernel argument");
                    if (mdstr(arg->getOperand(1))!="air.indirect_buffer") continue;
                    auto [slot,slotCount]=argumentLocation(*arg);
                    if (slot!=bufferIndex) continue;
                    if (slotCount!=1) reject("arrays of AIR argument buffers are unsupported");
                    auto result=readAirArgumentBuffer(*arg,module->getDataLayout());
                    *info=result.info;
                    *count=result.members.size();
                    if (members) {
                        if (capacity<*count) throw Failure(MINE_AIR_INVALID,"AIR argument member capacity is too small");
                        for (size_t i=0;i<*count;++i) members[i]=result.members[i].layout;
                    }
                    return MINE_AIR_OK;
                }
                break;
            }
        }
        throw Failure(MINE_AIR_NOT_FOUND,"AIR kernel has no argument buffer at index "+std::to_string(bufferIndex));
    } catch (const Failure &error) {
        diag(diagnostic,diagnosticCapacity,error.what());return error.code;
    } catch (const std::exception &error) {
        diag(diagnostic,diagnosticCapacity,error.what());return MINE_AIR_INTERNAL;
    }
}
