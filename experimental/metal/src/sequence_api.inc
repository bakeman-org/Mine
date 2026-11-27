// SPDX-License-Identifier: MIT -- ordered, same-device leaf ownership and producer views.
extern "C" int mine_gfx_command_chain_append(mine_gfx_command*h,mine_gfx_command*next,char*diag,size_t cap){
 return guarded(diag,cap,[&]{
  need(h&&next&&h!=next,"invalid compound command append");
  const auto device=commandDevice(*h);
  std::lock_guard lock(device->mutex);
  std::scoped_lock graph(h->graphMutex,next->graphMutex);
  appendLeafLocked(*h,next->object);
 });
}
extern "C" int mine_gfx_command_output_clone(mine_gfx_command*h,mine_gfx_target*t,mine_gfx_command**out,char*diag,size_t cap){
 if(out)*out=nullptr;
 return guarded(diag,cap,[&]{need(h&&t&&out,"invalid command producer view");auto d=h->object->owner;std::lock_guard lock(d->mutex);need(t->object->owner==d,"producer image belongs to another device");*out=new mine_gfx_command{outputCommand(h->object,t->object.get())};});
}
extern "C" int mine_gfx_command_output_clone_current(mine_gfx_command *handle, mine_gfx_target *target,
                                                     mine_gfx_command **out, char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(handle && target && out, "invalid current producer view");
        auto command = handle->object;
        auto device = command->owner;
        std::lock_guard lock(device->mutex);
        need(target->object->owner == device, "producer image belongs to another device");
        const auto state = commandStateLocked(command);
        need(commandSubmitted(state), "current producer view requires a scheduled command");
        auto leaf = outputCommand(command, target->object.get());
        if (target->object->latestCommand.lock() == leaf)
            *out = new mine_gfx_command{std::move(leaf)};
    });
}
