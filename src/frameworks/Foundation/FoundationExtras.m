/* SPDX-License-Identifier: MIT -- actual objc4 exception forwarding and shared alignment math. */
#import <Foundation/Foundation.h>
#import "FoundationPrivate.h"
#import <objc/objc-exception.h>
#include <pthread.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
static pthread_mutex_t handlerLock=PTHREAD_MUTEX_INITIALIZER;
static NSUncaughtExceptionHandler *currentHandler;
static objc_uncaught_exception_handler previousHandler;
static BOOL installedHandler;
static void uncaughtException(id exception){
    if (getenv("MINE_TRACE_EXCEPTIONS")) {
        NSString *description = [exception isKindOfClass:NSException.class]
            ? [NSString stringWithFormat:@"%@: %@", [exception name], [exception reason]]
            : [exception description];
        fprintf(stderr, "mine: uncaught exception %s\n", [description UTF8String] ?: "(null)");
        fflush(stderr);
    }
    pthread_mutex_lock(&handlerLock);NSUncaughtExceptionHandler *handler=currentHandler;objc_uncaught_exception_handler previous=previousHandler;pthread_mutex_unlock(&handlerLock);if(handler)handler(exception);if(previous)previous(exception);}
void NSSetUncaughtExceptionHandler(NSUncaughtExceptionHandler *handler){pthread_mutex_lock(&handlerLock);if(!installedHandler){previousHandler=objc_setUncaughtExceptionHandler(uncaughtException);installedHandler=YES;}currentHandler=handler;pthread_mutex_unlock(&handlerLock);}
NSUncaughtExceptionHandler *NSGetUncaughtExceptionHandler(void){pthread_mutex_lock(&handlerLock);NSUncaughtExceptionHandler *handler=currentHandler;pthread_mutex_unlock(&handlerLock);return handler;}
__attribute__((constructor)) static void mineInstallExceptionTracer(void){
    if (getenv("MINE_TRACE_EXCEPTIONS") && !installedHandler) {
        previousHandler=objc_setUncaughtExceptionHandler(uncaughtException);
        installedHandler=YES;
    }
}
static unsigned alignment(NSAlignmentOptions options,unsigned component){unsigned value=((options>>component)&1)|(((options>>(component+8))&1)<<1)|(((options>>(component+16))&1)<<2);if(value&&value!=1&&value!=2&&value!=4)mineRaise(NSInvalidArgumentException,@"Conflicting integral alignment rules");return value;}
static CGFloat aligned(CGFloat value,unsigned rule,BOOL minimum){if(rule==4)return floor(value+.5);if(rule==1)return minimum?ceil(value):floor(value);if(rule==2)return minimum?floor(value):ceil(value);return value;}
static void axis(CGFloat *lo,CGFloat *hi,unsigned lower,unsigned upper,unsigned extent){if(lower&&upper&&extent)mineRaise(NSInvalidArgumentException,@"Integral alignment overconstrains an axis");CGFloat size=aligned(*hi-*lo,extent,NO);*lo=aligned(*lo,lower,YES);*hi=aligned(*hi,upper,NO);if(extent){if(upper&&!lower)*lo=*hi-size;else *hi=*lo+size;}if(*hi<*lo)*hi=*lo;}
NSRect NSIntegralRectWithOptions(NSRect rect,NSAlignmentOptions options){if(options&~0x3F3F3FUL)mineRaise(NSInvalidArgumentException,@"Unsupported integral alignment flags");if(!isfinite(rect.origin.x)||!isfinite(rect.origin.y)||!isfinite(rect.size.width)||!isfinite(rect.size.height))mineRaise(NSInvalidArgumentException,@"Integral alignment needs finite coordinates");CGFloat x=NSMinX(rect),y=NSMinY(rect),right=NSMaxX(rect),top=NSMaxY(rect);axis(&x,&right,alignment(options,0),alignment(options,2),alignment(options,4));axis(&y,&top,alignment(options,1),alignment(options,3),alignment(options,5));return NSMakeRect(x,y,right-x,top-y);}
long __swift_FORCE_LOAD_$_swiftFoundation = 0;
