/* SPDX-License-Identifier: MIT -- independent macOS SceneKit public subset. */
#pragma once
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
typedef CGFloat SCNFloat;
typedef struct SCNVector3 { SCNFloat x,y,z; } SCNVector3;
typedef struct SCNVector4 { SCNFloat x,y,z,w; } SCNVector4;
typedef struct SCNMatrix4 { SCNFloat m11,m12,m13,m14,m21,m22,m23,m24,m31,m32,m33,m34,m41,m42,m43,m44; } SCNMatrix4;
static inline SCNVector3 SCNVector3Make(SCNFloat x,SCNFloat y,SCNFloat z){return (SCNVector3){x,y,z};}
FOUNDATION_EXPORT const SCNVector3 SCNVector3Zero;
FOUNDATION_EXPORT const SCNMatrix4 SCNMatrix4Identity;
FOUNDATION_EXPORT SCNMatrix4 SCNMatrix4MakeTranslation(SCNFloat x,SCNFloat y,SCNFloat z);
FOUNDATION_EXPORT SCNMatrix4 SCNMatrix4MakeScale(SCNFloat x,SCNFloat y,SCNFloat z);
FOUNDATION_EXPORT SCNMatrix4 SCNMatrix4Mult(SCNMatrix4 a,SCNMatrix4 b);
FOUNDATION_EXPORT BOOL SCNVector3EqualToVector3(SCNVector3 a,SCNVector3 b);
typedef NSString *SCNLightingModel;
FOUNDATION_EXPORT SCNLightingModel const SCNLightingModelConstant,SCNLightingModelLambert,SCNLightingModelBlinn,SCNLightingModelPhysicallyBased;
FOUNDATION_EXPORT NSString *const SCNErrorDomain;
typedef NSInteger SCNCullMode,SCNTransparencyMode;
enum {SCNCullModeBack=0,SCNCullModeFront=1,SCNTransparencyModeAOne=0,SCNTransparencyModeRGBZero=1};
@class SCNGeometry,SCNCamera,SCNNode,SCNScene;
@interface SCNMaterialProperty : NSObject <NSCopying> { id _contents;CGFloat _intensity; }
@property(nonatomic,retain) id contents;
@property(nonatomic) CGFloat intensity;
@end
@interface SCNMaterial : NSObject <NSCopying> {
 NSString *_name,*_lightingModelName;SCNMaterialProperty *_diffuse,*_ambient,*_specular,*_emission,*_transparent,*_reflective,*_metalness,*_roughness;
 CGFloat _transparency,_fresnelExponent;BOOL _doubleSided,_litPerPixel,_locksAmbientWithDiffuse,_writesToDepthBuffer,_readsFromDepthBuffer;NSInteger _cullMode,_transparencyMode;
}
+ (instancetype)material;
@property(nonatomic,copy) NSString *name;
@property(nonatomic,copy) SCNLightingModel lightingModelName;
@property(nonatomic,readonly) SCNMaterialProperty *diffuse,*ambient,*specular,*emission,*transparent,*reflective,*metalness,*roughness;
@property(nonatomic) CGFloat transparency,fresnelExponent;
@property(nonatomic,getter=isDoubleSided) BOOL doubleSided;
@property(nonatomic,getter=isLitPerPixel) BOOL litPerPixel;
@property(nonatomic) BOOL locksAmbientWithDiffuse,writesToDepthBuffer,readsFromDepthBuffer;
@property(nonatomic) SCNCullMode cullMode;
@property(nonatomic) SCNTransparencyMode transparencyMode;
@end
@interface SCNGeometry : NSObject <NSCopying> { NSString *_name;NSArray *_materials; }
@property(nonatomic,copy) NSString *name;
@property(nonatomic,copy) NSArray *materials;
@property(nonatomic,retain) SCNMaterial *firstMaterial;
- (BOOL)getBoundingBoxMin:(SCNVector3 *)min max:(SCNVector3 *)max;
@end
@interface SCNBox : SCNGeometry { CGFloat _width,_height,_length,_chamferRadius;NSInteger _widthSegmentCount,_heightSegmentCount,_lengthSegmentCount,_chamferSegmentCount; }
+ (instancetype)boxWithWidth:(CGFloat)width height:(CGFloat)height length:(CGFloat)length chamferRadius:(CGFloat)radius;
@property(nonatomic) CGFloat width,height,length,chamferRadius;
@property(nonatomic) NSInteger widthSegmentCount,heightSegmentCount,lengthSegmentCount,chamferSegmentCount;
@end
@interface SCNSphere : SCNGeometry { CGFloat _radius;NSInteger _segmentCount;BOOL _geodesic; }
+ (instancetype)sphereWithRadius:(CGFloat)radius;
@property(nonatomic) CGFloat radius;
@property(nonatomic) NSInteger segmentCount;
@property(nonatomic,getter=isGeodesic) BOOL geodesic;
@end
@interface SCNCamera : NSObject <NSCopying> { CGFloat _fieldOfView,_focalLength,_sensorHeight,_orthographicScale;double _zNear,_zFar;BOOL _usesOrthographicProjection,_automaticallyAdjustsZRange; }
+ (instancetype)camera;
@property(nonatomic) CGFloat fieldOfView,focalLength,sensorHeight,orthographicScale;
@property(nonatomic) double zNear,zFar;
@property(nonatomic) BOOL usesOrthographicProjection,automaticallyAdjustsZRange;
@end
FOUNDATION_EXPORT NSString *const SCNLightTypeAmbient,*const SCNLightTypeDirectional,*const SCNLightTypeOmni,*const SCNLightTypeSpot;
@interface SCNLight : NSObject <NSCopying> { NSString *_type;id _color;CGFloat _intensity; }
+ (instancetype)light;
@property(nonatomic,copy) NSString *type;
@property(nonatomic,retain) id color;
@property(nonatomic) CGFloat intensity;
@end
@interface SCNNode : NSObject <NSCopying> {
 NSString *_name;SCNGeometry *_geometry;SCNCamera *_camera;SCNLight *_light;SCNNode *_parentNode;NSMutableArray *_children;SCNVector3 _position,_eulerAngles,_scale;NSInteger _renderingOrder;BOOL _hidden;CGFloat _opacity;
}
+ (instancetype)node;
+ (instancetype)nodeWithGeometry:(SCNGeometry *)geometry;
@property(nonatomic,copy) NSString *name;
@property(nonatomic,retain) SCNGeometry *geometry;
@property(nonatomic,retain) SCNCamera *camera;
@property(nonatomic,retain) SCNLight *light;
@property(nonatomic,readonly,assign) SCNNode *parentNode;
@property(nonatomic,readonly,copy) NSArray *childNodes;
@property(nonatomic) SCNVector3 position,eulerAngles,scale;
@property(nonatomic,readonly) SCNVector3 worldPosition;
@property(nonatomic,readonly) SCNMatrix4 transform,worldTransform;
@property(nonatomic) NSInteger renderingOrder;
@property(nonatomic,getter=isHidden) BOOL hidden;
@property(nonatomic) CGFloat opacity;
- (void)addChildNode:(SCNNode *)node;
- (void)insertChildNode:(SCNNode *)node atIndex:(NSUInteger)index;
- (void)removeFromParentNode;
- (SCNNode *)childNodeWithName:(NSString *)name recursively:(BOOL)recursively;
- (SCNVector3)convertPosition:(SCNVector3)position toNode:(SCNNode *)node;
- (SCNVector3)convertPosition:(SCNVector3)position fromNode:(SCNNode *)node;
- (SCNNode *)clone;
@end
@interface SCNScene : NSObject { SCNNode *_rootNode;SCNMaterialProperty *_background,*_lightingEnvironment; }
+ (instancetype)scene;
+ (instancetype)sceneWithURL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error;
@property(nonatomic,readonly) SCNNode *rootNode;
@property(nonatomic,readonly) SCNMaterialProperty *background,*lightingEnvironment;
@end
@interface SCNTransaction : NSObject
+ (void)begin;
+ (void)commit;
+ (void)flush;
+ (CFTimeInterval)animationDuration;
+ (void)setAnimationDuration:(CFTimeInterval)duration;
+ (BOOL)disableActions;
+ (void)setDisableActions:(BOOL)disable;
+ (void (^)(void))completionBlock;
+ (void)setCompletionBlock:(void (^)(void))block;
@end
@interface SCNRenderer : NSObject {
 id<MTLDevice> _device;id<MTLCommandQueue> _queue;SCNScene *_scene;SCNNode *_pointOfView;BOOL _autoenablesDefaultLighting;NSMutableDictionary *_pipelines;
}
+ (instancetype)rendererWithDevice:(id<MTLDevice>)device options:(NSDictionary *)options;
@property(nonatomic,retain) SCNScene *scene;
@property(nonatomic,retain) SCNNode *pointOfView;
@property(nonatomic) BOOL autoenablesDefaultLighting;
@property(nonatomic,readonly) id<MTLDevice> device;
- (void)renderAtTime:(CFTimeInterval)time viewport:(CGRect)viewport commandBuffer:(MTLCommandBuffer *)commandBuffer passDescriptor:(MTLRenderPassDescriptor *)passDescriptor;
@end
@interface SCNView : NSView {
 SCNScene *_scene;SCNNode *_pointOfView;NSColor *_backgroundColor;SCNRenderer *_renderer;BOOL _autoenablesDefaultLighting,_playing,_scnPresentationOnly;
}
- (instancetype)initWithFrame:(NSRect)frame options:(NSDictionary *)options;
@property(nonatomic,retain) SCNScene *scene;
@property(nonatomic,retain) SCNNode *pointOfView;
@property(nonatomic,retain) NSColor *backgroundColor;
@property(nonatomic) BOOL autoenablesDefaultLighting;
@property(nonatomic,getter=isPlaying) BOOL playing;
- (void)play:(id)sender;
- (void)pause:(id)sender;
@end
