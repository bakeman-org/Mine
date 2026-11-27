// SPDX-License-Identifier: MIT -- included in the Native CGL implementation.
template<class F> F video_api(const char *name){return reinterpret_cast<F>(eglGetProcAddress(name));}
GLuint video_bound(GLenum target){GLint value=0;auto get=video_api<void(*)(GLenum,GLint*)>("glGetIntegerv");if(get)get(target==GL_TEXTURE_RECTANGLE?0x84f6:0x8069,&value);return value;}
void video_error(CGLContextObj c){if(c){c->videoFailed=true;c->videoErrors.push_back(0x0502);for(auto&[id,image]:c->video->images)decode_surface_fail(image.surface);}}
void video_erase(CGLContextObj c,GLuint client){auto &images=c->video->images;auto i=images.find(client);if(i==images.end())return;for(auto context:c->video->contexts)context->videoBridge->invalidated(client);auto image=std::move(i->second);images.erase(i);if(image.texture)video_api<void(*)(GLsizei,const GLuint*)>("glDeleteTextures")(1,&image.texture);if(image.image!=EGL_NO_IMAGE_KHR)video_api<PFNEGLDESTROYIMAGEKHRPROC>("eglDestroyImageKHR")(c->format->display,image.image);}
bool video_attach_read_fence(int dmabuf,int syncFd){
 if(syncFd<0)return true;
 dma_buf_import_sync_file acquire{};acquire.flags=DMA_BUF_SYNC_READ;acquire.fd=syncFd;
 return ioctl(dmabuf,DMA_BUF_IOCTL_IMPORT_SYNC_FILE,&acquire)==0;
}
#ifdef MINE_HAVE_CGL_VIDEO
int video_import_vulkan_blit(CGLContextObj c,GLuint client,GLenum internal,GLsizei width,GLsizei height,GLenum format,GLenum type,uintptr_t frame,uint32_t plane){
 const char *trace=std::getenv("MINE_TRACE_CGL_FALLBACK");
 if(!c->vkRenderer){if(trace)std::fprintf(stderr,"mine: CGL Vulkan view import frame=%llu plane=%u has no renderer\n",(unsigned long long)frame,plane);return 0;}
 std::shared_ptr<DecodeSurface> source;
 if(decode_vulkan_surface(frame,source)!=MINE_DECODE_OK){if(trace)std::fprintf(stderr,"mine: CGL Vulkan view import frame=%llu plane=%u decode surface unavailable\n",(unsigned long long)frame,plane);return 0;}
 auto device=metal_video_graphics_device();
 if(!device){if(trace)std::fprintf(stderr,"mine: CGL Vulkan view import frame=%llu plane=%u has no video graphics device\n",(unsigned long long)frame,plane);return 0;}
 if(!c->vkRenderer->eligible(device.get())){if(trace)std::fprintf(stderr,"mine: CGL Vulkan view import frame=%llu plane=%u renderer ineligible\n",(unsigned long long)frame,plane);return 0;}
 mine_gfx_target *raw=nullptr;
 char diag[256]{};
 if(decode_metal_plane(frame,device.get(),plane,width,height,&raw,diag,sizeof(diag))){if(trace)std::fprintf(stderr,"mine: CGL Vulkan view import frame=%llu plane=%u plane view unavailable: %s\n",(unsigned long long)frame,plane,diag[0]?diag:"no diagnostic");return 0;}
 std::shared_ptr<mine_gfx_target> texture(raw,mine_gfx_target_destroy);
 auto view=std::make_shared<GLVideoPlane>(GLVideoPlane{device,texture,unsigned(width),unsigned(height),format==GL_LUMINANCE,format==GL_LUMINANCE_ALPHA});
 video_erase(c,client);c->video->generation=frame;
 c->video->images.emplace(client,VideoImage{client,0,EGL_NO_IMAGE_KHR,internal,format,type,width,height,plane,source,std::move(view)});
 ++c->videoImports;return 1;
}
bool video_gpu_materialize(CGLContextObj c,GLuint client){
 auto i=c->video->images.find(client);if(i==c->video->images.end()||!i->second.vk||!i->second.vk->texture)return false;
 auto &stored=i->second;
 if(stored.texture)return true;
 mine_gfx_dmabuf image{};image.struct_size=sizeof(image);std::fill(std::begin(image.fds),std::end(image.fds),-1);image.sync_fd=-1;
 mine_gfx_video_image_export published{};
 bool zeroCopy=false;
 if(!mine_gfx_video_plane_export(stored.vk->texture.get(),&published,nullptr,0) &&
    published.handle_type==MINE_GFX_VIDEO_EXPORT_DMA_BUF &&
    (published.flags&MINE_GFX_VIDEO_EXPORT_LAYOUT) &&
    published.modifier!=DRM_FORMAT_MOD_INVALID && published.fd>=0 &&
    stored.plane<2 && published.strides[stored.plane] &&
    video_attach_read_fence(published.fd,published.flags&MINE_GFX_VIDEO_EXPORT_FENCE?published.acquire_sync_fd:-1)) {
  image.width=stored.width;image.height=stored.height;
  image.fourcc=stored.plane?DRM_FORMAT_GR88:DRM_FORMAT_R8;
  image.modifier=published.modifier;image.plane_count=1;
  image.offsets[0]=published.offsets[stored.plane];image.strides[0]=published.strides[stored.plane];
  image.fds[0]=published.fd;published.fd=-1;zeroCopy=true;
 }
 if(published.fd>=0)close(published.fd);
 if(published.acquire_sync_fd>=0)close(published.acquire_sync_fd);
 if(!zeroCopy) {
  // The decode image is already a same-device Vulkan view. Do not allocate a
  // second image or call mine_gfx_video_plane_export_copy. A missing
  // importer-visible layout is not permission to copy.
  if(std::getenv("MINE_TRACE_CGL"))
   std::fprintf(stderr,"mine: CGL video plane keeps the decode image; export layout unavailable, copy refused\n");
  return stored.vk && stored.vk->texture;
 }
 const char *extensions=eglQueryString(c->format->display,EGL_EXTENSIONS);
 auto create=video_api<PFNEGLCREATEIMAGEKHRPROC>("eglCreateImageKHR");
 auto destroy=video_api<PFNEGLDESTROYIMAGEKHRPROC>("eglDestroyImageKHR");
 auto imageTarget=video_api<void(*)(GLenum,void*)>("glEGLImageTargetTexture2DOES");
 auto gen=video_api<void(*)(GLsizei,GLuint*)>("glGenTextures");
 auto bind=video_api<void(*)(GLenum,GLuint)>("glBindTexture");
 auto error=video_api<GLenum(*)()>("glGetError");
 if(!create||!destroy||!imageTarget||!gen||!bind||!error||!extensions||
    !std::strstr(extensions,"EGL_EXT_image_dma_buf_import")){
     if(image.fds[0]>=0)close(image.fds[0]);
     return false;
 }
 std::vector<EGLint> attributes={EGL_WIDTH,int(image.width),EGL_HEIGHT,int(image.height),
     EGL_LINUX_DRM_FOURCC_EXT,int(image.fourcc),EGL_DMA_BUF_PLANE0_FD_EXT,image.fds[0],
     EGL_DMA_BUF_PLANE0_OFFSET_EXT,int(image.offsets[0]),EGL_DMA_BUF_PLANE0_PITCH_EXT,int(image.strides[0])};
 if(std::strstr(extensions,"EGL_EXT_image_dma_buf_import_modifiers")&&(image.modifier||zeroCopy))
     attributes.insert(attributes.end(),{EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT,int(image.modifier),
         EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT,int(image.modifier>>32)});
 attributes.push_back(EGL_NONE);
 EGLImageKHR egl=create(c->format->display,EGL_NO_CONTEXT,EGL_LINUX_DMA_BUF_EXT,nullptr,attributes.data());
 if(image.fds[0]>=0)close(image.fds[0]);
 if(egl==EGL_NO_IMAGE_KHR)return false;
 GLuint texture=0,prior2d=video_bound(GL_TEXTURE_2D);
 for(GLenum e;(e=error())!=GL_NO_ERROR;)c->videoErrors.push_back(e);
 gen(1,&texture);bind(GL_TEXTURE_2D,texture);imageTarget(GL_TEXTURE_2D,egl);
 GLenum e=error();bind(GL_TEXTURE_2D,prior2d);
 if(e!=GL_NO_ERROR||!texture){
     if(texture)video_api<void(*)(GLsizei,const GLuint*)>("glDeleteTextures")(1,&texture);
     destroy(c->format->display,egl);return false;
 }
 stored.texture=texture;stored.image=egl;
 c->videoBridge->alias(client,texture,stored.width,stored.height,stored.format==GL_LUMINANCE,stored.format==GL_LUMINANCE_ALPHA,stored.surface);
 if(std::getenv("MINE_TRACE_CGL"))std::fprintf(stderr,"mine: CGL video plane %s\n",zeroCopy?"samples the exported decode image":"explicit GPU copy fallback");
 return true;
}
#endif
bool video_materialize(CGLContextObj c,GLuint client){
 auto i=c->video->images.find(client);if(i==c->video->images.end())return true;
 auto image=i->second;
 if(image.texture)return true;
#ifdef MINE_HAVE_CGL_VIDEO
 if(image.vk){
     if(video_gpu_materialize(c,client))return true;
     video_error(c);return false;
 }
#endif
 mine_decode_image cpu{};if(decode_surface_map(image.surface,&cpu)!=MINE_DECODE_OK){video_error(c);return false;}auto bind=video_api<void(*)(GLenum,GLuint)>("glBindTexture");GLuint prior=video_bound(GL_TEXTURE_RECTANGLE);bind(GL_TEXTURE_RECTANGLE,client);CGLError status=upload_2d(c,GL_TEXTURE_RECTANGLE,image.internal,image.width,image.height,image.format,image.type,cpu.planes[image.plane],cpu.strides[image.plane],image.plane?2:1);bind(GL_TEXTURE_RECTANGLE,prior);if(status){video_error(c);return false;}return true;
}
#include "cgl_video_hooks.inc"
bool video_materialize_all(CGLContextObj c){std::vector<GLuint> ids;for(auto &[id,image]:c->video->images)ids.push_back(id);for(auto id:ids)if(!video_materialize(c,id))return false;return true;}
void collect_cv_textures(CGLContextObj c) {
    auto &group = *c->video;
    if (!group.retiredCVTextures.load(std::memory_order_acquire)) return;
    auto remove = video_api<void (*)(GLsizei,const GLuint *)>("glDeleteTextures");
    if (!remove) return;
    std::lock_guard guard(group.mutex);
    auto *texture = group.retiredCVTextures.exchange(nullptr);
    while (texture) {
        auto *next = texture->next;
        if(group.sharedTextures.erase(texture->name))group.sharedTextureCount.fetch_sub(1,std::memory_order_release);
        video_erase(c, texture->name);
        remove(1, &texture->name);
        if(texture->framebufferView)remove(1,&texture->framebufferView);
        delete texture;
        texture = next;
    }
}

CGLError cv_texture_write(CGLContextObj owner, GLsizei width, GLsizei height, const void *data,
                          uint32_t stride, uintptr_t *token, GLuint *name) {
    if (!owner) return kCGLBadContext;
    if (!token || !name || !data) return kCGLBadAddress;
    *name = 0;
    auto active = current.context;
    if (!active || active->video != owner->video) return kCGLBadState;
    std::lock_guard contextGuard(active->mutex);
    CGLError status = set_current(active);
    if (status) return status;
    collect_cv_textures(active);
    std::lock_guard groupGuard(active->video->mutex);
    auto *texture = reinterpret_cast<CVGLTexture *>(*token);
    if (texture && texture->group != owner->video.get()) return kCGLBadMatch;
    auto gen = video_api<void (*)(GLsizei,GLuint *)>("glGenTextures");
    auto bind = video_api<void (*)(GLenum,GLuint)>("glBindTexture");
    auto param = video_api<void (*)(GLenum,GLenum,GLint)>("glTexParameteri");
    auto remove = video_api<void (*)(GLsizei,const GLuint *)>("glDeleteTextures");
    auto getError = video_api<GLenum (*)()>("glGetError");
    if (!gen || !bind || !param || !remove || !getError) return kCGLBadCodeModule;
    std::unique_ptr<CVGLTexture> fresh;
    if (!texture) {
        fresh.reset(new (std::nothrow) CVGLTexture{owner->video.get()});
        if (!fresh) return kCGLBadAlloc;
        texture = fresh.get();
    }
    for (GLenum error; (error = getError()) != GL_NO_ERROR;) active->videoErrors.push_back(error);
    if (fresh) gen(1, &texture->name);
    if (!texture->name) return kCGLBadAlloc;
    GLuint previous = video_bound(GL_TEXTURE_RECTANGLE);
    bind(GL_TEXTURE_RECTANGLE, texture->name);
    status = upload_2d(active, GL_TEXTURE_RECTANGLE, GL_RGBA8, width, height,
                       GL_BGRA, GL_UNSIGNED_BYTE, data, stride, 4);
    if (!status) {
        param(GL_TEXTURE_RECTANGLE, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        param(GL_TEXTURE_RECTANGLE, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        param(GL_TEXTURE_RECTANGLE, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        param(GL_TEXTURE_RECTANGLE, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        GLenum error = getError();
        if (error != GL_NO_ERROR) status = error == GL_OUT_OF_MEMORY ? kCGLBadAlloc : kCGLBadValue;
    }
    bind(GL_TEXTURE_RECTANGLE, previous);
    if (status) {
        if (fresh) remove(1, &texture->name);
        return status;
    }
    if (fresh) *token = reinterpret_cast<uintptr_t>(fresh.release());
    *name = texture->name;
    return kCGLNoError;
}

namespace shared_cv {
constexpr GLenum readFramebuffer=0x8ca8, drawFramebuffer=0x8ca9;
constexpr GLenum readBuffer=0x0c02, maxDrawBuffers=0x8824, drawBuffer0=0x8825;
constexpr GLenum textureObject=0x1702, readFramebufferBinding=0x8caa;
constexpr GLenum invalidFramebuffer=0x0506;
constexpr GLbitfield colorBit=0x4000;

bool extension(const char *list,const char *name) {
    if(!list)return false;
    size_t length=std::strlen(name);
    for(auto match=std::strstr(list,name);match;match=std::strstr(match+length,name))
        if((match==list||match[-1]==' ')&&(!match[length]||match[length]==' '))return true;
    return false;
}

bool hasBindings(CGLContextObj c) {
    return c&&c->video->sharedTextureCount.load(std::memory_order_acquire);
}

struct Import {
    CGLContextObj context;
    CVGLTexture &texture;
    EGLDisplay display=context->format->display;
    mine_gfx_dmabuf image{};
    bool lease=false;
    bool canWrite=false;
    PFNEGLCREATESYNCKHRPROC createSync=video_api<PFNEGLCREATESYNCKHRPROC>("eglCreateSyncKHR");
    PFNEGLDESTROYSYNCKHRPROC destroySync=video_api<PFNEGLDESTROYSYNCKHRPROC>("eglDestroySyncKHR");
    PFNEGLWAITSYNCKHRPROC waitSync=video_api<PFNEGLWAITSYNCKHRPROC>("eglWaitSyncKHR");
    PFNEGLDUPNATIVEFENCEFDANDROIDPROC fenceFd=video_api<PFNEGLDUPNATIVEFENCEFDANDROIDPROC>("eglDupNativeFenceFDANDROID");

    bool acquire(bool write=true,bool verify=false) {
        if(!createSync||!destroySync||!waitSync||!fenceFd)return false;
        image.struct_size=sizeof(image);
        char diagnostic[256];
        if(mine_gfx_command_export_dmabuf_write(texture.producer.get(),&image,diagnostic,sizeof(diagnostic))) {
            if(std::getenv("MINE_TRACE_CGL"))std::fprintf(stderr,"mine: CGL shared image lease: %s\n",diagnostic);
            return false;
        }
        lease=true;
        canWrite=write;
        if(image.plane_count!=1||image.offsets[0]>INT32_MAX||image.strides[0]>INT32_MAX)return false;
        if(!verify&&image.sync_fd>=0) {
            const EGLint attrs[]={EGL_SYNC_NATIVE_FENCE_FD_ANDROID,image.sync_fd,EGL_NONE};
            auto fence=createSync(display,EGL_SYNC_NATIVE_FENCE_ANDROID,attrs);
            if(fence==EGL_NO_SYNC_KHR)return false;
            image.sync_fd=-1; // EGL owns the imported descriptor.
            bool ok=waitSync(display,fence,0)==EGL_TRUE;
            destroySync(display,fence);
            if(!ok)return false;
        }
        if(texture.framebufferView)return true;
        auto create=video_api<PFNEGLCREATEIMAGEKHRPROC>("eglCreateImageKHR");
        auto destroy=video_api<PFNEGLDESTROYIMAGEKHRPROC>("eglDestroyImageKHR");
        auto attach=video_api<void(*)(GLenum,void*)>("glEGLImageTargetTexture2DOES");
        if(!create||!destroy||!attach)return false;
        const EGLint attrs[]={EGL_WIDTH,int(image.width),EGL_HEIGHT,int(image.height),
            EGL_LINUX_DRM_FOURCC_EXT,int(image.fourcc),EGL_DMA_BUF_PLANE0_FD_EXT,image.fds[0],
            EGL_DMA_BUF_PLANE0_OFFSET_EXT,int(image.offsets[0]),EGL_DMA_BUF_PLANE0_PITCH_EXT,int(image.strides[0]),
            EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT,int(image.modifier),
            EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT,int(image.modifier>>32),EGL_NONE};
        auto imported=create(display,EGL_NO_CONTEXT,EGL_LINUX_DMA_BUF_EXT,nullptr,attrs);
        if(imported==EGL_NO_IMAGE_KHR)return false;
        auto gen=video_api<void(*)(GLsizei,GLuint*)>("glGenTextures");
        auto remove=video_api<void(*)(GLsizei,const GLuint*)>("glDeleteTextures");
        auto bind=video_api<void(*)(GLenum,GLuint)>("glBindTexture");
        auto error=video_api<GLenum(*)()>("glGetError");
        GLuint previous=video_bound(GL_TEXTURE_2D);
        for(GLenum pending;(pending=error())!=GL_NO_ERROR;)context->videoErrors.push_back(pending);
        GLuint name=0;
        gen(1,&name);
        if(name){bind(GL_TEXTURE_2D,name);attach(GL_TEXTURE_2D,imported);bind(GL_TEXTURE_2D,previous);}
        destroy(display,imported);
        if(!name||error()!=GL_NO_ERROR) {
            if(name)remove(1,&name);
            return false;
        }
        texture.framebufferView=name;
        return true;
    }

    bool release(bool used,bool written) {
        if(!lease)return true;
        int fd=-1;
        if(used) {
            const EGLint attrs[]={EGL_NONE};
            auto fence=createSync(display,EGL_SYNC_NATIVE_FENCE_ANDROID,attrs);
            if(fence!=EGL_NO_SYNC_KHR) {
                video_api<void(*)()>("glFlush")();
                fd=fenceFd(display,fence);
                destroySync(display,fence);
            }
            if(fd<0) {
                video_api<void(*)()>("glFinish")();
                auto reset=video_api<GLenum(*)()>("glGetGraphicsResetStatus");
                if(reset&&reset()!=GL_NO_ERROR){lease=false;return false;}
            }
        }
        int status=written&&canWrite ? mine_gfx_command_release_dmabuf_write(texture.producer.get(),fd,nullptr,0) :
            mine_gfx_command_release_dmabuf(texture.producer.get(),fd,nullptr,0);
        if(status&&fd>=0)close(fd);
        lease=false;
        return !status;
    }

    ~Import() {
        release(false,false);
        if(image.struct_size&&image.plane_count) {
            for(int fd:image.fds)if(fd>=0)close(fd);
            if(image.sync_fd>=0)close(image.sync_fd);
        }
    }
};
}

CGLError cv_texture_import(CGLContextObj owner,uint64_t handle,uintptr_t *token,GLuint *name) {
    if(!owner||!handle||!token||!name)return kCGLBadValue;
    *name=0;
    auto active=current.context;
    if(!active||active->video!=owner->video)return kCGLBadState;
    std::lock_guard contextGuard(active->mutex);
    if(auto status=set_current(active))return status;
    const char *extensions=eglQueryString(active->format->display,EGL_EXTENSIONS);
    if(!shared_cv::extension(extensions,"EGL_EXT_image_dma_buf_import_modifiers")||
       !shared_cv::extension(extensions,"EGL_ANDROID_native_fence_sync")||
       !active->format->renderMajor)return kCGLBadMatch;
    mine_gfx_interop_info info{sizeof(info),0,0,0};
    auto producer=metal_surface_command(handle,&info);
    if(!producer||!info.external||info.render_major!=active->format->renderMajor||
       info.render_minor!=active->format->renderMinor)return kCGLBadMatch;
    std::lock_guard groupGuard(active->video->mutex);
    if(*token)return kCGLBadValue;
    for(const auto &[id,texture]:active->video->sharedTextures) {
        if(texture->producer!=producer)continue;
        ++texture->users;
        *token=reinterpret_cast<uintptr_t>(texture);
        *name=id;
        return kCGLNoError;
    }
    auto fresh=std::unique_ptr<CVGLTexture>(new (std::nothrow) CVGLTexture{active->video.get()});
    if(!fresh)return kCGLBadAlloc;
    auto *texture=fresh.get();
    texture->producer=std::move(producer);
    shared_cv::Import view{active,*texture};
    if(!view.acquire(true,true))return kCGLBadMatch;
    texture->width=view.image.width;
    texture->height=view.image.height;
    auto cleanup=[&]{
        auto remove=video_api<void(*)(GLsizei,const GLuint*)>("glDeleteTextures");
        if(texture->name)remove(1,&texture->name);
        if(texture->framebufferView)remove(1,&texture->framebufferView);
    };
    if(!view.release(false,false)){cleanup();return kCGLBadState;}
    video_api<void(*)(GLsizei,GLuint*)>("glGenTextures")(1,&texture->name);
    if(!texture->name){cleanup();return kCGLBadAlloc;}
    auto bind=video_api<void(*)(GLenum,GLuint)>("glBindTexture");
    auto param=video_api<void(*)(GLenum,GLenum,GLint)>("glTexParameteri");
    auto error=video_api<GLenum(*)()>("glGetError");
    for(GLenum pending;(pending=error())!=GL_NO_ERROR;)active->videoErrors.push_back(pending);
    const GLuint saved=video_bound(GL_TEXTURE_RECTANGLE);
    bind(GL_TEXTURE_RECTANGLE,texture->name);
    video_api<void(*)(GLenum,GLint,GLint,GLsizei,GLsizei,GLint,GLenum,GLenum,const void*)>("glTexImage2D")(
        GL_TEXTURE_RECTANGLE,0,GL_RGBA8,texture->width,texture->height,0,GL_BGRA,GL_UNSIGNED_BYTE,nullptr);
    param(GL_TEXTURE_RECTANGLE,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
    param(GL_TEXTURE_RECTANGLE,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
    param(GL_TEXTURE_RECTANGLE,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
    param(GL_TEXTURE_RECTANGLE,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
    bind(GL_TEXTURE_RECTANGLE,saved);
    if(GLenum status=error();status!=GL_NO_ERROR){cleanup();return status==GL_OUT_OF_MEMORY?kCGLBadAlloc:kCGLBadMatch;}
    try {active->video->sharedTextures.emplace(texture->name,texture);}
    catch (...) {cleanup();return kCGLBadAlloc;}
    active->video->sharedTextureCount.fetch_add(1,std::memory_order_release);
    *token=reinterpret_cast<uintptr_t>(fresh.release());
    *name=texture->name;
    return kCGLNoError;
}

namespace shared_cv {
CVGLTexture *attachment(CGLContextObj c,GLenum target,GLenum point) {
    if(point<GL_COLOR_ATTACHMENT0||point>=GL_COLOR_ATTACHMENT0+32)return nullptr;
    auto get=video_api<void(*)(GLenum,GLenum,GLenum,GLint*)>("glGetFramebufferAttachmentParameteriv");
    GLint type=0,name=0;
    get(target,point,GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE,&type);
    if(type!=textureObject)return nullptr;
    get(target,point,GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME,&name);
    auto i=c->video->sharedTextures.find(static_cast<GLuint>(name));
    return i==c->video->sharedTextures.end()?nullptr:i->second;
}
struct BoundImage {
    GLenum target,attachment;
    CVGLTexture *texture;
    Import view;
    bool attached=false;
    BoundImage(CGLContextObj c,GLenum t,GLenum a,CVGLTexture *value)
        :target(t),attachment(a),texture(value),view{c,*value} {}
    bool replace() {
        if(!view.acquire(target==drawFramebuffer))return false;
        video_api<void(*)(GLenum,GLenum,GLenum,GLuint,GLint)>("glFramebufferTexture2D")(
            target,attachment,GL_TEXTURE_2D,texture->framebufferView,0);
        attached=true;
        return true;
    }
    ~BoundImage() {
        if(attached)
            video_api<void(*)(GLenum,GLenum,GLenum,GLuint,GLint)>("glFramebufferTexture2D")(
                target,attachment,GL_TEXTURE_RECTANGLE,texture->name,0);
    }
};

void blit(GLint sx0,GLint sy0,GLint sx1,GLint sy1,GLint dx0,GLint dy0,GLint dx1,GLint dy1,
          GLbitfield mask,GLenum filter) {
    auto call=video_api<void(*)(GLint,GLint,GLint,GLint,GLint,GLint,GLint,GLint,GLbitfield,GLenum)>("glBlitFramebuffer");
    auto forward=[&]{call(sx0,sy0,sx1,sy1,dx0,dy0,dx1,dy1,mask,filter);};
    auto c=current.context;
    if(!(mask&colorBit)||!hasBindings(c)){
        forward();return;
    }
    std::lock_guard guard(c->video->mutex);
    if(c->video->sharedTextures.empty()){forward();return;}
    auto get=video_api<void(*)(GLenum,GLint*)>("glGetIntegerv");
    GLint read=0,draw=0;
    get(readFramebufferBinding,&read);get(GL_FRAMEBUFFER_BINDING,&draw);
    std::vector<std::unique_ptr<BoundImage>> bindings;
    if(read) {
        GLint point=0;get(readBuffer,&point);
        if(auto *texture=attachment(c,readFramebuffer,point))
            bindings.push_back(std::make_unique<BoundImage>(c,readFramebuffer,point,texture));
    }
    if(draw) {
        GLint count=0;get(maxDrawBuffers,&count);
        for(GLint i=0;i<count;++i) {
            GLint point=0;get(drawBuffer0+i,&point);
            if(auto *texture=attachment(c,drawFramebuffer,point))
                bindings.push_back(std::make_unique<BoundImage>(c,drawFramebuffer,point,texture));
        }
    }
    if(bindings.empty()){forward();return;}
    auto error=video_api<GLenum(*)()>("glGetError");
    for(GLenum pending;(pending=error())!=GL_NO_ERROR;)c->videoErrors.push_back(pending);
    for(size_t i=0;i<bindings.size();++i) {
        auto &binding=bindings[i];
        if(!binding->replace()) {
            // Another attached name can alias the same underlying allocation.
            // Such simultaneous read/write is an FBO feedback hazard.
            c->videoErrors.push_back(invalidFramebuffer);return;
        }
    }
    forward();
    const GLenum result=error();
    if(result!=GL_NO_ERROR)c->videoErrors.push_back(result);
    for(auto &binding:bindings) {
        const bool written=result==GL_NO_ERROR&&binding->target==drawFramebuffer&&
            sx0!=sx1&&sy0!=sy1&&dx0!=dx1&&dy0!=dy1;
        if(!binding->view.release(result==GL_NO_ERROR,written))
            c->videoErrors.push_back(invalidFramebuffer);
        else if(written&&std::getenv("MINE_TRACE_CGL"))
            std::fprintf(stderr,"mine: CGL wrote shared IOSurface %ux%u DRM=%u:%u CPU-pixel-copy=0\n",
                binding->texture->width,binding->texture->height,c->format->renderMajor,c->format->renderMinor);
    }
}

// The actual attachment is substituted only while GL has an active fence.
// These commands cover direct rendering and CPU reads of the same rectangle
// without changing the application's framebuffer or texture names.
template<class Call>
void withFramebuffer(CGLContextObj c,GLenum target,bool written,Call &&call) {
    if(!hasBindings(c)){call();return;}
    std::lock_guard guard(c->video->mutex);
    if(c->video->sharedTextures.empty()){call();return;}
    auto get=video_api<void(*)(GLenum,GLint*)>("glGetIntegerv");
    GLint fbo=0;
    get(target==readFramebuffer?readFramebufferBinding:GL_FRAMEBUFFER_BINDING,&fbo);
    if(!fbo){call();return;}
    GLint count=1;
    if(target==drawFramebuffer)get(maxDrawBuffers,&count);
    std::vector<std::unique_ptr<BoundImage>> bindings;
    for(GLint i=0;i<count;++i) {
        GLint point=0;
        get(target==readFramebuffer?readBuffer:drawBuffer0+i,&point);
        if(auto *texture=attachment(c,target,point))
            bindings.push_back(std::make_unique<BoundImage>(c,target,point,texture));
    }
    if(bindings.empty()){call();return;}
    auto error=video_api<GLenum(*)()>("glGetError");
    for(GLenum pending;(pending=error())!=GL_NO_ERROR;)c->videoErrors.push_back(pending);
    for(auto &binding:bindings)
        if(!binding->replace()){c->videoErrors.push_back(invalidFramebuffer);return;}
    call();
    const GLenum result=error();
    if(result!=GL_NO_ERROR)c->videoErrors.push_back(result);
    for(auto &binding:bindings)
        if(!binding->view.release(result==GL_NO_ERROR,result==GL_NO_ERROR&&written))
            c->videoErrors.push_back(invalidFramebuffer);
}
void clear(GLbitfield mask) {
    auto call=[&]{video_api<void(*)(GLbitfield)>("glClear")(mask);};
    if(mask&colorBit)withFramebuffer(current.context,drawFramebuffer,true,call);
    else call();
}
void readPixels(GLint x,GLint y,GLsizei width,GLsizei height,GLenum format,GLenum type,void *output) {
    auto call=[&]{video_api<void(*)(GLint,GLint,GLsizei,GLsizei,GLenum,GLenum,void*)>("glReadPixels")(
        x,y,width,height,format,type,output);};
    withFramebuffer(current.context,readFramebuffer,false,call);
}
#ifdef MINE_HAVE_CGL_VIDEO
void clearWithVideo(GLbitfield mask) {
    if(hasBindings(current.context))clear(mask);
    else vk_gl_clear(mask);
}
#endif
}

void cv_texture_release(CGLContextObj owner, uintptr_t token) {
    auto *texture = reinterpret_cast<CVGLTexture *>(token);
    if (!owner || !texture || texture->group != owner->video.get()) return;
    auto &group = *owner->video;
    {
        std::lock_guard guard(group.mutex);
        if(texture->producer&&--texture->users)return;
        if(group.sharedTextures.erase(texture->name))group.sharedTextureCount.fetch_sub(1,std::memory_order_release);
        texture->next = group.retiredCVTextures.load(std::memory_order_relaxed);
        group.retiredCVTextures.store(texture, std::memory_order_release);
    }
    auto active = current.context;
    if (active && active->video.get() == &group && eglGetCurrentContext() == active->context)
        collect_cv_textures(active);
}

void video_destroy(CGLContextObj c){
 if(!c->video)return;EGLDisplay oldDisplay=eglGetCurrentDisplay();EGLContext oldContext=eglGetCurrentContext();EGLSurface oldDraw=eglGetCurrentSurface(EGL_DRAW),oldRead=eglGetCurrentSurface(EGL_READ);EGLenum oldAPI=eglQueryAPI();bool ready=eglBindAPI(EGL_OPENGL_API)&&eglMakeCurrent(c->format->display,c->surface,c->surface,c->context);
 if(ready)collect_cv_textures(c);
#ifdef MINE_HAVE_CGL_VIDEO
 if(c->vkRenderer)c->vkRenderer->releaseImports();
#endif
 {std::lock_guard guard(c->video->mutex);if(!ready)c->videoBridge->abandon();c->videoBridge.reset();auto &contexts=c->video->contexts;contexts.erase(std::remove(contexts.begin(),contexts.end(),c),contexts.end());if(contexts.empty()){if(ready){std::vector<GLuint>ids;for(auto &[id,image]:c->video->images)ids.push_back(id);for(auto id:ids)video_erase(c,id);}else{for(auto &[id,image]:c->video->images)if(image.image!=EGL_NO_IMAGE_KHR)video_api<PFNEGLDESTROYIMAGEKHRPROC>("eglDestroyImageKHR")(c->format->display,image.image);c->video->images.clear();}}}
 if(ready){if(oldContext!=EGL_NO_CONTEXT&&oldContext!=c->context)eglMakeCurrent(oldDisplay,oldDraw,oldRead,oldContext);else eglMakeCurrent(c->format->display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);}eglBindAPI(oldAPI);
 if(std::getenv("MINE_TRACE_CGL"))video_trace(c,"destroy");
}
int video_stats(CGLContextObj c,mine_cgl_video_counters *out){
 if(!c||!out||out->size!=sizeof(*out))return -1;std::lock_guard guard(c->video->mutex);*out={sizeof(*out),0,c->videoImports,c->videoDraws,c->videoFallbackDraws,c->videoCPUUploads,rect_pending_reads(),rect_unsafe_reads(),c->video->generation,c->video->images.size()};return 0;
}
void video_trace(CGLContextObj c,const char *point){
 std::lock_guard guard(c->video->mutex);uint64_t received=0,downloads=0,exports=0,syncs=0,live=0;decode_transfer_statistics(&received,&downloads,&exports,&syncs,&live);
 std::fprintf(stderr,"mine: CGL video point=%s swaps=%llu imports=%llu gpu_draws=%llu fallback_draws=%llu cpu_uploads=%llu decoded=%llu cpu_maps=%llu cpu_downloads=%llu exports=%llu VA_syncs=%llu live_frames=%llu pending_reads=%llu unsafe_reads=%llu generation=%llu live_bindings=%zu sources=",point,(unsigned long long)c->swaps,(unsigned long long)c->videoImports,(unsigned long long)c->videoDraws,(unsigned long long)c->videoFallbackDraws,(unsigned long long)c->videoCPUUploads,(unsigned long long)received,(unsigned long long)decode_cpu_maps(),(unsigned long long)downloads,(unsigned long long)exports,(unsigned long long)syncs,(unsigned long long)live,(unsigned long long)rect_pending_reads(),(unsigned long long)rect_unsafe_reads(),(unsigned long long)c->video->generation,c->video->images.size());for(auto &[id,image]:c->video->images)std::fprintf(stderr,"%u:%llu:%u,",id,(unsigned long long)image.surface->serial,image.plane);std::fprintf(stderr,"\n");
}
int video_import(CGLContextObj c,GLenum target,GLenum internal,GLsizei width,GLsizei height,GLenum format,GLenum type,uintptr_t frame,uint32_t plane){
 if(!c)return -kCGLBadContext;if(width<=0||height<=0||plane>1||type!=GL_UNSIGNED_BYTE)return 0;if(target!=GL_TEXTURE_RECTANGLE||format!=(plane?GL_RG:GL_RED)&&format!=(plane?GL_LUMINANCE_ALPHA:GL_LUMINANCE)||internal!=format)return 0;const char *enabled=std::getenv("MINE_VIDEO_DIRECT");if(enabled&&!std::strcmp(enabled,"0"))return 0;
 std::lock_guard guard(c->mutex);if(current.context!=c||c->videoFailed||rect_unsafe_reads())return -kCGLBadState;CGLError status=set_current(c);if(status)return -int(status);std::lock_guard groupGuard(c->video->mutex);if(c->video->shared)return 0;GLuint client=video_bound(target);if(!client)return 0;const char *extensions=eglQueryString(c->format->display,EGL_EXTENSIONS);if(!extensions||!std::strstr(extensions,"EGL_EXT_image_dma_buf_import")||!std::strstr(extensions,"EGL_ANDROID_native_fence_sync"))return 0;
 // A CV client can bind the same retained plane on successive redraws.
 // Reuse only the identical immutable view. CPU writers invalidate the lease.
 auto previous = c->video->images.find(client);
 if (previous != c->video->images.end()) {
     const VideoImage &image = previous->second;
     if (image.surface->serial == frame && image.plane == plane &&
         image.width == width && image.height == height && image.internal == internal &&
         image.format == format && image.type == type &&
         decode_surface_status(image.surface) == MINE_DECODE_OK) {
         c->video->generation = frame;
         return 1;
     }
 }
#ifdef MINE_HAVE_CGL_VIDEO
 std::shared_ptr<DecodeSurface> vulkanDma;
 bool distinctExport=decode_vulkan_dmabuf(frame,vulkanDma)==MINE_DECODE_OK;
#endif
 std::shared_ptr<DecodeSurface> surface;
#ifdef MINE_HAVE_CGL_VIDEO
 if(distinctExport)surface=vulkanDma;
#endif
 int decoded=surface?MINE_DECODE_OK:decode_surface(frame,surface);
#ifdef MINE_HAVE_CGL_VIDEO
 if(decoded==MINE_DECODE_UNAVAILABLE){int blit=video_import_vulkan_blit(c,client,internal,width,height,format,type,frame,plane);if(blit)return blit;}
#endif
 if(decoded==MINE_DECODE_UNAVAILABLE)return 0;if(decoded){video_error(c);return -kCGLBadState;}auto &descriptor=surface->descriptor;if(plane>=descriptor.num_layers)return -kCGLBadValue;auto &layer=descriptor.layers[plane];if(layer.num_planes!=1||layer.object_index[0]>=descriptor.num_objects){
#ifdef MINE_HAVE_CGL_VIDEO
  if(distinctExport){int blit=video_import_vulkan_blit(c,client,internal,width,height,format,type,frame,plane);if(blit)return blit;}
#endif
  return 0;}auto &object=descriptor.objects[layer.object_index[0]];if(object.drm_format_modifier&&!std::strstr(extensions,"EGL_EXT_image_dma_buf_import_modifiers")){
#ifdef MINE_HAVE_CGL_VIDEO
  if(distinctExport){int blit=video_import_vulkan_blit(c,client,internal,width,height,format,type,frame,plane);if(blit)return blit;}
#endif
  return 0;}
 if((uint32_t)width>(surface->width+(plane?1:0))/(plane?2:1)||(uint32_t)height>(surface->height+(plane?1:0))/(plane?2:1))return -kCGLBadValue;
 std::vector<EGLint> attributes={EGL_WIDTH,width,EGL_HEIGHT,height,EGL_LINUX_DRM_FOURCC_EXT,(EGLint)layer.drm_format,EGL_DMA_BUF_PLANE0_FD_EXT,object.fd,EGL_DMA_BUF_PLANE0_OFFSET_EXT,(EGLint)layer.offset[0],EGL_DMA_BUF_PLANE0_PITCH_EXT,(EGLint)layer.pitch[0]};if(std::strstr(extensions,"EGL_EXT_image_dma_buf_import_modifiers"))attributes.insert(attributes.end(),{EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT,(EGLint)object.drm_format_modifier,EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT,(EGLint)(object.drm_format_modifier>>32)});attributes.push_back(EGL_NONE);
 if(surface->acquireSyncFd>=0 && !video_attach_read_fence(object.fd,surface->acquireSyncFd)){
#ifdef MINE_HAVE_CGL_VIDEO
  if(distinctExport){int blit=video_import_vulkan_blit(c,client,internal,width,height,format,type,frame,plane);if(blit)return blit;}
#endif
  return 0;}
 auto create=video_api<PFNEGLCREATEIMAGEKHRPROC>("eglCreateImageKHR");auto destroy=video_api<PFNEGLDESTROYIMAGEKHRPROC>("eglDestroyImageKHR");auto imageTarget=video_api<void(*)(GLenum,void*)>("glEGLImageTargetTexture2DOES");auto gen=video_api<void(*)(GLsizei,GLuint*)>("glGenTextures");auto bind=video_api<void(*)(GLenum,GLuint)>("glBindTexture");auto error=video_api<GLenum(*)()>("glGetError");if(!create||!destroy||!imageTarget||!gen||!bind||!error){
#ifdef MINE_HAVE_CGL_VIDEO
  if(distinctExport){int blit=video_import_vulkan_blit(c,client,internal,width,height,format,type,frame,plane);if(blit)return blit;}
#endif
  return 0;}
 EGLImageKHR image=create(c->format->display,EGL_NO_CONTEXT,EGL_LINUX_DMA_BUF_EXT,nullptr,attributes.data());if(image==EGL_NO_IMAGE_KHR){
#ifdef MINE_HAVE_CGL_VIDEO
  if(distinctExport){int blit=video_import_vulkan_blit(c,client,internal,width,height,format,type,frame,plane);if(blit)return blit;}
#endif
  video_error(c);return -kCGLBadValue;}GLuint texture=0,prior=video_bound(GL_TEXTURE_2D);for(GLenum e;(e=error())!=GL_NO_ERROR;)c->videoErrors.push_back(e);gen(1,&texture);bind(GL_TEXTURE_2D,texture);imageTarget(GL_TEXTURE_2D,image);GLenum e=error();bind(GL_TEXTURE_2D,prior);if(e!=GL_NO_ERROR){video_api<void(*)(GLsizei,const GLuint*)>("glDeleteTextures")(1,&texture);destroy(c->format->display,image);
#ifdef MINE_HAVE_CGL_VIDEO
  if(distinctExport){int blit=video_import_vulkan_blit(c,client,internal,width,height,format,type,frame,plane);if(blit)return blit;}
#endif
  video_error(c);return -kCGLBadValue;}
 video_erase(c,client);c->video->generation=surface->serial;c->video->images.emplace(client,VideoImage{client,texture,image,internal,format,type,width,height,plane,surface});c->videoBridge->alias(client,texture,width,height,format==GL_LUMINANCE,format==GL_LUMINANCE_ALPHA,surface);c->videoImports++;return 1;
}
void video_gl_link_program(GLuint program){video_api<void(*)(GLuint)>("glLinkProgram")(program);auto c=current.context;if(!c)return;std::lock_guard guard(c->video->mutex);c->videoBridge->linked(program);
#ifdef MINE_HAVE_CGL_VIDEO
 if(c->vkRenderer)c->vkRenderer->invalidateProgram(program);
#endif
 if(std::getenv("MINE_TRACE_CGL_FALLBACK"))std::fprintf(stderr,"mine: CGL program=%u eligibility=%s\n",program,c->videoBridge->reason().empty()?"eligible":c->videoBridge->reason().c_str());}
void video_gl_delete_program(GLuint program){auto c=current.context;if(c){std::lock_guard guard(c->video->mutex);for(auto context:c->video->contexts){context->videoBridge->programDeleted(program);
#ifdef MINE_HAVE_CGL_VIDEO
 if(context->vkRenderer)context->vkRenderer->invalidateProgram(program);
#endif
 }}video_api<void(*)(GLuint)>("glDeleteProgram")(program);}
void forget_cv_texture(CGLContextObj c,GLuint name) {
 auto &group=*c->video;
 auto i=group.sharedTextures.find(name);
 if(i==group.sharedTextures.end())return;
 i->second->name=0;group.sharedTextures.erase(i);
 group.sharedTextureCount.fetch_sub(1,std::memory_order_release);
}
void video_gl_delete_textures(GLsizei count,const GLuint *textures){auto c=current.context;if(c&&count>0&&textures){std::lock_guard guard(c->video->mutex);for(int n=0;n<count;n++){
 forget_cv_texture(c,textures[n]);
 video_erase(c,textures[n]);
 }}video_api<void(*)(GLsizei,const GLuint*)>("glDeleteTextures")(count,textures);if(c&&c->videoImports&&std::getenv("MINE_TRACE_CGL"))video_trace(c,"delete");}
void video_gl_tex_image(GLenum target,GLint level,GLint internal,GLsizei width,GLsizei height,GLint border,GLenum format,GLenum type,const void *data){auto c=current.context;if(c&&target==GL_TEXTURE_RECTANGLE){std::lock_guard guard(c->video->mutex);video_erase(c,video_bound(target));}video_api<void(*)(GLenum,GLint,GLint,GLsizei,GLsizei,GLint,GLenum,GLenum,const void*)>("glTexImage2D")(target,level,internal,width,height,border,format,type,data);}
void video_gl_tex_sub_image(GLenum target,GLint level,GLint x,GLint y,GLsizei width,GLsizei height,GLenum format,GLenum type,const void *data){auto c=current.context;if(c&&target==GL_TEXTURE_RECTANGLE){std::lock_guard guard(c->video->mutex);if(!video_materialize(c,video_bound(target)))return;}video_api<void(*)(GLenum,GLint,GLint,GLint,GLsizei,GLsizei,GLenum,GLenum,const void*)>("glTexSubImage2D")(target,level,x,y,width,height,format,type,data);}
void video_gl_framebuffer_texture(GLenum target,GLenum attachment,GLenum textureTarget,GLuint texture,GLint level){auto c=current.context;if(c&&textureTarget==GL_TEXTURE_RECTANGLE){std::lock_guard guard(c->video->mutex);if(!video_materialize(c,texture))return;}video_api<void(*)(GLenum,GLenum,GLenum,GLuint,GLint)>("glFramebufferTexture2D")(target,attachment,textureTarget,texture,level);}
void video_gl_tex_level(GLenum target, GLint level, GLenum name, GLint *value) {
    auto c = current.context;
    if (c && target == GL_TEXTURE_RECTANGLE) {
        std::lock_guard guard(c->video->mutex);
        GLuint client = video_bound(target);
        auto binding = c->video->images.find(client);
        if (level == 0 && value && binding != c->video->images.end() &&
            decode_surface_status(binding->second.surface) == MINE_DECODE_OK) {
            // Geometry and the guest's requested internal format belong to
            // the logical rectangle, even when the driver samples a 2D alias.
            const VideoImage &image = binding->second;
            switch (name) {
            case GL_TEXTURE_WIDTH: *value = image.width; return;
            case GL_TEXTURE_HEIGHT: *value = image.height; return;
            case GL_TEXTURE_INTERNAL_FORMAT: *value = static_cast<GLint>(image.internal); return;
            }
        }
        if (!video_materialize(c,client)) return;
    }
    video_api<void(*)(GLenum,GLint,GLenum,GLint*)>("glGetTexLevelParameteriv")(target,level,name,value);
}
void video_gl_get_tex_image(GLenum target, GLint level, GLenum format, GLenum type, void *pixels) {
    auto read = video_api<void(*)(GLenum,GLint,GLenum,GLenum,void*)>("glGetTexImage");
    auto c = current.context;
    if (!c || target != GL_TEXTURE_RECTANGLE || level != 0) {
        read(target, level, format, type, pixels);
        return;
    }
    std::lock_guard guard(c->video->mutex);
    GLuint client = video_bound(target);
    auto found = c->video->sharedTextures.find(client);
    if (found == c->video->sharedTextures.end()) {
        if (video_materialize(c, client)) read(target, level, format, type, pixels);
        return;
    }
    auto *texture = found->second;
    if (!texture->producer) { read(target, level, format, type, pixels); return; }
    shared_cv::Import view{c, *texture};
    if (!view.acquire(false)) { video_error(c); return; }
    auto bind = video_api<void(*)(GLenum,GLuint)>("glBindTexture");
    GLuint saved = video_bound(GL_TEXTURE_2D);
    bind(GL_TEXTURE_2D, texture->framebufferView);
    read(GL_TEXTURE_2D, level, format, type, pixels);
    bind(GL_TEXTURE_2D, saved);
    if (!view.release(true, false)) video_error(c);
}
GLenum video_gl_error(){auto c=current.context;if(c){std::lock_guard guard(c->video->mutex);if(!c->videoErrors.empty()){auto value=c->videoErrors.front();c->videoErrors.pop_front();return value;}}return video_api<GLenum(*)()>("glGetError")();}
bool video_ready(CGLContextObj c){bool dirty=false;for(auto &[id,image]:c->video->images){int status=decode_surface_status(image.surface);if(status==MINE_DECODE_UNAVAILABLE)dirty=true;else if(status){video_error(c);return false;}}return !dirty||video_materialize_all(c);}
bool video_fallback(CGLContextObj c){
 std::vector<GLuint> ids;if(c->videoBridge->fallbackUsageKnown()){for(auto id:c->videoBridge->fallbackTextures())if(c->video->images.count(id))ids.push_back(id);}else for(auto &[id,image]:c->video->images)ids.push_back(id);
 if(ids.empty())return true;c->videoFallbackDraws++;if(std::getenv("MINE_TRACE_CGL_FALLBACK"))std::fprintf(stderr,"mine: CGL fallback reason=%s generation=%llu\n",c->videoBridge->reason().c_str(),(unsigned long long)c->video->generation);for(auto id:ids)if(!video_materialize(c,id))return false;return true;
}
void video_gl_draw_arrays(GLenum mode,GLint first,GLsizei count){auto c=current.context;if(c){std::lock_guard guard(c->video->mutex);if(c->videoFailed){video_error(c);return;}if(!video_ready(c))return;
#ifdef MINE_HAVE_CGL_VIDEO
 if(cgl_vk_draw(c,mode,first,count,0,nullptr))return;
#endif
 auto result=c->videoBridge->drawArrays(mode,first,count);if(result==RectDrawResult::Drawn){c->videoDraws++;return;}if(result==RectDrawResult::Failed){video_error(c);return;}if(result!=RectDrawResult::Unaffected&&!video_fallback(c))return;}shared_cv::withFramebuffer(c,shared_cv::drawFramebuffer,count>0,[&]{video_api<void(*)(GLenum,GLint,GLsizei)>("glDrawArrays")(mode,first,count);});}
void video_gl_draw_elements(GLenum mode,GLsizei count,GLenum type,const void *indices){auto c=current.context;if(c){std::lock_guard guard(c->video->mutex);if(c->videoFailed){video_error(c);return;}if(!video_ready(c))return;
#ifdef MINE_HAVE_CGL_VIDEO
 if(cgl_vk_draw(c,mode,0,count,type,indices))return;
#endif
 auto result=c->videoBridge->drawElements(mode,count,type,indices);if(result==RectDrawResult::Drawn){c->videoDraws++;return;}if(result==RectDrawResult::Failed){video_error(c);return;}if(result!=RectDrawResult::Unaffected&&!video_fallback(c))return;}shared_cv::withFramebuffer(c,shared_cv::drawFramebuffer,count>0,[&]{video_api<void(*)(GLenum,GLsizei,GLenum,const void*)>("glDrawElements")(mode,count,type,indices);});}
void *video_proc(const char *name){
#define VIDEO_ENTRY(n,f) if(!std::strcmp(name,#n))return reinterpret_cast<void*>(&f)
#ifdef MINE_HAVE_CGL_VIDEO
 if(cgl_video_requested()){
     VIDEO_ENTRY(glClear,shared_cv::clearWithVideo);VIDEO_ENTRY(glBufferData,vk_gl_buffer_data);VIDEO_ENTRY(glBufferSubData,vk_gl_buffer_subdata);
     VIDEO_ENTRY(glBufferStorage,vk_gl_buffer_storage);VIDEO_ENTRY(glDeleteBuffers,vk_gl_delete_buffers);VIDEO_ENTRY(glMapBufferRange,vk_gl_map_buffer);
 }
#endif
 VIDEO_ENTRY(glLinkProgram,video_gl_link_program);VIDEO_ENTRY(glDeleteProgram,video_gl_delete_program);VIDEO_ENTRY(glDeleteTextures,video_gl_delete_textures);VIDEO_ENTRY(glTexImage2D,video_gl_tex_image);VIDEO_ENTRY(glTexSubImage2D,video_gl_tex_sub_image);VIDEO_ENTRY(glFramebufferTexture2D,video_gl_framebuffer_texture);VIDEO_ENTRY(glGetTexLevelParameteriv,video_gl_tex_level);VIDEO_ENTRY(glGetTexImage,video_gl_get_tex_image);VIDEO_ENTRY(glGetError,video_gl_error);VIDEO_ENTRY(glDrawArrays,video_gl_draw_arrays);VIDEO_ENTRY(glDrawElements,video_gl_draw_elements);
 VIDEO_ENTRY(glBlitFramebuffer,shared_cv::blit);VIDEO_ENTRY(glClear,shared_cv::clear);VIDEO_ENTRY(glReadPixels,shared_cv::readPixels);
#undef VIDEO_ENTRY
 return nullptr;
}
