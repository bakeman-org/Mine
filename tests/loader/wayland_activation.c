#define _GNU_SOURCE
/* SPDX-License-Identifier: MIT -- verifies document-sheet ancestry and deactivation across real guest windows. */
#include "mine-xdg-shell-server.h"
#include "wayland_surface_extra.h"
#include <stdint.h>
#include <sys/mman.h>
#include <unistd.h>
#include <xkbcommon/xkbcommon.h>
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
    int isSheet,sheetPositioned,sheetAbove,sheetPublished,sheetPainted;
    int32_t sheetX,sheetY,bufferWidth,bufferHeight;
    struct Window *next;
    uint32_t serial;
    int ack,parentSet;
    int32_t minWidth,minHeight,maxWidth,maxHeight;
    int32_t geometryWidth,geometryHeight;
    char title[128];
};
static struct wl_display *display;
static unsigned drawn,closed,sheetRoles,sheetDrawn,sheetClosed,sheetReleased;
static int autoMode,autoDone;
static void sendCommand(const char *line);
struct Command { char *text;struct Command *next; };
static struct Command *pendingHead,*pendingTail;
static struct Window *windows,*focused;
static struct wl_resource *keyboard;
static void destroy(struct wl_client *client, struct wl_resource *resource) {
    wl_resource_destroy(resource);
}
static void dispose(struct wl_resource *resource) {
    struct Window *w=wl_resource_get_user_data(resource);
    struct Window **p=&windows;while(*p&&*p!=w)p=&(*p)->next;if(*p)*p=w->next;
    if(focused==w)focused=NULL;
    free(w);
    if(autoMode&&autoDone&&!windows)wl_display_terminate(display);
}
static void closeWindow(struct wl_client *client, struct wl_resource *resource) {
    struct Window *w = wl_resource_get_user_data(resource);
    if(w->isSheet){
        CHECK(w->parentSet && w->sheetPositioned && w->sheetAbove && w->sheetPublished && w->sheetPainted);
        ++sheetClosed;
    }
    if(w->title[0]||w->isSheet){++closed;printf("destroy:%s\n",w->isSheet?"sheet-role":w->title);fflush(stdout);}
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
        w->bufferWidth=wl_shm_buffer_get_width(shm);w->bufferHeight=wl_shm_buffer_get_height(shm);
        if(w->subsurface){
            CHECK(!w->shell && !w->top && w->sheetParent && w->sheetPositioned && w->sheetAbove);
            // A synchronized child may commit its first buffer before the
            // parent has ever committed a buffer. Check the owner at publish.
            CHECK(w->bufferWidth==90 && w->bufferHeight==60);
            CHECK(w->sheetX==0 && w->sheetY==28);
            w->sheetPainted=1;++sheetDrawn;
        }else{
            CHECK(w->ack && w->geometryWidth>0 && w->geometryHeight>0 &&
                  w->geometryWidth<=w->bufferWidth && w->geometryHeight<=w->bufferHeight);
        }
        // Subsurface position is published by its parent's buffer commit.
        for(struct Window *child=windows;child;child=child->next)
            if(child->subsurface && child->sheetParent==w && child->sheetPositioned){
                CHECK(w->bufferWidth==90 && w->bufferHeight==88 &&
                      child->sheetX==0 && child->sheetY==28);
                child->sheetPublished=1;
            }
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
    w->surface=v;w->next=windows;windows=w;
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
    CHECK(w->subsurface==r);w->subsurface=NULL;
    wl_resource_destroy(r);
}
static void positionSubsurface(struct wl_client *c,struct wl_resource *r,int32_t x,int32_t y){
    struct Window *w=wl_resource_get_user_data(r);
    CHECK(w->sheetParent && x==0 && y==28);
    w->sheetX=x;w->sheetY=y;w->sheetPositioned=1;w->sheetPublished=0;
}
static void stackSubsurface(struct wl_client *c,struct wl_resource *r,struct wl_resource *s){
    struct Window *w=wl_resource_get_user_data(r);
    CHECK(w->sheetParent && s==w->sheetParent->surface);w->sheetAbove=1;
}
static void syncSubsurface(struct wl_client *c,struct wl_resource *r){}
static void desyncSubsurface(struct wl_client *c,struct wl_resource *r){
    struct Window *w=wl_resource_get_user_data(r);
    CHECK(w->sheetPublished);++sheetReleased;
}
static const struct wl_subsurface_interface subsurfaces={
    .destroy=destroySubsurface,.set_position=positionSubsurface,
    .place_above=stackSubsurface,.place_below=stackSubsurface,
    .set_sync=syncSubsurface,.set_desync=desyncSubsurface};
static void getSubsurface(struct wl_client *c,struct wl_resource *r,uint32_t id,
                          struct wl_resource *surface,struct wl_resource *parentSurface){
    struct Window *w=wl_resource_get_user_data(surface),*p=wl_resource_get_user_data(parentSurface);
    CHECK(w && p && w!=p && !w->shell && !w->top && !w->subsurface && p->top &&
          !strcmp(p->title,"SheetDocument"));
    w->sheetParent=p;w->isSheet=1;w->parentSet=1;++sheetRoles;
    w->subsurface=wl_resource_create(c,&wl_subsurface_interface,1,id);CHECK(w->subsurface);
    wl_resource_set_implementation(w->subsurface,&subsurfaces,w,NULL);
    printf("sheet-parent:SheetDocument role=%u\n",sheetRoles);fflush(stdout);
}
static const struct wl_subcompositor_interface subcompositor={.destroy=destroy,.get_subsurface=getSubsurface};
static void bindSubcompositor(struct wl_client *c,void *data,uint32_t version,uint32_t id){
    struct wl_resource *r=wl_resource_create(c,&wl_subcompositor_interface,1,id);
    wl_resource_set_implementation(r,&subcompositor,NULL,NULL);
}
static void parent(struct wl_client *c,struct wl_resource *r,struct wl_resource *other) {
    struct Window *w=wl_resource_get_user_data(r),*owner=other?wl_resource_get_user_data(other):NULL;
    w->parentSet=owner!=NULL;if(!strcmp(w->title,"Sheet")){CHECK(owner&&!strcmp(owner->title,"SheetDocument"));puts("parent:Sheet:SheetDocument");fflush(stdout);}
}
static void title(struct wl_client *c, struct wl_resource *r, const char *t) {
    struct Window *w = wl_resource_get_user_data(r);
    if(autoMode&&!strncmp(t,"phase:",6)){
        const char *p=t+6;
        if(!strcmp(p,"initial")||!strcmp(p,"reactivate")||!strcmp(p,"third-focus"))sendCommand("focus Doc");
        else if(!strcmp(p,"own-transfer"))sendCommand("focus PinnedPanel");
        else if(!strcmp(p,"external")||!strcmp(p,"second-loss")||!strcmp(p,"third-loss"))sendCommand("leave");
        else if(!strcmp(p,"done"))autoDone=1;
        else CHECK(0);
    }else snprintf(w->title, sizeof(w->title), "%s", t);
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
static const struct wl_keyboard_interface keys={.release=destroy};
static void getKeyboard(struct wl_client *client,struct wl_resource *seat,uint32_t id){
    keyboard=wl_resource_create(client,&wl_keyboard_interface,wl_resource_get_version(seat),id);
    wl_resource_set_implementation(keyboard,&keys,NULL,NULL);
    struct xkb_context *ctx=xkb_context_new(XKB_CONTEXT_NO_FLAGS);CHECK(ctx);
    struct xkb_rule_names names={.layout="us"};struct xkb_keymap *map=xkb_keymap_new_from_names(ctx,&names,XKB_KEYMAP_COMPILE_NO_FLAGS);CHECK(map);
    char *text=xkb_keymap_get_as_string(map,XKB_KEYMAP_FORMAT_TEXT_V1);CHECK(text);size_t n=strlen(text)+1;
    int fd=memfd_create("locale-focus-keymap",MFD_CLOEXEC);CHECK(fd>=0&&write(fd,text,n)==(ssize_t)n);
    wl_keyboard_send_keymap(keyboard,WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1,fd,n);close(fd);free(text);xkb_keymap_unref(map);xkb_context_unref(ctx);puts("keyboard-ready");fflush(stdout);
    while(pendingHead){struct Command *p=pendingHead;pendingHead=p->next;if(!pendingHead)pendingTail=NULL;sendCommand(p->text);free(p->text);free(p);}
}
static const struct wl_seat_interface seats={.get_keyboard=getKeyboard,.release=destroy};
static void bindSeat(struct wl_client *client,void *data,uint32_t version,uint32_t id){
    struct wl_resource *seat=wl_resource_create(client,&wl_seat_interface,version,id);wl_resource_set_implementation(seat,&seats,NULL,NULL);
    wl_seat_send_capabilities(seat,WL_SEAT_CAPABILITY_KEYBOARD);wl_seat_send_name(seat,"private-focus-peer");
}
static void sendCommand(const char *line){
    // The keyboard request can follow initial window creation. Preserve all
    // fixture phases until its seat capability/keymap has become available.
    if(!keyboard&&strcmp(line,"quit")){
        struct Command *p=calloc(1,sizeof(*p));CHECK(p);p->text=strdup(line);CHECK(p->text);
        if(pendingTail)pendingTail->next=p;else pendingHead=p;pendingTail=p;return;
    }
    if(!strncmp(line,"focus ",6)){
        CHECK(keyboard);struct Window *target=windows;while(target&&strcmp(target->title,line+6))target=target->next;CHECK(target);
        if(focused&&focused!=target)wl_keyboard_send_leave(keyboard,wl_display_next_serial(display),focused->surface);
        struct wl_array pressed;wl_array_init(&pressed);wl_keyboard_send_enter(keyboard,wl_display_next_serial(display),target->surface,&pressed);wl_array_release(&pressed);focused=target;
    }else if(!strcmp(line,"leave")){
        CHECK(keyboard&&focused);wl_keyboard_send_leave(keyboard,wl_display_next_serial(display),focused->surface);focused=NULL;
    }else if(!strcmp(line,"quit")){printf("stats:drawn=%u closed=%u\n",drawn,closed);fflush(stdout);wl_display_terminate(display);return;}
    else CHECK(0);
    wl_display_flush_clients(display);printf("sent:%s\n",line);fflush(stdout);
}
static int control(int fd,uint32_t mask,void *data){
    char line[256];if(!fgets(line,sizeof(line),stdin)){wl_display_terminate(display);return 0;}
    line[strcspn(line,"\n")]=0;sendCommand(line);return 0;
}
int main(int argc,char **argv) {
    autoMode=argc==2&&!strcmp(argv[1],"--auto");CHECK(argc==1||autoMode);
    display = wl_display_create();
    CHECK(display && wl_display_init_shm(display) == 0);
    CHECK(wl_global_create(display, &wl_compositor_interface, 4, NULL, bindCompositor));
    CHECK(wl_global_create(display, &wl_subcompositor_interface, 1, NULL, bindSubcompositor));
    CHECK(wl_global_create(display, &xdg_wm_base_interface, 1, NULL, bindWM));
    CHECK(wl_global_create(display,&wl_seat_interface,7,NULL,bindSeat));
    if(!autoMode)CHECK(wl_event_loop_add_fd(wl_display_get_event_loop(display),STDIN_FILENO,WL_EVENT_READABLE,control,NULL));
    CHECK(wl_display_add_socket(display, "mine-fixture") == 0);
    puts("ready");
    fflush(stdout);
    wl_display_run(display);
    if(autoMode){
        CHECK(autoDone&&closed==12&&drawn>0 && sheetRoles==3 && sheetClosed==3 && sheetDrawn>=3 && sheetReleased>=3);
        printf("sheet-lifecycle:roles=%u closed=%u drawn=%u published=%u\n",sheetRoles,sheetClosed,sheetDrawn,sheetReleased);fflush(stdout);
    }
    wl_display_destroy_clients(display);
    wl_display_destroy(display);
    return 0;
}
