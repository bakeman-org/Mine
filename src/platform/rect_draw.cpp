// SPDX-License-Identifier: MIT
#define GL_GLEXT_PROTOTYPES 1
#include "rect_draw.hpp"
#include "rect_lowering.hpp"
#include <GL/gl.h>
#include <GL/glext.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <algorithm>
#include <array>
#include <atomic>
#include <condition_variable>
#include <cstdio>
#include <map>
#include <mutex>
#include <poll.h>
#include <thread>
#include <unistd.h>
#include <vector>
namespace mine {namespace {
#define GL_API_LIST(X) X(glGetIntegerv) X(glGetProgramiv) X(glGetAttachedShaders) X(glGetShaderiv) X(glGetShaderSource) X(glCreateShader) X(glShaderSource) X(glCompileShader) X(glCreateProgram) X(glAttachShader) X(glLinkProgram) X(glDeleteProgram) X(glDeleteShader) X(glGetActiveAttrib) X(glGetAttribLocation) X(glBindAttribLocation) X(glGetActiveUniform) X(glGetUniformLocation) X(glGetUniformfv) X(glGetUniformiv) X(glUniform1fv) X(glUniform2fv) X(glUniform3fv) X(glUniform4fv) X(glUniform1iv) X(glUniform2iv) X(glUniform3iv) X(glUniform4iv) X(glUniformMatrix2fv) X(glUniformMatrix3fv) X(glUniformMatrix4fv) X(glActiveTexture) X(glBindTexture) X(glGetTexParameteriv) X(glTexParameteri) X(glTexParameteriv) X(glUseProgram) X(glDrawArrays) X(glDrawElements)
struct API {
#define API_FIELD(name) decltype(&::name) name=reinterpret_cast<decltype(&::name)>(eglGetProcAddress(#name));
 GL_API_LIST(API_FIELD)
#undef API_FIELD
 bool ready()const{
#define API_CHECK(name) if(!name)return false;
 GL_API_LIST(API_CHECK)
#undef API_CHECK
 return true;}
};
struct Read {int fd=-1;std::vector<std::shared_ptr<void>> owners;};
struct Reaper {
 std::mutex mutex;std::condition_variable cv;std::vector<Read> pending,unsafe;std::atomic<uint64_t> count{0},failed{0};bool stop=false;std::thread thread;
 Reaper():thread([this]{run();}){}
 ~Reaper(){{std::lock_guard lock(mutex);stop=true;}cv.notify_all();thread.join();}
 void run(){for(;;){std::unique_lock lock(mutex);cv.wait_for(lock,std::chrono::milliseconds(5),[&]{return stop||!pending.empty();});if(stop&&pending.empty())return;for(size_t n=0;n<pending.size();){pollfd p{pending[n].fd,POLLIN,0};int result=poll(&p,1,0);if(result>0&&(p.revents&POLLIN)){close(pending[n].fd);pending.erase(pending.begin()+n);count--;}
 else if(result<0||(result>0&&(p.revents&(POLLERR|POLLHUP|POLLNVAL)))){close(pending[n].fd);pending[n].fd=-1;unsafe.push_back(std::move(pending[n]));pending.erase(pending.begin()+n);count--;failed++;}else n++;}lock.unlock();std::this_thread::sleep_for(std::chrono::milliseconds(1));}}
 void pinUnsafe(std::vector<std::shared_ptr<void>> owners){std::lock_guard lock(mutex);unsafe.push_back({-1,std::move(owners)});failed++;}
 bool retire(std::vector<std::shared_ptr<void>> owners){
  auto create=(PFNEGLCREATESYNCKHRPROC)eglGetProcAddress("eglCreateSyncKHR");auto duplicate=(PFNEGLDUPNATIVEFENCEFDANDROIDPROC)eglGetProcAddress("eglDupNativeFenceFDANDROID");auto destroy=(PFNEGLDESTROYSYNCKHRPROC)eglGetProcAddress("eglDestroySyncKHR");auto flush=(decltype(&::glFlush))eglGetProcAddress("glFlush");EGLDisplay display=eglGetCurrentDisplay();
  if(!create||!duplicate||!destroy||!flush||display==EGL_NO_DISPLAY){pinUnsafe(std::move(owners));return false;}
  const EGLint attributes[]={EGL_SYNC_NATIVE_FENCE_FD_ANDROID,EGL_NO_NATIVE_FENCE_FD_ANDROID,EGL_NONE};EGLSyncKHR fence=create(display,EGL_SYNC_NATIVE_FENCE_ANDROID,attributes);if(fence==EGL_NO_SYNC_KHR){pinUnsafe(std::move(owners));return false;}flush();int fd=duplicate(display,fence);destroy(display,fence);if(fd<0){pinUnsafe(std::move(owners));return false;}
  {std::lock_guard lock(mutex);pending.push_back({fd,std::move(owners)});count++;}cv.notify_all();return true;
 }
};
Reaper &reaper(){static Reaper value;return value;}
struct Uniform {std::string name;GLenum type=0;int count=0,width=0,matrix=0;bool integer=false,sampler=false;};
bool describe(Uniform &u){switch(u.type){case GL_FLOAT:u.width=1;break;case GL_FLOAT_VEC2:u.width=2;break;case GL_FLOAT_VEC3:u.width=3;break;case GL_FLOAT_VEC4:u.width=4;break;case GL_FLOAT_MAT2:u.width=4;u.matrix=2;break;case GL_FLOAT_MAT3:u.width=9;u.matrix=3;break;case GL_FLOAT_MAT4:u.width=16;u.matrix=4;break;case GL_INT:case GL_BOOL:u.width=1;u.integer=true;break;case GL_INT_VEC2:case GL_BOOL_VEC2:u.width=2;u.integer=true;break;case GL_INT_VEC3:case GL_BOOL_VEC3:u.width=3;u.integer=true;break;case GL_INT_VEC4:case GL_BOOL_VEC4:u.width=4;u.integer=true;break;case GL_SAMPLER_1D:case GL_SAMPLER_2D:case GL_SAMPLER_3D:case GL_SAMPLER_CUBE:case GL_SAMPLER_2D_RECT:u.width=1;u.integer=u.sampler=true;break;default:return false;}return true;}
std::string element(const Uniform &u,int n){if(u.count==1)return u.name;auto index=u.name.find("[0]");return index==std::string::npos?std::string():u.name.substr(0,index)+"["+std::to_string(n)+"]"+u.name.substr(index+3);}
}
struct RectDrawBridge::Impl {
 API api;
 // Two lowered variants per linked program: the guest's sampler filter decides
 // which coordinate remap is exact. LINEAR keeps texel space p, NEAREST snaps
 // to the centre of the texel the rectangle lookup selects.
 struct Program {GLuint linear=0,nearest=0;std::vector<RectSampler> samplers;std::vector<Uniform> uniforms;};struct Alias{GLuint gpu=0;int width=0,height=0;bool luma=false,chroma=false;std::shared_ptr<void> owner;};std::map<GLuint,Program> programs;std::map<GLuint,Alias> aliases;std::string reason;bool shared=false,poisoned=false;
 ~Impl(){for(auto &[id,p]:programs){if(p.linear)api.glDeleteProgram(p.linear);if(p.nearest)api.glDeleteProgram(p.nearest);}}
 struct Usage{bool valid=false;std::vector<Uniform> rectangles;};std::map<GLuint,Usage> usage;bool usageKnown=false;std::vector<uint32_t> usedTextures;
 void refreshUsage(GLuint id){
  Usage value;GLint linked=0;api.glGetProgramiv(id,GL_LINK_STATUS,&linked);if(!linked){usage[id]=value;return;}GLint count=0,maxName=0;api.glGetProgramiv(id,GL_ACTIVE_UNIFORMS,&count);api.glGetProgramiv(id,GL_ACTIVE_UNIFORM_MAX_LENGTH,&maxName);std::vector<char>name(std::max(1,maxName));
  for(int n=0;n<count;n++){Uniform u;GLsizei len=0;api.glGetActiveUniform(id,n,name.size(),&len,&u.count,&u.type,name.data());if(u.type!=GL_SAMPLER_2D_RECT&&u.type!=GL_SAMPLER_2D_RECT_SHADOW&&u.type!=GL_INT_SAMPLER_2D_RECT&&u.type!=GL_UNSIGNED_INT_SAMPLER_2D_RECT)continue;u.name.assign(name.data(),len);if(u.count<1||element(u,u.count-1).empty()){usage[id]=value;return;}value.rectangles.push_back(std::move(u));}value.valid=true;usage[id]=std::move(value);
 }
 bool determineUsage(GLuint original){
  usedTextures.clear();usageKnown=false;if(!original)return true;// Shared programs may have been relinked by another context in the group.
  if(shared||usage.find(original)==usage.end())refreshUsage(original);auto &u=usage[original];if(!u.valid)return true;GLint active=0,maxUnits=0;api.glGetIntegerv(GL_ACTIVE_TEXTURE,&active);api.glGetIntegerv(GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS,&maxUnits);usageKnown=true;
  for(auto &sampler:u.rectangles)for(int n=0;n<sampler.count;n++){auto name=element(sampler,n);GLint location=api.glGetUniformLocation(original,name.c_str());if(location<0)continue;GLint unit=0;api.glGetUniformiv(original,location,&unit);if(unit<0||unit>=maxUnits){usageKnown=false;break;}api.glActiveTexture(GL_TEXTURE0+unit);GLint texture=0;api.glGetIntegerv(GL_TEXTURE_BINDING_RECTANGLE,&texture);if(texture&&std::find(usedTextures.begin(),usedTextures.end(),texture)==usedTextures.end())usedTextures.push_back(texture);}api.glActiveTexture(active);return !usageKnown||!usedTextures.empty();
 }

 bool linked(GLuint id){
  auto old=programs.find(id);if(old!=programs.end()){api.glDeleteProgram(old->second.linear);api.glDeleteProgram(old->second.nearest);programs.erase(old);}if(!api.ready()){reason="missing driver functions";return false;}refreshUsage(id);GLint good=0;api.glGetProgramiv(id,GL_LINK_STATUS,&good);if(!good){reason="original program not linked";return false;}
  GLint count=0;api.glGetProgramiv(id,GL_ATTACHED_SHADERS,&count);if(count<1||count>2){reason="shader stages outside finite slice";return false;}GLuint attached[2]={};api.glGetAttachedShaders(id,2,nullptr,attached);GLuint vertex=0,fragment=0;for(int n=0;n<count;n++){GLint type;api.glGetShaderiv(attached[n],GL_SHADER_TYPE,&type);if(type==GL_VERTEX_SHADER&&!vertex)vertex=attached[n];else if(type==GL_FRAGMENT_SHADER&&!fragment)fragment=attached[n];else{reason="shader stages unsupported";return false;}}
  if(!fragment){reason="no fragment stage";return false;}GLint length;api.glGetShaderiv(fragment,GL_SHADER_SOURCE_LENGTH,&length);std::string source(std::max(1,length),'\0');GLsizei written=0;api.glGetShaderSource(fragment,source.size(),&written,source.data());source.resize(written);
  auto linear=lower_rectangle_shader(source,RectFilter::Linear);
  if(!linear.supported||!linear.changed){reason=linear.reason.empty()?"no rectangle uniforms":linear.reason;return false;}
  auto nearest=lower_rectangle_shader(source,RectFilter::Nearest);
  Program p;p.samplers=linear.samplers;GLint uniforms=0,maxName=0;api.glGetProgramiv(id,GL_ACTIVE_UNIFORMS,&uniforms);api.glGetProgramiv(id,GL_ACTIVE_UNIFORM_MAX_LENGTH,&maxName);std::vector<char>name(std::max(1,maxName));for(int n=0;n<uniforms;n++){Uniform u;GLsizei len;api.glGetActiveUniform(id,n,name.size(),&len,&u.count,&u.type,name.data());u.name.assign(name.data(),len);if(!describe(u)||u.count<1||element(u,u.count-1).empty()){reason="uniform type/array outside finite slice";return false;}p.uniforms.push_back(std::move(u));}
  GLint attributes=0;api.glGetProgramiv(id,GL_ACTIVE_ATTRIBUTES,&attributes);api.glGetProgramiv(id,GL_ACTIVE_ATTRIBUTE_MAX_LENGTH,&maxName);name.resize(std::max(1,maxName));std::vector<std::pair<std::string,GLint>> attributeLocations;for(int n=0;n<attributes;n++){GLsizei len;GLint size;GLenum type;api.glGetActiveAttrib(id,n,name.size(),&len,&size,&type,name.data());GLint location=api.glGetAttribLocation(id,name.data());if(location>=0)attributeLocations.emplace_back(std::string(name.data(),len),location);}
  auto build=[&](const RectLowering &lower,GLuint &target){
   GLuint shader=api.glCreateShader(GL_FRAGMENT_SHADER);const char *text=lower.source.c_str();api.glShaderSource(shader,1,&text,nullptr);api.glCompileShader(shader);GLint compiled=0;api.glGetShaderiv(shader,GL_COMPILE_STATUS,&compiled);if(!compiled){api.glDeleteShader(shader);return false;}target=api.glCreateProgram();if(vertex)api.glAttachShader(target,vertex);api.glAttachShader(target,shader);for(auto &[attribute,location]:attributeLocations)api.glBindAttribLocation(target,location,attribute.c_str());api.glLinkProgram(target);api.glDeleteShader(shader);GLint result=0;api.glGetProgramiv(target,GL_LINK_STATUS,&result);if(!result){api.glDeleteProgram(target);target=0;return false;}return true;
  };
  if(!build(linear,p.linear)){reason="private LINEAR program rejected";return false;}
  if(!build(nearest,p.nearest)){api.glDeleteProgram(p.linear);reason="private NEAREST program rejected";return false;}
  programs.emplace(id,std::move(p));reason.clear();return true;
 }
 void uniforms(GLuint original,GLuint lowered,const Program &p){for(auto&u:p.uniforms){std::vector<GLfloat>floats(u.count*u.width);std::vector<GLint>integers(u.count*u.width);for(int n=0;n<u.count;n++){auto name=element(u,n);GLint loc=api.glGetUniformLocation(original,name.c_str());if(loc<0)continue;if(u.integer)api.glGetUniformiv(original,loc,integers.data()+n*u.width);else api.glGetUniformfv(original,loc,floats.data()+n*u.width);}GLint loc=api.glGetUniformLocation(lowered,u.name.c_str());if(loc<0)continue;if(u.matrix==2)api.glUniformMatrix2fv(loc,u.count,GL_FALSE,floats.data());else if(u.matrix==3)api.glUniformMatrix3fv(loc,u.count,GL_FALSE,floats.data());else if(u.matrix==4)api.glUniformMatrix4fv(loc,u.count,GL_FALSE,floats.data());else if(u.integer){switch(u.width){case 1:api.glUniform1iv(loc,u.count,integers.data());break;case 2:api.glUniform2iv(loc,u.count,integers.data());break;case 3:api.glUniform3iv(loc,u.count,integers.data());break;case 4:api.glUniform4iv(loc,u.count,integers.data());break;}}else{switch(u.width){case 1:api.glUniform1fv(loc,u.count,floats.data());break;case 2:api.glUniform2fv(loc,u.count,floats.data());break;case 3:api.glUniform3fv(loc,u.count,floats.data());break;case 4:api.glUniform4fv(loc,u.count,floats.data());break;}}}}
 struct Bound {int unit;GLuint prior;Alias *alias;const RectSampler *sampler;GLint filter[4],swizzle[4];GLenum chosen;};
 RectDrawResult draw(GLenum mode,GLint first,GLsizei count,GLenum type,const void *indices,bool elements){
  if(poisoned||reaper().failed.load()){reason="consumer fence failed";return RectDrawResult::Failed;}GLint original=0,active=0,maxUnits=0;api.glGetIntegerv(GL_CURRENT_PROGRAM,&original);if(!determineUsage(original)){reason="active program does not read rectangle textures";return RectDrawResult::Unaffected;}if(shared){reason="shared context direct path not validated";return RectDrawResult::Unsupported;}auto i=programs.find(original);if(i==programs.end()){reason="original program has no eligible variant";return RectDrawResult::Unsupported;}auto&p=i->second;api.glGetIntegerv(GL_ACTIVE_TEXTURE,&active);api.glGetIntegerv(GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS,&maxUnits);std::vector<Bound>bound;
  auto unsupported=[&](const char *why){api.glActiveTexture(active);reason=why;return RectDrawResult::Unsupported;};
  for(auto &s:p.samplers){GLint loc=api.glGetUniformLocation(original,s.name.c_str());if(loc<0)continue;GLint unit=0;api.glGetUniformiv(original,loc,&unit);if(unit<0||unit>=maxUnits)return unsupported("sampler unit invalid");api.glActiveTexture(GL_TEXTURE0+unit);GLint texture=0,prior=0;api.glGetIntegerv(GL_TEXTURE_BINDING_RECTANGLE,&texture);api.glGetIntegerv(GL_TEXTURE_BINDING_2D,&prior);auto a=aliases.find(texture);if(a==aliases.end()||!a->second.owner||a->second.width<=0||a->second.height<=0)return unsupported("sampler lacks live hardware storage");Bound b{unit,(GLuint)prior,&a->second,&s,{},{},0};GLenum names[]={GL_TEXTURE_MIN_FILTER,GL_TEXTURE_MAG_FILTER,GL_TEXTURE_WRAP_S,GL_TEXTURE_WRAP_T};for(int n=0;n<4;n++)api.glGetTexParameteriv(GL_TEXTURE_RECTANGLE,names[n],&b.filter[n]);if(b.filter[2]!=GL_CLAMP_TO_EDGE||b.filter[3]!=GL_CLAMP_TO_EDGE)return unsupported("wrap outside edge-clamp slice");if(!((b.filter[0]==GL_LINEAR||b.filter[0]==GL_NEAREST)&&(b.filter[1]==GL_LINEAR||b.filter[1]==GL_NEAREST)))return unsupported("filter outside LINEAR/NEAREST slice");GLint compare=0,base=0;api.glGetTexParameteriv(GL_TEXTURE_RECTANGLE,GL_TEXTURE_COMPARE_MODE,&compare);api.glGetTexParameteriv(GL_TEXTURE_RECTANGLE,GL_TEXTURE_BASE_LEVEL,&base);if(compare!=GL_NONE||base)return unsupported("compare/base-level unsupported");api.glGetTexParameteriv(GL_TEXTURE_RECTANGLE,GL_TEXTURE_SWIZZLE_RGBA,b.swizzle);
   // Rectangle min/mag filtering applies to the same sampling expression, so a
   // mixed LINEAR/NEAREST pair is undefined for one lowered program. Only the
   // combination the guest actually configured is reproduced.
   if(b.filter[0]!=b.filter[1])return unsupported("mixed min/mag filters unsupported");b.chosen=GLenum(b.filter[0]);bound.push_back(b);}
  // Different sampler types sharing one unit are invalid in the original GL;
  // preserve that path instead of accidentally making the draw valid.
  for(auto&u:p.uniforms)if(u.sampler&&u.type!=GL_SAMPLER_2D_RECT)for(int n=0;n<u.count;n++){GLint unit;auto name=element(u,n);api.glGetUniformiv(original,api.glGetUniformLocation(original,name.c_str()),&unit);for(auto &b:bound)if(b.unit==unit)return unsupported("different sampler targets share a unit");}
  if(bound.empty())return unsupported("no active rectangle resources");
  // Every sampled rect must agree on one filter variant; the program soundness
  // rule is that all its rectangle lookups share the lowered coordinate map.
  GLenum filter=bound.front().chosen;for(auto &b:bound)if(b.chosen!=filter)return unsupported("mixed rectangle filters across samplers");
  GLuint lowered=filter==GL_NEAREST?p.nearest:p.linear;
  api.glUseProgram(lowered);uniforms(original,lowered,p);std::vector<std::shared_ptr<void>>owners;
  for(auto&b:bound){api.glActiveTexture(GL_TEXTURE0+b.unit);api.glBindTexture(GL_TEXTURE_2D,b.alias->gpu);api.glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,(GLint)filter);api.glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,(GLint)filter);api.glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);api.glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);api.glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_BASE_LEVEL,0);api.glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAX_LEVEL,0);GLint physical[4]={GL_RED,GL_GREEN,GL_BLUE,GL_ALPHA};if(b.alias->luma){physical[1]=physical[2]=GL_RED;physical[3]=GL_ONE;}if(b.alias->chroma){physical[1]=physical[2]=GL_RED;physical[3]=GL_GREEN;}GLint swizzle[4];for(int n=0;n<4;n++){auto v=b.swizzle[n];int component=v==GL_RED?0:v==GL_GREEN?1:v==GL_BLUE?2:v==GL_ALPHA?3:-1;swizzle[n]=component<0?v:physical[component];}api.glTexParameteriv(GL_TEXTURE_2D,GL_TEXTURE_SWIZZLE_RGBA,swizzle);GLfloat inverse[]={1.f/b.alias->width,1.f/b.alias->height};api.glUniform2fv(api.glGetUniformLocation(lowered,b.sampler->inverseExtent.c_str()),1,inverse);owners.push_back(b.alias->owner);}
  api.glActiveTexture(active);
  if (elements)
      api.glDrawElements(mode, count, type, indices);
  else
      api.glDrawArrays(mode, first, count);
  bool safe=reaper().retire(std::move(owners));for(auto&b:bound){api.glActiveTexture(GL_TEXTURE0+b.unit);api.glBindTexture(GL_TEXTURE_2D,b.prior);}api.glActiveTexture(active);api.glUseProgram(original);if(!safe){poisoned=true;reason="consumer fence export failed";return RectDrawResult::Failed;}reason.clear();return RectDrawResult::Drawn;
 }
};
RectDrawBridge::RectDrawBridge():p(std::make_unique<Impl>()){}RectDrawBridge::~RectDrawBridge()=default;
bool RectDrawBridge::linked(uint32_t n){return p->linked(n);}void RectDrawBridge::programDeleted(uint32_t n){p->usage.erase(n);auto i=p->programs.find(n);if(i!=p->programs.end()){if(i->second.linear)p->api.glDeleteProgram(i->second.linear);if(i->second.nearest)p->api.glDeleteProgram(i->second.nearest);p->programs.erase(i);}}
void RectDrawBridge::alias(uint32_t id,uint32_t gpu,int w,int h,bool y,bool uv,std::shared_ptr<void>owner){p->aliases[id]={gpu,w,h,y,uv,std::move(owner)};}void RectDrawBridge::invalidated(uint32_t id){p->aliases.erase(id);}void RectDrawBridge::abandon(){p->programs.clear();p->aliases.clear();p->usage.clear();}void RectDrawBridge::sharedContext(bool value){p->shared=value;}
RectDrawResult RectDrawBridge::drawArrays(uint32_t mode,int first,int count){return p->draw(mode,first,count,0,nullptr,false);}RectDrawResult RectDrawBridge::drawElements(uint32_t mode,int count,uint32_t type,const void *indices){return p->draw(mode,0,count,type,indices,true);}const std::string&RectDrawBridge::reason()const{return p->reason;}
uint64_t rect_pending_reads(){return reaper().count.load();}uint64_t rect_unsafe_reads(){return reaper().failed.load();}
}

namespace mine {bool RectDrawBridge::fallbackUsageKnown()const{return p->usageKnown;}const std::vector<uint32_t>&RectDrawBridge::fallbackTextures()const{return p->usedTextures;}}
