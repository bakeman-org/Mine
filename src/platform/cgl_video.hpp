// SPDX-License-Identifier: MIT
#pragma once
#include "glsl_video.hpp"
#include "video_present.hpp"
#include <memory>
namespace mine {
struct GLVideoPlane {
    std::shared_ptr<mine_gfx_device> device;
    std::shared_ptr<mine_gfx_target> texture;
    unsigned width, height;
    bool luminance, chroma;
};
class CGLVideoRenderer {
    struct Impl;
    std::unique_ptr<Impl> impl;

  public:
    CGLVideoRenderer();
    ~CGLVideoRenderer();
    void invalidateProgram(unsigned);
    // Called while the renderer's owning CGL context is current.
    void releaseImports();
    void bufferData(unsigned target, intptr_t bytes, const void *data);
    void bufferSubData(unsigned target, intptr_t offset, intptr_t bytes, const void *data);
    void invalidateBuffer(unsigned target);
    void deleteBuffers(int count, const unsigned *buffers);
    void clear(unsigned mask);
    std::vector<unsigned> sampledPlanes(const std::map<unsigned, GLVideoPlane> &) const;
    // before observes any GL operation which can consume earlier framebuffer
    // work, including a fence. A subsequent drawing/reading client sees it.
    bool before(const char *entry);
    bool draw(unsigned width, unsigned height, unsigned mode, int first, int count,
              unsigned indexType, const void *indices, const std::map<unsigned, GLVideoPlane> &);
    bool present(const std::shared_ptr<WaylandGLWindow> &);
    bool eligible(mine_gfx_device *);
};
bool cgl_video_requested();
bool cgl_video_session_enabled();
bool cgl_video_window_eligible(std::shared_ptr<mine_gfx_device> &probeDevice);
} // namespace mine
