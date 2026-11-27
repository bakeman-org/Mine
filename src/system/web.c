/* SPDX-License-Identifier: MIT */
#include <mine/web_abi.h>
#include <mine/web_session_abi.h>
extern int mine_host_web_render(const void *, size_t, const char *, int, int, uint32_t *);
int mine_web_render(const void *html, size_t length, const char *base_url,
                    int width, int height, uint32_t *pixels) {
    return mine_host_web_render(html, length, base_url, width, height, pixels);
}

extern int mine_host_web_render_configured(const void *,size_t,const char *,int,int,uint32_t *,uint32_t);
int mine_web_render_configured(const void *html, size_t length, const char *base_url,
                               int width, int height, uint32_t *pixels, uint32_t options) {
    return mine_host_web_render_configured(html,length,base_url,width,height,pixels,options);
}

extern int mine_host_web_session_open(int, int, const char *, uint32_t, int32_t *);
extern int mine_host_web_session_write(int, const struct mine_web_session_packet *, const void *);
extern int mine_host_web_session_read(int, void *, size_t);
extern void mine_host_web_session_shutdown(int);
extern void mine_host_web_session_close(int, int32_t);

int mine_web_session_open(int width, int height, const char *data_directory,
                          uint32_t options, int32_t *child) {
    return mine_host_web_session_open(width, height, data_directory, options, child);
}
int mine_web_session_write(int fd, const struct mine_web_session_packet *packet, const void *body) {
    return mine_host_web_session_write(fd, packet, body);
}
int mine_web_session_read(int fd, void *buffer, size_t length) {
    return mine_host_web_session_read(fd, buffer, length);
}
void mine_web_session_shutdown(int fd) {
    mine_host_web_session_shutdown(fd);
}
void mine_web_session_close(int fd, int32_t child) {
    mine_host_web_session_close(fd, child);
}

#include <mine/web_frame_abi.h>
extern int mine_host_web_frame_receive(int,struct mine_web_frame*);
extern int mine_host_web_frame_retain(uint64_t);
extern void mine_host_web_frame_release(uint64_t);
extern int mine_host_web_frame_draw(const struct mine_web_frame_draw*);
int mine_web_frame_receive(int fd,struct mine_web_frame *out){return mine_host_web_frame_receive(fd,out);}
int mine_web_frame_retain(uint64_t token){return mine_host_web_frame_retain(token);}
void mine_web_frame_release(uint64_t token){mine_host_web_frame_release(token);}
int mine_web_frame_draw(const struct mine_web_frame_draw *record){return mine_host_web_frame_draw(record);}
