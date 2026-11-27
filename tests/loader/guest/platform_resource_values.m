/* SPDX-License-Identifier: MIT -- host-generated metadata and public CF/CG contracts. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <mine/file_abi.h>
#include <mine/display_abi.h>
#include <math.h>
#include <stdio.h>
#include <unistd.h>
extern char trueObject[] __asm__("___kCFBooleanTrue");
extern char falseObject[] __asm__("___kCFBooleanFalse");
extern char emptyObject[] __asm__("___NSArray0__struct");
extern NSArray *const __NSArray0__;
static unsigned checks,failed;
#define CHECK(...) do{++checks;if(!(__VA_ARGS__)){++failed;fprintf(stderr,"line %d: %s\n",__LINE__,#__VA_ARGS__);}}while(0)
static void refresh(uint32_t n,const CGRect *rects,void *info){(void)n;(void)rects;(void)info;}
int main(int argc,char **argv){@autoreleasepool{
    if(argc!=2)return 2;
    NSString *root=[NSString stringWithUTF8String:argv[1]];
    NSBundle *bundle=[NSBundle bundleWithPath:[root stringByAppendingPathComponent:@"Fixture.bundle"]];
    CHECK(bundle!=nil);
    id name=(id)CFBundleGetValueForInfoDictionaryKey((CFBundleRef)bundle,CFSTR("CFBundleName"));
    CHECK([name isEqual:@"资源 Bundle"]);
    CHECK(name==[bundle objectForInfoDictionaryKey:@"CFBundleName"]);
    CHECK(!CFBundleGetValueForInfoDictionaryKey((CFBundleRef)bundle,CFSTR("not-present")));
    CHECK((void *)trueObject==(void *)kCFBooleanTrue&&(void *)falseObject==(void *)kCFBooleanFalse);
    CHECK(CFBooleanGetValue((CFBooleanRef)trueObject)&&!CFBooleanGetValue((CFBooleanRef)falseObject));
    CHECK((void *)emptyObject==(void *)__NSArray0__&&[(id)emptyObject count]==0);
    CHECK([(id)emptyObject retain]==(id)emptyObject);[(id)emptyObject release];
    CFStringRef domain=(CFStringRef)[NSString stringWithFormat:@"org.mine.platform-resource.%d",getpid()];
    NSArray *values=@[@YES,@NO,@-17,@0,@42,@"TrUe",@"yes",@"FALSE",@"No",@"true ",@"1",@0.25,@[],@{}];
    const Boolean results[]={1,0,1,0,1,1,1,0,0,0,0,0,0,0};
    const Boolean accepted[]={1,1,1,1,1,1,1,1,1,0,0,0,0,0};
    for(NSUInteger i=0;i<values.count;i++){
        CFPreferencesSetValue(CFSTR("value"),(CFTypeRef)values[i],domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
        Boolean valid=99;CHECK(CFPreferencesGetAppBooleanValue(CFSTR("value"),domain,&valid)==results[i]);CHECK(valid==accepted[i]);
    }
    CFPreferencesSetValue(CFSTR("value"),NULL,domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
    Boolean valid=99;CHECK(!CFPreferencesGetAppBooleanValue(CFSTR("value"),domain,&valid)&&!valid);
    CHECK(!CFPreferencesGetAppBooleanValue(CFSTR("value"),domain,NULL));
    CHECK(CFPreferencesSynchronize(domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost));
    NSURL *file=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"显隐.mov"]];
    NSError *error=nil;
    NSDictionary *properties=[file resourceValuesForKeys:@[NSURLHasHiddenExtensionKey,NSURLLocalizedNameKey,NSURLNameKey,NSURLIsHiddenKey,NSURLTagNamesKey] error:&error];
    CHECK(properties&&error==nil);
    CHECK([properties[NSURLHasHiddenExtensionKey] boolValue]&&[properties[NSURLIsHiddenKey] boolValue]);
    CHECK([properties[NSURLNameKey] isEqual:@"显隐.mov"]&&[properties[NSURLLocalizedNameKey] isEqual:@"显隐"]);
    CHECK([properties[NSURLTagNamesKey] isEqual:@[@"红色",@"单色",@"保留\n3"]]);
    CHECK([file setResourceValue:@NO forKey:NSURLHasHiddenExtensionKey error:&error]);
    CHECK([file setResourceValue:@[@"项目",@"保留\n3",@"项目"] forKey:NSURLTagNamesKey error:&error]);
    properties=[file resourceValuesForKeys:@[NSURLLocalizedNameKey,NSURLHasHiddenExtensionKey,NSURLIsHiddenKey,NSURLTagNamesKey] error:&error];
    CHECK([properties[NSURLLocalizedNameKey] isEqual:@"显隐.mov"]&&![properties[NSURLHasHiddenExtensionKey] boolValue]);
    CHECK([properties[NSURLIsHiddenKey] boolValue]);
    CHECK([properties[NSURLTagNamesKey] isEqual:@[@"项目",@"保留\n3"]]);
    NSURL *plain=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"plain.txt"]];
    properties=[plain resourceValuesForKeys:@[NSURLHasHiddenExtensionKey,NSURLTagNamesKey] error:&error];
    CHECK(properties&&![properties[NSURLHasHiddenExtensionKey] boolValue]&&[properties[NSURLTagNamesKey] count]==0);
    CHECK([plain setResourceValue:@[@"temporary"] forKey:NSURLTagNamesKey error:&error]);
    CHECK([plain setResourceValue:nil forKey:NSURLTagNamesKey error:&error]);
    error=nil;CHECK(![plain setResourceValue:@17 forKey:NSURLTagNamesKey error:&error]&&error);
    error=nil;CHECK(![plain setResourceValue:@YES forKey:NSURLIsReadableKey error:&error]&&error);
    NSURL *corrupt=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"corrupt"]];
    error=nil;CHECK(![corrupt resourceValuesForKeys:@[NSURLTagNamesKey] error:&error]&&error);
    CGRect rect=CGRectIntegral(CGRectMake(5.75,-2.25,-3.5,1.5));
    CHECK(CGRectEqualToRect(rect,CGRectMake(2,-3,4,3)));
    CHECK(CGRectIsNull(CGRectIntegral(CGRectNull)));
    CHECK(CGRectEqualToRect(CGRectIntegral(CGRectZero),CGRectZero));
    CGDirectDisplayID display=CGMainDisplayID();CHECK(display!=0);
    struct mine_display_mode_info mode={.struct_size=sizeof(mode)};
    CHECK(!mine_get_display_mode(display,&mode)&&mode.id==display);
    CHECK(mode.pixel_width==1440&&mode.pixel_height==1080&&mode.refresh_millihz>0);
    CHECK(CGDisplayPixelsWide(display)==1440&&CGDisplayPixelsHigh(display)==1080);
    CHECK(CGDisplayIsBuiltin(display)==0); // The owned virtual output has no builtin DRM connector.
    CHECK(CGDisplayPixelsWide(UINT32_MAX)==0&&CGDisplayPixelsHigh(UINT32_MAX)==0);
    CGDisplayFadeReservationToken token=77;
    CHECK(CGAcquireDisplayFadeReservation(2,&token)==kCGErrorNotImplemented&&token==0);
    CHECK(CGAcquireDisplayFadeReservation(2,NULL)==kCGErrorIllegalArgument);
    CHECK(CGRegisterScreenRefreshCallback(refresh,NULL)==kCGErrorNotImplemented);
    CHECK(CGRegisterScreenRefreshCallback(NULL,NULL)==kCGErrorIllegalArgument);
    CGUnregisterScreenRefreshCallback(refresh,NULL);
    printf("platform-resource-values:%u checks %u failures; actual metadata/preferences/singletons/owned physical display mode\n",checks,failed);
    return failed?1:0;
}}
