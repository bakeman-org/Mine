/* SPDX-License-Identifier: MIT */
#import "CAAnimationPrivate.h"
#import "../CoreGraphics/MineImageInternal.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <vector>

CAEmitterLayerEmitterShape const kCAEmitterLayerPoint=@"point", kCAEmitterLayerLine=@"line",
    kCAEmitterLayerRectangle=@"rectangle", kCAEmitterLayerCuboid=@"cuboid", kCAEmitterLayerCircle=@"circle", kCAEmitterLayerSphere=@"sphere";
CAEmitterLayerEmitterMode const kCAEmitterLayerPoints=@"points", kCAEmitterLayerOutline=@"outline",
    kCAEmitterLayerSurface=@"surface", kCAEmitterLayerVolume=@"volume";
CAEmitterLayerRenderMode const kCAEmitterLayerUnordered=@"unordered", kCAEmitterLayerOldestFirst=@"oldestFirst",
    kCAEmitterLayerOldestLast=@"oldestLast", kCAEmitterLayerBackToFront=@"backToFront", kCAEmitterLayerAdditive=@"additive";

static NSArray *cellKeys(void) {
    static NSArray *keys;
    @synchronized(CAEmitterCell.class) {
        if (!keys) keys = [@[@"name",@"enabled",@"birthRate",@"lifetime",@"lifetimeRange",@"emissionLatitude",
            @"emissionLongitude",@"emissionRange",@"velocity",@"velocityRange",@"xAcceleration",@"yAcceleration",
            @"zAcceleration",@"scale",@"scaleRange",@"scaleSpeed",@"spin",@"spinRange",@"redRange",@"greenRange",
            @"blueRange",@"alphaRange",@"redSpeed",@"greenSpeed",@"blueSpeed",@"alphaSpeed",@"contents",@"contentsRect",
            @"contentsScale",@"minificationFilter",@"magnificationFilter",@"minificationFilterBias",@"emitterCells",
            @"style",@"duration",@"beginTime",@"timeOffset",@"repeatDuration",@"repeatCount",@"autoreverses",@"speed",@"fillMode"] retain];
    }
    return keys;
}

@implementation CAEmitterCell {
    CGColorRef _color;
    CGImageRef _sprite;
    NSCache *_tints;
}
+ (instancetype)emitterCell { return [[[self alloc] init] autorelease]; }
- (instancetype)init {
    if ((self=[super init])) {
        _enabled=YES; _scale=_speed=_contentsScale=1;
        _contentsRect=CGRectMake(0,0,1,1); _duration=INFINITY;
        _minificationFilter=[kCAFilterLinear copy]; _magnificationFilter=[kCAFilterLinear copy];
        _fillMode=[kCAFillModeRemoved copy];
    }
    return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[self init])) {
        for (NSString *key in cellKeys())
            if ([coder containsValueForKey:key]) [self setValue:[coder decodeObjectForKey:key] forKey:key];
        NSArray *rgba=[coder decodeObjectForKey:@"color"];
        if (rgba.count==4) {
            CGColorRef color=CGColorCreateGenericRGB([rgba[0] doubleValue],[rgba[1] doubleValue],
                                                      [rgba[2] doubleValue],[rgba[3] doubleValue]);
            self.color=color; CGColorRelease(color);
        }
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    for (NSString *key in cellKeys()) {
        id value=[self valueForKey:key];
        if ([value conformsToProtocol:@protocol(NSCoding)]) [coder encodeObject:value forKey:key];
    }
    if (_color) {
        const CGFloat *c=CGColorGetComponents(_color);
        size_t n=CGColorGetNumberOfComponents(_color);
        if (n==2 || n==4) [coder encodeObject:@[@(c[0]),@(c[n==2?0:1]),@(c[n==2?0:2]),@(c[n-1])] forKey:@"color"];
    }
}
- (id)copyWithZone:(NSZone *)zone {
    CAEmitterCell *copy=[[[self class] allocWithZone:zone] init];
    for (NSString *key in cellKeys()) [copy setValue:[self valueForKey:key] forKey:key];
    copy.color=_color;
    return copy;
}
- (CGColorRef)color { return _color; }
- (void)setColor:(CGColorRef)color {
    if (color!=_color) { CGColorRetain(color); CGColorRelease(_color); _color=color; }
}
- (void)mineClearSprite { CGImageRelease(_sprite); _sprite=nullptr; [_tints removeAllObjects]; }
- (void)setContents:(id)contents {
    if (contents!=_contents) { [contents retain]; [_contents release]; _contents=contents; [self mineClearSprite]; }
}
- (void)setContentsRect:(CGRect)rect {
    if (!CGRectEqualToRect(rect,_contentsRect)) { _contentsRect=rect; [self mineClearSprite]; }
}
- (CGImageRef)mineSprite:(uint32_t)tint {
    if (!_contents || CFGetTypeID((CFTypeRef)_contents)!=CGImageGetTypeID()) return nullptr;
    if (!_sprite) {
        CGImageRef source=(CGImageRef)_contents;
        if (CGRectEqualToRect(_contentsRect,CGRectMake(0,0,1,1))) _sprite=CGImageRetain(source);
        else {
            double w=CGImageGetWidth(source), h=CGImageGetHeight(source);
            _sprite=CGImageCreateWithImageInRect(source,CGRectMake(_contentsRect.origin.x*w,_contentsRect.origin.y*h,
                                                         _contentsRect.size.width*w,_contentsRect.size.height*h));
        }
    }
    if (!_sprite || tint==0xffffff) return _sprite;
    NSNumber *key=@(tint);
    CGImageRef image=(CGImageRef)[_tints objectForKey:key];
    if (image) return image;
    size_t width=CGImageGetWidth(_sprite),height=CGImageGetHeight(_sprite),length=0;
    unsigned char *pixels=mine_cgimage_copy_rgba8(_sprite,&length);
    if (!pixels || length/4!=width*height) { free(pixels); return nullptr; }
    uint32_t *out=(uint32_t *)pixels;
    for (size_t i=0;i<length/4;i++) {
        unsigned char *p=pixels+4*i;
        unsigned a=p[3],r=(p[0]*(tint>>16)*a+32512)/65025,
                 g=(p[1]*((tint>>8)&255)*a+32512)/65025,b=(p[2]*(tint&255)*a+32512)/65025;
        out[i]=(a<<24)|(r<<16)|(g<<8)|b;
    }
    image=mine_cgimage_from_bitmap(out,width,height);
    if (image) {
        if (!_tints) { _tints=[NSCache new]; _tints.countLimit=64; _tints.totalCostLimit=4*1024*1024; }
        [_tints setObject:(id)image forKey:key cost:length];
        [(id)image autorelease];
    }
    return image;
}
- (void)dealloc {
    CGColorRelease(_color); CGImageRelease(_sprite); [_tints release]; [_contents release]; [_name release];
    [_emitterCells release]; [_style release]; [_minificationFilter release]; [_magnificationFilter release]; [_fillMode release];
    [super dealloc];
}
@end

namespace {
struct V3 { double x=0,y=0,z=0; };
struct Random {
    uint64_t state;
    double unit() {
        uint64_t z=(state+=0x9e3779b97f4a7c15ULL);
        z=(z^(z>>30))*0xbf58476d1ce4e5b9ULL;
        z=(z^(z>>27))*0x94d049bb133111ebULL;
        return ((z^(z>>31))>>11)*0x1p-53;
    }
    double spread(double radius) { return (2*unit()-1)*radius; }
};
struct Particle { CAEmitterCell *cell; V3 position; double age,scale,angle,alpha; uint32_t tint; };
static V3 surface(CAEmitterLayer *layer, Random &random) {
    double a=layer.emitterSize.width*.5,b=layer.emitterSize.height*.5,c=layer.emitterDepth*.5;
    NSString *shape=layer.emitterShape,*mode=layer.emitterMode;
    bool points=[mode isEqual:kCAEmitterLayerPoints], outline=[mode isEqual:kCAEmitterLayerOutline];
    auto sign=[&](){return random.unit()<.5?-1.:1.;};
    if ([shape isEqual:kCAEmitterLayerPoint]) return {};
    if ([shape isEqual:kCAEmitterLayerLine]) return {points ? sign()*a : random.spread(a),0,0};
    if ([shape isEqual:kCAEmitterLayerCircle] || [shape isEqual:kCAEmitterLayerSphere]) {
        bool sphere=[shape isEqual:kCAEmitterLayerSphere];
        constexpr double pi=3.14159265358979323846;
        double theta=points?pi*.5*(unsigned)(random.unit()*4):random.unit()*2*pi;
        double z=sphere && !outline && !points?random.spread(1):0,xy=std::sqrt(std::max(0.,1-z*z));
        double radius=sphere?([mode isEqual:kCAEmitterLayerVolume]?std::cbrt(random.unit()):1.):
                             (!outline&&!points?std::sqrt(random.unit()):1.);
        return {a*radius*xy*std::cos(theta),b*radius*xy*std::sin(theta),c*radius*z};
    }
    bool box=[shape isEqual:kCAEmitterLayerCuboid];
    V3 v={random.spread(a),random.spread(b),box?random.spread(c):0};
    if (points) return {sign()*a,sign()*b,box?sign()*c:0};
    if (box && outline) {
        unsigned axis=(unsigned)(random.unit()*3);
        if(axis!=0)v.x=sign()*a; if(axis!=1)v.y=sign()*b; if(axis!=2)v.z=sign()*c;
    } else if (box && [mode isEqual:kCAEmitterLayerSurface]) {
        double ab=std::abs(a*b),bc=std::abs(b*c),ca=std::abs(c*a),face=random.unit()*(ab+bc+ca);
        if(face<ab)v.z=sign()*c;else if(face<ab+bc)v.x=sign()*a;else v.y=sign()*b;
    } else if (outline) {
        if (random.unit()*(std::abs(a)+std::abs(b))<std::abs(a)) v.y=sign()*b; else v.x=sign()*a;
    }
    return v;
}
struct Motion {
    V3 origin,velocity,acceleration;
    V3 at(double t) const {
        return {origin.x+velocity.x*t+acceleration.x*t*t*.5,origin.y+velocity.y*t+acceleration.y*t*t*.5,
                origin.z+velocity.z*t+acceleration.z*t*t*.5};
    }
};
static void collect(CAEmitterLayer *layer, NSArray<CAEmitterCell *> *cells, double time, double stop, const Motion &parent,
                    uint64_t seed, std::vector<CAEmitterCell *> &ancestors, std::vector<Particle> &out) {
    size_t ordinal=0;
    for (CAEmitterCell *cell in cells) {
        uint64_t branch=seed+(++ordinal)*0x9e3779b97f4a7c15ULL;
        double rate=cell.birthRate*layer.birthRate, life=(cell.lifetime+std::abs(cell.lifetimeRange))*layer.lifetime;
        if (!cell.enabled || !(rate>0) || !(life>0) || !std::isfinite(rate) || !std::isfinite(life) || !(cell.speed>0)) continue;
        if (std::find(ancestors.begin(),ancestors.end(),cell)!=ancestors.end()) continue;
        double age=(time-cell.beginTime)*cell.speed+cell.timeOffset;
        double last=(stop-cell.beginTime)*cell.speed+cell.timeOffset;
        double duration=cell.duration;
        if (cell.repeatCount>0) duration*=cell.repeatCount;
        if (cell.repeatDuration>0) duration=std::min(duration,cell.repeatDuration);
        last=std::min({age,last,duration});
        if (!(last>=0) || age<=0 || last*rate>=0x1p63) continue;
        double descendants=0;
        for (CAEmitterCell *child in cell.emitterCells) descendants=std::max<double>(descendants,(child.lifetime+std::abs(child.lifetimeRange))*layer.lifetime);
        uint64_t first=(uint64_t)std::max(0.,std::floor((age-life-descendants)*rate));
        uint64_t limit=(uint64_t)std::floor(last*rate);
        for (uint64_t i=first;i<=limit;++i) {
            Random random{branch^(i*0xd6e8feb86659fd93ULL)};
            double birth=(i+random.unit())/rate;
            if(birth>last)continue;
            double particleAge=age-birth, lifetime=(cell.lifetime+random.spread(cell.lifetimeRange))*layer.lifetime;
            if(!(lifetime>0) || particleAge>lifetime+descendants)continue;
            V3 spawn=parent.at((birth-cell.timeOffset)/cell.speed+cell.beginTime);
            if(ancestors.empty()) { auto offset=surface(layer,random); spawn.x+=offset.x;spawn.y+=offset.y;spawn.z+=offset.z; }
            double longitude=cell.emissionLongitude+random.spread(cell.emissionRange*.5),
                   latitude=cell.emissionLatitude+(layer.preservesDepth?random.spread(cell.emissionRange*.5):0.);
            double velocity=(cell.velocity+random.spread(cell.velocityRange))*layer.velocity;
            Motion motion{spawn,{velocity*std::cos(longitude)*std::cos(latitude),velocity*std::sin(longitude)*std::cos(latitude),
                                     velocity*std::sin(latitude)},{cell.xAcceleration,cell.yAcceleration,cell.zAcceleration}};
            if (cell.contents && particleAge<=lifetime) {
                double scale=(cell.scale+random.spread(cell.scaleRange)+cell.scaleSpeed*particleAge)*layer.scale;
                double angle=(cell.spin+random.spread(cell.spinRange))*layer.spin*particleAge;
                const CGFloat *v=cell.color?CGColorGetComponents(cell.color):nullptr;
                size_t n=v?CGColorGetNumberOfComponents(cell.color):0;
                auto channel=[&](unsigned index, double range, double speed) {
                    double base=n==4?v[index]:n==2?v[index==3?1:0]:1;
                    return std::clamp(base+random.spread(range)+speed*particleAge,0.,1.);
                };
                unsigned red=std::lround(255*channel(0,cell.redRange,cell.redSpeed)),green=std::lround(255*channel(1,cell.greenRange,cell.greenSpeed)),
                         blue=std::lround(255*channel(2,cell.blueRange,cell.blueSpeed));
                double alpha=channel(3,cell.alphaRange,cell.alphaSpeed);
                if (scale>0 && alpha>0) out.push_back({cell,motion.at(particleAge),particleAge,scale,angle,alpha,(red<<16)|(green<<8)|blue});
            }
            if (cell.emitterCells.count) {
                ancestors.push_back(cell);
                collect(layer,cell.emitterCells,particleAge,lifetime,motion,random.state,ancestors,out);
                ancestors.pop_back();
            }
        }
    }
}
}

@interface CALayer (MineEmitterState)
- (NSArray *)mineLayerKeys;
@end

@implementation CAEmitterLayer {
    NSArray *_emitterCells;
    CFTimeInterval _epoch, _sampleTime;
    BOOL _snapshot;
}
- (instancetype)init {
    if ((self=[super init])) {
        _birthRate=_lifetime=_velocity=_scale=_spin=1;
        _emitterShape=[kCAEmitterLayerPoint copy]; _emitterMode=[kCAEmitterLayerVolume copy]; _renderMode=[kCAEmitterLayerUnordered copy];
        _epoch=CACurrentMediaTime();
    }
    return self;
}
- (NSArray *)mineLayerKeys {
    return [[super mineLayerKeys] arrayByAddingObjectsFromArray:@[@"birthRate",@"lifetime",@"velocity",@"scale",@"spin",
        @"emitterPosition",@"emitterZPosition",@"emitterSize",@"emitterDepth",@"emitterShape",@"emitterMode",@"renderMode",@"preservesDepth",@"seed"]];
}
- (instancetype)initWithLayer:(id)layer {
    if ((self=[super initWithLayer:layer])) {
        auto source=(CAEmitterLayer *)layer;
        _snapshot=YES; _epoch=source->_epoch; _sampleTime=source->_sampleTime;
        _emitterCells=[source->_emitterCells copy];
    }
    return self;
}
- (void)setEmitterCells:(NSArray *)cells {
    NSArray *next=[cells copy];
    [_emitterCells release]; _emitterCells=next;
    [self mineEnsureClock]; [self mineInvalidateHost];
}
- (NSArray *)emitterCells { return _emitterCells; }
- (BOOL)mineNeedsDisplayClock {
    if (_snapshot || self.hidden || !_emitterCells.count || !(_birthRate>0) || !(_lifetime>0) || self.speed==0) return NO;
    for (CAEmitterCell *cell in _emitterCells)
        if (cell.enabled && cell.birthRate>0 && cell.lifetime+std::abs(cell.lifetimeRange)>0) return YES;
    return NO;
}
- (void)mineDisplayTree { [self mineEnsureClock]; [super mineDisplayTree]; }
- (CFTimeInterval)mineNextFrameTime:(CFTimeInterval)time {
    return [self mineNeedsDisplayClock] ? time : [super mineNextFrameTime:time];
}
- (CALayer *)minePresentationAtTime:(CFTimeInterval)time {
    CAEmitterLayer *snapshot=(CAEmitterLayer *)[super minePresentationAtTime:time];
    snapshot->_sampleTime=[self convertTime:time fromLayer:nil] - (self.beginTime==0 ? _epoch*self.speed : 0);
    return snapshot;
}
- (void)mineEnumerateParticles:(void (^)(CGImageRef,CGPoint,CGSize,CGFloat,CGFloat))draw {
    if (!draw) return;
    if (!_snapshot) { [(CAEmitterLayer *)self.presentationLayer mineEnumerateParticles:draw]; return; }
    if (!std::isfinite(_sampleTime) || _sampleTime<=0) return;
    Motion origin{{_emitterPosition.x,_emitterPosition.y,_emitterZPosition},{},{}};
    std::vector<Particle> particles;
    std::vector<CAEmitterCell *> ancestors;
    collect(self,_emitterCells,_sampleTime,_sampleTime,origin,_seed,ancestors,particles);
    if ([_renderMode isEqual:kCAEmitterLayerBackToFront])
        std::stable_sort(particles.begin(),particles.end(),[](const auto &a,const auto &b){return a.position.z<b.position.z;});
    else if ([_renderMode isEqual:kCAEmitterLayerOldestFirst] || [_renderMode isEqual:kCAEmitterLayerOldestLast]) {
        bool older=[_renderMode isEqual:kCAEmitterLayerOldestFirst];
        std::stable_sort(particles.begin(),particles.end(),[&](const auto &a,const auto &b){return older?a.age>b.age:a.age<b.age;});
    }
    for (const auto &particle:particles) {
        CGImageRef image=[particle.cell mineSprite:particle.tint];
        if (!image || !(particle.cell.contentsScale>0)) continue;
        double scale=particle.scale/particle.cell.contentsScale;
        draw(image,{particle.position.x,particle.position.y},{CGImageGetWidth(image)*scale,CGImageGetHeight(image)*scale},particle.angle,particle.alpha);
    }
}
- (void)drawInContext:(CGContextRef)context {
    [super drawInContext:context];
    [self mineEnumerateParticles:^(CGImageRef image, CGPoint p, CGSize size, CGFloat angle, CGFloat opacity) {
        CGContextSaveGState(context);
        CGContextTranslateCTM(context,p.x,p.y);
        if(angle) CGContextRotateCTM(context,angle);
        CGContextSetAlpha(context,opacity);
        if ([_renderMode isEqual:kCAEmitterLayerAdditive]) CGContextSetBlendMode(context,kCGBlendModePlusLighter);
        CGContextDrawImage(context,CGRectMake(-size.width/2,-size.height/2,size.width,size.height),image);
        CGContextRestoreGState(context);
    }];
}
- (void)dealloc { [_emitterCells release];[_emitterShape release];[_emitterMode release];[_renderMode release];[super dealloc]; }
@end
