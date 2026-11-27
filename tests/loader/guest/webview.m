/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <AppKit/NSGraphicsContext.h>
#import <AppKit/NSApplication.h>
#import <AppKit/NSWindow.h>
#import <AppKit/NSEvent.h>
#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#include <string.h>
#include <mine/ui_gpu_abi.h>

@interface NSGraphicsContext (ProbeDrawing)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels
                                width:(NSUInteger)width
                               height:(NSUInteger)height;
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width
                               height:(NSUInteger)height backingScale:(CGFloat)scale;
+ (instancetype)mineContextWithGPU:(uint64_t)gpu width:(NSUInteger)width
                            height:(NSUInteger)height backingScale:(CGFloat)scale;
@property(readonly) NSString *mineGPUFailure;
@end

static int verifyGPU(void){@autoreleasepool{
 WebView *view=[[WebView alloc]initWithFrame:NSMakeRect(0,0,64,40)];
 for(unsigned scale=1;scale<=2;scale++){@autoreleasepool{
  NSUInteger n=64*40*scale*scale;uint32_t *cpu=malloc(n*4),*gpu=malloc(n*4);for(NSUInteger i=0;i<n;i++)cpu[i]=0xff112233;
  [view.mainFrame loadHTMLString:@"<html><body style='margin:0;background:#905030'><div style='height:16px;background:#172d43'></div><div style='position:absolute;left:32px;top:16px;width:32px;height:24px;background:#406020'></div></body></html>" baseURL:nil];
  NSGraphicsContext *cpuContext=[NSGraphicsContext mineContextWithPixels:cpu width:64*scale height:40*scale backingScale:scale];
  [NSGraphicsContext setCurrentContext:cpuContext];[view drawRect:NSMakeRect(8,6,40,30)];
  uint64_t renderer=mine_ui_gpu_create(64*scale,40*scale,1);CHECK(renderer);CHECK(!mine_ui_gpu_begin(renderer,0xff112233));
  NSGraphicsContext *context=[NSGraphicsContext mineContextWithGPU:renderer width:64*scale height:40*scale backingScale:scale];
  [NSGraphicsContext setCurrentContext:context];[view drawRect:NSMakeRect(8,6,40,30)];CHECK(!context.mineGPUFailure);CHECK(!mine_ui_gpu_readback(renderer,gpu,n));
  unsigned bad=0;for(NSUInteger i=0;i<n;i++)if(cpu[i]!=gpu[i]){if(bad<4)fprintf(stderr,"pixel %lu CPU=%08x GPU=%08x\n",i,cpu[i],gpu[i]);bad++;}CHECK(!bad);
  struct mine_ui_gpu_stats a={},b={};CHECK(!mine_ui_gpu_get_stats(renderer,&a));[view drawRect:NSMakeRect(10,8,20,16)];CHECK(!mine_ui_gpu_get_stats(renderer,&b));CHECK(a.upload_bytes==b.upload_bytes);CHECK(!context.mineGPUFailure);
  [view.mainFrame loadHTMLString:@"<body style='margin:0;background:#3b719d'></body>" baseURL:nil];[view drawRect:view.bounds];CHECK(!mine_ui_gpu_readback(renderer,gpu,n));CHECK(gpu[n/2+32*scale]==0xff3b719d);CHECK(!context.mineGPUFailure);
  [NSGraphicsContext setCurrentContext:nil];free(gpu);CHECK(!mine_ui_gpu_destroy(renderer));
  printf("{\"scale\":%u,\"compared_pixels\":%lu,\"mismatches\":%u,\"unchanged_snapshot_upload_bytes\":0,\"new_document_visible\":true}\n",scale,n,bad);
 }}
 [view release];return 0;
}}

@interface NSEvent (InputProbe)
+ (NSEvent *)mineScrollAt:(NSPoint)p flags:(NSEventModifierFlags)flags time:(NSTimeInterval)t window:(NSInteger)w deltaX:(CGFloat)x deltaY:(CGFloat)y scrollFlags:(uint32_t)flags;
@end
@interface WKWebView (InputProbe)
- (void)insertText:(id)text;
- (void)selectAll:(id)sender;
@end
static void pump(double seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static id evaluate(WKWebView *view,NSString *script) {
    __block BOOL done=NO; __block id result=nil; __block NSError *failure=nil;
    [view evaluateJavaScript:script completionHandler:^(id value,NSError *error){result=[value retain];failure=[error retain];done=YES;}];
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:8];
    while(!done && deadline.timeIntervalSinceNow>0) pump(.005);
    CHECK(done && !failure);[failure release];return [result autorelease];
}
static id until(WKWebView *view,NSString *script,id wanted) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:3];id value=nil;
    do { value=evaluate(view,script);if([value isEqual:wanted]) break;pump(.01); }while(deadline.timeIntervalSinceNow>0);
    return value;
}
static void mouse(NSWindow *window,NSView *view,NSEventType type,CGFloat x,CGFloat y,NSInteger count) {
    [window sendEvent:[NSEvent mouseEventWithType:type location:[view convertPoint:NSMakePoint(x,y) toView:nil] modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:count pressure:1]];
}
static void click(NSWindow *window,NSView *view,CGFloat x,CGFloat y,NSInteger count) {
    mouse(window,view,NSEventTypeLeftMouseDown,x,y,count);mouse(window,view,NSEventTypeLeftMouseUp,x,y,count);
}
static void key(NSWindow *window,unsigned short code,NSString *text,NSEventModifierFlags flags) {
    for(int down=1;down>=0;down--) [NSApp sendEvent:[NSEvent keyEventWithType:down?NSEventTypeKeyDown:NSEventTypeKeyUp location:NSZeroPoint modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:code]];
}
static int verifyInput(BOOL legacy){@autoreleasepool{
    [NSApplication sharedApplication];
    NSWindow *window=[[NSWindow alloc]initWithContentRect:NSMakeRect(80,100,500,360) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];window.releasedWhenClosed=NO;
    NSView *container=[[NSView alloc]initWithFrame:NSMakeRect(31,27,410,280)];[window.contentView addSubview:container];
    NSView *view=legacy?(NSView *)[[WebView alloc]initWithFrame:NSMakeRect(19,15,320,240)]:(NSView *)[[WKWebView alloc]initWithFrame:NSMakeRect(19,15,320,240)];
    NSString *html=@"<body style='margin:0'><button id=b style='position:absolute;left:20px;top:20px;width:100px;height:30px' onclick='++clicked'>button</button><input id=t style='position:absolute;left:20px;top:65px;width:240px;height:28px'><div id=s style='position:absolute;left:20px;top:120px;width:260px;height:100px;overflow:auto'><div style='height:900px;background:linear-gradient(red,blue)'>scroll</div></div><script>window.clicked=0;window.keys=[];window.wheels=[];document.addEventListener('wheel',e=>wheels.push([e.deltaX,e.deltaY,e.deltaMode]));window.downs=[];window.doubles=0;window.instance=Math.random();document.addEventListener('keydown',e=>{keys.push([e.key,e.shiftKey,e.ctrlKey,e.metaKey]);if(e.key==='x')e.preventDefault()});document.addEventListener('mousedown',e=>downs.push([e.clientX,e.clientY,e.detail,e.buttons]));document.addEventListener('dblclick',e=>++doubles);</script>";
    if(legacy) [[(WebView *)view mainFrame]loadHTMLString:html baseURL:nil];else[(WKWebView *)view loadHTMLString:html baseURL:nil];
    [container addSubview:view];
    WKWebView *web=legacy?(WKWebView *)view.subviews.firstObject:(WKWebView *)view;
    [window makeKeyAndOrderFront:nil];CHECK([[until(web,@"typeof clicked",@"number") description]isEqualToString:@"number"]);
    id instance=[evaluate(web,@"instance")retain];
    NSEvent *crossing=[NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:[web convertPoint:NSMakePoint(60,35)toView:nil]
        modifierFlags:0 timestamp:1 windowNumber:window.windowNumber context:nil eventNumber:1 trackingNumber:1 userData:NULL];
    [web mouseEntered:crossing];
    [web mouseExited:[NSEvent enterExitEventWithType:NSEventTypeMouseExited location:crossing.locationInWindow
        modifierFlags:0 timestamp:1 windowNumber:window.windowNumber context:nil eventNumber:2 trackingNumber:1 userData:NULL]];
    click(window,web,60,35,1);CHECK([until(web,@"clicked",@1)integerValue]==1);
    click(window,web,70,78,1);
    for(int pressed=1;pressed>=0;pressed--) [window sendEvent:[NSEvent keyEventWithType:NSEventTypeFlagsChanged
        location:NSZeroPoint modifierFlags:pressed?NSEventModifierFlagShift:0 timestamp:1 windowNumber:window.windowNumber
        context:nil characters:nil charactersIgnoringModifiers:nil isARepeat:NO keyCode:56]];
    key(window,0,@"a",0);key(window,11,@"b",0);key(window,7,@"x",0);key(window,8,@"c",0);
    id typed=until(web,@"t.value",@"abc");CHECK([typed isEqual:@"abc"]);
    key(window,123,@"\uf702",NSEventModifierFlagShift);CHECK([until(web,@"[t.selectionStart,t.selectionEnd]",(@[@2,@3]))isEqual:(@[@2,@3])]);
    [web insertText:@"中😀"];CHECK([until(web,@"t.value",@"ab中😀")isEqual:@"ab中😀"]);
    key(window,51,@"\x7f",0);CHECK([until(web,@"t.value",@"ab中")isEqual:@"ab中"]);
    key(window,0,@"a",NSEventModifierFlagCommand);[web insertText:@"replacement"];CHECK([until(web,@"t.value",@"replacement")isEqual:@"replacement"]);
    [window sendEvent:[NSEvent mineScrollAt:[web convertPoint:NSMakePoint(100,165)toView:nil]flags:0 time:NSProcessInfo.processInfo.systemUptime window:window.windowNumber deltaX:0 deltaY:-80 scrollFlags:2]];
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:2];NSInteger scroll=0;do{scroll=[evaluate(web,@"s.scrollTop")integerValue];if(scroll>=60)break;pump(.01);}while(deadline.timeIntervalSinceNow>0);CHECK(scroll>=60);CHECK([evaluate(web,@"wheels[0][1]")integerValue]==80);
    click(window,web,60,35,1);click(window,web,60,35,2);CHECK([until(web,@"doubles",@1)integerValue]==1);CHECK([evaluate(web,@"downs.length")integerValue]==4);
    NSArray *points=evaluate(web,@"downs");CHECK([points[0][0]integerValue]==60 && [points[0][1]integerValue]==35 && [points[3][2]integerValue]==2);
    CHECK([evaluate(web,@"instance")isEqual:instance]);
    NSDictionary *report=@{@"legacy":@(legacy),@"backing_scale":@(window.backingScaleFactor),@"typed":typed,@"selection":@[@2,@3],@"committed_text":@"ab中😀",@"backspace":@"ab中",@"command_a_replace":@"replacement",@"scroll_top":@(scroll),@"wheels":evaluate(web,@"wheels"),@"viewport":evaluate(web,@"[innerWidth,innerHeight,devicePixelRatio]"),@"double_clicks":@1,@"mouse_downs":points,@"document_instance_preserved":@YES,@"keys":evaluate(web,@"keys"),@"passed":@YES};
    NSData *json=[NSJSONSerialization dataWithJSONObject:report options:0 error:NULL];fwrite(json.bytes,1,json.length,stdout);puts("");
    [instance release];[window close];[view release];[container release];[window release];return 0;
}}


int main(int argc, char **argv) {
    if(argc==2 && !strcmp(argv[1],"--input")) return verifyInput(NO);
    if(argc==2 && !strcmp(argv[1],"--legacy-input")) return verifyInput(YES);
    BOOL gpuMode=argc==2 && !strcmp(argv[1],"--gpu");
    @autoreleasepool {
        WebView *view = [[WebView alloc] initWithFrame:NSMakeRect(0, 0, 48, 32)];
        WebFrame *frame = [view.mainFrame retain];
        CHECK(frame && frame == view.mainFrame);
        [frame loadHTMLString:@"<body style='background:#172d43'></body>" baseURL:nil];
        CHECK(view.needsDisplay);
        if (argc == 2 && !gpuMode) {
            uint32_t *pixels = calloc(48 * 32, sizeof(*pixels));
            NSGraphicsContext *ctx = [NSGraphicsContext mineContextWithPixels:pixels
                                                                        width:48
                                                                       height:32];
            [NSGraphicsContext setCurrentContext:ctx];
            [view drawRect:view.bounds];
            CHECK(pixels[16 * 48 + 24] == 0xff172d43);
            NSString *path = [NSString stringWithUTF8String:argv[1]];
            [frame loadHTMLString:@"<link rel='stylesheet' href='style.css'>"
                          baseURL:[NSURL fileURLWithPath:path isDirectory:YES]];
            [view drawRect:NSMakeRect(8, 8, 24, 12)];
            CHECK(pixels[16 * 48 + 24] == 0xff905030 && pixels[0] == 0xff172d43);
            [NSGraphicsContext setCurrentContext:nil];
        }
        [view release];
        [frame loadHTMLString:@"" baseURL:nil];
        [frame release];
    }
    if(gpuMode) CHECK(!verifyGPU());
    puts("webview:frame ownership document replacement");
    return 0;
}
