/* SPDX-License-Identifier: MIT -- observed bitmap pixels, clipping and color. */
#import <Foundation/Foundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include "../../../src/frameworks/CoreGraphics/MineImageInternal.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
static unsigned checks,failures;
static void check(BOOL value,const char *name){++checks;if(!value){++failures;fprintf(stderr,"FAIL %s\n",name);}}
static void releaseBytes(void *unused,const void *data,size_t count){free((void *)data);}
static CGImageRef image(const unsigned char *bytes,size_t width,size_t height,CGColorSpaceRef space,bool interpolate){
 unsigned char *copy=malloc(width*height*4);memcpy(copy,bytes,width*height*4);
 CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,copy,width*height*4,releaseBytes);
 CGImageRef result=CGImageCreate(width,height,8,32,width*4,space,kCGImageAlphaLast,provider,NULL,interpolate,kCGRenderingIntentDefault);
 CGDataProviderRelease(provider);return result;
}
static CGContextRef bitmap(size_t width,size_t height,CGColorSpaceRef space){
 CGContextRef c=CGBitmapContextCreate(NULL,width,height,8,0,space,kCGImageAlphaPremultipliedLast);
 CGContextSetAllowsAntialiasing(c,false);return c;
}
static BOOL pixel(CGContextRef c,unsigned x,unsigned y,unsigned r,unsigned g,unsigned b,unsigned a,unsigned tolerance){
 const unsigned char *p=(const unsigned char *)CGBitmapContextGetData(c)+y*CGBitmapContextGetBytesPerRow(c)+4*x;
 BOOL okay=abs((int)p[0]-(int)r)<=(int)tolerance&&abs((int)p[1]-(int)g)<=(int)tolerance&&
           abs((int)p[2]-(int)b)<=(int)tolerance&&abs((int)p[3]-(int)a)<=(int)tolerance;
 if(!okay)fprintf(stderr,"pixel %u,%u got %u,%u,%u,%u expected %u,%u,%u,%u\n",x,y,p[0],p[1],p[2],p[3],r,g,b,a);
 return okay;
}
int main(void){@autoreleasepool{
 CGColorSpaceRef srgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
 CGColorSpaceRef p3=CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
 unsigned char colors[]={255,0,0,255, 0,255,0,255, 0,0,255,255, 255,255,255,255};
 CGImageRef source=image(colors,2,2,srgb,false);CGContextRef c=bitmap(4,4,srgb);
 CGContextDrawImage(c,(CGRect){{0,0},{4,4}},source);
 for(unsigned y=0;y<4;++y)for(unsigned x=0;x<4;++x){unsigned i=((y/2)*2+x/2)*4;
  check(pixel(c,x,y,colors[i],colors[i+1],colors[i+2],255,0),"nearest scaling and row orientation");}
 CGContextRelease(c);
 c=bitmap(4,4,srgb);CGContextTranslateCTM(c,4,0);CGContextRotateCTM(c,acos(-1)/2);
 CGContextDrawImage(c,(CGRect){{0,0},{2,2}},source);
 check(pixel(c,2,3,255,0,0,255,0)&&pixel(c,2,2,0,255,0,255,0)&&
       pixel(c,3,2,255,255,255,255,0)&&pixel(c,3,3,0,0,255,255,0),"affine rotation maps image corners");
 CGContextRelease(c);CGImageRelease(source);

 unsigned char red[]={255,0,0,255};source=image(red,1,1,srgb,false);c=bitmap(8,4,srgb);
 CGContextSetRGBFillColor(c,0,0,1,1);CGContextFillRect(c,(CGRect){{0,0},{8,4}});
 CGContextSaveGState(c);CGContextTranslateCTM(c,1,0);CGContextAddRect(c,(CGRect){{0,0},{2,4}});
 CGContextTranslateCTM(c,-1,0);CGContextAddRect(c,(CGRect){{5,0},{2,4}});CGContextClip(c);
 CGContextDrawImage(c,(CGRect){{0,0},{8,4}},source);
 for(unsigned y=0;y<4;++y)for(unsigned x=0;x<8;++x){BOOL inside=(x>=1&&x<3)||(x>=5&&x<7);
  check(pixel(c,x,y,inside?255:0,0,inside?0:255,255,0),"path union and CTM captured when appending");}
 CGContextClip(c);CGContextSetRGBFillColor(c,0,1,0,1);CGContextFillRect(c,(CGRect){{0,0},{8,4}});
 check(pixel(c,1,0,255,0,0,255,0),"clip consumes the current path");
 CGContextRestoreGState(c);CGContextSetRGBFillColor(c,0,1,0,1);CGContextFillRect(c,(CGRect){{0,0},{8,4}});
 check(pixel(c,0,0,0,255,0,255,0)&&pixel(c,7,3,0,255,0,255,0),"graphics-state restore restores clipping");
 CGContextRelease(c);CGImageRelease(source);

 unsigned char alpha[]={255,0,0,255, 0,255,0,128, 0,0,255,0, 255,255,255,255};
 source=image(alpha,2,2,srgb,false);c=bitmap(2,2,srgb);
 CGContextSetRGBFillColor(c,0,0,1,1);CGContextFillRect(c,(CGRect){{0,0},{2,2}});CGContextSetAlpha(c,.5);
 CGContextDrawImage(c,(CGRect){{0,0},{2,2}},source);
 check(pixel(c,1,0,0,64,191,255,1),"source alpha and global alpha compose");
 check(pixel(c,0,1,0,0,255,255,0),"transparent source preserves destination");
 CGContextRelease(c);CGImageRelease(source);
 unsigned char edge[]={255,0,0,255,0,0,255,0};source=image(edge,2,1,srgb,true);c=bitmap(1,1,srgb);
 CGContextDrawImage(c,(CGRect){{0,0},{1,1}},source);
 check(pixel(c,0,0,128,0,0,128,1),"bilinear interpolation uses premultiplied samples");
 CGContextRelease(c);CGImageRelease(source);

 unsigned char wide[]={102,128,153,128};source=image(wide,1,1,p3,false);c=bitmap(1,1,srgb);
 CGContextDrawImage(c,(CGRect){{0,0},{1,1}},source);
 /* Independent P3/D65/sRGB matrix/TRC result, rounded to eight bits. */
 check(pixel(c,0,0,48,65,78,128,2),"P3 image converts into sRGB before blending");
 CGContextRelease(c);c=bitmap(1,1,p3);CGContextDrawImage(c,(CGRect){{0,0},{1,1}},source);
 check(pixel(c,0,0,51,64,77,128,1),"P3 destination retains its own encoded components");
 CGImageRef snapshot=CGBitmapContextCreateImage(c);CGContextRelease(c);
 size_t length=0;unsigned char *display=mine_cgimage_copy_rgba8(snapshot,&length);
 check(display&&length==4&&abs((int)display[0]-95)<=2&&abs((int)display[1]-129)<=2&&abs((int)display[2]-156)<=2&&display[3]==128,
       "shared AppKit display bridge converts snapshot to straight sRGB and preserves alpha");
 free(display);CGImageRelease(snapshot);CGImageRelease(source);

 CGColorSpaceRef linear=CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB);CGFloat components[]={.5,.5,.5,1};
 CGColorRef color=CGColorCreate(linear,components);c=bitmap(1,1,srgb);
 CGContextSetFillColorWithColor(c,color);CGContextFillRect(c,(CGRect){{0,0},{1,1}});
 check(pixel(c,0,0,188,188,188,255,1),"CGColor fill applies the actual transfer function");
 CGColorRelease(color);CGContextRelease(c);CGColorSpaceRelease(linear);
 CGColorSpaceRelease(p3);CGColorSpaceRelease(srgb);
 printf("bitmap_image_clip: %u checks, %u failures\n",checks,failures);return failures?1:0;
}}
