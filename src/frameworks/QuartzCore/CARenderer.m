/* SPDX-License-Identifier: MIT */
#import <QuartzCore/CARenderer.h>
#import <Metal/Metal.h>
#import <OpenGL/OpenGL.h>
#include <math.h>
#include <string.h>

NSString *const kCARendererColorSpace=@"colorSpace";
NSString *const kCARendererMetalCommandQueue=@"metalCommandQueue";

@interface CALayer (MineRenderer)
- (void)mineDisplayTree;
- (CALayer *)minePresentationAtTime:(CFTimeInterval)time;
- (CFTimeInterval)mineNextFrameTime:(CFTimeInterval)time;
@end

enum {
    TextureBinding2D=0x8069, ActiveTexture=0x84e0, CurrentProgram=0x8b8d,
    VertexArrayBinding=0x85b5, Blend=0x0be2, DepthTest=0x0b71, StencilTest=0x0b90,
    CullFace=0x0b44, BlendSrcRGB=0x80c9, BlendDstRGB=0x80c8, BlendSrcAlpha=0x80cb,
    BlendDstAlpha=0x80ca, BlendEquationRGB=0x8009, BlendEquationAlpha=0x883d,
    FuncAdd=0x8006, OneMinusSrcAlpha=0x0303
};

typedef struct {
    GLuint program,vao,texture;
    GLsizei width,height;
} GLResources;

static GLuint shader(GLenum type,const char *source) {
    GLuint object=glCreateShader(type);
    if (!object) return 0;
    glShaderSource(object,1,&source,NULL);
    glCompileShader(object);
    GLint okay=0;
    glGetShaderiv(object,GL_COMPILE_STATUS,&okay);
    if (!okay) { glDeleteShader(object); return 0; }
    return object;
}

static BOOL createGLResources(GLResources *r) {
    const char *vertex="#version 130\nout vec2 uv; void main(){"
        "vec2 p=vec2(float(gl_VertexID&1),float(gl_VertexID>>1));"
        "uv=vec2(p.x,1.0-p.y); gl_Position=vec4(2.0*p-1.0,0,1);}";
    const char *fragment="#version 130\nuniform sampler2D image; in vec2 uv; out vec4 color;"
        "void main(){color=texture(image,uv);}";
    GLuint vs=shader(GL_VERTEX_SHADER,vertex),fs=shader(GL_FRAGMENT_SHADER,fragment);
    GLuint program=vs&&fs?glCreateProgram():0;
    GLint okay=0;
    if (program) {
        glAttachShader(program,vs); glAttachShader(program,fs);
        glLinkProgram(program); glGetProgramiv(program,GL_LINK_STATUS,&okay);
    }
    if (vs) glDeleteShader(vs);
    if (fs) glDeleteShader(fs);
    if (!okay) { if (program) glDeleteProgram(program); return NO; }
    glGenTextures(1,&r->texture);
    glGenVertexArrays(1,&r->vao);
    if (!r->texture || !r->vao) {
        if (r->texture) glDeleteTextures(1,&r->texture);
        if (r->vao) glDeleteVertexArrays(1,&r->vao);
        glDeleteProgram(program);
        *r=(GLResources){0};
        return NO;
    }
    r->program=program;
    return YES;
}

static void drawGL(GLResources *r,CGRect damage,CGContextRef bitmap) {
    if (!r->program && !createGLResources(r)) return;
    GLint active=0,texture=0,vao=0,program=0,viewport[4]={0},unpack[5]={0},blend[6]={0};
    glGetIntegerv(ActiveTexture,&active);
    glActiveTexture(GL_TEXTURE0);
    glGetIntegerv(TextureBinding2D,&texture);
    glGetIntegerv(VertexArrayBinding,&vao);
    glGetIntegerv(CurrentProgram,&program);
    glGetIntegerv(GL_VIEWPORT,viewport);
    const GLenum pixelStore[]={GL_UNPACK_ALIGNMENT,GL_UNPACK_ROW_LENGTH,GL_UNPACK_SKIP_ROWS,GL_UNPACK_SKIP_PIXELS};
    for (unsigned i=0;i<4;++i) glGetIntegerv(pixelStore[i],&unpack[i]);
    glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING,&unpack[4]);
    const GLenum blendStates[]={BlendSrcRGB,BlendDstRGB,BlendSrcAlpha,BlendDstAlpha,BlendEquationRGB,BlendEquationAlpha};
    for (unsigned i=0;i<6;++i) glGetIntegerv(blendStates[i],&blend[i]);
    const GLenum disabled[]={DepthTest,StencilTest,CullFace};
    GLboolean enabled[3],oldBlend=glIsEnabled(Blend);
    for (unsigned i=0;i<3;++i) { enabled[i]=glIsEnabled(disabled[i]); if (enabled[i]) glDisable(disabled[i]); }

    GLsizei width=(GLsizei)CGBitmapContextGetWidth(bitmap),height=(GLsizei)CGBitmapContextGetHeight(bitmap);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER,0);
    for (unsigned i=0;i<4;++i) glPixelStorei(pixelStore[i],i==0?4:0);
    glBindTexture(GL_TEXTURE_2D,r->texture);
    if (width!=r->width || height!=r->height) {
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
        glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA8,width,height,0,GL_BGRA,GL_UNSIGNED_BYTE,CGBitmapContextGetData(bitmap));
        r->width=width; r->height=height;
    } else {
        glTexSubImage2D(GL_TEXTURE_2D,0,0,0,width,height,GL_BGRA,GL_UNSIGNED_BYTE,CGBitmapContextGetData(bitmap));
    }
    glViewport((GLint)damage.origin.x,(GLint)damage.origin.y,width,height);
    glUseProgram(r->program); glUniform1i(glGetUniformLocation(r->program,"image"),0);
    glBindVertexArray(r->vao);
    glEnable(Blend); glBlendEquation(FuncAdd); glBlendFunc(1,OneMinusSrcAlpha);
    glDrawArrays(GL_TRIANGLE_STRIP,0,4);

    glBlendFuncSeparate(blend[0],blend[1],blend[2],blend[3]);
    glBlendEquationSeparate(blend[4],blend[5]);
    if (!oldBlend) glDisable(Blend);
    for (unsigned i=0;i<3;++i) if (enabled[i]) glEnable(disabled[i]);
    glBindVertexArray(vao); glUseProgram(program);
    glViewport(viewport[0],viewport[1],viewport[2],viewport[3]);
    glBindTexture(GL_TEXTURE_2D,texture); glActiveTexture(active);
    for (unsigned i=0;i<4;++i) glPixelStorei(pixelStore[i],unpack[i]);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER,unpack[4]);
}

static BOOL validRect(CGRect rect) {
    return isfinite(rect.origin.x) && isfinite(rect.origin.y) && isfinite(rect.size.width) &&
        isfinite(rect.size.height) && rect.size.width>0 && rect.size.height>0;
}

@implementation CARenderer {
    CALayer *_layer,*_snapshot;
    CGRect _bounds,_damage;
    CFTimeInterval _nextFrame;
    CGColorSpaceRef _space;
    CGLContextObj _gl;
    GLResources _glResources;
    MTLTexture *_destination;
    id<MTLCommandQueue> _queue;
    BOOL _suppliedQueue,_inFrame,_needsRender;
}
@synthesize layer=_layer,bounds=_bounds;

- (instancetype)init {
    if ((self=[super init])) { _damage=CGRectNull; _nextFrame=INFINITY; }
    return self;
}
- (BOOL)mineReadOptions:(NSDictionary *)options {
    if (options && ![options isKindOfClass:NSDictionary.class]) return NO;
    id space=options[kCARendererColorSpace];
    if (space && CFGetTypeID((CFTypeRef)space)!=CGColorSpaceGetTypeID()) return NO;
    _space=space?CGColorSpaceRetain((CGColorSpaceRef)space):CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    return _space!=NULL;
}
+ (instancetype)rendererWithCGLContext:(void *)context options:(NSDictionary *)options {
    if (!context) return nil;
    CARenderer *renderer=[[self alloc] init];
    if (![renderer mineReadOptions:options]) { [renderer release]; return nil; }
    renderer->_gl=CGLRetainContext(context);
    if (!renderer->_gl) { [renderer release]; return nil; }
    return [renderer autorelease];
}
+ (instancetype)rendererWithMTLTexture:(MTLTexture *)texture options:(NSDictionary *)options {
    if (![texture isKindOfClass:MTLTexture.class] || texture.textureType!=MTLTextureType2D) return nil;
    CARenderer *renderer=[[self alloc] init];
    if (![renderer mineReadOptions:options]) { [renderer release]; return nil; }
    id<MTLCommandQueue> queue=options[kCARendererMetalCommandQueue];
    if (queue && (![queue respondsToSelector:@selector(commandBuffer)] || queue.device!=texture.device)) {
        [renderer release]; return nil;
    }
    renderer->_suppliedQueue=queue!=nil;
    renderer->_queue=queue?[queue retain]:[texture.device newCommandQueue];
    if (!renderer->_queue) { [renderer release]; return nil; }
    renderer.bounds=CGRectMake(0,0,texture.width,texture.height);
    [renderer setDestination:texture];
    return [renderer autorelease];
}
- (void)setLayer:(CALayer *)layer {
    if (_layer==layer) return;
    [layer retain]; [_layer release]; _layer=layer; _needsRender=YES;
}
- (void)setBounds:(CGRect)bounds {
    if (CGRectEqualToRect(_bounds,bounds)) return;
    _bounds=bounds; _needsRender=YES;
}
- (void)setDestination:(MTLTexture *)texture {
    if (_gl || _destination==texture || ![texture isKindOfClass:MTLTexture.class] ||
        texture.textureType!=MTLTextureType2D || texture.device!=_queue.device) return;
    [texture retain]; [_destination release]; _destination=texture; _needsRender=YES;
}
- (void)beginFrameAtTime:(CFTimeInterval)time timeStamp:(CVTimeStamp *)timeStamp {
    if (_inFrame) [self endFrame];
    if (!isfinite(time)) time=CACurrentMediaTime();
    _inFrame=YES;
    [_layer mineDisplayTree];
    _snapshot=_layer?[_layer minePresentationAtTime:time]:nil;
    _nextFrame=_layer?[_layer mineNextFrameTime:time]:INFINITY;
    _damage=(_snapshot || _needsRender) && validRect(_bounds)?_bounds:CGRectNull;
}
- (CGRect)updateBounds { return _damage; }
- (void)addUpdateRect:(CGRect)rect {
    if (!_inFrame || !validRect(rect) || !validRect(_bounds)) return;
    rect=CGRectIntersection(_bounds,rect);
    if (!CGRectIsEmpty(rect)) _damage=CGRectUnion(_damage,rect);
}
- (CFTimeInterval)nextFrameTime { return _nextFrame; }

- (void)mineRenderMetal:(CGRect)damage bitmap:(CGContextRef)bitmap {
    NSUInteger width=CGBitmapContextGetWidth(bitmap),height=CGBitmapContextGetHeight(bitmap);
    NSUInteger pixelFormat=_destination.pixelFormat;
    BOOL rgba=pixelFormat==MTLPixelFormatRGBA8Unorm || pixelFormat==MTLPixelFormatRGBA8Unorm_sRGB;
    if (!rgba && pixelFormat!=MTLPixelFormatBGRA8Unorm && pixelFormat!=MTLPixelFormatBGRA8Unorm_sRGB) return;
    NSUInteger row=width*4;
    MTLBuffer *buffer=[_destination.device newBufferWithLength:row*height options:MTLResourceStorageModeShared];
    if (!buffer.contents) { [buffer release]; return; }
    uint8_t *out=buffer.contents;
    const uint8_t *pixels=CGBitmapContextGetData(bitmap);
    if (rgba) {
        for (NSUInteger i=0;i<width*height;++i) {
            out[4*i]=pixels[4*i+2]; out[4*i+1]=pixels[4*i+1];
            out[4*i+2]=pixels[4*i]; out[4*i+3]=pixels[4*i+3];
        }
    } else {
        memcpy(out,pixels,row*height);
    }
    MTLCommandBuffer *command=[_queue commandBuffer];
    id<MTLBlitCommandEncoder> encoder=[command blitCommandEncoder];
    if (encoder) {
        MTLOrigin target={(NSUInteger)damage.origin.x,_destination.height-(NSUInteger)CGRectGetMaxY(damage),0};
        [encoder copyFromBuffer:buffer sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:0
            sourceSize:MTLSizeMake(width,height,1) toTexture:_destination destinationSlice:0 destinationLevel:0 destinationOrigin:target];
        [encoder endEncoding];
        [command commit];
        if (!_suppliedQueue && !command.error) [command waitUntilScheduled];
    }
    [buffer release];
}

- (void)render {
    if (!_inFrame || !validRect(_damage)) return;
    CGRect damage=CGRectIntegral(_damage);
    if (_destination) damage=CGRectIntersection(damage,CGRectMake(0,0,_destination.width,_destination.height));
    if (!validRect(damage) || damage.size.width>16384 || damage.size.height>16384 ||
        fabs(damage.origin.x)>INT32_MAX-damage.size.width ||
        fabs(damage.origin.y)>INT32_MAX-damage.size.height) return;
    CGContextRef bitmap=CGBitmapContextCreate(NULL,(size_t)damage.size.width,(size_t)damage.size.height,8,0,
        _space,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
    if (!bitmap) return;
    @try {
        CGContextTranslateCTM(bitmap,-damage.origin.x,-damage.origin.y);
        [_snapshot renderInContext:bitmap];
        if (_gl) {
            CGLContextObj previous=CGLGetCurrentContext();
            if (CGLLockContext(_gl)==kCGLNoError) {
                if (CGLSetCurrentContext(_gl)==kCGLNoError) {
                    drawGL(&_glResources,damage,bitmap);
                    if (previous!=_gl) CGLSetCurrentContext(previous);
                }
                CGLUnlockContext(_gl);
            }
        } else if (_destination) {
            [self mineRenderMetal:damage bitmap:bitmap];
        }
        _needsRender=NO;
    } @finally { CGContextRelease(bitmap); }
}
- (void)endFrame {
    [_snapshot release]; _snapshot=nil; _damage=CGRectNull; _inFrame=NO;
}
- (void)dealloc {
    [self endFrame];
    [_layer release]; [_destination release]; [_queue release]; CGColorSpaceRelease(_space);
    if (_gl) {
        CGLContextObj previous=CGLGetCurrentContext();
        if (CGLLockContext(_gl)==kCGLNoError) {
            if (CGLSetCurrentContext(_gl)==kCGLNoError) {
                if (_glResources.program) glDeleteProgram(_glResources.program);
                if (_glResources.vao) glDeleteVertexArrays(1,&_glResources.vao);
                if (_glResources.texture) glDeleteTextures(1,&_glResources.texture);
                if (previous!=_gl) CGLSetCurrentContext(previous);
            }
            CGLUnlockContext(_gl);
        }
        CGLReleaseContext(_gl);
    }
    [super dealloc];
}
@end
