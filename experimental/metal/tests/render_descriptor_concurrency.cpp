/* SPDX-License-Identifier: MIT */
#include "mine_gfx.h"

#include <array>
#include <barrier>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <stdexcept>
#include <thread>
#include <vector>

namespace {
constexpr char shader[] = R"(
#include <metal_stdlib>
using namespace metal;
struct VertexInput { float4 position [[attribute(0)]]; };
struct VertexOutput { float4 position [[position]]; };
struct FragmentOutput { float4 color [[color(0)]]; };

vertex VertexOutput place(VertexInput vertex [[stage_in]]) {
    VertexOutput result = {};
    result.position = vertex.position;
    return result;
}

fragment FragmentOutput shade(constant float4 &paint [[buffer(0)]],
                              texture2d<float> source [[texture(0)]],
                              sampler nearest [[sampler(0)]]) {
    FragmentOutput result = {};
    result.color = paint * source.sample(nearest, float2(0.5));
    return result;
}
)";

void check(int status, const char *diagnostic) {
    if (status) throw std::runtime_error(diagnostic);
}

struct Worker {
    std::array<float,4> color;
    mine_gfx_buffer *paint = nullptr;
    mine_gfx_group *group = nullptr;
    int status = 0;
    char diagnostic[1024]{};
};
}

int main(int argc, char **argv) try {
    using Clock = std::chrono::steady_clock;
    const unsigned workers = argc > 1 ? std::atoi(argv[1]) : 4;
    const unsigned iterations = argc > 2 ? std::atoi(argv[2]) : 256;
    if (!workers || workers > 16 || !iterations) return 2;
    const char *selection = std::getenv("MINE_METAL_TEST_VENDOR");
    const auto vendor = selection ? std::strtoul(selection, nullptr, 0) : 0;
    const bool validation = std::getenv("MINE_METAL_VALIDATION");
    char diag[1024]{};
    auto checked = [&](int status) { check(status, diag); };

    size_t devices = 0;
    if (mine_gfx_device_list(vendor, nullptr, 0, &devices, diag, sizeof(diag)) || !devices) {
        std::fprintf(stderr, "No usable Vulkan graphics device: %s\n", diag);
        return 77;
    }
    mine_gfx_device *device = nullptr;
    checked(mine_gfx_device_create(vendor, validation ? MINE_GFX_VALIDATION : 0, &device, diag, sizeof(diag)));
    mine_msl_library *library = nullptr;
    checked(mine_msl_parse_library(shader, sizeof(shader)-1, &library, diag, sizeof(diag)));
    mine_msl_module *vertex = nullptr, *fragment = nullptr;
    const mine_msl_options vOptions{sizeof(vOptions), MINE_MSL_VERTEX, 0, 0};
    const mine_msl_options fOptions{sizeof(fOptions), MINE_MSL_FRAGMENT, 0, 0};
    checked(mine_msl_compile_stage(library, "place", &vOptions, &vertex, diag, sizeof(diag)));
    checked(mine_msl_compile_stage(library, "shade", &fOptions, &fragment, diag, sizeof(diag)));
    mine_gfx_pipeline *pipeline = nullptr;
    mine_gfx_pipeline_options pipelineOptions{};
    pipelineOptions.struct_size = sizeof(pipelineOptions);
    pipelineOptions.vertex_stride = 4*sizeof(float);
    pipelineOptions.attribute_count = 1;
    pipelineOptions.reserved[0] = 70;
    const mine_gfx_vertex_attribute position{0, 4, 0, 0};
    checked(mine_gfx_pipeline_create(device, vertex, fragment, &pipelineOptions, &position, &pipeline, diag, sizeof(diag)));
    mine_gfx_buffer *vertices = nullptr;
    const float points[] = {-1,-1,0,1, 3,-1,0,1, -1,3,0,1};
    checked(mine_gfx_buffer_create(device, sizeof(points), MINE_GFX_VERTEX_BUFFER, &vertices, diag, sizeof(diag)));
    std::memcpy(mine_gfx_buffer_contents(vertices), points, sizeof(points));

    mine_gfx_target *source = nullptr;
    mine_gfx_sampler *sampler = nullptr;
    mine_gfx_command *clear = nullptr;
    checked(mine_gfx_target_create_format(device, 8, 8, 70, &source, diag, sizeof(diag)));
    const mine_gfx_pass_options clearWhite{sizeof(clearWhite), 0, {1,1,1,1}, 1, 0};
    checked(mine_gfx_command_create(device, source, &clearWhite, &clear, diag, sizeof(diag)));
    checked(mine_gfx_command_commit(clear, diag, sizeof(diag)));
    checked(mine_gfx_command_finish(clear, 2000000000, diag, sizeof(diag)));
    mine_gfx_command_destroy(clear);
    const mine_gfx_sampler_options nearest{};
    checked(mine_gfx_sampler_create(device, &nearest, &sampler, diag, sizeof(diag)));
    const mine_gfx_render_texture textureBinding{0, 0, source};
    const mine_gfx_render_sampler samplerBinding{0, 0, sampler};

    std::vector<Worker> state(workers);
    for (unsigned i = 0; i < workers; ++i) {
        auto &worker = state[i];
        worker.color = {float(3+i)/32, float(21-i)/32, float(10+i)/32, 1};
        checked(mine_gfx_buffer_create(device, sizeof(worker.color), MINE_GFX_CONSTANT_BUFFER,
                                       &worker.paint, diag, sizeof(diag)));
        std::memcpy(mine_gfx_buffer_contents(worker.paint), worker.color.data(), sizeof(worker.color));
    }

    const auto before = mine_gfx_device_stats(device);
    std::barrier start(workers+1);
    std::vector<std::jthread> threads;
    for (auto &worker : state) {
        threads.emplace_back([&worker, &start, iterations, pipeline, &textureBinding, &samplerBinding] {
            const mine_gfx_buffer_binding paint{MINE_MSL_FRAGMENT, 0, worker.paint, 0, sizeof(worker.color)};
            start.arrive_and_wait();
            for (unsigned i = 0; i < iterations; ++i) {
                worker.status = mine_gfx_group_create_render(pipeline, &paint, 1, &textureBinding, 1,
                    &samplerBinding, 1, &worker.group, worker.diagnostic, sizeof(worker.diagnostic));
                if (worker.status || i+1 == iterations) return;
                mine_gfx_group_destroy(worker.group);
                worker.group = nullptr;
            }
        });
    }
    const auto begin = Clock::now();
    start.arrive_and_wait();
    for (auto &thread : threads) thread.join();
    const auto elapsed = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-begin).count();
    for (const auto &worker : state) check(worker.status, worker.diagnostic);
    if (mine_gfx_device_stats(device).group_creates-before.group_creates != uint64_t(workers)*iterations)
        throw std::runtime_error("parallel descriptor allocation count differs from registered work");

    for (auto &worker : state) {
        mine_gfx_target *target = nullptr;
        mine_gfx_command *render = nullptr;
        const mine_gfx_pass_options pass{sizeof(pass), MINE_GFX_READBACK, {0,0,0,0}, 1, 0};
        checked(mine_gfx_target_create_format(device, 8, 8, 70, &target, diag, sizeof(diag)));
        checked(mine_gfx_command_create(device, target, &pass, &render, diag, sizeof(diag)));
        checked(mine_gfx_command_draw(render, worker.group, vertices, 0, 0, 3, diag, sizeof(diag)));
        mine_gfx_group_destroy(worker.group);
        checked(mine_gfx_command_commit(render, diag, sizeof(diag)));
        std::array<unsigned char,8*8*4> pixels{};
        checked(mine_gfx_command_readback(render, pixels.data(), pixels.size(), 2000000000, diag, sizeof(diag)));
        for (size_t i = 0; i < pixels.size(); ++i)
            if (std::abs(float(pixels[i])-255*worker.color[i%4])>1)
                throw std::runtime_error("worker's sampled pixels differ from its own descriptors");
        mine_gfx_command_destroy(render);
        mine_gfx_target_destroy(target);
        mine_gfx_buffer_destroy(worker.paint);
    }
    const auto stats = mine_gfx_device_stats(device);
    if (stats.validation_errors || stats.draws-before.draws != workers)
        throw std::runtime_error("Vulkan validation or draw count failure");
    mine_gfx_sampler_destroy(sampler);
    mine_gfx_target_destroy(source);
    mine_gfx_buffer_destroy(vertices);
    mine_gfx_pipeline_destroy(pipeline);
    mine_msl_module_destroy(fragment);
    mine_msl_module_destroy(vertex);
    mine_msl_library_destroy(library);
    const auto gpu = mine_gfx_device_info(device);
    mine_gfx_device_destroy(device);
    std::printf("{\"vendor\":%u,\"threads\":%u,\"groups\":%u,\"elapsed_ns\":%lld,\"pixel_checks\":%u,\"validation_errors\":0}\n",
                gpu.vendor, workers, workers*iterations, static_cast<long long>(elapsed), workers*8*8*4);
    return 0;
} catch (const std::exception &error) {
    std::fprintf(stderr, "Render descriptor concurrency: %s\n", error.what());
    return 1;
}
