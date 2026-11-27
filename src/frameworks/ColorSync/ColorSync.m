/* SPDX-License-Identifier: MIT
 * Own ColorSync profile/CMM layer over MIT LittleCMS. No Apple implementation.
 * Objects have real NSObject-backed CF ownership; no invented CF type IDs.
 */
#import <Foundation/Foundation.h>
#import <ColorSync/ColorSync.h>
#include <CoreServices/CoreServices.h>
#include <CoreServices/UTType.h>
#include <lcms2.h>
#include <lcms2_plugin.h>
#include <mine/display_abi.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include <math.h>

CFUUIDRef CGDisplayCreateUUIDFromDisplayID(uint32_t displayID) {
    CFUUIDBytes bytes;
    if (mine_copy_display_uuid(displayID, (uint8_t *)&bytes)) return NULL;
    return CFUUIDCreateFromUUIDBytes(NULL, bytes);
}
uint32_t CGDisplayGetDisplayIDFromUUID(CFUUIDRef uuid) {
    if (!uuid || CFGetTypeID(uuid) != CFUUIDGetTypeID()) return 0;
    const CFUUIDBytes bytes = CFUUIDGetUUIDBytes(uuid);
    return mine_find_display_uuid((const uint8_t *)&bytes);
}

#define CS(name,value) const CFStringRef name=(CFStringRef)@value;
CS(kColorSyncConversion1DLut,"com.apple.cmm.1D-LUT")
CS(kColorSyncConversion3DLut,"com.apple.cmm.3D-LUT")
CS(kColorSyncConversionChannelID,"com.apple.cmm.ChannelID")
CS(kColorSyncConversionGridPoints,"com.apple.cmm.GridPointCount")
CS(kColorSyncConversionInpChan,"com.apple.cmm.InputChannels")
CS(kColorSyncConversionMatrix,"com.apple.cmm.Matrix")
CS(kColorSyncConversionOutChan,"com.apple.cmm.OutputChannels")
CS(kColorSyncConversionParamCurve0,"com.apple.cmm.ParamCurve0")
CS(kColorSyncConversionParamCurve1,"com.apple.cmm.ParamCurve1")
CS(kColorSyncConversionParamCurve2,"com.apple.cmm.ParamCurve2")
CS(kColorSyncConversionParamCurve3,"com.apple.cmm.ParamCurve3")
CS(kColorSyncConversionParamCurve4,"com.apple.cmm.ParamCurve4")
CS(kColorSyncProfile,"ColorSyncProfile")
CS(kColorSyncRenderingIntent,"ColorSyncRenderingIntent")
CS(kColorSyncRenderingIntentUseProfileHeader,"ColorSyncRenderingIntentUseProfileHeader")
CS(kColorSyncTransformDeviceToPCS,"ColorSyncTransformDeviceToPCS")
CS(kColorSyncTransformFullConversionData,"com.apple.cmm.FullConversion")
CS(kColorSyncTransformPCSToDevice,"ColorSyncTransformPCSToDevice")
CS(kColorSyncTransformSimplifiedConversionData,"com.apple.cmm.SimplifiedConversion")
CS(kColorSyncTransformTag,"ColorSyncTransformTag")
CS(kColorSyncTransformUseITU709OETF,"com.apple.cmm.TransformUseITU709OETF")
#undef CS
static uint32_t be32(const unsigned char*p){return(uint32_t)p[0]<<24|(uint32_t)p[1]<<16|(uint32_t)p[2]<<8|p[3];}
static void put32(unsigned char*p,uint32_t v){p[0]=v>>24;p[1]=v>>16;p[2]=v>>8;p[3]=v;}
static void swapHeader(unsigned char *p){for(unsigned i=0;i<84;){unsigned size=i>=24&&i<36?2:4;for(unsigned j=0;j<size/2;j++){unsigned char c=p[i+j];p[i+j]=p[i+size-1-j];p[i+size-1-j]=c;}i+=size;}}
static void cmmError(cmsContext context,cmsUInt32Number code,const char*text){(void)context;(void)code;(void)text;}
static NSString *tagName(uint32_t signature){return[(id)UTCreateStringForOSType(signature)autorelease];}
static BOOL tagNumber(NSString *name,uint32_t *out){if(![name isKindOfClass:NSString.class]||name.length!=4)return NO;uint32_t v=UTGetOSTypeFromString((CFStringRef)name);if(!v)return NO;*out=v;return YES;}
@interface MineICCProfile:NSObject {
@public
 NSData *original;
 NSMutableData *header;
 NSMutableArray *order;
 NSMutableDictionary *tags;
 BOOL writable,dirty;
}
- (instancetype)initWithData:(NSData*)data mutable:(BOOL)flag;
- (NSData*)serialized;
@end
@implementation MineICCProfile
- (instancetype)initWithData:(NSData*)data mutable:(BOOL)flag{
 if(!(self=[super init]))return nil;
 if(![data isKindOfClass:NSData.class]||data.length<132||data.length>UINT32_MAX){[self release];return nil;}
 const unsigned char *p=data.bytes;uint32_t size=be32(p),count=be32(p+128);
 if(size<132||size>data.length||count>(size-132)/12||be32(p+36)!=0x61637370){[self release];return nil;}
 cmsContext c=cmsCreateContext(NULL,NULL);if(!c){[self release];return nil;}cmsSetLogErrorHandlerTHR(c,cmmError);cmsHPROFILE check=cmsOpenProfileFromMemTHR(c,p,size);if(!check){cmsDeleteContext(c);[self release];return nil;}cmsCloseProfile(check);cmsDeleteContext(c);
 original=[[NSData alloc]initWithBytes:p length:size];header=[[NSMutableData alloc]initWithBytes:p length:128];order=[NSMutableArray new];tags=[NSMutableDictionary new];writable=flag;
 for(uint32_t i=0;i<count;i++){const unsigned char*entry=p+132+i*12;uint32_t signature=be32(entry),offset=be32(entry+4),length=be32(entry+8);NSString *name=tagName(signature);if(!name||offset>size||length>size-offset||tags[name]){[self release];return nil;}[order addObject:name];tags[name]=[NSData dataWithBytes:p+offset length:length];}
 return self;
}
- (void)dealloc{[original release];[header release];[order release];[tags release];[super dealloc];}
- (NSData*)serialized{
 if(!dirty)return[[original retain]autorelease];
 if(order.count>(UINT32_MAX-132)/12)return nil;
 NSMutableData *result=[NSMutableData dataWithLength:132+order.count*12];memcpy(result.mutableBytes,header.bytes,128);put32((unsigned char*)result.mutableBytes+128,(uint32_t)order.count);
 NSMutableDictionary *offsets=[NSMutableDictionary dictionary];
 for(NSUInteger i=0;i<order.count;i++){
  NSString *name=order[i];NSData *tag=tags[name];NSNumber *known=offsets[tag];uint32_t offset;
  if(known)offset=known.unsignedIntValue;
  else{NSUInteger pad=(4-result.length%4)%4;if(result.length+pad>UINT32_MAX||tag.length>UINT32_MAX-result.length-pad)return nil;unsigned char zeros[4]={0};[result appendBytes:zeros length:pad];offset=(uint32_t)result.length;[result appendData:tag];offsets[tag]=@(offset);}
  uint32_t signature;if(!tagNumber(name,&signature))return nil;unsigned char *entry=(unsigned char*)result.mutableBytes+132+i*12;put32(entry,signature);put32(entry+4,offset);put32(entry+8,(uint32_t)tag.length);
 }
 NSUInteger pad=(4-result.length%4)%4;if(result.length+pad>UINT32_MAX)return nil;unsigned char zeros[4]={0};[result appendBytes:zeros length:pad];put32(result.mutableBytes,(uint32_t)result.length);return result;
}
@end
static MineICCProfile *profile(ColorSyncProfileRef p){id obj=(id)p;return[obj isKindOfClass:MineICCProfile.class]?obj:nil;}
ColorSyncProfileRef ColorSyncProfileCreate(CFDataRef data,CFErrorRef *error){if(error)*error=NULL;return(ColorSyncProfileRef)[[MineICCProfile alloc]initWithData:(NSData*)data mutable:NO];}
CFDataRef ColorSyncProfileCopyData(ColorSyncProfileRef p,CFErrorRef *error){if(error)*error=NULL;MineICCProfile *v=profile(p);if(!v)return NULL;@synchronized(v){return(CFDataRef)[[v serialized]copy];}}
CFDataRef ColorSyncProfileCopyHeader(ColorSyncProfileRef p){MineICCProfile *v=profile(p);if(!v)return NULL;@synchronized(v){NSMutableData *data=[v->header mutableCopy];swapHeader(data.mutableBytes);return(CFDataRef)data;}}
CFDataRef ColorSyncProfileCopyTag(ColorSyncProfileRef p,CFStringRef signature){MineICCProfile *v=profile(p);uint32_t number;if(!v||!tagNumber((NSString*)signature,&number))return NULL;@synchronized(v){return(CFDataRef)[v->tags[(NSString*)signature]copy];}}
CFArrayRef ColorSyncProfileCopyTagSignatures(ColorSyncProfileRef p){MineICCProfile*v=profile(p);if(!v)return NULL;@synchronized(v){return(CFArrayRef)[v->order copy];}}
ColorSyncMutableProfileRef ColorSyncProfileCreateMutableCopy(ColorSyncProfileRef p){MineICCProfile*v=profile(p);if(!v)return NULL;@synchronized(v){MineICCProfile *copy=[[MineICCProfile alloc]initWithData:[v serialized] mutable:YES];if(copy){[copy->header release];copy->header=[v->header mutableCopy];}return(ColorSyncMutableProfileRef)copy;}}
void ColorSyncProfileSetHeader(ColorSyncMutableProfileRef p,CFDataRef data){MineICCProfile*v=profile((ColorSyncProfileRef)p);if(!v||!v->writable||![(id)data isKindOfClass:NSData.class]||[(NSData*)data length]!=128)return;NSMutableData *raw=[(NSData*)data mutableCopy];swapHeader(raw.mutableBytes);if(be32((const unsigned char*)raw.bytes+36)!=0x61637370){[raw release];return;}@synchronized(v){[v->header release];v->header=raw;v->dirty=YES;}}
void ColorSyncProfileSetTag(ColorSyncMutableProfileRef p,CFStringRef signature,CFDataRef data){MineICCProfile*v=profile((ColorSyncProfileRef)p);uint32_t number;if(!v||!v->writable||!tagNumber((NSString*)signature,&number)||(data&&![(id)data isKindOfClass:NSData.class]))return;@synchronized(v){NSString *name=(NSString*)signature;if(data){if(!v->tags[name])[v->order addObject:name];v->tags[name]=[[(NSData*)data copy]autorelease];}else{[v->tags removeObjectForKey:name];[v->order removeObject:name];}v->dirty=YES;}}
ColorSyncMD5 ColorSyncProfileGetMD5(ColorSyncProfileRef p){ColorSyncMD5 result={{0}};MineICCProfile*v=profile(p);if(!v)return result;@synchronized(v){NSMutableData *data=[[v serialized]mutableCopy];if(data.length>=128){unsigned char *bytes=data.mutableBytes;memset(bytes+44,0,4);memset(bytes+64,0,4);memset(bytes+84,0,16);cmsHANDLE md5=cmsMD5alloc(NULL);if(md5){cmsMD5add(md5,bytes,(cmsUInt32Number)data.length);cmsProfileID id;cmsMD5finish(&id,md5);memcpy(result.digest,&id,16);}}[data release];}return result;}
CFStringRef ColorSyncProfileCopyDescriptionString(ColorSyncProfileRef p){MineICCProfile*v=profile(p);if(!v)return NULL;@synchronized(v){NSData*data=[v serialized];cmsContext c=cmsCreateContext(NULL,NULL);if(!c)return NULL;cmsSetLogErrorHandlerTHR(c,cmmError);cmsHPROFILE h=cmsOpenProfileFromMemTHR(c,data.bytes,(cmsUInt32Number)data.length);NSString *s=nil;if(h){cmsUInt32Number n=cmsGetProfileInfoUTF8(h,cmsInfoDescription,"en","US",NULL,0);if(n){char *text=malloc(n);if(text){if(cmsGetProfileInfoUTF8(h,cmsInfoDescription,"en","US",text,n))s=[[NSString alloc]initWithUTF8String:text];free(text);}}cmsCloseProfile(h);}cmsDeleteContext(c);return(CFStringRef)s;}}
static NSArray *parametersForCurve(const cmsToneCurve *curve,int *kind){
 int type=cmsGetToneCurveParametricType(curve);const cmsCurveSegment *segment=cmsGetToneCurveSegment(0,curve);if(!segment||type==0||abs(type)>5)return nil;const double *p=segment->Params;double out[7]={0};*kind=abs(type)-1;
 if(type>0){const int counts[5]={1,3,4,5,7};for(int i=0;i<counts[type-1];i++)out[i]=p[i];}
 else if(type==-1){if(p[0]==0)return nil;out[0]=1/p[0];}
 else if(type==-4||type==-5){if(p[0]==0||p[1]<=0||p[3]==0)return nil;*kind=4;out[0]=1/p[0];out[1]=pow(p[1],-p[0]);out[2]=type==-5?-p[5]*out[1]:0;out[3]=1/p[3];out[4]=p[3]*p[4]+(type==-5?p[6]:0);out[5]=-p[2]/p[1];out[6]=type==-5?-p[6]/p[3]:0;}
 else return nil; // Other inverse piecewise forms need a separately verified encoding.
 NSMutableArray *a=[NSMutableArray array];for(unsigned i=0;i<7;i++){if(!isfinite(out[i]))return nil;[a addObject:@((float)out[i])];}return a;
}
static BOOL curvesAreKnownRGB(cmsHPROFILE h){
 if(cmsGetColorSpace(h)!=cmsSigRgbData)return NO;cmsTagSignature tags[3]={cmsSigRedTRCTag,cmsSigGreenTRCTag,cmsSigBlueTRCTag};
 for(int i=0;i<3;i++){const cmsToneCurve*t=cmsReadTag(h,tags[i]);if(!t)return NO;int type=cmsGetToneCurveParametricType(t);const cmsCurveSegment*s=cmsGetToneCurveSegment(0,t);if(type==1&&s&&fabs(s->Params[0]-1)<1e-7)continue;if(type!=4||!s)return NO;const double nominal[5]={2.4,1/1.055,.055/1.055,1/12.92,.04045};for(int j=0;j<5;j++)if(fabs(s->Params[j]-nominal[j])>2e-5)return NO;}return YES;
}
@interface MineICCTransform:NSObject {
@public
 cmsContext context;
 cmsHTRANSFORM transform;
 NSArray *sequence,*snapshots;
 NSDictionary *options;
 NSUInteger inputChannels,outputChannels;
 BOOL identity;
 NSArray *fullCache,*simpleCache;
 BOOL fullComputed;
}
- (instancetype)initWithSequence:(NSArray*)chain options:(NSDictionary*)opts;
- (NSArray*)full;
- (NSArray*)simplified;
@end
@implementation MineICCTransform
- (instancetype)initWithSequence:(NSArray*)chain options:(NSDictionary*)opts{
 if(!(self=[super init]))return nil;
 // A real two-profile Device->PCS->Device chain, RGB/Gray endpoints. Other
 // direction/link arrangements are explicitly unsupported, not approximated.
 if(![chain isKindOfClass:NSArray.class]||chain.count!=2||(opts&&![opts isKindOfClass:NSDictionary.class])){[self release];return nil;}
 for(id key in opts)if(![key isEqual:(id)kColorSyncTransformUseITU709OETF]){[self release];return nil;}
 id itu=opts[(id)kColorSyncTransformUseITU709OETF];if(itu&&![itu isKindOfClass:NSNumber.class]){[self release];return nil;}
 cmsHPROFILE handles[2]={NULL,NULL};NSMutableArray *inputs=[NSMutableArray array];cmsUInt32Number intent=INTENT_RELATIVE_COLORIMETRIC;BOOL okay=YES;
 context=cmsCreateContext(NULL,NULL);if(!context){[self release];return nil;}cmsSetLogErrorHandlerTHR(context,cmmError);
 for(int i=0;i<2;i++){
  id item=chain[i];if(![item isKindOfClass:NSDictionary.class]||[item count]!=3||!profile((ColorSyncProfileRef)item[(id)kColorSyncProfile])||![item[(id)kColorSyncRenderingIntent]isEqual:(id)kColorSyncRenderingIntentUseProfileHeader]||![item[(id)kColorSyncTransformTag]isEqual:(id)(i?kColorSyncTransformPCSToDevice:kColorSyncTransformDeviceToPCS)]){okay=NO;break;}
  NSData *data=(NSData*)ColorSyncProfileCopyData((ColorSyncProfileRef)item[(id)kColorSyncProfile],NULL);if(!data){okay=NO;break;}[inputs addObject:data];[data release];handles[i]=cmsOpenProfileFromMemTHR(context,data.bytes,(cmsUInt32Number)data.length);if(!handles[i]){okay=NO;break;}cmsColorSpaceSignature space=cmsGetColorSpace(handles[i]);if(space!=cmsSigRgbData&&space!=cmsSigGrayData){okay=NO;break;}if(i==0){inputChannels=cmsChannelsOfColorSpace(space);intent=cmsGetHeaderRenderingIntent(handles[i]);}else outputChannels=cmsChannelsOfColorSpace(space);
 }
 identity=okay&&[inputs[0]isEqual:inputs[1]];
 // The own native oracle shows no option effect for sRGB/linear RGB and
 // identity fixtures. True ITU709 on other transfer curves is not implemented.
 if(okay&&[itu boolValue]&&!identity&&(!curvesAreKnownRGB(handles[0])||!curvesAreKnownRGB(handles[1])))okay=NO;
 if(okay&&cmsGetHeaderRenderingIntent(handles[1])!=intent)okay=NO; // Mixed per-profile intents need the extended CMM path.
 if(okay&&intent<=3){cmsUInt32Number in=cmsFormatterForColorspaceOfProfile(handles[0],4,TRUE),out=cmsFormatterForColorspaceOfProfile(handles[1],4,TRUE);transform=cmsCreateTransformTHR(context,handles[0],in,handles[1],out,intent,cmsFLAGS_NOCACHE);}
 for(int i=0;i<2;i++)if(handles[i])cmsCloseProfile(handles[i]);
 if(!transform){[self release];return nil;}
 NSMutableArray *copied=[NSMutableArray array];for(NSDictionary*d in chain)[copied addObject:[[d copy]autorelease]];sequence=[copied copy];snapshots=[inputs copy];options=[opts copy];return self;
}
- (void)dealloc{if(transform)cmsDeleteTransform(transform);if(context)cmsDeleteContext(context);[sequence release];[snapshots release];[options release];[fullCache release];[simpleCache release];[super dealloc];}
- (NSData*)fragmentDigest:(NSString*)kind{
 cmsHANDLE md5=cmsMD5alloc(NULL);if(!md5)return nil;for(NSData*d in snapshots)cmsMD5add(md5,d.bytes,(cmsUInt32Number)d.length);NSData*k=[kind dataUsingEncoding:NSUTF8StringEncoding];cmsMD5add(md5,k.bytes,(cmsUInt32Number)k.length);unsigned char option=[options[(id)kColorSyncTransformUseITU709OETF]boolValue]?2:options?1:0;cmsMD5add(md5,&option,1);cmsProfileID id;cmsMD5finish(&id,md5);return[NSData dataWithBytes:&id length:16];
}
- (NSArray*)full{
 if(fullComputed)return fullCache;fullComputed=YES;if(identity)return nil;
 CFStringRef curveKeys[5]={kColorSyncConversionParamCurve0,kColorSyncConversionParamCurve1,kColorSyncConversionParamCurve2,kColorSyncConversionParamCurve3,kColorSyncConversionParamCurve4};
 cmsPipeline *pipeline=cmsGetTransformPipeline(transform);if(!pipeline)return nil;NSMutableArray *stages=[NSMutableArray array];
 for(cmsStage *stage=cmsPipelineGetPtrToFirstStage(pipeline);stage;stage=cmsStageNext(stage)){
  cmsStageSignature type=cmsStageType(stage);
  if(type==cmsSigCurveSetElemType){_cmsStageToneCurvesData*d=cmsStageData(stage);for(unsigned i=0;i<d->nCurves;i++){cmsToneCurve*curve=d->TheCurves[i];if(cmsIsToneCurveLinear(curve))continue;int kind=-1;NSArray *params=parametersForCurve(curve,&kind);if(!params)return nil;[stages addObject:[NSMutableDictionary dictionaryWithDictionary:@{(id)kColorSyncConversionChannelID:@(i),@"com.apple.cmm.ChannelsInStageCount":@(d->nCurves),(id)curveKeys[kind]:params,@"com.apple.cmm.FunctionDoesSignedReflection":@YES}]];}}
  else if(type==cmsSigMatrixElemType){if(cmsStageInputChannels(stage)!=3||cmsStageOutputChannels(stage)!=3)return nil;_cmsStageMatrixData*d=cmsStageData(stage);NSMutableArray *rows=[NSMutableArray array];for(unsigned y=0;y<3;y++){NSMutableArray *row=[NSMutableArray array];for(unsigned x=0;x<3;x++)[row addObject:@((float)d->Double[y*3+x])];[row addObject:@((float)(d->Offset?d->Offset[y]:0))];[rows addObject:row];}[stages addObject:[NSMutableDictionary dictionaryWithDictionary:@{(id)kColorSyncConversionMatrix:rows}]];}
  else if(type!=cmsSigIdentityElemType)return nil;
 }
 if(!stages.count)return nil;
 NSMutableDictionary *first=stages[0];first[@"com.apple.cmm.CodeFragmentType"]=(id)kColorSyncTransformFullConversionData;first[@"com.apple.cmm.ProfileSequnce"]=sequence;NSData*digest=[self fragmentDigest:(NSString*)kColorSyncTransformFullConversionData];if(digest)first[@"com.apple.cmm.CodeFragmentMD5"]=digest;fullCache=[stages copy];return fullCache;
}
- (NSArray*)simplified{
 if(simpleCache)return simpleCache;NSUInteger grid=identity?2:17,count=1;for(NSUInteger i=0;i<inputChannels;i++)count*=grid;
 NSMutableData *lut=[NSMutableData dataWithLength:count*outputChannels*2];unsigned char *bytes=lut.mutableBytes;
 for(NSUInteger index=0;index<count;index++){float input[4]={0},output[4]={0};NSUInteger n=index;for(NSUInteger j=inputChannels;j>0;j--){input[j-1]=(float)(n%grid)/(float)(grid-1);n/=grid;}cmsDoTransform(transform,input,output,1);for(NSUInteger j=0;j<outputChannels;j++){if(!isfinite(output[j]))return nil;float clipped=fminf(1,fmaxf(0,output[j]));uint32_t value=(uint32_t)floor((double)clipped*65535+.5);NSUInteger off=(index*outputChannels+j)*2;bytes[off]=(unsigned char)value;bytes[off+1]=(unsigned char)(value>>8);}}
 NSMutableDictionary *stage=[NSMutableDictionary dictionaryWithDictionary:@{(id)kColorSyncConversion3DLut:lut,@"com.apple.cmm.ND-LUT":lut,(id)kColorSyncConversionGridPoints:@(grid),(id)kColorSyncConversionInpChan:@(inputChannels),(id)kColorSyncConversionOutChan:@(outputChannels),@"com.apple.cmm.NxMLUTFormat":@0,@"com.apple.cmm.FunctionDoesInputClamp":@YES,@"com.apple.cmm.CodeFragmentType":(id)kColorSyncTransformSimplifiedConversionData,@"com.apple.cmm.ProfileSequnce":sequence}];NSData*digest=[self fragmentDigest:(NSString*)kColorSyncTransformSimplifiedConversionData];if(digest)stage[@"com.apple.cmm.CodeFragmentMD5"]=digest;simpleCache=[@[stage]copy];return simpleCache;
}
@end
ColorSyncTransformRef ColorSyncTransformCreate(CFArrayRef chain,CFDictionaryRef options){return(ColorSyncTransformRef)[[MineICCTransform alloc]initWithSequence:(NSArray*)chain options:(NSDictionary*)options];}
CFTypeRef ColorSyncTransformCopyProperty(ColorSyncTransformRef reference,CFTypeRef key,CFDictionaryRef options){
 id obj=(id)reference;if(![obj isKindOfClass:MineICCTransform.class]||![(id)key isKindOfClass:NSString.class]||(options&&(![(id)options isKindOfClass:NSDictionary.class]||[(NSDictionary*)options count])))return NULL;
 MineICCTransform *t=obj;@synchronized(t){NSArray *result=nil;if([(id)key isEqual:(id)kColorSyncTransformFullConversionData])result=[t full];else if([(id)key isEqual:(id)kColorSyncTransformSimplifiedConversionData])result=[t simplified];return(CFTypeRef)[result copy];}
}
