/* SPDX-License-Identifier: MIT -- public-contract colorimetry oracle. */
#import <Foundation/Foundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <pthread.h>
#include <dlfcn.h>
#include <stdio.h>
#include <math.h>
#include <string.h>
static unsigned checks,failures;
static void check(BOOL value,const char *name){++checks;if(!value){++failures;fprintf(stderr,"FAIL %s\n",name);}}
static const struct { unsigned kind;double input[3],expected[3]; } cases[]={
    {0, {0.40000000000000002, 0.5, 0.59999999999999998}, {0.37281964611193968, 0.50367134167483962, 0.61005640096261893}},
    {0, {0.59999999999999998, 0.5, 0.40000000000000002}, {0.6197228158484015, 0.49522268659799601, 0.38536130817117831}},
    {0, {0.25, 0.40000000000000002, 0.69999999999999996}, {0.19783021888598812, 0.4048835305177807, 0.72240934692846714}},
    {0, {0.90000000000000002, 0.84999999999999998, 0.80000000000000004}, {0.91075283795830919, 0.8478115291398437, 0.79374702684411413}},
    {0, {0.029999999999999999, 0.025000000000000001, 0.02}, {0.0311247008814028, 0.024789715226451566, 0.019410444226343502}},
    {0, {0.10000000000000001, 0.20000000000000001, 0.29999999999999999}, {0.059356081431801662, 0.20308940658327412, 0.30873040976082849}},
    {0, {0.20000000000000001, 0.29999999999999999, 0.40000000000000002}, {0.16831604446297307, 0.3033863616434701, 0.40935099998504176}},
    {0, {0.69999999999999996, 0.59999999999999998, 0.5}, {0.72007124827320734, 0.59531243093544262, 0.4859082435860797}},
    {0, {0.80000000000000004, 0.69999999999999996, 0.59999999999999998}, {0.82034179969311938, 0.69537782564916073, 0.58627891220887141}},
    {0, {0.40000000000000002, 0.45000000000000001, 0.5}, {0.38764123361406982, 0.45195376542406279, 0.50537261321266902}},
    {1, {0.40000000000000002, 0.5, 0.59999999999999998}, {0.3626271394223971, 0.55603572016090108, 0.65007264916761942}},
    {1, {0.59999999999999998, 0.5, 0.40000000000000002}, {0.69609414518342227, 0.53433777628252133, 0.43777576735755414}},
    {1, {0.90000000000000002, 0.84999999999999998, 0.80000000000000004}, {0.94175033967499044, 0.86056452306830911, 0.81452046860034311}},
    {1, {0.029999999999999999, 0.025000000000000001, 0.02}, {0.082218972900474224, 0.065032952231700192, 0.053861833256187173}},
    {1, {0.20000000000000001, 0.29999999999999999, 0.40000000000000002}, {0.1412907608923015, 0.36713684106139904, 0.46381037139815356}},
    {1, {0.69999999999999996, 0.59999999999999998, 0.5}, {0.78810434843572053, 0.62709092190398141, 0.53194510739788603}},
    {1, {0.80000000000000004, 0.69999999999999996, 0.59999999999999998}, {0.87908873527445219, 0.71878911814167545, 0.62479662571938199}},
    {1, {0.40000000000000002, 0.45000000000000001, 0.5}, {0.4138295035757994, 0.50502315924956442, 0.55249875592546138}},
};
static void *worker(void *unused){
 @autoreleasepool {
  CGColorSpaceRef p3=CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3),srgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  unsigned errors=0;
  for(unsigned i=0;i<16;++i){
   CGFloat values[]={.4,.5,.6,.375};CGColorRef a=CGColorCreate(p3,values);
   CGColorRef b=CGColorCreateCopyByMatchingToColorSpace(srgb,kCGRenderingIntentRelativeColorimetric,a,NULL);
   const CGFloat *v=b?CGColorGetComponents(b):NULL;
   if(!v || fabs(v[0]-cases[0].expected[0])>.001 || fabs(v[3]-.375)>1e-12)++errors;
   CGColorRelease(b);CGColorRelease(a);
  }
  CGColorSpaceRelease(srgb);CGColorSpaceRelease(p3);return(void *)(uintptr_t)errors;
 }
}
int main(void){@autoreleasepool{
 CGColorSpaceRef srgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
 CGColorSpaceRef p3=CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
 CGColorSpaceRef bt=CGColorSpaceCreateWithName(kCGColorSpaceITUR_2020);
 CGColorSpaceRef gray=CGColorSpaceCreateDeviceGray();
 check(srgb&&p3&&bt&&gray,"named calibrated profiles");
 check(CGColorSpaceGetModel(p3)==kCGColorSpaceModelRGB&&CGColorSpaceGetNumberOfComponents(p3)==3,"P3 components");
 check(CGColorSpaceIsWideGamutRGB(p3)&&CGColorSpaceIsWideGamutRGB(bt)&&!CGColorSpaceIsWideGamutRGB(srgb),"wide gamut identity");
 check(CGColorSpaceGetName(p3)==kCGColorSpaceDisplayP3,"borrowed name identity");
 CFStringRef name=CGColorSpaceCopyName(p3);check(name==kCGColorSpaceDisplayP3,"owned name identity");CFRelease(name);
 CFDataRef data=CGColorSpaceCopyICCData(p3);check(data&&CFDataGetLength(data)>128,"real ICC bytes");
 check(data&&!memcmp(CFDataGetBytePtr(data)+36,"acsp",4),"ICC signature");
 NSMutableData *mutable=[(NSData *)data mutableCopy];
 CGColorSpaceRef imported=CGColorSpaceCreateWithICCData((CFDataRef)mutable);
 memset(mutable.mutableBytes,0,mutable.length);[mutable release];CFRelease(data);
 check(imported&&CGColorSpaceIsWideGamutRGB(imported),"imported P3 owns independent profile bytes");
 for(unsigned i=0;i<sizeof(cases)/sizeof(cases[0]);++i){
  CGColorSpaceRef source=cases[i].kind?bt:p3;CGFloat components[4]={cases[i].input[0],cases[i].input[1],cases[i].input[2],.375};
  CGColorRef a=CGColorCreate(source,components),b=CGColorCreateCopyByMatchingToColorSpace(srgb,kCGRenderingIntentRelativeColorimetric,a,NULL);
  check(b!=NULL,"real matching color");
  const CGFloat *v=b?CGColorGetComponents(b):NULL;
  for(unsigned c=0;c<3;++c){
   if(v&&fabs(v[c]-cases[i].expected[c])>.001)fprintf(stderr,"color %u channel %u actual %.9f expected %.9f\n",i,c,v[c],cases[i].expected[c]);
   check(v&&fabs(v[c]-cases[i].expected[c])<.001,"independent matrix/TRC oracle");
  }
  check(v&&v[3]==.375,"alpha preserved");
  CGColorRef back=CGColorCreateCopyByMatchingToColorSpace(source,kCGRenderingIntentRelativeColorimetric,b,NULL);
  v=back?CGColorGetComponents(back):NULL;
  check(v&&fabs(v[0]-components[0])<.001&&fabs(v[1]-components[1])<.001&&fabs(v[2]-components[2])<.001,"in-gamut round trip");
  CGColorRelease(back);CGColorRelease(b);CGColorRelease(a);
 }
 CGFloat values[]={.4,.5,.6,1};CGColorRef a=CGColorCreate(imported,values);
 CGColorRef b=CGColorCreateCopyByMatchingToColorSpace(srgb,kCGRenderingIntentDefault,a,NULL);
 check(b&&fabs(CGColorGetComponents(b)[0]-cases[0].expected[0])<.001,"imported ICC actually converts");
 check(!CGColorCreateCopyByMatchingToColorSpace(srgb,99,a,NULL),"invalid rendering intent rejected");
 CGColorRelease(b);CGColorRelease(a);
 CGFloat mono[]={.5,.25};a=CGColorCreate(gray,mono);b=CGColorCreateCopyByMatchingToColorSpace(srgb,kCGRenderingIntentDefault,a,NULL);
 check(b&&fabs(CGColorGetComponents(b)[0]-.5)<.001&&CGColorGetAlpha(b)==.25,"gray to RGB and alpha");
 CGColorRef g=CGColorCreateCopyByMatchingToColorSpace(gray,kCGRenderingIntentDefault,b,NULL);
 check(g&&CGColorGetNumberOfComponents(g)==2&&fabs(CGColorGetComponents(g)[0]-.5)<.001&&CGColorGetAlpha(g)==.25,"RGB to gray and alpha");
 CGColorRelease(g);CGColorRelease(b);CGColorRelease(a);
 CGColorConversionInfoRef conversion=CGColorConversionInfoCreate(p3,srgb);
 check(conversion!=NULL,"real conversion object");CFRelease(conversion);
 check(!CGColorSpaceCreateWithICCData((CFDataRef)[NSData dataWithBytes:"bad" length:3]),"invalid ICC rejected");
 CGFloat (*maximum)(CGRect)=(CGFloat(*)(CGRect))dlsym(RTLD_DEFAULT,"CGRectGetMaxX");
 CGFloat (*middle)(CGRect)=(CGFloat(*)(CGRect))dlsym(RTLD_DEFAULT,"CGRectGetMidY");
 CGRect rect={{10,20},{-4,-8}};
 check(maximum&&maximum(rect)==10&&middle&&middle(rect)==16,"out-of-line geometry ABI");
 CGRect standard=CGRectStandardize(rect);check(standard.origin.x==6&&standard.origin.y==12&&standard.size.width==4&&!CGRectIsEmpty(rect),"standardization and emptiness");
 check(CGRectIsEmpty(CGRectNull)&&CGRectIsEmpty(CGRectZero),"empty and null rectangles");
 pthread_t threads[8];unsigned created=0;
 for(unsigned i=0;i<8;++i)if(!pthread_create(&threads[created],NULL,worker,NULL))++created;
 check(created==8,"conversion worker creation");
 for(unsigned i=0;i<created;++i){void *result=NULL;pthread_join(threads[i],&result);check(result==NULL,"thread-local transform lifecycle and result");}
 CGColorSpaceRelease(imported);CGColorSpaceRelease(gray);CGColorSpaceRelease(bt);CGColorSpaceRelease(p3);CGColorSpaceRelease(srgb);
 printf("color_space_conversion: %u checks, %u failures\n",checks,failures);return failures?1:0;
}}
