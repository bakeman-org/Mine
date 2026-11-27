/* SPDX-License-Identifier: MIT -- real guest toplevel and document-sheet protocol. */
#include "mine-xdg-shell-server.h"
#include "wayland_surface_extra.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wayland-server.h>
#define CHECK(e)                                                                                   \
    do {                                                                                           \
        if (!(e)) {                                                                                \
            fprintf(stderr, "dialog peer line %d: %s\n", __LINE__, #e);                            \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
struct Window {
    struct wl_resource *surface, *shell, *top, *buffer, *subsurface;
    struct Window *sheetParent;
    unsigned sheetOrdinal;
    int32_t sheetX,sheetY;
    int positioned;
    uint32_t serial;
    int ack;
    int32_t minWidth,minHeight,maxWidth,maxHeight;
    int32_t geometryWidth,geometryHeight;
    int32_t bufferWidth,bufferHeight;
    char title[128];
};
static struct wl_display *display;
static unsigned parents, drawn, sheetRoles, sheetDrawn;
static void destroy(struct wl_client *client, struct wl_resource *resource) {
    wl_resource_destroy(resource);
}
static void dispose(struct wl_resource *resource) {
    free(wl_resource_get_user_data(resource));
}
static void closeWindow(struct wl_client *client, struct wl_resource *resource) {
    struct Window *w = wl_resource_get_user_data(resource);
    if (!strcmp(w->title, "Document")) {
        CHECK(parents == 31 && drawn > 0 && sheetRoles >= 5 && sheetDrawn >= 5);
        // 140x90 content plus Mine's 28pt client titlebar is fixed on xdg-shell.
        CHECK(w->minWidth==140 && w->maxWidth==140 && w->minHeight==118 && w->maxHeight==118);
        CHECK(w->geometryWidth==140 && w->geometryHeight==118);
        wl_display_terminate(display);
    }
    wl_resource_destroy(resource);
}
static void attach(struct wl_client *c, struct wl_resource *s, struct wl_resource *b, int32_t x,
                   int32_t y) {
    ((struct Window *)wl_resource_get_user_data(s))->buffer = b;
}
static void damage(struct wl_client *c, struct wl_resource *s, int32_t x, int32_t y, int32_t w,
                   int32_t h) {}
static void commit(struct wl_client *c, struct wl_resource *s) {
    struct Window *w = wl_resource_get_user_data(s);
    if (!w->serial && w->top) {
        struct wl_array states;
        wl_array_init(&states);
        xdg_toplevel_send_configure(w->top, 0, 0, &states);
        wl_array_release(&states);
        w->serial = wl_display_next_serial(display);
        xdg_surface_send_configure(w->shell, w->serial);
        return;
    }
    if (w->buffer) {
        struct wl_shm_buffer *shm=wl_shm_buffer_get(w->buffer);
        CHECK(shm);
        if(w->subsurface){
            CHECK(!w->shell && !w->top && w->positioned && w->sheetParent);
            CHECK(wl_shm_buffer_get_width(shm)>0 && wl_shm_buffer_get_height(shm)>0);
            fprintf(stderr,"[peer] sheet %u commit %dx%d at %d,%d\n",w->sheetOrdinal,wl_shm_buffer_get_width(shm),wl_shm_buffer_get_height(shm),w->sheetX,w->sheetY);
            if(w->sheetOrdinal<=5){
                int32_t delta=w->sheetParent->bufferWidth-wl_shm_buffer_get_width(shm);
                int32_t expected=delta>=0?delta/2:-((-delta+1)/2);
                if(!(w->sheetParent->bufferWidth>0 && w->sheetX==expected))
                    fprintf(stderr,"sheet %u: parentWidth=%d sheetWidth=%d sheetX=%d expected=%d\n",
                            w->sheetOrdinal,w->sheetParent->bufferWidth,
                            wl_shm_buffer_get_width(shm),w->sheetX,expected);
                CHECK(w->sheetParent->bufferWidth>0 && w->sheetX==expected);
            }
            sheetDrawn++;
        }else{
            CHECK(w->ack && w->geometryWidth>0 && w->geometryHeight>0 &&
                  w->geometryWidth<=wl_shm_buffer_get_width(shm) &&
                  w->geometryHeight<=wl_shm_buffer_get_height(shm));
        }
        w->bufferWidth=wl_shm_buffer_get_width(shm);w->bufferHeight=wl_shm_buffer_get_height(shm);
        drawn++;
        wl_buffer_send_release(w->buffer);
        w->buffer = NULL;
    }
}
static void opaqueRegion(struct wl_client *c,struct wl_resource *s,struct wl_resource *region) {}
static const struct wl_surface_interface surfaces = {.destroy = closeWindow,
                                                     .attach = attach,
                                                     .damage = damage,
                                                     .frame = mineFixtureFrame,
                                                     .commit = commit,
                                                     .damage_buffer = damage,
                                                     .set_opaque_region=opaqueRegion,
                                                     .set_input_region=mineFixtureSetInputRegion,
                                                     .set_buffer_transform=mineFixtureBufferTransform,
                                                     .set_buffer_scale=mineFixtureBufferScale,
                                                     .offset=mineFixtureOffset};
static void createSurface(struct wl_client *c, struct wl_resource *r, uint32_t id) {
    struct wl_resource *v = wl_resource_create(c, &wl_surface_interface, 4, id);
    struct Window *w = calloc(1, sizeof(*w));
    CHECK(w);
    w->surface=v;
    wl_resource_set_implementation(v, &surfaces, w, dispose);
}
static void addRegion(struct wl_client *c,struct wl_resource *r,int32_t x,int32_t y,int32_t width,int32_t height) {
    CHECK(x==0 && y==0 && width>0 && height>0);
}
static const struct wl_region_interface regionMethods={.destroy=destroy,.add=addRegion};
static void createRegion(struct wl_client *c,struct wl_resource *r,uint32_t id) {
    struct wl_resource *region=wl_resource_create(c,&wl_region_interface,1,id);
    wl_resource_set_implementation(region,&regionMethods,NULL,NULL);
}
static const struct wl_compositor_interface comp = {.create_surface = createSurface,.create_region=createRegion};
static void bindCompositor(struct wl_client *c, void *data, uint32_t version, uint32_t id) {
    struct wl_resource *r = wl_resource_create(c, &wl_compositor_interface, 4, id);
    wl_resource_set_implementation(r, &comp, NULL, NULL);
}
static void destroySubsurface(struct wl_client *c,struct wl_resource *r){
    struct Window *w=wl_resource_get_user_data(r);
    w->subsurface=NULL;w->sheetParent=NULL;
    wl_resource_destroy(r);
}
static void positionSubsurface(struct wl_client *c,struct wl_resource *r,int32_t x,int32_t y){
    struct Window *w=wl_resource_get_user_data(r);
    if(w->sheetOrdinal==2){CHECK((x==0 || x==-5) && y==0);}
    else if(w->sheetOrdinal<=5)CHECK(y==28);
    w->sheetX=x;w->sheetY=y;w->positioned=1;
}
static void stackSubsurface(struct wl_client *c,struct wl_resource *r,struct wl_resource *s){
    struct Window *w=wl_resource_get_user_data(r);
    CHECK(w->sheetParent && s==w->sheetParent->surface);
}
static void syncSubsurface(struct wl_client *c,struct wl_resource *r){}
static const struct wl_subsurface_interface subsurfaces={
    .destroy=destroySubsurface,.set_position=positionSubsurface,
    .place_above=stackSubsurface,.place_below=stackSubsurface,
    .set_sync=syncSubsurface,.set_desync=syncSubsurface};
static void getSubsurface(struct wl_client *c,struct wl_resource *r,uint32_t id,
                          struct wl_resource *surface,struct wl_resource *parentSurface){
    struct Window *w=wl_resource_get_user_data(surface),*p=wl_resource_get_user_data(parentSurface);
    CHECK(w && p && w!=p && !w->shell && !w->subsurface);
    w->sheetParent=p;w->sheetOrdinal=++sheetRoles;
    // The guest deliberately presents One, its critical child, queued Two,
    // From completion, then Question. Sheets have no xdg title requests;
    // assert their real protocol ancestry and placement in that sequence.
    if(w->sheetOrdinal<=5){
        if(w->sheetOrdinal==2)CHECK(p->sheetOrdinal==1 && p->subsurface);
        else CHECK(!strcmp(p->title,"Document") && p->top);
        parents|=1u<<(w->sheetOrdinal-1);
    }
    w->subsurface=wl_resource_create(c,&wl_subsurface_interface,1,id);
    CHECK(w->subsurface);
    wl_resource_set_implementation(w->subsurface,&subsurfaces,w,NULL);
}
static const struct wl_subcompositor_interface subcompositor={.destroy=destroy,.get_subsurface=getSubsurface};
static void bindSubcompositor(struct wl_client *c,void *data,uint32_t version,uint32_t id){
    struct wl_resource *r=wl_resource_create(c,&wl_subcompositor_interface,1,id);
    wl_resource_set_implementation(r,&subcompositor,NULL,NULL);
}
static void parent(struct wl_client *c, struct wl_resource *r, struct wl_resource *other) {
    struct Window *w = wl_resource_get_user_data(r),
                  *p = other ? wl_resource_get_user_data(other) : NULL;
    if (!p)
        return;
    const char *titles[] = {"One", "Urgent", "Two", "Question"};
    // "One" is first a document sheet (a subsurface, so no toplevel parent)
    // and later the probe detaches it and runs a modal session for it. As a
    // standalone modal window its transient parent is the active modal, so
    // both relations are legitimate.
    const char *expected[] = {"Document|Modal", "One", "Document", "Document"};
    for (unsigned i = 0; i < 4; i++)
        if (!strcmp(w->title, titles[i])) {
            CHECK(strstr(expected[i], p->title) != NULL);
            parents |= 1u << i;
            return;
        }
}
static void title(struct wl_client *c, struct wl_resource *r, const char *t) {
    struct Window *w = wl_resource_get_user_data(r);
    snprintf(w->title, sizeof(w->title), "%s", t);
}
static void appId(struct wl_client *c, struct wl_resource *r, const char *id) {}
static void minimumSize(struct wl_client *c,struct wl_resource *r,int32_t width,int32_t height) {
    struct Window *w=wl_resource_get_user_data(r);CHECK(width>=0 && height>=0);w->minWidth=width;w->minHeight=height;
}
static void maximumSize(struct wl_client *c,struct wl_resource *r,int32_t width,int32_t height) {
    struct Window *w=wl_resource_get_user_data(r);CHECK(width>=0 && height>=0);w->maxWidth=width;w->maxHeight=height;
}
static const struct xdg_toplevel_interface top = {
    .destroy = destroy, .set_parent = parent, .set_title = title, .set_app_id = appId,
    .set_min_size=minimumSize,.set_max_size=maximumSize};
static void getTop(struct wl_client *c, struct wl_resource *r, uint32_t id) {
    struct Window *w = wl_resource_get_user_data(r);
    w->top = wl_resource_create(c, &xdg_toplevel_interface, 1, id);
    wl_resource_set_implementation(w->top, &top, w, NULL);
}
static void ack(struct wl_client *c, struct wl_resource *r, uint32_t serial) {
    struct Window *w = wl_resource_get_user_data(r);
    CHECK(w->serial == serial);
    w->ack = 1;
}
static void windowGeometry(struct wl_client *c,struct wl_resource *r,
                           int32_t x,int32_t y,int32_t width,int32_t height) {
    struct Window *w=wl_resource_get_user_data(r);
    CHECK(x==0 && y==0 && width>0 && height>0);
    w->geometryWidth=width;w->geometryHeight=height;
}
static const struct xdg_surface_interface shell = {
    .destroy = destroy, .get_toplevel = getTop, .set_window_geometry=windowGeometry, .ack_configure = ack};
static void getSurface(struct wl_client *c, struct wl_resource *r, uint32_t id,
                       struct wl_resource *surface) {
    struct Window *w = wl_resource_get_user_data(surface);
    w->shell = wl_resource_create(c, &xdg_surface_interface, 1, id);
    wl_resource_set_implementation(w->shell, &shell, w, NULL);
}
static const struct xdg_wm_base_interface wm = {.destroy = destroy, .get_xdg_surface = getSurface};
static void bindWM(struct wl_client *c, void *d, uint32_t v, uint32_t id) {
    struct wl_resource *r = wl_resource_create(c, &xdg_wm_base_interface, 1, id);
    wl_resource_set_implementation(r, &wm, NULL, NULL);
}
int main(void) {
    display = wl_display_create();
    CHECK(display && wl_display_init_shm(display) == 0);
    CHECK(wl_global_create(display, &wl_compositor_interface, 4, NULL, bindCompositor));
    CHECK(wl_global_create(display, &wl_subcompositor_interface, 1, NULL, bindSubcompositor));
    CHECK(wl_global_create(display, &xdg_wm_base_interface, 1, NULL, bindWM));
    CHECK(wl_display_add_socket(display, "mine-fixture") == 0);
    puts("ready");
    fflush(stdout);
    wl_display_run(display);
    wl_display_destroy_clients(display);
    wl_display_destroy(display);
    return 0;
}
