/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <stdint.h>
#include <string.h>
#include "nib_resources_png.h"
extern id mineAccessibilityResolvedValue(id element,NSString *attribute);
@interface NSGraphicsContext (ResourceProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
@interface NSImage (ResourceDensityProbe)
+ (instancetype)mineImageNamed:(NSString *)name inBundle:(NSBundle *)bundle;
@end
static void be32(NSMutableData *out,uint32_t n) { unsigned char bytes[]={n>>24,n>>16,n>>8,n};[out appendBytes:bytes length:4]; }
static void chunk(NSMutableData *out,const char *tag,NSData *payload) {
    [out appendBytes:tag length:4];be32(out,payload.length+8);[out appendData:payload];
}
static NSData *icon(BOOL modern,BOOL mask) {
    NSMutableData *body=[NSMutableData data],*rgb=[NSMutableData data],*alpha=[NSMutableData dataWithLength:256];
    unsigned char colors[]={80,120,160};
    for(unsigned i=0;i<3;++i){unsigned char runs[]={255,colors[i],251,colors[i]};[rgb appendBytes:runs length:4];}
    for(NSUInteger i=0;i<256;++i)((unsigned char *)alpha.mutableBytes)[i]=i<128 ? 128 : 255;
    chunk(body,"is32",rgb);if(mask)chunk(body,"s8mk",alpha);
    if(modern)chunk(body,"icp5",[NSData dataWithBytes:resource_png length:sizeof(resource_png)]);
    NSMutableData *all=[NSMutableData data];[all appendBytes:"icns" length:4];be32(all,body.length+8);[all appendData:body];return all;
}
static id ref(NSUInteger index) { return @{@"CF$UID":@(index)}; }
static id append(NSMutableArray *objects,id value) { id reference=ref(objects.count);[objects addObject:value];return reference; }
static id descriptor(NSMutableArray *objects,NSString *name) { return append(objects,@{@"$classname":name,@"$classes":@[name,@"NSObject"]}); }
static void t16(unsigned char *p,unsigned n,BOOL little) { p[little ? 0 : 1]=n;p[little ? 1 : 0]=n>>8; }
static void t32(unsigned char *p,uint32_t n,BOOL little) { for(unsigned i=0;i<4;++i)p[little ? i : 3-i]=n>>(i*8); }
static NSData *densityBMP(unsigned side,BOOL pattern) {
    unsigned stride=(side*3+3)&~3u;
    NSMutableData *data=[NSMutableData dataWithLength:54+stride*side];unsigned char *p=data.mutableBytes;
    p[0]='B';p[1]='M';t32(p+2,data.length,YES);t32(p+10,54,YES);t32(p+14,40,YES);
    t32(p+18,side,YES);t32(p+22,side,YES);t16(p+26,1,YES);t16(p+28,24,YES);
    for(unsigned y=0;y<side;++y)for(unsigned x=0;x<side;++x) {
        unsigned char *pixel=p+54+y*stride+x*3;
        if(pattern)pixel[(x&1) ? 0 : 2]=255;else pixel[1]=255;
    }
    return data;
}
static NSData *tinyTIFF(BOOL little,BOOL gray) {
    unsigned samples=gray ? 2 : 4,aux=8+2+13*12+4,bits=aux,formats=bits+(gray ? 0 : 8);
    unsigned offsets=formats+(gray ? 0 : 8),counts=offsets+8,pixels=counts+8;
    NSMutableData *data=[NSMutableData dataWithLength:pixels+4*samples];unsigned char *p=data.mutableBytes;
    p[0]=p[1]=little ? 'I' : 'M';t16(p+2,42,little);t32(p+4,8,little);t16(p+8,13,little);
    unsigned fields[][4]={{256,3,1,2},{257,3,1,2},{258,3,samples,gray ? 0x00080008 : bits},{259,3,1,1},
        {262,3,1,gray ? 1 : 2},{273,4,2,offsets},{274,3,1,1},{277,3,1,samples},{278,4,1,1},
        {279,4,2,counts},{284,3,1,1},{338,3,1,gray ? 1 : 2},{339,3,samples,gray ? 0x00010001 : formats}};
    for(unsigned i=0;i<13;++i) {
        unsigned char *entry=p+10+i*12;t16(entry,fields[i][0],little);t16(entry+2,fields[i][1],little);t32(entry+4,fields[i][2],little);
        if(fields[i][1]==3 && fields[i][2]==1)t16(entry+8,fields[i][3],little);else t32(entry+8,fields[i][3],little);
    }
    if(!gray)for(unsigned i=0;i<4;++i){t16(p+bits+i*2,8,little);t16(p+formats+i*2,1,little);}
    for(unsigned i=0;i<2;++i){t32(p+offsets+i*4,pixels+i*2*samples,little);t32(p+counts+i*4,2*samples,little);}
    unsigned char rgba[]={255,0,0,255,0,255,0,128,0,0,255,255,128,128,128,64},ga[]={20,40,100,200,0,0,255,255};
    memcpy(p+pixels,gray ? ga : rgba,4*samples);return data;
}
static NSData *archivedBitmap(NSData *data) {
    NSMutableArray *objects=[NSMutableArray arrayWithObject:@"$null"];
    id imageType=descriptor(objects,@"NSImage"),bitmapType=descriptor(objects,@"NSBitmapImageRep"),arrayType=descriptor(objects,@"NSArray");
    id bitmap=append(objects,@{@"$class":bitmapType,@"NSTIFFRepresentation":append(objects,data)});
    id wrapper=append(objects,@{@"$class":arrayType,@"NS.objects":@[append(objects,@0),bitmap]});
    id reps=append(objects,@{@"$class":arrayType,@"NS.objects":@[wrapper]});
    id root=append(objects,@{@"$class":imageType,@"NSReps":reps,@"NSSize":append(objects,@"{1, 1}"),@"NSResizingMode":@0});
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":objects,@"$top":@{@"root":root}}
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
static NSData *nib(void) {
    NSMutableArray *objects=[NSMutableArray arrayWithObject:@"$null"],*top=[NSMutableArray array];
    id rootType=descriptor(objects,@"NSIBObjectData"),arrayType=descriptor(objects,@"NSArray"),resource=descriptor(objects,@"NSCustomResource");
    for(NSString *name in @[@"NSMenuCheckmark",@"NSMenuMixedState",@"NSActionTemplate",@"NSQuickLookTemplate",@"NSRefreshTemplate",@"fixture"])
        [top addObject:append(objects,@{@"$class":resource,@"NSClassName":@"NSImage",@"NSResourceName":name})];
    id sourceType=descriptor(objects,@"NSButtonImageSource"),cellType=descriptor(objects,@"NSButtonCell"),buttonType=descriptor(objects,@"NSButton");
    for(NSString *name in @[@"NSSwitch",@"NSRadioButton"]){
        id source=append(objects,@{@"$class":sourceType,@"NSImageName":name});
        id cell=append(objects,@{@"$class":cellType,@"NSContents":@"Setting",@"NSState":@1,@"NSAlternateImage":source});
        [top addObject:append(objects,@{@"$class":buttonType,@"NSFrame":@"{{0, 0}, {80, 24}}",@"NSCell":cell})];
    }
    id list=append(objects,@{@"$class":arrayType,@"NS.objects":top});id root=append(objects,@{@"$class":rootType,@"NSTopLevelObjects":list});
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,
        @"$objects":objects,@"$top":@{@"IB.objectdata":root}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
static uint32_t *paint(NSImage *image,NSUInteger width,NSUInteger height) {
    uint32_t *pixels=calloc(width*height,4);CHECK(pixels);
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels width:width height:height]];
    [image drawInRect:NSMakeRect(0,0,width,height)];[NSGraphicsContext setCurrentContext:nil];
    return pixels; // The graphics context owns this storage until its autorelease pool drains.
}
int main(int argc,char **argv) {
    @autoreleasepool {
        NSImage *legacy=[[[NSImage alloc] initWithData:icon(NO,YES)] autorelease];CHECK(NSEqualSizes(legacy.size,NSMakeSize(16,16)));
        uint32_t *pixels=paint(legacy,16,16);CHECK(pixels[0]==0x80283c50 && pixels[255]==0xff5078a0);
        NSImage *modern=[[[NSImage alloc] initWithData:icon(YES,YES)] autorelease];CHECK(NSEqualSizes(modern.size,NSMakeSize(32,32)));
        pixels=paint(modern,32,32);CHECK(pixels[0]==0x80283c50 && pixels[1023]==0x80283c50);
        CHECK(![[[NSImage alloc] initWithData:icon(NO,NO)] autorelease]);
        NSData *truncated=[icon(NO,YES) subdataWithRange:NSMakeRange(0,19)];CHECK(![[[NSImage alloc] initWithData:truncated] autorelease]);
        NSData *rgbTIFF=tinyTIFF(YES,NO),*grayTIFF=tinyTIFF(NO,YES);
        NSImage *rgb=[[[NSImage alloc] initWithData:rgbTIFF] autorelease];CHECK(rgb.valid);
        pixels=paint(rgb,2,2);uint32_t rgbExpected[]={0xffff0000,0x80008000,0xff0000ff,0x40202020};CHECK(!memcmp(pixels,rgbExpected,sizeof(rgbExpected)));
        NSImage *archived=[NSKeyedUnarchiver unarchiveObjectWithData:archivedBitmap(grayTIFF)];
        CHECK(NSEqualSizes(archived.size,NSMakeSize(1,1)));
        pixels=paint(archived,2,2);uint32_t grayExpected[]={0x28141414,0xc8646464,0,0xffffffff};CHECK(!memcmp(pixels,grayExpected,sizeof(grayExpected)));
        NSBitmapImageRep *rep=[[[NSBitmapImageRep alloc] initWithData:rgbTIFF] autorelease];CHECK(rep.pixelsWide==2 && rep.pixelsHigh==2);
        rep.size=NSMakeSize(1,1);CHECK(rep.pixelsWide==2 && NSEqualSizes(rep.size,NSMakeSize(1,1)));
        CHECK(![[[NSImage alloc] initWithData:[grayTIFF subdataWithRange:NSMakeRange(0,grayTIFF.length-1)]] autorelease]);
        NSMutableData *compressed=[[rgbTIFF mutableCopy] autorelease];t16((unsigned char *)compressed.mutableBytes+10+3*12+8,5,YES);
        CHECK(![[[NSImage alloc] initWithData:compressed] autorelease]);
        NSImage *patch=[[[NSImage alloc] initWithSize:NSMakeSize(3,3)] autorelease];[patch lockFocus];
        for(int y=0;y<3;++y)for(int x=0;x<3;++x) {
            [[NSColor colorWithSRGBRed:(x+1)/4. green:(y+1)/4. blue:0 alpha:1] setFill];NSRectFill(NSMakeRect(x,y,1,1));
        }
        [patch unlockFocus];patch.capInsets=NSEdgeInsetsMake(1,1,1,1);
        pixels=paint(patch,9,9);
        CHECK(pixels[0]==0xff40bf00 && pixels[8]==0xffbfbf00 && pixels[72]==0xff404000 && pixels[80]==0xffbf4000);
        CHECK(pixels[4]==0xff80bf00 && pixels[36]==0xff408000 && pixels[40]==0xff808000 && pixels[44]==0xffbf8000);
        CHECK(pixels[10]==0xff808000 && pixels[70]==0xff808000);
        NSImage *patchCopy=[[patch copy] autorelease];pixels=paint(patchCopy,1,1);CHECK(pixels[0]>>24==255);
        CHECK(patchCopy.capInsets.left==1 && patchCopy.capInsets.top==1);
        NSImage *tile=[[[NSImage alloc] initWithSize:NSMakeSize(4,1)] autorelease];[tile lockFocus];
        NSArray *colors=@[NSColor.redColor,NSColor.greenColor,NSColor.blueColor,NSColor.whiteColor];
        for(int x=0;x<4;++x){[colors[x] setFill];NSRectFill(NSMakeRect(x,0,1,1));}[tile unlockFocus];
        tile.capInsets=NSEdgeInsetsMake(0,1,0,1);tile.resizingMode=NSImageResizingModeTile;
        pixels=paint(tile,8,1);uint32_t expected[]={0xffff0000,0xff00ff00,0xff0000ff,0xff00ff00,0xff0000ff,0xff00ff00,0xff0000ff,0xffffffff};
        CHECK(!memcmp(pixels,expected,sizeof(expected)));
        NSButtonCell *cell=[[[NSButtonCell alloc] init] autorelease];cell.title=@"";
        cell.image=[NSImage imageWithSize:NSMakeSize(4,4) flipped:NO drawingHandler:^BOOL(NSRect rect){[NSColor.blueColor setFill];NSRectFill(rect);return YES;}];
        cell.alternateImage=[NSImage imageWithSize:NSMakeSize(4,4) flipped:NO drawingHandler:^BOOL(NSRect rect){[NSColor.redColor setFill];NSRectFill(rect);return YES;}];
        uint32_t *buttons=calloc(16*16,4);CHECK(buttons);
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:buttons width:16 height:16]];
        [NSColor.disabledControlTextColor setFill];NSRectFill(NSMakeRect(0,0,16,16));
        // Native Aqua sRGB semantic text colors use black with alpha 63/255
        // and 216/255; NSRectFill copies those premultiplied components.
        CHECK(buttons[0]==0x3f000000);
        [NSColor.controlTextColor setFill];NSRectFill(NSMakeRect(0,0,16,16));CHECK(buttons[0]==0xd8000000);
        NSColor *blend=[[NSColor.redColor colorWithAlphaComponent:0] blendedColorWithFraction:.25 ofColor:NSColor.blueColor];
        CHECK(blend.redComponent==.75 && blend.greenComponent==0 && blend.blueComponent==.25 && blend.alphaComponent==.25);
        cell.state=1;cell.showsStateBy=NSNoCellMask;[cell drawWithFrame:NSMakeRect(0,0,16,16) inView:nil];CHECK(buttons[8*16+8]==0xff0000ff);
        cell.showsStateBy=NSContentsCellMask;[cell drawWithFrame:NSMakeRect(0,0,16,16) inView:nil];CHECK(buttons[8*16+8]==0xffff0000);
        cell.state=0;cell.highlighted=YES;cell.highlightsBy=NSNoCellMask;[cell drawWithFrame:NSMakeRect(0,0,16,16) inView:nil];CHECK(buttons[8*16+8]==0xff0000ff);
        cell.highlightsBy=NSContentsCellMask;[cell drawWithFrame:NSMakeRect(0,0,16,16) inView:nil];CHECK(buttons[8*16+8]==0xffff0000);
        [NSGraphicsContext setCurrentContext:nil];
        cell.title=@"Original";
        CHECK([cell accessibilitySetOverrideValue:@"Playback" forAttribute:NSAccessibilityTitleAttribute]);
        CHECK([[cell accessibilityAttributeValue:NSAccessibilityTitleAttribute] isEqual:@"Original"]);
        CHECK([mineAccessibilityResolvedValue(cell,NSAccessibilityTitleAttribute) isEqual:@"Playback"]);
        CHECK([cell accessibilitySetOverrideValue:@"Extra" forAttribute:@"AXCustom"]);
        CHECK(![[cell accessibilityAttributeNames] containsObject:@"AXCustom"] && ![cell accessibilityAttributeValue:@"AXCustom"]);
        CHECK([mineAccessibilityResolvedValue(cell,@"AXCustom") isEqual:@"Extra"]);
        CHECK(![cell accessibilityIsAttributeSettable:NSAccessibilityTitleAttribute]);
        CHECK([cell accessibilitySetOverrideValue:nil forAttribute:NSAccessibilityTitleAttribute]);
        CHECK([mineAccessibilityResolvedValue(cell,NSAccessibilityTitleAttribute) isEqual:@"Original"]);
        NSObject *plain=[NSObject new];CHECK(![plain accessibilitySetOverrideValue:@"unsupported" forAttribute:NSAccessibilityTitleAttribute]);[plain release];
        char directory[]="/tmp/mine-nib-resources-XXXXXX";CHECK(mkdtemp(directory));
        NSString *root=[NSString stringWithUTF8String:directory],*bundle=[root stringByAppendingPathComponent:@"Images.bundle"];
        NSString *resources=[bundle stringByAppendingPathComponent:@"Contents/Resources"];
        @try {
            CHECK([NSFileManager.defaultManager createDirectoryAtPath:resources withIntermediateDirectories:YES attributes:nil error:NULL]);
            CHECK([@{@"CFBundleIdentifier":@"org.mine.nib-resources"} writeToFile:[bundle stringByAppendingPathComponent:@"Contents/Info.plist"] atomically:YES]);
            CHECK([icon(NO,YES) writeToFile:[resources stringByAppendingPathComponent:@"fixture.icns"] atomically:YES]);
            CHECK([densityBMP(2,NO) writeToFile:[resources stringByAppendingPathComponent:@"Density.bmp"] atomically:YES]);
            CHECK([densityBMP(4,YES) writeToFile:[resources stringByAppendingPathComponent:@"Density@2x.bmp"] atomically:YES]);
            CHECK([densityBMP(4,YES) writeToFile:[resources stringByAppendingPathComponent:@"DensityTemplate@2x.bmp"] atomically:YES]);
            CHECK([densityBMP(2,NO) writeToFile:[resources stringByAppendingPathComponent:@"Fallback.bmp"] atomically:YES]);
            NSBundle *imageBundle=[NSBundle bundleWithPath:bundle];
            for(NSString *name in @[@"Density",@"Density.bmp",@"Density@2x",@"DensityTemplate",@"DensityTemplate@2x.bmp"]) {
                NSImage *dense=[NSImage mineImageNamed:name inBundle:imageBundle];CHECK(NSEqualSizes(dense.size,NSMakeSize(2,2)));
                CHECK(dense.isTemplate==([name rangeOfString:@"Template"].location!=NSNotFound));
                pixels=paint(dense,4,4);for(unsigned n=0;n<16;++n)CHECK(pixels[n]==((n&1)?0xff0000ff:0xffff0000));
                pixels=paint(dense,2,2);for(unsigned n=0;n<4;++n)CHECK(pixels[n]==0xff800080);
            }
            NSImage *fallback=[NSImage mineImageNamed:@"Fallback" inBundle:imageBundle];CHECK(NSEqualSizes(fallback.size,NSMakeSize(2,2)));
            pixels=paint(fallback,2,2);CHECK(pixels[0]==0xff00ff00);
            NSData *data=nib();NSString *path=[resources stringByAppendingPathComponent:@"Test.nib"];CHECK([data writeToFile:path atomically:YES]);
            NSNib *model=[[[NSNib alloc] initWithNibData:data bundle:[NSBundle bundleWithPath:bundle]] autorelease];NSArray *top=nil;
            CHECK([model instantiateWithOwner:nil topLevelObjects:&top] && top.count==8);
            for(NSUInteger i=0;i<5;++i){
                NSImage *image=top[i];CHECK(image.valid && image.isTemplate);
                pixels=paint(image,16,16);NSUInteger colored=0;
                for(NSUInteger n=0;n<256;++n)if(pixels[n]>>24)++colored;
                CHECK(colored>5 && colored<220);
            }
            CHECK(NSEqualSizes([top[5] size],NSMakeSize(16,16)));
            NSButton *check=top[6],*radio=top[7];CHECK(((NSButtonCell *)check.cell).buttonType==NSButtonTypeSwitch && ((NSButtonCell *)radio.cell).buttonType==NSButtonTypeRadio);
            [check performClick:nil];[radio performClick:nil];CHECK(check.state==0 && radio.state==1);
            // A nib loaded by absolute URL must resolve its own enclosing bundle.
            NSNib *byURL=[[[NSNib alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path]] autorelease];NSArray *again=nil;
            CHECK([byURL instantiateWithOwner:nil topLevelObjects:&again] && again.count==8 && again[5]==top[5] && again[6]!=top[6]);
        } @finally { [NSFileManager.defaultManager removeItemAtPath:root error:NULL]; }
        for(int i=1;i<argc;++i){
            NSImage *image=[[[NSImage alloc] initWithContentsOfFile:[NSString stringWithUTF8String:argv[i]]] autorelease];CHECK(image.valid);
            printf("icns-file:%dx%d\n",(int)image.size.width,(int)image.size.height);
        }
    }
    puts("nib-resources:ICNS PNG RGB masks standard symbols bundle scope and checkbox radio sources");return 0;
}
