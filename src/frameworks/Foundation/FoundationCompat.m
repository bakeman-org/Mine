/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>

@implementation NSPort
+ (instancetype)port
{
    return [[[self alloc] init] autorelease];
}
@end

@implementation NSMachPort
@end

@implementation NSScriptSuiteRegistry
+ (NSScriptSuiteRegistry *)sharedScriptSuiteRegistry
{
    static NSScriptSuiteRegistry *registry;
    if (!registry) registry = [self new];
    return registry;
}
@end

NSZone *NSZoneFromPointer(id pointer)
{
    (void)pointer;
    return NULL;
}
