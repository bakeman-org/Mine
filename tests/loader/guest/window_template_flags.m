/* SPDX-License-Identifier: MIT
 * Authored archive and ownership fixture. NSWTFlags bit 30 is a wire-format
 * fact checked against GNUstep GSNibLoading.h (LGPL-2.0-or-later, reference
 * only); no external implementation is included in this probe.
 */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <stdint.h>
#include <string.h>

static NSUInteger destructions, checks;
static BOOL diagnostic;
#define VERIFY(x) do { ++checks; CHECK(x); } while (0)

@interface TemplateWindow : NSWindow
@end
@implementation TemplateWindow
- (void)dealloc { ++destructions; [super dealloc]; }
@end

@interface TemplateOwner : NSObject
@property(retain) NSWindow *window;
@end
@implementation TemplateOwner
- (void)dealloc { [_window release]; [super dealloc]; }
@end

static id ref(NSUInteger n) { return @{@"CF$UID":@(n)}; }
static id append(NSMutableArray *objects,id value) {
    id result=ref(objects.count); [objects addObject:value]; return result;
}
static id descriptor(NSMutableArray *objects,NSString *name) {
    return append(objects,@{@"$classname":name,@"$classes":@[name,@"NSObject"]});
}
static NSData *archive(BOOL hasFlags,uint32_t flags) {
    NSMutableArray *objects=[NSMutableArray arrayWithObject:@"$null"];
    id graphType=descriptor(objects,@"NSIBObjectData");
    id arrayType=descriptor(objects,@"NSArray");
    id ownerType=descriptor(objects,@"NSCustomObject");
    id windowType=descriptor(objects,@"NSWindowTemplate");
    id connectionType=descriptor(objects,@"NSNibOutletConnector");
    id owner=append(objects,@{@"$class":ownerType,@"NSClassName":append(objects,@"TemplateOwner")});
    NSMutableDictionary *window=[NSMutableDictionary dictionaryWithDictionary:@{
        @"$class":windowType,@"NSWindowClass":append(objects,@"TemplateWindow"),
        @"NSWindowRect":append(objects,@"{{10, 20}, {120, 80}}"),
        @"NSWindowStyleMask":@1,@"NSWindowBacking":@2}];
    if(hasFlags)window[@"NSWTFlags"]=@(flags);
    id windowRef=append(objects,window);
    id connector=append(objects,@{@"$class":connectionType,@"NSSource":owner,
        @"NSDestination":windowRef,@"NSLabel":append(objects,@"window")});
    id top=append(objects,@{@"$class":arrayType,@"NS.objects":@[windowRef]});
    id connections=append(objects,@{@"$class":arrayType,@"NS.objects":@[connector]});
    id root=append(objects,@{@"$class":graphType,@"NSRoot":owner,
        @"NSTopLevelObjects":top,@"NSConnections":connections});
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{
        @"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":objects,
        @"$top":@{@"IB.objectdata":root}}
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    VERIFY(data); return data;
}
static NSArray *instantiate(TemplateOwner *owner,BOOL hasFlags,uint32_t flags) {
    NSArray *held=nil;
    @autoreleasepool {
        NSNib *nib=[[[NSNib alloc] initWithNibData:archive(hasFlags,flags) bundle:nil] autorelease];
        NSArray *top=nil;
        VERIFY([nib instantiateWithOwner:owner topLevelObjects:&top]);
        VERIFY(top.count==1 && top[0]==owner.window);
        VERIFY([owner.window isKindOfClass:TemplateWindow.class]);
        held=[top copy];
    }
    return held;
}
static void decodeFlags(void) {
    const struct { BOOL present; uint32_t flags; BOOL release; } cases[]={
        {NO,0,YES},{YES,0,YES},{YES,0x40000000U,NO},{YES,0x60780000U,NO}
    };
    for(NSUInteger i=0;i<sizeof(cases)/sizeof(cases[0]);++i) {
        NSUInteger before=destructions;
        TemplateOwner *owner=[[TemplateOwner alloc] init];
        NSArray *top=instantiate(owner,cases[i].present,cases[i].flags);
        VERIFY(destructions==before);
        @autoreleasepool {
            VERIFY(owner.window.isReleasedWhenClosed==cases[i].release);
            owner.window.releasedWhenClosed=!cases[i].release;
            VERIFY(owner.window.isReleasedWhenClosed==!cases[i].release);
            owner.window.releasedWhenClosed=cases[i].release;
            VERIFY(owner.window.isReleasedWhenClosed==cases[i].release);
        }
        [top release]; VERIFY(destructions==before);
        [owner release]; VERIFY(destructions==before+1);
    }
}
static void state(const char *phase,NSUInteger before) {
    if(diagnostic)fprintf(stderr,"window-template-lifetime:%s destructions=%lu\n",phase,
        (unsigned long)(destructions-before));
}
static void lifetime(void) {
    NSUInteger before=destructions;
    TemplateOwner *owner=[[TemplateOwner alloc] init];
    NSArray *top=instantiate(owner,YES,0x60780000U);
    VERIFY(destructions==before); state("after-decode-pool",before);
    // The original handler calls close. This fixture does so as well, without
    // adding a compensating retain or changing releasedWhenClosed at runtime.
    @autoreleasepool { [owner.window close]; }
    VERIFY(destructions==before); state("after-close-pool",before);
    [top release]; top=nil;
    state("after-release-top",before);
    // The baseline deallocates here, proving the lifetime imbalance without
    // deliberately dereferencing an already freed strong outlet.
    VERIFY(destructions==before);
    [owner release]; owner=nil;
    VERIFY(destructions==before+1); state("after-release-owner",before);
}
int main(int argc,char **argv) {
    diagnostic=getenv("MINE_TEST_DIAGNOSTIC")!=NULL;
    @autoreleasepool {
        if(argc==1 || strcmp(argv[1],"lifetime"))decodeFlags();
        lifetime();
        if(diagnostic)fprintf(stderr,"window-template-checks:%lu\n",(unsigned long)checks);
        puts("window-template-flags:present missing release bit runtime setter strong outlet top-level close lifetime");
    }
    return 0;
}
