/* SPDX-License-Identifier: MIT -- display selection and authorized screen-source configuration. */
#import "MineAVScreenCaptureInternal.h"
#include <math.h>
#include <limits.h>

typedef struct {CGDirectDisplayID wanted;uint32_t count;struct mine_display_info display;BOOL found;} ScreenLookup;
static void screenFound(const struct mine_display_info *info,void *opaque) {
    ScreenLookup *lookup=opaque;++lookup->count;if(info->id==lookup->wanted){lookup->display=*info;lookup->found=YES;}
}
@implementation AVCaptureScreenInput {
    struct mine_display_info _display;
    NSArray *_ports;
    CMVideoFormatDescriptionRef _description;
    CMTime _minFrameDuration;
    CGRect _cropRect;
    CGFloat _scaleFactor;
    BOOL _capturesCursor,_capturesMouseClicks,_removesDuplicateFrames,_explicitCrop;
    uint32_t _sourceWidth,_sourceHeight;
    __weak AVCaptureSession *_session;
}
- (instancetype)init {return [self initWithDisplayID:CGMainDisplayID()];}
- (instancetype)initWithDisplayID:(CGDirectDisplayID)identifier {
    if((self=[super init])) {
        ScreenLookup lookup={.wanted=identifier};
        if(!identifier || mine_visit_displays(screenFound,&lookup) || !lookup.found){[self release];return nil;}
        _display=lookup.display;_scaleFactor=1;_capturesCursor=YES;_minFrameDuration=CMTimeMake(1,30);
        _cropRect=NSMakeRect(0,0,(double)_display.width*_display.scale,(double)_display.height*_display.scale);
        [self mineUpdateWidth:_cropRect.size.width height:_cropRect.size.height];
        AVCaptureInputPort *port=[[AVCaptureInputPort alloc]mineInitWithInput:self mediaType:AVMediaTypeVideo];
        _ports=[[NSArray alloc]initWithObjects:&port count:1];[port release];
    }
    return self;
}
- (NSArray *)ports{return _ports;}
- (void)mineSetSession:(AVCaptureSession *)session { @synchronized(self){_session=session;} }
- (void)mineRequireConfiguration {
    if(_session && ![_session mineConfigurationAllowed])MineAVCaptureRaise(NSGenericException,[NSString stringWithFormat:@"Stop the capture session before changing the screen source."]);
}
- (CMTime)minFrameDuration { @synchronized(self){return _minFrameDuration;} }
- (void)setMinFrameDuration:(CMTime)time { @synchronized(self){
    [self mineRequireConfiguration];
    if(!(time.flags&1) || (time.flags&(4|8|16)) || time.epoch || time.value<=0 || time.value>INT_MAX || time.timescale<=0)
        MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"The screen frame duration must be finite and positive."]);
    _minFrameDuration=time;
} }
- (CGRect)cropRect { @synchronized(self){return _cropRect;} }
- (void)setCropRect:(CGRect)rect { @synchronized(self){
    [self mineRequireConfiguration];double values[]={rect.origin.x,rect.origin.y,rect.size.width,rect.size.height};
    for(unsigned i=0;i<4;++i)if(!isfinite(values[i]) || values[i]<0 || values[i]!=floor(values[i]) || values[i]>16384)
        MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"Screen cropping requires integral nonnegative pixel coordinates."]);
    if(!rect.size.width || !rect.size.height || CGRectGetMaxX(rect)>16384 || CGRectGetMaxY(rect)>16384)
        MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"A nonempty screen crop is required."]);
    _cropRect=rect;_explicitCrop=YES;
    [self mineUpdateWidth:_sourceWidth height:_sourceHeight];
} }
- (CGFloat)scaleFactor { @synchronized(self){return _scaleFactor;} }
- (void)setScaleFactor:(CGFloat)factor { @synchronized(self){[self mineRequireConfiguration];if(!isfinite(factor) || factor<=0 || factor>8)MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"The capture scale must be greater than zero and at most eight."]);_scaleFactor=factor;[self mineUpdateWidth:_sourceWidth height:_sourceHeight];} }
- (BOOL)capturesCursor { @synchronized(self){return _capturesCursor;} }
- (void)setCapturesCursor:(BOOL)value { @synchronized(self){[self mineRequireConfiguration];_capturesCursor=!!value;} }
- (BOOL)capturesMouseClicks { @synchronized(self){return _capturesMouseClicks;} }
- (void)setCapturesMouseClicks:(BOOL)value { @synchronized(self){[self mineRequireConfiguration];_capturesMouseClicks=!!value;} }
- (BOOL)removesDuplicateFrames { @synchronized(self){return _removesDuplicateFrames;} }
- (void)setRemovesDuplicateFrames:(BOOL)value { @synchronized(self){_removesDuplicateFrames=!!value;} }
- (BOOL)mineRequest:(mine_screen_request *)request error:(NSError **)error { @synchronized(self){
    ScreenLookup lookup={.wanted=_display.id};
    if(mine_visit_displays(screenFound,&lookup) || !lookup.found){if(error)*error=MineCaptureError(MINE_CAPTURE_DISCONNECTED,nil,@"Select screen");return NO;}
    if(_capturesMouseClicks){if(error)*error=MineCaptureError(MINE_CAPTURE_UNSUPPORTED,nil,@"Highlight captured mouse clicks");return NO;}
    *request=(mine_screen_request){.struct_size=sizeof(*request),.display_id=_display.id,.display_count=lookup.count,
        .logical_x=lookup.display.x,.logical_y=lookup.display.y,.logical_width=lookup.display.width,.logical_height=lookup.display.height,
        .preferred_pixel_width=lookup.display.width*lookup.display.scale,.preferred_pixel_height=lookup.display.height*lookup.display.scale,
        .max_rate_numerator=(uint32_t)_minFrameDuration.timescale,.max_rate_denominator=(uint32_t)_minFrameDuration.value,
        .captures_cursor=_capturesCursor,.input_scale=_scaleFactor};
    if(_explicitCrop){request->crop_x=_cropRect.origin.x;request->crop_y_from_bottom=_cropRect.origin.y;request->crop_width=_cropRect.size.width;request->crop_height=_cropRect.size.height;}
    return YES;
} }
- (void)mineUpdateWidth:(uint32_t)width height:(uint32_t)height { @synchronized(self){
    _sourceWidth=width;_sourceHeight=height;
    uint32_t w=(uint32_t)llround((_explicitCrop?_cropRect.size.width:width)*_scaleFactor),h=(uint32_t)llround((_explicitCrop?_cropRect.size.height:height)*_scaleFactor);
    if(!w || !h || w>16384 || h>16384)return;
    CMVideoFormatDescriptionRef format=NULL;
    if(!CMVideoFormatDescriptionCreate(NULL,kCVPixelFormatType_32BGRA,w,h,NULL,&format)){if(_description)CFRelease(_description);_description=format;}
} }
- (CMFormatDescriptionRef)mineCurrentDescription { @synchronized(self){return _description;} }
- (void)dealloc {for(AVCaptureInputPort *port in _ports)[port mineDetach];[_ports release];if(_description)CFRelease(_description);[super dealloc];}
@end
