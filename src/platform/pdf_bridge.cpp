// SPDX-License-Identifier: MIT -- communicate with the installed native PDF helper by file
// descriptors.
#include "../../sdk/include/mine/pdf_abi.h"
#include "../../sdk/include/mine/office_abi.h"
#include "../../sdk/include/mine/render_protocol.h"
#include "../../sdk/include/mine/web_abi.h"
#include "../../sdk/include/mine/web_session_abi.h"
#include "web_frame.hpp"
#include "egl_device.hpp"
#include <cerrno>
#include "../launcher/exec_signals.hpp"
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <limits.h>
#include <spawn.h>
#include <string>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
extern char **environ;
namespace mine {
namespace {
struct File {
    int fd;
    ~File() {
        if (fd >= 0)
            close(fd);
    }
    int take() {
        int result = fd;
        fd = -1;
        return result;
    }
};
int privateFile(const char *name) {
    File f{memfd_create(name, MFD_CLOEXEC | MFD_ALLOW_SEALING)};
    return f.fd < 0 ? -1 : fcntl(f.fd, F_DUPFD_CLOEXEC, 3);
}
bool transfer(int fd, void *buf, size_t n, bool writing) {
    size_t used = 0;
    auto p = static_cast<char *>(buf);
    while (used < n) {
        ssize_t k =
            writing ? pwrite(fd, p + used, n - used, used) : pread(fd, p + used, n - used, used);
        if (k < 0 && errno == EINTR)
            continue;
        if (k <= 0)
            return false;
        used += static_cast<size_t>(k);
    }
    return true;
}
bool renderer_path(const char *helper, char (&path)[PATH_MAX]) {
    ssize_t n = readlink("/proc/self/exe", path, PATH_MAX - 1);
    if (n <= 0 || n == PATH_MAX - 1)
        return false;
    path[n] = 0;
    auto slash = strrchr(path, '/');
    size_t namesize = strlen(helper) + 1;
    if (!slash || namesize > PATH_MAX - size_t(slash + 1 - path))
        return false;
    memcpy(slash + 1, helper, namesize);
    return true;
}
int render_output(const char *helper, const char *argument, int fd, int w, int h,
                  size_t limit, size_t *length, const char *extra = nullptr) {
    char path[PATH_MAX], width[16], height[16];
    if (fd < 0 || !renderer_path(helper, path))
        return -1;
    snprintf(width, sizeof(width), "%d", w);
    snprintf(height, sizeof(height), "%d", h);
    File out{privateFile("mine-render-output")};
    if (out.fd < 0)
        return -1;
    int completion[2];
    if (pipe2(completion, O_CLOEXEC))
        return -1;
    File completed{completion[0]}, notify{completion[1]};
    ExecSpawn spawn(MINE_RENDER_RESULT_FD + 1);
    posix_spawn_file_actions_t act;
    if (posix_spawn_file_actions_init(&act))
        return -1;
    int err = posix_spawn_file_actions_adddup2(&act, fd, 0);
    if (!err)
        err = posix_spawn_file_actions_adddup2(&act, out.fd, 1);
    if (!err)
        err = posix_spawn_file_actions_adddup2(&act, notify.fd, MINE_RENDER_RESULT_FD);
    if (!err)
        err = spawn.prepare(&act);
    if (!err)
        err = posix_spawn_file_actions_addclosefrom_np(&act, spawn.close_from());
    char *args[] = {path, const_cast<char *>(argument), width, height,
                    const_cast<char *>(MINE_RENDER_RESULT_ARGUMENT), const_cast<char *>(extra), nullptr};
    pid_t child = -1;
    if (!err)
        err = spawn.spawn(&child, path, &act, nullptr, args, environ);
    posix_spawn_file_actions_destroy(&act);
    if (err)
        return -1;
    close(notify.take());
    mine_render_result reply{};
    size_t received = 0;
    while (received < sizeof(reply)) {
        ssize_t count = read(completed.fd, reinterpret_cast<char *>(&reply) + received,
                             sizeof(reply) - received);
        if (count < 0 && errno == EINTR)
            continue;
        if (count <= 0)
            break;
        received += size_t(count);
    }
    int status;
    pid_t done;
    do {
        done = waitpid(child, &status, 0);
    } while (done < 0 && errno == EINTR);
    int waitError = done < 0 ? errno : 0;
    struct stat result{};
    // VLC's SIGCHLD handler reaps arbitrary children. In that case the helper's
    // explicit completion record supplies its real result; no signal action is
    // changed and an absent/partial/error record remains a rendering failure.
    if ((done != child && waitError != ECHILD) ||
        (done == child && (!WIFEXITED(status) || WEXITSTATUS(status) != 0)) ||
        received != sizeof(reply) || reply.magic != MINE_RENDER_RESULT_MAGIC ||
        reply.status != 0 || reply.bytes > limit || fstat(out.fd, &result) ||
        result.st_size < 0 || uint64_t(result.st_size) != reply.bytes)
        return -1;
    *length = size_t(reply.bytes);
    return out.take();
}
int render_request(const char *helper, const char *argument, int fd, int w, int h,
                   void *data, size_t length, const char *extra = nullptr) {
    if (!data) return -1;
    size_t actual = 0;
    File out{render_output(helper, argument, fd, w, h, length, &actual, extra)};
    if (out.fd < 0 || actual != length) return -1;
    return transfer(out.fd, data, length, false) ? 0 : -1;
}
int request(int fd, int index, int w, int h, void *data, size_t length) {
    if (index < 0) return -1;
    char page[16];
    snprintf(page, sizeof(page), "%d", index);
    return render_request("mine-pdf-render", page, fd, w, h, data, length);
}
int request_box(int fd, int index, int box, int w, int h, void *data, size_t length) {
    if (index < 0 || box < 0 || box > 4) return -1;
    char page[48];
    snprintf(page, sizeof(page), "box:%d:%d", index, box);
    return render_request("mine-pdf-render", page, fd, w, h, data, length);
}
int render_web_configured(const void *html, size_t length, const char *base, int w, int h, uint32_t *pixels, uint32_t options) {
    if ((!html && length) || length > MINE_WEB_MAX_BYTES || w < 1 || h < 1 ||
        w > MINE_WEB_MAX_SIDE || h > MINE_WEB_MAX_SIDE || int64_t(w) * h > MINE_WEB_MAX_PIXELS)
        return -1;
    File input{privateFile("mine-web-document")};
    if (input.fd < 0 || !transfer(input.fd, const_cast<void *>(html), length, true))
        return -1;
    char flags[16];
    snprintf(flags,sizeof(flags),"%u",options);
    return render_request("mine-web-render", base ? base : "", input.fd, w, h, pixels, size_t(w) * h * 4,flags);
}
int render_web(const void *html,size_t length,const char *base,int w,int h,uint32_t *pixels) {
    return render_web_configured(html,length,base,w,h,pixels,0);
}
int web_session_open(int w, int h, const char *data_directory, uint32_t options, int32_t *pid) {
    char path[PATH_MAX], width[16], height[16], flags[16];
    if (!pid || w < 1 || h < 1 || w > MINE_WEB_MAX_SIDE || h > MINE_WEB_MAX_SIDE ||
        int64_t(w) * h > MINE_WEB_MAX_PIXELS || !renderer_path("mine-web-render", path))
        return -1;
    const char *engine=std::getenv("MINE_WEB_ENGINE");
    bool wpe=false;
    if(!(options&MINE_WEB_COOKIE_STORE_ONLY)&&(!engine||std::strcmp(engine,"gtk"))) {
        char candidate[PATH_MAX];
        if(renderer_path("mine-web-render-wpe",candidate)&&!access(candidate,X_OK)){std::strcpy(path,candidate);wpe=true;}
        else if(engine&&!std::strcmp(engine,"wpe"))return -1;
    }
    std::string node;
    if(wpe) {
        mine_gfx_adapter adapter{};
        if(metal_default_graphics_adapter(adapter))for(const auto &device:decode_devices::enumerate()) {
            unsigned domain=0,bus=0,slot=0,function=0;char extra=0;
            if(std::sscanf(std::filesystem::path(device.physical).filename().c_str(),"%x:%x:%x.%x%c",&domain,&bus,&slot,&function,&extra)!=4)continue;
            mine_gfx_pci_info info{};
            if(mine_gfx_pci_device(domain,bus,slot,function,&info)&&info.registry_id==adapter.registry_id){node=device.path;break;}
        }
    }
    if(wpe&&node.empty()) {
        wpe=false;
        if(!renderer_path("mine-web-render",path))return -1;
    }
    snprintf(width, sizeof(width), "%d", w);
    snprintf(height, sizeof(height), "%d", h);
    snprintf(flags, sizeof(flags), "%u", options);
    int sockets[2];
    if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, sockets))
        return -1;
    File peer{sockets[0]}, peer_child{sockets[1]};
    File client{fcntl(peer.fd, F_DUPFD_CLOEXEC, STDERR_FILENO + 1)};
    File child_stream{fcntl(peer_child.fd, F_DUPFD_CLOEXEC, STDERR_FILENO + 1)};
    if (client.fd < 0 || child_stream.fd < 0)
        return -1;
    close(peer.take());
    close(peer_child.take());

    ExecSpawn spawn(STDERR_FILENO + 1);
    posix_spawn_file_actions_t actions;
    if (posix_spawn_file_actions_init(&actions))
        return -1;
    int err = posix_spawn_file_actions_adddup2(&actions, child_stream.fd, STDIN_FILENO);
    if (!err)
        err = posix_spawn_file_actions_adddup2(&actions, child_stream.fd, STDOUT_FILENO);
    if (!err)
        err = spawn.prepare(&actions);
    if (!err)
        err = posix_spawn_file_actions_addclosefrom_np(&actions, spawn.close_from());
    char *args[] = {path, const_cast<char *>(MINE_WEB_SESSION_ARGUMENT), width, height, flags,
                    const_cast<char *>(data_directory ? data_directory : ""),
                    wpe?const_cast<char *>(node.c_str()):nullptr,nullptr};
    pid_t child = -1;
    if (!err)
        err = spawn.spawn(&child, path, &actions, nullptr, args, environ);
    posix_spawn_file_actions_destroy(&actions);
    if (err)
        return -1;
    *pid=child;
    web_frame_session_open(client.fd);
    return client.take();
}
int web_session_write(int fd, const mine_web_session_packet *header, const void *body) {
    return header && header->length <= MINE_WEB_SESSION_MAX_BODY && (!header->length || body) &&
           !web_frame_session_write(fd,header,body)?0:-1;
}
int web_session_read(int fd, void *buffer, size_t length) {
    if ((!buffer && length) || length > MINE_WEB_SESSION_MAX_BODY)
        return -1;
    auto data = static_cast<char *>(buffer);
    while (length) {
        ssize_t n = recv(fd, data, length, 0);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return -1;
        data += n;
        length -= size_t(n);
    }
    return 0;
}
void web_session_shutdown(int fd) {
    shutdown(fd, SHUT_RDWR);
}
void web_session_close(int fd, int32_t child) {
    web_frame_session_close(fd);
    if (fd >= 0)
        close(fd);
    if (child > 0)
        while (waitpid(child, nullptr, 0) < 0 && errno == EINTR) {}
}
int info(int fd, int i, mine_pdf_info *p) {
    return request(fd, i, 0, 0, p, sizeof(*p));
}
int pdf_source(const void *bytes, size_t n) {
    if (!bytes || !n || n > MINE_PDF_MAX_BYTES)
        return -1;
    File input{privateFile("mine-pdf-document")};
    if (input.fd < 0 || !transfer(input.fd, const_cast<void *>(bytes), n, true) ||
        fcntl(input.fd, F_ADD_SEALS, F_SEAL_WRITE | F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_SEAL))
        return -1;
    return input.take();
}
int openPDF(const void *bytes, size_t n, mine_pdf_info *p) {
    if (!p) return -1;
    File input{pdf_source(bytes, n)};
    if (input.fd < 0 || info(input.fd, 0, p)) return -1;
    return input.take();
}
int render(int fd, int i, int w, int h, uint32_t *pixels) {
    if (w < 1 || h < 1 || w > MINE_PDF_MAX_SIDE || h > MINE_PDF_MAX_SIDE ||
        int64_t(w) * h > MINE_PDF_MAX_PIXELS)
        return -1;
    return request(fd, i, w, h, pixels, size_t(w) * h * 4);
}
int render_box(int fd, int i, int box, int w, int h, uint32_t *pixels) {
    if (w < 1 || h < 1 || w > MINE_PDF_MAX_SIDE || h > MINE_PDF_MAX_SIDE ||
        int64_t(w) * h > MINE_PDF_MAX_PIXELS) return -1;
    return request_box(fd, i, box, w, h, pixels, size_t(w) * h * 4);
}
int text_output(const char *helper, const char *argument, int fd, size_t limit, size_t *length) {
    size_t actual = 0;
    File out{render_output(helper, argument, fd, int(limit), 0, limit, &actual)};
    if (out.fd < 0 || lseek(out.fd, 0, SEEK_SET) < 0 ||
        fcntl(out.fd, F_ADD_SEALS, F_SEAL_WRITE | F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_SEAL))
        return -1;
    *length = actual;
    return out.take();
}
int pdf_text(int fd, int index, size_t limit, size_t *length) {
    if (index < -1 || !limit || limit > MINE_PDF_MAX_TEXT_BYTES || !length) return -1;
    char page[24];
    snprintf(page, sizeof(page), "text:%d", index);
    return text_output("mine-pdf-render", page, fd, limit, length);
}
int office_text(int fd, int kind, size_t limit, size_t *length) {
    if (kind < MINE_OFFICE_WORD || kind > MINE_OFFICE_SLIDES || !limit ||
        limit > MINE_OFFICE_MAX_TEXT_BYTES || !length) return -1;
    char format[]{char('0' + kind), '\0'};
    return text_output("mine-office-import", format, fd, limit, length);
}
void closePDF(int fd) {
    if (fd >= 0)
        close(fd);
}
} // namespace
uintptr_t pdf_symbol(const std::string &s) {
    if(auto symbol=web_frame_symbol(s.c_str()))return symbol;
    if (s == "_mine_host_web_render_configured") return reinterpret_cast<uintptr_t>(render_web_configured);
    if (s == "_mine_host_web_render") return reinterpret_cast<uintptr_t>(render_web);
    if (s == "_mine_host_web_session_open") return reinterpret_cast<uintptr_t>(web_session_open);
    if (s == "_mine_host_web_session_write") return reinterpret_cast<uintptr_t>(web_session_write);
    if (s == "_mine_host_web_session_read") return reinterpret_cast<uintptr_t>(web_session_read);
    if (s == "_mine_host_web_session_shutdown") return reinterpret_cast<uintptr_t>(web_session_shutdown);
    if (s == "_mine_host_web_session_close") return reinterpret_cast<uintptr_t>(web_session_close);
    if (s == "_mine_host_pdf_open")
        return reinterpret_cast<uintptr_t>(openPDF);
    if (s == "_mine_host_pdf_source")
        return reinterpret_cast<uintptr_t>(pdf_source);
    if (s == "_mine_host_pdf_info")
        return reinterpret_cast<uintptr_t>(info);
    if (s == "_mine_host_pdf_render")
        return reinterpret_cast<uintptr_t>(render);
    if (s == "_mine_host_pdf_render_box")
        return reinterpret_cast<uintptr_t>(render_box);
    if (s == "_mine_host_pdf_text")
        return reinterpret_cast<uintptr_t>(pdf_text);
    if (s == "_mine_host_office_text")
        return reinterpret_cast<uintptr_t>(office_text);
    if (s == "_mine_host_pdf_close")
        return reinterpret_cast<uintptr_t>(closePDF);
    return 0;
}
} // namespace mine
