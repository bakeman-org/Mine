// SPDX-License-Identifier: MIT -- authored real triangle and DMA-BUF/fence oracle.
#define GL_GLEXT_PROTOTYPES 1
#include <mine_gfx.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GL/glcorearb.h>
#include <unistd.h>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>
static char diagnostic[4096];static unsigned checks=0;
static void need(bool b,const char*s){++checks;if(!b)throw std::runtime_error(std::string(s)+": "+diagnostic);}
static unsigned nodeVendor(const char*n){if(!n)return 0;std::string s=n;std::ifstream f("/sys/class/drm/"+s.substr(s.find_last_of('/')+1)+"/device/vendor");unsigned v=0;f>>std::hex>>v;return v;}
struct Consumer{
 EGLDisplay display=EGL_NO_DISPLAY;EGLContext context=EGL_NO_CONTEXT;EGLSurface surface=EGL_NO_SURFACE;
 PFNEGLCREATEIMAGEKHRPROC createImage{};PFNEGLDESTROYIMAGEKHRPROC destroyImage{};PFNEGLCREATESYNCKHRPROC createSync{};PFNEGLDESTROYSYNCKHRPROC destroySync{};PFNEGLWAITSYNCKHRPROC waitSync{};PFNEGLDUPNATIVEFENCEFDANDROIDPROC dupFence{};using BindImage=void(*)(GLenum,void*);BindImage bindImage{};
 explicit Consumer(unsigned vendor){
  auto enumerate=reinterpret_cast<PFNEGLQUERYDEVICESEXTPROC>(eglGetProcAddress("eglQueryDevicesEXT"));auto string=reinterpret_cast<PFNEGLQUERYDEVICESTRINGEXTPROC>(eglGetProcAddress("eglQueryDeviceStringEXT"));auto platform=reinterpret_cast<PFNEGLGETPLATFORMDISPLAYEXTPROC>(eglGetProcAddress("eglGetPlatformDisplayEXT"));need(enumerate&&string&&platform,"EGL enumeration");EGLint n=0;need(enumerate(0,nullptr,&n),"EGL count");std::vector<EGLDeviceEXT>devices(n);need(enumerate(n,devices.data(),&n),"EGL devices");for(auto d:devices){const char*node=string(d,EGL_DRM_RENDER_NODE_FILE_EXT);if(!node)node=string(d,EGL_DRM_DEVICE_FILE_EXT);if(nodeVendor(node)==vendor){display=platform(EGL_PLATFORM_DEVICE_EXT,d,nullptr);break;}}need(display!=EGL_NO_DISPLAY,"same-vendor EGL device");need(eglInitialize(display,nullptr,nullptr),"EGL init");need(eglBindAPI(EGL_OPENGL_API),"GL API");EGLint a[]={EGL_SURFACE_TYPE,EGL_PBUFFER_BIT,EGL_RENDERABLE_TYPE,EGL_OPENGL_BIT,EGL_NONE};EGLConfig config;EGLint count;need(eglChooseConfig(display,a,&config,1,&count)&&count,"EGL config");EGLint ca[]={EGL_CONTEXT_MAJOR_VERSION,3,EGL_CONTEXT_MINOR_VERSION,3,EGL_CONTEXT_OPENGL_PROFILE_MASK,EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT,EGL_NONE};context=eglCreateContext(display,config,EGL_NO_CONTEXT,ca);EGLint pa[]={EGL_WIDTH,1,EGL_HEIGHT,1,EGL_NONE};surface=eglCreatePbufferSurface(display,config,pa);need(context!=EGL_NO_CONTEXT&&surface!=EGL_NO_SURFACE&&eglMakeCurrent(display,surface,surface,context),"EGL current");
  createImage=reinterpret_cast<PFNEGLCREATEIMAGEKHRPROC>(eglGetProcAddress("eglCreateImageKHR"));destroyImage=reinterpret_cast<PFNEGLDESTROYIMAGEKHRPROC>(eglGetProcAddress("eglDestroyImageKHR"));createSync=reinterpret_cast<PFNEGLCREATESYNCKHRPROC>(eglGetProcAddress("eglCreateSyncKHR"));destroySync=reinterpret_cast<PFNEGLDESTROYSYNCKHRPROC>(eglGetProcAddress("eglDestroySyncKHR"));waitSync=reinterpret_cast<PFNEGLWAITSYNCKHRPROC>(eglGetProcAddress("eglWaitSyncKHR"));dupFence=reinterpret_cast<PFNEGLDUPNATIVEFENCEFDANDROIDPROC>(eglGetProcAddress("eglDupNativeFenceFDANDROID"));bindImage=reinterpret_cast<BindImage>(eglGetProcAddress("glEGLImageTargetTexture2DOES"));need(createImage&&destroyImage&&createSync&&destroySync&&waitSync&&dupFence&&bindImage,"EGL interop entrypoints");
  printf("{\"stage\":\"consumer\",\"renderer\":\"%s\"}\n",glGetString(GL_RENDERER));fflush(stdout);
 }
 std::vector<unsigned char>sample(mine_gfx_command*command,uint64_t&modifier){
  mine_gfx_dmabuf d{};d.struct_size=sizeof(d);need(mine_gfx_command_export_dmabuf(command,&d,diagnostic,sizeof(diagnostic))==0,"export DMA-BUF");modifier=d.modifier;
  if(d.sync_fd>=0){EGLint sa[]={EGL_SYNC_NATIVE_FENCE_FD_ANDROID,d.sync_fd,EGL_NONE};EGLSyncKHR fence=createSync(display,EGL_SYNC_NATIVE_FENCE_ANDROID,sa);need(fence!=EGL_NO_SYNC_KHR,"import producer sync_fd");d.sync_fd=-1;need(waitSync(display,fence,0),"GPU wait producer");destroySync(display,fence);}
  EGLint a[]={EGL_WIDTH,static_cast<EGLint>(d.width),EGL_HEIGHT,static_cast<EGLint>(d.height),EGL_LINUX_DRM_FOURCC_EXT,static_cast<EGLint>(d.fourcc),EGL_DMA_BUF_PLANE0_FD_EXT,d.fds[0],EGL_DMA_BUF_PLANE0_OFFSET_EXT,static_cast<EGLint>(d.offsets[0]),EGL_DMA_BUF_PLANE0_PITCH_EXT,static_cast<EGLint>(d.strides[0]),EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT,static_cast<EGLint>(d.modifier),EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT,static_cast<EGLint>(d.modifier>>32),EGL_NONE};
  EGLImageKHR image=createImage(display,EGL_NO_CONTEXT,EGL_LINUX_DMA_BUF_EXT,nullptr,a);close(d.fds[0]);d.fds[0]=-1;need(image!=EGL_NO_IMAGE_KHR,"EGLImage DMA-BUF import");
  GLuint imported=0,source=0,destination=0,color=0;glGenTextures(1,&imported);glBindTexture(GL_TEXTURE_2D,imported);bindImage(GL_TEXTURE_2D,image);need(glGetError()==GL_NO_ERROR,"GL EGLImage bind");glGenFramebuffers(1,&source);glBindFramebuffer(GL_FRAMEBUFFER,source);glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,imported,0);need(glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE,"imported framebuffer");
  glGenTextures(1,&color);glBindTexture(GL_TEXTURE_2D,color);glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA8,d.width,d.height,0,GL_RGBA,GL_UNSIGNED_BYTE,nullptr);glGenFramebuffers(1,&destination);glBindFramebuffer(GL_DRAW_FRAMEBUFFER,destination);glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,color,0);need(glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE,"oracle framebuffer");glBindFramebuffer(GL_READ_FRAMEBUFFER,source);glBlitFramebuffer(0,0,d.width,d.height,0,0,d.width,d.height,GL_COLOR_BUFFER_BIT,GL_NEAREST);need(glGetError()==GL_NO_ERROR,"GPU sample/blit");
  EGLint fa[]={EGL_SYNC_NATIVE_FENCE_FD_ANDROID,EGL_NO_NATIVE_FENCE_FD_ANDROID,EGL_NONE};EGLSyncKHR complete=createSync(display,EGL_SYNC_NATIVE_FENCE_ANDROID,fa);need(complete!=EGL_NO_SYNC_KHR,"consumer fence");glFlush();int fd=dupFence(display,complete);need(fd>=0,"export consumer sync_fd");destroySync(display,complete);need(mine_gfx_command_release_dmabuf(command,fd,diagnostic,sizeof(diagnostic))==0,"release consumer to producer");
  // Test-only readback of the GL oracle target. Producer never requested a
  // readback buffer, and its image travels solely through the DMA-BUF handle.
  std::vector<unsigned char>pixels(size_t(d.width)*d.height*4);glBindFramebuffer(GL_READ_FRAMEBUFFER,destination);glReadPixels(0,0,d.width,d.height,GL_RGBA,GL_UNSIGNED_BYTE,pixels.data());need(glGetError()==GL_NO_ERROR,"test-only oracle readback");
  glDeleteFramebuffers(1,&source);glDeleteFramebuffers(1,&destination);glDeleteTextures(1,&imported);glDeleteTextures(1,&color);destroyImage(display,image);return pixels;
 }
 ~Consumer(){if(display!=EGL_NO_DISPLAY){eglMakeCurrent(display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);if(surface!=EGL_NO_SURFACE)eglDestroySurface(display,surface);if(context!=EGL_NO_CONTEXT)eglDestroyContext(display,context);eglTerminate(display);}}
};
int main(int argc,char**argv){try{
 need(argc==3,"vendor and shader arguments required");unsigned vendor=strtoul(argv[1],nullptr,0);Consumer consumer(vendor);mine_gfx_device*device=nullptr;need(mine_gfx_device_create(vendor,MINE_GFX_VALIDATION|MINE_GFX_EXTERNAL,&device,diagnostic,sizeof(diagnostic))==0,"graphics device");auto info=mine_gfx_device_info(device);need(info.vendor==vendor,"strict Vulkan vendor");
 std::ifstream file(argv[2]);std::string source((std::istreambuf_iterator<char>(file)),{});mine_msl_library*library=nullptr;need(mine_msl_parse_library(source.data(),source.size(),&library,diagnostic,sizeof(diagnostic))==0,"MSL parse");mine_msl_module*vs=nullptr,*fs=nullptr;mine_msl_options vo{sizeof(vo),MINE_MSL_VERTEX,0,0},fo{sizeof(fo),MINE_MSL_FRAGMENT,0,0};need(mine_msl_compile_stage(library,"graphicsVertex",&vo,&vs,diagnostic,sizeof(diagnostic))==0,"MSL vertex");need(mine_msl_compile_stage(library,"graphicsFragment",&fo,&fs,diagnostic,sizeof(diagnostic))==0,"MSL fragment");
 mine_gfx_buffer*vertices=nullptr,*constants=nullptr;need(mine_gfx_buffer_create(device,48,MINE_GFX_VERTEX_BUFFER,&vertices,diagnostic,sizeof(diagnostic))==0,"vertex buffer");float points[]={-.8f,-.75f,0,1,.8f,-.75f,0,1,0,.8f,0,1};memcpy(mine_gfx_buffer_contents(vertices),points,sizeof(points));need(mine_gfx_buffer_create(device,16,MINE_GFX_CONSTANT_BUFFER,&constants,diagnostic,sizeof(diagnostic))==0,"constant buffer");
 unsigned mismatches=0,totalTriangle=0;uint64_t modifier=0;
 for(unsigned format:{70u,80u}){
  mine_gfx_target*target=nullptr;need(mine_gfx_target_create_format(device,64,48,format,&target,diagnostic,sizeof(diagnostic))==0,"external target");mine_gfx_pipeline_options po{};po.struct_size=sizeof(po);po.vertex_stride=16;po.attribute_count=1;po.reserved[0]=format;mine_gfx_vertex_attribute attribute{0,4,0,0};mine_gfx_pipeline*pipeline=nullptr;need(mine_gfx_pipeline_create(device,vs,fs,&po,&attribute,&pipeline,diagnostic,sizeof(diagnostic))==0,"triangle pipeline");mine_gfx_buffer_binding binding{4,0,constants,0,16};mine_gfx_group*group=nullptr;need(mine_gfx_group_create(pipeline,&binding,1,&group,diagnostic,sizeof(diagnostic))==0,"triangle binding");
  for(unsigned frame=0;frame<2;frame++){
   float color[]={frame?.1f:1.f,frame?1.f:.1f,.25f,1};memcpy(mine_gfx_buffer_contents(constants),color,sizeof(color));mine_gfx_pass_options pass{sizeof(pass),0,{.125,.25,.75,1},1,0};mine_gfx_command*command=nullptr;need(mine_gfx_command_create(device,target,&pass,&command,diagnostic,sizeof(diagnostic))==0,"command");need(mine_gfx_command_draw(command,group,vertices,0,0,3,diagnostic,sizeof(diagnostic))==0,"triangle draw");need(mine_gfx_command_commit(command,diagnostic,sizeof(diagnostic))==0,"commit without producer readback");auto pixels=consumer.sample(command,modifier);unsigned bad=0,triangle=0;
   for(unsigned y=0;y<48;y++)for(unsigned x=0;x<64;x++){float px=x+.5f,py=y+.5f,ax=6.4f,ay=42,bx=57.6f,by=42,cx=32,cy=4.8f;float e0=(bx-ax)*(py-ay)-(by-ay)*(px-ax),e1=(cx-bx)*(py-by)-(cy-by)*(px-bx),e2=(ax-cx)*(py-cy)-(ay-cy)*(px-cx);bool inside=e0< -2&&e1< -2&&e2< -2,outside=e0>2||e1>2||e2>2;auto*p=&pixels[(y*64+x)*4];unsigned r=frame?26:255,g=frame?255:26;bool isDraw=abs(int(p[0])-int(r))<=1&&abs(int(p[1])-int(g))<=1&&abs(int(p[2])-64)<=1&&p[3]==255;if(isDraw)triangle++;if((inside||outside)&&(inside!=isDraw))bad++;}
   need(triangle>800&&triangle<1100&&bad==0,"independent triangle pixel oracle");totalTriangle+=triangle;mismatches+=bad;mine_gfx_command_destroy(command);
  }
  mine_gfx_group_destroy(group);mine_gfx_pipeline_destroy(pipeline);mine_gfx_target_destroy(target);
 }
 auto stats=mine_gfx_device_stats(device);need(stats.queue_submits==4&&stats.draws==4&&stats.fence_waits==0&&stats.validation_errors==0,"GPU-only producer stats");mine_gfx_buffer_destroy(vertices);mine_gfx_buffer_destroy(constants);mine_msl_module_destroy(vs);mine_msl_module_destroy(fs);mine_msl_library_destroy(library);mine_gfx_device_destroy(device);
 uint64_t live[6]{};bool empty=false;for(unsigned i=0;i<200;i++){mine_gfx_live_objects(live);empty=std::all_of(live,live+6,[](auto n){return n==0;});if(empty)break;std::this_thread::sleep_for(std::chrono::milliseconds(5));}need(empty,"resource retirement");
 printf("{\"checks\":%u,\"vendor\":%u,\"device\":\"%s\",\"frames\":4,\"triangle_pixels_total\":%u,\"oracle_mismatches\":%u,\"last_modifier\":%llu,\"producer_readback_requested\":false,\"producer_fence_waits\":%llu,\"validation_errors\":%u,\"live\":[%llu,%llu,%llu,%llu,%llu,%llu]}\n",checks,vendor,info.name,totalTriangle,mismatches,(unsigned long long)modifier,(unsigned long long)stats.fence_waits,stats.validation_errors,(unsigned long long)live[0],(unsigned long long)live[1],(unsigned long long)live[2],(unsigned long long)live[3],(unsigned long long)live[4],(unsigned long long)live[5]);return 0;
 }catch(const std::exception&e){fprintf(stderr,"zero-copy-test: %s (EGL 0x%x GL 0x%x)\n",e.what(),eglGetError(),glGetError());return 1;}}
