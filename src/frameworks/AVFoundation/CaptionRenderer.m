/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVCaptionRenderer.h>
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#include <math.h>

@interface AVCaptionRendererScene ()
- (instancetype)mineInitWithRange:(CMTimeRange)range active:(BOOL)active animated:(BOOL)animated;
@end
@implementation AVCaptionRendererScene
- (instancetype)mineInitWithRange:(CMTimeRange)range active:(BOOL)active animated:(BOOL)animated {
    if ((self=[super init])) {
        _timeRange=range;
        _hasActiveCaptions=active;
        _needsPeriodicRefresh=animated;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone;return [self retain]; }
@end

static BOOL hasAnimation(AVCaption *caption) {
    return caption.animation==AVCaptionAnimationCharacterReveal;
}

static NSUInteger minimumIndex(NSUInteger a,NSUInteger b) {
    return a<b ? a : b;
}

static BOOL validBounds(CGRect bounds) {
    return isfinite(bounds.origin.x) && isfinite(bounds.origin.y) &&
        isfinite(bounds.size.width) && isfinite(bounds.size.height) &&
        bounds.size.width>0 && bounds.size.height>0;
}

static CGFloat dimension(AVCaptionDimension value,CGFloat extent,CGFloat cells,CGFloat fallback) {
    if (!isfinite(value.value))return fallback;
    if (value.units==AVCaptionUnitsTypePercent)return extent*value.value/100;
    if (value.units==AVCaptionUnitsTypeCells)return extent*value.value/cells;
    return fallback;
}

static CGRect captionBounds(CGRect bounds,AVCaptionRegion *region) {
    if (!region)return CGRectMake(bounds.origin.x+bounds.size.width*0.06,bounds.origin.y+bounds.size.height*0.06,
        bounds.size.width*0.88,bounds.size.height*0.30);
    CGFloat width=dimension(region.size.width,bounds.size.width,32,bounds.size.width);
    CGFloat height=dimension(region.size.height,bounds.size.height,15,bounds.size.height);
    CGFloat x=dimension(region.origin.x,bounds.size.width,32,0);
    CGFloat y=dimension(region.origin.y,bounds.size.height,15,0);
    return CGRectMake(bounds.origin.x+x,bounds.origin.y+bounds.size.height-y-height,width,height);
}

static CTFontRef makeCaptionFont(CGFloat points,BOOL bold,BOOL italic) {
    const char *name=bold ? (italic ? "DejaVuSans-BoldOblique" : "DejaVuSans-Bold") :
        (italic ? "DejaVuSans-Oblique" : "DejaVuSans");
    NSString *font=[NSString stringWithUTF8String:name];
    return CTFontCreateWithName((CFStringRef)font,points,NULL);
}

static NSUInteger visibleLength(AVCaption *caption,CMTime time) {
    NSUInteger length=caption.text.length;
    if (!hasAnimation(caption) || length<=1)return length;
    double elapsed=CMTimeGetSeconds(CMTimeSubtract(time,caption.timeRange.start));
    double duration=CMTimeGetSeconds(caption.timeRange.duration);
    if (!isfinite(elapsed) || !isfinite(duration) || duration<=0)return length;
    NSUInteger count=minimumIndex(length,1+(NSUInteger)floor(fmax(0,fmin(1,elapsed/duration))*(length-1)));
    if (count<length && count && ([caption.text characterAtIndex:count]&0xfc00)==0xdc00)++count;
    return count;
}

static CTLineRef shapeLine(AVCaption *caption,NSRange span,CTFontRef fonts[4],CGColorRef fallback,BOOL vertical) {
    NSString *text=[caption.text substringWithRange:span];
    NSMutableAttributedString *line=[[[NSMutableAttributedString alloc] initWithString:text] autorelease];
    for (NSUInteger index=span.location;index<NSMaxRange(span);) {
        NSRange weight=span,style=span,color=span,background=span,decoration=span;
        BOOL bold=[caption fontWeightAtIndex:(NSInteger)index range:&weight]==AVCaptionFontWeightBold;
        BOOL italic=[caption fontStyleAtIndex:(NSInteger)index range:&style]==AVCaptionFontStyleItalic;
        CGColorRef foreground=[caption textColorAtIndex:(NSInteger)index range:&color];
        CGColorRef fill=[caption backgroundColorAtIndex:(NSInteger)index range:&background];
        AVCaptionDecoration decorationStyle=[caption decorationAtIndex:(NSInteger)index range:&decoration];
        NSUInteger end=minimumIndex(NSMaxRange(span),minimumIndex(NSMaxRange(weight),NSMaxRange(style)));
        end=minimumIndex(end,minimumIndex(NSMaxRange(color),minimumIndex(NSMaxRange(background),NSMaxRange(decoration))));
        if (end<=index)end=index+1;
        NSRange range=NSMakeRange(index-span.location,end-index);
        CTFontRef font=fonts[(unsigned)bold*2+(unsigned)italic] ?: fonts[0];
        [line addAttribute:(id)kCTFontAttributeName value:(id)font range:range];
        [line addAttribute:(id)kCTForegroundColorAttributeName value:(id)(foreground ?: fallback) range:range];
        if (fill)[line addAttribute:@"AVCaptionBackgroundColor" value:(id)fill range:range];
        if (decorationStyle)[line addAttribute:@"AVCaptionDecoration" value:@(decorationStyle) range:range];
        if (vertical)[line addAttribute:(id)kCTVerticalFormsAttributeName value:@YES range:range];
        if (foreground)CGColorRelease(foreground);
        if (fill)CGColorRelease(fill);
        index=end;
    }
    return CTLineCreateWithAttributedString((CFAttributedStringRef)line);
}

static CGFloat lineX(AVCaptionTextAlignment alignment,CGRect area,CGFloat width) {
    switch (alignment) {
    case AVCaptionTextAlignmentCenter:return area.origin.x+(area.size.width-width)/2;
    case AVCaptionTextAlignmentEnd:
    case AVCaptionTextAlignmentRight:return CGRectGetMaxX(area)-width;
    default:return area.origin.x;
    }
}

static void drawCaption(CGContextRef context,AVCaption *caption,CGRect bounds,CMTime time) {
    CGRect area=captionBounds(bounds,caption.region);
    if (!validBounds(area) || !caption.text.length)return;
    BOOL vertical=caption.region.writingMode==AVCaptionRegionWritingModeTopToBottomAndRightToLeft;
    CGContextSaveGState(context);
    CGContextClipToRect(context,area);
    if (vertical) {
        CGContextConcatCTM(context,CGAffineTransformMake(0,-1,1,0,area.origin.x,CGRectGetMaxY(area)));
        area=CGRectMake(0,0,area.size.height,area.size.width);
    }
    CGFloat points=fmax(7,fmin(bounds.size.height/16,area.size.height*0.72));
    CGFloat leading=points*1.28;
    CTFontRef fonts[4]={makeCaptionFont(points,NO,NO),makeCaptionFont(points,NO,YES),
        makeCaptionFont(points,YES,NO),makeCaptionFont(points,YES,YES)};
    CGColorRef white=CGColorCreateGenericRGB(1,1,1,1);
    NSUInteger total=visibleLength(caption,time);
    NSMutableArray *lines=[NSMutableArray array];
    if (fonts[0] && white) {
        NSUInteger start=0;
        for (NSUInteger index=0;index<=total;++index) {
            unichar ch=index<total ? [caption.text characterAtIndex:index] : '\n';
            if (ch!='\r' && ch!='\n')continue;
            NSRange span=NSMakeRange(start,index-start);
            if (span.length) {
                CTLineRef line=shapeLine(caption,span,fonts,white,vertical);
                if (line) { [lines addObject:(id)line];CFRelease(line); }
            }
            if (ch=='\r' && index+1<total && [caption.text characterAtIndex:index+1]=='\n')++index;
            start=index+1;
        }
    }
    CGFloat y=area.origin.y+leading*(lines.count-0.8);
    if (caption.region.displayAlignment==AVCaptionRegionDisplayAlignmentCenter)
        y=area.origin.y+(area.size.height+leading*lines.count)/2-leading*0.8;
    else if (caption.region && caption.region.displayAlignment==AVCaptionRegionDisplayAlignmentBefore)
        y=CGRectGetMaxY(area)-leading*0.8;
    CGContextSetTextMatrix(context,CGAffineTransformIdentity);
    CGContextSetTextDrawingMode(context,kCGTextFill);
    for (id entry in lines) {
        CTLineRef line=(CTLineRef)entry;
        CGFloat ascent=0,descent=0;
        CGFloat width=CTLineGetTypographicBounds(line,&ascent,&descent,NULL);
        CGFloat x=lineX(caption.region ? caption.textAlignment : AVCaptionTextAlignmentCenter,area,width);
        CFArrayRef runs=CTLineGetGlyphRuns(line);
        for (CFIndex index=0;index<CFArrayGetCount(runs);++index) {
            CTRunRef run=(CTRunRef)CFArrayGetValueAtIndex(runs,index);
            CGPoint first;
            if (!CTRunGetGlyphCount(run))continue;
            CTRunGetPositions(run,CFRangeMake(0,1),&first);
            CGFloat length=CTRunGetTypographicBounds(run,CFRangeMake(0,0),NULL,NULL,NULL);
            NSDictionary *attributes=(id)CTRunGetAttributes(run);
            CGColorRef background=(CGColorRef)attributes[@"AVCaptionBackgroundColor"];
            if (background) {
                CGContextSetFillColorWithColor(context,background);
                CGContextFillRect(context,CGRectMake(x+first.x,y-descent,length,ascent+descent));
            }
            AVCaptionDecoration decoration=[attributes[@"AVCaptionDecoration"] unsignedIntegerValue];
            if (decoration) {
                CGContextSetFillColorWithColor(context,(CGColorRef)attributes[(id)kCTForegroundColorAttributeName]);
                CGFloat thickness=fmax(1,points/16);
                if (decoration&AVCaptionDecorationUnderline)CGContextFillRect(context,CGRectMake(x+first.x,y-descent*0.65,length,thickness));
                if (decoration&AVCaptionDecorationLineThrough)CGContextFillRect(context,CGRectMake(x+first.x,y+ascent*0.4,length,thickness));
                if (decoration&AVCaptionDecorationOverline)CGContextFillRect(context,CGRectMake(x+first.x,y+ascent,length,thickness));
            }
        }
        CGContextSetTextPosition(context,x,y);
        CTLineDraw(line,context);
        y-=leading;
    }
    CGContextRestoreGState(context);
    if (white)CGColorRelease(white);
    for (unsigned index=0;index<4;++index)CFRelease(fonts[index]);
}

@implementation AVCaptionRenderer
- (instancetype)init {
    if ((self=[super init]))_captions=[NSArray new];
    return self;
}
- (void)dealloc { [_captions release];[super dealloc]; }
- (void)setCaptions:(NSArray<AVCaption *> *)value {
    NSMutableArray *snapshot=[NSMutableArray arrayWithCapacity:value.count];
    for (id item in value) {
        if (![item isKindOfClass:AVCaption.class])continue;
        AVCaption *caption=[item copy];
        [snapshot addObject:caption];
        [caption release];
    }
    NSArray *copied=[snapshot copy];
    [_captions release];
    _captions=copied;
}
- (NSArray<AVCaptionRendererScene *> *)captionSceneChangesInRange:(CMTimeRange)range {
    CMTime end=CMTimeRangeGetEnd(range);
    if (!CMTIME_IS_VALID(end) || CMTimeCompare(end,range.start)<=0)return @[];
    NSMutableArray *points=[NSMutableArray arrayWithArray:@[[NSValue valueWithCMTime:range.start],[NSValue valueWithCMTime:end]]];
    NSMutableArray *captions=[NSMutableArray array];
    for (AVCaption *caption in _captions) {
        CMTimeRange intersection=CMTimeRangeGetIntersection(range,caption.timeRange);
        CMTime finish=CMTimeRangeGetEnd(intersection);
        if (!CMTIME_IS_VALID(finish) || CMTimeCompare(finish,intersection.start)<=0)continue;
        [captions addObject:caption];
        [points addObject:[NSValue valueWithCMTime:intersection.start]];
        [points addObject:[NSValue valueWithCMTime:finish]];
    }
    [points sortUsingComparator:^NSComparisonResult(NSValue *a,NSValue *b) { return (NSComparisonResult)CMTimeCompare(a.CMTimeValue,b.CMTimeValue); }];
    NSMutableArray *scenes=[NSMutableArray array];
    CMTime previous=range.start;
    for (NSValue *point in points) {
        CMTime next=point.CMTimeValue;
        if (CMTimeCompare(previous,next)>=0)continue;
        BOOL active=NO,animated=NO;
        for (AVCaption *caption in captions) if (CMTimeRangeContainsTime(caption.timeRange,previous)) {
            active=YES;
            animated|=hasAnimation(caption);
        }
        AVCaptionRendererScene *scene=[[AVCaptionRendererScene alloc]
            mineInitWithRange:CMTimeRangeFromTimeToTime(previous,next) active:active animated:animated];
        [scenes addObject:scene];
        [scene release];
        previous=next;
    }
    return [[scenes copy] autorelease];
}
- (void)renderInContext:(CGContextRef)context forTime:(CMTime)time {
    if (!context || !validBounds(_bounds))return;
    CGContextClearRect(context,_bounds);
    for (AVCaption *caption in _captions)
        if (CMTimeRangeContainsTime(caption.timeRange,time))drawCaption(context,caption,_bounds,time);
}
@end
