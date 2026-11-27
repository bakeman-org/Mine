// SPDX-License-Identifier: MIT
#pragma once
#include <array>
#include <map>
#include <memory>
#include <mine_gfx.h>
#include <string>
#include <vector>
namespace mine {
struct GLVideoField {
    std::string name;
    unsigned offset, count, rows, columns, stride;
};
struct GLVideoStage {
    std::vector<uint32_t> words;
    std::vector<mine_msl_resource> resources;
    std::vector<GLVideoField> uniforms;
    unsigned uniformBytes = 0;
    mine_air_render_stage view() const {
        return {words.data(), words.size(), resources.data(), resources.size(), "main"};
    }
};
struct GLVideoProgram {
    GLVideoStage vertex, fragment;
    std::vector<mine_gfx_vertex_attribute> attributes;
    std::vector<std::string> samplers;
    unsigned stride = 0;
};
// Swizzles address r,g,b,a,zero,one (0..5), in the same order as the source
// program's rectangle sampler declarations. GLSL expressions and uniforms are
// evaluated by the shader compiler; the client supplies original linked locations.
bool gl_video_compiler_available();
bool compile_gl_video(const std::string &vertex, const std::string &fragment,
                      const std::map<std::string, unsigned> &locations,
                      const std::vector<std::array<unsigned, 4>> &swizzles, GLVideoProgram &out,
                      std::string &diagnostic);
} // namespace mine
namespace mine {
using GLVideoValues = std::map<std::string, std::vector<float>>;
using VideoCommand = std::shared_ptr<mine_gfx_command>;
// Source aliases are read-only views returned by decode_metal_plane. All guest
// state is copied before submission; the GPU command retains every image.
VideoCommand render_gl_video(mine_gfx_device *, const GLVideoProgram &, mine_gfx_pipeline *,
                             mine_gfx_target *destination, mine_gfx_sampler *,
                             const std::vector<mine_gfx_target *> &planes, const GLVideoValues &,
                             const void *vertices, size_t vertexBytes, unsigned vertexCount,
                             const float clearColor[4], std::string &diagnostic,
                             const mine_gfx_viewport *viewport = nullptr);
} // namespace mine
