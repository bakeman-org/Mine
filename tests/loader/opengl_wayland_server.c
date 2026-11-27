/* SPDX-License-Identifier: MIT -- independent peer checks GPU frames at the window boundary. */
#define _GNU_SOURCE
#include "mine-xdg-shell-server.h"
#include "wayland_surface_extra.h"
#include <linux/input-event-codes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-server.h>
#include <xkbcommon/xkbcommon.h>
#define VERIFY(x) do { if(!(x)) { fprintf(stderr,"OpenGL Wayland peer line %d: %s\n",__LINE__,#x);exit(1); } } while(0)
static struct {
    struct wl_display *display;
    struct wl_resource *surface,*shell,*top,*buffer,*keyboard;
    uint32_t serial;
    int configured,acked,titled,phase,closed;
} peer;
static void destroy(struct wl_client *c,struct wl_resource *r) { wl_resource_destroy(r); }
static void surface_destroy(struct wl_client *c,struct wl_resource *r) {
    peer.closed=1;wl_resource_destroy(r);wl_display_terminate(peer.display);
}
static void attach(struct wl_client *c,struct wl_resource *s,struct wl_resource *b,int32_t x,int32_t y) { peer.buffer=b; }
static void damage(struct wl_client *c,struct wl_resource *s,int32_t x,int32_t y,int32_t w,int32_t h) {}
static void region_set(struct wl_client *c,struct wl_resource *s,struct wl_resource *r) {}
static void configure(int width,int height) {
    struct wl_array states;wl_array_init(&states);
    xdg_toplevel_send_configure(peer.top,width,height,&states);wl_array_release(&states);
    peer.serial=wl_display_next_serial(peer.display);peer.acked=0;
    xdg_surface_send_configure(peer.shell,peer.serial);
}
static int frame_matches(struct wl_shm_buffer *buffer,int width,int height,int changed) {
    if(wl_shm_buffer_get_width(buffer)!=width || wl_shm_buffer_get_height(buffer)!=height) return 0;
    VERIFY(wl_shm_buffer_get_format(buffer)==WL_SHM_FORMAT_ARGB8888);
    wl_shm_buffer_begin_access(buffer);
    const uint32_t *p=wl_shm_buffer_get_data(buffer);size_t stride=wl_shm_buffer_get_stride(buffer)/4;
    int left=8+(width-16)/4,right=8+3*(width-16)/4;
    int top=8+(height-16)/4,bottom=8+3*(height-16)/4;
    int ok=p[2*stride+2]==0xff404040 &&
        p[top*stride+left]==(changed ? 0xffffffff:0xff0000ff) &&
        p[top*stride+right]==(changed ? 0xff000000:0xffffff00) &&
        p[bottom*stride+left]==(changed ? 0xff00ffff:0xffff0000) &&
        p[bottom*stride+right]==(changed ? 0xffff00ff:0xff00ff00);
    wl_shm_buffer_end_access(buffer);return ok;
}
static void commit(struct wl_client *c,struct wl_resource *s) {
    if(!peer.configured && peer.top) { peer.configured=1;configure(64,48);return; }
    if(!peer.buffer) return;
    VERIFY(peer.titled);
    struct wl_shm_buffer *buffer=wl_shm_buffer_get(peer.buffer);VERIFY(buffer);
    // A focus repaint sent before the client receives our resize configure can
    // arrive after we send it. The prior acknowledged 64x48 frame remains valid;
    // the new 96x72 frame must still wait for acknowledgement below.
    if(!peer.acked) {
        VERIFY(peer.phase==1 && frame_matches(buffer,64,48,0));
        wl_buffer_send_release(peer.buffer);peer.buffer=NULL;return;
    }
    if(peer.phase==0 && frame_matches(buffer,64,48,0)) {
        peer.phase=1;configure(96,72);
    } else if(peer.phase==1 && frame_matches(buffer,96,72,0)) {
        VERIFY(peer.keyboard);peer.phase=2;
        struct wl_array keys;wl_array_init(&keys);
        wl_keyboard_send_enter(peer.keyboard,wl_display_next_serial(peer.display),peer.surface,&keys);
        wl_array_release(&keys);
        wl_keyboard_send_key(peer.keyboard,wl_display_next_serial(peer.display),100,KEY_W,WL_KEYBOARD_KEY_STATE_PRESSED);
        wl_keyboard_send_key(peer.keyboard,wl_display_next_serial(peer.display),101,KEY_W,WL_KEYBOARD_KEY_STATE_RELEASED);
    } else if(peer.phase==2 && frame_matches(buffer,96,72,1)) {
        peer.phase=3;xdg_toplevel_send_close(peer.top);
    }
    wl_buffer_send_release(peer.buffer);peer.buffer=NULL;
}
static const struct wl_surface_interface surface_methods={.destroy=surface_destroy,.attach=attach,
    .damage=damage,.frame=mineFixtureFrame,.commit=commit,.set_opaque_region=region_set,
    .set_input_region=region_set,.set_buffer_transform=mineFixtureBufferTransform,
    .set_buffer_scale=mineFixtureBufferScale,.damage_buffer=mineFixtureDamageBuffer,
    .offset=mineFixtureOffset};
static void create_surface(struct wl_client *c,struct wl_resource *r,uint32_t id) {
    peer.surface=wl_resource_create(c,&wl_surface_interface,wl_resource_get_version(r),id);
    wl_resource_set_implementation(peer.surface,&surface_methods,NULL,NULL);
}
static void region_change(struct wl_client *c,struct wl_resource *r,int32_t x,int32_t y,int32_t w,int32_t h) {}
static const struct wl_region_interface region_methods={.destroy=destroy,.add=region_change,.subtract=region_change};
static void create_region(struct wl_client *c,struct wl_resource *r,uint32_t id) {
    struct wl_resource *region=wl_resource_create(c,&wl_region_interface,1,id);
    wl_resource_set_implementation(region,&region_methods,NULL,NULL);
}
static const struct wl_compositor_interface compositor_methods={.create_surface=create_surface,.create_region=create_region};
static void bind_compositor(struct wl_client *c,void *data,uint32_t version,uint32_t id) {
    struct wl_resource *r=wl_resource_create(c,&wl_compositor_interface,4,id);
    wl_resource_set_implementation(r,&compositor_methods,NULL,NULL);
}
static void title(struct wl_client *c,struct wl_resource *r,const char *text) { peer.titled=!strcmp(text,"OpenGL frame probe"); }
static void app_id(struct wl_client *c,struct wl_resource *r,const char *text) {}
static void parent(struct wl_client *c,struct wl_resource *r,struct wl_resource *parent) {}
static void size(struct wl_client *c,struct wl_resource *r,int32_t w,int32_t h) {}
static const struct xdg_toplevel_interface top_methods={.destroy=destroy,.set_title=title,.set_app_id=app_id,
    .set_parent=parent,.set_min_size=size,.set_max_size=size};
static void get_top(struct wl_client *c,struct wl_resource *r,uint32_t id) {
    peer.top=wl_resource_create(c,&xdg_toplevel_interface,1,id);
    wl_resource_set_implementation(peer.top,&top_methods,NULL,NULL);
}
static void geometry(struct wl_client *c,struct wl_resource *r,int32_t x,int32_t y,int32_t w,int32_t h) {}
static void ack(struct wl_client *c,struct wl_resource *r,uint32_t serial) { VERIFY(serial==peer.serial);peer.acked=1; }
static const struct xdg_surface_interface shell_methods={.destroy=destroy,.get_toplevel=get_top,.set_window_geometry=geometry,.ack_configure=ack};
static void get_shell(struct wl_client *c,struct wl_resource *r,uint32_t id,struct wl_resource *surface) {
    VERIFY(surface==peer.surface);peer.shell=wl_resource_create(c,&xdg_surface_interface,1,id);
    wl_resource_set_implementation(peer.shell,&shell_methods,NULL,NULL);
}
static void pong(struct wl_client *c,struct wl_resource *r,uint32_t serial) {}
static const struct xdg_wm_base_interface wm_methods={.destroy=destroy,.get_xdg_surface=get_shell,.pong=pong};
static void bind_wm(struct wl_client *c,void *data,uint32_t version,uint32_t id) {
    struct wl_resource *r=wl_resource_create(c,&xdg_wm_base_interface,1,id);wl_resource_set_implementation(r,&wm_methods,NULL,NULL);
}
static const struct wl_keyboard_interface keyboard_methods={.release=destroy};
static void get_keyboard(struct wl_client *c,struct wl_resource *r,uint32_t id) {
    peer.keyboard=wl_resource_create(c,&wl_keyboard_interface,4,id);
    wl_resource_set_implementation(peer.keyboard,&keyboard_methods,NULL,NULL);
    struct xkb_context *context=xkb_context_new(XKB_CONTEXT_NO_FLAGS);VERIFY(context);
    struct xkb_rule_names names={.layout="us"};
    struct xkb_keymap *map=xkb_keymap_new_from_names(context,&names,XKB_KEYMAP_COMPILE_NO_FLAGS);VERIFY(map);
    char *text=xkb_keymap_get_as_string(map,XKB_KEYMAP_FORMAT_TEXT_V1);VERIFY(text);
    int fd=memfd_create("mine-gl-keymap",MFD_CLOEXEC);VERIFY(fd>=0);
    size_t length=strlen(text)+1;VERIFY(write(fd,text,length)==(ssize_t)length);
    wl_keyboard_send_keymap(peer.keyboard,WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1,fd,length);
    close(fd);free(text);xkb_keymap_unref(map);xkb_context_unref(context);
}
static const struct wl_seat_interface seat_methods={.get_keyboard=get_keyboard,.release=destroy};
static void bind_seat(struct wl_client *c,void *data,uint32_t version,uint32_t id) {
    struct wl_resource *r=wl_resource_create(c,&wl_seat_interface,4,id);
    wl_resource_set_implementation(r,&seat_methods,NULL,NULL);wl_seat_send_capabilities(r,WL_SEAT_CAPABILITY_KEYBOARD);wl_seat_send_name(r,"mine-gl-test");
}
int main(void) {
    peer.display=wl_display_create();VERIFY(peer.display && !wl_display_init_shm(peer.display));
    VERIFY(wl_global_create(peer.display,&wl_compositor_interface,4,NULL,bind_compositor));
    VERIFY(wl_global_create(peer.display,&xdg_wm_base_interface,1,NULL,bind_wm));
    VERIFY(wl_global_create(peer.display,&wl_seat_interface,4,NULL,bind_seat));
    VERIFY(!wl_display_add_socket(peer.display,"mine-fixture"));puts("ready");fflush(stdout);
    wl_display_run(peer.display);VERIFY(peer.phase==3 && peer.closed);
    wl_display_destroy_clients(peer.display);wl_display_destroy(peer.display);return 0;
}
