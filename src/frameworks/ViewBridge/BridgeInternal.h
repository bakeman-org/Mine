/* SPDX-License-Identifier: MIT -- own Mine-to-Mine view session protocol, not Apple's private XPC wire. */
#import <ViewBridge/ViewBridge.h>
#import <Foundation/NSProxy.h>
#import <mine/xpc_services.h>
#import <objc/runtime.h>
#include <stdint.h>
@protocol MineVBSession<NSObject>
- (void)snapshot:(void(^)(NSDictionary*,NSError*))reply;
- (void)resizeWidth:(double)width height:(double)height scale:(double)scale reply:(void(^)(NSDictionary*,NSError*))reply;
- (void)pointer:(uint32_t)type x:(double)x y:(double)y modifiers:(uint64_t)flags reply:(void(^)(NSDictionary*,NSError*))reply;
- (void)visible:(BOOL)visible reply:(void(^)(NSError*))reply;
- (void)close:(void(^)(void))reply;
@end
@protocol MineVBHost<NSObject>
- (void)requestWidth:(double)width height:(double)height identifier:(NSString*)identifier reply:(void(^)(BOOL,NSError*))reply;
@end
@protocol MineVBBroker<NSObject>
- (void)open:(NSString*)className identifier:(NSString*)identifier width:(double)width height:(double)height scale:(double)scale reply:(void(^)(NSDictionary*,id<MineVBSession>,id,NSError*))reply;
@end
@interface NSXPCConnection(MineVBGeneration)
- (uint64_t)mineCurrentGeneration;
@end
@interface NSView(MineVBExistingPainter)
- (void)mineDrawTreeInContext:(NSGraphicsContext*)context;
@end
@interface NSGraphicsContext(MineVBExistingBitmap)
+ (instancetype)mineContextWithPixels:(uint32_t*)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
@interface NSImage(MineVBExistingImage)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t*)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
#include <dispatch/dispatch.h>
NSError*vbError(NSInteger code,NSString*reason);
void vbRaise(NSString*reason);
void vbMain(void(^)(void));
void vbRequireMain(void);
NSXPCInterface*vbSessionInterface(void);
NSXPCInterface*vbHostInterface(void);
NSXPCInterface*vbBrokerInterface(NSXPCInterface*custom);
