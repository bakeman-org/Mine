// SPDX-License-Identifier: MIT
#include "video_present.hpp"
#include "mine-cgl-dmabuf.h"
#include <algorithm>
#include <atomic>
#include <cstring>
#include <drm_fourcc.h>
#include <filesystem>
#include <linux/dma-buf.h>
#include <list>
#include <mutex>
#include <set>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>
#include <vector>
#include <wayland-client.h>
namespace mine {
namespace {
struct Format {
    uint32_t fourcc, padding;
    uint64_t modifier;
};
static_assert(sizeof(Format) == 16);
std::string physical(dev_t id) {
    if (!id)
        return {};
    std::error_code error;
    auto path = std::filesystem::canonical("/sys/dev/char/" + std::to_string(major(id)) + ":" +
                                               std::to_string(minor(id)) + "/device",
                                           error);
    return error ? std::string{} : path.string();
}
dev_t deviceOf(wl_array *array) {
    dev_t id{};
    if (array && array->size == sizeof(id))
        std::memcpy(&id, array->data, sizeof(id));
    return id;
}
struct Buffer {
    VideoCommand command;
    mine_gfx_dmabuf image{};
    wl_buffer *wl = nullptr;
    bool submitted = false;
    std::atomic_bool retired{false};
    dev_t dev{};
    ino_t inode{};
    Buffer() {
        image.struct_size = sizeof(image);
        std::fill(std::begin(image.fds), std::end(image.fds), -1);
        image.sync_fd = -1;
    }
    void closeFDs() {
        for (int &fd : image.fds)
            if (fd >= 0) {
                close(fd);
                fd = -1;
            }
        if (image.sync_fd >= 0) {
            close(image.sync_fd);
            image.sync_fd = -1;
        }
    }
    ~Buffer() {
        if (wl)
            wl_buffer_destroy(wl);
        if (command && !submitted)
            mine_gfx_command_release_dmabuf(command.get(), -1, nullptr, 0);
        closeFDs();
    }
};
const wl_buffer_listener releaseListener = {[](void *opaque, wl_buffer *) {
    auto &b = *static_cast<Buffer *>(opaque);
    // A compositor using implicit fences can send wl_buffer.release before
    // its DMA read finishes. Carry that fence to the next Vulkan writer.
    dma_buf_export_sync_file read{};
    read.flags = DMA_BUF_SYNC_WRITE;
    read.fd = -1;
    if (ioctl(b.image.fds[0], DMA_BUF_IOCTL_EXPORT_SYNC_FILE, &read) == 0) {
        if (mine_gfx_command_release_dmabuf(b.command.get(), read.fd, nullptr, 0) == 0)
            b.retired.store(true, std::memory_order_release);
        else if (read.fd >= 0)
            close(read.fd);
    }
}};
const zwp_linux_buffer_params_v1_listener paramsListener = {
    [](void *opaque, zwp_linux_buffer_params_v1 *, wl_buffer *buffer) {
        static_cast<Buffer *>(opaque)->wl = buffer;
    },
    [](void *, zwp_linux_buffer_params_v1 *) {}};
} // namespace
struct VideoPresenter::Impl {
    std::mutex mutex;
    std::map<dev_t, std::string> producerDevices;
    wl_display *display;
    wl_event_queue *queue = nullptr;
    wl_registry *registry = nullptr;
    zwp_linux_dmabuf_v1 *dma = nullptr;
    uint32_t globalName = 0;
    zwp_linux_dmabuf_feedback_v1 *feedback = nullptr;
    std::string compositor;
    dev_t main = 0, tranche = 0;
    std::vector<Format> table;
    std::set<uint64_t> current, pending, trancheMods;
    std::list<std::unique_ptr<Buffer>> buffers;
    explicit Impl(wl_display *d) : display(d) {
        if (!d)
            return;
        queue = wl_display_create_queue(d);
        if (!queue)
            return;
        auto *wrapper = static_cast<wl_display *>(wl_proxy_create_wrapper(d));
        if (!wrapper)
            return;
        wl_proxy_set_queue(reinterpret_cast<wl_proxy *>(wrapper), queue);
        registry = wl_display_get_registry(wrapper);
        wl_proxy_wrapper_destroy(wrapper);
        if (!registry)
            return;
        static const wl_registry_listener globals = {
            [](void *data, wl_registry *r, uint32_t name, const char *type, uint32_t ver) {
                auto &p = *static_cast<Impl *>(data);
                if (!p.dma && ver >= 4 && !std::strcmp(type, zwp_linux_dmabuf_v1_interface.name)) {
                    // v4 delivers the DRM main device and explicit per-format modifiers.
                    p.dma = static_cast<zwp_linux_dmabuf_v1 *>(
                        wl_registry_bind(r, name, &zwp_linux_dmabuf_v1_interface, 4));
                    p.globalName = name;
                }
            },
            [](void *data, wl_registry *, uint32_t name) {
                auto &p = *static_cast<Impl *>(data);
                if (name == p.globalName) {
                    p.compositor.clear();
                    p.current.clear();
                    p.globalName = 0;
                }
            }};
        wl_registry_add_listener(registry, &globals, this);
        if (wl_display_roundtrip_queue(d, queue) < 0 || !dma)
            return;
        feedback = zwp_linux_dmabuf_v1_get_default_feedback(dma);
        if (!feedback)
            return;
        static const zwp_linux_dmabuf_feedback_v1_listener events = {
            [](void *data, auto *) {
                auto &p = *static_cast<Impl *>(data);
                p.compositor = physical(p.main);
                p.current.swap(p.pending);
                p.pending.clear();
            },
            [](void *data, auto *, int fd, uint32_t size) {
                auto &p = *static_cast<Impl *>(data);
                p.table.clear();
                if (size && !(size % sizeof(Format)) && size <= 8 * 1024 * 1024) {
                    void *map = mmap(nullptr, size, PROT_READ, MAP_PRIVATE, fd, 0);
                    if (map != MAP_FAILED) {
                        auto *a = static_cast<Format *>(map);
                        p.table.assign(a, a + size / sizeof(Format));
                        munmap(map, size);
                    }
                }
                close(fd);
            },
            [](void *data, auto *, wl_array *id) {
                auto &p = *static_cast<Impl *>(data);
                p.main = deviceOf(id);
                p.pending.clear();
            },
            [](void *data, auto *) {
                auto &p = *static_cast<Impl *>(data);
                if (p.main && p.tranche == p.main)
                    p.pending.insert(p.trancheMods.begin(), p.trancheMods.end());
                p.trancheMods.clear();
                p.tranche = 0;
            },
            [](void *data, auto *, wl_array *id) {
                static_cast<Impl *>(data)->tranche = deviceOf(id);
            },
            [](void *data, auto *, wl_array *list) {
                auto &p = *static_cast<Impl *>(data);
                if (list->size % sizeof(uint16_t))
                    return;
                for (size_t i = 0; i < list->size / sizeof(uint16_t); i++) {
                    uint16_t idx;
                    std::memcpy(&idx, static_cast<char *>(list->data) + i * 2, 2);
                    if (idx < p.table.size() && p.table[idx].fourcc == DRM_FORMAT_XBGR8888)
                        p.trancheMods.insert(p.table[idx].modifier);
                }
            },
            [](void *, auto *, uint32_t) {}};
        zwp_linux_dmabuf_feedback_v1_add_listener(feedback, &events, this);
        if (wl_display_roundtrip_queue(d, queue) < 0)
            compositor.clear();
    }
    ~Impl() {
        buffers.clear();
        if (feedback)
            zwp_linux_dmabuf_feedback_v1_destroy(feedback);
        if (dma)
            zwp_linux_dmabuf_v1_destroy(dma);
        if (registry)
            wl_registry_destroy(registry);
        if (queue)
            wl_event_queue_destroy(queue);
    }
    bool accepted(const mine_gfx_interop_info &info, uint64_t modifier) {
        if (!queue || wl_display_dispatch_queue_pending(display, queue) < 0 || !globalName)
            return false;
        auto id = makedev(info.render_major, info.render_minor);
        auto [entry, fresh] = producerDevices.try_emplace(id);
        if (fresh)
            entry->second = physical(id);
        // Same DRM node as the compositor. LINEAR is accepted when that
        // compositor listed it; INVALID never is.
        return info.external && !compositor.empty() && entry->second == compositor &&
               modifier != DRM_FORMAT_MOD_INVALID && current.count(modifier);
    }
};
VideoPresenter::VideoPresenter(wl_display *display) {
    // All CGL children on the process Wayland connection may present from
    // different threads. A buffer release can outlive its originating context.
    static std::mutex mutex;
    static std::map<wl_display *, std::shared_ptr<Impl>> displays;
    std::lock_guard guard(mutex);
    auto &slot = displays[display];
    if (!slot)
        slot = std::make_shared<Impl>(display);
    impl = slot;
}
VideoPresenter::~VideoPresenter() = default;
std::string VideoPresenter::mainPhysicalDevice() const {
    std::lock_guard lock(impl->mutex);
    if(!impl->queue||wl_display_dispatch_queue_pending(impl->display,impl->queue)<0)return {};
    return impl->compositor;
}
bool VideoPresenter::accepts(const mine_gfx_interop_info &info, uint64_t mod) {
    std::lock_guard lock(impl->mutex);
    return impl->accepted(info, mod);
}
bool VideoPresenter::present(const std::shared_ptr<WaylandGLWindow> &window,
                             const VideoCommand &command, const mine_gfx_interop_info &info,
                             uint64_t modifier, unsigned width, unsigned height) {
    auto &p = *impl;
    std::lock_guard presenterLock(p.mutex);
    // Check feedback before exporting. On a hybrid desktop the same image can
    // then go straight to its EGL importer, with no aborted Wayland lease.
    if (!window || !command || !p.dma || !p.accepted(info, modifier))
        return false;
    std::lock_guard lock(window->mutex);
    // Cached while the parent is still synchronized; the sibling must exist so
    // EGL cannot own the same wl_surface as this DMA-BUF attach.
    if (!window->alive || !window->videoSurface ||
        width != unsigned(window->width * window->scale) ||
        height != unsigned(window->height * window->scale))
        return false;
    auto b = std::make_unique<Buffer>();
    if (mine_gfx_command_export_dmabuf(command.get(), &b->image, nullptr, 0))
        return false;
    b->command = command;
    auto &image = b->image;
    if (image.modifier != modifier || image.width != width || image.height != height ||
        image.fourcc != DRM_FORMAT_ABGR8888 || image.plane_count != 1)
        return false;
    if (image.sync_fd >= 0) {
        dma_buf_import_sync_file ac{};
        ac.flags = DMA_BUF_SYNC_WRITE;
        ac.fd = image.sync_fd;
        if (ioctl(image.fds[0], DMA_BUF_IOCTL_IMPORT_SYNC_FILE, &ac) < 0)
            return false;
    }
    struct stat stat{};
    if (fstat(image.fds[0], &stat) < 0)
        return false;
    b->dev = stat.st_dev;
    b->inode = stat.st_ino;
    auto hit = std::find_if(p.buffers.begin(), p.buffers.end(), [&](const auto &candidate) {
        return candidate->retired.load(std::memory_order_acquire) && candidate->dev == b->dev &&
               candidate->inode == b->inode && candidate->image.width == image.width &&
               candidate->image.height == image.height &&
               candidate->image.modifier == image.modifier &&
               candidate->image.offsets[0] == image.offsets[0] &&
               candidate->image.strides[0] == image.strides[0];
    });
    Buffer *buffer = nullptr;
    if (hit != p.buffers.end()) {
        buffer = hit->get();
        buffer->closeFDs();
        buffer->image = b->image;
        buffer->command = std::move(b->command);
        std::fill(std::begin(b->image.fds), std::end(b->image.fds), -1);
        b->image.sync_fd = -1;
        buffer->retired.store(false, std::memory_order_relaxed);
    } else {
        if (p.buffers.size() >= 6) {
            auto unused = std::find_if(p.buffers.begin(), p.buffers.end(), [](const auto &item) {
                return item->retired.load(std::memory_order_acquire);
            });
            if (unused == p.buffers.end())
                return false;
            p.buffers.erase(unused);
        }
        auto *params = zwp_linux_dmabuf_v1_create_params(p.dma);
        if (!params)
            return false;
        zwp_linux_buffer_params_v1_add_listener(params, &paramsListener, b.get());
        zwp_linux_buffer_params_v1_add(params, image.fds[0], 0, image.offsets[0], image.strides[0],
                                       uint32_t(image.modifier >> 32), uint32_t(image.modifier));
        // CGL child surfaces are explicitly opaque. XBGR preserves RGB and
        // ignores the attachment alpha, including valid zero-alpha video output.
        zwp_linux_buffer_params_v1_create(params, width, height, DRM_FORMAT_XBGR8888, 0);
        int result = wl_display_roundtrip_queue(p.display, p.queue);
        zwp_linux_buffer_params_v1_destroy(params);
        if (result < 0 || !b->wl)
            return false;

        // The application's normal Wayland event loop retires the GPU lease
        // even after this CGL context goes away.
        wl_proxy_set_queue(reinterpret_cast<wl_proxy *>(b->wl), nullptr);
        wl_buffer_add_listener(b->wl, &releaseListener, b.get());
        buffer = b.get();
        p.buffers.push_back(std::move(b));
    }
    buffer->submitted = true;
    wl_surface_attach(window->videoSurface, buffer->wl, 0, 0);
    wl_surface_damage(window->videoSurface, 0, 0, window->width, window->height);
    wayland_request_presentation(window->videoSurface, window->parent, "dmabuf-video");
    wl_surface_commit(window->videoSurface);
    window->videoVisible = true;
    wl_display_flush(p.display);
    return true;
}
} // namespace mine
