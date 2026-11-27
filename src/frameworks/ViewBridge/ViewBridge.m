/* SPDX-License-Identifier: MIT -- independent bounded ViewBridge over real Mine named NSXPC, existing main loop and AppKit painter. */
#import "BridgeInternal.h"
#include <Block.h>
#include <math.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <stdio.h>
#include <pthread.h>
static NSString*const vbSlot=@"org.mine.ViewBridge";
static const NSUInteger vbMaxPixels=2*1024*1024;
NSError*vbError(NSInteger code,NSString*reason){return[NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:reason?:@"Remote view error"}];}
void vbRaise(NSString*reason){@throw[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];}
void vbRequireMain(void){if(!NSThread.isMainThread)vbRaise(@"A view service requires the actual main NSRunLoop; dispatch-main worker identity is not a Cocoa main thread");}
void vbMain(void(^work)(void)){if(NSThread.isMainThread)work();else dispatch_async(dispatch_get_main_queue(),^{@autoreleasepool{work();}});}
NSXPCInterface*vbSessionInterface(void){return[NSXPCInterface interfaceWithProtocol:@protocol(MineVBSession)];}
NSXPCInterface*vbHostInterface(void){return[NSXPCInterface interfaceWithProtocol:@protocol(MineVBHost)];}
NSXPCInterface*vbBrokerInterface(NSXPCInterface*custom){NSXPCInterface*i=[NSXPCInterface interfaceWithProtocol:@protocol(MineVBBroker)];[i setInterface:vbSessionInterface() forSelector:@selector(open:identifier:width:height:scale:reply:) argumentIndex:1 ofReply:YES];if(custom)[i setInterface:custom forSelector:@selector(open:identifier:width:height:scale:reply:) argumentIndex:2 ofReply:YES];return i;}
static BOOL vbSubclass(Class cls,Class parent){for(Class c=cls;c;c=class_getSuperclass(c))if(c==parent)return YES;return NO;}
static BOOL vbSize(double width,double height,double scale){return isfinite(width)&&isfinite(height)&&isfinite(scale)&&width>0&&height>0&&scale>0&&scale<=8&&width<=8192&&height<=8192&&ceil(width*scale)*ceil(height*scale)<=vbMaxPixels;}
@class VBSession,VBHostAdapter,VBWeakBox,VBRequest;
@interface NSServiceViewController(){@public __weak VBSession*_vbActor;BOOL _vbInvalid;NSString*_vbRemoteIdentifier,*_vbServiceIdentifier;}
@end
@interface NSRemoteViewController(){@public NSXPCConnection*_vbConnection;id<MineVBSession>_vbActor;id _vbServiceProxy;VBHostAdapter*_vbHost;NSString*_vbIdentifier,*_vbClassName,*_vbBundle;NSUUID*_vbInstance;NSXPCListenerEndpoint*_vbEndpoint;NSError*_vbLastError;BOOL _vbConnected,_vbClosing;uint64_t _vbRevision;NSSize _vbPreferred;}
- (void)vbApply:(NSDictionary*)frame revision:(uint64_t)revision;
- (void)vbResize:(NSSize)size scale:(CGFloat)scale;
- (void)vbPointer:(NSEvent*)event;
- (void)vbVisible:(BOOL)visible;
@end
@interface NSRemoteView(){@public __weak NSRemoteViewController*_vbOwner;NSImage*_vbImage;NSDictionary*_vbFrame;BOOL _vbValid,_vbApplying,_vbFlipped;NSString*_vbServiceName,*_vbServiceClass;NSXPCListenerEndpoint*_vbListener;uint64_t _vbSequence;}
@end
@interface VBSession:NSObject<MineVBSession>{@public NSServiceViewController*controller;id customObject;__weak NSXPCConnection*connection;uint64_t generation,sequence;NSString*identifier;NSUUID*instance;double scale;BOOL valid,visible;}
- (NSDictionary*)vbSnapshot;
- (void)vbClose;
@end
@interface VBBroker:NSObject<MineVBBroker>{@public __weak NSXPCConnection*connection;NSXPCInterface*interface;VBSession*session;BOOL opened;}
@end
@interface VBWeakBox:NSObject{@public __weak id value;}
@end
@implementation VBWeakBox @end
static void vbProtocolMethods(Protocol*p,NSMutableSet*seen,NSMutableDictionary*methods){
 if(!p)return;NSString*name=NSStringFromProtocol(p);if([seen containsObject:name])return;[seen addObject:name];unsigned count=0;Protocol*__unsafe_unretained*parents=protocol_copyProtocolList(p,&count);for(unsigned i=0;i<count;i++)vbProtocolMethods(parents[i],seen,methods);free(parents);
 for(unsigned required=0;required<2;required++){struct objc_method_description*list=protocol_copyMethodDescriptionList(p,required,YES,&count);for(unsigned i=0;i<count;i++){NSMethodSignature*signature=[NSMethodSignature signatureWithObjCTypes:list[i].types];if(signature)methods[NSStringFromSelector(list[i].name)]=signature;}free(list);}
}
@interface VBWeakExport:NSProxy{__weak id _target;Protocol*_protocol;NSDictionary*_signatures;}
- (instancetype)initWithTarget:(id)target interface:(NSXPCInterface*)interface;
- (void)vbInvokeOnMain:(NSInvocation*)invocation;
@end
@implementation VBWeakExport
- (instancetype)initWithTarget:(id)target interface:(NSXPCInterface*)interface{vbRequireMain();_target=target;_protocol=interface.protocol;NSMutableDictionary*methods=[NSMutableDictionary dictionary];vbProtocolMethods(_protocol,[NSMutableSet set],methods);_signatures=[methods copy];return self;}
// No worker weak-load of an AppKit object, even for metadata. The real protocol fixes typed signatures at creation.
- (NSMethodSignature*)methodSignatureForSelector:(SEL)selector{return _signatures[NSStringFromSelector(selector)]?:[super methodSignatureForSelector:selector];}
- (BOOL)respondsToSelector:(SEL)selector{return _signatures[NSStringFromSelector(selector)]!=nil||[super respondsToSelector:selector];}
- (BOOL)conformsToProtocol:(Protocol*)protocol{return protocol&&(_protocol==protocol||protocol_conformsToProtocol(_protocol,protocol)||[super conformsToProtocol:protocol]);}
- (void)vbInvokeOnMain:(NSInvocation*)invocation{vbRequireMain();id target=_target;if(!target)vbRaise(@"The remote view exported object was released");@try{[invocation invokeWithTarget:target];}@finally{invocation.target=nil;}}
- (void)forwardInvocation:(NSInvocation*)invocation{
 if(NSThread.isMainThread){[self vbInvokeOnMain:invocation];return;}
 // NSXPC may acknowledge/convert an exception only after actual invocation returns. The worker waits; it never invokes or retains the real UI target.
 struct Forward {pthread_mutex_t mutex;pthread_cond_t changed;BOOL done;NSString*name,*reason;} result={PTHREAD_MUTEX_INITIALIZER,PTHREAD_COND_INITIALIZER,NO,nil,nil};struct Forward*slot=&result;
 NSXPCConnection*origin=NSXPCConnection.currentConnection;vbMain(^{@try{[NSXPCConnection minePerformWithCurrentConnection:origin block:^{[self vbInvokeOnMain:invocation];}];}@catch(NSException*e){slot->name=[e.name copy];slot->reason=[e.reason copy];}@finally{pthread_mutex_lock(&slot->mutex);slot->done=YES;pthread_cond_signal(&slot->changed);pthread_mutex_unlock(&slot->mutex);}});
 pthread_mutex_lock(&result.mutex);while(!result.done)pthread_cond_wait(&result.changed,&result.mutex);pthread_mutex_unlock(&result.mutex);pthread_cond_destroy(&result.changed);pthread_mutex_destroy(&result.mutex);
 if(result.name){NSString*name=[result.name autorelease],*reason=[result.reason autorelease];@throw[NSException exceptionWithName:name reason:reason userInfo:nil];}
}
- (void)dealloc{_target=nil;[_signatures release];[super dealloc];}
@end
@interface VBHostAdapter:NSObject<MineVBHost>{@public __weak NSRemoteViewController*owner;}
@end
@implementation VBHostAdapter
- (void)requestWidth:(double)width height:(double)height identifier:(NSString*)identifier reply:(void(^)(BOOL,NSError*))reply{vbMain(^{@try{vbRequireMain();NSRemoteViewController*c=owner;if(!c||!c->_vbConnected||![c->_vbIdentifier isEqual:identifier]){reply(NO,vbError(4099,@"The host view session is closed"));return;}if(!vbSize(width,height,1)){reply(NO,vbError(4099,@"Invalid remote content geometry"));return;}c.preferredContentSize=NSMakeSize(width,height);reply(YES,nil);}@catch(NSException*e){reply(NO,vbError(4099,e.reason));}});}
@end
@implementation NSServiceViewController
+ (NSXPCInterface*)exportedInterface{return vbSessionInterface();}
+ (NSXPCInterface*)remoteViewControllerInterface{return vbHostInterface();}
+ (void)deferBlockOntoMainThread:(void(^)(void))block{if(block)vbMain(^{vbRequireMain();block();});}
+ (NSBundle*)serviceBundle{return NSBundle.mainBundle;}
+ (NSXPCListenerEndpoint*)listenerEndpoint{return NSXPCListener.serviceListener.endpoint;}
+ (BOOL)currentAppIsViewService{const char*name=getenv("MINE_NSXPC_SERVICE_IDENTIFIER");return name&&[NSBundle.mainBundle.bundleIdentifier isEqual:[NSString stringWithUTF8String:name]];}
- (NSXPCInterface*)exportedInterface{return[self.class exportedInterface];}
- (NSXPCInterface*)remoteViewControllerInterface{return[self.class remoteViewControllerInterface];}
- (id)exportedObject{return _vbActor;}
- (BOOL)isValid{return !_vbInvalid&&_vbActor&&_vbActor->valid;}
- (NSSize)remoteViewSize{return _vbActor&&_vbActor->valid?self.view.bounds.size:NSZeroSize;}
- (NSString*)remoteViewIdentifier{return _vbRemoteIdentifier;}
- (NSString*)serviceViewControllerIdentifier{return _vbServiceIdentifier;}
- (NSWindow*)serviceWindow{return self.isViewLoaded?self.view.window:nil;}
- (id)remoteViewControllerProxy{return[self remoteViewControllerProxyWithErrorHandler:nil];}
- (id)remoteViewControllerProxyWithErrorHandler:(void(^)(NSError*))handler{NSXPCConnection*c=_vbActor?_vbActor->connection:nil;if(!self.isValid||!c){NSError*error=vbError(4099,@"The service controller is not attached to a live host");if(handler){handler(error);return nil;}vbRaise(error.localizedDescription);}return[c mineRemoteObjectProxyForInterface:self.remoteViewControllerInterface synchronous:NO errorHandler:handler];}
- (void)remoteViewControllerProxy:(void(^)(id))block{if(block)block(self.remoteViewControllerProxy);}
- (BOOL)remoteViewSizeChanged:(NSSize)size transaction:(id)transaction{(void)transaction;vbRequireMain();if(!self.isValid||!vbSize(size.width,size.height,_vbActor->scale))return NO;self.view.frame=NSMakeRect(0,0,size.width,size.height);return YES;}
- (void)invalidate{vbRequireMain();_vbInvalid=YES;VBSession*actor=_vbActor;if(actor&&actor->valid)[actor vbClose];}
- (void)dealloc{[_vbRemoteIdentifier release];[_vbServiceIdentifier release];[super dealloc];}
@end
static BOOL vbUnsupportedTree(NSView*view){for(NSString*name in @[@"NSOpenGLView",@"MTKView"]){Class cls=NSClassFromString(name);if(cls&&[view isKindOfClass:cls])return YES;}Class metal=NSClassFromString(@"CAMetalLayer");if(metal&&[view.layer isKindOfClass:metal])return YES;for(NSView*child in view.subviews)if(vbUnsupportedTree(child))return YES;return NO;}
@implementation VBSession
- (NSDictionary*)vbSnapshot{
 vbRequireMain();NSXPCConnection*c=connection;if(!valid||!controller||!c||c.mineCurrentGeneration!=generation)vbRaise(@"The remote view session belongs to a closed connection");NSView*view=controller.view;NSSize size=view.bounds.size;if(!vbSize(size.width,size.height,scale))vbRaise(@"The service view has no supported renderable geometry");if(vbUnsupportedTree(view))vbRaise(@"Remote OpenGL/Metal content needs a real shared GPU view transport");[view layoutSubtreeIfNeeded];NSUInteger width=(NSUInteger)ceil(size.width*scale),height=(NSUInteger)ceil(size.height*scale);uint32_t*buffer=calloc(width*height,sizeof(*buffer));if(!buffer)vbRaise(@"Unable to allocate a remote CPU frame");NSGraphicsContext*context=[NSGraphicsContext mineContextWithPixels:buffer width:width height:height backingScale:scale];[NSGraphicsContext saveGraphicsState];@try{[NSGraphicsContext setCurrentContext:context];[view mineDrawTreeInContext:context];}@finally{[NSGraphicsContext restoreGraphicsState];}
 return@{@"identifier":identifier,@"instance":instance.UUIDString,@"class":NSStringFromClass(controller.class),@"bundle":NSBundle.mainBundle.bundleIdentifier?:@"",@"pid":@(getpid()),@"sequence":@(++sequence),@"width":@(width),@"height":@(height),@"logicalWidth":@(size.width),@"logicalHeight":@(size.height),@"scale":@(scale),@"flipped":@(view.isFlipped),@"format":@"Mine BGRA8 premultiplied top-down",@"pixels":[NSData dataWithBytes:buffer length:width*height*4]};
}
- (void)snapshot:(void(^)(NSDictionary*,NSError*))reply{vbMain(^{@try{reply([self vbSnapshot],nil);}@catch(NSException*e){reply(nil,vbError(4099,e.reason));}});}
- (void)resizeWidth:(double)width height:(double)height scale:(double)newScale reply:(void(^)(NSDictionary*,NSError*))reply{vbMain(^{@try{vbRequireMain();if(!valid||!vbSize(width,height,newScale))vbRaise(@"Invalid or closed remote view resize");scale=newScale;if(![controller remoteViewSizeChanged:NSMakeSize(width,height) transaction:nil])vbRaise(@"The service controller declined its requested geometry");reply([self vbSnapshot],nil);}@catch(NSException*e){reply(nil,vbError(4099,e.reason));}});}
- (void)pointer:(uint32_t)type x:(double)x y:(double)y modifiers:(uint64_t)flags reply:(void(^)(NSDictionary*,NSError*))reply{vbMain(^{@try{vbRequireMain();if(!valid||!isfinite(x)||!isfinite(y)||!(type==NSEventTypeLeftMouseDown||type==NSEventTypeLeftMouseUp||type==NSEventTypeMouseMoved||type==NSEventTypeLeftMouseDragged))vbRaise(@"Unsupported or closed remote pointer event");NSView*view=controller.view;NSPoint local=NSMakePoint(x+view.bounds.origin.x,y+view.bounds.origin.y),window=[view convertPoint:local toView:nil],parent=[view convertPoint:local toView:view.superview];NSView*hit=[view hitTest:parent];if(hit){if([hit isKindOfClass:NSControl.class]&&!hit.window)vbRaise(@"Interactive controls require a real view-service window and tracking loop");NSEvent*event=[NSEvent mouseEventWithType:type location:window modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:view.window.windowNumber context:nil eventNumber:(NSInteger)sequence clickCount:1 pressure:1];if(type==NSEventTypeLeftMouseDown)[hit mouseDown:event];else if(type==NSEventTypeLeftMouseUp)[hit mouseUp:event];else if(type==NSEventTypeLeftMouseDragged)[hit mouseDragged:event];else[hit mouseMoved:event];}reply([self vbSnapshot],nil);}@catch(NSException*e){reply(nil,vbError(4099,e.reason));}});}
- (void)visible:(BOOL)value reply:(void(^)(NSError*))reply{vbMain(^{@try{vbRequireMain();if(!valid)vbRaise(@"The remote view session is closed");if(visible!=value){if(value){[controller viewWillAppear];visible=YES;[controller viewDidAppear];}else{[controller viewWillDisappear];visible=NO;[controller viewDidDisappear];}}reply(nil);}@catch(NSException*e){reply(vbError(4099,e.reason));}});}
- (void)vbClose{vbRequireMain();if(!valid)return;valid=NO;NSServiceViewController*old=controller;controller=nil;id custom=customObject;customObject=nil;old->_vbActor=nil;@try{if(visible){[old viewWillDisappear];visible=NO;[old viewDidDisappear];}[old invalidate];}@finally{[old release];[custom release];}}
- (void)close:(void(^)(void))reply{vbMain(^{[self vbClose];reply();});}
- (void)dealloc{NSServiceViewController*old=controller;controller=nil;id custom=customObject;customObject=nil;if(old||custom){if(old)old->_vbActor=nil;vbMain(^{@try{[old invalidate];}@finally{[old release];[custom release];}});}[identifier release];[instance release];[super dealloc];}
@end
@implementation VBBroker
- (void)open:(NSString*)className identifier:(NSString*)remoteIdentifier width:(double)width height:(double)height scale:(double)backing reply:(void(^)(NSDictionary*,id<MineVBSession>,id,NSError*))reply{
 NSXPCConnection*c=connection;uint64_t epoch=c.mineCurrentGeneration;vbMain(^{VBSession*created=nil;NSServiceViewController*controller=nil;@try{vbRequireMain();if(!c||c.mineCurrentGeneration!=epoch||!epoch||opened)vbRaise(@"A view controller session requires a live unused connection");if(![className isKindOfClass:NSString.class]||![remoteIdentifier isKindOfClass:NSString.class])vbRaise(@"View controller class and host identifier are required");Class cls=NSClassFromString(className);if(!vbSubclass(cls,NSServiceViewController.class))vbRaise(@"The requested class is not a loaded service view controller");controller=[[cls alloc]initWithNibName:nil bundle:[NSBundle bundleForClass:cls]];NSView*view=controller.view;if(!view)vbRaise(@"The service controller did not load a real view");NSSize size=view.bounds.size;if(width>0&&height>0)size=NSMakeSize(width,height);if(!vbSize(size.width,size.height,backing))vbRaise(@"The service controller has no renderable content size");view.frame=NSMakeRect(0,0,size.width,size.height);created=[VBSession new];created->controller=controller;controller=nil;created->connection=c;created->generation=epoch;created->scale=backing;created->identifier=[remoteIdentifier copy];created->instance=[NSUUID new];created->valid=YES;created->controller->_vbActor=created;created->controller->_vbRemoteIdentifier=[remoteIdentifier copy];created->controller->_vbServiceIdentifier=[created->instance.UUIDString copy];NSXPCInterface*custom=created->controller.exportedInterface;id object=created->controller.exportedObject;if(!custom||!object)vbRaise(@"The service controller has no real exported object/interface");created->customObject=[object retain];VBWeakExport*wireObject=[[[VBWeakExport alloc]initWithTarget:object interface:custom]autorelease];[interface setInterface:custom forSelector:@selector(open:identifier:width:height:scale:reply:) argumentIndex:2 ofReply:YES];NSDictionary*frame=[created vbSnapshot];session=created;created=nil;opened=YES;reply(frame,session,wireObject,nil);}@catch(NSException*e){NSString*reason=e.reason;if(created){@try{[created vbClose];}@catch(NSException*cleanup){reason=[NSString stringWithFormat:@"%@; cleanup exception: %@",reason,cleanup.reason];}[created release];}[controller release];reply(nil,nil,nil,vbError(4099,reason));}});
}
- (void)dealloc{VBSession*old=session;session=nil;if(old)vbMain(^{@try{[old vbClose];}@finally{[old release];}});[interface release];[super dealloc];}
@end
@interface VBInstall:NSObject @end
@implementation VBInstall
+ (void)load{[NSXPCConnection mineRegisterService:vbSlot interface:vbBrokerInterface(nil) factory:^id(NSXPCConnection*c,NSXPCInterface**policy){VBBroker*broker=[[[VBBroker alloc]init]autorelease];broker->connection=c;broker->interface=[vbBrokerInterface(nil)retain];*policy=broker->interface;return broker;}];}
@end
@interface VBRequest:NSObject{@public NSRemoteViewController*controller;void(^handler)(NSRemoteViewController*,NSError*);BOOL finished;}
- (void)finish:(NSError*)error;
@end
@implementation VBRequest
- (void)finish:(NSError*)error{vbRequireMain();if(finished)return;finished=YES;NSRemoteViewController*result=[controller retain];[controller release];controller=nil;id completion=handler?Block_copy(handler):nil;if(handler){Block_release(handler);handler=nil;}if(error)[result disconnect];@try{if(completion)((void(^)(NSRemoteViewController*,NSError*))completion)(error?nil:result,error);}@finally{if(completion)Block_release(completion);[result autorelease];}}
- (void)dealloc{[controller release];if(handler)Block_release(handler);[super dealloc];}
@end
@implementation NSRemoteViewController
- (instancetype)initWithNibName:(NSNibName)name bundle:(NSBundle*)bundle{if((self=[super initWithNibName:name bundle:bundle])){_vbIdentifier=[NSUUID.UUID.UUIDString copy];_vbRevision=1;}return self;}
+ (NSXPCInterface*)exportedInterface{return vbHostInterface();}
+ (NSXPCInterface*)serviceViewControllerInterface{return vbSessionInterface();}
+ (void)deferBlockOntoMainThread:(void(^)(void))block{if(block)vbMain(^{vbRequireMain();block();});}
- (NSXPCInterface*)exportedInterface{return[self.class exportedInterface];}
- (NSXPCInterface*)serviceViewControllerInterface{return[self.class serviceViewControllerInterface];}
- (id)exportedObject{if(!_vbHost){_vbHost=[VBHostAdapter new];_vbHost->owner=self;}return _vbHost;}
+ (void)vbRequest:(NSString*)className endpoint:(NSXPCListenerEndpoint*)endpoint bundle:(NSString*)bundle handler:(void(^)(NSRemoteViewController*,NSError*))handler{
 Class remoteClass=self;vbMain(^{VBRequest*request=[VBRequest new];request->handler=handler?Block_copy(handler):nil;@try{vbRequireMain();if(![className isKindOfClass:NSString.class]||!className.length||(!endpoint&&!bundle.length))vbRaise(@"A remote service controller class and endpoint or bundle identifier are required");NSRemoteViewController*c=[[remoteClass alloc]init];request->controller=c;c->_vbClassName=[className copy];c->_vbEndpoint=[endpoint retain];c->_vbBundle=[bundle copy];c->_vbConnection=endpoint?[[NSXPCConnection alloc]initWithListenerEndpoint:endpoint]:[[NSXPCConnection alloc]initWithServiceName:bundle];if(!c->_vbConnection)vbRaise(@"The remote view connection could not be created");id exported=c.exportedObject;NSXPCInterface*exportedPolicy=c.exportedInterface,*servicePolicy=c.serviceViewControllerInterface;if(!exported||!exportedPolicy||!servicePolicy)vbRaise(@"A remote controller must supply actual exported/service protocol interfaces");VBWeakExport*weak=[[[VBWeakExport alloc]initWithTarget:exported interface:exportedPolicy]autorelease];c->_vbConnection.exportedObject=weak;c->_vbConnection.exportedInterface=exportedPolicy;VBWeakBox*box=[VBWeakBox new];box->value=c;uint64_t revision=c->_vbRevision;
 c->_vbConnection.interruptionHandler=^{vbMain(^{NSRemoteViewController*owner=box->value;if(owner&&owner->_vbRevision==revision&&!owner->_vbClosing)[owner viewServiceDidTerminateWithError:vbError(4097,@"The view service process disconnected")];});};c->_vbConnection.invalidationHandler=^{vbMain(^{NSRemoteViewController*owner=box->value;if(owner&&owner->_vbRevision==revision&&!owner->_vbClosing)[owner viewServiceDidTerminateWithError:vbError(4099,@"The view service connection was invalidated")];});};[box release];[c->_vbConnection resume];id<MineVBBroker>broker=[c->_vbConnection mineRemoteObjectProxyForService:vbSlot interface:vbBrokerInterface(servicePolicy) synchronous:NO errorHandler:^(NSError*error){vbMain(^{[request finish:error];});}];NSSize preferred=c->_vbPreferred;
 [broker open:className identifier:c->_vbIdentifier width:preferred.width height:preferred.height scale:1 reply:^(NSDictionary*frame,id<MineVBSession>actor,id custom,NSError*error){vbMain(^{@try{vbRequireMain();NSRemoteViewController*owner=request->controller;if(!owner||request->finished)return;if(error){[request finish:error];return;}if(!actor||!custom)vbRaise(@"The view service did not return real session and exported object proxies");owner->_vbActor=[actor retain];owner->_vbServiceProxy=[custom retain];owner->_vbConnected=YES;[owner vbApply:frame revision:revision];[request finish:nil];}@catch(NSException*e){[request finish:vbError(4099,e.reason)];}});}];
 }@catch(NSException*e){[request finish:vbError(4099,e.reason)];}[request release];});
}
+ (void)requestViewController:(NSString*)className fromServiceListenerEndpoint:(NSXPCListenerEndpoint*)endpoint connectionHandler:(void(^)(NSRemoteViewController*,NSError*))handler{[self vbRequest:className endpoint:endpoint bundle:nil handler:handler];}
+ (void)requestViewController:(NSString*)className fromServiceWithBundleIdentifier:(NSString*)bundle connectionHandler:(void(^)(NSRemoteViewController*,NSError*))handler{[self vbRequest:className endpoint:nil bundle:bundle handler:handler];}
- (void)loadView{vbRequireMain();NSRemoteView*view=[[[NSRemoteView alloc]initWithFrame:NSMakeRect(0,0,_vbPreferred.width,_vbPreferred.height)]autorelease];view->_vbOwner=self;[self setView:view];}
- (void)setView:(NSView*)view{if(view&&![view isKindOfClass:NSRemoteView.class])vbRaise(@"This partial remote controller requires its actual NSRemoteView surface");if(view)((NSRemoteView*)view)->_vbOwner=self;[super setView:view];}
- (NSString*)remoteViewIdentifier{return _vbIdentifier;}
- (NSString*)serviceBundleIdentifier{return _vbBundle;}
- (NSUUID*)serviceInstanceIdentifier{return _vbInstance;}
- (NSString*)serviceViewControllerClassName{return _vbClassName;}
- (NSXPCListenerEndpoint*)serviceListenerEndpoint{return _vbEndpoint;}
- (pid_t)serviceProcessIdentifier{return _vbConnection.processIdentifier;}
- (NSSize)preferredContentSize{return _vbPreferred;}
- (void)setPreferredContentSize:(NSSize)size{vbRequireMain();if(!isfinite(size.width)||!isfinite(size.height)||size.width<0||size.height<0)vbRaise(@"Invalid preferred remote content size");_vbPreferred=size;if(_vbConnected&&size.width>0&&size.height>0){NSRemoteView*view=(id)self.view;double scale=[view->_vbFrame[@"scale"]doubleValue];[self vbResize:size scale:scale>0?scale:1];}}
- (id)serviceViewControllerProxy{return[self serviceViewControllerProxyWithErrorHandler:nil];}
- (id)serviceViewControllerProxyWithErrorHandler:(void(^)(NSError*))handler{if(!_vbConnected||!_vbServiceProxy){NSError*error=vbError(4099,@"The remote service controller is not connected");if(handler){handler(error);return nil;}vbRaise(error.localizedDescription);}return _vbServiceProxy;}
- (void)vbApply:(NSDictionary*)frame revision:(uint64_t)revision{
 vbRequireMain();if(!_vbConnected||_vbClosing||revision!=_vbRevision)return;if(![frame isKindOfClass:NSDictionary.class]||![frame[@"identifier"]isEqual:_vbIdentifier]||![frame[@"class"]isEqual:_vbClassName]||![frame[@"format"]isEqual:@"Mine BGRA8 premultiplied top-down"]||[frame[@"pid"]intValue]!=_vbConnection.processIdentifier)vbRaise(@"A remote frame does not belong to this controller/session");NSUUID*instance=[[[NSUUID alloc]initWithUUIDString:frame[@"instance"]]autorelease];if(!instance||(_vbInstance&&![_vbInstance isEqual:instance]))vbRaise(@"A remote frame belongs to a different service instance");NSUInteger width=[frame[@"width"]unsignedIntegerValue],height=[frame[@"height"]unsignedIntegerValue];double logicalWidth=[frame[@"logicalWidth"]doubleValue],logicalHeight=[frame[@"logicalHeight"]doubleValue],scale=[frame[@"scale"]doubleValue];NSData*pixels=frame[@"pixels"];if(!vbSize(logicalWidth,logicalHeight,scale)||width!=(NSUInteger)ceil(logicalWidth*scale)||height!=(NSUInteger)ceil(logicalHeight*scale)||![pixels isKindOfClass:NSData.class]||pixels.length!=width*height*4)vbRaise(@"Invalid remote CPU frame layout");NSRemoteView*view=(NSRemoteView*)self.view;uint64_t sequence=[frame[@"sequence"]unsignedLongLongValue];if(sequence<=view->_vbSequence)return;if(!_vbInstance)_vbInstance=[instance retain];if(!_vbBundle.length){[_vbBundle release];_vbBundle=[frame[@"bundle"]copy];}NSImage*image=[NSImage mineImageWithPremultipliedPixels:pixels.bytes width:width height:height];if(!image)vbRaise(@"The existing AppKit CPU image renderer rejected the remote frame");image.size=NSMakeSize(logicalWidth,logicalHeight);[view->_vbImage release];view->_vbImage=[image retain];[view->_vbFrame release];view->_vbFrame=[frame copy];view->_vbSequence=sequence;view->_vbValid=YES;view->_vbFlipped=[frame[@"flipped"]boolValue];view->_vbApplying=YES;@try{[view setFrameSize:NSMakeSize(logicalWidth,logicalHeight)];}@finally{view->_vbApplying=NO;}[view setNeedsDisplay:YES];
}
- (void)vbResize:(NSSize)size scale:(CGFloat)scale{vbRequireMain();if(!_vbConnected||!_vbActor)return;uint64_t revision=_vbRevision;VBWeakBox*box=[VBWeakBox new];box->value=self;[_vbActor resizeWidth:size.width height:size.height scale:scale reply:^(NSDictionary*frame,NSError*error){vbMain(^{NSRemoteViewController*owner=box->value;if(!owner||owner->_vbRevision!=revision||!owner->_vbConnected)return;@try{if(error)[owner viewServiceDidTerminateWithError:error];else[owner vbApply:frame revision:revision];}@catch(NSException*e){[owner viewServiceDidTerminateWithError:vbError(4099,e.reason)];}});}];[box release];}
- (void)vbPointer:(NSEvent*)event{vbRequireMain();if(!_vbConnected||!_vbActor)return;NSRemoteView*view=(id)self.view;NSPoint point=[view convertPoint:event.locationInWindow fromView:nil];uint64_t revision=_vbRevision;VBWeakBox*box=[VBWeakBox new];box->value=self;[_vbActor pointer:(uint32_t)event.type x:point.x y:point.y modifiers:event.modifierFlags reply:^(NSDictionary*frame,NSError*error){vbMain(^{NSRemoteViewController*owner=box->value;if(!owner||owner->_vbRevision!=revision||!owner->_vbConnected)return;@try{if(error)[owner viewServiceDidTerminateWithError:error];else[owner vbApply:frame revision:revision];}@catch(NSException*e){[owner viewServiceDidTerminateWithError:vbError(4099,e.reason)];}});}];[box release];}
- (void)vbVisible:(BOOL)visible{vbRequireMain();if(!_vbConnected||!_vbActor)return;VBWeakBox*box=[VBWeakBox new];box->value=self;uint64_t revision=_vbRevision;[_vbActor visible:visible reply:^(NSError*error){if(error)vbMain(^{NSRemoteViewController*owner=box->value;if(owner&&owner->_vbRevision==revision)[owner viewServiceDidTerminateWithError:error];});}];[box release];}
- (void)viewWillAppear{[super viewWillAppear];[self vbVisible:YES];}
- (void)viewWillDisappear{[super viewWillDisappear];[self vbVisible:NO];}
- (void)disconnect{vbRequireMain();if(_vbClosing)return;_vbClosing=YES;_vbConnected=NO;_vbRevision++;if(self.isViewLoaded){NSRemoteView*view=(id)self.view;view->_vbValid=NO;[view setNeedsDisplay:YES];}NSXPCConnection*c=_vbConnection;_vbConnection=nil;[c invalidate];[_vbActor release];_vbActor=nil;[_vbServiceProxy release];_vbServiceProxy=nil;[c release];}
- (void)viewServiceDidTerminateWithError:(NSError*)error{vbRequireMain();[_vbLastError release];_vbLastError=[error retain];[self disconnect];[NSNotificationCenter.defaultCenter postNotificationName:@"MineRemoteViewServiceDidTerminate" object:self userInfo:error?@{@"error":error}:nil];}
- (void)dealloc{if(!_vbClosing)[self disconnect];[_vbHost release];[_vbIdentifier release];[_vbClassName release];[_vbBundle release];[_vbInstance release];[_vbEndpoint release];[_vbLastError release];[super dealloc];}
@end
@implementation NSRemoteView
- (BOOL)isFlipped{return _vbFlipped;}
- (BOOL)isValid{return _vbValid&&_vbOwner&&_vbOwner->_vbConnected;}
- (BOOL)acceptsFirstResponder{return self.isValid;}
- (void)drawRect:(NSRect)dirty{(void)dirty;if(_vbImage&&self.isValid)[_vbImage drawInRect:self.bounds fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];}
- (void)setFrame:(NSRect)frame{NSSize old=self.frame.size;[super setFrame:frame];if(!_vbApplying&&self.isValid&&!NSEqualSizes(old,frame.size)){CGFloat scale=self.window?self.window.backingScaleFactor:[_vbFrame[@"scale"]doubleValue];[_vbOwner vbResize:frame.size scale:scale>0?scale:1];}}
- (void)viewDidMoveToWindow{[super viewDidMoveToWindow];if(self.isValid){[_vbOwner vbVisible:self.window!=nil&&!self.isHiddenOrHasHiddenAncestor];if(self.window)[_vbOwner vbResize:self.bounds.size scale:self.window.backingScaleFactor];}}
- (void)mouseDown:(NSEvent*)event{[_vbOwner vbPointer:event];}
- (void)mouseUp:(NSEvent*)event{[_vbOwner vbPointer:event];}
- (void)mouseMoved:(NSEvent*)event{[_vbOwner vbPointer:event];}
- (void)mouseDragged:(NSEvent*)event{[_vbOwner vbPointer:event];}
- (NSString*)serviceName{return _vbOwner?_vbOwner.serviceBundleIdentifier:_vbServiceName;}
- (void)setServiceName:(NSString*)name{[_vbServiceName release];_vbServiceName=[name copy];}
- (NSString*)serviceSubclassName{return _vbOwner?_vbOwner.serviceViewControllerClassName:_vbServiceClass;}
- (void)setServiceSubclassName:(NSString*)name{[_vbServiceClass release];_vbServiceClass=[name copy];}
- (NSXPCListenerEndpoint*)serviceListenerEndpoint{return _vbOwner?_vbOwner.serviceListenerEndpoint:_vbListener;}
- (void)setServiceListenerEndpoint:(NSXPCListenerEndpoint*)endpoint{[_vbListener release];_vbListener=[endpoint retain];}
- (id)serviceViewControllerProxy{return[self serviceViewControllerProxyWithErrorHandler:nil];}
- (id)serviceViewControllerProxyWithErrorHandler:(void(^)(NSError*))handler{if(_vbOwner)return[_vbOwner serviceViewControllerProxyWithErrorHandler:handler];NSError*error=vbError(4099,@"An independently configured remote view has no controller session yet");if(handler){handler(error);return nil;}vbRaise(error.localizedDescription);return nil;}
- (void)invalidate{vbRequireMain();[_vbOwner disconnect];_vbValid=NO;}
- (void)dealloc{[_vbImage release];[_vbFrame release];[_vbServiceName release];[_vbServiceClass release];[_vbListener release];[super dealloc];}
@end
