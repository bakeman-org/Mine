/* SPDX-License-Identifier: MIT */
#import "CAAnimationPrivate.h"
#import "../CoreGraphics/MineContextInternal.h"
#include <algorithm>
#include <cmath>
#include <vector>

namespace {
struct Plane { CALayer *layer; CATransform3D transform; double depth, opacity; };
static CATransform3D around(CATransform3D transform, double x, double y, double z) {
    auto local=CATransform3DConcat(CATransform3DMakeTranslation(-x,-y,-z),transform);
    return CATransform3DConcat(local,CATransform3DMakeTranslation(x,y,z));
}
static CATransform3D inParent(CALayer *layer) {
    CGRect b=layer.bounds;
    auto transform=CATransform3DConcat(CATransform3DMakeTranslation(-b.origin.x-b.size.width*layer.anchorPoint.x,
                                       -b.origin.y-b.size.height*layer.anchorPoint.y,-layer.anchorPointZ),layer.transform);
    return CATransform3DConcat(transform,CATransform3DMakeTranslation(layer.position.x,layer.position.y,layer.zPosition));
}
static void collect(CALayer *group, CATransform3D world, double opacity, std::vector<Plane> &planes) {
    CGRect b=group.bounds;
    auto sublayer=around(group.sublayerTransform,b.origin.x+b.size.width*group.anchorPoint.x,
                         b.origin.y+b.size.height*group.anchorPoint.y,group.anchorPointZ);
    world=CATransform3DConcat(sublayer,world);
    for (CALayer *child in group.sublayers) {
        if (child.hidden || child.opacity<=0) continue;
        auto t=CATransform3DConcat(inParent(child),world);
        if ([child isKindOfClass:CATransformLayer.class]) { collect(child,t,opacity*child.opacity,planes); continue; }
        double x=CGRectGetMidX(child.bounds),y=CGRectGetMidY(child.bounds);
        double w=t.m14*x+t.m24*y+t.m44;
        if (!(w>0)) continue;
        planes.push_back({child,t,(t.m13*x+t.m23*y+t.m43)/w,opacity*child.opacity});
    }
}
}
void mineCAEnumerateTransformPlanes(CATransformLayer *layer, CGPoint origin,
                                    void (^draw)(CALayer *,const double *, CGFloat)) {
    if(!layer || !draw)return;
    CGRect b=layer.bounds;
    auto world=around(layer.transform,b.origin.x+b.size.width*layer.anchorPoint.x,b.origin.y+b.size.height*layer.anchorPoint.y,layer.anchorPointZ);
    world=CATransform3DConcat(world,CATransform3DMakeTranslation(origin.x-b.origin.x,origin.y-b.origin.y,0));
    std::vector<Plane> planes;
    collect(layer,world,1,planes);
    std::stable_sort(planes.begin(),planes.end(),[](const auto &a,const auto &b){return a.depth<b.depth;});
    for (auto &plane:planes) {
        auto &t=plane.transform;
        double flat[9]={t.m11,t.m21,t.m41,t.m12,t.m22,t.m42,t.m14,t.m24,t.m44};
        draw(plane.layer,flat,plane.opacity);
    }
}

@implementation CATransformLayer
- (void)mineRenderLayerContent:(CGContextRef)context {
    CGAffineTransform ctm=CGContextGetCTM(context);
    CGFloat scale=std::max(std::hypot(ctm.a,ctm.b),std::hypot(ctm.c,ctm.d));
    mineCAEnumerateTransformPlanes(self,self.bounds.origin,^(CALayer *child,const double *transform,CGFloat opacity) {
        CGImageRef image=mineCACopyLayerRaster(child,scale);
        if (!image) return;
        CGContextSaveGState(context);
        CGContextSetAlpha(context,self.opacity*opacity);
        mine_cgcontext_draw_projective_image(context,child.bounds,image,transform);
        CGContextRestoreGState(context);
        CGImageRelease(image);
    });
}
@end
