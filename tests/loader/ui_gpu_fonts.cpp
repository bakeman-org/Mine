// SPDX-License-Identifier: MIT -- real shaped Noto glyph owners, CPU/GPU oracle.
#include "../../src/platform/fonts.cpp"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <cstdio>
#include <filesystem>
#include <stdexcept>
namespace {
void check(bool value, const char *message) {
    if (!value)
        throw std::runtime_error(message);
}
struct EGLFixture {
    EGLDisplay display = EGL_NO_DISPLAY;
    EGLContext context = EGL_NO_CONTEXT;
    EGLSurface surface = EGL_NO_SURFACE;
    bool open() {
        display = eglGetPlatformDisplay(EGL_PLATFORM_SURFACELESS_MESA, nullptr, nullptr);
        if (display == EGL_NO_DISPLAY || !eglInitialize(display, nullptr, nullptr) ||
            !eglBindAPI(EGL_OPENGL_API))
            return false;
        EGLint attrs[] = {EGL_SURFACE_TYPE,
                          EGL_PBUFFER_BIT,
                          EGL_RENDERABLE_TYPE,
                          EGL_OPENGL_BIT,
                          EGL_RED_SIZE,
                          8,
                          EGL_GREEN_SIZE,
                          8,
                          EGL_BLUE_SIZE,
                          8,
                          EGL_ALPHA_SIZE,
                          8,
                          EGL_NONE};
        EGLConfig config;
        EGLint count = 0;
        if (!eglChooseConfig(display, attrs, &config, 1, &count) || !count)
            return false;
        EGLint dim[] = {EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE};
        surface = eglCreatePbufferSurface(display, config, dim);
        EGLint ctx[] = {EGL_CONTEXT_MAJOR_VERSION,
                        3,
                        EGL_CONTEXT_MINOR_VERSION,
                        3,
                        EGL_CONTEXT_OPENGL_PROFILE_MASK,
                        EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT,
                        EGL_NONE};
        context = eglCreateContext(display, config, EGL_NO_CONTEXT, ctx);
        return context != EGL_NO_CONTEXT && surface != EGL_NO_SURFACE &&
               eglMakeCurrent(display, surface, surface, context);
    }
    ~EGLFixture() {
        if (display != EGL_NO_DISPLAY) {
            eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
            if (context != EGL_NO_CONTEXT)
                eglDestroyContext(display, context);
            if (surface != EGL_NO_SURFACE)
                eglDestroySurface(display, surface);
            eglTerminate(display);
        }
    }
};
} // namespace
int main(int argc, char **argv) {
    if (argc != 3 || !std::filesystem::is_regular_file(argv[1]) ||
        !std::filesystem::is_regular_file(argv[2]))
        return 77;
    EGLFixture egl;
    if (!egl.open())
        return 77;
    FcConfig *previous = FcConfigReference(FcConfigGetCurrent()), *config = FcConfigCreate();
    uint64_t font = 0, gpu = 0;
    try {
        check(config && FcConfigAppFontAddFile(config, (const FcChar8 *)argv[1]) &&
                  FcConfigAppFontAddFile(config, (const FcChar8 *)argv[2]) &&
                  FcConfigSetCurrent(config),
              "font fixture failed");
        mine_font_info info{};
        font = mine::openFont("Noto Sans", 20, 0, 0, &info);
        check(font, "font open failed");
        std::u16string text = u"office 桌面 e\u0301";
        auto *units = (const uint16_t *)text.data();
        int count = mine::shape(font, units, text.size(), nullptr, 0, nullptr);
        check(count > 0, "shape failed");
        std::vector<mine_glyph> glyphs(count);
        check(mine::shape(font, units, text.size(), glyphs.data(), count, nullptr) == count,
              "shape count failed");
        bool fallback = false;
        for (const auto &g : glyphs)
            if (g.font_slot) {
                check(g.glyph, "CJK notdef");
                fallback = true;
            }
        check(fallback, "CJK owner absent");
        gpu = mine_ui_gpu_create(420, 70, 4);
        check(gpu, "renderer create failed");
        uint64_t compared = 0, differing = 0;
        for (int scale : {1, 2})
            for (int transform : {0, 1, 2}) {
                uint32_t width = 420 * scale, height = 70 * scale;
                check(!mine_ui_gpu_resize(gpu, width, height), "resize failed");
                std::vector<uint32_t> cpu(size_t(width) * height, 0xffffffff), pixels(cpu.size());
                mine_text_target target{cpu.data(),
                                        width,
                                        height,
                                        2 * scale,
                                        2 * scale,
                                        int(width) - 2 * scale,
                                        int(height) - 2 * scale,
                                        5.0 * scale,
                                        45.0 * scale,
                                        double(scale),
                                        0,
                                        0,
                                        double(scale),
                                        0xc0204080,
                                        nullptr};
                if (transform == 1) {
                    target.xx = scale * .866;
                    target.xy = -scale * .5;
                    target.yx = scale * .5;
                    target.yy = scale * .866;
                }
                if (transform == 2)
                    target.yy = -scale;
                check(!mine::draw(font, glyphs.data(), glyphs.size(), &target),
                      "CPU font draw failed");
                check(!mine_ui_gpu_begin(gpu, 0xffffffff), "GPU begin failed");
                target.pixels = nullptr;
                check(!mine::font_draw_gpu(gpu, font, glyphs.data(), glyphs.size(), &target, 0),
                      "GPU font draw failed");
                check(!mine_ui_gpu_readback(gpu, pixels.data(), pixels.size()),
                      "GPU readback failed");
                for (size_t i = 0; i < cpu.size(); i++)
                    for (unsigned shift = 0; shift < 32; shift += 8) {
                        int error = std::abs(int((cpu[i] >> shift) & 255) -
                                             int((pixels[i] >> shift) & 255));
                        if (error > 1) {
                            std::fprintf(stderr,
                                         "font pixel mismatch scale=%d x=%zu y=%zu cpu=%08x "
                                         "gpu=%08x error=%d\n",
                                         scale, i % width, i / width, cpu[i], pixels[i], error);
                            throw std::runtime_error(
                                "CPU/GPU glyph raster position or blend differs");
                        }
                        compared++;
                        differing += error != 0;
                    }
                mine_ui_gpu_stats before{}, after{};
                mine_ui_gpu_get_stats(gpu, &before);
                check(!mine_ui_gpu_begin(gpu, 0xffffffff) &&
                          !mine::font_draw_gpu(gpu, font, glyphs.data(), glyphs.size(), &target, 0),
                      "cached draw failed");
                mine_ui_gpu_get_stats(gpu, &after);
                check(before.upload_bytes == after.upload_bytes,
                      "unchanged font rerasterized/uploaded");
            }
        mine_ui_gpu_stats stats{};
        mine_ui_gpu_get_stats(gpu, &stats);
        check(stats.glyphs > 20 && stats.upload_bytes > 0, "glyph GPU execution missing");
        mine::closeFont(font);
        font = 0;
        check(!mine_ui_gpu_destroy(gpu), "renderer destroy failed");
        gpu = 0;
        FcConfigSetCurrent(previous);
        FcConfigDestroy(previous);
        FcConfigDestroy(config);
        std::printf(
            "ui-gpu-fonts: actual Latin+CJK owners 1x2x/rotated/flipped=%llu channels max-error<=1 "
            "cache=ok glyphs=%llu coverage-upload=%llu explicit-readbacks=%llu\n",
            (unsigned long long)compared, (unsigned long long)stats.glyphs,
            (unsigned long long)stats.upload_bytes, (unsigned long long)stats.readbacks);
        (void)differing;
        return 0;
    } catch (const std::exception &error) {
        if (font)
            mine::closeFont(font);
        if (gpu)
            mine_ui_gpu_destroy(gpu);
        FcConfigSetCurrent(previous);
        FcConfigDestroy(previous);
        if (config)
            FcConfigDestroy(config);
        std::fprintf(stderr, "ui-gpu-fonts: %s\n", error.what());
        return 1;
    }
}
