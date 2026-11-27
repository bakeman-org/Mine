// SPDX-License-Identifier: MIT -- deferred temporal command ABI.
struct mine_gfx_temporal_scaler {
    std::shared_ptr<TemporalScaler> object;
};

extern "C" int mine_gfx_temporal_supported(mine_gfx_device *device) {
    return device && temporalDeviceSupports(*device->object);
}

extern "C" int mine_gfx_temporal_create(mine_gfx_device *handle,const mine_gfx_temporal_descriptor *desc,
    mine_gfx_temporal_scaler **out,char *diag,size_t capacity) {
    if (out) *out=nullptr;
    return guarded(diag,capacity,[&]{
        need(handle&&desc&&out,"invalid temporal scaler descriptor");
        auto device=handle->object;
        if (!temporalDeviceSupports(*device))
            throw Error(MINE_GFX_UNSUPPORTED,"device lacks GPU temporal reconstruction features");
        const auto &limits=device->properties.limits;
        need(desc->input_width&&desc->input_height&&desc->input_width<=desc->output_width&&
             desc->input_height<=desc->output_height&&desc->output_width<=limits.maxFramebufferWidth&&
             desc->output_height<=limits.maxFramebufferHeight&&desc->output_width<=limits.maxImageDimension2D&&
             desc->output_height<=limits.maxImageDimension2D,
             "temporal scaler requires valid native-resolution and output extents");
        const bool packed=(desc->color_format==70||desc->color_format==80)&&
                          (desc->output_format==70||desc->output_format==80);
        const bool hdr=desc->color_format==115&&desc->output_format==115;
        if ((!packed&&!hdr) || (desc->depth_format!=55&&desc->depth_format!=MINE_GFX_DEPTH32_FLOAT) ||
            (desc->motion_format!=65&&desc->motion_format!=105) ||
            !(optimalFormatFeatures(*device,sampledColorFormat(desc->motion_format))&VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT) ||
            !(optimalFormatFeatures(*device,sampledColorFormat(desc->color_format))&VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT))
            throw Error(MINE_GFX_UNSUPPORTED,"unsupported temporal reconstruction texture formats");

        std::lock_guard lock(device->mutex);
        auto scaler=std::make_shared<TemporalScaler>();
        scaler->owner=device;
        scaler->description=*desc;
        auto &program=temporalProgram(*device);
        prepareTemporalPipeline(*device,program,desc->output_format);
        for (auto &history : scaler->history) {
            history.color=allocateTemporalHistory(device,desc->output_width,desc->output_height,115);
            history.depth=allocateTemporalHistory(device,desc->output_width,desc->output_height,55);
        }
        *out=new mine_gfx_temporal_scaler{std::move(scaler)};
    });
}

extern "C" void mine_gfx_temporal_destroy(mine_gfx_temporal_scaler *scaler) {
    delete scaler;
}

extern "C" int mine_gfx_temporal_command(mine_gfx_temporal_scaler *handle,const mine_gfx_temporal_frame *input,
    mine_gfx_command **out,char *diag,size_t capacity) {
    if (out) *out=nullptr;
    return guarded(diag,capacity,[&]{
        need(handle&&input&&input->color&&input->depth&&input->motion&&input->output&&out,
             "temporal command needs color, depth, motion and output textures");
        auto scaler=handle->object;
        auto device=scaler->owner;
        const auto &desc=scaler->description;
        auto color=input->color->object,depth=input->depth->object,motion=input->motion->object;
        auto output=input->output->object;
        auto exposure=input->exposure?input->exposure->object:nullptr;
        need(input->content_width&&input->content_height&&input->content_width<=desc.input_width&&
             input->content_height<=desc.input_height&&input->reset<=1&&input->depth_reversed<=1&&
             std::isfinite(input->jitter_x)&&std::isfinite(input->jitter_y)&&
             std::isfinite(input->motion_x)&&std::isfinite(input->motion_y)&&
             input->pre_exposure>0&&std::isfinite(input->pre_exposure),"invalid temporal frame parameters");
        const auto texture=[&](const Target &target,uint32_t format,uint32_t width,uint32_t height) {
            return target.owner==device&&target.format==format&&target.width==width&&target.height==height&&
                target.arrayLength==1&&target.mipLevels==1&&!target.arrayTexture&&!target.cubeTexture&&
                target.samples==VK_SAMPLE_COUNT_1_BIT&&!target.tensor&&!target.external&&
                !target.videoFrame.opaque&&!target.importedVideo;
        };
        const auto source=[&](const Target &target,uint32_t format) {
            return texture(target,format,desc.input_width,desc.input_height)&&target.sampleable;
        };
        need(source(*color,desc.color_format)&&source(*depth,desc.depth_format)&&source(*motion,desc.motion_format)&&
             texture(*output,desc.output_format,desc.output_width,desc.output_height)&&output->isColorAttachment()&&
             output!=color,"temporal textures require matched private single-sample images on the scaler device");
        need(!exposure || (exposure!=depth && exposure->sampleable && (exposure->format==25||exposure->format==55) &&
                          texture(*exposure,exposure->format,1,1)),"invalid manual temporal exposure texture");

        auto command=std::make_shared<Command>();
        command->owner=device;
        command->target=std::move(output);
        auto frame=std::make_shared<TemporalCommand>();
        frame->scaler=std::move(scaler);
        frame->color=std::move(color);
        frame->depth=std::move(depth);
        frame->motion=std::move(motion);
        frame->exposure=std::move(exposure);
        frame->reset=input->reset;
        frame->reversed=input->depth_reversed;
        frame->push={input->content_width,input->content_height,float(desc.output_width),float(desc.output_height),
            input->jitter_x,input->jitter_y,input->motion_x,input->motion_y,input->pre_exposure,0};
        command->temporal=std::move(frame);
        std::lock_guard lock(device->mutex);
        *out=new mine_gfx_command{std::move(command)};
        device->stats.command_creates++;
    });
}
