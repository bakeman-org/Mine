/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <string.h>
#include <unistd.h>
int main(int argc,char **argv) {
    @autoreleasepool {
        IOPMAssertionID id=42;
        CHECK(IOPMCopyAssertionsByProcess(NULL)==kIOReturnBadArgument);
        NSDictionary *snapshot=(NSDictionary *)(void *)1;
        CHECK(IOPMCopyAssertionsByProcess((CFDictionaryRef *)&snapshot)==kIOReturnSuccess && snapshot &&
              [snapshot isKindOfClass:NSDictionary.class] && snapshot.count==0);
        if(snapshot && snapshot!=(NSDictionary *)(void *)1)[snapshot release];
        CHECK(IOPMAssertionCreateWithName(NULL,255,(CFStringRef)@"test",&id)==kIOReturnBadArgument && id==0);
        CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypeNoIdleSleep,1,(CFStringRef)@"test",&id)==kIOReturnBadArgument && id==0);
        CHECK(IOPMAssertionCreateWithName((CFStringRef)@"Unknown",255,(CFStringRef)@"test",&id)==kIOReturnUnsupported && id==0);
        CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypeNoDisplaySleep,0,(CFStringRef)@"Inactive",&id)==0 && id);
        CHECK(IOPMAssertionRelease(id)==0 && IOPMAssertionRelease(id)==kIOReturnBadArgument);
        id=0;CHECK(IOPMAssertionDeclareUserActivity((CFStringRef)@"Remote",kIOPMUserActiveRemote,&id)==kIOReturnUnsupported && !id);
        if(argc>1 && !strcmp(argv[1],"unavailable")) {
            CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypeNoDisplaySleep,255,(CFStringRef)@"Absent",&id)==kIOReturnUnsupported && !id);
            CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypeNoIdleSleep,255,(CFStringRef)@"Absent",&id)==kIOReturnUnsupported && !id);
            CHECK(IOPMAssertionDeclareUserActivity((CFStringRef)@"Absent",kIOPMUserActiveLocal,&id)==kIOReturnUnsupported && !id);
            puts("power:unavailable services return errors");return 0;
        }
        if(argc>1 && !strcmp(argv[1],"fixture")) {
            IOPMAssertionID display=0,idle=0,sleep=0,activity=0;
            CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep,255,(CFStringRef)@"Mine probe display",&display)==0 && display);
            CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep,255,(CFStringRef)@"Mine probe idle",&idle)==0 && idle && idle!=display);
            CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypePreventSystemSleep,255,(CFStringRef)@"Mine probe sleep",&sleep)==0 && sleep && sleep!=idle);
            CHECK(IOPMAssertionDeclareUserActivity((CFStringRef)@"Mine probe activity",kIOPMUserActiveLocal,&activity)==0 && activity);
            IOPMAssertionID previous=activity;
            CHECK(IOPMAssertionDeclareUserActivity((CFStringRef)@"Mine probe activity",kIOPMUserActiveLocal,&activity)==0 && activity==previous);
            puts("power:held");fflush(stdout);char input;
            CHECK(read(0,&input,1)==1);
            CHECK(IOPMAssertionRelease(display)==0 && IOPMAssertionRelease(idle)==0 && IOPMAssertionRelease(sleep)==0 && IOPMAssertionRelease(activity)==0);
            puts("power:released");fflush(stdout);CHECK(read(0,&input,1)==1);
        }
    }
    puts("power:validation inactive assertions and ownership");return 0;
}
