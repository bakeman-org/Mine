/* SPDX-License-Identifier: MIT -- piecewise video layer parameters and immutable snapshots. */
#import "MineAVVideoComposition.h"
#include <math.h>
#include <string.h>

static void invalid(NSString *why) { @throw [NSException exceptionWithName:NSInvalidArgumentException reason:why userInfo:nil]; }
static BOOL finiteTime(CMTime t) {return CMTIME_IS_VALID(t) && !(t.flags&kCMTimeFlags_ImpliedValueFlagsMask) && t.timescale>0 && t.epoch==0;}
static BOOL validRange(CMTimeRange range) {
    return finiteTime(range.start) && range.start.value>=0 && finiteTime(range.duration) && range.duration.value>=0 && finiteTime(CMTimeRangeGetEnd(range));
}
static NSArray *snapshots(NSArray *objects) {
    NSMutableArray *result=[NSMutableArray arrayWithCapacity:objects.count];
    for(id object in objects){
        if(![object respondsToSelector:@selector(copyWithZone:)]){[result addObject:object];continue;}
        id copy=[object copy];[result addObject:copy];[copy release];
    }
    return [result copy];
}

typedef struct {CGFloat v[6];} Vector;
typedef struct {CMTimeRange time;Vector from,to;} Ramp;
static Vector transformVector(CGAffineTransform t){return (Vector){{t.a,t.b,t.c,t.d,t.tx,t.ty}};}
static CGAffineTransform transformValue(Vector v){return CGAffineTransformMake(v.v[0],v.v[1],v.v[2],v.v[3],v.v[4],v.v[5]);}
static Vector rectVector(CGRect r){return (Vector){{r.origin.x,r.origin.y,r.size.width,r.size.height}};}
static CGRect rectValue(Vector v){return CGRectMake(v.v[0],v.v[1],v.v[2],v.v[3]);}
static Vector interpolate(Ramp ramp,CMTime time) {
    double f=ramp.time.duration.value?CMTimeGetSeconds(CMTimeSubtract(time,ramp.time.start))/CMTimeGetSeconds(ramp.time.duration):1;
    f=fmax(0,fmin(1,f)); Vector value;
    for(unsigned i=0;i<6;i++)value.v[i]=ramp.from.v[i]+(ramp.to.v[i]-ramp.from.v[i])*f;
    return value;
}
// A zero-duration event holds a fixed value through the next event.
// get...Ramp returns the first following ramp when the requested time is in a gap.
static BOOL query(NSArray *values,CMTime time,Ramp *out) {
    if(!finiteTime(time))return NO;
    for(NSUInteger i=0;i<values.count;i++){
        Ramp r;[values[i] getValue:&r];CMTime next=kCMTimePositiveInfinity;
        if(i+1<values.count){Ramp after;[values[i+1] getValue:&after];next=after.time.start;}
        CMTime end=CMTimeRangeGetEnd(r.time);
        if(!r.time.duration.value){r.time.duration=CMTimeSubtract(next,r.time.start);end=next;}
        else if(CMTimeCompare(next,end)<0){
            r.to=interpolate(r,next);r.time.duration=CMTimeSubtract(next,r.time.start);end=next;
        }
        if(CMTimeCompare(time,end)<0){*out=r;return YES;}
    }
    return NO;
}
static Vector sample(NSArray *values,CMTime t,Vector fallback) {
    for(NSValue *value in values){Ramp r;[value getValue:&r];if(CMTimeCompare(t,r.time.start)<0)break;fallback=interpolate(r,t);}
    return fallback;
}
static void insert(NSMutableArray *values,Ramp r) {
    if(!validRange(r.time))invalid(@"Invalid video ramp time range.");
    for(unsigned i=0;i<6;i++)if(!isfinite(r.from.v[i])||!isfinite(r.to.v[i]))invalid(@"Video ramp parameters must be finite.");
    CMTime end=CMTimeRangeGetEnd(r.time);NSUInteger index=0;
    while(index<values.count){Ramp old;[values[index]getValue:&old];if(CMTimeCompare(old.time.start,r.time.start)>=0)break;index++;}
    while(index<values.count){
        Ramp old;[values[index]getValue:&old];
        if(CMTimeCompare(old.time.start,r.time.start)!=0 && CMTimeCompare(old.time.start,end)>=0)break;
        [values removeObjectAtIndex:index];
    }
    [values insertObject:[NSValue valueWithBytes:&r objCType:@encode(Ramp)] atIndex:index];
}
@interface AVVideoCompositionLayerInstruction () {
@protected CMPersistentTrackID _trackID;
    NSMutableArray *_transforms,*_opacities,*_crops;
}
@end
@implementation AVVideoCompositionLayerInstruction
- (instancetype)init {if((self=[super init])){_transforms=[NSMutableArray new];_opacities=[NSMutableArray new];_crops=[NSMutableArray new];}return self;}
- (CMPersistentTrackID)trackID{return _trackID;}
- (id)mineCopy:(Class)cls {
    AVVideoCompositionLayerInstruction *copy=[cls new];copy->_trackID=_trackID;
    [copy->_transforms addObjectsFromArray:_transforms];[copy->_opacities addObjectsFromArray:_opacities];[copy->_crops addObjectsFromArray:_crops];return copy;
}
- (id)copyWithZone:(NSZone *)zone{return [self mineCopy:AVVideoCompositionLayerInstruction.class];}
- (id)mutableCopyWithZone:(NSZone *)zone{return [self mineCopy:AVMutableVideoCompositionLayerInstruction.class];}
- (BOOL)getTransformRampForTime:(CMTime)t startTransform:(CGAffineTransform *)a endTransform:(CGAffineTransform *)b timeRange:(CMTimeRange *)range {
    Ramp r;if(!query(_transforms,t,&r))return NO;if(a)*a=transformValue(r.from);if(b)*b=transformValue(r.to);if(range)*range=r.time;return YES;
}
- (BOOL)getOpacityRampForTime:(CMTime)t startOpacity:(float *)a endOpacity:(float *)b timeRange:(CMTimeRange *)range {
    Ramp r;if(!query(_opacities,t,&r))return NO;if(a)*a=(float)r.from.v[0];if(b)*b=(float)r.to.v[0];if(range)*range=r.time;return YES;
}
- (BOOL)getCropRectangleRampForTime:(CMTime)t startCropRectangle:(CGRect *)a endCropRectangle:(CGRect *)b timeRange:(CMTimeRange *)range {
    Ramp r;if(!query(_crops,t,&r))return NO;if(a)*a=rectValue(r.from);if(b)*b=rectValue(r.to);if(range)*range=r.time;return YES;
}
- (void)mineEvaluateTime:(CMTime)t transform:(CGAffineTransform *)transform opacity:(CGFloat *)opacity crop:(CGRect *)crop {
    *transform=transformValue(sample(_transforms,t,transformVector(CGAffineTransformIdentity)));
    *opacity=sample(_opacities,t,(Vector){{1}}).v[0];
    *crop=rectValue(sample(_crops,t,rectVector(CGRectNull)));
}
- (BOOL)mineChangesWithTime {
    for(NSArray *a in @[_transforms,_opacities,_crops])for(NSValue *v in a){
        Ramp r;[v getValue:&r];if(r.time.start.value || memcmp(&r.from,&r.to,sizeof(Vector)))return YES;
    }
    return NO;
}
- (BOOL)mineIsIdentity {
    if(!_transforms.count && !_opacities.count && !_crops.count)return YES;
    CGAffineTransform t;CGFloat opacity;CGRect crop;
    [self mineEvaluateTime:kCMTimeZero transform:&t opacity:&opacity crop:&crop];
    return ![self mineChangesWithTime] && CGAffineTransformEqualToTransform(t,CGAffineTransformIdentity) && opacity==1 && CGRectIsNull(crop);
}
- (void)dealloc {[_transforms release];[_opacities release];[_crops release];[super dealloc];}
@end
@implementation AVMutableVideoCompositionLayerInstruction
@dynamic trackID;
+ (instancetype)videoCompositionLayerInstruction{return [[[self alloc]init]autorelease];}
+ (instancetype)videoCompositionLayerInstructionWithAssetTrack:(AVAssetTrack *)track {
    if(![track isKindOfClass:AVAssetTrack.class])invalid(@"A video layer needs a source track.");
    AVMutableVideoCompositionLayerInstruction *layer=[self videoCompositionLayerInstruction];layer.trackID=track.trackID;return layer;
}
- (void)setTrackID:(CMPersistentTrackID)track{_trackID=track;}
- (void)setTransform:(CGAffineTransform)v atTime:(CMTime)t{[self setTransformRampFromStartTransform:v toEndTransform:v timeRange:CMTimeRangeMake(t,kCMTimeZero)];}
- (void)setTransformRampFromStartTransform:(CGAffineTransform)a toEndTransform:(CGAffineTransform)b timeRange:(CMTimeRange)r{insert(_transforms,(Ramp){r,transformVector(a),transformVector(b)});}
- (void)setOpacity:(float)v atTime:(CMTime)t{[self setOpacityRampFromStartOpacity:v toEndOpacity:v timeRange:CMTimeRangeMake(t,kCMTimeZero)];}
- (void)setOpacityRampFromStartOpacity:(float)a toEndOpacity:(float)b timeRange:(CMTimeRange)r {
    if(a<0 || a>1 || b<0 || b>1)invalid(@"Layer opacity must be between zero and one.");
    insert(_opacities,(Ramp){r,{{a}},{{b}}});
}
- (void)setCropRectangle:(CGRect)v atTime:(CMTime)t{[self setCropRectangleRampFromStartCropRectangle:v toEndCropRectangle:v timeRange:CMTimeRangeMake(t,kCMTimeZero)];}
- (void)setCropRectangleRampFromStartCropRectangle:(CGRect)a toEndCropRectangle:(CGRect)b timeRange:(CMTimeRange)r{insert(_crops,(Ramp){r,rectVector(a),rectVector(b)});}
@end

@interface AVVideoCompositionInstruction () {
@protected CMTimeRange _timeRange; BOOL _enablePostProcessing;CGColorRef _backgroundColor;NSArray *_layers;
}
@end
@implementation AVVideoCompositionInstruction
- (instancetype)init{if((self=[super init])){_timeRange=kCMTimeRangeInvalid;_enablePostProcessing=YES;_layers=[@[] retain];}return self;}
- (CMTimeRange)timeRange{return _timeRange;}
- (BOOL)enablePostProcessing{return _enablePostProcessing;}
- (NSArray *)layerInstructions{return _layers;}
- (CGColorRef)backgroundColor{return _backgroundColor;}
- (BOOL)containsTweening{for(AVVideoCompositionLayerInstruction *l in _layers)if([l mineChangesWithTime])return YES;return NO;}
- (NSArray *)requiredSourceTrackIDs {
    NSMutableArray *ids=[NSMutableArray array];
    for(AVVideoCompositionLayerInstruction *l in _layers){NSNumber *n=@(l.trackID);if(![ids containsObject:n])[ids addObject:n];}
    return [[ids copy]autorelease];
}
- (CMPersistentTrackID)passthroughTrackID {
    AVVideoCompositionLayerInstruction *l=_layers.firstObject;
    return _layers.count==1 && !_backgroundColor && [l mineIsIdentity]?l.trackID:kCMPersistentTrackID_Invalid;
}
- (id)mineCopy:(Class)cls {
    AVVideoCompositionInstruction *copy=[cls new];copy->_timeRange=_timeRange;copy->_enablePostProcessing=_enablePostProcessing;
    copy->_backgroundColor=_backgroundColor?CGColorRetain(_backgroundColor):NULL;
    [copy->_layers release];copy->_layers=snapshots(_layers);return copy;
}
- (id)copyWithZone:(NSZone *)z{return [self mineCopy:AVVideoCompositionInstruction.class];}
- (id)mutableCopyWithZone:(NSZone *)z{return [self mineCopy:AVMutableVideoCompositionInstruction.class];}
- (void)dealloc{if(_backgroundColor)CGColorRelease(_backgroundColor);[_layers release];[super dealloc];}
@end
@implementation AVMutableVideoCompositionInstruction
@dynamic timeRange,enablePostProcessing,layerInstructions,backgroundColor;
+ (instancetype)videoCompositionInstruction{return [[[self alloc]init]autorelease];}
- (void)setTimeRange:(CMTimeRange)v{_timeRange=v;}
- (void)setEnablePostProcessing:(BOOL)v{_enablePostProcessing=v;}
- (void)setBackgroundColor:(CGColorRef)v {if(v)CGColorRetain(v);if(_backgroundColor)CGColorRelease(_backgroundColor);_backgroundColor=v;}
- (void)setLayerInstructions:(NSArray *)values {
    for(id l in values)if(![l isKindOfClass:AVVideoCompositionLayerInstruction.class])invalid(@"Invalid video layer instruction.");
    NSArray *copy=[values copy];[_layers release];_layers=copy?:[@[] retain];
}
@end

@interface AVVideoComposition () {
@protected CGSize _renderSize;CMTime _frameDuration;float _renderScale;NSArray *_instructions;
}
@end
@implementation AVVideoComposition
- (instancetype)init {if((self=[super init])){_renderScale=1;_frameDuration=kCMTimeInvalid;_instructions=[@[] retain];}return self;}
- (CGSize)renderSize{return _renderSize;}
- (float)renderScale{return _renderScale;}
- (CMTime)frameDuration{return _frameDuration;}
- (NSArray *)instructions{return _instructions;}
- (id)mineCopy:(Class)cls {
    AVVideoComposition *c=[cls new];c->_renderSize=_renderSize;c->_renderScale=_renderScale;c->_frameDuration=_frameDuration;
    [c->_instructions release];c->_instructions=snapshots(_instructions);return c;
}
- (id)copyWithZone:(NSZone *)z{return [self mineCopy:AVVideoComposition.class];}
- (id)mutableCopyWithZone:(NSZone *)z{return [self mineCopy:AVMutableVideoComposition.class];}
- (void)dealloc {[_instructions release];[super dealloc];}
@end
@implementation AVMutableVideoComposition
@dynamic renderSize,renderScale,frameDuration,instructions;
+ (instancetype)videoComposition{return [[[self alloc]init]autorelease];}
- (void)setRenderSize:(CGSize)v{_renderSize=v;}
- (void)setRenderScale:(float)v{_renderScale=v;}
- (void)setFrameDuration:(CMTime)v{_frameDuration=v;}
- (void)setInstructions:(NSArray *)values {
    for(id object in values)if(![object conformsToProtocol:@protocol(AVVideoCompositionInstruction)])invalid(@"Invalid video composition instruction.");
    NSArray *copy=[values copy];[_instructions release];_instructions=copy?:[@[] retain];
}
@end
CGRect AVMakeRectWithAspectRatioInsideRect(CGSize aspect,CGRect bounds) {
    bounds=CGRectStandardize(bounds);
    if(!(aspect.width>0 && aspect.height>0 && isfinite(aspect.width) && isfinite(aspect.height)))return CGRectZero;
    CGFloat k=fmin(bounds.size.width/aspect.width,bounds.size.height/aspect.height),w=aspect.width*k,h=aspect.height*k;
    return CGRectMake(CGRectGetMidX(bounds)-w/2,CGRectGetMidY(bounds)-h/2,w,h);
}
