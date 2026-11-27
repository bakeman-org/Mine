/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <QuartzCore/QuartzCore.h>
#import <Foundation/Foundation.h>
#include <math.h>
#import <CoreText/CoreText.h>
static BOOL near(double x,double y){return fabs(x-y)<.00001;}
@interface UnexpectedLayerArchiveObject : NSObject <NSSecureCoding>
@end
static NSUInteger unexpectedLayerInitializations;
@implementation UnexpectedLayerArchiveObject
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder { unexpectedLayerInitializations++; return [super init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
@end
static NSDictionary *archiveRef(NSUInteger index){return @{@"CF$UID":@(index)};}
static NSData *layerFixture(NSString *key,id value,NSArray *extra) {
 NSMutableArray *objects=[NSMutableArray arrayWithArray:@[@"$null",@{@"$class":archiveRef(2),key:value},
  @{@"$classname":@"CALayer",@"$classes":@[@"CALayer",@"NSObject"]}]];
 [objects addObjectsFromArray:extra ?: @[]];
 return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":objects,@"$top":@{@"root":archiveRef(1)}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
static void secureLayers(void) {
 CALayer *root=[CALayer layer],*child=[CALayer layer];
 root.bounds=CGRectMake(3,7,40,20);root.position=CGPointMake(15,16);root.opacity=.625;
 root.shouldRasterize=YES;root.rasterizationScale=2;root.name=@"root";
 root.transform=CATransform3DMakeRotation(.3,0,0,1);root.style=@{@"label":@"style",@"numbers":@[@1,@2]};
 root.actions=@{@"position":NSNull.null};root.minificationFilter=kCAFilterNearest;
 child.bounds=CGRectMake(1,2,9,8);child.name=@"child";[root addSublayer:child];
 NSError *error=nil;
 NSData *data=[NSKeyedArchiver archivedDataWithRootObject:root requiringSecureCoding:YES error:&error];
 CHECK(data && !error);
 CALayer *decoded=[NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error];
 CHECK(decoded && !error && decoded.sublayers.count==1 && decoded.sublayers[0].superlayer==decoded);
 CHECK(CGRectEqualToRect(decoded.bounds,root.bounds) && NSEqualPoints(decoded.position,root.position));
 CHECK(CATransform3DEqualToTransform(decoded.transform,root.transform));
 CHECK(decoded.opacity==root.opacity && decoded.shouldRasterize && decoded.rasterizationScale==2);
 CHECK([decoded.name isEqual:@"root"] && [decoded.sublayers[0].name isEqual:@"child"]);
 CHECK([decoded.style isEqual:root.style] && decoded.actions[@"position"]==NSNull.null);
 CHECK([decoded.minificationFilter isEqual:kCAFilterNearest]);
 CATextLayer *text=[CATextLayer layer];text.string=@"Secure text";text.fontSize=18;text.wrapped=YES;
 data=[NSKeyedArchiver archivedDataWithRootObject:text requiringSecureCoding:YES error:&error];
 CATextLayer *textCopy=[NSKeyedUnarchiver unarchivedObjectOfClass:CATextLayer.class fromData:data error:&error];
 CHECK(textCopy && !error && [textCopy.string isEqual:@"Secure text"] && textCopy.fontSize==18 && textCopy.wrapped);
 // Independent records check actual field decoding rather than only our
 // encoder/decoder agreeing with one another.
 data=layerFixture(@"opacity",@.375,nil);decoded=[NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error];
 CHECK(decoded && !error && decoded.opacity==.375f);
 NSArray *trap=@[@{@"$class":archiveRef(4)},@{@"$classname":@"UnexpectedLayerArchiveObject",@"$classes":@[@"UnexpectedLayerArchiveObject",@"NSObject"]}];
 for(NSString *key in @[@"name",@"opacity",@"sublayers"]) {
  data=layerFixture(key,archiveRef(3),trap);error=nil;
  CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error]);
  CHECK(error && !unexpectedLayerInitializations);
 }
 NSArray *arrayTrap=@[@{@"$class":archiveRef(4),@"NS.objects":@[archiveRef(5)]},@{@"$classname":@"NSArray",@"$classes":@[@"NSArray",@"NSObject"]},
  @{@"$class":archiveRef(6)},@{@"$classname":@"UnexpectedLayerArchiveObject",@"$classes":@[@"UnexpectedLayerArchiveObject",@"NSObject"]}];
 error=nil;data=layerFixture(@"sublayers",archiveRef(3),arrayTrap);
 CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error] && error && !unexpectedLayerInitializations);
 error=nil;data=layerFixture(@"rasterizationScale",@"wrong",nil);
 CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error] && error);
 // Do not add archive-only numeric restrictions that the public setters do
 // not impose. Invalid raster sizes are rejected by drawing, not by storage.
 for(NSNumber *number in @[@0,@-1,@(NAN),@(INFINITY)]) {
  error=nil;data=layerFixture(@"rasterizationScale",number,nil);
  decoded=[NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error];
  CHECK(decoded && !error);
  CHECK(isnan(number.doubleValue)?isnan(decoded.rasterizationScale):decoded.rasterizationScale==number.doubleValue);
 }
 CALayer *unusual=[CALayer layer];unusual.contentsScale=0;unusual.rasterizationScale=NAN;unusual.repeatCount=INFINITY;
 unusual.bounds=CGRectMake(NAN,4,-2,3);
 error=nil;data=[NSKeyedArchiver archivedDataWithRootObject:unusual requiringSecureCoding:YES error:&error];
 decoded=[NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error];
 CHECK(decoded && !error && decoded.contentsScale==0 && isnan(decoded.rasterizationScale) && isinf(decoded.repeatCount));
 CHECK(isnan(decoded.bounds.origin.x) && decoded.bounds.size.width==-2);
 NSArray *wrongGeometry=@[@{@"$class":archiveRef(4),@"NS.special":@2,@"NS.sizeval":@"{4, 5}"},@{@"$classname":@"NSValue",@"$classes":@[@"NSValue",@"NSObject"]}];
 error=nil;data=layerFixture(@"bounds",archiveRef(3),wrongGeometry);
 CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error] && error);
 error=nil;data=layerFixture(@"sublayers",@1,nil);
 CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error] && error);
 NSArray *rectProxy=@[@{@"$class":archiveRef(4),@"kind":@2,@"x":@3.,@"y":@4.,@"width":@10.,@"height":@20.},
  @{@"$classname":@"LKNSValueCodingProxy",@"$classes":@[@"LKNSValueCodingProxy",@"CACodingProxy",@"NSObject"]}];
 error=nil;data=layerFixture(@"bounds",archiveRef(3),rectProxy);
 decoded=[NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error];
 CHECK(decoded && !error && CGRectEqualToRect(decoded.bounds,CGRectMake(3,4,10,20)));
 error=nil;data=layerFixture(@"position",archiveRef(3),rectProxy);
 CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error] && error);
 NSArray *arrayProxyTrap=@[@{@"$class":archiveRef(4),@"array":archiveRef(5)},
  @{@"$classname":@"LKNSArrayCodingProxy",@"$classes":@[@"LKNSArrayCodingProxy",@"CACodingProxy",@"NSObject"]},
  @{@"$class":archiveRef(6),@"NS.objects":@[archiveRef(7)]},@{@"$classname":@"NSArray",@"$classes":@[@"NSArray",@"NSObject"]},
  @{@"$class":archiveRef(8)},@{@"$classname":@"UnexpectedLayerArchiveObject",@"$classes":@[@"UnexpectedLayerArchiveObject",@"NSObject"]}];
 error=nil;data=layerFixture(@"sublayers",archiveRef(3),arrayProxyTrap);
 CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error] && error && !unexpectedLayerInitializations);
 for(NSNumber *kind in @[@1,@99]) {
  NSArray *unknown=@[@{@"$class":archiveRef(4),@"kind":kind,@"x":@0.,@"y":@0.},rectProxy[1]];
  error=nil;data=layerFixture(@"bounds",archiveRef(3),unknown);
  CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:CALayer.class fromData:data error:&error] && error);
 }
}
static void nativeLayerFixture(NSString *path,BOOL playhead) {
 NSError *error=nil;NSData *data=[NSData dataWithContentsOfFile:path];CHECK(data);
 NSSet *classes=[NSSet setWithArray:@[NSDictionary.class,NSString.class,NSNumber.class,CALayer.class]];
 NSDictionary *document=[NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:&error];
 if(error)fprintf(stderr,"native-caar: %s\n",error.localizedDescription.UTF8String);
 CHECK(document && !error);
 CALayer *root=document[@"rootLayer"];CHECK([root isKindOfClass:CALayer.class] && [root.name isEqual:@"root"]);
 if(playhead) {
  CHECK(CGRectEqualToRect(root.bounds,CGRectMake(0,0,100,100)) && NSEqualPoints(root.position,NSMakePoint(50,50)));
  CHECK(root.sublayers.count==1);
  CALayer *frame=root.sublayers[0];CHECK([frame.name isEqual:@"Playhead_FrameIndicator"] && frame.autoresizingMask==18);
  CHECK(frame.sublayers.count==1);CALayer *edge=frame.sublayers[0];
  CHECK([edge.name isEqual:@"BottomEdge"] && edge.autoresizingMask==2 && near(edge.opacity,.04));
  CHECK(CGRectEqualToRect(edge.bounds,CGRectMake(0,0,100,12)) && NSEqualPoints(edge.position,NSMakePoint(50,9)));
  CHECK(CGColorGetNumberOfComponents(edge.backgroundColor)==4 && near(CGColorGetAlpha(edge.backgroundColor),1));
  const CGFloat *rgba=CGColorGetComponents(edge.backgroundColor);CHECK(rgba[0]==1 && rgba[1]==1 && rgba[2]==1);
 } else {
  CHECK(CGRectEqualToRect(root.bounds,CGRectMake(0,0,1024,768)) && NSEqualPoints(root.position,NSMakePoint(512,384)));
  CHECK(CGColorGetNumberOfComponents(root.backgroundColor)==4 && near(CGColorGetAlpha(root.backgroundColor),.05));
 }
}
@interface CAObserver:NSObject<CAAnimationDelegate>
@property int starts,stops,cancels;
@end
@implementation CAObserver
- (void)animationDidStart:(CAAnimation *)a{++_starts;}
- (void)animationDidStop:(CAAnimation *)a finished:(BOOL)done{if(done)++_stops;else ++_cancels;}
@end
@interface PreferredLayout : NSObject
@property(assign) CALayer *received;
@end
@implementation PreferredLayout
- (CGSize)preferredSizeOfLayer:(CALayer *)layer { self.received=layer;return CGSizeMake(123,45); }
@end
static void preferredSizes(void) {
 CALayer *parent=[CALayer layer],*layer=[CALayer layer];
 parent.transform=CATransform3DMakeScale(7,8,1);layer.bounds=CGRectMake(5,9,20,10);
 [parent addSublayer:layer];CGSize size=layer.preferredFrameSize;
 CHECK(near(size.width,20)&&near(size.height,10));
 layer.transform=CATransform3DMakeRotation(3.141592653589793/4,0,0,1);size=layer.preferredFrameSize;
 CHECK(near(size.width,30/sqrt(2))&&near(size.height,30/sqrt(2)));
 [layer removeFromSuperlayer];size=layer.preferredFrameSize;
 CHECK(near(size.width,30/sqrt(2))&&near(size.height,30/sqrt(2)));
 PreferredLayout *layout=[[[PreferredLayout alloc]init]autorelease];layer.layoutManager=layout;
 size=layer.preferredFrameSize;CHECK(size.width==123&&size.height==45&&layout.received==layer);
 CATextLayer *text=[CATextLayer layer];CHECK(NSEqualSizes(text.preferredFrameSize,CGSizeZero));
 text.string=@"Timeline 42";text.fontSize=18;text.contentsScale=3;
 CTFontRef font=CTFontCreateUIFontForLanguage(kCTFontUIFontSystem,18,NULL);
 NSAttributedString *string=[[[NSAttributedString alloc]initWithString:text.string
     attributes:@{(id)kCTFontAttributeName:(id)font}]autorelease];
 CTLineRef line=CTLineCreateWithAttributedString((CFAttributedStringRef)string);
 CGFloat ascent,descent,leading;double width=CTLineGetTypographicBounds(line,&ascent,&descent,&leading);
 size=text.preferredFrameSize;
 if(getenv("MINE_PREFERRED_TRACE"))fprintf(stderr,"preferred=%g,%g CTLine=%g,%g ascent=%g descent=%g leading=%g\n",size.width,size.height,ceil(width),ceil(ascent+descent),ascent,descent,leading);
 CHECK(near(size.width,ceil(width))&&near(size.height,ceil(ascent+descent)));
 text.fontSize=36;CGSize large=text.preferredFrameSize;CHECK(large.width>size.width&&large.height>size.height);
 text.fontSize=18;text.bounds=CGRectMake(0,0,40,1);text.wrapped=YES;CGSize wrapped=text.preferredFrameSize;
 CHECK(wrapped.width<=40&&wrapped.height>size.height);
 text.wrapped=NO;text.string=@"One\nTwo";CHECK(text.preferredFrameSize.height>size.height);
 CTFontRef big=CTFontCreateCopyWithAttributes(font,30,NULL,NULL);
 text.string=[[[NSAttributedString alloc]initWithString:@"Large" attributes:@{(id)kCTFontAttributeName:(id)big}]autorelease];
 text.fontSize=8;CGSize attributed=text.preferredFrameSize;CHECK(attributed.height>size.height);
 text.layoutManager=layout;CHECK(NSEqualSizes(text.preferredFrameSize,CGSizeMake(123,45)));
 CFRelease(big);CFRelease(line);CFRelease(font);
}
int main(int argc,char **argv){@autoreleasepool{@try{
 if(argc==3) {
  nativeLayerFixture([NSString stringWithUTF8String:argv[1]],YES);
  nativeLayerFixture([NSString stringWithUTF8String:argv[2]],NO);
  puts("quartz: original native caar geometry layers masks RGB alpha and proxy values passed");return 0;
 }
 secureLayers();
 preferredSizes();
 CATransform3D t=CATransform3DMakeTranslation(4,7,9);CHECK(t.m41==4&&t.m42==7&&t.m43==9);CHECK(CATransform3DIsIdentity(CATransform3DIdentity));CHECK(CATransform3DIsAffine(t)==NO);
 CATransform3D s=CATransform3DMakeScale(2,3,4),r=CATransform3DMakeRotation(.25,0,0,2);t=CATransform3DConcat(t,CATransform3DConcat(s,r));CATransform3D z=CATransform3DConcat(t,CATransform3DInvert(t));const double *m=&z.m11;for(int i=0;i<16;++i)CHECK(near(m[i],i%5==0?1:0));
 CALayer *l=[CALayer layer];l.speed=0;l.timeOffset=100;l.bounds=(CGRect){{0,0},{100,50}};l.opacity=.7;
 CABasicAnimation *a=[CABasicAnimation animationWithKeyPath:@"opacity"];a.fromValue=@0;a.toValue=@1;a.duration=2;a.beginTime=99;a.removedOnCompletion=NO;a.fillMode=kCAFillModeBoth;[l addAnimation:a forKey:@"fade"];CHECK(l.opacity==.7f);CHECK(l.animationKeys.count==1);CHECK([l animationForKey:@"fade"]!=a);CHECK(near(l.presentationLayer.opacity,.5));CHECK(l.presentationLayer.modelLayer==l);a.toValue=@.1;CHECK(near(l.presentationLayer.opacity,.5));
 l.timeOffset=98;CHECK(near(l.presentationLayer.opacity,0));l.timeOffset=102;CHECK(near(l.presentationLayer.opacity,1));[l removeAllAnimations];CHECK(!l.animationKeys);CHECK(near(l.presentationLayer.opacity,.7f));
 CABasicAnimation *move=[CABasicAnimation animationWithKeyPath:@"position"];move.fromValue=[NSValue valueWithPoint:(CGPoint){0,10}];move.toValue=[NSValue valueWithPoint:(CGPoint){100,30}];move.duration=2;move.beginTime=99;[l addAnimation:move forKey:@"move"];l.timeOffset=100;CALayer *p=l.presentationLayer;CHECK(near(p.position.x,50)&&near(p.position.y,20));CHECK(l.position.x==0&&l.position.y==0);[l removeAllAnimations];
 CAKeyframeAnimation *k=[CAKeyframeAnimation animationWithKeyPath:@"opacity"];k.values=@[@0,@.8,@1];k.keyTimes=@[@0,@.25,@1];k.beginTime=99;k.duration=2;[l addAnimation:k forKey:@"keys"];CHECK(near(l.presentationLayer.opacity,.8+(.2/3)));[l removeAllAnimations];
 CAAnimationGroup *group=[CAAnimationGroup animation];group.duration=2;group.beginTime=99;CABasicAnimation *one=[CABasicAnimation animationWithKeyPath:@"position.x"];one.fromValue=@0;one.toValue=@20;one.duration=2;CABasicAnimation *two=[CABasicAnimation animationWithKeyPath:@"opacity"];two.fromValue=@.2;two.toValue=@.8;two.duration=2;group.animations=@[one,two];[l addAnimation:group forKey:@"group"];CHECK(near(l.presentationLayer.position.x,10));CHECK(near(l.presentationLayer.opacity,.5));[l removeAllAnimations];
 CGMutablePathRef trajectory=CGPathCreateMutable();CGPathMoveToPoint(trajectory,NULL,0,0);CGPathAddLineToPoint(trajectory,NULL,100,0);CGPathAddLineToPoint(trajectory,NULL,100,100);CAKeyframeAnimation *follow=[CAKeyframeAnimation animationWithKeyPath:@"position"];follow.path=trajectory;follow.duration=2;follow.beginTime=99;follow.calculationMode=kCAAnimationPaced;follow.rotationMode=kCAAnimationRotateAuto;[l addAnimation:follow forKey:@"path"];l.timeOffset=99.5;p=l.presentationLayer;CHECK(near(p.position.x,50)&&near(p.position.y,0));l.timeOffset=100.5;p=l.presentationLayer;CHECK(near(p.position.x,100)&&near(p.position.y,50)&&near(p.transform.m12,1));[l removeAllAnimations];CGPathRelease(trajectory);l.timeOffset=100;
 CAObserver *observer=[[[CAObserver alloc]init]autorelease];CALayer *running=[CALayer layer];CABasicAnimation *shortA=[CABasicAnimation animationWithKeyPath:@"opacity"];shortA.fromValue=@0;shortA.toValue=@1;shortA.duration=.03;shortA.delegate=observer;__block int completions=0;[CATransaction begin];[CATransaction setCompletionBlock:^{++completions;}];[running addAnimation:shortA forKey:@"short"];[CATransaction commit];CHECK(completions==0);[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.12]];CHECK(observer.starts==1&&observer.stops==1&&observer.cancels==0);CHECK(completions==1&&!running.animationKeys.count);
 shortA.duration=10;[running addAnimation:shortA forKey:@"cancel"];[running removeAnimationForKey:@"cancel"];CHECK(observer.cancels==1);
 [CATransaction begin];[CATransaction setDisableActions:YES];l.opacity=.2;[CATransaction commit];CHECK(!l.animationKeys.count&&near(l.opacity,.2f));
 CALayer *parent=[CALayer layer],*child=[CALayer layer];parent.frame=(CGRect){{10,20},{100,100}};child.frame=(CGRect){{5,6},{20,30}};[parent addSublayer:child];p=parent.presentationLayer;CHECK(p.sublayers.firstObject.superlayer==p&&p.sublayers.firstObject.modelLayer==child);CGPoint q=[child convertPoint:(CGPoint){0,0} toLayer:parent];CHECK(near(q.x,5)&&near(q.y,6));CHECK(([child containsPoint:(CGPoint){1,1}]));
 puts("quartz: real transforms copied timelines presentation trees callbacks completion cancellation");
 }@catch(NSException *e){fprintf(stderr,"CA EXCEPTION %s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 2;}}return 0;}
