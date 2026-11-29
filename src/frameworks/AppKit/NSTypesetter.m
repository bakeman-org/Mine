/* SPDX-License-Identifier: MIT */
#import <AppKit/NSTypesetter.h>
@implementation NSTypesetter
+ (NSTypesetter *)sharedSystemTypesetter {
    static NSTypesetter *shared;@synchronized(NSTypesetter.class){if(!shared)shared=[NSATSTypesetter new];return shared;}
}
+ (NSTypesetter *)sharedSystemTypesetterForBehavior:(NSInteger)behavior { return [self sharedSystemTypesetter]; }
- (instancetype)init { if((self=[super init])){_usesFontLeading=YES;_bidiProcessingEnabled=YES;}return self; }
- (void)layoutGlyphsInLayoutManager:(NSLayoutManager *)manager startingAtGlyphIndex:(NSUInteger)start
          maxNumberOfLineFragments:(NSUInteger)limit nextGlyphIndex:(NSUInteger *)next {
    NSUInteger count=manager.numberOfGlyphs,index=count<start?count:start;
    for(NSUInteger lines=0;index<count && (limit==0 || lines<limit);++lines) {
        NSRange range=NSMakeRange(NSNotFound,0);
        [manager lineFragmentRectForGlyphAtIndex:index effectiveRange:&range];
        if(range.location==NSNotFound || !range.length || range.location>(NSUInteger)-1-range.length || NSMaxRange(range)<=index)break;
        index=NSMaxRange(range);
    }
    if(next)*next=index;
}
- (CGFloat)baselineOffsetInLayoutManager:(NSLayoutManager *)manager glyphIndex:(NSUInteger)index
{
    (void)manager;
    (void)index;
    return 0;
}
@end
@implementation NSATSTypesetter @end
