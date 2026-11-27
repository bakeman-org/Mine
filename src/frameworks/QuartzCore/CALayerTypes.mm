/* SPDX-License-Identifier: MIT -- Core Animation drawing and layout over shared Mine engines. */
#import "CAAnimationPrivate.h"
#import "../Foundation/FoundationPrivate.h"
#import <CoreText/CoreText.h>
#import "../CoreText/MineCoreTextInternal.h"
#import "../CoreGraphics/MineFontInternal.h"
#import "../CoreGraphics/MineImageInternal.h"
#include "../CoreGraphics/MineBitmapPaths.hpp"
#include <algorithm>
#include <cmath>
#include <vector>
#include <cstdlib>

// Legacy Core Animation archives use coding proxies for non-Objective-C
// values and arrays. These are archive classes, not application subclasses.
// Implement only the representations present in the retained native fixtures.
@interface CACodingProxy : NSObject <NSSecureCoding> {
 @protected id _decoded;
}
+ (instancetype)codingProxyWithObject:(id)object;
- (instancetype)initWithObject:(id)object;
- (id)decodedObject;
@end
@interface LKNSValueCodingProxy : CACodingProxy @end
@interface LKNSArrayCodingProxy : CACodingProxy @end
@interface LKCGColorCodingProxy : CACodingProxy @end

static NSNumber *codingProxyNumber(NSCoder *coder,NSString *key) {
 if(![coder containsValueForKey:key])mineRaise(NSInvalidUnarchiveOperationException,[NSString stringWithFormat:@"Missing coding proxy field %@",key]);
 NSNumber *value=[coder decodeObjectOfClass:NSNumber.class forKey:key];
 if(![value isKindOfClass:NSNumber.class])mineRaise(NSInvalidUnarchiveOperationException,[NSString stringWithFormat:@"Invalid coding proxy number %@",key]);
 return value;
}
@implementation CACodingProxy
+ (BOOL)supportsSecureCoding{return YES;}
+ (instancetype)codingProxyWithObject:(id)object {
 Class type=Nil;
 if([object isKindOfClass:NSValue.class])type=LKNSValueCodingProxy.class;
 else if([object isKindOfClass:NSArray.class])type=LKNSArrayCodingProxy.class;
 else if([object isKindOfClass:(Class)CGColorGetTypeID()])type=LKCGColorCodingProxy.class;
 if(!type)mineRaise(NSInvalidArgumentException,@"Unsupported Core Animation coding proxy value");
 return [[[type alloc]initWithObject:object]autorelease];
}
- (instancetype)initWithObject:(id)object {
 if(!object){[self release];mineRaise(NSInvalidArgumentException,@"Missing Core Animation coding proxy value");}
 if((self=[super init]))_decoded=[object retain];return self;
}
- (id)decodedObject {
 if(!_decoded)mineRaise(NSInvalidUnarchiveOperationException,@"Unresolved Core Animation coding proxy");
 return _decoded;
}
- (instancetype)initWithCoder:(NSCoder *)coder {[self release];mineRaise(NSInvalidUnarchiveOperationException,@"Abstract Core Animation coding proxy");}
- (void)encodeWithCoder:(NSCoder *)coder {mineRaise(NSInvalidArchiveOperationException,@"Abstract Core Animation coding proxy");}
- (void)dealloc{[_decoded release];[super dealloc];}
@end
@implementation LKNSValueCodingProxy
- (instancetype)initWithObject:(id)object {
 const char *type=[object isKindOfClass:NSValue.class]?[object objCType]:NULL;
 if(!type || (strcmp(type,@encode(CGPoint)) && strcmp(type,@encode(CGRect)))) {
  [self release];mineRaise(NSInvalidArgumentException,@"Unsupported Core Animation geometry proxy type");
 }
 return [super initWithObject:object];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
 NSNumber *kind=codingProxyNumber(coder,@"kind");
 if([kind doubleValue]!=[kind integerValue]){[self release];mineRaise(NSInvalidUnarchiveOperationException,@"Invalid geometry coding proxy kind");}
 CGFloat x=[codingProxyNumber(coder,@"x")doubleValue],y=[codingProxyNumber(coder,@"y")doubleValue];
 NSValue *value=nil;
 if(kind.integerValue==0)value=[NSValue valueWithPoint:CGPointMake(x,y)];
 else if(kind.integerValue==2)value=[NSValue valueWithRect:CGRectMake(x,y,[codingProxyNumber(coder,@"width")doubleValue],[codingProxyNumber(coder,@"height")doubleValue])];
 else {[self release];mineRaise(NSInvalidUnarchiveOperationException,@"Unsupported geometry coding proxy kind");}
 return [self initWithObject:value];
}
- (void)encodeWithCoder:(NSCoder *)coder {
 NSValue *value=[self decodedObject];
 BOOL rect=!strcmp(value.objCType,@encode(CGRect));
 CGRect rectangle=rect?[value rectValue]:(CGRect){[value pointValue],CGSizeZero};
 [coder encodeInteger:rect?2:0 forKey:@"kind"];
 [coder encodeDouble:rectangle.origin.x forKey:@"x"];[coder encodeDouble:rectangle.origin.y forKey:@"y"];
 if(rect){[coder encodeDouble:rectangle.size.width forKey:@"width"];[coder encodeDouble:rectangle.size.height forKey:@"height"];}
}
@end
@implementation LKNSArrayCodingProxy
- (instancetype)initWithObject:(id)object {
 if(![object isKindOfClass:NSArray.class]){[self release];mineRaise(NSInvalidArgumentException,@"Array coding proxy requires an array");}
 return [super initWithObject:[[object copy]autorelease]];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
 NSSet *classes=[NSSet setWithArray:@[NSArray.class,NSDictionary.class,NSString.class,NSNumber.class,NSData.class,NSDate.class,NSURL.class,NSNull.class,NSValue.class,CALayer.class,LKNSValueCodingProxy.class,LKNSArrayCodingProxy.class,LKCGColorCodingProxy.class]];
 NSArray *array=[coder decodeObjectOfClasses:classes forKey:@"array"];
 if(![array isKindOfClass:NSArray.class]){[self release];mineRaise(NSInvalidUnarchiveOperationException,@"Invalid array coding proxy contents");}
 NSMutableArray *result=[NSMutableArray arrayWithCapacity:array.count];
 for(id value in array)[result addObject:[value isKindOfClass:CACodingProxy.class]?[value decodedObject]:value];
 return [self initWithObject:result];
}
- (void)encodeWithCoder:(NSCoder *)coder {[coder encodeObject:[self decodedObject]forKey:@"array"];}
@end
@implementation LKCGColorCodingProxy
- (instancetype)initWithObject:(id)object {
 if(![object isKindOfClass:(Class)CGColorGetTypeID()]){[self release];mineRaise(NSInvalidArgumentException,@"Color coding proxy requires a CGColor");}
 return [super initWithObject:object];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
 CGColorRef color=CGColorCreateGenericRGB([codingProxyNumber(coder,@"r")doubleValue],[codingProxyNumber(coder,@"g")doubleValue],[codingProxyNumber(coder,@"b")doubleValue],[codingProxyNumber(coder,@"a")doubleValue]);
 if(!color){[self release];mineRaise(NSInvalidUnarchiveOperationException,@"Invalid RGB color coding proxy");}
 self=[self initWithObject:(id)color];CGColorRelease(color);return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
 CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceGenericRGB);
 CGColorRef color=CGColorCreateCopyByMatchingToColorSpace(space,kCGRenderingIntentDefault,(CGColorRef)[self decodedObject],NULL);
 if(!color){CGColorSpaceRelease(space);mineRaise(NSInvalidArchiveOperationException,@"Cannot encode RGB color coding proxy");}
 const CGFloat *channels=CGColorGetComponents(color);
 [coder encodeDouble:channels[0]forKey:@"r"];[coder encodeDouble:channels[1]forKey:@"g"];
 [coder encodeDouble:channels[2]forKey:@"b"];[coder encodeDouble:channels[3]forKey:@"a"];
 CGColorRelease(color);CGColorSpaceRelease(space);
}
@end

NSString *const kCAGradientLayerAxial=@"axial",*const kCAGradientLayerRadial=@"radial",*const kCAGradientLayerConic=@"conic";
NSString *const kCAFillRuleNonZero=@"non-zero",*const kCAFillRuleEvenOdd=@"even-odd";
NSString *const kCALineCapButt=@"butt",*const kCALineCapRound=@"round",*const kCALineCapSquare=@"square";
NSString *const kCALineJoinMiter=@"miter",*const kCALineJoinRound=@"round",*const kCALineJoinBevel=@"bevel";
NSString *const kCAAlignmentNatural=@"natural",*const kCAAlignmentLeft=@"left",*const kCAAlignmentRight=@"right",*const kCAAlignmentCenter=@"center",*const kCAAlignmentJustified=@"justified";
NSString *const kCATruncationNone=@"none",*const kCATruncationStart=@"start",*const kCATruncationEnd=@"end",*const kCATruncationMiddle=@"middle";
NSString *const kCAScrollNone=@"none",*const kCAScrollVertically=@"vertically",*const kCAScrollHorizontally=@"horizontally",*const kCAScrollBoth=@"both";
@interface CALayer (MineLayerTypes)
- (NSArray *)mineLayerKeys;
- (void)mineDisplayRaster;
- (CGSize)minePreferredFrameSizeForLocalSize:(CGSize)size;
@end
@interface NSObject (MineTextFont)
- (NSString *)fontName;
- (CGFloat)pointSize;
@end
@implementation CALayer (MineLayerRaster)
- (void)mineDisplayRaster {
 CGRect bounds=self.bounds;double scale=self.contentsScale;
 if(!std::isfinite(scale)||scale<=0||!std::isfinite(bounds.size.width)||!std::isfinite(bounds.size.height)||bounds.size.width<=0||bounds.size.height<=0)return;
 double w=std::ceil(bounds.size.width*scale),h=std::ceil(bounds.size.height*scale);
 if(w>INT32_MAX||h>INT32_MAX||w*h>SIZE_MAX/4)mineRaise(NSInvalidArgumentException,@"Layer raster exceeds address space");
 CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();CGContextRef c=CGBitmapContextCreate(NULL,(size_t)w,(size_t)h,8,(size_t)w*4,space,kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little);CGColorSpaceRelease(space);
 if(!c)mineRaise(NSMallocException,@"Layer raster allocation failed");
 @try{CGContextScaleCTM(c,scale,scale);CGContextTranslateCTM(c,-bounds.origin.x,-bounds.origin.y);[self drawInContext:c];CGImageRef image=CGBitmapContextCreateImage(c);self.contents=(id)image;CGImageRelease(image);}@finally{CGContextRelease(c);}
}
@end
namespace {
struct RGBA{double r=0,g=0,b=0,a=0;};
static RGBA color(CGColorRef c){if(!c)return{};CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);CGColorRef rgb=CGColorCreateCopyByMatchingToColorSpace(space,kCGRenderingIntentDefault,c,NULL);CGColorSpaceRelease(space);if(!rgb)return{};const CGFloat *p=CGColorGetComponents(rgb);RGBA v{p[0],p[1],p[2],p[3]};CGColorRelease(rgb);return v;}
static uint32_t pixel(RGBA c){unsigned a=(unsigned)std::lround(std::clamp(c.a,0.,1.)*255);auto b=[a](double x){return(unsigned)std::lround(std::clamp(x,0.,1.)*a);};return a<<24|b(c.r)<<16|b(c.g)<<8|b(c.b);}
using namespace mine::cgraster;
struct Builder{std::vector<Element> elements;CGPoint current{},head{};};
static void addPathElement(void *raw,const CGPathElement *e){auto &b=*(Builder *)raw;Element item{};if(e->type==kCGPathElementMoveToPoint){item.kind=Move;item.p[0]=b.current=b.head=e->points[0];}else if(e->type==kCGPathElementAddLineToPoint){item.kind=Line;item.p[0]=b.current=e->points[0];}else if(e->type==kCGPathElementAddQuadCurveToPoint){item.kind=Cubic;CGPoint c=e->points[0],end=e->points[1];item.p[0]=add(b.current,mul(sub(c,b.current),2./3));item.p[1]=add(end,mul(sub(c,end),2./3));item.p[2]=b.current=end;}else if(e->type==kCGPathElementAddCurveToPoint){item.kind=Cubic;std::copy(e->points,e->points+3,item.p);b.current=item.p[2];}else{item.kind=Close;b.current=b.head;}b.elements.push_back(item);}
static Contours flattened(CGPathRef path,double tolerance){Builder b;CGPathApply(path,&b,addPathElement);return flatten(b.elements,tolerance);}
static CGPathRef cgpath(const Contours &contours){CGMutablePathRef p=CGPathCreateMutable();for(const auto &c:contours){if(c.points.empty())continue;CGPathMoveToPoint(p,NULL,c.points[0].x,c.points[0].y);for(size_t i=1;i<c.points.size();++i)CGPathAddLineToPoint(p,NULL,c.points[i].x,c.points[i].y);if(c.closed)CGPathCloseSubpath(p);}return p;}
static Contours trim(const Contours &source,double start,double end){if(start<=0&&end>=1)return source;double length=0;for(const auto &c:source)for(size_t i=1;i<c.points.size()+(c.closed?1:0);++i)length+=mine::cgraster::length(sub(c.points[i%c.points.size()],c.points[i-1]));double lo=std::clamp(start,0.,1.)*length,hi=std::clamp(end,0.,1.)*length,at=0;Contours result;if(hi<=lo)return result;for(const auto &c:source){Contour *out=nullptr;for(size_t i=1;i<c.points.size()+(c.closed?1:0);++i){P a=c.points[i-1],b=c.points[i%c.points.size()],v=sub(b,a);double n=mine::cgraster::length(v);double x=std::max(lo,at),y=std::min(hi,at+n);if(y>x&&n>0){P p=add(a,mul(v,(x-at)/n)),q=add(a,mul(v,(y-at)/n));if(!out){result.push_back({{p},false});out=&result.back();}out->points.push_back(q);}at+=n;}}return result;}
}
@implementation CAGradientLayer
- (instancetype)init{if((self=[super init])){_startPoint=(CGPoint){.5,0};_endPoint=(CGPoint){.5,1};_type=[kCAGradientLayerAxial copy];self.needsDisplayOnBoundsChange=YES;[self setNeedsDisplay];}return self;}
- (NSArray *)mineLayerKeys{return [[super mineLayerKeys] arrayByAddingObjectsFromArray:@[@"colors",@"locations",@"startPoint",@"endPoint",@"type"]];}
- (void)setColors:(NSArray *)v{if(v&&![v isKindOfClass:NSArray.class])mineRaise(NSInvalidArgumentException,@"Gradient colors must be an array");for(id c in v)if(![c isKindOfClass:(Class)CGColorGetTypeID()])mineRaise(NSInvalidArgumentException,@"Gradient colors must contain CGColor objects");if(v!=_colors){[_colors release];_colors=[v copy];[self setNeedsDisplay];}}
- (void)setLocations:(NSArray *)v{double previous=-INFINITY;for(id n in v){double x=[n doubleValue];if(![n isKindOfClass:NSNumber.class]||!std::isfinite(x)||x<0||x>1||x<previous)mineRaise(NSInvalidArgumentException,@"Gradient locations must increase in [0,1]");previous=x;}if(v!=_locations){[_locations release];_locations=[v copy];[self setNeedsDisplay];}}
- (void)setStartPoint:(CGPoint)v{_startPoint=v;[self setNeedsDisplay];}
- (void)setEndPoint:(CGPoint)v{_endPoint=v;[self setNeedsDisplay];}
- (void)setType:(NSString *)v{if(![v isEqualToString:kCAGradientLayerAxial]&&![v isEqualToString:kCAGradientLayerRadial]&&![v isEqualToString:kCAGradientLayerConic])mineRaise(NSInvalidArgumentException,@"Unknown gradient type");if(v!=_type){[_type release];_type=[v copy];[self setNeedsDisplay];}}
- (void)display{[self mineDisplayRaster];}
- (void)drawInContext:(CGContextRef)c{
 if(!_colors.count)return;if(_locations&&_locations.count!=_colors.count)mineRaise(NSInvalidArgumentException,@"Gradient locations and colors count differ");
 CGRect bounds=self.bounds;double scale=self.contentsScale;if(scale<=0||!std::isfinite(scale))return;size_t width=(size_t)std::ceil(bounds.size.width*scale),height=(size_t)std::ceil(bounds.size.height*scale);if(!width||!height||height>SIZE_MAX/width/4)return;
 std::vector<RGBA> colors;std::vector<double> stops;for(NSUInteger i=0;i<_colors.count;++i){colors.push_back(color((CGColorRef)_colors[i]));stops.push_back(_locations?[_locations[i] doubleValue]:(colors.size()==1&&_colors.count==1?0:(double)i/(_colors.count-1)));}
 uint32_t *pixels=(uint32_t *)calloc(width*height,4);if(!pixels)mineRaise(NSMallocException,@"Gradient raster allocation failed");double ax=(_endPoint.x-_startPoint.x)*bounds.size.width,ay=(_endPoint.y-_startPoint.y)*bounds.size.height,denom=ax*ax+ay*ay;
 for(size_t y=0;y<height;++y)for(size_t x=0;x<width;++x){double dx=(x+.5)/scale-_startPoint.x*bounds.size.width,dy=(height-y-.5)/scale-_startPoint.y*bounds.size.height;double f=denom>0?(dx*ax+dy*ay)/denom:0;if([_type isEqualToString:kCAGradientLayerRadial]){double rx=std::abs(ax),ry=std::abs(ay);f=rx>0&&ry>0?std::hypot(dx/rx,dy/ry):0;}else if([_type isEqualToString:kCAGradientLayerConic]){f=(std::atan2(dy,dx)-std::atan2(ay,ax))/(6.2831853071795864769);f-=std::floor(f);}auto it=std::upper_bound(stops.begin(),stops.end(),f);size_t j=it-stops.begin();RGBA v;if(!j)v=colors.front();else if(j==colors.size())v=colors.back();else{double a=(f-stops[j-1])/(stops[j]-stops[j-1]);const auto &p=colors[j-1],&q=colors[j];v={p.r+(q.r-p.r)*a,p.g+(q.g-p.g)*a,p.b+(q.b-p.b)*a,p.a+(q.a-p.a)*a};}pixels[y*width+x]=pixel(v);}
 CGImageRef image=mine_cgimage_from_bitmap(pixels,width,height);if(image)CGContextDrawImage(c,bounds,image);CGImageRelease(image);
}
- (void)dealloc{[_colors release];[_locations release];[_type release];[super dealloc];}
@end
@implementation CAShapeLayer
@synthesize path=_path,fillColor=_fillColor,strokeColor=_strokeColor;
- (instancetype)init{if((self=[super init])){_fillColor=CGColorCreateGenericGray(0,1);_lineWidth=1;_miterLimit=10;_strokeEnd=1;_fillRule=[kCAFillRuleNonZero copy];_lineCap=[kCALineCapButt copy];_lineJoin=[kCALineJoinMiter copy];self.needsDisplayOnBoundsChange=YES;}return self;}
- (NSArray *)mineLayerKeys{return [[super mineLayerKeys] arrayByAddingObjectsFromArray:@[@"fillRule",@"lineCap",@"lineJoin",@"lineWidth",@"miterLimit",@"strokeStart",@"strokeEnd",@"lineDashPhase",@"lineDashPattern"]];}
- (instancetype)initWithLayer:(id)layer{if((self=[super initWithLayer:layer])){self.path=[layer path];self.fillColor=[layer fillColor];self.strokeColor=[layer strokeColor];}return self;}
- (void)setPath:(CGPathRef)v{if(v!=_path){CGPathRef copy=v?CGPathCreateCopy(v):NULL;CGPathRelease(_path);_path=copy;[self setNeedsDisplay];}}
- (CGPathRef)path{return _path;}
- (void)setFillColor:(CGColorRef)v{if(v!=_fillColor){CGColorRetain(v);CGColorRelease(_fillColor);_fillColor=v;[self setNeedsDisplay];}}
- (CGColorRef)fillColor{return _fillColor;}
- (void)setStrokeColor:(CGColorRef)v{if(v!=_strokeColor){CGColorRetain(v);CGColorRelease(_strokeColor);_strokeColor=v;[self setNeedsDisplay];}}
- (CGColorRef)strokeColor{return _strokeColor;}
#define SHAPE_NUMBER(Name,key) - (void)set##Name:(CGFloat)v{if(!std::isfinite(v))mineRaise(NSInvalidArgumentException,@"Nonfinite shape attribute");_##key=v;[self setNeedsDisplay];}
SHAPE_NUMBER(LineWidth,lineWidth) SHAPE_NUMBER(MiterLimit,miterLimit) SHAPE_NUMBER(StrokeStart,strokeStart) SHAPE_NUMBER(StrokeEnd,strokeEnd) SHAPE_NUMBER(LineDashPhase,lineDashPhase)
#undef SHAPE_NUMBER
#define SHAPE_STRING(Name,key) - (void)set##Name:(NSString *)v{if(v!=_##key){[_##key release];_##key=[v copy];[self setNeedsDisplay];}}
SHAPE_STRING(FillRule,fillRule) SHAPE_STRING(LineCap,lineCap) SHAPE_STRING(LineJoin,lineJoin)
#undef SHAPE_STRING
- (void)setLineDashPattern:(NSArray *)v{for(id n in v)if(![n isKindOfClass:NSNumber.class]||!std::isfinite([n doubleValue])||[n doubleValue]<=0)mineRaise(NSInvalidArgumentException,@"Line dash lengths must be positive");if(v!=_lineDashPattern){[_lineDashPattern release];_lineDashPattern=[v copy];[self setNeedsDisplay];}}
- (void)display{[self mineDisplayRaster];}
- (void)drawInContext:(CGContextRef)c{
 if(!_path)return;if(_fillColor){CGContextSetFillColorWithColor(c,_fillColor);CGContextBeginPath(c);CGContextAddPath(c,_path);if([_fillRule isEqualToString:kCAFillRuleEvenOdd])CGContextEOFillPath(c);else CGContextFillPath(c);}
 if(_strokeColor&&_lineWidth>0){double tolerance=.125/std::max(self.contentsScale,.001);auto paths=trim(flattened(_path,tolerance),_strokeStart,_strokeEnd);std::vector<double> pattern;for(NSNumber *v in _lineDashPattern)pattern.push_back(v.doubleValue);if(!pattern.empty())paths=dashed(paths,pattern,_lineDashPhase);int cap=[_lineCap isEqualToString:kCALineCapRound]?1:[_lineCap isEqualToString:kCALineCapSquare]?2:0,join=[_lineJoin isEqualToString:kCALineJoinRound]?1:[_lineJoin isEqualToString:kCALineJoinBevel]?2:0;auto outline=stroke(paths,_lineWidth,cap,join,std::max(1.,(double)_miterLimit),tolerance);CGPathRef path=cgpath(outline);CGContextSetFillColorWithColor(c,_strokeColor);CGContextBeginPath(c);CGContextAddPath(c,path);CGContextFillPath(c);CGPathRelease(path);}
}
- (void)dealloc{CGPathRelease(_path);CGColorRelease(_fillColor);CGColorRelease(_strokeColor);[_fillRule release];[_lineCap release];[_lineJoin release];[_lineDashPattern release];[super dealloc];}
@end
namespace {
static CTFontRef fontForValue(id value,CGFloat size){if([value isKindOfClass:NSString.class])return CTFontCreateWithName((CFStringRef)value,size,NULL);if(value&&mine_ctfont_native((CTFontRef)value))return CTFontCreateCopyWithAttributes((CTFontRef)value,size,NULL,NULL);if(value&&mine_cgfont_native_face((CGFontRef)value))return CTFontCreateWithGraphicsFont((CGFontRef)value,size,NULL,NULL);if([value respondsToSelector:@selector(fontName)])return CTFontCreateWithName((CFStringRef)[value fontName],size,NULL);return CTFontCreateUIFontForLanguage(kCTFontUIFontSystem,size,NULL);}
static NSUInteger safePrefix(NSString *s,NSUInteger n){if(n&&n<s.length){unichar a=[s characterAtIndex:n-1],b=[s characterAtIndex:n];if(a>=0xd800&&a<=0xdbff&&b>=0xdc00&&b<=0xdfff)--n;}return n;}
static double textWidth(NSAttributedString *s){CTLineRef line=CTLineCreateWithAttributedString((CFAttributedStringRef)s);double width=line?CTLineGetTypographicBounds(line,NULL,NULL,NULL):0;CFRelease(line);return width;}
static NSAttributedString *truncate(NSAttributedString *s,double width,NSString *mode){if([mode isEqualToString:kCATruncationNone]||textWidth(s)<=width||!s.length)return s;NSDictionary *attributes=[s attributesAtIndex:0 effectiveRange:NULL];NSAttributedString *ellipsis=[[[NSAttributedString alloc]initWithString:@"\u2026" attributes:attributes]autorelease];if(textWidth(ellipsis)>width)return [[[NSAttributedString alloc]initWithString:@""]autorelease];NSUInteger lo=0,hi=s.length;NSAttributedString *best=ellipsis;while(lo<=hi){NSUInteger n=lo+(hi-lo)/2;NSUInteger prefix=0,suffix=0;if([mode isEqualToString:kCATruncationStart])suffix=n;else if([mode isEqualToString:kCATruncationMiddle]){prefix=(n+1)/2;suffix=n/2;}else prefix=n;prefix=safePrefix(s.string,prefix);if(suffix&&safePrefix(s.string,s.length-suffix)!=s.length-suffix)--suffix;NSMutableAttributedString *candidate=[[[NSMutableAttributedString alloc]initWithString:@""]autorelease];if(prefix)[candidate appendAttributedString:[s attributedSubstringFromRange:NSMakeRange(0,prefix)]];[candidate appendAttributedString:ellipsis];if(suffix)[candidate appendAttributedString:[s attributedSubstringFromRange:NSMakeRange(s.length-suffix,suffix)]];if(textWidth(candidate)<=width){best=candidate;lo=n+1;}else{if(!n)break;hi=n-1;}}return best;}
}
@implementation CATextLayer
@synthesize font=_font,foregroundColor=_foregroundColor;
- (instancetype)init{if((self=[super init])){_fontSize=36;_foregroundColor=CGColorCreateGenericGray(1,1);_alignmentMode=[kCAAlignmentNatural copy];_truncationMode=[kCATruncationNone copy];_allowsFontSubpixelQuantization=YES;self.needsDisplayOnBoundsChange=YES;}return self;}
- (NSArray *)mineLayerKeys{return [[super mineLayerKeys]arrayByAddingObjectsFromArray:@[@"string",@"fontSize",@"wrapped",@"alignmentMode",@"truncationMode",@"allowsFontSubpixelQuantization"]];}
- (instancetype)initWithLayer:(id)layer{if((self=[super initWithLayer:layer])){self.font=[layer font];self.foregroundColor=[layer foregroundColor];}return self;}
- (void)setString:(id)v{if(v&&![v isKindOfClass:NSString.class]&&![v isKindOfClass:NSAttributedString.class])mineRaise(NSInvalidArgumentException,@"Text layer string must be a string or attributed string");if(v!=_string){[_string release];_string=[v copy];[self setNeedsDisplay];}}
- (void)setFont:(CFTypeRef)v{if(v!=_font){if(v)CFRetain(v);if(_font)CFRelease(_font);_font=v;[self setNeedsDisplay];}}
- (CFTypeRef)font{return _font;}
- (void)setFontSize:(CGFloat)v{if(!std::isfinite(v)||v<=0)mineRaise(NSInvalidArgumentException,@"Text font size must be positive");_fontSize=v;[self setNeedsDisplay];}
- (void)setForegroundColor:(CGColorRef)v{if(v!=_foregroundColor){CGColorRetain(v);CGColorRelease(_foregroundColor);_foregroundColor=v;[self setNeedsDisplay];}}
- (CGColorRef)foregroundColor{return _foregroundColor;}
- (void)setWrapped:(BOOL)v{_wrapped=v;[self setNeedsDisplay];}
- (void)setAlignmentMode:(NSString *)v{if(v!=_alignmentMode){[_alignmentMode release];_alignmentMode=[v copy];[self setNeedsDisplay];}}
- (void)setTruncationMode:(NSString *)v{if(v!=_truncationMode){[_truncationMode release];_truncationMode=[v copy];[self setNeedsDisplay];}}
- (void)display{[self mineDisplayRaster];}
- (CGSize)preferredFrameSize {
 if([self.layoutManager respondsToSelector:@selector(preferredSizeOfLayer:)])return [super preferredFrameSize];
 if(!_string || ![_string length])return CGSizeZero;
 CTFontRef font=fontForValue((id)_font,_fontSize);if(!font)return CGSizeZero;
 NSMutableAttributedString *text=[_string isKindOfClass:NSAttributedString.class]
     ? [[NSMutableAttributedString alloc]initWithAttributedString:_string]
     : [[NSMutableAttributedString alloc]initWithString:_string];
 @try {
  for(NSUInteger at=0;at<text.length;) {
   NSRange range;NSDictionary *attributes=[text attributesAtIndex:at effectiveRange:&range];
   id face=attributes[(id)kCTFontAttributeName];
   CGFloat size=[face respondsToSelector:@selector(pointSize)]?[face pointSize]:
       (face && mine_ctfont_native((CTFontRef)face)?CTFontGetSize((CTFontRef)face):_fontSize);
   CTFontRef runFont=face?fontForValue(face,size):(CTFontRef)CFRetain(font);
   [text addAttribute:(id)kCTFontAttributeName value:(id)runFont range:range];CFRelease(runFont);
   at=NSMaxRange(range);
  }
  CGSize size=CGSizeZero;CGFloat previousLeading=0;
  for(NSUInteger at=0;at<text.length;) {
   NSUInteger end=at;while(end<text.length && [text.string characterAtIndex:end]!='\n' && [text.string characterAtIndex:end]!='\r')++end;
   NSUInteger count=end-at;
   if(_wrapped && self.bounds.size.width>0 && count) {
    NSUInteger lo=1,hi=count,best=0;
    while(lo<=hi) {
     NSUInteger n=lo+(hi-lo)/2,safe=safePrefix(text.string,at+n)-at;
     if(!safe)safe=n;
     if(textWidth([text attributedSubstringFromRange:NSMakeRange(at,safe)])<=self.bounds.size.width){best=safe;lo=n+1;}
     else{if(!n)break;hi=n-1;}
    }
    if(!best)best=std::min<NSUInteger>(count,safePrefix(text.string,at+1)==at?2:1);
    if(best<count){NSUInteger space=best;while(space && [text.string characterAtIndex:at+space-1]!=' ')--space;if(space)best=space;}
    count=best;
   }
   CTLineRef line=CTLineCreateWithAttributedString((CFAttributedStringRef)[text attributedSubstringFromRange:NSMakeRange(at,count)]);
   if(!line)mineRaise(NSInternalInconsistencyException,@"Could not measure text layer");
   CGFloat ascent=0,descent=0,leading=0;
   double width=CTLineGetTypographicBounds(line,&ascent,&descent,&leading);CFRelease(line);
   if(!(ascent+descent>0)){ascent=CTFontGetAscent(font);descent=CTFontGetDescent(font);leading=CTFontGetLeading(font);}
   size.width=std::max(size.width,width);size.height+=previousLeading+ascent+descent;
   previousLeading=std::max(0.,(double)leading);
   at+=count;
   if(at==end && at<text.length){unichar first=[text.string characterAtIndex:at++];if(first=='\r' && at<text.length && [text.string characterAtIndex:at]=='\n')++at;}
  }
  size.width=ceil(size.width);size.height=ceil(size.height);
  return [self minePreferredFrameSizeForLocalSize:size];
 } @finally { [text release];CFRelease(font); }
}
- (void)mineEnumerateTextLines:(void (^)(CTLineRef,CGPoint))draw {
 if(!_string)return;CTFontRef font=fontForValue((id)_font,_fontSize);if(!font)return;
 NSMutableAttributedString *text=[_string isKindOfClass:NSAttributedString.class]?[[NSMutableAttributedString alloc]initWithAttributedString:_string]:[[NSMutableAttributedString alloc]initWithString:_string];
 @try{for(NSUInteger at=0;at<text.length;){NSRange range;NSDictionary *attrs=[text attributesAtIndex:at effectiveRange:&range];id face=attrs[(id)kCTFontAttributeName];CTFontRef runFont=face?fontForValue(face,[face respondsToSelector:@selector(pointSize)]?[face pointSize]:_fontSize):(CTFontRef)CFRetain(font);[text addAttribute:(id)kCTFontAttributeName value:(id)runFont range:range];CFRelease(runFont);if(!attrs[(id)kCTForegroundColorAttributeName]&&_foregroundColor)[text addAttribute:(id)kCTForegroundColorAttributeName value:(id)_foregroundColor range:range];at=NSMaxRange(range);}
 CGRect bounds=self.bounds;CGFloat baseline=bounds.origin.y+bounds.size.height;NSUInteger at=0;
 while(at<text.length){NSUInteger end=at;while(end<text.length&&[text.string characterAtIndex:end]!='\n'&&[text.string characterAtIndex:end]!='\r')++end;NSUInteger count=end-at;
 if(_wrapped&&count){NSUInteger lo=1,hi=count,best=0;while(lo<=hi){NSUInteger n=lo+(hi-lo)/2,safe=safePrefix(text.string,at+n)-at;if(!safe)safe=n;NSAttributedString *candidate=[text attributedSubstringFromRange:NSMakeRange(at,safe)];if(textWidth(candidate)<=bounds.size.width){best=safe;lo=n+1;}else{if(!n)break;hi=n-1;}}if(!best)best=std::min<NSUInteger>(count,2);if(best<count){NSUInteger space=best;while(space>0&&[text.string characterAtIndex:at+space-1]!=' ')--space;if(space)best=space;}count=best;}
 NSAttributedString *part=[text attributedSubstringFromRange:NSMakeRange(at,count)];if(!_wrapped)part=truncate(part,bounds.size.width,_truncationMode);CTLineRef line=CTLineCreateWithAttributedString((CFAttributedStringRef)part);CGFloat ascent=CTFontGetAscent(font),descent=CTFontGetDescent(font),leading=CTFontGetLeading(font);double width=line?CTLineGetTypographicBounds(line,&ascent,&descent,&leading):0;baseline-=ascent;if(baseline+ascent<bounds.origin.y){CFRelease(line);break;}CGFloat x=bounds.origin.x;if([_alignmentMode isEqualToString:kCAAlignmentCenter])x+=(bounds.size.width-width)/2;else if([_alignmentMode isEqualToString:kCAAlignmentRight])x+=bounds.size.width-width;if(line)draw(line,CGPointMake(x,baseline));CFRelease(line);baseline-=descent+std::max(0.,(double)leading);at+=count;if(at==end&&at<text.length){unichar first=[text.string characterAtIndex:at++];if(first=='\r'&&at<text.length&&[text.string characterAtIndex:at]=='\n')++at;}else if(!count&&at<text.length)++at;
 }
 }@finally{[text release];CFRelease(font);}
}
- (void)drawInContext:(CGContextRef)c {
 CGContextSaveGState(c);CGContextClipToRect(c,self.bounds);
 CGContextSetShouldSubpixelQuantizeFonts(c,_allowsFontSubpixelQuantization);
 @try { [self mineEnumerateTextLines:^(CTLineRef line,CGPoint position) {
  CGContextSetTextPosition(c,position.x,position.y);CTLineDraw(line,c);
 }]; } @finally { CGContextRestoreGState(c); }
}
- (void)dealloc{[_string release];if(_font)CFRelease(_font);CGColorRelease(_foregroundColor);[_alignmentMode release];[_truncationMode release];[super dealloc];}
@end
void mineCAEnumerateTextLayer(CATextLayer *layer,void (^draw)(CTLineRef,CGPoint)) {
 [layer mineEnumerateTextLines:draw];
}
@implementation CAConstraint
+ (instancetype)constraintWithAttribute:(CAConstraintAttribute)a relativeTo:(NSString *)name attribute:(CAConstraintAttribute)b{return [self constraintWithAttribute:a relativeTo:name attribute:b scale:1 offset:0];}
+ (instancetype)constraintWithAttribute:(CAConstraintAttribute)a relativeTo:(NSString *)name attribute:(CAConstraintAttribute)b offset:(CGFloat)offset{return [self constraintWithAttribute:a relativeTo:name attribute:b scale:1 offset:offset];}
+ (instancetype)constraintWithAttribute:(CAConstraintAttribute)a relativeTo:(NSString *)name attribute:(CAConstraintAttribute)b scale:(CGFloat)scale offset:(CGFloat)offset{return [[[self alloc]initWithAttribute:a relativeTo:name attribute:b scale:scale offset:offset]autorelease];}
- (instancetype)initWithAttribute:(CAConstraintAttribute)a relativeTo:(NSString *)name attribute:(CAConstraintAttribute)b scale:(CGFloat)scale offset:(CGFloat)offset{if((self=[super init])){if(a<0||a>7||b<0||b>7||!name.length||!std::isfinite(scale)||!std::isfinite(offset)){[self release];mineRaise(NSInvalidArgumentException,@"Invalid layer constraint");}_attribute=a;_sourceAttribute=b;_sourceName=[name copy];_scale=scale;_offset=offset;}return self;}
- (void)encodeWithCoder:(NSCoder *)c{[c encodeInteger:_attribute forKey:@"attribute"];[c encodeInteger:_sourceAttribute forKey:@"sourceAttribute"];[c encodeObject:_sourceName forKey:@"sourceName"];[c encodeDouble:_scale forKey:@"scale"];[c encodeDouble:_offset forKey:@"offset"];}
- (instancetype)initWithCoder:(NSCoder *)c{return [self initWithAttribute:(CAConstraintAttribute)[c decodeIntegerForKey:@"attribute"] relativeTo:[c decodeObjectForKey:@"sourceName"] attribute:(CAConstraintAttribute)[c decodeIntegerForKey:@"sourceAttribute"] scale:[c decodeDoubleForKey:@"scale"] offset:[c decodeDoubleForKey:@"offset"]];}
- (void)dealloc{[_sourceName release];[super dealloc];}
@end
namespace {
static double attribute(CGRect r,int a){switch(a){case 0:return r.origin.x;case 1:return r.origin.x+r.size.width/2;case 2:return r.origin.x+r.size.width;case 3:return r.size.width;case 4:return r.origin.y;case 5:return r.origin.y+r.size.height/2;case 6:return r.origin.y+r.size.height;default:return r.size.height;}}
static void solve(double value[8],bool have[8],int start,CGFloat &origin,CGFloat &size){if(have[start+3])size=std::max(0.,value[start+3]);else{for(int i=0;i<3;++i)for(int j=i+1;j<3;++j)if(have[start+i]&&have[start+j])size=std::max(0.,(value[start+j]-value[start+i])/((j-i)*.5));}for(int i=0;i<3;++i)if(have[start+i]){origin=value[start+i]-size*i*.5;break;}}
}
@implementation CAConstraintLayoutManager
+ (instancetype)layoutManager{return [[[self alloc]init]autorelease];}
- (void)layoutSublayersOfLayer:(CALayer *)layer{NSArray *children=layer.sublayers;for(NSUInteger pass=0;pass<=children.count;++pass){BOOL changed=NO;for(CALayer *child in children){double values[8]={};bool have[8]={};for(CAConstraint *constraint in child.constraints){if(![constraint isKindOfClass:CAConstraint.class])mineRaise(NSInvalidArgumentException,@"Layer constraints must contain CAConstraint objects");CALayer *source=nil;if([constraint.sourceName isEqualToString:@"superlayer"])source=layer;else for(CALayer *sibling in children)if([sibling.name isEqualToString:constraint.sourceName]){source=sibling;break;}if(!source)continue;CGRect sourceRect=source==layer?layer.bounds:source.frame;values[constraint.attribute]=attribute(sourceRect,constraint.sourceAttribute)*constraint.scale+constraint.offset;have[constraint.attribute]=true;}CGRect frame=child.frame;solve(values,have,0,frame.origin.x,frame.size.width);solve(values,have,4,frame.origin.y,frame.size.height);if(!NSEqualRects(frame,child.frame)){child.frame=frame;changed=YES;}}if(!changed)break;}}
@end
@implementation CALayer (CAConstraint)
- (void)addConstraint:(CAConstraint *)constraint{if(![constraint isKindOfClass:CAConstraint.class])mineRaise(NSInvalidArgumentException,@"Expected a layer constraint");self.constraints=self.constraints?[self.constraints arrayByAddingObject:constraint]:@[constraint];[self.superlayer setNeedsLayout];}
@end
@implementation CAScrollLayer
- (instancetype)init{if((self=[super init])){_scrollMode=[kCAScrollBoth copy];self.masksToBounds=YES;}return self;}
- (NSArray *)mineLayerKeys{return [[super mineLayerKeys]arrayByAddingObject:@"scrollMode"];}
- (void)scrollToPoint:(CGPoint)p{CGRect b=self.bounds;if([_scrollMode isEqualToString:kCAScrollBoth]||[_scrollMode isEqualToString:kCAScrollHorizontally])b.origin.x=p.x;if([_scrollMode isEqualToString:kCAScrollBoth]||[_scrollMode isEqualToString:kCAScrollVertically])b.origin.y=p.y;self.bounds=b;}
- (void)scrollToRect:(CGRect)r{CGRect b=self.bounds;CGPoint p=b.origin;if(CGRectGetMinX(r)<CGRectGetMinX(b))p.x=CGRectGetMinX(r);else if(CGRectGetMaxX(r)>CGRectGetMaxX(b))p.x=CGRectGetMaxX(r)-b.size.width;if(CGRectGetMinY(r)<CGRectGetMinY(b))p.y=CGRectGetMinY(r);else if(CGRectGetMaxY(r)>CGRectGetMaxY(b))p.y=CGRectGetMaxY(r)-b.size.height;[self scrollToPoint:p];}
- (void)dealloc{[_scrollMode release];[super dealloc];}
@end
@implementation CATiledLayer
- (instancetype)init{if((self=[super init])){_tileSize=(CGSize){256,256};_levelsOfDetail=1;self.needsDisplayOnBoundsChange=YES;}return self;}
+ (CFTimeInterval)fadeDuration{return .25;}
- (NSArray *)mineLayerKeys{return [[super mineLayerKeys]arrayByAddingObjectsFromArray:@[@"tileSize",@"levelsOfDetail",@"levelsOfDetailBias"]];}
- (void)setTileSize:(CGSize)v{if(v.width<=0||v.height<=0||!std::isfinite(v.width)||!std::isfinite(v.height))mineRaise(NSInvalidArgumentException,@"Tile dimensions must be positive");_tileSize=v;[self setNeedsDisplay];}
- (void)display{[self mineDisplayRaster];}
- (void)drawInContext:(CGContextRef)c{CGRect b=self.bounds;for(double y=b.origin.y;y<CGRectGetMaxY(b);y+=_tileSize.height)for(double x=b.origin.x;x<CGRectGetMaxX(b);x+=_tileSize.width){CGContextSaveGState(c);CGContextClipToRect(c,CGRectIntersection(b,(CGRect){{x,y},_tileSize}));@try{[super drawInContext:c];}@finally{CGContextRestoreGState(c);}}}
@end
