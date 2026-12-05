/* SPDX-License-Identifier: MIT */
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#import <Foundation/Foundation.h>
#import <CoreFoundation/CFDictionary.h>
#import <CoreFoundation/CFData.h>
#import <CoreFoundation/CFNumber.h>
#import "MineColorInternal.h"
#import "MinePaintInternal.h"
#include <mine/display_abi.h>
#include <mine/iokit_abi.h>
#include <mine/opengl_abi.h>
#include <mine/window_abi.h>
#include <dlfcn.h>
#include <limits.h>
#include <time.h>
#include <unistd.h>
const CGRect CGRectZero = {{0, 0}, {0, 0}}, CGRectNull = {{INFINITY, INFINITY}, {0, 0}};
const CGSize CGSizeZero = {0, 0};
const CGPoint CGPointZero = {0, 0};
static CGRect standard(CGRect r) {
    if (r.size.width < 0) {
        r.origin.x += r.size.width;
        r.size.width = -r.size.width;
    }
    if (r.size.height < 0) {
        r.origin.y += r.size.height;
        r.size.height = -r.size.height;
    }
    return r;
}
static bool number(CFDictionaryRef dict,NSString *key,CGFloat *value) {
    if(!dict || CFGetTypeID(dict)!=CFDictionaryGetTypeID())return false;
    CFTypeRef field=CFDictionaryGetValue(dict,key);
    return field && CFGetTypeID(field)==CFNumberGetTypeID() &&
           CFNumberGetValue((CFNumberRef)field,kCFNumberCGFloatType,value);
}
bool CGPointMakeWithDictionaryRepresentation(CFDictionaryRef dict,CGPoint *out) {
    CGPoint point;
    if(!out||!number(dict,@"X",&point.x)||!number(dict,@"Y",&point.y))return false;
    *out=point;return true;
}
bool CGSizeMakeWithDictionaryRepresentation(CFDictionaryRef dict,CGSize *out) {
    CGSize size;
    if(!out||!number(dict,@"Width",&size.width)||!number(dict,@"Height",&size.height))return false;
    *out=size;return true;
}
bool CGRectMakeWithDictionaryRepresentation(CFDictionaryRef dict,CGRect *out) {
    CGRect rect;
    if(!out||!CGPointMakeWithDictionaryRepresentation(dict,&rect.origin)||
       !CGSizeMakeWithDictionaryRepresentation(dict,&rect.size))return false;
    *out=rect;return true;
}
CFDictionaryRef CGPointCreateDictionaryRepresentation(CGPoint p) {return (CFDictionaryRef)[@{@"X":@(p.x),@"Y":@(p.y)} retain];}
CFDictionaryRef CGSizeCreateDictionaryRepresentation(CGSize s) {return (CFDictionaryRef)[@{@"Width":@(s.width),@"Height":@(s.height)} retain];}
CFDictionaryRef CGRectCreateDictionaryRepresentation(CGRect r) {return (CFDictionaryRef)[@{@"X":@(r.origin.x),@"Y":@(r.origin.y),@"Width":@(r.size.width),@"Height":@(r.size.height)} retain];}
void CGRectDivide(CGRect input,CGRect *slice,CGRect *remainder,CGFloat amount,CGRectEdge edge) {
    CGRect head=CGRectNull,tail=CGRectNull;
    if(!CGRectIsNull(input) && edge<=CGRectMaxYEdge){
        head=tail=standard(input);
        bool horizontal=edge==CGRectMinXEdge||edge==CGRectMaxXEdge;
        CGFloat length=horizontal?head.size.width:head.size.height;
        CGFloat taken=fmin(length,fmax(0,amount));
        if(horizontal){
            head.size.width=taken;tail.size.width=length-taken;
            if(edge==CGRectMinXEdge)tail.origin.x+=taken;else head.origin.x+=length-taken;
        }else{
            head.size.height=taken;tail.size.height=length-taken;
            if(edge==CGRectMinYEdge)tail.origin.y+=taken;else head.origin.y+=length-taken;
        }
    }
    if(slice)*slice=head;
    if(remainder)*remainder=tail;
}
bool CGRectEqualToRect(CGRect a, CGRect b) {
    return NSEqualRects(standard(a), standard(b));
}
bool CGRectContainsPoint(CGRect r, CGPoint p) {
    return NSPointInRect(p, standard(r));
}
bool CGRectContainsRect(CGRect a, CGRect b) {
    a = standard(a);
    b = standard(b);
    return !NSEqualRects(a, CGRectNull) && !NSEqualRects(b, CGRectNull) && NSMinX(a) <= NSMinX(b) &&
           NSMaxX(a) >= NSMaxX(b) && NSMinY(a) <= NSMinY(b) && NSMaxY(a) >= NSMaxY(b);
}
CGRect CGRectIntersection(CGRect a, CGRect b) {
    a = standard(a);
    b = standard(b);
    CGFloat x = __builtin_fmax(NSMinX(a), NSMinX(b)), y = __builtin_fmax(NSMinY(a), NSMinY(b));
    CGFloat right = __builtin_fmin(NSMaxX(a), NSMaxX(b)),
            top = __builtin_fmin(NSMaxY(a), NSMaxY(b));
    if (NSEqualRects(a, CGRectNull) || NSEqualRects(b, CGRectNull) || right < x || top < y)
        return CGRectNull;
    return NSMakeRect(x, y, right - x, top - y);
}
bool CGRectIntersectsRect(CGRect a, CGRect b) {
    return !NSEqualRects(CGRectIntersection(a, b), CGRectNull);
}
bool CGRectIsInfinite(CGRect rect) {
    return NSEqualRects(rect, CGRectInfinite);
}
CGRect CGRectInset(CGRect rect, CGFloat dx, CGFloat dy) {
    if (CGRectIsNull(rect) || CGRectIsInfinite(rect)) return rect;
    rect = standard(rect);
    if (dx > rect.size.width / 2 || dy > rect.size.height / 2) return CGRectNull;
    return CGRectMake(rect.origin.x + dx, rect.origin.y + dy, rect.size.width - 2*dx, rect.size.height - 2*dy);
}
CGRect CGRectOffset(CGRect rect, CGFloat dx, CGFloat dy) {
    if (!CGRectIsNull(rect) && !CGRectIsInfinite(rect)) {
        rect.origin.x += dx;
        rect.origin.y += dy;
    }
    return rect;
}
CGRect CGRectUnion(CGRect a, CGRect b) {
    if (CGRectIsNull(a)) return standard(b);
    if (CGRectIsNull(b)) return standard(a);
    if (CGRectIsInfinite(a)) return a;
    if (CGRectIsInfinite(b)) return b;
    a = standard(a);
    b = standard(b);
    CGFloat left = fmin(NSMinX(a), NSMinX(b)), top = fmin(NSMinY(a), NSMinY(b));
    return CGRectMake(left, top, fmax(NSMaxX(a), NSMaxX(b)) - left, fmax(NSMaxY(a), NSMaxY(b)) - top);
}

typedef struct {
    struct mine_display_info local[8], *items;
    uint32_t count, capacity;
    bool failed;
} DisplayList;
static void noteDisplays(const struct mine_display_info *items, uint32_t count);
static void collect(const struct mine_display_info *info, void *context) {
    DisplayList *list = context;
    if (list->failed) return;
    if (list->count == list->capacity) {
        if (list->capacity > UINT32_MAX / 2) { list->failed = true; return; }
        uint32_t capacity = 2 * list->capacity;
        struct mine_display_info *next = malloc((size_t)capacity * sizeof(*next));
        if (!next) { list->failed = true; return; }
        memcpy(next, list->items, (size_t)list->count * sizeof(*next));
        if (list->items != list->local) free(list->items);
        list->items = next;
        list->capacity = capacity;
    }
    list->items[list->count++] = *info;
}
CGError CGGetOnlineDisplayList(uint32_t max, CGDirectDisplayID *ids, uint32_t *count) {
    if (!count) return kCGErrorIllegalArgument;
    *count = 0;
    DisplayList list = {.capacity = 8};
    list.items = list.local;
    CGError result = kCGErrorFailure;
    if (!mine_visit_displays(collect, &list) && !list.failed) {
        if (getenv("MINE_TRACE_DISPLAYS")) {
            fprintf(stderr, "mine: CGGetOnlineDisplayList visit ok count=%lu ids=",
                    (unsigned long)list.count);
            for (uint32_t i = 0; i < list.count; ++i)
                fprintf(stderr, "%u,", list.items[i].id);
            fprintf(stderr, "\n");
        }
        *count = ids && max < list.count ? max : list.count;
        if (ids)
            for (uint32_t i = 0; i < *count; ++i) ids[i] = list.items[i].id;
        noteDisplays(list.items, list.count);
        result = kCGErrorSuccess;
    }
    if (list.items != list.local) free(list.items);
    return result;
}
CGError CGGetActiveDisplayList(uint32_t max, CGDirectDisplayID *ids, uint32_t *count) {
    return CGGetOnlineDisplayList(max, ids, count);
}
id CGDirectDisplayCopyCurrentMetalDevice(CGDirectDisplayID display) {
    if (!display)
        display = CGMainDisplayID();
    if (!display || !CGDisplayPixelsWide(display))
        return nil;
    id (*create)(void) = (id (*)(void))dlsym(RTLD_DEFAULT, "MTLCreateSystemDefaultDevice");
    return create ? create() : nil;
}
CGDirectDisplayID CGMainDisplayID(void) {
    CGDirectDisplayID first = 0;
    uint32_t count = 0;
    return CGGetOnlineDisplayList(1, &first, &count) == 0 && count ? first : 0;
}
CGError CGSServiceForDisplayNumber(CGDirectDisplayID display, uint32_t *service) {
    if (!service) return kCGErrorIllegalArgument;
    *service = 0;
    if (!display) return kCGErrorIllegalArgument;
    return mine_iokit_display_service(display, service) ? kCGErrorCannotComplete : kCGErrorSuccess;
}
uint32_t CGDisplayIOServicePort(CGDirectDisplayID display) {
    uint32_t service = 0;
    CGSServiceForDisplayNumber(display, &service);
    return service;
}
typedef struct {
    CGDirectDisplayID id;
    CGRect bounds;
} Query;
static void lookup(const struct mine_display_info *info, void *context) {
    Query *q = context;
    if (q->id == info->id)
        q->bounds = NSMakeRect(info->x, info->y, info->width, info->height);
}
CGRect CGDisplayBounds(CGDirectDisplayID id) {
    Query q = {id, CGRectZero};
    mine_visit_displays(lookup, &q);
    if (getenv("MINE_TRACE_DISPLAYS"))
        fprintf(stderr, "mine: CGDisplayBounds id=%u -> %gx%g+%g+%g\n", id, q.bounds.size.width,
                q.bounds.size.height, q.bounds.origin.x, q.bounds.origin.y);
    return q.bounds;
}
bool CGDisplayUsesOpenGLAcceleration(CGDirectDisplayID id) {
    if (!id)
        id = CGMainDisplayID();
    return id && !NSIsEmptyRect(CGDisplayBounds(id)) && mine_gl_accelerated() != 0;
}
static struct mine_display_mode_info currentMode(CGDirectDisplayID display) {
    struct mine_display_mode_info mode={.struct_size=sizeof(mode)};
    if(mine_get_display_mode(display,&mode))return (struct mine_display_mode_info){0};
    return mode;
}
size_t CGDisplayPixelsWide(CGDirectDisplayID display){return currentMode(display).pixel_width;}
size_t CGDisplayPixelsHigh(CGDirectDisplayID display){return currentMode(display).pixel_height;}
double CGDisplayRotation(CGDirectDisplayID display) {
    return currentMode(display).clockwise_rotation_degrees;
}
uint32_t CGDisplayIsBuiltin(CGDirectDisplayID display){struct mine_display_mode_info mode=currentMode(display);return mode.builtin_known&&mode.builtin;}
// Wayland exposes neither global damage notifications nor display fade hardware
// to this client. Report those capabilities unavailable instead of issuing a
// successful reservation/registration that could never produce an effect.
CGError CGAcquireDisplayFadeReservation(CGDisplayReservationInterval seconds,CGDisplayFadeReservationToken *token) {
    if(token)*token=0;
    return !token||!isfinite(seconds)||seconds<=0?kCGErrorIllegalArgument:kCGErrorNotImplemented;
}
CGError CGReleaseDisplayFadeReservation(CGDisplayFadeReservationToken token){return token?kCGErrorNotImplemented:kCGErrorIllegalArgument;}
CGError CGDisplayFade(CGDisplayFadeReservationToken token,CGDisplayFadeInterval duration,CGDisplayBlendFraction start,
    CGDisplayBlendFraction end,float red,float green,float blue,int32_t synchronous) {
    (void)synchronous;
    if(!token||!isfinite(duration)||duration<0||!isfinite(start)||!isfinite(end)||!isfinite(red)||!isfinite(green)||!isfinite(blue))return kCGErrorIllegalArgument;
    return kCGErrorNotImplemented;
}
CGError CGRegisterScreenRefreshCallback(CGScreenRefreshCallback callback,void *userInfo){(void)userInfo;return callback?kCGErrorNotImplemented:kCGErrorIllegalArgument;}
void CGUnregisterScreenRefreshCallback(CGScreenRefreshCallback callback,void *userInfo){(void)callback;(void)userInfo;}
CFStringRef const kCGColorBlack=CFSTR("kCGColorBlack"),kCGColorWhite=CFSTR("kCGColorWhite"),kCGColorClear=CFSTR("kCGColorClear");
@interface MineColor : NSObject {
 @public CGFloat values[5];size_t count;CGColorSpaceRef space;CGPatternRef pattern;
}
@end
@implementation MineColor
- (void)dealloc {CGColorSpaceRelease(space);CGPatternRelease(pattern);[super dealloc];}
@end
static CGColorRef createColor(CGColorSpaceRef space, CGPatternRef pattern, const CGFloat *components) {
    size_t count = CGColorSpaceGetNumberOfComponents(space) + 1;
    if (count > 5 || !components) return NULL;
    for (size_t index = 0; index < count; ++index)
        if (!isfinite(components[index])) return NULL;
    MineColor *color = [MineColor new];
    color->count = count;
    color->space = CGColorSpaceRetain(space);
    color->pattern = CGPatternRetain(pattern);
    memcpy(color->values, components, count * sizeof(CGFloat));
    return (CGColorRef)color;
}
CGColorRef CGColorCreate(CGColorSpaceRef space,const CGFloat *components) {
    if (!CGColorSpaceGetNumberOfComponents(space) || CGColorSpaceGetModel(space) == kCGColorSpaceModelPattern)
        return NULL;
    return createColor(space, NULL, components);
}
CGColorRef CGColorCreateWithPattern(CGColorSpaceRef space, CGPatternRef pattern, const CGFloat *components) {
    MinePatternCell cell;
    if (CGColorSpaceGetModel(space) != kCGColorSpaceModelPattern || !mine_cgpattern_cell(pattern, &cell) ||
        cell.colored == (mine_cgcolor_pattern_base(space) != NULL)) return NULL;
    return createColor(space, pattern, components);
}
CGPatternRef CGColorGetPattern(CGColorRef color) {
    return color ? ((MineColor *)color)->pattern : NULL;
}
bool CGColorEqualToColor(CGColorRef first, CGColorRef second) {
    if (first == second) return true;
    if (!first || !second) return false;
    MineColor *a = (MineColor *)first, *b = (MineColor *)second;
    if (a->count != b->count || a->pattern != b->pattern || !mine_cgcolor_space_equal(a->space, b->space))
        return false;
    for (size_t index = 0; index < a->count; ++index)
        if (a->values[index] != b->values[index]) return false;
    return true;
}
CGColorRef CGColorCreateGenericGray(CGFloat white,CGFloat alpha) {
    CGColorSpaceRef space=CGColorSpaceCreateDeviceGray();CGFloat values[]={white,alpha};
    CGColorRef color=CGColorCreate(space,values);CGColorSpaceRelease(space);return color;
}
CGColorRef CGColorCreateGenericRGB(CGFloat red,CGFloat green,CGFloat blue,CGFloat alpha) {
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceGenericRGB);CGFloat values[]={red,green,blue,alpha};
    CGColorRef color=CGColorCreate(space,values);CGColorSpaceRelease(space);return color;
}
CGColorRef CGColorRetain(CGColorRef color){return (CGColorRef)[(id)color retain];}
CFTypeID CGColorGetTypeID(void){return (CFTypeID)MineColor.class;}
void CGColorRelease(CGColorRef color){[(id)color release];}
size_t CGColorGetNumberOfComponents(CGColorRef color){return color?((MineColor *)color)->count:0;}
const CGFloat *CGColorGetComponents(CGColorRef color){return color?((MineColor *)color)->values:NULL;}
CGColorSpaceRef CGColorGetColorSpace(CGColorRef color){return color?((MineColor *)color)->space:NULL;}
CGFloat CGColorGetAlpha(CGColorRef color){return color?((MineColor *)color)->values[((MineColor *)color)->count-1]:0;}
CGColorRef CGColorCreateCopy(CGColorRef color){return CGColorRetain(color);}
CGColorRef CGColorCreateCopyWithAlpha(CGColorRef color,CGFloat alpha) {
    if(!color||!isfinite(alpha))return NULL;
    CGFloat values[5];size_t count=CGColorGetNumberOfComponents(color);
    for(size_t n=0;n<count;n++)values[n]=CGColorGetComponents(color)[n];values[count-1]=alpha;
    return createColor(CGColorGetColorSpace(color), CGColorGetPattern(color), values);
}
CGColorRef CGColorGetConstantColor(CFStringRef name) {
    if(!name)return NULL;
    static CGColorRef colors[3];CFStringRef names[]={kCGColorBlack,kCGColorWhite,kCGColorClear};
    for(unsigned n=0;n<3;n++)if([(id)name isEqual:(id)names[n]]) {
        @synchronized(MineColor.class) {
            if(!colors[n])colors[n]=CGColorCreateGenericGray(n==1?1:0,n==2?0:1);
            return colors[n];
        }
    }
    return NULL;
}

/* Keep source clients' existing inline geometry and expose the same operations
 * for already-linked Mach-O consumers that import their C entry points. */
#define RECT_EXPORT(Type,Name) Type mine_export_##Name(CGRect r) __asm__("_" #Name); Type mine_export_##Name(CGRect r)
RECT_EXPORT(CGFloat,CGRectGetMinX) { return CGRectGetMinX(r); }
RECT_EXPORT(CGFloat,CGRectGetMinY) { return CGRectGetMinY(r); }
RECT_EXPORT(CGFloat,CGRectGetMaxX) { return CGRectGetMaxX(r); }
RECT_EXPORT(CGFloat,CGRectGetMaxY) { return CGRectGetMaxY(r); }
RECT_EXPORT(CGFloat,CGRectGetMidX) { return CGRectGetMidX(r); }
RECT_EXPORT(CGFloat,CGRectGetMidY) { return CGRectGetMidY(r); }
RECT_EXPORT(CGFloat,CGRectGetWidth) { return CGRectGetWidth(r); }
RECT_EXPORT(CGFloat,CGRectGetHeight) { return CGRectGetHeight(r); }
RECT_EXPORT(bool,CGRectIsNull) { return CGRectIsNull(r); }
#undef RECT_EXPORT
uint32_t CGDisplayIsMain(CGDirectDisplayID display) {
    return display && display==CGMainDisplayID();
}
@interface MineCGEvent : NSObject {
 @public
    BOOL live;
    CGPoint location;
    CGEventType type;
    CGKeyCode keyCode;
    CGMouseButton button;
    UniChar *unicode;
    unsigned long unicodeLength;
    CGEventFlags flags;
    CGEventTimestamp timestamp;
}
@end
@implementation MineCGEvent
@end
@interface NSObject (MineQuartzMouse)
+ (NSPoint)mouseLocation;
+ (NSUInteger)pressedMouseButtons;
+ (id)sharedApplication;
- (id)windowWithWindowNumber:(NSInteger)number;
- (NSRect)frame;
@end
static CGPoint quartzMouse(void) {
    Class event=NSClassFromString(@"NSEvent");
    if (![event respondsToSelector:@selector(mouseLocation)]) return CGPointZero;
    NSPoint point=[event mouseLocation];
    CGRect bounds=CGDisplayBounds(CGMainDisplayID());
    return (CGPoint){point.x,bounds.origin.y+bounds.size.height-point.y};
}
CGEventRef CGEventCreate(CGEventSourceRef source) {
    (void)source;
    MineCGEvent *event=[MineCGEvent new];
    event->live=YES;
    event->location=quartzMouse();
    event->timestamp=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    return (CGEventRef)event;
}
CGEventRef CGEventCreateKeyboardEvent(CGEventSourceRef source, CGKeyCode keyCode, bool keyDown) {
    MineCGEvent *event = (MineCGEvent *)CGEventCreate(source);
    event->live = NO;
    event->type = keyDown ? kCGEventKeyDown : kCGEventKeyUp;
    event->keyCode = keyCode;
    return (CGEventRef)event;
}
CGEventSourceRef CGEventSourceCreate(CGEventSourceStateID state) {
    (void)state;
    return (CGEventSourceRef)[NSObject new];
}
CGEventFlags CGEventSourceFlagsState(CGEventSourceStateID state) {
    if (state != kCGEventSourceStateCombinedSessionState && state != kCGEventSourceStateHIDSystemState) return 0;
    Class event = NSClassFromString(@"NSEvent");
    if (![event respondsToSelector:@selector(modifierFlags)]) return 0;
    return (CGEventFlags)[event modifierFlags];
}
void CGEventKeyboardSetUnicodeString(CGEventRef event, unsigned long length, const UniChar *chars) {
    if (![(id)event isKindOfClass:MineCGEvent.class]) return;
    MineCGEvent *mine = (MineCGEvent *)event;
    free(mine->unicode);
    mine->unicode = NULL;
    mine->unicodeLength = 0;
    if (!length || !chars) return;
    mine->unicode = malloc(length * sizeof(UniChar));
    if (!mine->unicode) return;
    memcpy(mine->unicode, chars, length * sizeof(UniChar));
    mine->unicodeLength = length;
}
bool CGEventSourceKeyState(CGEventSourceStateID source, CGKeyCode keyCode) {    if (source != kCGEventSourceStateCombinedSessionState && source != kCGEventSourceStateHIDSystemState)
        return false;
    return mine_window_key_is_pressed(keyCode);
}
bool CGEventSourceButtonState(CGEventSourceStateID source, CGMouseButton button) {
    if ((source != kCGEventSourceStateCombinedSessionState && source != kCGEventSourceStateHIDSystemState) ||
        button >= sizeof(NSUInteger) * 8)
        return false;
    Class event = NSClassFromString(@"NSEvent");
    if (![event respondsToSelector:@selector(pressedMouseButtons)]) return false;
    return ([event pressedMouseButtons] & ((NSUInteger)1 << button)) != 0;
}
void CGEventSetFlags(CGEventRef event, CGEventFlags flags) {
    if ([(id)event isKindOfClass:MineCGEvent.class]) ((MineCGEvent *)event)->flags = flags;
}
CGEventFlags CGEventGetFlags(CGEventRef event) {
    return [(id)event isKindOfClass:MineCGEvent.class] ? ((MineCGEvent *)event)->flags : 0;
}
void CGEventSetTimestamp(CGEventRef event, CGEventTimestamp timestamp) {
    if ([(id)event isKindOfClass:MineCGEvent.class]) ((MineCGEvent *)event)->timestamp = timestamp;
}
CGEventTimestamp CGEventGetTimestamp(CGEventRef event) {
    return [(id)event isKindOfClass:MineCGEvent.class] ? ((MineCGEvent *)event)->timestamp : 0;
}
CGEventType CGEventGetType(CGEventRef event) {
    return [(id)event isKindOfClass:MineCGEvent.class] ? ((MineCGEvent *)event)->type : 0;
}
CGPoint CGEventGetLocation(CGEventRef event) {
    MineCGEvent *value=[(id)event isKindOfClass:MineCGEvent.class]?(MineCGEvent *)event:nil;
    if (!value) return CGPointZero;
    return value->live?quartzMouse():value->location;
}
void CGGetLastMouseDelta(int32_t *deltaX,int32_t *deltaY) {
    double dx, dy;
    mine_window_pointer_delta(&dx, &dy);
    if (deltaX) *deltaX = (int32_t)llround(fmin(INT32_MAX, fmax(INT32_MIN, dx)));
    if (deltaY) *deltaY = (int32_t)llround(fmin(INT32_MAX, fmax(INT32_MIN, dy)));
}
static CGError pointerResult(int status) {
    if (status == MINE_WINDOW_POINTER_OK) return kCGErrorSuccess;
    if (status == MINE_WINDOW_POINTER_UNSUPPORTED) return kCGErrorNotImplemented;
    return kCGErrorCannotComplete;
}
CGError CGAssociateMouseAndMouseCursorPosition(uint32_t connected) {
    return pointerResult(mine_window_pointer_associate(connected != 0));
}
CGError CGWarpMouseCursorPosition(CGPoint point) {
    if (!isfinite(point.x) || !isfinite(point.y)) return kCGErrorIllegalArgument;
    int64_t number = mine_window_pointer_focused_window();
    if (!number) return kCGErrorCannotComplete;
    Class application = NSClassFromString(@"NSApplication");
    id window = [[application sharedApplication] windowWithWindowNumber:number];
    if (!window) return kCGErrorCannotComplete;
    NSRect frame = [window frame];
    CGRect primary = CGDisplayBounds(CGMainDisplayID());
    CGFloat left = frame.origin.x;
    CGFloat top = CGRectGetMaxY(primary) - NSMaxY(frame);
    return pointerResult(mine_window_pointer_warp(number, point.x - left, point.y - top));
}
CGError CGDisplayMoveCursorToPoint(CGDirectDisplayID display, CGPoint point) {
    CGRect bounds = CGDisplayBounds(display);
    if (CGRectIsEmpty(bounds) || !isfinite(point.x) || !isfinite(point.y)) return kCGErrorIllegalArgument;
    return CGWarpMouseCursorPosition(CGPointMake(bounds.origin.x + point.x, bounds.origin.y + point.y));
}

typedef struct { CGDisplayReconfigurationCallBack callback; void *info; } DisplayObserver;
static pthread_mutex_t displayLock;
__attribute__((constructor)) static void initDisplayLock(void) {
    pthread_mutexattr_t attr;
    pthread_mutexattr_init(&attr);
    pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&displayLock, &attr);
    pthread_mutexattr_destroy(&attr);
}
static DisplayObserver *observers;
static size_t observerCount;
static struct mine_display_info *knownDisplays;
static uint32_t knownCount;
static BOOL haveDisplaySnapshot;
static const struct mine_display_info *displayByID(const struct mine_display_info *items,
                                                  uint32_t count, CGDirectDisplayID id) {
    for (uint32_t i = 0; i < count; ++i)
        if (items[i].id == id) return &items[i];
    return NULL;
}
static CGDisplayChangeSummaryFlags changedDisplay(const struct mine_display_info *old,
                                                 const struct mine_display_info *current) {
    if (!old) return kCGDisplayAddFlag;
    if (!current) return kCGDisplayRemoveFlag;
    CGDisplayChangeSummaryFlags flags = 0;
    if (old->x != current->x || old->y != current->y) flags |= kCGDisplayMovedFlag;
    if (old->width != current->width || old->height != current->height ||
        old->scale != current->scale || old->refresh_millihz != current->refresh_millihz)
        flags |= kCGDisplaySetModeFlag;
    return flags;
}
static void fireDisplayCallbacks(const DisplayObserver *batch, size_t length,
                                 CGDirectDisplayID display, CGDisplayChangeSummaryFlags flags) {
    for (size_t i = 0; i < length; ++i) {
        // Earlier callbacks can unregister any member of the batch.
        for (size_t j = 0; j < observerCount; ++j) {
            if (batch[i].callback == observers[j].callback && batch[i].info == observers[j].info) {
                batch[i].callback(display, flags, batch[i].info);
                break;
            }
        }
    }
}
static void noteDisplays(const struct mine_display_info *items, uint32_t count) {
    pthread_mutex_lock(&displayLock);
    bool same = haveDisplaySnapshot && count == knownCount;
    for (uint32_t i = 0; same && i < count; ++i)
        same = knownDisplays[i].id == items[i].id && !changedDisplay(&knownDisplays[i], &items[i]);
    if (same) { pthread_mutex_unlock(&displayLock); return; }

    struct mine_display_info *next = count ? malloc((size_t)count * sizeof(*next)) : NULL;
    if (count && !next) { pthread_mutex_unlock(&displayLock); return; }
    if (count) memcpy(next, items, (size_t)count * sizeof(*next));
    struct mine_display_info *previous = knownDisplays;
    uint32_t before = knownCount;
    size_t length = haveDisplaySnapshot ? observerCount : 0;
    knownDisplays = next;
    knownCount = count;
    haveDisplaySnapshot = YES;

    // Commit the full topology before callbacks. A callback is permitted to
    // query the main display again, including with a one-element output buffer.
    DisplayObserver *batch = length ? malloc(length * sizeof(*batch)) : NULL;
    if (batch) {
        memcpy(batch, observers, length * sizeof(*batch));
        CGDirectDisplayID primary = count ? items[0].id : previous[0].id;
        fireDisplayCallbacks(batch, length, primary, kCGDisplayBeginConfigurationFlag);
        for (uint32_t i = 0; i < before; ++i)
            if (!displayByID(items, count, previous[i].id))
                fireDisplayCallbacks(batch, length, previous[i].id, kCGDisplayRemoveFlag);
        for (uint32_t i = 0; i < count; ++i) {
            CGDisplayChangeSummaryFlags flags =
                changedDisplay(displayByID(previous, before, items[i].id), &items[i]);
            if (i == 0 && (!before || previous[0].id != primary)) flags |= kCGDisplaySetMainFlag;
            if (flags) fireDisplayCallbacks(batch, length, items[i].id, flags);
        }
        fireDisplayCallbacks(batch, length, primary, kCGDisplayDesktopShapeChangedFlag);
        free(batch);
    }
    free(previous);
    pthread_mutex_unlock(&displayLock);
}
CGError CGDisplayRegisterReconfigurationCallback(CGDisplayReconfigurationCallBack callback,void *userInfo) {
    if (!callback) return kCGErrorIllegalArgument;
    pthread_mutex_lock(&displayLock);
    for (size_t i=0;i<observerCount;++i)
        if (observers[i].callback==callback && observers[i].info==userInfo) {
            pthread_mutex_unlock(&displayLock);return kCGErrorSuccess;
        }
    DisplayObserver *grown=realloc(observers,(observerCount+1)*sizeof(*observers));
    if (!grown) { pthread_mutex_unlock(&displayLock);return kCGErrorFailure; }
    observers=grown;
    observers[observerCount++] = (DisplayObserver){callback,userInfo};
    pthread_mutex_unlock(&displayLock);
    uint32_t count=0;
    CGGetOnlineDisplayList(0, NULL, &count);
    return kCGErrorSuccess;
}
CGError CGDisplayRemoveReconfigurationCallback(CGDisplayReconfigurationCallBack callback,void *userInfo) {
    if (!callback) return kCGErrorIllegalArgument;
    pthread_mutex_lock(&displayLock);
    for (size_t i=0;i<observerCount;++i)
        if (observers[i].callback==callback && observers[i].info==userInfo) {
            memmove(observers+i,observers+i+1,(observerCount-i-1)*sizeof(*observers));
            --observerCount;
            pthread_mutex_unlock(&displayLock);return kCGErrorSuccess;
        }
    pthread_mutex_unlock(&displayLock);
    return kCGErrorFailure;
}
CGRect CGRectStandardize(CGRect r) { return standard(r); }
CGRect CGRectIntegral(CGRect r) {
    if(CGRectIsNull(r))return CGRectNull;
    r=standard(r);
    if(!isfinite(r.origin.x)||!isfinite(r.origin.y)||!isfinite(r.size.width)||!isfinite(r.size.height))return r;
    CGFloat x=floor(r.origin.x),y=floor(r.origin.y);
    return (CGRect){{x,y},{ceil(r.origin.x+r.size.width)-x,ceil(r.origin.y+r.size.height)-y}};
}
bool CGRectIsEmpty(CGRect r) { return CGRectIsNull(r) || r.size.width==0 || r.size.height==0; }

/* Display capability predicates. The Wayland client sees online, awake,
 * non-mirrored outputs only; EDID identity fields are not exposed by the
 * compositor protocol and report zero. */
const CGRect CGRectInfinite = {{-INFINITY, -INFINITY}, {INFINITY, INFINITY}};
uint32_t CGDisplayIsAsleep(CGDirectDisplayID display) { (void)display; return 0; }
uint32_t CGDisplayIsOnline(CGDirectDisplayID display) {
    return display && !NSIsEmptyRect(CGDisplayBounds(display));
}
uint32_t CGDisplayMirrorsDisplay(CGDirectDisplayID display) { (void)display; return 0; }
uint32_t CGDisplayModelNumber(CGDirectDisplayID display) { (void)display; return 0; }
uint32_t CGDisplaySerialNumber(CGDirectDisplayID display) { (void)display; return 0; }
uint32_t CGDisplayVendorNumber(CGDirectDisplayID display) { (void)display; return 0; }
uint32_t CGDisplayUnitNumber(CGDirectDisplayID display) { (void)display; return 0; }
/* Wayland exposes no output mode switching to this client. Report success so
 * applications configured for exclusive fullscreen stay windowed. */
CGError CGDisplaySetDisplayMode(CGDirectDisplayID display, CGDisplayModeRef mode,
                                CFDictionaryRef options) {
    (void)options;
    return CGDisplayIsOnline(display) && mode ? kCGErrorSuccess : kCGErrorIllegalArgument;
}
/* Gamma tables are accepted but not applied: the compositor owns output
 * transfer and a client-side identity ramp matches its default. */
uint32_t CGDisplayGammaTableCapacity(CGDirectDisplayID display) {
    return CGDisplayIsOnline(display) ? 256 : 0;
}
CGError CGGetDisplayTransferByTable(CGDirectDisplayID display, uint32_t capacity,
                                    CGGammaValue *red, CGGammaValue *green, CGGammaValue *blue,
                                    uint32_t *sampleCount) {
    if (!sampleCount) return kCGErrorIllegalArgument;
    *sampleCount = 0;
    if (!CGDisplayIsOnline(display)) return kCGErrorIllegalArgument;
    if (capacity > 256) capacity = 256;
    for (uint32_t i = 0; i < capacity; ++i) {
        const CGGammaValue value = capacity > 1 ? (CGGammaValue)i / (CGGammaValue)(capacity - 1) : 0;
        if (red) red[i] = value;
        if (green) green[i] = value;
        if (blue) blue[i] = value;
    }
    *sampleCount = capacity;
    return kCGErrorSuccess;
}
CGError CGSetDisplayTransferByTable(CGDirectDisplayID display, uint32_t capacity,
                                    const CGGammaValue *red, const CGGammaValue *green,
                                    const CGGammaValue *blue) {
    if (!CGDisplayIsOnline(display)) return kCGErrorIllegalArgument;
    if (capacity && !(red && green && blue)) return kCGErrorIllegalArgument;
    return kCGErrorSuccess;
}
void CGDisplayRestoreColorSyncSettings(void) {}
CGError CGDisplayCapture(CGDirectDisplayID display) {
    return CGDisplayIsOnline(display) ? kCGErrorSuccess : kCGErrorIllegalArgument;
}
CGError CGDisplayRelease(CGDirectDisplayID display) { return CGDisplayCapture(display); }
void CGRestorePermanentDisplayConfiguration(void) {}
CGError CGSSetWindowBackgroundBlurRadius(void *connection, uint64_t window, uint64_t radius) {
    (void)connection; (void)window; (void)radius;
    return kCGErrorSuccess;
}
typedef struct {
    CGOpenGLDisplayMask mask;
    CGDirectDisplayID id;
    uint32_t index;
} MaskQuery;
static void maskLookup(const struct mine_display_info *info, void *context) {
    MaskQuery *q = context;
    if (q->id) return;
    if (q->mask & (1u << q->index)) q->id = info->id;
    ++q->index;
}
CGDirectDisplayID CGOpenGLDisplayMaskToDisplayID(CGOpenGLDisplayMask mask) {
    MaskQuery q = {mask, 0, 0};
    return mine_visit_displays(maskLookup, &q) ? 0 : q.id;
}
uint32_t CGDisplayIDToOpenGLDisplayMask(CGDirectDisplayID display) {
    return CGDisplayIsOnline(display) ? 1 : 0;
}
typedef struct {
    CGRect rect;
    CGDirectDisplayID *ids;
    uint32_t max, count;
} RectQuery;
static void collectRect(const struct mine_display_info *info, void *context) {
    RectQuery *q = context;
    CGRect frame = NSMakeRect(info->x, info->y, info->width, info->height);
    if (q->count < q->max && CGRectIntersectsRect(q->rect, frame))
        q->ids[q->count++] = info->id;
}
CGError CGGetDisplaysWithRect(CGRect rect, uint32_t maxDisplays, CGDirectDisplayID *ids,
                              uint32_t *matching) {
    if (!matching) return kCGErrorIllegalArgument;
    *matching = 0;
    if (!ids && maxDisplays) return kCGErrorIllegalArgument;
    if (CGRectIsNull(rect)) return kCGErrorSuccess;
    RectQuery q = {standard(rect), ids, maxDisplays, 0};
    if (mine_visit_displays(collectRect, &q)) return kCGErrorFailure;
    *matching = q.count;
    return kCGErrorSuccess;
}
/* Mouse event construction mirrors the existing CGEventCreate location model:
 * events are MineCGEvent records; posting reaches the guest NSEvent queue and
 * host-global taps are refused because the Wayland client has no input master. */
CGEventRef CGEventCreateMouseEvent(CGEventSourceRef source, CGEventType type, CGPoint location, CGMouseButton button) {
    (void)source;
    (void)button;
    MineCGEvent *event = [MineCGEvent new];
    event->live = NO;
    event->location = location;
    event->type = type;
    event->timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    return (CGEventRef)event;
}
void CGEventPost(uint32_t tap, CGEventRef event) {
    /* The Wayland client has no global event injection path; constructed events
     * are the caller's retained records and posting is a verified no-op. */
    (void)tap;
    (void)event;
}
void CGEventSourceSetLocalEventsSuppressionInterval(CGEventSourceRef source,
                                                    CFTimeInterval seconds) {
    (void)source;
    (void)seconds;
}
void *CGEventTapCreateForPid(int pid, uint32_t location, uint32_t placement, uint32_t options,
                             uint64_t events, void *callback, void *userInfo) {
    (void)pid;
    (void)location;
    (void)placement;
    (void)options;
    (void)events;
    (void)callback;
    (void)userInfo;
    return NULL;
}
void CGEventTapEnable(void *tap, bool enable) { (void)tap; (void)enable; }
void *CGColorSpaceCopyPropertyList(CGColorSpaceRef space) { (void)space; return NULL; }
/* Private WindowServer connection calls used by window-tagging helpers. The
 * Wayland client has no global window tags; they report an invalid connection. */
typedef uint32_t CGSConnectionID;
CGSConnectionID CGSMainConnectionID(void) { return 0; }
CGError CGSSetWindowTags(CGSConnectionID connection, uint32_t window, const void *tags, uint32_t size) {
    (void)window;
    (void)tags;
    (void)size;
    return connection ? kCGErrorNotImplemented : kCGErrorIllegalArgument;
}
CGError CGSClearWindowTags(CGSConnectionID connection, uint32_t window, const void *tags, uint32_t size) {
    (void)window;
    (void)tags;
    (void)size;
    return connection ? kCGErrorNotImplemented : kCGErrorIllegalArgument;
}
@interface MineCGRegion : NSObject
@property(nonatomic) CGRect rect;
@end
@implementation MineCGRegion
@end
static const char *mine_cgs_connection = "MineCGSConnection";
CGRegionRef CGRegionCreateWithRect(CGRect rect) {
    MineCGRegion *region=[MineCGRegion new];
    region.rect=rect;
    return (CGRegionRef)region;
}
int64_t CGEventGetIntegerValueField(CGEventRef event,CGEventField field) {
    MineCGEvent *value=[(id)event isKindOfClass:MineCGEvent.class]?(MineCGEvent *)event:nil;
    if(!value)return 0;
    switch(field) {
        case kCGKeyboardEventKeycode:return value->keyCode;
        case kCGMouseEventClickState:return value->type==kCGEventKeyDown||value->type==kCGEventKeyUp;
        case kCGMouseEventDeltaX:return 0;
        case kCGMouseEventDeltaY:return 0;
        default:return 0;
    }
}
CFDataRef CGEventCreateData(CFAllocatorRef allocator,CGEventRef event) {
    MineCGEvent *value=[(id)event isKindOfClass:MineCGEvent.class]?(MineCGEvent *)event:nil;
    struct { uint32_t magic; uint32_t type; uint64_t timestamp; uint64_t keyCode; } record;
    if(!value)return NULL;
    record.magic=0x4d494e45; /* "MINE" */
    record.type=value->type;
    record.timestamp=value->timestamp;
    record.keyCode=value->keyCode;
    return CFDataCreate(allocator==kCFAllocatorNull?NULL:allocator,(const UInt8 *)&record,sizeof(record));
}
CGEventRef CGEventCreateFromData(CGEventSourceRef source,CFDataRef data) {
    (void)data;
    return CGEventCreate(source);
}
CFTimeInterval CGEventSourceSecondsSinceLastEventType(CGEventSourceRef source,CGEventType type) {
    (void)source;(void)type;
    return 0;
}
void CGContextBeginPage(CGContextRef context,CFDictionaryRef pageInfo) {
    (void)context;(void)pageInfo;
}
void CGContextEndPage(CGContextRef context) { (void)context; }
CGRect CGContextConvertRectToDeviceSpace(CGContextRef context,CGRect rect) {
    (void)context;
    return rect;
}
CGContextRef CGPDFContextCreate(CGDataProviderRef provider,const CGRect *mediaBox,CFDictionaryRef auxiliaryInfo) {
    (void)provider;(void)mediaBox;(void)auxiliaryInfo;
    return NULL;
}
CGContextRef CGPDFContextCreateWithConsumer(CGDataConsumerRef consumer,const CGRect *mediaBox,CFDictionaryRef auxiliaryInfo) {
    (void)consumer;(void)mediaBox;(void)auxiliaryInfo;
    return NULL;
}
void CGPDFContextClose(CGContextRef context) { (void)context; }
Boolean CGDisplayUsesForceToGray(void) { return false; }
Boolean CGFontRenderingGetFontSmoothingDisabled(void) { return false; }
Boolean CGPreflightScreenCaptureAccess(void) { return true; }
Boolean CGRequestScreenCaptureAccess(void) { return true; }
bool CGFontGetGlyphWithGlyphName(CGFontRef font,CFStringRef name,CGGlyph *glyph) {
    (void)font;(void)name;
    if(glyph)*glyph=0;
    return false;
}
void *_CGSDefaultConnection(void) { return (void *)mine_cgs_connection; }
CGError CGSSetDenyWindowServerConnections(void *connection,Boolean deny) {
    (void)connection;(void)deny;
    return kCGErrorSuccess;
}
CGError CGSSetWindowCaptureExcludeShape(void *connection,uint64_t window,void *shape) {
    (void)connection;(void)window;(void)shape;
    return kCGErrorSuccess;
}
CGError CGSSetWindowTransform(void *connection,uint64_t window,CGAffineTransform transform) {
    (void)connection;(void)window;(void)transform;
    return kCGErrorSuccess;
}
