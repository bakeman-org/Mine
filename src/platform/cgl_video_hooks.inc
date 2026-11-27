// SPDX-License-Identifier: MIT -- typed CGL wrappers for native video state.
#ifdef MINE_HAVE_CGL_VIDEO
CGLError cgl_vk_init(CGLContextObj c) {
    if (!c || !cgl_video_requested() || !c->format->onscreen || c->video->shared)
        return kCGLNoError;
    if (!c->vkRenderer)
        c->vkRenderer = std::make_unique<CGLVideoRenderer>();
    if (!c->vkChecked) {
        auto device = metal_video_graphics_device();
        // Lazy Vulkan driver initialization can release this thread's EGL
        // state, including its bound client API. Eligibility reads GL state,
        // so restore the caller's CGL context before querying that state.
        if (auto error = set_current(c))
            return error;
        if (device)
            c->vkRenderer->eligible(device.get());
        c->vkChecked = true;
        return set_current(c);
    }
    return kCGLNoError;
}
bool cgl_vk_draw(CGLContextObj c, GLenum mode, int first, int count, GLenum type,
                 const void *indices) {
    if (!c->vkRenderer)
        return false;
    std::map<unsigned, GLVideoPlane> planes;
    for (const auto &[id, view] : c->video->images)
        if (view.vk) {
            planes.emplace(id, *view.vk);
        }
    // Before a window is ordered AppKit can give CGL a pbuffer. It is a
    // real GL back buffer too: render from the retained decode planes and
    // let the next GL consumer compose the GPU result into that buffer.
    unsigned width = c->width, height = c->height;
    if (c->child) {
        std::lock_guard guard(c->child->mutex);
        if (!c->child->alive) return false;
        width = c->child->width * c->child->scale;
        height = c->child->height * c->child->scale;
    }
    if (!c->video->shared && !planes.empty() &&
        c->vkRenderer->draw(width, height, mode, first, count, type, indices, planes)) {
        ++c->videoDraws;
        return true;
    }
    auto fallback = c->vkRenderer->sampledPlanes(planes);
    if (!fallback.empty()) {
        ++c->videoFallbackDraws;
        for (auto id : fallback)
            if (!video_materialize(c, id))
                return true;
    }
    // A non-video draw also consumes a preceding full-surface clear.
    if (planes.empty())
        c->vkRenderer->draw(width, height, mode, first, count, type, indices, planes);
    return false;
}
template <class Call, class Record> void cgl_record(Call call, Record record) {
    auto c = current.context;
    if (!c || !c->vkRenderer) {
        call();
        return;
    }
    auto error = video_api<GLenum (*)()>("glGetError");
    for (GLenum e; (e = error());)
        c->videoErrors.push_back(e);
    call();
    bool valid = true;
    for (GLenum e; (e = error());) {
        c->videoErrors.push_back(e);
        valid = false;
    }
    if (valid)
        record(*c->vkRenderer);
}
void vk_gl_buffer_data(GLenum t, GLsizeiptr size, const void *data, GLenum usage) {
    cgl_record(
        [&] {
            video_api<void (*)(GLenum, GLsizeiptr, const void *, GLenum)>("glBufferData")(
                t, size, data, usage);
        },
        [&](auto &r) { r.bufferData(t, size, data); });
}
void vk_gl_buffer_subdata(GLenum t, GLintptr offset, GLsizeiptr size, const void *data) {
    cgl_record(
        [&] {
            video_api<void (*)(GLenum, GLintptr, GLsizeiptr, const void *)>("glBufferSubData")(
                t, offset, size, data);
        },
        [&](auto &r) { r.bufferSubData(t, offset, size, data); });
}
void vk_gl_buffer_storage(GLenum t, GLsizeiptr size, const void *data, GLbitfield flags) {
    cgl_record(
        [&] {
            video_api<void (*)(GLenum, GLsizeiptr, const void *, GLbitfield)>("glBufferStorage")(
                t, size, data, flags);
        },
        [&](auto &r) {
            if (flags & 0x0040)
                r.invalidateBuffer(t);
            else
                r.bufferData(t, size, data);
        });
}
void *vk_gl_map_buffer(GLenum t, GLintptr offset, GLsizeiptr size, GLbitfield access) {
    void *result = video_api<void *(*)(GLenum, GLintptr, GLsizeiptr, GLbitfield)>(
        "glMapBufferRange")(t, offset, size, access);
    if (result && (access & 2) && current.context && current.context->vkRenderer)
        current.context->vkRenderer->invalidateBuffer(t);
    return result;
}
void vk_gl_delete_buffers(GLsizei n, const GLuint *ids) {
    cgl_record([&] { video_api<void (*)(GLsizei, const GLuint *)>("glDeleteBuffers")(n, ids); },
               [&](auto &r) { r.deleteBuffers(n, ids); });
}
void vk_gl_clear(GLbitfield mask) {
    cgl_record([&] { video_api<void (*)(GLbitfield)>("glClear")(mask); },
               [&](auto &r) { r.clear(mask); });
}
#endif
