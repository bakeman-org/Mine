/* SPDX-License-Identifier: MIT -- Mine independent scene data and geometry. */
#import <SceneKit/SceneKit.h>
#include <math.h>
#include <string.h>
#include <pthread.h>
#include <Block.h>
NSString *const SCNErrorDomain=@"SCNErrorDomain";
SCNLightingModel const SCNLightingModelConstant=@"SCNLightingModelConstant",SCNLightingModelLambert=@"SCNLightingModelLambert",SCNLightingModelBlinn=@"SCNLightingModelBlinn",SCNLightingModelPhysicallyBased=@"SCNLightingModelPhysicallyBased";
const SCNVector3 SCNVector3Zero={0,0,0};
const SCNMatrix4 SCNMatrix4Identity={1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1};
static void invalid(NSString*s){[[NSException exceptionWithName:NSInvalidArgumentException reason:s userInfo:nil]raise];}
static void finiteValue(double x){if(!isfinite(x))invalid(@"SceneKit value must be finite");}
static void nonnegative(double x){finiteValue(x);if(x<0)invalid(@"SceneKit size must be nonnegative");}
static void unitValue(double x){finiteValue(x);if(x<0||x>1)invalid(@"SceneKit opacity must be in [0,1]");}
static void vectorValue(SCNVector3 v){finiteValue(v.x);finiteValue(v.y);finiteValue(v.z);}
SCNMatrix4 SCNMatrix4MakeTranslation(SCNFloat x,SCNFloat y,SCNFloat z){SCNMatrix4 m=SCNMatrix4Identity;m.m41=x;m.m42=y;m.m43=z;return m;}
SCNMatrix4 SCNMatrix4MakeScale(SCNFloat x,SCNFloat y,SCNFloat z){SCNMatrix4 m=SCNMatrix4Identity;m.m11=x;m.m22=y;m.m33=z;return m;}
SCNMatrix4 SCNMatrix4Mult(SCNMatrix4 a,SCNMatrix4 b){SCNMatrix4 c={0};SCNFloat*o=(SCNFloat*)&c,*x=(SCNFloat*)&a,*y=(SCNFloat*)&b;for(int col=0;col<4;col++)for(int row=0;row<4;row++)for(int k=0;k<4;k++)o[col*4+row]+=x[k*4+row]*y[col*4+k];return c;}
BOOL SCNVector3EqualToVector3(SCNVector3 a,SCNVector3 b){return a.x==b.x&&a.y==b.y&&a.z==b.z;}
SCNVector3 MineSCNTransformPoint(SCNMatrix4 m,SCNVector3 p){double w=m.m14*p.x+m.m24*p.y+m.m34*p.z+m.m44;if(!isfinite(w)||fabs(w)<1e-30)invalid(@"Singular SceneKit homogeneous point");return SCNVector3Make((m.m11*p.x+m.m21*p.y+m.m31*p.z+m.m41)/w,(m.m12*p.x+m.m22*p.y+m.m32*p.z+m.m42)/w,(m.m13*p.x+m.m23*p.y+m.m33*p.z+m.m43)/w);}
SCNMatrix4 MineSCNInverse(SCNMatrix4 m){double a[4][8];double*v=(double*)&m;for(int r=0;r<4;r++)for(int c=0;c<8;c++)a[r][c]=c<4?v[c*4+r]:(c-4==r);for(int p=0;p<4;p++){int best=p;for(int r=p+1;r<4;r++)if(fabs(a[r][p])>fabs(a[best][p]))best=r;if(fabs(a[best][p])<1e-30)invalid(@"SceneKit transform is singular");for(int c=0;c<8;c++){double tmp=a[p][c];a[p][c]=a[best][c];a[best][c]=tmp;}double div=a[p][p];for(int c=0;c<8;c++)a[p][c]/=div;for(int r=0;r<4;r++)if(r!=p){double factor=a[r][p];for(int c=0;c<8;c++)a[r][c]-=factor*a[p][c];}}SCNMatrix4 out;v=(double*)&out;for(int r=0;r<4;r++)for(int c=0;c<4;c++)v[c*4+r]=a[r][c+4];return out;}
@implementation SCNMaterialProperty
@synthesize contents=_contents,intensity=_intensity;
- (instancetype)init{if((self=[super init]))_intensity=1;return self;}
- (void)setIntensity:(CGFloat)x{nonnegative(x);_intensity=x;}
- (id)copyWithZone:(NSZone*)zone{SCNMaterialProperty*p=[[[self class]allocWithZone:zone]init];p.contents=self.contents;p.intensity=self.intensity;return p;}
- (void)dealloc{[_contents release];[super dealloc];}
@end
@implementation SCNMaterial
@synthesize name=_name,lightingModelName=_lightingModelName,diffuse=_diffuse,ambient=_ambient,specular=_specular,emission=_emission,transparent=_transparent,reflective=_reflective,metalness=_metalness,roughness=_roughness;
@synthesize transparency=_transparency,fresnelExponent=_fresnelExponent,doubleSided=_doubleSided,litPerPixel=_litPerPixel,locksAmbientWithDiffuse=_locksAmbientWithDiffuse,writesToDepthBuffer=_writesToDepthBuffer,readsFromDepthBuffer=_readsFromDepthBuffer,cullMode=_cullMode,transparencyMode=_transparencyMode;
+ (instancetype)material{return [[[self alloc]init]autorelease];}
- (instancetype)init{if((self=[super init])){_lightingModelName=[SCNLightingModelBlinn copy];_diffuse=[SCNMaterialProperty new];_ambient=[SCNMaterialProperty new];_specular=[SCNMaterialProperty new];_emission=[SCNMaterialProperty new];_transparent=[SCNMaterialProperty new];_reflective=[SCNMaterialProperty new];_metalness=[SCNMaterialProperty new];_roughness=[SCNMaterialProperty new];_diffuse.contents=[NSColor whiteColor];_ambient.contents=[NSColor blackColor];_specular.contents=[NSColor blackColor];_emission.contents=[NSColor blackColor];_transparent.contents=[NSColor whiteColor];_reflective.contents=[NSColor blackColor];_metalness.contents=@0;_roughness.contents=@1;_transparency=1;_litPerPixel=YES;_locksAmbientWithDiffuse=YES;_readsFromDepthBuffer=YES;_writesToDepthBuffer=YES;_fresnelExponent=1;}return self;}
- (void)setTransparency:(CGFloat)v{unitValue(v);_transparency=v;}
- (void)setCullMode:(SCNCullMode)v{if(v<0||v>1)invalid(@"Unknown SceneKit cull mode");_cullMode=v;}
- (void)setTransparencyMode:(SCNTransparencyMode)v{if(v<0||v>4)invalid(@"Unknown SceneKit transparency mode");_transparencyMode=v;}
- (void)setFresnelExponent:(CGFloat)v{nonnegative(v);_fresnelExponent=v;}
- (id)copyWithZone:(NSZone*)zone{SCNMaterial*m=[[[self class]allocWithZone:zone]init];m.name=self.name;m.lightingModelName=self.lightingModelName;
#define COPY_PROPERTY(k) [m->_##k release];m->_##k=[_##k copy];
 COPY_PROPERTY(diffuse) COPY_PROPERTY(ambient) COPY_PROPERTY(specular) COPY_PROPERTY(emission) COPY_PROPERTY(transparent) COPY_PROPERTY(reflective) COPY_PROPERTY(metalness) COPY_PROPERTY(roughness)
#undef COPY_PROPERTY
 m.transparency=_transparency;m.fresnelExponent=_fresnelExponent;m.doubleSided=_doubleSided;m.litPerPixel=_litPerPixel;m.locksAmbientWithDiffuse=_locksAmbientWithDiffuse;m.writesToDepthBuffer=_writesToDepthBuffer;m.readsFromDepthBuffer=_readsFromDepthBuffer;m.cullMode=_cullMode;m.transparencyMode=_transparencyMode;return m;}
- (void)dealloc{[_name release];[_lightingModelName release];[_diffuse release];[_ambient release];[_specular release];[_emission release];[_transparent release];[_reflective release];[_metalness release];[_roughness release];[super dealloc];}
@end
@implementation SCNGeometry
@synthesize name=_name,materials=_materials;
- (instancetype)init{if((self=[super init]))_materials=[@[SCNMaterial.material]copy];return self;}
- (void)setMaterials:(NSArray*)a{for(id x in a)if(![x isKindOfClass:SCNMaterial.class])invalid(@"SceneKit materials must contain SCNMaterial");NSArray*c=[a copy];[_materials release];_materials=c;}
- (SCNMaterial*)firstMaterial{return _materials.count?_materials[0]:nil;}
- (void)setFirstMaterial:(SCNMaterial*)m{if(m&&![m isKindOfClass:SCNMaterial.class])invalid(@"Expected SCNMaterial");NSMutableArray*a=[NSMutableArray arrayWithArray:_materials?:@[]];if(m){if(a.count)[a replaceObjectAtIndex:0 withObject:m];else[a addObject:m];}else if(a.count)[a removeObjectAtIndex:0];self.materials=a;}
- (BOOL)getBoundingBoxMin:(SCNVector3*)min max:(SCNVector3*)max{return NO;}
- (id)copyWithZone:(NSZone*)z{SCNGeometry*g=[[[self class]allocWithZone:z]init];g.name=self.name;g.materials=self.materials;return g;}
- (void)dealloc{[_name release];[_materials release];[super dealloc];}
@end
@implementation SCNBox
@synthesize width=_width,height=_height,length=_length,chamferRadius=_chamferRadius,widthSegmentCount=_widthSegmentCount,heightSegmentCount=_heightSegmentCount,lengthSegmentCount=_lengthSegmentCount,chamferSegmentCount=_chamferSegmentCount;
+ (instancetype)boxWithWidth:(CGFloat)w height:(CGFloat)h length:(CGFloat)l chamferRadius:(CGFloat)r{SCNBox*b=[[[self alloc]init]autorelease];b.width=w;b.height=h;b.length=l;b.chamferRadius=r;return b;}
- (instancetype)init{if((self=[super init])){_width=_height=_length=1;_widthSegmentCount=_heightSegmentCount=_lengthSegmentCount=_chamferSegmentCount=1;}return self;}
#define SIZE_SETTER(Name,key) - (void)set##Name:(CGFloat)v{nonnegative(v);_##key=v;}
SIZE_SETTER(Width,width) SIZE_SETTER(Height,height) SIZE_SETTER(Length,length) SIZE_SETTER(ChamferRadius,chamferRadius)
#define SEG_SETTER(Name,key) - (void)set##Name:(NSInteger)v{if(v<1||v>256)invalid(@"SceneKit segment count outside supported 1..256");_##key=v;}
SEG_SETTER(WidthSegmentCount,widthSegmentCount) SEG_SETTER(HeightSegmentCount,heightSegmentCount) SEG_SETTER(LengthSegmentCount,lengthSegmentCount) SEG_SETTER(ChamferSegmentCount,chamferSegmentCount)
- (BOOL)getBoundingBoxMin:(SCNVector3*)a max:(SCNVector3*)b{if(a)*a=SCNVector3Make(-_width/2,-_height/2,-_length/2);if(b)*b=SCNVector3Make(_width/2,_height/2,_length/2);return YES;}
- (id)copyWithZone:(NSZone*)z{SCNBox*b=[super copyWithZone:z];b.width=_width;b.height=_height;b.length=_length;b.chamferRadius=_chamferRadius;b.widthSegmentCount=_widthSegmentCount;b.heightSegmentCount=_heightSegmentCount;b.lengthSegmentCount=_lengthSegmentCount;b.chamferSegmentCount=_chamferSegmentCount;return b;}
@end
@implementation SCNSphere
@synthesize radius=_radius,segmentCount=_segmentCount,geodesic=_geodesic;
+ (instancetype)sphereWithRadius:(CGFloat)r{SCNSphere*s=[[[self alloc]init]autorelease];s.radius=r;return s;}
- (instancetype)init{if((self=[super init])){_radius=.5;_segmentCount=48;}return self;}
SIZE_SETTER(Radius,radius)
- (void)setSegmentCount:(NSInteger)v{if(v<3||v>256)invalid(@"Sphere segment count outside supported 3..256");_segmentCount=v;}
- (BOOL)getBoundingBoxMin:(SCNVector3*)a max:(SCNVector3*)b{if(a)*a=SCNVector3Make(-_radius,-_radius,-_radius);if(b)*b=SCNVector3Make(_radius,_radius,_radius);return YES;}
- (id)copyWithZone:(NSZone*)z{SCNSphere*s=[super copyWithZone:z];s.radius=_radius;s.segmentCount=_segmentCount;s.geodesic=_geodesic;return s;}
@end
@implementation SCNCamera
@synthesize fieldOfView=_fieldOfView,focalLength=_focalLength,sensorHeight=_sensorHeight,orthographicScale=_orthographicScale,zNear=_zNear,zFar=_zFar,usesOrthographicProjection=_usesOrthographicProjection,automaticallyAdjustsZRange=_automaticallyAdjustsZRange;
+ (instancetype)camera{return [[[self alloc]init]autorelease];}
- (instancetype)init{if((self=[super init])){_fieldOfView=60;_sensorHeight=24;_focalLength=24/(2*tan(3.14159265358979323846/6));_orthographicScale=1;_zNear=1;_zFar=100;}return self;}
- (void)setFieldOfView:(CGFloat)v{if(!isfinite(v)||v<=0||v>=180)invalid(@"Camera field of view must be in (0,180)");_fieldOfView=v;_focalLength=_sensorHeight/(2*tan(v*3.14159265358979323846/360));}
- (void)setFocalLength:(CGFloat)v{if(!isfinite(v)||v<=0)invalid(@"Camera focal length must be positive");_focalLength=v;_fieldOfView=2*atan(_sensorHeight/(2*v))*180/3.14159265358979323846;}
- (void)setSensorHeight:(CGFloat)v{if(!isfinite(v)||v<=0)invalid(@"Camera sensor height must be positive");_sensorHeight=v;self.focalLength=_focalLength;}
- (void)setZNear:(double)v{if(!isfinite(v)||v<=0)invalid(@"Camera near must be positive");_zNear=v;}
- (void)setZFar:(double)v{if(!isfinite(v)||v<=0)invalid(@"Camera far must be positive");_zFar=v;}
- (void)setOrthographicScale:(CGFloat)v{if(!isfinite(v)||v<=0)invalid(@"Camera orthographic scale must be positive");_orthographicScale=v;}
- (id)copyWithZone:(NSZone*)z{SCNCamera*c=[[[self class]allocWithZone:z]init];c.sensorHeight=_sensorHeight;c.focalLength=_focalLength;c.orthographicScale=_orthographicScale;c.zNear=_zNear;c.zFar=_zFar;c.usesOrthographicProjection=_usesOrthographicProjection;c.automaticallyAdjustsZRange=_automaticallyAdjustsZRange;return c;}
@end
NSString *const SCNLightTypeAmbient=@"ambient",*const SCNLightTypeDirectional=@"directional",*const SCNLightTypeOmni=@"omni",*const SCNLightTypeSpot=@"spot";
@implementation SCNLight
@synthesize type=_type,color=_color,intensity=_intensity;
+ (instancetype)light{return [[[self alloc]init]autorelease];}
- (instancetype)init{if((self=[super init])){_type=[SCNLightTypeOmni copy];_color=[[NSColor whiteColor]retain];_intensity=1000;}return self;}
- (void)setIntensity:(CGFloat)v{nonnegative(v);_intensity=v;}
- (id)copyWithZone:(NSZone*)zone{SCNLight*l=[[[self class]allocWithZone:zone]init];l.type=_type;l.color=_color;l.intensity=_intensity;return l;}
- (void)dealloc{[_type release];[_color release];[super dealloc];}
@end
@implementation SCNNode
@synthesize name=_name,geometry=_geometry,camera=_camera,light=_light,parentNode=_parentNode,position=_position,eulerAngles=_eulerAngles,scale=_scale,renderingOrder=_renderingOrder,hidden=_hidden,opacity=_opacity;
+ (instancetype)node{return [[[self alloc]init]autorelease];}
+ (instancetype)nodeWithGeometry:(SCNGeometry*)g{SCNNode*n=self.node;n.geometry=g;return n;}
- (instancetype)init{if((self=[super init])){_children=[NSMutableArray new];_scale=SCNVector3Make(1,1,1);_opacity=1;}return self;}
- (NSArray*)childNodes{return [[_children copy]autorelease];}
- (void)setPosition:(SCNVector3)v{vectorValue(v);_position=v;}
- (void)setEulerAngles:(SCNVector3)v{vectorValue(v);_eulerAngles=v;}
- (void)setScale:(SCNVector3)v{vectorValue(v);_scale=v;}
- (void)setOpacity:(CGFloat)v{unitValue(v);_opacity=v;}
- (void)setGeometry:(SCNGeometry*)v{if(v&&![v isKindOfClass:SCNGeometry.class])invalid(@"Expected SCNGeometry");[v retain];[_geometry release];_geometry=v;}
- (void)setCamera:(SCNCamera*)v{if(v&&![v isKindOfClass:SCNCamera.class])invalid(@"Expected SCNCamera");[v retain];[_camera release];_camera=v;}
- (void)setLight:(SCNLight*)v{if(v&&![v isKindOfClass:SCNLight.class])invalid(@"Expected SCNLight");[v retain];[_light release];_light=v;}
- (void)addChildNode:(SCNNode*)n{[self insertChildNode:n atIndex:_children.count];}
- (void)insertChildNode:(SCNNode*)n atIndex:(NSUInteger)i{if(!n||![n isKindOfClass:SCNNode.class]||i>_children.count)invalid(@"Invalid scene child/index");for(SCNNode*p=self;p;p=p.parentNode)if(p==n)invalid(@"Scene graph cannot contain a cycle");[n retain];if(n->_parentNode==self){NSUInteger old=[_children indexOfObjectIdenticalTo:n];if(old<i)i--;}[n removeFromParentNode];[_children insertObject:n atIndex:i];n->_parentNode=self;[n release];}
- (void)removeFromParentNode{if(!_parentNode)return;[self retain];SCNNode*p=_parentNode;_parentNode=nil;[p->_children removeObjectIdenticalTo:self];[self autorelease];}
- (SCNNode*)childNodeWithName:(NSString*)name recursively:(BOOL)recurse{for(SCNNode*n in _children){if([n.name isEqualToString:name])return n;if(recurse){SCNNode*r=[n childNodeWithName:name recursively:YES];if(r)return r;}}return nil;}
- (SCNMatrix4)transform{double x=_eulerAngles.x,y=_eulerAngles.y,z=_eulerAngles.z;SCNMatrix4 rx=SCNMatrix4Identity,ry=rx,rz=rx;rx.m22=cos(x);rx.m23=sin(x);rx.m32=-sin(x);rx.m33=cos(x);ry.m11=cos(y);ry.m13=-sin(y);ry.m31=sin(y);ry.m33=cos(y);rz.m11=cos(z);rz.m12=sin(z);rz.m21=-sin(z);rz.m22=cos(z);return SCNMatrix4Mult(SCNMatrix4MakeTranslation(_position.x,_position.y,_position.z),SCNMatrix4Mult(rx,SCNMatrix4Mult(ry,SCNMatrix4Mult(rz,SCNMatrix4MakeScale(_scale.x,_scale.y,_scale.z)))));}
- (SCNMatrix4)worldTransform{return _parentNode?SCNMatrix4Mult(_parentNode.worldTransform,self.transform):self.transform;}
- (SCNVector3)worldPosition{return MineSCNTransformPoint(self.worldTransform,SCNVector3Zero);}
- (SCNVector3)convertPosition:(SCNVector3)p toNode:(SCNNode*)n{vectorValue(p);p=MineSCNTransformPoint(self.worldTransform,p);return n?MineSCNTransformPoint(MineSCNInverse(n.worldTransform),p):p;}
- (SCNVector3)convertPosition:(SCNVector3)p fromNode:(SCNNode*)n{vectorValue(p);if(n)p=MineSCNTransformPoint(n.worldTransform,p);return MineSCNTransformPoint(MineSCNInverse(self.worldTransform),p);}
- (SCNNode*)clone{return [[self copy]autorelease];}
- (id)copyWithZone:(NSZone*)z{SCNNode*n=[[[self class]allocWithZone:z]init];n.name=_name;n.geometry=_geometry;n.camera=_camera;n.light=_light;n.position=_position;n.eulerAngles=_eulerAngles;n.scale=_scale;n.renderingOrder=_renderingOrder;n.hidden=_hidden;n.opacity=_opacity;for(SCNNode*c in _children)[n addChildNode:c.clone];return n;}
- (void)dealloc{for(SCNNode*c in _children)c->_parentNode=nil;[_children release];[_name release];[_geometry release];[_camera release];[_light release];[super dealloc];}
@end
@implementation SCNScene
@synthesize rootNode=_rootNode,background=_background,lightingEnvironment=_lightingEnvironment;
+ (instancetype)scene{return [[[self alloc]init]autorelease];}
- (instancetype)init{if((self=[super init])){_rootNode=[SCNNode new];_background=[SCNMaterialProperty new];_lightingEnvironment=[SCNMaterialProperty new];}return self;}
+ (instancetype)sceneWithURL:(NSURL*)url options:(NSDictionary*)options error:(NSError**)error{if(error)*error=[NSError errorWithDomain:SCNErrorDomain code:1 userInfo:@{NSLocalizedDescriptionKey:@"SceneKit .scn/DAE scene decoding is not implemented"}];return nil;}
- (void)dealloc{[_rootNode release];[_background release];[_lightingEnvironment release];[super dealloc];}
@end
/* Immediate transactions are thread-local. Animation is explicitly rejected. */
@interface MineSCNTransactionState:NSObject {@public BOOL disabled;void(^completion)(void);}
@end
@implementation MineSCNTransactionState
- (void)dealloc{if(completion)Block_release(completion);[super dealloc];}
@end
static pthread_key_t txKey;static pthread_once_t txOnce=PTHREAD_ONCE_INIT;
static void txDestroy(void*p){[(id)p release];}
static void txInit(void){pthread_key_create(&txKey,txDestroy);}
static NSMutableArray*txStack(void){pthread_once(&txOnce,txInit);NSMutableArray*a=pthread_getspecific(txKey);if(!a){a=[NSMutableArray new];pthread_setspecific(txKey,a);}return a;}
static MineSCNTransactionState*txState(void){NSMutableArray*a=txStack();return a.count?[a lastObject]:nil;}
@implementation SCNTransaction
+ (void)begin{MineSCNTransactionState*s=[MineSCNTransactionState new];s->disabled=txState()?txState()->disabled:NO;[txStack()addObject:s];[s release];}
+ (void)commit{NSMutableArray*a=txStack();if(!a.count)invalid(@"SceneKit transaction commit without begin");MineSCNTransactionState*s=[[a lastObject]retain];[a removeLastObject];@try{if(s->completion)s->completion();}@finally{[s release];}}
+ (void)flush{if(txStack().count)invalid(@"Explicit SceneKit transactions must be committed before flush");}
+ (CFTimeInterval)animationDuration{return 0;}
+ (void)setAnimationDuration:(CFTimeInterval)x{if(!isfinite(x)||x!=0)invalid(@"Animated SceneKit transactions are not implemented; only duration zero is supported");}
+ (BOOL)disableActions{return txState()?txState()->disabled:NO;}
+ (void)setDisableActions:(BOOL)x{if(!txState())invalid(@"Begin a SceneKit transaction before setting action state");txState()->disabled=x;}
+ (void(^)(void))completionBlock{return txState()?txState()->completion:nil;}
+ (void)setCompletionBlock:(void(^)(void))b{MineSCNTransactionState*s=txState();if(!s)invalid(@"Begin a SceneKit transaction before setting completion");void(^copy)(void)=b?Block_copy(b):NULL;if(s->completion)Block_release(s->completion);s->completion=copy;}
@end
