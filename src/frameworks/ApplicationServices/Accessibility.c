/* SPDX-License-Identifier: MIT */
#include <ApplicationServices/ApplicationServices.h>

CFStringRef const kAXTrustedCheckOptionPrompt = CFSTR("AXTrustedCheckOptionPrompt");

static const struct { int unused; } mine_ax_element = { 0 };

Boolean AXIsProcessTrustedWithOptions(CFDictionaryRef options)
{
    (void)options;
    return false;
}

AXUIElementRef AXUIElementCreateApplication(pid_t pid)
{
    (void)pid;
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
