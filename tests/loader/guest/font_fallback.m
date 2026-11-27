/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <mine/font_abi.h>
#include <string.h>
@interface NSFont (FallbackProbe)
- (uint64_t)mineFace;
@end
@interface NSGraphicsContext (FallbackProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width
                               height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
static struct mine_glyph *shape(NSFont *font,NSString *text,int32_t *count,double *width) {
    unichar *units=malloc(text.length*sizeof(*units));[text getCharacters:units];
    *count=mine_font_shape(font.mineFace,units,(uint32_t)text.length,NULL,0,width);CHECK(*count>0);
    struct mine_glyph *glyphs=calloc(*count,sizeof(*glyphs));double again=0;
    CHECK(mine_font_shape(font.mineFace,units,(uint32_t)text.length,glyphs,*count,&again)==*count && again==*width);
    free(units);return glyphs;
}
static uint32_t *draw(NSFont *font,NSString *text,unsigned scale) {
    NSUInteger width=300*scale,height=64*scale;
    uint32_t *copy=malloc(width*height*4);
    @autoreleasepool {
        uint32_t *pixels=malloc(width*height*4);memset(pixels,255,width*height*4);
        NSGraphicsContext *context=[NSGraphicsContext mineContextWithPixels:pixels width:width height:height backingScale:scale];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:context];
        [text drawAtPoint:NSMakePoint(4,15) withAttributes:@{NSFontAttributeName:font,
            NSForegroundColorAttributeName:NSColor.blackColor}];
        [NSGraphicsContext restoreGraphicsState];memcpy(copy,pixels,width*height*4);
    }
    return copy;
}
int main(void) {
    @autoreleasepool {
        NSFont *font=[NSFont fontWithName:@"Noto Sans" size:20];
        if(!font || ![NSFont fontWithName:@"Noto Sans CJK SC" size:20])return 77;
        NSString *text=@"office 桌面 z";int32_t count=0;double width=0;
        struct mine_glyph *glyphs=shape(font,text,&count,&width);unsigned fallback=0;
        for(int i=0;i<count;i++) {
            CHECK(glyphs[i].glyph);
            if(glyphs[i].cluster==7 || glyphs[i].cluster==8){CHECK(glyphs[i].font_slot);fallback++;}
            else CHECK(!glyphs[i].font_slot);
        }
        CHECK(fallback==2 && [text sizeWithAttributes:@{NSFontAttributeName:font}].width==width);
        free(glyphs);
        glyphs=shape(font,@"e\u0301 桌\u0301",&count,&width);
        for(int i=0;i<count;i++)CHECK(glyphs[i].cluster!=1 && glyphs[i].cluster!=4);
        free(glyphs);
        glyphs=shape(font,@"\U0010ffff",&count,&width);
        CHECK(count==1 && !glyphs[0].glyph && !glyphs[0].font_slot);free(glyphs);
        uint32_t *one=draw(font,text,1),*two=draw(font,text,2),*plain=draw(font,@"office   z",1);
        unsigned changed=0,detail=0;
        for(NSUInteger i=0;i<300*64;i++)changed+=one[i]!=plain[i];
        for(unsigned y=0;y<64;y++)for(unsigned x=0;x<300;x++) {
            NSUInteger i=y*2*600+x*2;
            detail+=two[i]!=two[i+1] || two[i]!=two[i+600] || two[i]!=two[i+601];
        }
        CHECK(changed>100 && detail>80);free(one);free(two);free(plain);
    }
    puts("font-fallback:guest mixed text glyph owners clusters measured width and 1x2x pixels");return 0;
}
