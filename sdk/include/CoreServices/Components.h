/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreServices/Resources.h>

typedef struct MineComponent *Component;
typedef struct MineComponentInstance *ComponentInstance;
typedef int32_t ComponentResult;
typedef struct ComponentDescription {
    OSType componentType,componentSubType,componentManufacturer;
    uint32_t componentFlags,componentFlagsMask;
} ComponentDescription;
typedef struct ComponentParameters {
    uint8_t flags,paramSize;
    int16_t what;
    long params[1];
} ComponentParameters;
typedef ComponentResult (*ComponentRoutineUPP)(ComponentParameters *,Handle);

enum { registerComponentGlobal=1,registerComponentNoDuplicates=2,registerComponentAfterExisting=4,
    kComponentOpenSelect=-1,kComponentCloseSelect=-2,kComponentCanDoSelect=-3,
    kComponentVersionSelect=-4,kComponentRegisterSelect=-5,kComponentUnregisterSelect=-7 };
#define cmpWantsRegisterMessage UINT32_C(0x80000000)

CF_EXTERN_C_BEGIN
Component RegisterComponent(ComponentDescription *,ComponentRoutineUPP,int16_t,Handle,Handle,Handle);
OSErr RegisterComponentFileRef(const FSRef *,int16_t options);
OSErr UnregisterComponent(Component);
Component FindNextComponent(Component,const ComponentDescription *);
long CountComponents(const ComponentDescription *);
OSErr GetComponentInfo(Component,ComponentDescription *,Handle,Handle,Handle);
ComponentInstance OpenComponent(Component);
OSErr OpenAComponent(Component,ComponentInstance *);
OSErr CloseComponent(ComponentInstance);
Handle GetComponentInstanceStorage(ComponentInstance);
void SetComponentInstanceStorage(ComponentInstance,Handle);
CF_EXTERN_C_END
