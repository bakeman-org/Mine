// SPDX-License-Identifier: MIT -- retain the public AIR compute argument interface.
struct mine_air_kernel_reflection {
    std::vector<mine_shader_argument> arguments;
    std::vector<std::vector<mine_shader_member>> members;
};

extern "C" int mine_air_kernel_reflection_create(const mine_air_render_input *input,
    mine_air_kernel_reflection **out,char *message,size_t capacity) {
    if (out) *out=nullptr;
    diag(message,capacity,"");
    try {
        if (!input || !input->bytes || !input->byte_count || !input->entry || !out)
            throw Failure(MINE_AIR_INVALID,"invalid binary compute reflection input");
        RenderLayout layout;
        readRenderModule(layout,*input);
        const MDNode *arguments=nullptr;
        if (auto *kernels=layout.module->getNamedMetadata("air.kernel")) {
            for (auto *kernel:kernels->operands()) {
                if (kernel->getNumOperands()<3) continue;
                auto *fn=dyn_cast<ValueAsMetadata>(kernel->getOperand(0));
                if (fn && fn->getValue()==layout.fn) { arguments=node(kernel->getOperand(2)); break; }
            }
        }
        renderRequire(arguments,"missing AIR kernel argument metadata");
        auto result=std::make_unique<mine_air_kernel_reflection>();
        for (const auto &operand:arguments->operands()) {
            const auto &md=*node(operand.get());
            renderRequire(md.getNumOperands()>=2,"incomplete AIR kernel argument metadata");
            auto role=mdstr(md.getOperand(1));
            if (role=="air.thread_position_in_grid" || role=="air.thread_position_in_threadgroup" ||
                role=="air.thread_index_in_threadgroup" || role=="air.threadgroup_position_in_grid" ||
                role=="air.threads_per_threadgroup" || role=="air.threadgroups_per_grid" ||
                role=="air.threads_per_grid" || role=="air.dispatch_threads_per_threadgroup") continue;
            renderRequire(role=="air.buffer" || role=="air.indirect_buffer" || role=="air.texture",
                          "unsupported AIR compute reflection resource class");
            unsigned parameter=number(md.getOperand(0),"argument index");
            auto index=renderProperty(md,"air.location_index");
            auto name=renderStringProperty(md,"air.arg_name");
            auto type=renderStringProperty(md,"air.arg_type_name");
            renderRequire(parameter<layout.fn->arg_size() && index && !name.empty() && !type.empty(),
                          "binary compute reflection requires a declared binding, name and type");
            mine_shader_argument info{};
            info.index=*index;
            info.active=!layout.fn->getArg(parameter)->use_empty() && !renderTag(md,"air.arg_unused");
            renderReflectionName(info.name,name);
            std::vector<mine_shader_member> members;
            if (role=="air.buffer" && layout.fn->getArg(parameter)->getType()->isPointerTy() &&
                layout.fn->getArg(parameter)->getType()->getPointerAddressSpace()==3) {
                info.kind=MINE_MSL_THREADGROUP_MEMORY;
                info.alignment=renderProperty(md,"air.arg_type_align_size").value_or(0);
                info.data_type=renderDataType(type);
            } else if (role!="air.texture") {
                bool read=renderTag(md,"air.read") || renderTag(md,"air.read_write");
                bool write=renderTag(md,"air.write") || renderTag(md,"air.read_write");
                renderRequire(read || write,"missing AIR reflected buffer access");
                info.kind=write ? (read ? MINE_MSL_READ_WRITE_BUFFER : MINE_MSL_WRITE_ONLY_BUFFER) : MINE_MSL_BUFFER;
                if (role=="air.indirect_buffer") {
                    const auto binding=readAirArgumentBuffer(md,layout.module->getDataLayout());
                    info.byte_size=binding.info.encoded_length;
                    info.alignment=binding.info.alignment;
                    info.data_type=1; // MTLDataTypeStruct
                    auto fieldTable=argumentTagIndex(md,"air.struct_type_info");
                    const auto *fields=node(md.getOperand(fieldTable+1));
                    for (const auto &field:binding.members) {
                        mine_shader_member member{};
                        unsigned base=field.field_index*7;
                        member.offset=field.layout.offset;
                        member.data_type=field.layout.data_type;
                        member.array_length=number(fields->getOperand(base+2),"argument buffer member array length");
                        if (member.array_length) member.array_stride=field.layout.stride;
                        auto fieldName=mdstr(fields->getOperand(base+4));
                        renderRequire(!fieldName.empty(),"missing AIR argument buffer member name");
                        renderReflectionName(member.name,fieldName);
                        members.push_back(member);
                    }
                } else {
                    auto size=renderProperty(md,"air.arg_type_size");
                    auto align=renderProperty(md,"air.arg_type_align_size");
                    renderRequire(size && align && *size && *align,"missing AIR reflected buffer element size or alignment");
                    info.byte_size=*size;
                    info.alignment=*align;
                    members=renderStructMembers(md,info.byte_size);
                    info.data_type=members.empty()?renderDataType(type):1;
                    renderRequire(info.data_type,"unsupported AIR reflected buffer data type");
                    for (const auto &member:members)
                        renderRequire(member.data_type,"unsupported AIR reflected struct member type");
                }
                info.member_count=members.size();
            } else {
                type.erase(std::remove_if(type.begin(),type.end(),[](char c){return c==' ' || c=='\t';}),type.end());
                bool write=renderTag(md,"air.write");
                const char *access=write?"write":(renderTag(md,"air.sample")?"sample":"read");
                renderRequire(write || renderTag(md,"air.sample") || renderTag(md,"air.read"),
                              "unsupported AIR reflected texture access");
                info.kind=write?MINE_MSL_WRITE_ONLY_IMAGE_2D:MINE_MSL_SAMPLED_IMAGE_2D;
                if (type==std::string("texture2d<float,")+access+">") info.data_type=renderDataType("float");
                else if (type==std::string("texture2d<half,")+access+">") info.data_type=renderDataType("half");
                else reject("unsupported AIR reflected texture type");
            }
            result->arguments.push_back(info);
            result->members.push_back(std::move(members));
        }
        *out=result.release();
        return MINE_AIR_OK;
    } catch (const Failure &e) { diag(message,capacity,e.what()); return e.code; }
      catch (const std::exception &e) { diag(message,capacity,e.what()); return MINE_AIR_INTERNAL; }
}
extern "C" int mine_air_kernel_reflection_get(const mine_air_kernel_reflection *reflection,size_t index,size_t *count,
    mine_shader_argument *out,mine_shader_member *members,size_t capacity) {
    if (!reflection || !count) return MINE_AIR_INVALID;
    if (!out) { *count=reflection->arguments.size(); return MINE_AIR_OK; }
    if (index>=reflection->arguments.size()) return MINE_AIR_INVALID;
    *out=reflection->arguments[index];
    const auto &fields=reflection->members[index];
    *count=fields.size();
    if (members) {
        if (capacity<fields.size()) return MINE_AIR_INVALID;
        std::copy(fields.begin(),fields.end(),members);
    }
    return MINE_AIR_OK;
}
extern "C" void mine_air_kernel_reflection_destroy(mine_air_kernel_reflection *reflection) { delete reflection; }
