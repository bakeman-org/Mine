// SPDX-License-Identifier: MIT
#include "glsl_video.hpp"
#include "rect_lowering.hpp"
#include <algorithm>
#include <cctype>
#include <charconv>
#include <cstring>
#include <dlfcn.h>
#include <set>
#include <shaderc/shaderc.h>
#include <stdexcept>
namespace mine {
namespace {
struct Invalid : std::runtime_error {
    using std::runtime_error::runtime_error;
};
struct Token {
    std::string text;
    size_t begin, end;
};
struct Edit {
    size_t begin, end;
    std::string text;
};
using Locations = std::map<std::string, unsigned>;
unsigned align(unsigned value, unsigned alignment) {
    return (value + alignment - 1) & ~(alignment - 1);
}
bool ident(char c) {
    return std::isalnum(static_cast<unsigned char>(c)) || c == '_';
}
std::vector<Token> tokens(const std::string &input, std::vector<Edit> &edits) {
    std::vector<Token> result;
    for (size_t i = 0; i < input.size();) {
        size_t start = i;
        auto c = static_cast<unsigned char>(input[i++]);
        if (std::isspace(c))
            continue;
        if (c == '/' && i < input.size() && input[i] == '/') {
            i = input.find('\n', i);
            if (i == std::string::npos)
                break;
            continue;
        }
        if (c == '/' && i < input.size() && input[i] == '*') {
            i = input.find("*/", i + 1);
            if (i == std::string::npos)
                throw Invalid("unterminated GLSL comment");
            i += 2;
            continue;
        }
        if (c == '#') {
            i = input.find('\n', start);
            if (i == std::string::npos)
                i = input.size();
            std::string directive = input.substr(start + 1, i - start - 1);
            directive.erase(std::remove_if(directive.begin(), directive.end(),
                                           [](unsigned char ch) { return std::isspace(ch); }),
                            directive.end());
            if (directive != "version110" && directive != "version120" &&
                directive != "extensionGL_ARB_texture_rectangle:enable" &&
                directive != "extensionGL_ARB_texture_rectangle:require")
                throw Invalid("GLSL directive outside rectangle render support");
            edits.push_back({start, i, {}});
            continue;
        }
        if (ident(c))
            while (i < input.size() && ident(input[i]))
                i++;
        result.push_back({input.substr(start, i - start), start, i});
    }
    return result;
}
struct Type {
    unsigned rows, columns;
};
Type typeOf(const std::string &t) {
    if (t == "float")
        return {1, 1};
    if (t.size() == 4 && t.substr(0, 3) == "vec" && t[3] >= '2' && t[3] <= '4')
        return {unsigned(t[3] - '0'), 1};
    if (t.size() == 4 && t.substr(0, 3) == "mat" && t[3] >= '2' && t[3] <= '4')
        return {unsigned(t[3] - '0'), unsigned(t[3] - '0')};
    throw Invalid("unsupported GLSL uniform or interface type");
}
unsigned decimal(const std::string &s) {
    unsigned n = 0;
    auto [end, err] = std::from_chars(s.data(), s.data() + s.size(), n);
    if (err != std::errc{} || end != s.data() + s.size() || !n || n > 256)
        throw Invalid("unsupported uniform array length");
    return n;
}
void reflect(GLVideoStage &stage, unsigned kind, unsigned slot, unsigned type = 0,
             unsigned bytes = 0, unsigned set = 0) {
    stage.resources.push_back({kind, slot, 0, type, 0, bytes, set, 0});
}
std::string lowerStage(const std::string &source, bool fragment, const Locations &locations,
                       Locations &varyings, const std::vector<std::array<unsigned, 4>> &swizzles,
                       GLVideoProgram &program) {
    auto &stage = fragment ? program.fragment : program.vertex;
    std::vector<Edit> edits;
    auto ts = tokens(source, edits);
    std::string prefix = "#version 450\n", block;
    unsigned end = 0, brace = 0;
    bool main = false, color = false;
    std::set<std::string> declarations;
    auto at = [&](size_t i) -> const std::string & {
        if (i >= ts.size())
            throw Invalid("incomplete GLSL declaration");
        return ts[i].text;
    };
    for (size_t i = 0; i < ts.size(); i++) {
        const auto &t = ts[i];
        if (t.text.rfind("_mine_vk_", 0) == 0)
            throw Invalid("GLSL compiler identifier collision");
        if (t.text == "{") {
            brace++;
            continue;
        }
        if (t.text == "}") {
            if (!brace)
                throw Invalid("unbalanced GLSL braces");
            brace--;
            continue;
        }
        if (t.text == "attribute" || t.text == "varying" || t.text == "uniform") {
            if (brace)
                throw Invalid("stage declaration outside global scope");
            const auto &type = at(i + 1), &name = at(i + 2);
            size_t last = i + 3;
            if (!std::isalpha(static_cast<unsigned char>(name.front())) && name.front() != '_')
                throw Invalid("invalid stage identifier");
            if (!declarations.insert(name).second)
                throw Invalid("duplicate stage declaration");
            unsigned count = 1;
            bool array = at(last) == "[";
            if (array) {
                count = decimal(at(last + 1));
                if (at(last + 2) != "]")
                    throw Invalid("invalid uniform array");
                last += 3;
            }
            if (at(last) != ";")
                throw Invalid("compound GLSL declarations unsupported");
            if (t.text == "uniform" && type == "sampler2D") {
                auto found = std::find(program.samplers.begin(), program.samplers.end(), name);
                if (!fragment || array || found == program.samplers.end())
                    throw Invalid("unsupported sampler");
                unsigned idx = found - program.samplers.begin();
                std::string id = std::to_string(idx);
                prefix +=
                    "layout(set=1,binding=" + std::to_string(MINE_MSL_FRAGMENT_TEXTURE_BASE + idx) +
                    ") uniform texture2D _mine_vk_image" + id + ";\n";
                prefix +=
                    "layout(set=1,binding=" + std::to_string(MINE_MSL_FRAGMENT_SAMPLER_BASE + idx) +
                    ") uniform sampler _mine_vk_sampler" + id + ";\n";
                const char *components[] = {"c.r", "c.g", "c.b", "c.a", "0.0", "1.0"};
                std::string args;
                for (auto c : swizzles[idx]) {
                    if (c >= 6)
                        throw Invalid("invalid texture swizzle");
                    if (!args.empty())
                        args += ',';
                    args += components[c];
                }
                prefix += "vec4 _mine_vk_sample" + id +
                          "(vec2 uv){vec4 c=texture(sampler2D(_mine_vk_image" + id +
                          ",_mine_vk_sampler" + id + "),uv);return vec4(" + args + ");}\n";
                reflect(stage, MINE_MSL_SAMPLED_IMAGE_2D, idx, 0, 0, 1);
                reflect(stage, MINE_MSL_SAMPLER, idx, 0, 0, 1);
            } else if (t.text == "uniform") {
                Type u = typeOf(type);
                unsigned alignment = array || u.columns > 1 || u.rows >= 3 ? 16 : u.rows * 4;
                unsigned offset = align(end, alignment),
                         span = u.columns > 1 ? u.columns * 16 : u.rows * 4;
                unsigned stride = array ? align(span, 16) : span;
                block += "layout(offset=" + std::to_string(offset) + ") " + type + " " + name +
                         (array ? "[" + std::to_string(count) + "]" : "") + ";\n";
                stage.uniforms.push_back({name, offset, count, u.rows, u.columns, stride});
                end = offset + stride * count;
                if (end > 65536)
                    throw Invalid("uniform block exceeds supported extent");
            } else {
                Type u = typeOf(type);
                if (array || u.columns > 1)
                    throw Invalid("unsupported attribute or varying type");
                bool attribute = t.text == "attribute";
                unsigned loc = 0;
                std::string mode;
                if (attribute) {
                    auto found = locations.find(name);
                    if (fragment || found == locations.end())
                        throw Invalid("unresolved vertex attribute");
                    loc = found->second;
                    mode = "in";
                    reflect(stage, MINE_MSL_INPUT, loc, u.rows);
                    program.attributes.push_back({loc, u.rows, program.stride, 0});
                    program.stride += u.rows * 4;
                } else {
                    if (fragment) {
                        auto found = varyings.find(name);
                        if (found == varyings.end())
                            throw Invalid("unmatched fragment varying");
                        loc = found->second;
                    } else {
                        loc = varyings.size();
                        varyings.emplace(name, loc);
                    }
                    mode = fragment ? "in" : "out";
                    reflect(stage, fragment ? MINE_MSL_INPUT : MINE_MSL_OUTPUT, loc, u.rows);
                }
                prefix += "layout(location=" + std::to_string(loc) + ") " + mode + " " + type +
                          " " + name + ";\n";
            }
            edits.push_back({t.begin, ts[last].end, {}});
            i = last;
            continue;
        }
        if (t.text == "main") {
            if (brace || main || !i || at(i - 1) != "void" || at(i + 1) != "(")
                throw Invalid("unrecognized GLSL entry point");
            main = true;
            if (!fragment)
                edits.push_back({t.begin, t.end, "_mine_vk_main"});
            continue;
        }
        if (t.text == "texture2D") {
            if (!fragment || at(i + 1) != "(" || at(i + 3) != ",")
                throw Invalid("unsupported texture lookup signature");
            auto pos = std::find(program.samplers.begin(), program.samplers.end(), at(i + 2));
            if (pos == program.samplers.end())
                throw Invalid("unsupported texture lookup");
            edits.push_back(
                {t.begin, ts[i + 3].end,
                 "_mine_vk_sample" + std::to_string(pos - program.samplers.begin()) + "("});
            i += 3;
            continue;
        }
        if (t.text == "gl_FragColor" && fragment) {
            color = true;
            edits.push_back({t.begin, t.end, "_mine_vk_color"});
            continue;
        }
        if (t.text.rfind("gl_", 0) == 0 && (fragment || t.text != "gl_Position"))
            throw Invalid("GL fixed-function input outside Vulkan render support");
        if (t.text == "dFdx" || t.text == "dFdy" || t.text == "fwidth")
            throw Invalid("GL derivatives outside Vulkan render support");
    }
    if (brace || !main || (fragment && !color))
        throw Invalid("missing GLSL output or entry");
    if (fragment) {
        prefix += "layout(location=0) out vec4 _mine_vk_color;\n";
        reflect(stage, MINE_MSL_OUTPUT, 0, MINE_MSL_F32X4);
    }
    if (end) {
        stage.uniformBytes = align(end, 16);
        prefix += "layout(std140,set=" + std::to_string(fragment ? 1 : 0) +
                  ",binding=0) uniform _mine_vk_block{\n" + block + "};\n";
        reflect(stage, MINE_MSL_BUFFER, 0, 0, stage.uniformBytes, fragment ? 1 : 0);
    }
    std::string body = source;
    std::sort(edits.begin(), edits.end(), [](auto &a, auto &b) { return a.begin > b.begin; });
    for (const auto &e : edits)
        body.replace(e.begin, e.end - e.begin, e.text);
    if (!fragment)
        body += "\nvoid "
                "main(){_mine_vk_main();gl_Position.y=-gl_Position.y;gl_Position.z=(gl_Position.z+"
                "gl_Position.w)*0.5;}\n";
    return prefix + body;
}
struct CompilerAPI {
    void *library = nullptr;
#define SHADER_ENTRY(name) decltype(&shaderc_##name) name = nullptr;
    SHADER_ENTRY(compiler_initialize)
    SHADER_ENTRY(compiler_release) SHADER_ENTRY(compile_options_initialize)
        SHADER_ENTRY(compile_options_release) SHADER_ENTRY(compile_options_set_target_env)
            SHADER_ENTRY(compile_into_spv) SHADER_ENTRY(result_get_compilation_status)
                SHADER_ENTRY(result_get_error_message) SHADER_ENTRY(result_get_length)
                    SHADER_ENTRY(result_get_bytes) SHADER_ENTRY(result_release)
#undef SHADER_ENTRY
                        bool ready = false;
    CompilerAPI() {
        for (const char *name : {"libshaderc_shared.so.1", "libshaderc.so.1",
                                 "libshaderc_shared.so", "libshaderc.so"}) {
            library = dlopen(name, RTLD_NOW | RTLD_LOCAL);
            if (library)
                break;
        }
        if (!library)
            return;
#define SHADER_ENTRY(name)                                                                         \
    name = reinterpret_cast<decltype(name)>(dlsym(library, "shaderc_" #name));                     \
    if (!name)                                                                                     \
        return;
        SHADER_ENTRY(compiler_initialize)
        SHADER_ENTRY(compiler_release) SHADER_ENTRY(compile_options_initialize)
            SHADER_ENTRY(compile_options_release) SHADER_ENTRY(compile_options_set_target_env)
                SHADER_ENTRY(compile_into_spv) SHADER_ENTRY(result_get_compilation_status)
                    SHADER_ENTRY(result_get_error_message) SHADER_ENTRY(result_get_length)
                        SHADER_ENTRY(result_get_bytes) SHADER_ENTRY(result_release)
#undef SHADER_ENTRY
                            ready = true;
    }
    ~CompilerAPI() {
        if (library)
            dlclose(library);
    }
};
CompilerAPI &compilerAPI() {
    static CompilerAPI api;
    return api;
}
} // namespace
bool gl_video_compiler_available() {
    return compilerAPI().ready;
}
bool compile_gl_video(const std::string &vertex, const std::string &fragment,
                      const Locations &locations,
                      const std::vector<std::array<unsigned, 4>> &swizzles, GLVideoProgram &out,
                      std::string &diag) {
    try {
        GLVideoProgram program;
        Locations varyings;
        auto lowered = lower_rectangle_shader(fragment);
        if (!lowered.supported || !lowered.changed)
            throw Invalid("fragment shader has no supported rectangle lookup");
        if (lowered.samplers.size() != swizzles.size() || swizzles.size() > 16)
            throw Invalid("rectangle sampler state mismatch");
        for (const auto &sampler : lowered.samplers)
            program.samplers.push_back(sampler.name);
        auto &api = compilerAPI();
        if (!api.ready)
            throw Invalid("GLSL Vulkan compiler unavailable");
        std::unique_ptr<shaderc_compiler, decltype(api.compiler_release)> compiler(
            api.compiler_initialize(), api.compiler_release);
        std::unique_ptr<shaderc_compile_options, decltype(api.compile_options_release)> options(
            api.compile_options_initialize(), api.compile_options_release);
        if (!compiler || !options)
            throw Invalid("GLSL Vulkan compiler initialization failed");
        api.compile_options_set_target_env(options.get(), shaderc_target_env_vulkan,
                                           shaderc_env_version_vulkan_1_2);
        for (bool isFragment : {false, true}) {
            auto source = lowerStage(isFragment ? lowered.source : vertex, isFragment, locations,
                                     varyings, swizzles, program);
            std::unique_ptr<shaderc_compilation_result, decltype(api.result_release)> result(
                api.compile_into_spv(compiler.get(), source.data(), source.size(),
                                     isFragment ? shaderc_fragment_shader : shaderc_vertex_shader,
                                     "gl-video", "main", options.get()),
                api.result_release);
            if (!result)
                throw Invalid("GLSL compilation failed");
            if (api.result_get_compilation_status(result.get()) !=
                shaderc_compilation_status_success)
                throw Invalid(api.result_get_error_message(result.get()));
            size_t bytes = api.result_get_length(result.get());
            if (bytes < 20 || bytes % 4)
                throw Invalid("invalid compiler output");
            auto &stage = isFragment ? program.fragment : program.vertex;
            stage.words.resize(bytes / 4);
            std::memcpy(stage.words.data(), api.result_get_bytes(result.get()), bytes);
        }
        out = std::move(program);
        diag.clear();
        return true;
    } catch (const std::exception &e) {
        diag = e.what();
        return false;
    }
}
} // namespace mine

namespace mine {
VideoCommand render_gl_video(mine_gfx_device *device, const GLVideoProgram &program,
                             mine_gfx_pipeline *pipeline, mine_gfx_target *destination,
                             mine_gfx_sampler *sampler,
                             const std::vector<mine_gfx_target *> &planes,
                             const GLVideoValues &values, const void *vertices, size_t vertexBytes,
                             unsigned vertexCount, const float clearColor[4], std::string &diag,
                             const mine_gfx_viewport *viewport) {
    char text[1024]{};
    try {
        if (!device || !destination || !pipeline || !sampler || !vertices || !clearColor ||
            !vertexCount || !program.stride || uint64_t(vertexCount) * program.stride != vertexBytes ||
            planes.size() != program.samplers.size())
            throw Invalid("invalid video draw inputs");
        auto buffer = [&](size_t bytes, unsigned use) {
            mine_gfx_buffer *raw = nullptr;
            if (mine_gfx_buffer_create(device, bytes, use, &raw, text, sizeof(text)))
                throw Invalid(text);
            return std::shared_ptr<mine_gfx_buffer>(raw, mine_gfx_buffer_destroy);
        };
        auto geometry = buffer(vertexBytes, MINE_GFX_VERTEX_BUFFER);
        std::memcpy(mine_gfx_buffer_contents(geometry.get()), vertices, vertexBytes);
        std::vector<std::shared_ptr<mine_gfx_buffer>> uniformOwners;
        std::vector<mine_gfx_buffer_binding> bindings;
        for (unsigned k = 0; k < 2; k++) {
            const auto &stage = k ? program.fragment : program.vertex;
            if (!stage.uniformBytes)
                continue;
            auto owner = buffer(stage.uniformBytes, MINE_GFX_CONSTANT_BUFFER);
            auto block = static_cast<unsigned char *>(mine_gfx_buffer_contents(owner.get()));
            std::memset(block, 0, stage.uniformBytes);
            for (const auto &field : stage.uniforms)
                for (unsigned i = 0; i < field.count; i++) {
                    auto name =
                        field.count == 1 ? field.name : field.name + "[" + std::to_string(i) + "]";
                    auto position = values.find(name);
                    if (position == values.end() ||
                        position->second.size() != field.rows * field.columns)
                        throw Invalid("unavailable original uniform value");
                    for (unsigned c = 0; c < field.columns; c++)
                        std::memcpy(block + field.offset + field.stride * i + 16 * c,
                                    position->second.data() + c * field.rows, field.rows * 4);
                }
            bindings.push_back(
                {k ? MINE_MSL_FRAGMENT : MINE_MSL_VERTEX, 0, owner.get(), 0, stage.uniformBytes});
            uniformOwners.push_back(std::move(owner));
        }
        std::vector<mine_gfx_render_texture> textures;
        std::vector<mine_gfx_render_sampler> samplers;
        for (unsigned slot = 0; slot < planes.size(); slot++) {
            if (!planes[slot])
                throw Invalid("missing decoded plane");
            textures.push_back({slot, 0, planes[slot]});
            samplers.push_back({slot, 0, sampler});
        }
        mine_gfx_group *rawGroup = nullptr;
        if (mine_gfx_group_create_render(pipeline, bindings.data(), bindings.size(),
                                         textures.data(), textures.size(), samplers.data(),
                                         samplers.size(), &rawGroup, text, sizeof(text)))
            throw Invalid(text);
        std::unique_ptr<mine_gfx_group, decltype(&mine_gfx_group_destroy)> group(
            rawGroup, mine_gfx_group_destroy);
        mine_gfx_pass_options pass{};
        pass.struct_size = sizeof(pass);
        pass.clear_depth = 1;
        std::copy_n(clearColor, 4, pass.clear_color);
        mine_gfx_command *rawCommand = nullptr;
        if (mine_gfx_command_create(device, destination, &pass, &rawCommand, text, sizeof(text)))
            throw Invalid(text);
        VideoCommand command(rawCommand, mine_gfx_command_destroy);
        if (viewport && mine_gfx_command_viewport(command.get(),viewport,text,sizeof(text)))
            throw Invalid(text);
        if (mine_gfx_command_draw(command.get(), group.get(), geometry.get(), 0, 0, vertexCount,
                                  text, sizeof(text)) ||
            mine_gfx_command_commit(command.get(), text, sizeof(text)))
            throw Invalid(text);
        diag.clear();
        return command;
    } catch (const std::exception &e) {
        diag = e.what();
        return {};
    }
}
} // namespace mine
