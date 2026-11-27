// SPDX-License-Identifier: MIT -- real Wayland parent/child publication oracle.
#include "../../src/platform/window_gl.hpp"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GL/gl.h>
#include <wayland-client.h>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <string>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <vector>
namespace mine{uintptr_t window_symbol(const std::string&);}
#define CHECK(x)do{if(!(x)){fprintf(stderr,"transaction:%d:%s\n",__LINE__,#x);abort();}}while(0)
static long long now(){timespec t{};clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1000000000LL+t.tv_nsec;}
static wl_shm*shm=nullptr;
static void global(void*,wl_registry*r,uint32_t id,const char*n,uint32_t){if(!strcmp(n,"wl_shm"))shm=(wl_shm*)wl_registry_bind(r,id,&wl_shm_interface,1);}
static void removed(void*,wl_registry*,uint32_t){}
template<class T>T get(const char*n){auto p=mine::window_symbol(std::string("_mine_host_window_")+n);CHECK(p);return reinterpret_cast<T>(p);}
struct Red{int fd;uint32_t*data;size_t bytes;wl_shm_pool*pool;wl_buffer*buffer;Red(int w,int h):bytes(w*h*4){fd=memfd_create("mine-child-red",MFD_CLOEXEC);CHECK(fd>=0&&!ftruncate(fd,bytes));data=(uint32_t*)mmap(nullptr,bytes,PROT_READ|PROT_WRITE,MAP_SHARED,fd,0);CHECK(data!=MAP_FAILED);for(int i=0;i<w*h;i++)data[i]=0xffff0000;pool=wl_shm_create_pool(shm,fd,bytes);buffer=wl_shm_pool_create_buffer(pool,0,w,h,w*4,WL_SHM_FORMAT_ARGB8888);CHECK(pool&&buffer);}~Red(){wl_buffer_destroy(buffer);wl_shm_pool_destroy(pool);munmap(data,bytes);close(fd);}};
int main(int argc,char**argv){
 bool gpu=argc>1&&!strcmp(argv[1],"gpu");
 auto open=get<int(*)(int64_t,int32_t,int32_t,const char*)>("open");auto present=get<int(*)(int64_t,int32_t,int32_t,const uint32_t*)>("present");auto read=get<int(*)()>("read");auto title=get<int(*)(int64_t,const char*)>("title");auto closeWindow=get<void(*)(int64_t)>("close");
 CHECK(!open(1,320,240,"Mine drawable transaction"));std::vector<uint32_t>blue(320*240,0xff153d6b);CHECK(!present(1,320,240,blue.data()));for(int i=0;i<20;i++){CHECK(read()>=0);usleep(10000);}
 wl_display*d=mine::wayland_gl_display();CHECK(d);auto*r=wl_display_get_registry(d);wl_registry_listener listener{global,removed};wl_registry_add_listener(r,&listener,nullptr);CHECK(wl_display_roundtrip(d)>=0&&shm);
 EGLDisplay ed=EGL_NO_DISPLAY;EGLContext ec=EGL_NO_CONTEXT;EGLSurface es=EGL_NO_SURFACE;std::shared_ptr<mine::WaylandUIWindow>ui;
 if(gpu){ed=eglGetPlatformDisplay(EGL_PLATFORM_WAYLAND_KHR,d,nullptr);CHECK(ed!=EGL_NO_DISPLAY&&eglInitialize(ed,nullptr,nullptr)&&eglBindAPI(EGL_OPENGL_API));EGLint attrs[]={EGL_SURFACE_TYPE,EGL_WINDOW_BIT,EGL_RENDERABLE_TYPE,EGL_OPENGL_BIT,EGL_ALPHA_SIZE,8,EGL_RED_SIZE,8,EGL_GREEN_SIZE,8,EGL_BLUE_SIZE,8,EGL_NONE};EGLConfig config=nullptr;EGLint n=0;CHECK(eglChooseConfig(ed,attrs,&config,1,&n)&&n==1);ec=eglCreateContext(ed,config,EGL_NO_CONTEXT,nullptr);CHECK(ec!=EGL_NO_CONTEXT);ui=mine::wayland_ui_create(1,320,240,1);CHECK(ui);es=eglCreatePlatformWindowSurface(ed,config,ui->window,nullptr);CHECK(es!=EGL_NO_SURFACE&&eglMakeCurrent(ed,es,es,ec)&&eglSwapInterval(ed,0));}
 auto publish=[&](int w,int h,int holeW,int holeH){
  if(gpu){CHECK(mine::wayland_ui_update(ui,w,h,1));CHECK(eglMakeCurrent(ed,es,es,ec));glViewport(0,0,w,h);glDisable(GL_SCISSOR_TEST);glClearColor(21.f/255,61.f/255,107.f/255,1);glClear(GL_COLOR_BUFFER_BIT);glEnable(GL_SCISSOR_TEST);glScissor(32,h-32-holeH,holeW,holeH);glClearColor(0,0,0,0);glClear(GL_COLOR_BUFFER_BIT);glDisable(GL_SCISSOR_TEST);uint64_t serial=0;CHECK(mine::wayland_ui_before_present(ui,&serial));CHECK(eglSwapBuffers(ed,es));CHECK(mine::wayland_ui_after_present(ui,serial));}
  else{CHECK(read()>=0);std::vector<uint32_t>pixels(w*h,0xff153d6b);for(int y=32;y<32+holeH;y++)for(int x=32;x<32+holeW;x++)pixels[y*w+x]=0;CHECK(!present(1,w,h,pixels.data()));}
 };
 publish(320,240,160,100);auto child=mine::wayland_gl_create(1,32,32,160,100,1);CHECK(child);Red large(160,100),small(80,50);
 auto draw=[&](wl_buffer*buffer){wl_surface_attach(child->surface,buffer,0,0);wl_surface_damage(child->surface,0,0,320,240);wl_surface_commit(child->surface);CHECK(wl_display_flush(d)>=0);};draw(large.buffer);publish(320,240,160,100);usleep(150000);
 auto say=[&](const char*stage){std::cout<<"{\"stage\":\""<<stage<<"\",\"ns\":"<<now()<<",\"gpu\":"<<gpu<<",\"pending\":"<<(child?child->pendingParentSerial.load():0)<<"}"<<std::endl;};say("attached");
 std::string command;while(std::getline(std::cin,command)){
  if(command=="pending"){CHECK(mine::wayland_gl_update(child,32,32,80,50,1));CHECK(mine::wayland_gl_update(child,32,32,80,50,1));CHECK(mine::wayland_gl_update(child,32,32,96,60,1));CHECK(mine::wayland_gl_update(child,32,32,80,50,1));}
  else if(command=="publish")publish(160,120,80,50);
  else if(command=="redraw")draw(small.buffer);
  else if(command=="scale-pending"){CHECK(mine::wayland_gl_update(child,32,32,80,50,2));CHECK(mine::wayland_gl_update(child,32,32,80,50,2));}
  else if(command=="scale-publish")publish(160,120,80,50);
  else if(command=="redraw2")draw(large.buffer);
  else if(command=="pending-detach"){CHECK(mine::wayland_gl_update(child,32,32,80,50,1));child.reset();}
  else if(command=="detach")child.reset();
  else if(command=="flush")CHECK(!title(1,"Mine drawable transaction flushed"));
  else if(command=="quit")break;
  else CHECK(false);
  say(command.c_str());
 }
 child.reset();if(gpu){CHECK(eglMakeCurrent(ed,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT));eglDestroySurface(ed,es);eglDestroyContext(ed,ec);ui.reset();}closeWindow(1);wl_registry_destroy(r);CHECK(wl_display_flush(d)>=0);return 0;
}
