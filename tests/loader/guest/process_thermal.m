/* SPDX-License-Identifier: MIT -- public thermal property/notification consumer. */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
static int checks,failed;
#define CHECK(x) do { checks++; if(!(x)){failed++;fprintf(stderr,"thermal line %d: %s\n",__LINE__,#x);} } while(0)
@interface ThermalObserver : NSObject {
@public NSUInteger count; NSProcessInfoThermalState state; NSProcessInfo *expected;
}
- (void)changed:(NSNotification *)notification;
@end
@implementation ThermalObserver
- (void)changed:(NSNotification *)notification {
    CHECK(notification.object==expected);
    CHECK(notification.userInfo==nil);
    count++;
    state=expected.thermalState;
}
@end
static void writeValue(NSString *root,NSString *name,NSString *value) {
    CHECK([value writeToFile:[root stringByAppendingPathComponent:name]
                 atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
}
static void pump(NSTimeInterval seconds) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
static void waitChange(ThermalObserver *observer,NSUInteger wanted,NSProcessInfoThermalState state) {
    NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:2.5];
    while(observer->count<wanted && limit.timeIntervalSinceNow>0)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode
                          beforeDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
    CHECK(observer->count==wanted);
    CHECK(observer->state==state);
}
int main(void) {
    __weak NSProcessInfo *weak;
    @autoreleasepool {
    const char *path=getenv("MINE_THERMAL_SYSFS_ROOT");
    CHECK(path && *path);
    if(!path)return 1;
    NSString *root=[NSString stringWithUTF8String:path];
    NSString *zone=[root stringByAppendingPathComponent:@"thermal_zone0"];
    CHECK([NSFileManager.defaultManager createDirectoryAtPath:zone
          withIntermediateDirectories:YES attributes:nil error:NULL]);
    writeValue(zone,@"mode",@"enabled\n");
    writeValue(zone,@"temp",@"30000\n");
    writeValue(zone,@"trip_point_0_temp",@"50000\n");
    writeValue(zone,@"trip_point_0_type",@"active0\n");
    writeValue(zone,@"trip_point_1_temp",@"75000\n");
    writeValue(zone,@"trip_point_1_type",@"passive\n");
    writeValue(zone,@"trip_point_2_temp",@"95000\n");
    writeValue(zone,@"trip_point_2_type",@"critical\n");
    NSProcessInfo *info=[NSProcessInfo new];
    weak=info;
    CHECK(info.thermalState==NSProcessInfoThermalStateNominal);
    ThermalObserver *observer=[ThermalObserver new];observer->expected=info;
    [NSNotificationCenter.defaultCenter addObserver:observer selector:@selector(changed:)
        name:NSProcessInfoThermalStateDidChangeNotification object:info];
    writeValue(zone,@"temp",@"60000\n");
    CHECK(info.thermalState==NSProcessInfoThermalStateFair);
    waitChange(observer,1,NSProcessInfoThermalStateFair);
    writeValue(zone,@"temp",@"80000\n");
    waitChange(observer,2,NSProcessInfoThermalStateSerious);
    writeValue(zone,@"temp",@"100000\n");
    waitChange(observer,3,NSProcessInfoThermalStateCritical);
    writeValue(zone,@"temp",@"not-a-temperature\n");
    pump(1.15);
    CHECK(info.thermalState==NSProcessInfoThermalStateCritical);
    CHECK(observer->count==3);
    writeValue(zone,@"temp",@"30000\n");
    waitChange(observer,4,NSProcessInfoThermalStateNominal);
    pump(1.15);
    CHECK(observer->count==4);
    [NSNotificationCenter.defaultCenter removeObserver:observer];
    [observer release];
    [info release];
    // Weak loads in timer callbacks are autoreleased. Drain their pool before
    // observing the final lifetime, independently of the RunLoop timer itself.
    }
    @autoreleasepool {
    CHECK(weak==nil);
    printf("thermal public property/notifications: checks=%d failed=%d\n",checks,failed);
    return failed?1:0;
    }
}
