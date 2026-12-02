// SPDX-License-Identifier: MIT
#define GL_GLEXT_PROTOTYPES
#include "cgl_video.hpp"
#include "decode_devices.hpp"
#include "backend.hpp"
#include "x11.hpp"
#include "egl_device.hpp"
#include "decode_metal.hpp"
#include "rect_lowering.hpp"
#include <EGL/eglext.h>
#include <GL/gl.h>
#include <GL/glext.h>
#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstring>
#include <drm_fourcc.h>
#include <fcntl.h>
#include <list>
#include <sys/sysmacros.h>
#include <tuple>
#include <unistd.h>
namespace mine {
namespace {
std::atomic_uint capableWindows{0};
std::atomic_bool videoSessionEnabled{false};
template <class T> T proc(const char *s) {
    return reinterpret_cast<T>(eglGetProcAddress(s));
}
// EGL returns context-independent entry points, even on a multi-GPU display.
#define G(n) ([] { static const auto address = proc<decltype(&::n)>(#n); return address; }())
GLint get(GLenum key) {
    GLint v = 0;
    G(glGetIntegerv)(key, &v);
    return v;
}
GLint parameter(GLenum key) {
    GLint v = 0;
    G(glGetTexParameteriv)(GL_TEXTURE_RECTANGLE, key, &v);
    return v;
}
unsigned boundBuffer(unsigned target) {
    if (target == GL_ARRAY_BUFFER)
        return get(GL_ARRAY_BUFFER_BINDING);
    if (target == GL_ELEMENT_ARRAY_BUFFER)
        return get(GL_ELEMENT_ARRAY_BUFFER_BINDING);
    if (target == GL_PIXEL_PACK_BUFFER)
        return get(GL_PIXEL_PACK_BUFFER_BINDING);
    if (target == GL_PIXEL_UNPACK_BUFFER)
        return get(GL_PIXEL_UNPACK_BUFFER_BINDING);
    if (target == GL_COPY_READ_BUFFER || target == GL_COPY_WRITE_BUFFER)
        return get(target);
    if (target == GL_UNIFORM_BUFFER)
        return get(GL_UNIFORM_BUFFER_BINDING);
    if (target == GL_SHADER_STORAGE_BUFFER)
        return get(GL_SHADER_STORAGE_BUFFER_BINDING);
    if (target == GL_ATOMIC_COUNTER_BUFFER)
        return get(GL_ATOMIC_COUNTER_BUFFER_BINDING);
    if (target == GL_DRAW_INDIRECT_BUFFER)
        return get(GL_DRAW_INDIRECT_BUFFER_BINDING);
    if (target == GL_TRANSFORM_FEEDBACK_BUFFER)
        return get(GL_TRANSFORM_FEEDBACK_BUFFER_BINDING);
    return 0;
}
std::string linkedSource(GLuint program, GLenum type) {
    GLuint shaders[2]{};
    GLsizei count = 0;
    G(glGetAttachedShaders)(program, 2, &count, shaders);
    if (count != 2)
        return {};
    for (auto shader : shaders) {
        GLint stage = 0;
        G(glGetShaderiv)(shader, GL_SHADER_TYPE, &stage);
        if (unsigned(stage) != type)
            continue;
        GLint length = 0;
        G(glGetShaderiv)(shader, GL_SHADER_SOURCE_LENGTH, &length);
        if (length <= 0 || length > 128 * 1024)
            return {};
        std::string text(length, '\0');
        GLsizei n = 0;
        G(glGetShaderSource)(shader, length, &n, text.data());
        text.resize(n);
        return text;
    }
    return {};
}
bool GLsame(const mine_gfx_interop_info &info, EGLDisplay display = eglGetCurrentDisplay()) {
    static const auto query = proc<PFNEGLQUERYDISPLAYATTRIBEXTPROC>("eglQueryDisplayAttribEXT");
    static const auto string = proc<PFNEGLQUERYDEVICESTRINGEXTPROC>("eglQueryDeviceStringEXT");
    EGLAttrib id = 0;
    if (!query || !string || !query(display, EGL_DEVICE_EXT, &id))
        return false;
    auto device = reinterpret_cast<EGLDeviceEXT>(id);
    const char *node = string(device, EGL_DRM_RENDER_NODE_FILE_EXT);
    if (!node)
        node = string(device, EGL_DRM_DEVICE_FILE_EXT);
    if (!node)
        return false;
    auto source = decode_devices::physical_node(node);
    std::error_code error;
    auto gpu = std::filesystem::canonical("/sys/dev/char/" + std::to_string(info.render_major) +
                                              ":" + std::to_string(info.render_minor) + "/device",
                                          error);
    return source && !error && *source == gpu;
}
struct Target {
    std::shared_ptr<mine_gfx_target> handle;
    mine_gfx_interop_info info{};
    uint64_t modifier = 0;
};
Target makeTarget(mine_gfx_device *device, unsigned w, unsigned h) {
    Target out;
    mine_gfx_target *raw = nullptr;
    if (mine_gfx_target_create_format(device, w, h, 70, &raw, nullptr, 0))
        return out;
    out.handle = {raw, mine_gfx_target_destroy};
    out.info.struct_size = sizeof(out.info);
    if (mine_gfx_target_interop_info(raw, &out.info, nullptr, 0) ||
        mine_gfx_target_external_modifier(raw, &out.modifier, nullptr, 0))
        out.handle.reset();
    return out;
}
struct RestoreImportKey {
    const mine_gfx_target *allocation;
    uint32_t width, height, fourcc, offset, stride;
    uint64_t modifier;
    bool operator==(const RestoreImportKey &) const = default;
};
struct RestoreImport {
    RestoreImportKey key{};
    EGLDisplay display = EGL_NO_DISPLAY;
    EGLContext context = EGL_NO_CONTEXT;
    EGLImageKHR image = EGL_NO_IMAGE_KHR;
    GLuint texture = 0, framebuffer = 0;
    int allocationFD = -1;
    std::shared_ptr<mine_gfx_target> allocationOwner;
    // Each renderer belongs to one CGL context. video_destroy makes that
    // owner current before releasing these views; failed binds leave the
    // owner GL namespace for the following eglDestroyContext to reclaim.
    ~RestoreImport() {
        unsigned deleted = 0;
        if (eglGetCurrentContext() == context && eglGetCurrentDisplay() == display) {
            if (framebuffer) {
                G(glDeleteFramebuffers)(1, &framebuffer);
                ++deleted;
            }
            if (texture) {
                G(glDeleteTextures)(1, &texture);
                ++deleted;
            }
        }
        if (image != EGL_NO_IMAGE_KHR)
            proc<PFNEGLDESTROYIMAGEKHRPROC>("eglDestroyImageKHR")(display, image);
        if (allocationFD >= 0)
            close(allocationFD);
        if (image != EGL_NO_IMAGE_KHR && std::getenv("MINE_TRACE_CGL_RESTORE"))
            std::fprintf(stderr,
                         "mine: CGL restore-retire owner-context=%p current-context=%p "
                         "gl_objects_deleted=%u\n",
                         context, eglGetCurrentContext(), deleted);
    }
};
struct Linked {
    std::string vertex, fragment;
    RectLowering lower;
};
struct Program {
    GLVideoProgram code;
    std::shared_ptr<mine_gfx_pipeline> pipeline;
};
struct Pending {
    VideoCommand command;
    mine_gfx_interop_info info{};
    uint64_t modifier = 0;
    unsigned w = 0, h = 0;
    std::shared_ptr<mine_gfx_target> allocation;
};
} // namespace
bool cgl_video_requested() {
    const char *v = std::getenv("MINE_CGL_VULKAN_VIDEO");
    return !v || !*v || !std::strcmp(v, "1");
}
bool cgl_video_session_enabled() {
    return videoSessionEnabled.load(std::memory_order_acquire);
}
bool cgl_video_window_eligible(std::shared_ptr<mine_gfx_device> &probeDevice) {
    if (!gl_video_compiler_available())
        return false;
    if (capableWindows.load(std::memory_order_acquire) > 0)
        return true;
    // Some players open VT before constructing their CGL child. The decode
    // device must be the physical GPU of the guest's own window EGL display.
    // The compositor's main device only decides how the composed frame is
    // shown: a matching compositor takes a direct commit, any other display
    // composes the target into the guest back buffer at flush time.
    auto device = metal_video_graphics_device();
    if (!device)
        return false;
    wl_display *display = wayland_gl_display();
    if (!display)
        return false;
    Target target = makeTarget(device.get(), 16, 16);
    if (!target.handle)
        return false;
    EGLDisplay egl = egl_devices::initialize(gui_backend_x11()?EGL_PLATFORM_X11_EXT:EGL_PLATFORM_WAYLAND_KHR, display).value;
    if (egl == EGL_NO_DISPLAY || !GLsame(target.info, egl))
        return false;
    // The shared-device registry is weak. Keep this cold-probe owner alive
    // until the caller constructs a decoder that retains the same device.
    probeDevice = std::move(device);
    videoSessionEnabled.store(true, std::memory_order_release);
    return true;
}
struct CGLVideoRenderer::Impl {
    bool registered = false, checked = false, clearValid = false;
    bool tracedDirect = false, tracedEGLComposition = false;
    std::array<float, 4> clearColor{};
    VideoPresenter sink;
    Pending pending;
    std::vector<Target> targets;
    // The renderer has at most three reusable packed targets. Keep only their
    // GL views, not a producer command or a per-frame synchronization lease.
    std::list<std::unique_ptr<RestoreImport>> restoreImports;
    EGLContext restoreContext = EGL_NO_CONTEXT;
    uint64_t restoreCreates = 0, restoreHits = 0, restoreBlits = 0, restoreRetired = 0,
             restoreCPUFallbacks = 0;
    void clearRestoreImports() {
        restoreRetired += restoreImports.size();
        restoreImports.clear();
        if (std::getenv("MINE_TRACE_CGL_RESTORE"))
            std::fprintf(stderr,
                         "mine: CGL restore-cache context=%p event=release creates=%llu hits=%llu "
                         "blits=%llu cpu_fallbacks=%llu retired=%llu live=%zu\n",
                         restoreContext, (unsigned long long)restoreCreates,
                         (unsigned long long)restoreHits, (unsigned long long)restoreBlits,
                         (unsigned long long)restoreCPUFallbacks,
                         (unsigned long long)restoreRetired, restoreImports.size());
    }
    unsigned targetWidth = 0, targetHeight = 0;
    std::shared_ptr<mine_gfx_device> renderDevice;
    std::unique_ptr<mine_gfx_sampler, decltype(&mine_gfx_sampler_destroy)> sampler{
        nullptr, mine_gfx_sampler_destroy};
    std::map<unsigned, std::vector<uint8_t>> buffers;
    std::map<unsigned, Linked> sources;
    std::map<std::tuple<unsigned, std::vector<std::array<unsigned, 4>>, unsigned>, Program>
        pipelines;
    Impl() : sink(wayland_gl_display()) {}
    ~Impl() {
        if (registered)
            capableWindows--;
    }
    void valid(bool yes) {
        if (yes != registered) {
            if (yes)
                capableWindows++;
            else
                capableWindows--;
            registered = yes;
        }
    }
    auto geometryBuffer(GLuint id) {
        auto found = buffers.find(id);
        if (!id || found != buffers.end())
            return found;
        GLint old = get(GL_COPY_READ_BUFFER_BINDING);
        G(glBindBuffer)(GL_COPY_READ_BUFFER, id);
        GLint mapped = 1, bytes = 0;
        G(glGetBufferParameteriv)(GL_COPY_READ_BUFFER, GL_BUFFER_MAPPED, &mapped);
        G(glGetBufferParameteriv)(GL_COPY_READ_BUFFER, GL_BUFFER_SIZE, &bytes);
        if (!mapped && bytes > 0 && bytes <= 65536) {
            std::vector<uint8_t> data(bytes);
            G(glGetBufferSubData)(GL_COPY_READ_BUFFER, 0, bytes, data.data());
            found = buffers.emplace(id, std::move(data)).first;
        }
        G(glBindBuffer)(GL_COPY_READ_BUFFER, old);
        return found;
    }
    bool restore(const char *trigger) {
        if (!pending.command)
            return true;
        // A second GL draw or a read/fence before swap needs the current
        // default color buffer. Import the same image as a read framebuffer.
        mine_gfx_dmabuf image{};
        image.struct_size = sizeof(image);
        RestoreImport *cached = nullptr;
        GLuint tex = 0, fbo = 0;
        EGLImageKHR imported = EGL_NO_IMAGE_KHR;
        EGLDisplay display = eglGetCurrentDisplay();
        GLint texture = get(GL_TEXTURE_BINDING_2D), rf = get(GL_READ_FRAMEBUFFER_BINDING),
              df = get(GL_DRAW_FRAMEBUFFER_BINDING);
        bool scissor = G(glIsEnabled)(GL_SCISSOR_TEST), srgb = G(glIsEnabled)(GL_FRAMEBUFFER_SRGB);
        static const auto make = proc<PFNEGLCREATEIMAGEKHRPROC>("eglCreateImageKHR");
        static const auto destroy = proc<PFNEGLDESTROYIMAGEKHRPROC>("eglDestroyImageKHR");
        static const auto makeSync = proc<PFNEGLCREATESYNCKHRPROC>("eglCreateSyncKHR");
        static const auto destroySync = proc<PFNEGLDESTROYSYNCKHRPROC>("eglDestroySyncKHR");
        static const auto wait = proc<PFNEGLWAITSYNCKHRPROC>("eglWaitSyncKHR");
        static const auto dup = proc<PFNEGLDUPNATIVEFENCEFDANDROIDPROC>("eglDupNativeFenceFDANDROID");
        static const auto attach = proc<void (*)(GLenum, void *)>("glEGLImageTargetTexture2DOES");
        bool exported = false, used = false, ok = false;
        if (make && destroy && makeSync && destroySync && wait && dup && attach &&
            mine_gfx_command_export_dmabuf(pending.command.get(), &image, nullptr, 0) == 0) {
            exported = true;
            bool acquire = image.sync_fd < 0;
            if (!acquire) {
                EGLint attrs[] = {EGL_SYNC_NATIVE_FENCE_FD_ANDROID, image.sync_fd, EGL_NONE};
                auto f = makeSync(display, EGL_SYNC_NATIVE_FENCE_ANDROID, attrs);
                if (f != EGL_NO_SYNC_KHR) {
                    image.sync_fd = -1;
                    acquire = wait(display, f, 0);
                    destroySync(display, f);
                }
            }
            bool ready = false;
            if (acquire) {
                bool identified = image.plane_count == 1 && image.fds[0] >= 0 && pending.allocation;
                RestoreImportKey key{
                    pending.allocation.get(), image.width,      image.height,  image.fourcc,
                    image.offsets[0],         image.strides[0], image.modifier};
                auto hit = identified
                               ? std::find_if(restoreImports.begin(), restoreImports.end(),
                                              [&](const auto &entry) { return entry->key == key; })
                               : restoreImports.end();
                if (hit != restoreImports.end()) {
                    cached = hit->get();
                    restoreImports.splice(restoreImports.begin(), restoreImports, hit);
                    imported = cached->image;
                    tex = cached->texture;
                    fbo = cached->framebuffer;
                    ++restoreHits;
                    ready = true;
                } else {
                    EGLint attrs[] = {EGL_WIDTH,
                                      int(image.width),
                                      EGL_HEIGHT,
                                      int(image.height),
                                      EGL_LINUX_DRM_FOURCC_EXT,
                                      int(image.fourcc),
                                      EGL_DMA_BUF_PLANE0_FD_EXT,
                                      image.fds[0],
                                      EGL_DMA_BUF_PLANE0_OFFSET_EXT,
                                      int(image.offsets[0]),
                                      EGL_DMA_BUF_PLANE0_PITCH_EXT,
                                      int(image.strides[0]),
                                      EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT,
                                      int(image.modifier),
                                      EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT,
                                      int(image.modifier >> 32),
                                      EGL_NONE};
                    imported = make(display, EGL_NO_CONTEXT, EGL_LINUX_DMA_BUF_EXT, nullptr, attrs);
                    if (imported != EGL_NO_IMAGE_KHR) {
                        ++restoreCreates;
                        G(glGenTextures)(1, &tex);
                        G(glBindTexture)(GL_TEXTURE_2D, tex);
                        attach(GL_TEXTURE_2D, imported);
                        G(glGenFramebuffers)(1, &fbo);
                        G(glBindFramebuffer)(GL_READ_FRAMEBUFFER, fbo);
                        G(glFramebufferTexture2D)(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
                                                  GL_TEXTURE_2D, tex, 0);
                        ready = G(glCheckFramebufferStatus)(GL_READ_FRAMEBUFFER) ==
                                GL_FRAMEBUFFER_COMPLETE;
                        if (ready && identified) {
                            // The internal target owner proves the allocation identity;
                            // NVIDIA may return a new DMA-BUF inode for each export.
                            // Retain storage, never the command or its per-frame lease.
                            try {
                                auto entry = std::make_unique<RestoreImport>();
                                entry->key = key;
                                entry->display = display;
                                entry->context = eglGetCurrentContext();
                                entry->allocationOwner = pending.allocation;
                                entry->allocationFD = fcntl(image.fds[0], F_DUPFD_CLOEXEC, 0);
                                if (entry->allocationFD >= 0) {
                                    restoreImports.push_front(std::move(entry));
                                    cached = restoreImports.front().get();
                                    cached->image = imported;
                                    cached->texture = tex;
                                    cached->framebuffer = fbo;
                                    while (restoreImports.size() > 3) {
                                        restoreImports.pop_back();
                                        ++restoreRetired;
                                    }
                                }
                            } catch (const std::bad_alloc &) {
                                // Keep the original transient import if caching cannot allocate.
                            }
                        }
                    }
                }
                if (ready) {
                    G(glBindFramebuffer)(GL_READ_FRAMEBUFFER, fbo);
                    G(glBindFramebuffer)(GL_DRAW_FRAMEBUFFER, 0);
                    G(glDisable)(GL_SCISSOR_TEST);
                    G(glDisable)(GL_FRAMEBUFFER_SRGB);
                    // Vulkan image row 0 is the visual top; the GL destination origin is
                    // bottom-left.
                    G(glBlitFramebuffer)(0, 0, pending.w, pending.h, 0, pending.h, pending.w, 0,
                                         GL_COLOR_BUFFER_BIT, GL_NEAREST);
                    used = true;
                    ++restoreBlits;
                    const EGLint attribs[] = {EGL_NONE};
                    auto f = makeSync(display, EGL_SYNC_NATIVE_FENCE_ANDROID, attribs);
                    if (f != EGL_NO_SYNC_KHR) {
                        G(glFlush)();
                        int fd = dup(display, f);
                        destroySync(display, f);
                        if (fd >= 0) {
                            ok = mine_gfx_command_release_dmabuf(pending.command.get(), fd, nullptr,
                                                                 0) == 0;
                            if (!ok)
                                close(fd);
                        }
                    }
                }
            }
        }
        if (used && !ok) {
            // The copy has already been submitted. Wait only when the EGL
            // driver cannot supply its completion fence.
            G(glFinish)();
            auto resetStatus = G(glGetGraphicsResetStatus);
            if (!resetStatus || resetStatus() == GL_NO_ERROR)
                ok = mine_gfx_command_release_dmabuf(pending.command.get(), -1, nullptr, 0) == 0;
        }
        if (exported && !used)
            mine_gfx_command_release_dmabuf(pending.command.get(), -1, nullptr, 0);
        if (!used) {
            ++restoreCPUFallbacks;
            // The rendered attachment can still be presented when EGL cannot
            // import it. Read back the composed color image in that case.
            size_t bytes = size_t(pending.w) * pending.h * 4;
            std::vector<uint8_t> pixels(bytes);
            if (!mine_gfx_command_readback(pending.command.get(), pixels.data(), bytes, UINT64_MAX,
                                           nullptr, 0)) {
                GLint unpack = get(GL_PIXEL_UNPACK_BUFFER_BINDING),
                      alignment = get(GL_UNPACK_ALIGNMENT), length = get(GL_UNPACK_ROW_LENGTH),
                      skipX = get(GL_UNPACK_SKIP_PIXELS), skipY = get(GL_UNPACK_SKIP_ROWS);
                G(glBindBuffer)(GL_PIXEL_UNPACK_BUFFER, 0);
                G(glPixelStorei)(GL_UNPACK_ALIGNMENT, 1);
                G(glPixelStorei)(GL_UNPACK_ROW_LENGTH, 0);
                G(glPixelStorei)(GL_UNPACK_SKIP_PIXELS, 0);
                G(glPixelStorei)(GL_UNPACK_SKIP_ROWS, 0);
                if (tex)
                    G(glDeleteTextures)(1, &tex);
                G(glGenTextures)(1, &tex);
                G(glBindTexture)(GL_TEXTURE_2D, tex);
                G(glTexImage2D)(GL_TEXTURE_2D, 0, GL_RGBA8, pending.w, pending.h, 0, GL_RGBA,
                                GL_UNSIGNED_BYTE, pixels.data());
                G(glBindBuffer)(GL_PIXEL_UNPACK_BUFFER, unpack);
                G(glPixelStorei)(GL_UNPACK_ALIGNMENT, alignment);
                G(glPixelStorei)(GL_UNPACK_ROW_LENGTH, length);
                G(glPixelStorei)(GL_UNPACK_SKIP_PIXELS, skipX);
                G(glPixelStorei)(GL_UNPACK_SKIP_ROWS, skipY);
                if (!fbo)
                    G(glGenFramebuffers)(1, &fbo);
                G(glBindFramebuffer)(GL_READ_FRAMEBUFFER, fbo);
                G(glFramebufferTexture2D)(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D,
                                          tex, 0);
                if (G(glCheckFramebufferStatus)(GL_READ_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE) {
                    G(glBindFramebuffer)(GL_DRAW_FRAMEBUFFER, 0);
                    G(glDisable)(GL_SCISSOR_TEST);
                    G(glDisable)(GL_FRAMEBUFFER_SRGB);
                    G(glBlitFramebuffer)(0, 0, pending.w, pending.h, 0, pending.h, pending.w, 0,
                                         GL_COLOR_BUFFER_BIT, GL_NEAREST);
                    ok = true;
                    if (std::getenv("MINE_TRACE_CGL"))
                        std::fprintf(
                            stderr,
                            "mine: Vulkan video EGL import fallback read and uploaded %zu bytes\n",
                            bytes);
                }
            }
        }
        if (scissor)
            G(glEnable)(GL_SCISSOR_TEST);
        if (srgb)
            G(glEnable)(GL_FRAMEBUFFER_SRGB);
        G(glBindFramebuffer)(GL_READ_FRAMEBUFFER, rf);
        G(glBindFramebuffer)(GL_DRAW_FRAMEBUFFER, df);
        G(glBindTexture)(GL_TEXTURE_2D, texture);
        if (!cached) {
            if (fbo)
                G(glDeleteFramebuffers)(1, &fbo);
            if (tex)
                G(glDeleteTextures)(1, &tex);
            if (imported != EGL_NO_IMAGE_KHR)
                destroy(display, imported);
        }
        if (exported) {
            if (image.sync_fd >= 0)
                close(image.sync_fd);
            for (int fd : image.fds)
                if (fd >= 0)
                    close(fd);
        }
        restoreContext = eglGetCurrentContext();
        if (std::getenv("MINE_TRACE_CGL_RESTORE"))
            std::fprintf(stderr,
                         "mine: CGL restore-cache context=%p event=draw trigger=%s creates=%llu "
                         "hits=%llu blits=%llu cpu_fallbacks=%llu retired=%llu live=%zu\n",
                         restoreContext, trigger, (unsigned long long)restoreCreates,
                         (unsigned long long)restoreHits, (unsigned long long)restoreBlits,
                         (unsigned long long)restoreCPUFallbacks,
                         (unsigned long long)restoreRetired, restoreImports.size());
        if (ok) {
            pending = {};
            if (used && !tracedEGLComposition && std::getenv("MINE_TRACE_CGL")) {
                tracedEGLComposition = true;
                std::fprintf(
                    stderr,
                    "mine: Vulkan video continued in EGL back buffer (one GPU composition)\n");
            }
        }
        return ok;
    }
};
CGLVideoRenderer::CGLVideoRenderer() : impl(std::make_unique<Impl>()) {}
CGLVideoRenderer::~CGLVideoRenderer() = default;
void CGLVideoRenderer::releaseImports() {
    impl->clearRestoreImports();
}
void CGLVideoRenderer::invalidateProgram(unsigned id) {
    impl->sources.erase(id);
    std::erase_if(impl->pipelines, [id](auto &e) { return std::get<0>(e.first) == id; });
}
void CGLVideoRenderer::bufferData(unsigned target, intptr_t size, const void *data) {
    auto id = boundBuffer(target);
    if (!id)
        return;
    impl->buffers.erase(id);
    if (data && size > 0 && size <= 65536)
        impl->buffers[id].assign(static_cast<const uint8_t *>(data),
                                 static_cast<const uint8_t *>(data) + size);
}
void CGLVideoRenderer::bufferSubData(unsigned target, intptr_t off, intptr_t n, const void *data) {
    auto i = impl->buffers.find(boundBuffer(target));
    if (i == impl->buffers.end())
        return;
    if (!data || off < 0 || n < 0 || size_t(off) > i->second.size() ||
        size_t(n) > i->second.size() - off) {
        impl->buffers.erase(i);
        return;
    }
    std::memcpy(i->second.data() + off, data, n);
}
void CGLVideoRenderer::invalidateBuffer(unsigned target) {
    impl->buffers.erase(boundBuffer(target));
}
void CGLVideoRenderer::deleteBuffers(int n, const unsigned *names) {
    for (int i = 0; i < n; i++)
        impl->buffers.erase(names[i]);
}
void CGLVideoRenderer::clear(unsigned mask) {
    if (!(mask & GL_COLOR_BUFFER_BIT) || get(GL_DRAW_FRAMEBUFFER_BINDING))
        return;
    GLboolean bits[4]{};
    G(glGetBooleanv)(GL_COLOR_WRITEMASK, bits);
    impl->clearValid =
        !G(glIsEnabled)(GL_SCISSOR_TEST) && std::all_of(bits, bits + 4, [](auto v) { return v; });
    if (impl->clearValid)
        G(glGetFloatv)(GL_COLOR_CLEAR_VALUE, impl->clearColor.data());
}
bool CGLVideoRenderer::before(const char *name) {
    if (!std::strcmp(name, "glReadPixels"))
        invalidateBuffer(GL_PIXEL_PACK_BUFFER);
    if (!impl->pending.command)
        return true;
    if (!std::strcmp(name, "glClear") || !std::strcmp(name, "glReadPixels") ||
        !std::strcmp(name, "glDrawArrays") || !std::strcmp(name, "glDrawElements") ||
        !std::strcmp(name, "glFenceSync") || !std::strcmp(name, "glFinish") ||
        !std::strcmp(name, "glFlush"))
        return impl->restore(name);
    return true;
}
bool CGLVideoRenderer::eligible(mine_gfx_device *device) {
    if (!device || !gl_video_compiler_available())
        return false;
    if (impl->checked)
        return impl->registered;
    impl->checked = true;
    Target sample = makeTarget(device, 16, 16);
    // Compositor acceptance selects the presentation mode, not eligibility:
    // a compositor on another physical GPU still receives the frame, composed
    // into the guest back buffer instead of a direct video-surface commit.
    impl->valid(sample.handle && GLsame(sample.info));
    return impl->registered;
}
std::vector<unsigned>
CGLVideoRenderer::sampledPlanes(const std::map<unsigned, GLVideoPlane> &aliases) const {
    std::vector<unsigned> result;
    if (aliases.empty())
        return result;
    GLint program = get(GL_CURRENT_PROGRAM);
    if (!program) {
        for (const auto &[id, plane] : aliases)
            result.push_back(id);
        return result;
    }
    GLint count = 0, maxName = 0;
    G(glGetProgramiv)(program, GL_ACTIVE_UNIFORMS, &count);
    G(glGetProgramiv)(program, GL_ACTIVE_UNIFORM_MAX_LENGTH, &maxName);
    if (maxName <= 0)
        return result;
    std::vector<char> name(maxName);
    GLint active = get(GL_ACTIVE_TEXTURE);
    for (GLint i = 0; i < count; i++) {
        GLsizei length = 0;
        GLint elements = 0;
        GLenum type;
        G(glGetActiveUniform)(program, i, maxName, &length, &elements, &type, name.data());
        if (type != GL_SAMPLER_2D_RECT && type != GL_SAMPLER_2D_RECT_SHADOW &&
            type != GL_INT_SAMPLER_2D_RECT && type != GL_UNSIGNED_INT_SAMPLER_2D_RECT)
            continue;
        std::string base(name.data(), length);
        for (int j = 0; j < elements; j++) {
            std::string element = base;
            if (elements > 1 && base.ends_with("[0]"))
                element = base.substr(0, base.size() - 3) + "[" + std::to_string(j) + "]";
            GLint loc = G(glGetUniformLocation)(program, element.c_str());
            if (loc < 0)
                continue;
            GLint unit = 0;
            G(glGetUniformiv)(program, loc, &unit);
            if (unit < 0 || unit >= get(GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS))
                continue;
            G(glActiveTexture)(GL_TEXTURE0 + unit);
            unsigned id = get(GL_TEXTURE_BINDING_RECTANGLE);
            if (aliases.count(id) && std::find(result.begin(), result.end(), id) == result.end())
                result.push_back(id);
        }
    }
    G(glActiveTexture)(active);
    return result;
}
bool CGLVideoRenderer::draw(unsigned width, unsigned height, unsigned mode,
                            int first, int count, unsigned indexType, const void *indices,
                            const std::map<unsigned, GLVideoPlane> &images) {
    auto &p = *impl;
    bool cleared = p.clearValid;
    p.clearValid = false;
    if (!cleared || p.pending.command || !width || !height || images.empty() || mode != GL_TRIANGLES ||
        first < 0 || count <= 0 || count > 384 || count % 3)
        return false;
    if (get(GL_DRAW_FRAMEBUFFER_BINDING) || get(GL_SAMPLE_BUFFERS) ||
        get(GL_DRAW_BUFFER) != GL_BACK)
        return false;
    for (GLenum state : {GL_BLEND, GL_SCISSOR_TEST, GL_DEPTH_TEST, GL_STENCIL_TEST,
                         GL_COLOR_LOGIC_OP, GL_FRAMEBUFFER_SRGB, GL_RASTERIZER_DISCARD})
        if (G(glIsEnabled)(state))
            return false;
    GLboolean mask[4]{};
    G(glGetBooleanv)(GL_COLOR_WRITEMASK, mask);
    if (!std::all_of(mask, mask + 4, [](auto m) { return m; }))
        return false;
    GLint polygon[2]{};
    G(glGetIntegerv)(GL_POLYGON_MODE, polygon);
    if (polygon[0] != GL_FILL || polygon[1] != GL_FILL)
        return false;
    GLint vp[4]{};
    G(glGetIntegerv)(GL_VIEWPORT, vp);
    if (vp[2]<=0 || vp[3]<=0)return false;
    GLfloat depthRange[2]{};
    G(glGetFloatv)(GL_DEPTH_RANGE,depthRange);
    // OpenGL measures Y from the bottom. The compiled vertex stage already flips clip-space Y.
    mine_gfx_viewport viewport{float(vp[0]),float(height)-float(vp[1])-float(vp[3]),
                               float(vp[2]),float(vp[3]),depthRange[0],depthRange[1]};
    GLuint original = get(GL_CURRENT_PROGRAM);
    GLint linked = 0;
    if (original)
        G(glGetProgramiv)(original, GL_LINK_STATUS, &linked);
    if (!linked)
        return false;
    auto [source, fresh] = p.sources.try_emplace(original);
    if (fresh) {
        auto &saved = source->second;
        saved.vertex = linkedSource(original, GL_VERTEX_SHADER);
        saved.fragment = linkedSource(original, GL_FRAGMENT_SHADER);
        saved.lower = lower_rectangle_shader(saved.fragment);
    }
    if (source->second.vertex.empty() || source->second.fragment.empty())
        return false;
    const auto &lower = source->second.lower;
    if (!lower.supported || !lower.changed)
        return false;
    GLint oldUnit = get(GL_ACTIVE_TEXTURE);
    struct Active {
        GLint unit;
        ~Active() {
            G(glActiveTexture)(unit);
        }
    } active{oldUnit};
    GLVideoValues values;
    std::vector<std::array<unsigned, 4>> swizzles;
    std::vector<mine_gfx_target *> planes;
    std::shared_ptr<mine_gfx_device> sampledDevice;
    for (auto &s : lower.samplers) {
        GLint location = G(glGetUniformLocation)(original, s.name.c_str());
        if (location < 0)
            return false;
        GLint unit = 0;
        G(glGetUniformiv)(original, location, &unit);
        if (unit < 0 || unit >= get(GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS))
            return false;
        G(glActiveTexture)(GL_TEXTURE0 + unit);
        auto it = images.find(get(GL_TEXTURE_BINDING_RECTANGLE));
        if (it == images.end())
            return false;
        if (parameter(GL_TEXTURE_MIN_FILTER) != GL_LINEAR ||
            parameter(GL_TEXTURE_MAG_FILTER) != GL_LINEAR ||
            parameter(GL_TEXTURE_WRAP_S) != GL_CLAMP_TO_EDGE ||
            parameter(GL_TEXTURE_WRAP_T) != GL_CLAMP_TO_EDGE || parameter(GL_TEXTURE_BASE_LEVEL) ||
            parameter(GL_TEXTURE_COMPARE_MODE) != GL_NONE || get(GL_SAMPLER_BINDING))
            return false;
        auto &plane = it->second;
        if (sampledDevice && sampledDevice != plane.device)
            return false;
        sampledDevice = plane.device;
        planes.push_back(plane.texture.get());
        std::array<unsigned, 4> channels = {0, 1, 2, 3};
        if (plane.luminance)
            channels = {0, 0, 0, 5};
        if (plane.chroma)
            channels = {0, 0, 0, 1};
        GLint sw[4]{};
        G(glGetTexParameteriv)(GL_TEXTURE_RECTANGLE, GL_TEXTURE_SWIZZLE_RGBA, sw);
        std::array<unsigned, 4> combined{};
        for (int i = 0; i < 4; i++) {
            switch (sw[i]) {
            case GL_RED:
                combined[i] = channels[0];
                break;
            case GL_GREEN:
                combined[i] = channels[1];
                break;
            case GL_BLUE:
                combined[i] = channels[2];
                break;
            case GL_ALPHA:
                combined[i] = channels[3];
                break;
            case GL_ZERO:
                combined[i] = 4;
                break;
            case GL_ONE:
                combined[i] = 5;
                break;
            default:
                return false;
            }
        }
        swizzles.push_back(combined);
        values[s.inverseExtent] = {1.f / plane.width, 1.f / plane.height};
    }
    auto *device = sampledDevice.get();
    if (!eligible(device))
        return false;
    if (p.renderDevice.get() != device) {
        p.pipelines.clear();
        p.clearRestoreImports();
        p.targets.clear();
        p.sampler.reset();
        p.renderDevice = std::move(sampledDevice);
    }
    unsigned cull = 0;
    if (G(glIsEnabled)(GL_CULL_FACE)) {
        auto face = get(GL_CULL_FACE_MODE);
        if (face != GL_FRONT && face != GL_BACK)
            return false;
        cull = face == GL_FRONT ? MINE_GFX_CULL_FRONT : MINE_GFX_CULL_BACK;
        // The vertex-stage Y flip and Vulkan's framebuffer winding convention
        // together preserve the GL front-face winding.
        if (get(GL_FRONT_FACE) == GL_CW)
            cull |= MINE_GFX_FRONT_CLOCKWISE;
    }
    auto key = std::make_tuple(original, swizzles, cull);
    auto found = p.pipelines.find(key);
    if (found == p.pipelines.end()) {
        GLint number = 0, maxName = 0;
        G(glGetProgramiv)(original, GL_ACTIVE_ATTRIBUTES, &number);
        G(glGetProgramiv)(original, GL_ACTIVE_ATTRIBUTE_MAX_LENGTH, &maxName);
        if (number < 1 || number > 16 || maxName < 1 || maxName > 1024)
            return false;
        std::vector<char> name(maxName);
        std::map<std::string, unsigned> locations;
        for (int i = 0; i < number; i++) {
            GLsizei len = 0;
            GLint n = 0;
            GLenum type;
            G(glGetActiveAttrib)(original, i, maxName, &len, &n, &type, name.data());
            GLint loc = G(glGetAttribLocation)(original, name.data());
            if (n != 1 || loc < 0)
                return false;
            locations.emplace(std::string(name.data(), len), loc);
        }
        Program program;
        std::string diag;
        if (!compile_gl_video(source->second.vertex, source->second.fragment, locations, swizzles,
                              program.code, diag))
            return false;
        const auto &code = program.code;
        mine_gfx_pipeline_options opts{};
        opts.struct_size = sizeof(opts);
        opts.vertex_stride = code.stride;
        opts.attribute_count = code.attributes.size();
        opts.reserved[0] = 70;
        opts.reserved[2] = cull;
        auto v = code.vertex.view(), f = code.fragment.view();
        mine_gfx_pipeline *raw = nullptr;
        if (mine_gfx_pipeline_create_stages(device, &v, &f, &opts, code.attributes.data(), &raw,
                                            nullptr, 0))
            return false;
        program.pipeline = {raw, mine_gfx_pipeline_destroy};
        found = p.pipelines.emplace(std::move(key), std::move(program)).first;
    }
    auto &program = found->second;
    for (auto *stage : {&program.code.vertex, &program.code.fragment})
        for (auto &field : stage->uniforms)
            for (unsigned i = 0; i < field.count; i++) {
                std::string key =
                    field.count == 1 ? field.name : field.name + "[" + std::to_string(i) + "]";
                if (values.count(key))
                    continue;
                GLint loc = G(glGetUniformLocation)(original, key.c_str());
                auto &v = values[key];
                v.assign(field.rows * field.columns, 0.f);
                if (loc >= 0)
                    G(glGetUniformfv)(original, loc, v.data());
            }
    std::vector<uint32_t> order(count);
    if (!indexType) {
        for (int i = 0; i < count; i++)
            order[i] = unsigned(first) + i;
    } else {
        unsigned bytes = indexType == GL_UNSIGNED_INT     ? 4
                         : indexType == GL_UNSIGNED_SHORT ? 2
                         : indexType == GL_UNSIGNED_BYTE  ? 1
                                                          : 0;
        size_t offset = reinterpret_cast<uintptr_t>(indices);
        auto ib = p.geometryBuffer(get(GL_ELEMENT_ARRAY_BUFFER_BINDING));
        if (!bytes || ib == p.buffers.end() || offset > ib->second.size() ||
            size_t(count) * bytes > ib->second.size() - offset)
            return false;
        for (int i = 0; i < count; i++)
            std::memcpy(&order[i], ib->second.data() + offset + i * bytes, bytes);
    }
    std::vector<uint8_t> vertices(size_t(count) * program.code.stride);
    for (auto &a : program.code.attributes) {
        auto query = [&](GLenum key) {
            GLint value = 0;
            G(glGetVertexAttribiv)(a.location, key, &value);
            return value;
        };
        GLint components = query(GL_VERTEX_ATTRIB_ARRAY_SIZE);
        int stride = query(GL_VERTEX_ATTRIB_ARRAY_STRIDE);
        auto data = p.geometryBuffer(query(GL_VERTEX_ATTRIB_ARRAY_BUFFER_BINDING));
        if (!query(GL_VERTEX_ATTRIB_ARRAY_ENABLED) ||
            query(GL_VERTEX_ATTRIB_ARRAY_TYPE) != GL_FLOAT ||
            query(GL_VERTEX_ATTRIB_ARRAY_DIVISOR) || components < 1 || components > 4 ||
            stride < 0 || data == p.buffers.end())
            return false;
        if (!stride)
            stride = components * 4;
        void *ptr = nullptr;
        G(glGetVertexAttribPointerv)(a.location, GL_VERTEX_ATTRIB_ARRAY_POINTER, &ptr);
        for (int i = 0; i < count; i++) {
            uint64_t off = reinterpret_cast<uintptr_t>(ptr), step = uint64_t(order[i]) * stride;
            if (off > data->second.size() || step > data->second.size() - off)
                return false;
            off += step;
            if (unsigned(components) * 4 > data->second.size() - off)
                return false;
            float v[4] = {0, 0, 0, 1};
            std::memcpy(v, data->second.data() + off, components * 4);
            std::memcpy(vertices.data() + i * program.code.stride + a.offset, v, a.components * 4);
        }
    }
    if (width != p.targetWidth || height != p.targetHeight) {
        p.clearRestoreImports();
        p.targets.clear();
        p.targetWidth = width;
        p.targetHeight = height;
    }
    auto available = std::find_if(p.targets.begin(), p.targets.end(), [](auto &t) {
        return mine_gfx_target_write_available(t.handle.get());
    });
    if (available == p.targets.end()) {
        if (p.targets.size() >= 3)
            return false;
        Target allocated = makeTarget(device, width, height);
        if (!allocated.handle)
            return false;
        p.targets.push_back(std::move(allocated));
        available = std::prev(p.targets.end());
    }
    auto &target = *available;
    if (!p.sampler) {
        // Eligibility requires linear filtering and clamp-to-edge on every
        // plane. All draws on this device can reuse the immutable sampler.
        mine_gfx_sampler_options options{1, 1, 0, 0, 0};
        mine_gfx_sampler *sampler = nullptr;
        if (mine_gfx_sampler_create(device, &options, &sampler, nullptr, 0))
            return false;
        p.sampler.reset(sampler);
    }
    // Render even when the compositor cannot take this attachment directly.
    // The flush path either commits the target or composes it into the guest
    // back buffer; neither involves a CPU transfer of decoded pixels.
    std::string diag;
    auto command =
        render_gl_video(device, program.code, program.pipeline.get(), target.handle.get(),
                        p.sampler.get(), planes, values, vertices.data(), vertices.size(), count,
                        p.clearColor.data(), diag, &viewport);
    if (!command)
        return false;
    p.pending = {std::move(command), target.info, target.modifier, width, height, target.handle};
    return true;
}
bool CGLVideoRenderer::present(const std::shared_ptr<WaylandGLWindow> &window) {
    auto &p = *impl;
    if (!p.pending.command)
        return false;
    if (p.sink.present(window, p.pending.command, p.pending.info, p.pending.modifier,
                       p.pending.w, p.pending.h)) {
        p.pending = {};
        p.clearValid = false;
        if (!p.tracedDirect && std::getenv("MINE_TRACE_CGL")) {
            p.tracedDirect = true;
            std::fprintf(stderr, "mine: Vulkan video directly committed final GPU attachment\n");
        }
        return true;
    }
    return false;
}
} // namespace mine
