// SPDX-License-Identifier: MIT
PassFenceSignal::~PassFenceSignal() {
    if (!event) return;
    // Producer and consumer leaves retain the generation through GPU retirement.
    std::lock_guard lock(owner->passEventPoolMutex);
    if (owner->idlePassEventCount < owner->idlePassEvents.size())
        owner->idlePassEvents[owner->idlePassEventCount++] = event;
    else
        vkDestroyEvent(owner->device,event,nullptr);
}

VkPipelineStageFlags passFenceStages(uint32_t stages) {
    VkPipelineStageFlags result=0;
    if (stages&MINE_GFX_FENCE_VERTEX)
        result|=VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT|VK_PIPELINE_STAGE_VERTEX_INPUT_BIT|
                VK_PIPELINE_STAGE_VERTEX_SHADER_BIT;
    if (stages&MINE_GFX_FENCE_FRAGMENT)
        result|=VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT|VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT|
                VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT|VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    if (stages&MINE_GFX_FENCE_COMPUTE) result|=VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT;
    if (stages&MINE_GFX_FENCE_BLIT) result|=VK_PIPELINE_STAGE_TRANSFER_BIT;
    return result;
}

void preparePassFences(Command &root) {
    if (!root.hasPassFence()) return;
    // Publish by logical commit order, even if the producing pass is parked
    // behind an event. Never expose a partial plan after a rejected commit.
    std::vector<std::pair<PassFence *,std::shared_ptr<PassFenceSignal>>> previous;
    auto prepare=[&](Command &pass) {
        for (auto &operation:pass.passFences) {
            auto &fence=*operation.fence;
            if (!operation.update) {
                need(bool(fence.latest),"Metal fence wait has no committed or earlier producing pass");
                operation.signal=fence.latest;
                continue;
            }
            auto signal=std::make_shared<PassFenceSignal>();
            signal->owner=pass.owner;
            signal->stages=passFenceStages(operation.stages);
            // The single-sample resolve fallback copies the color output after
            // the render pass. It belongs to the fragment stage's stores.
            if ((operation.stages&MINE_GFX_FENCE_FRAGMENT) && pass.resolveSource &&
                pass.samples==VK_SAMPLE_COUNT_1_BIT)
                signal->stages|=VK_PIPELINE_STAGE_TRANSFER_BIT;
            previous.emplace_back(&fence,fence.latest);
            fence.latest=operation.signal=std::move(signal);
        }
    };
    try {
        if (root.children.empty()) prepare(root);
        else for (const auto &leaf:root.children) prepare(*leaf);
    } catch (...) {
        for (auto i=previous.rbegin();i!=previous.rend();++i)
            i->first->latest=std::move(i->second);
        throw;
    }
    auto detach=[](Command &pass) {
        for (auto &operation:pass.passFences) operation.fence.reset();
    };
    if (root.children.empty()) detach(root);
    else for (const auto &leaf:root.children) detach(*leaf);
}

bool passFencesReady(const Command &pass) {
    bool ready=true;
    for (const auto &operation:pass.passFences) {
        if (operation.update) continue;
        const auto state=operation.signal->state;
        if (state==PassFenceState::Failed)
            throw Error(MINE_GFX_FAILED,"Metal fence producing pass failed");
        ready &= state!=PassFenceState::Pending;
    }
    return ready;
}

void markPassFenceSignals(Command &pass,PassFenceState state) {
    for (auto &operation:pass.passFences) {
        if (!operation.update || !operation.signal) continue;
        auto &signal=*operation.signal;
        if (signal.state==PassFenceState::Pending || signal.state==PassFenceState::Recorded)
            signal.state=state;
    }
}

void recordPassFenceWaits(Command &pass) {
    for (const auto &operation:pass.passFences) {
        if (operation.update) continue;
        auto &signal=*operation.signal;
        VkMemoryBarrier memory{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
        memory.srcAccessMask=VK_ACCESS_MEMORY_READ_BIT|VK_ACCESS_MEMORY_WRITE_BIT;
        memory.dstAccessMask=memory.srcAccessMask;
        vkCmdWaitEvents(pass.command,1,&signal.event,signal.stages,passFenceStages(operation.stages),
                        1,&memory,0,nullptr,0,nullptr);
    }
}

void recordPassFenceUpdates(Command &pass) {
    auto &device=*pass.owner;
    for (const auto &operation:pass.passFences) {
        if (!operation.update) continue;
        auto &signal=*operation.signal;
        {
            std::lock_guard lock(device.passEventPoolMutex);
            if (device.idlePassEventCount)
                signal.event=device.idlePassEvents[--device.idlePassEventCount];
        }
        if (signal.event) {
            vkcheck(vkResetEvent(device.device,signal.event),"reset retired Metal fence event");
        } else {
            VkEventCreateInfo info{VK_STRUCTURE_TYPE_EVENT_CREATE_INFO};
            vkcheck(vkCreateEvent(device.device,&info,nullptr,&signal.event),"create Metal fence event");
        }
        vkCmdSetEvent(pass.command,signal.event,signal.stages);
    }
}
