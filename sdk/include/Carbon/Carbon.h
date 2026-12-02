/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreServices/CoreServices.h>
#include <Carbon/Pasteboard.h>
#include <ApplicationServices/Icons.h>
typedef const struct __TISInputSource *TISInputSourceRef;
typedef struct OpaqueEventRef *EventRef;
typedef double EventTime;
typedef uint32_t EventAttributes, EventParamName, EventParamType;
enum {
    kEventClassKeyboard = 'keyb',
    kEventRawKeyDown = 1, kEventRawKeyRepeat = 2,
    kEventRawKeyUp = 3, kEventRawKeyModifiersChanged = 4,
    kEventParamKeyCode = 'kcod', kEventParamKeyModifiers = 'kmod',
    kEventParamKeyboardType = 'kbdt', kEventParamKeyUnicodes = 'kuni',
    kEventParamKeyMacCharCodes = 'kchr',
    kEventAttributeNone = 0, kEventAttributeUserEvent = 1,
    eventParameterNotFoundErr = -9870, eventNotHandledErr = -9874,
};
#define kHISymbolicHotKeyCode CFSTR("kHISymbolicHotKeyCode")
#define kHISymbolicHotKeyModifiers CFSTR("kHISymbolicHotKeyModifiers")
#define kHISymbolicHotKeyEnabled CFSTR("kHISymbolicHotKeyEnabled")
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kTISNotifySelectedKeyboardInputSourceChanged;
extern CFStringRef const kTISPropertyInputSourceIsASCIICapable,kTISPropertyInputSourceType,
 kTISPropertyLocalizedName,kTISPropertyUnicodeKeyLayoutData,kTISTypeKeyboardInputMode,kTISTypeKeyboardLayout;
extern CFStringRef const kTISPropertyInputSourceLanguages, kTISPropertyBundleID,
 kTISPropertyKeyLayoutNumber, kTISPropertyInputSourceID, kTISPropertyInputSourceCategory,
 kTISPropertyInputSourceIsEnabled, kTISPropertyInputSourceIsSelected, kTISPropertyInputSourceIsSelectCapable,
 kTISCategoryKeyboardInputSource;
TISInputSourceRef TISCopyCurrentKeyboardInputSource(void);
TISInputSourceRef TISCopyCurrentKeyboardLayoutInputSource(void);
TISInputSourceRef TISCopyCurrentASCIICapableKeyboardLayoutInputSource(void);
TISInputSourceRef TISCopyInputMethodKeyboardLayoutOverride(void);
CFTypeRef TISGetInputSourceProperty(TISInputSourceRef,CFStringRef);
CFArrayRef TISCreateInputSourceList(CFDictionaryRef, Boolean);
uint8_t LMGetKbdType(void);
uint8_t LMGetKbdLast(void);
uint16_t GetCurrentKeyModifiers(void);
typedef struct OpaqueEventTargetRef *EventTargetRef;
typedef struct OpaqueEventHandlerRef *EventHandlerRef;
typedef struct OpaqueEventHotKeyRef *EventHotKeyRef;
typedef uint32_t EventHotKeyID;
typedef void (*EventHandlerProcPtr)(void);
typedef struct { OSType eventClass; uint32_t eventID; } EventTypeSpec;
enum {
    kEventClassApplication = 'app',
    kEventParamDirectObject = '----',
    typeEventHotKeyID = 'hkid',
    kEventHotKeyPressed = 6,
    kEventHotKeyReleased = 7,
};
EventTargetRef GetApplicationEventTarget(void);
OSStatus RegisterEventHotKey(uint32_t,uint32_t,EventHotKeyID,EventTargetRef,uint32_t,EventHotKeyRef *);
OSStatus UnregisterEventHotKey(EventHotKeyRef);
OSStatus InstallEventHandler(EventTargetRef,EventHandlerProcPtr,size_t,const EventTypeSpec *,void *,EventHandlerRef *);
OSStatus RemoveEventHandler(EventHandlerRef);
OSStatus ReceiveNextEvent(size_t,const EventTypeSpec *,double,uint32_t,EventRef *);
OSStatus AEProcessEvent(EventRef);
void EnableSecureEventInput(void);
void DisableSecureEventInput(void);
OSStatus TSMSetDocumentProperty(void *,const char *,uint32_t,const void *);
OSStatus TSMRemoveDocumentProperty(void *,const char *);
CFArrayRef TISCreateASCIICapableInputSourceList(void);
OSStatus CreateEvent(CFAllocatorRef, OSType, uint32_t, EventTime, EventAttributes, EventRef *);
EventRef RetainEvent(EventRef);
void ReleaseEvent(EventRef);
OSType GetEventClass(EventRef);
uint32_t GetEventKind(EventRef);
EventTime GetEventTime(EventRef);
OSStatus SetEventParameter(EventRef, EventParamName, EventParamType, ByteCount, const void *);
OSStatus GetEventParameter(EventRef, EventParamName, EventParamType, EventParamType *, ByteCount,
                           ByteCount *, void *);
OSStatus RemoveEventParameter(EventRef, EventParamName);
OSStatus CopySymbolicHotKeys(CFArrayRef *);
CFDataRef KLCreateKCAPDataForKbdType(CFAllocatorRef, int16_t keyboardType);
TISInputSourceRef TSMCurrentKeyboardInputSourceRefCreate(void);
uint32_t TSMGetDeadKeyState(void);
void TSMSetDeadKeyState(uint32_t);
OSStatus TSMKeyTranslateWithInputSource(TISInputSourceRef, uint16_t key, uint32_t modifiers,
    uint16_t action, OptionBits options, uint32_t *state, CFStringRef *result);
OSStatus TSMProcessRawKeyCode(EventRef);
#ifdef __cplusplus
}
#endif
