/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <stddef.h>
#include <stdint.h>
typedef int32_t OSStatus,MIDIUniqueID;
typedef uint32_t MIDIObjectRef,MIDIClientRef,MIDIPortRef,MIDIEndpointRef;
typedef uint64_t MIDITimeStamp;
typedef unsigned long ItemCount,ByteCount;
typedef uint8_t Byte;
enum { kMIDIInvalidClient=-10830,kMIDIInvalidPort=-10831,kMIDIWrongEndpointType=-10832,
       kMIDIUnknownEndpoint=-10833,kMIDIUnknownProperty=-10835,kMIDIWrongPropertyType=-10836,
       kMIDINoConnection=-10838,kMIDIObjectNotFound=-10842,kMIDINotPermitted=-10844 };
#pragma pack(push,4)
typedef struct MIDIPacket {MIDITimeStamp timeStamp;uint16_t length;Byte data[256];} MIDIPacket;
typedef struct MIDIPacketList {uint32_t numPackets;MIDIPacket packet[1];} MIDIPacketList;
#pragma pack(pop)
typedef struct MIDINotification {int32_t messageID;uint32_t messageSize;} MIDINotification;
typedef void (*MIDINotifyProc)(const MIDINotification *,void *);
typedef void (*MIDIReadProc)(const MIDIPacketList *,void *,void *);
static inline MIDIPacket *MIDIPacketNext(const MIDIPacket *packet) {
    uintptr_t p=(uintptr_t)packet->data+packet->length;
#if defined(__arm__) || defined(__aarch64__)
    p=(p+3)&~(uintptr_t)3;
#endif
    return (MIDIPacket *)p;
}
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kMIDIPropertyDisplayName,kMIDIPropertyName,kMIDIPropertyDriverVersion,
                         kMIDIPropertyManufacturer,kMIDIPropertyUniqueID;
MIDIPacket *MIDIPacketListInit(MIDIPacketList *);
MIDIPacket *MIDIPacketListAdd(MIDIPacketList *,ByteCount,MIDIPacket *,MIDITimeStamp,ByteCount,const Byte *);
OSStatus MIDIClientCreate(CFStringRef,MIDINotifyProc,void *,MIDIClientRef *);
OSStatus MIDIClientDispose(MIDIClientRef);
ItemCount MIDIGetNumberOfSources(void);
ItemCount MIDIGetNumberOfDestinations(void);
MIDIEndpointRef MIDIGetSource(ItemCount);
MIDIEndpointRef MIDIGetDestination(ItemCount);
OSStatus MIDIInputPortCreate(MIDIClientRef,CFStringRef,MIDIReadProc,void *,MIDIPortRef *);
OSStatus MIDIOutputPortCreate(MIDIClientRef,CFStringRef,MIDIPortRef *);
OSStatus MIDIPortDispose(MIDIPortRef);
OSStatus MIDIPortConnectSource(MIDIPortRef,MIDIEndpointRef,void *);
OSStatus MIDIPortDisconnectSource(MIDIPortRef,MIDIEndpointRef);
OSStatus MIDISend(MIDIPortRef,MIDIEndpointRef,const MIDIPacketList *);
OSStatus MIDIObjectGetStringProperty(MIDIObjectRef,CFStringRef,CFStringRef *);
OSStatus MIDIObjectGetIntegerProperty(MIDIObjectRef,CFStringRef,int32_t *);
#ifdef __cplusplus
}
#endif
