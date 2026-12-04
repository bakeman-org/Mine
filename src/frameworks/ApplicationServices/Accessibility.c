/* SPDX-License-Identifier: MIT */
#include <ApplicationServices/ApplicationServices.h>

CFStringRef const kAXTrustedCheckOptionPrompt = CFSTR("AXTrustedCheckOptionPrompt");

static const struct { int unused; } mine_ax_element = { 0 };

Boolean AXIsProcessTrustedWithOptions(CFDictionaryRef options)
{
    (void)options;
    return false;
}

Boolean AXIsProcessTrusted(void)
{
    return false;
}

AXUIElementRef AXUIElementCreateApplication(pid_t pid)
{
    (void)pid;
    return (AXUIElementRef)&mine_ax_element;
}

AXUIElementRef AXUIElementCreateSystemWide(void)
{
    return (AXUIElementRef)&mine_ax_element;
}

AXError AXUIElementCopyAttributeValue(AXUIElementRef element, CFStringRef attribute, CFTypeRef *value)
{
    (void)element;
    (void)attribute;
    if (value) *value = NULL;
    return kAXErrorFailure;
}

AXError AXUIElementCopyAttributeValues(AXUIElementRef element, CFStringRef attribute,
    CFIndex index, CFIndex maxValues, CFArrayRef *values)
{
    (void)element;
    (void)attribute;
    (void)index;
    (void)maxValues;
    if (values) *values = NULL;
    return kAXErrorFailure;
}

AXError AXUIElementGetAttributeValueCount(AXUIElementRef element, CFStringRef attribute, CFIndex *count)
{
    (void)element;
    (void)attribute;
    if (count) *count = 0;
    return kAXErrorFailure;
}

AXError AXUIElementPerformAction(AXUIElementRef element, CFStringRef action)
{
    (void)element;
    (void)action;
    return kAXErrorFailure;
}

Boolean AXValueGetValue(AXValueRef value, AXValueType type, void *out)
{
    (void)value;
    (void)type;
    (void)out;
    return false;
}

int32_t TransformProcessType(ProcessSerialNumber *process, uint32_t transform)
{
    (void)process;
    (void)transform;
    return 0;
}

static const struct { int unused; } mine_ax_value = { 0 };
static const struct { int unused; } mine_ax_observer = { 0 };
static const struct { int unused; } mine_ax_marker = { 0 };
static const struct { int unused; } mine_ax_range = { 0 };

CFTypeID AXUIElementGetTypeID(void) { return CFGetTypeID(&mine_ax_element); }
CFTypeID AXValueGetTypeID(void) { return CFGetTypeID(&mine_ax_value); }
CFTypeID AXTextMarkerGetTypeID(void) { return CFGetTypeID(&mine_ax_marker); }
CFTypeID AXTextMarkerRangeGetTypeID(void) { return CFGetTypeID(&mine_ax_range); }
AXValueRef AXValueCreate(AXValueType type,const void *value)
{
    (void)type; (void)value;
    return (AXValueRef)&mine_ax_value;
}
AXValueType AXValueGetType(AXValueRef value) { (void)value; return kAXValueCGRectType; }
AXError AXUIElementCopyActionNames(AXUIElementRef element,CFArrayRef *names)
{
    (void)element;
    if (names) *names = CFArrayCreate(NULL,NULL,0,&kCFTypeArrayCallBacks);
    return kAXErrorSuccess;
}
AXError AXUIElementCopyElementAtPosition(AXUIElementRef element, float x, float y, AXUIElementRef *elementOut) {
    (void)element; (void)x; (void)y;
    if (elementOut) *elementOut = (AXUIElementRef)&mine_ax_element;
    return kAXErrorSuccess;
}
void AXUIElementSetMessagingTimeout(AXUIElementRef element, float timeout) { (void)element; (void)timeout; }
AXError AXUIElementCopyAttributeNames(AXUIElementRef element,CFArrayRef *names)
{
    (void)element;
    if (names) *names = CFArrayCreate(NULL,NULL,0,&kCFTypeArrayCallBacks);
    return kAXErrorSuccess;
}
AXError AXUIElementCopyParameterizedAttributeNames(AXUIElementRef element,CFArrayRef *names)
{
    (void)element;
    if (names) *names = CFArrayCreate(NULL,NULL,0,&kCFTypeArrayCallBacks);
    return kAXErrorSuccess;
}
AXError AXUIElementCopyParameterizedAttributeValue(AXUIElementRef element,CFStringRef attribute,
    CFTypeRef parameter,CFTypeRef *value)
{
    (void)element; (void)attribute; (void)parameter;
    if (value) *value = NULL;
    return kAXErrorFailure;
}
AXError AXUIElementSetAttributeValue(AXUIElementRef element,CFStringRef attribute,CFTypeRef value)
{
    (void)element; (void)attribute; (void)value;
    return kAXErrorFailure;
}
AXError AXObserverCreateWithInfoCallback(pid_t pid,AXObserverCallbackWithInfo callback,AXObserverRef *out)
{
    (void)pid; (void)callback;
    if (out) *out = (AXObserverRef)&mine_ax_observer;
    return kAXErrorSuccess;
}
AXError AXObserverAddNotification(AXObserverRef observer,AXUIElementRef element,CFStringRef name,void *context)
{
    (void)observer; (void)element; (void)name; (void)context;
    return kAXErrorSuccess;
}
CFRunLoopSourceRef AXObserverGetRunLoopSource(AXObserverRef observer)
{
    (void)observer;
    return NULL;
}
AXTextMarkerRef AXTextMarkerCreate(CFAllocatorRef allocator,const uint8_t *bytes,CFIndex length)
{
    (void)allocator; (void)bytes; (void)length;
    return (AXTextMarkerRef)&mine_ax_marker;
}
const uint8_t *AXTextMarkerGetBytePtr(AXTextMarkerRef marker) { (void)marker; return (const uint8_t *)""; }
size_t AXTextMarkerGetLength(AXTextMarkerRef marker) { (void)marker; return 0; }
AXTextMarkerRangeRef AXTextMarkerRangeCreate(CFAllocatorRef allocator,AXTextMarkerRef start,AXTextMarkerRef end)
{
    (void)allocator; (void)start; (void)end;
    return (AXTextMarkerRangeRef)&mine_ax_range;
}
AXTextMarkerRef AXTextMarkerRangeCopyStartMarker(AXTextMarkerRangeRef range) { (void)range; return (AXTextMarkerRef)&mine_ax_marker; }
AXTextMarkerRef AXTextMarkerRangeCopyEndMarker(AXTextMarkerRangeRef range) { (void)range; return (AXTextMarkerRef)&mine_ax_marker; }
Boolean SetApplicationIsDaemon(Boolean daemon) { (void)daemon; return false; }

Boolean UAZoomEnabled(void)
{
    return false;
}

void UAZoomChangeFocus(const CGRect *sourceRect, const CGRect *focusRect, UAZoomFocusType type)
{
    (void)sourceRect;
    (void)focusRect;
    (void)type;
}
