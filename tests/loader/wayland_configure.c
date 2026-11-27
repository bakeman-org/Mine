/* SPDX-License-Identifier: MIT -- controlled xdg configure advice/state peer. */
#define _GNU_SOURCE
#include "mine-xdg-shell-server.h"
#include "wayland_surface_extra.h"
#include <wayland-server.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#define CHECK(x)do{if(!(x)){fprintf(stderr,"configure peer:%d:%s\n",__LINE__,#x);exit(1);}}while(0)
struct Window{struct wl_resource*surface,*shell,*top,*buffer;uint32_t serial;int ack,geometryWidth,geometryHeight;};
static struct wl_display*display;static unsigned phases,draws;
static void destroy(struct wl_client*c,struct wl_resource*r){wl_resource_destroy(r);}
#ifdef MINE_TEST_PRESENTATION_TIME
#include "wayland_timing_peer.h"
static int presentationMode;
#endif
static void configure(struct Window*w,int width,int height,int active,unsigned modes){struct wl_array states;wl_array_init(&states);if(active){uint32_t*p=wl_array_add(&states,4);CHECK(p);*p=XDG_TOPLEVEL_STATE_ACTIVATED;}for(unsigned i=1;i<32;i++)if(modes&(1u<<i)){uint32_t*p=wl_array_add(&states,4);CHECK(p);*p=i;}xdg_toplevel_send_configure(w->top,width,height,&states);wl_array_release(&states);w->serial=wl_display_next_serial(display);w->ack=0;xdg_surface_send_configure(w->shell,w->serial);}
static void closeSurface(struct wl_client*c,struct wl_resource*r){struct Window*w=wl_resource_get_user_data(r);CHECK(w->ack);wl_resource_destroy(r);free(w);wl_display_terminate(display);}
static void attach(struct wl_client*c,struct wl_resource*r,struct wl_resource*b,int32_t x,int32_t y){CHECK(x==0&&y==0);((struct Window*)wl_resource_get_user_data(r))->buffer=b;}
static void damage(struct wl_client*c,struct wl_resource*r,int32_t x,int32_t y,int32_t w,int32_t h){}
static void region(struct wl_client*c,struct wl_resource*r,struct wl_resource*q){}
static void commit(struct wl_client *client, struct wl_resource *resource) {
    struct Window *w = wl_resource_get_user_data(resource);
    if (!w->serial && w->top) {
#ifdef MINE_TEST_PRESENTATION_TIME
        if (presentationMode) {
            configure(w, 32, 32, 0, 1u << XDG_TOPLEVEL_STATE_RESIZING);
            return;
        }
#endif
        configure(w, 0, 0, 0, 0);
        return;
    }
    if (!w->buffer)
        return;
    struct wl_shm_buffer *buffer = wl_shm_buffer_get(w->buffer);
    CHECK(w->ack && buffer);
    CHECK(w->geometryWidth == wl_shm_buffer_get_width(buffer) &&
          w->geometryHeight == wl_shm_buffer_get_height(buffer));
    wl_buffer_send_release(w->buffer);
    w->buffer = NULL;
    ++draws;
#ifdef MINE_TEST_PRESENTATION_TIME
    if (presentationMode)
        presentationCommit();
#endif
}
static const struct wl_surface_interface surfaceMethods={.destroy=closeSurface,.attach=attach,.damage=damage,.frame=mineFixtureFrame,.commit=commit,.damage_buffer=damage,.set_opaque_region=region,.set_input_region=region,.set_buffer_transform=mineFixtureBufferTransform,.set_buffer_scale=mineFixtureBufferScale,.offset=mineFixtureOffset};
static void createSurface(struct wl_client*c,struct wl_resource*r,uint32_t id){struct Window*w=calloc(1,sizeof(*w));CHECK(w);w->surface=wl_resource_create(c,&wl_surface_interface,4,id);CHECK(w->surface);wl_resource_set_implementation(w->surface,&surfaceMethods,w,NULL);}
static void regionRect(struct wl_client*c,struct wl_resource*r,int32_t x,int32_t y,int32_t w,int32_t h){}
static const struct wl_region_interface regionMethods={.destroy=destroy,.add=regionRect,.subtract=regionRect};
static void createRegion(struct wl_client*c,struct wl_resource*r,uint32_t id){struct wl_resource*q=wl_resource_create(c,&wl_region_interface,1,id);wl_resource_set_implementation(q,&regionMethods,NULL,NULL);}
static const struct wl_compositor_interface compositorMethods={.create_surface=createSurface,.create_region=createRegion};
static void bindCompositor(struct wl_client*c,void*d,uint32_t v,uint32_t id){struct wl_resource*r=wl_resource_create(c,&wl_compositor_interface,4,id);wl_resource_set_implementation(r,&compositorMethods,NULL,NULL);}
static void title(struct wl_client*c,struct wl_resource*r,const char*t){if(!strncmp(t,"cf:",3)){int phase,width,height,active;unsigned modes;CHECK(sscanf(t,"cf:%d:%d:%d:%d:%u",&phase,&width,&height,&active,&modes)==5);configure(wl_resource_get_user_data(r),width,height,active,modes);phases++;printf("configure:%d:%d:%d:%d:%u\n",phase,width,height,active,modes);fflush(stdout);}}
static void appId(struct wl_client*c,struct wl_resource*r,const char*t){}
static void topParent(struct wl_client*c,struct wl_resource*r,struct wl_resource*q){}
static void limits(struct wl_client*c,struct wl_resource*r,int32_t w,int32_t h){}
static const struct xdg_toplevel_interface topMethods={.destroy=destroy,.set_title=title,.set_app_id=appId,.set_parent=topParent,.set_min_size=limits,.set_max_size=limits};
static void getTop(struct wl_client*c,struct wl_resource*r,uint32_t id){struct Window*w=wl_resource_get_user_data(r);w->top=wl_resource_create(c,&xdg_toplevel_interface,wl_resource_get_version(r),id);wl_resource_set_implementation(w->top,&topMethods,w,NULL);}
static void geometry(struct wl_client*c,struct wl_resource*r,int32_t x,int32_t y,int32_t w,int32_t h){CHECK(x==0&&y==0&&w>0&&h>0);struct Window*p=wl_resource_get_user_data(r);p->geometryWidth=w;p->geometryHeight=h;}
static void ack(struct wl_client*c,struct wl_resource*r,uint32_t serial){struct Window*w=wl_resource_get_user_data(r);CHECK(serial==w->serial);w->ack=1;}
static const struct xdg_surface_interface shellMethods={.destroy=destroy,.get_toplevel=getTop,.set_window_geometry=geometry,.ack_configure=ack};
static void getShell(struct wl_client*c,struct wl_resource*r,uint32_t id,struct wl_resource*surface){struct Window*w=wl_resource_get_user_data(surface);w->shell=wl_resource_create(c,&xdg_surface_interface,wl_resource_get_version(r),id);wl_resource_set_implementation(w->shell,&shellMethods,w,NULL);}
static void pong(struct wl_client*c,struct wl_resource*r,uint32_t serial){}
static const struct xdg_wm_base_interface wmMethods={.destroy=destroy,.get_xdg_surface=getShell,.pong=pong};
static void bindWM(struct wl_client*c,void*d,uint32_t v,uint32_t id){struct wl_resource*r=wl_resource_create(c,&xdg_wm_base_interface,v<6?v:6,id);wl_resource_set_implementation(r,&wmMethods,NULL,NULL);}
static void noChild(struct wl_client*c,struct wl_resource*r,uint32_t id,struct wl_resource*a,struct wl_resource*b){CHECK(0);}
static const struct wl_subcompositor_interface subMethods={.destroy=destroy,.get_subsurface=noChild};
static void bindSub(struct wl_client*c,void*d,uint32_t v,uint32_t id){struct wl_resource*r=wl_resource_create(c,&wl_subcompositor_interface,1,id);wl_resource_set_implementation(r,&subMethods,NULL,NULL);}
int main(int argc, char **argv) {
    display = wl_display_create();
    CHECK(display && wl_display_init_shm(display) == 0);
    CHECK(wl_global_create(display, &wl_compositor_interface, 4, NULL, bindCompositor));
    CHECK(wl_global_create(display, &xdg_wm_base_interface, 6, NULL, bindWM));
    CHECK(wl_global_create(display, &wl_subcompositor_interface, 1, NULL, bindSub));
#ifdef MINE_TEST_PRESENTATION_TIME
    presentationMode = argc == 2 && !strcmp(argv[1], "presentation");
    if (presentationMode) {
        CHECK(wl_global_create(display, &wl_output_interface, 2, NULL, bindTimingOutput));
        CHECK(wl_global_create(display, &wp_presentation_interface, 3, NULL, bindTiming));
    }
#endif
    CHECK(wl_display_add_socket(display, "mine-configure") == 0);
    puts("ready");
    fflush(stdout);
    wl_display_run(display);
    printf("done:phases=%u draws=%u\n", phases, draws);
#ifdef MINE_TEST_PRESENTATION_TIME
    if (presentationMode)
        CHECK(draws == 4 && timingRequestCount == 4);
    else
#endif
        CHECK(phases >= 20 && draws >= 10);
    wl_display_destroy_clients(display);
    wl_display_destroy(display);
    return 0;
}
